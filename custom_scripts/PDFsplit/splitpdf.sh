#!/bin/zsh
set -e

if [ -z "$1" ]; then
  echo "Usage: ./pdfsplit.sh <filename.pdf>"
  exit 1
fi

INPUT="in/$1"
OUTDIR="out"
BASENAME="${1%.pdf}"
TARGET_BYTES=$((20 * 1024 * 1024))
HARD_LIMIT=$((25 * 1024 * 1024))

if [ ! -f "$INPUT" ]; then
  echo "Error: File '$INPUT' not found."
  exit 1
fi

mkdir -p "$OUTDIR"

# qpdf exits 3 when it succeeded with warnings; only treat >=2 other than 3 as failure
run_qpdf() {
  local rc=0
  qpdf "$@" || rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
    echo "qpdf failed (exit $rc)" >&2
    exit "$rc"
  fi
}
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pdfseparate "$INPUT" "$WORKDIR/page-%04d.pdf"

chunk=1
start_page=1
curr_page=0
batch_bytes=0
last_written=0

write_chunk() {
  local s=$1
  local e=$2
  local out=$(printf "%s/%s_part_%02d.pdf" "$OUTDIR" "$BASENAME" "$chunk")
  
  run_qpdf "$INPUT" --pages . "$s-$e" -- "$out"
  local actual=$(stat -f%z "$out")

  while [ "$actual" -gt "$HARD_LIMIT" ] && [ "$e" -gt "$s" ]; do
    e=$((e - 1))
    run_qpdf "$INPUT" --pages . "$s-$e" -- "$out"
    actual=$(stat -f%z "$out")
  done

  local mb=$(awk "BEGIN {printf \"%.2f\", $actual / (1024*1024)}")
  echo "Wrote $out (pages $s-$e, ${mb} MB)"
  chunk=$((chunk + 1))
  last_written=$e
}

for p in "$WORKDIR"/page-*.pdf; do
  curr_page=$((curr_page + 1))
  p_bytes=$(stat -f%z "$p")

  if [ "$curr_page" -gt "$start_page" ] && [ $((batch_bytes + p_bytes)) -gt "$TARGET_BYTES" ]; then
    write_chunk "$start_page" "$((curr_page - 1))"
    start_page=$((last_written + 1))
    
    batch_bytes=0
    for ((i=start_page; i<=curr_page; i++)); do
      pf=$(printf "%s/page-%04d.pdf" "$WORKDIR" "$i")
      batch_bytes=$((batch_bytes + $(stat -f%z "$pf")))
    done
  else
    batch_bytes=$((batch_bytes + p_bytes))
  fi
done

while [ "$start_page" -le "$curr_page" ]; do
  write_chunk "$start_page" "$curr_page"
  start_page=$((last_written + 1))
done

