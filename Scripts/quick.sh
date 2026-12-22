#!/usr/bin/env bash
# Inner-loop gate for one edit: incremental build, the matching tests only,
# formatter on changed Sources files. `make verify` stays the full gate, run
# once on the finished tree; this is not a substitute for it.
set -euo pipefail
swift build 2>&1 | grep -E 'error:|warning: .*Sources/|Build complete'
if [ -n "${TESTS:-}" ]; then
  # shellcheck disable=SC2086
  swift test ${TESTING_PLUGIN_FLAGS:-} --filter "$TESTS" 2>&1 | grep -E '✘|error:|Test run with'
fi
changed=$(git diff --name-only HEAD -- 'Sources/*.swift'; git ls-files --others --exclude-standard -- 'Sources/*.swift')
if [ -n "$changed" ]; then
  # shellcheck disable=SC2086
  xcrun swift-format lint --strict $changed
fi
echo "quick: ok"
