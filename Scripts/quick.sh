#!/usr/bin/env bash
# Inner-loop gate for one edit: incremental build, the matching tests only,
# formatter on changed Sources files. `make verify` stays the full gate, run
# once on the finished tree; this is not a substitute for it.
set -euo pipefail
swift build 2>&1 | grep -E 'error:|warning: .*Sources/|Build complete'
if [ -n "${TESTS:-}" ]; then
  # Full output in .build/quick.log; failures are printed from it, never rerun.
  status=0
  # shellcheck disable=SC2086
  swift test ${TESTING_PLUGIN_FLAGS:-} --filter "$TESTS" >.build/quick.log 2>&1 || status=$? # nosemgrep -- flag list, split on purpose
  grep -E 'recorded an issue|error:|Test run with' .build/quick.log | cut -c1-300 || true
  [ "$status" -eq 0 ] || exit "$status"
fi
changed=$(git diff --name-only HEAD -- 'Sources/*.swift'; git ls-files --others --exclude-standard -- 'Sources/*.swift')
if [ -n "$changed" ]; then
  # shellcheck disable=SC2086
  xcrun swift-format lint --strict $changed # nosemgrep -- file list, split on purpose
fi
echo "quick: ok"
