#!/usr/bin/env bash
# Security scan gate. The PR pipeline runs this same file, so a green local run
# is a green PR run.
#
# Semgrep's rules are not vendored: the Semgrep Rules License forbids
# redistributing them. Each run fetches semgrep/semgrep-rules at the commit
# pinned below; a git commit id is content-addressed, so the rules can never
# change under a green run (the old registry URL served different versions
# per CDN edge and broke the pin repeatedly). Upgrading is deliberate:
# `make scan-rules` shows the latest commit and the rule changes, review them,
# then move the pin.
set -euo pipefail
cd "$(dirname "$0")/.."

RULES_REPO="https://github.com/semgrep/semgrep-rules"
RULES_COMMIT="8eb1ac1eaf0926a8b0434a68552f74edcda40db4"
# The language trees that apply to this repo (Swift, shell, CI/YAML, JSON,
# and generic secret patterns).
RULES_DIRS=(swift bash generic yaml json)

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q src
git -C "$tmp/src" fetch -q --depth 1 "$RULES_REPO" "$RULES_COMMIT"
git -C "$tmp/src" checkout -q FETCH_HEAD
# Rule files only: skip test fixtures and non-rule YAML.
mkdir "$tmp/rules"
( cd "$tmp/src" && find "${RULES_DIRS[@]}" -type f \( -name '*.yaml' -o -name '*.yml' \) ! -name '*.test.*' ) |
  while read -r f; do
    if grep -q '^rules:' "$tmp/src/$f"; then
      mkdir -p "$tmp/rules/$(dirname "$f")"
      cp "$tmp/src/$f" "$tmp/rules/$f"
    fi
  done

if [ "${1:-}" = "--refresh" ]; then
  latest="$(git ls-remote "$RULES_REPO" refs/heads/develop | cut -f1)"
  echo "pinned $RULES_COMMIT, latest develop $latest"
  git -C "$tmp/src" fetch -q --depth 1 "$RULES_REPO" "$latest"
  git -C "$tmp/src" diff --stat "$RULES_COMMIT" "$latest" -- "${RULES_DIRS[@]}" | tail -20
  echo "review the diff, then set RULES_COMMIT=$latest and run make scan"
  exit
fi

semgrep scan --config "$tmp/rules" --error .
qlty check --all
shellcheck Scripts/*.sh Tests/UI/*.sh
# Two different surfaces: history catches a secret that was committed then
# deleted (still leaked), the tree catches one in a file not yet committed.
# Scope history to publishable refs + HEAD (preserving gitleaks's default
# --full-history and --diff-filter=tuxdb) so tool-private checkpoints
# (refs/t3/*) and local stashes are excluded while unpushed branches stay
# covered.
gitleaks git . -v --redact --log-opts="--full-history --branches --tags --remotes HEAD --diff-filter=tuxdb"
gitleaks dir . -v --redact
