#!/bin/sh
set -u
dir=$(cd "$(dirname "$0")" && pwd)
status=0
for test in "$dir"/*_test.sh; do
  [ -e "$test" ] || continue
  name=$(basename "$test")
  if sh "$test"; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    status=1
    break
  fi
done
exit $status
