#!/usr/bin/env bash
# All hard gates. check and test compile into different places (a temp dir vs
# .build), so they run side by side; lint runs after. Full output per gate in
# .build/<gate>.log; failures are printed from the logs, never by a rerun.
set -uo pipefail
mkdir -p .build
make check >.build/check.log 2>&1 &
check_pid=$!
make test >.build/test.log 2>&1 &
test_pid=$!
wait "$check_pid"; check=$?
wait "$test_pid"; test=$?
grep -E 'all checks passed|FAILED|FAIL ' .build/check.log | head -20
grep -E 'recorded an issue|error:|Test run with' .build/test.log | cut -c1-300 | head -30
[ "$check" -eq 0 ] && [ "$test" -eq 0 ] || { echo "verify: FAILED (check=$check test=$test; logs in .build/)"; exit 1; }
make lint || exit 1
echo "verify: ok"
