#!/bin/bash
# run.sh <device>: runs sound_main.dart there and passes on its verdict.
set -u
log=$(mktemp)
flutter run --debug -d "$1" -t test/native/sound_main.dart > "$log" 2>&1 < <(sleep 1200) &
run=$!
for _ in $(seq 600); do
  grep -qE 'SOUNDS (PASSED|FAILED)' "$log" && break
  kill -0 $run 2> /dev/null || break
  sleep 2
done
kill $run 2> /dev/null
cat "$log"
grep -q 'SOUNDS PASSED' "$log"
