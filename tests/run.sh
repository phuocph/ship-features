#!/bin/sh
set -u
dir=$(cd "$(dirname "$0")" && pwd)
status=0
count=0
for test in "$dir"/*_test.sh; do
  [ -e "$test" ] || continue
  count=$((count + 1))
  name=$(basename "$test")
  if sh "$test"; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    status=1
    break
  fi
done
if [ "$count" -eq 0 ]; then
  echo "FAIL no test file matches $dir/*_test.sh"
  exit 1
fi
exit $status
