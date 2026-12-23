#!/bin/sh
# Runs one step of `make check` and prints one line, or all of its output if it fails.
# Steps run at the same time, so their output would mix otherwise.
name=$1
shift
log=$(mktemp)
trap 'rm -f "$log"' EXIT
start=$(date +%s)
"$@" >"$log" 2>&1
status=$?
seconds=$(($(date +%s) - start))
if [ "$status" -eq 0 ]; then
  echo "ok    $name (${seconds}s)"
  grep '^NOTE' "$log"
  exit 0
fi
{
  echo "FAIL  $name (${seconds}s)"
  cat "$log"
} >&2
exit "$status"
