#!/usr/bin/env bash
# Publish a release from this machine — the exception for a Release run that got
# no macOS runner and therefore ran no step (release.yml is the normal path).
#
# Usage: make release-local [CONFIRM=<tag>]
#   without CONFIRM it prints the tag, notes and asset and publishes nothing.
#
# Hard to use by accident on purpose: it refuses unless HEAD is origin/main, the
# tree is clean, and the newest Release run for HEAD failed or was cancelled with
# zero steps run. There is no override flag.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "release-local: $1" >&2; exit 1; }
x1f=$'\x1f'

# --- (a) environment ---------------------------------------------------------
[ "$(uname -s)" = Darwin ] || die "release-local is macOS-only."
command -v gh >/dev/null 2>&1 || die "gh is not installed."
gh auth status >/dev/null 2>&1 || die "gh is not signed in; run: gh auth login"
[ -z "$(git status --porcelain --untracked-files=all)" ] \
  || die "working tree is not clean: commit or stash, then fetch and release again."
git fetch --tags --quiet origin
head_sha=$(git rev-parse HEAD)
git rev-parse -q --verify refs/remotes/origin/main >/dev/null || die "no origin/main."
[ "$head_sha" = "$(git rev-parse refs/remotes/origin/main)" ] \
  || die "HEAD is not origin/main: this script only publishes what main already has."

# --- (b) the exception -------------------------------------------------------
# Allowed only for a run that never got a runner: no run, a run still in flight,
# a run that succeeded, or one that ran any step all mean the normal path owns
# this release.
check_exception() {
    slug=$(gh repo view --json nameWithOwner -q .nameWithOwner)
    run_line=$(gh run list --repo "$slug" --workflow release.yml --commit "$head_sha" \
        --json databaseId,status,conclusion \
        -q 'if length == 0 then "" else "\(.[0].databaseId)|\(.[0].status)|\(.[0].conclusion)" end')
    IFS='|' read -r run_id run_status run_conclusion <<<"${run_line:-}"
    [ -n "$run_id" ] || die "no Release run for HEAD: nothing shows a runner was missed."
    [ "$run_status" = completed ] \
        || die "Release run $run_id is $run_status, not completed: a second release would race it."
    case "$run_conclusion" in
        success) die "Release run $run_id succeeded: release.yml already published this." ;;
        failure | cancelled) ;;
        *) die "Release run $run_id ended '$run_conclusion': not the no-runner exception." ;;
    esac
    steps=$(gh api "repos/$slug/actions/runs/$run_id/jobs" \
        -q '[.jobs[].steps | length] | add // 0')
    [ "$steps" -eq 0 ] \
        || die "Release run $run_id ran $steps steps: a real failure, not a missing runner."
    pending=$(gh run list --repo "$slug" --workflow release-rerun.yml --branch main \
        --json status \
        -q '[.[] | select(.status == "queued" or .status == "in_progress")] | length')
    [ "$pending" -eq 0 ] \
        || die "$pending release-rerun.yml run(s) in flight for main: they may rerun the release."
}
check_exception

# --- (c) version from Conventional Commits -----------------------------------
latest=$(git tag --list 'v*' --sort=-v:refname | head -1)
[ -n "$latest" ] || die "no vX.Y.Z tag to bump from."
commits=$(git log --no-merges --format='%s%x1f%h' "$latest..HEAD")
bump=""; breaking_entries=(); feat_entries=(); fix_entries=()
# Conventional subjects: type, optional (scope), optional ! before the colon.
re_breaking='^[a-zA-Z]+(\([^)]*\))?!:'
re_feat='^feat(\([^)]*\))?:'
re_fix='^(fix|perf)(\([^)]*\))?:'
while IFS=$'\x1f' read -r subject sha; do
    if [[ "$subject" =~ $re_breaking ]]; then
        bump=major
        breaking_entries+=("$sha$x1f$subject")
    elif [[ "$subject" =~ $re_feat ]]; then
        [ "$bump" = major ] || bump=minor
        feat_entries+=("$sha$x1f$subject")
    elif [[ "$subject" =~ $re_fix ]]; then
        case "$bump" in major | minor) ;; *) bump='patch' ;; esac
        fix_entries+=("$sha$x1f$subject")
    fi
done <<<"$commits"
if [ -n "$(git log --no-merges --format='%h' --grep='BREAKING CHANGE' "$latest..HEAD")" ]; then
    bump=major
fi
case "$bump" in
    major) IFS=. read -r maj min pat <<<"${latest#v}"; tag=v$((maj + 1)).0.0 ;;
    minor) IFS=. read -r maj min pat <<<"${latest#v}"; tag=v$maj.$((min + 1)).0 ;;
    patch) IFS=. read -r maj min pat <<<"${latest#v}"; tag=v$maj.$min.$((pat + 1)) ;;
    *) die "nothing to release: no feat/fix/perf/breaking commit since $latest." ;;
esac
git rev-parse -q --verify "refs/tags/$tag" >/dev/null \
  && die "tag $tag already exists."
gh release view "$tag" >/dev/null 2>&1 \
  && die "release $tag already exists (drafts included)."
if [ -n "${CONFIRM:-}" ] && [ "$CONFIRM" != "$tag" ]; then
    die "CONFIRM=$CONFIRM is not the computed tag $tag."
fi

# --- (d) notes, in the shape the existing releases use -----------------------
emit_list() { # heading, "sha<US>subject"...
    local heading="$1"; shift
    [ "$#" -gt 0 ] || return 0
    printf '\n### %s\n\n' "$heading"
    local entry subject sha
    for entry in "$@"; do
        IFS=$'\x1f' read -r sha subject <<<"$entry"
        subject="${subject#*: }" # the heading already says the type
        printf '* %s ([%s](https://github.com/%s/commit/%s))\n' \
            "$subject" "${sha:0:7}" "$slug" "$sha"
    done
}
notes_file=$(mktemp)
{
    printf '## [%s](https://github.com/%s/compare/%s...%s) (%s)\n\n' \
        "${tag#v}" "$slug" "$latest" "$tag" "$(date +%F)"
    emit_list "⚠ BREAKING CHANGES" ${breaking_entries[@]+"${breaking_entries[@]}"}
    emit_list "Features" ${feat_entries[@]+"${feat_entries[@]}"}
    emit_list "Bug Fixes" ${fix_entries[@]+"${fix_entries[@]}"}
} >"$notes_file"

# --- (e) the same gates the workflow runs ------------------------------------
make verify

# --- (f) build ---------------------------------------------------------------
bash Scripts/release-publish.sh build "$tag"

# --- (g) preview, unless CONFIRM names this tag ------------------------------
echo "release-local: would publish $tag"
echo
cat "$notes_file"
echo
zip_path="dist/SplashControl-$tag.zip"
echo "asset: $zip_path"
echo "sha256: $(cut -d ' ' -f1 "$zip_path.sha256")"
echo
if [ "${CONFIRM:-}" != "$tag" ]; then
    echo "Nothing published. Publish with: make release-local CONFIRM=$tag"
    exit 0
fi

# --- (h) publish -------------------------------------------------------------
# The guard runs again: minutes have passed since the checks above.
check_exception
bash Scripts/release-publish.sh draft "$tag" "$notes_file" "$head_sha"
bash Scripts/release-publish.sh upload "$tag"
bash Scripts/release-publish.sh publish "$tag"
rm -rf verify-assets # left by the upload phase; it would make the tree dirty

# The cask is last and separate: the release itself is already live by now.
sha256=$(cut -d ' ' -f1 "$zip_path.sha256")
bash Scripts/render-cask.sh "$tag" "$sha256"
tap=$(mktemp -d)
git clone --quiet https://github.com/vlewin/tap "$tap/tap"
mkdir -p "$tap/tap/Casks"
cp "dist/SplashControl-$tag.cask" "$tap/tap/Casks/splash-control.rb"
git -C "$tap/tap" add Casks/splash-control.rb
if git -C "$tap/tap" diff --cached --quiet; then
    echo "Cask already at $tag; nothing to push."
else
    git -C "$tap/tap" commit -q -m "splash-control: $tag"
    if ! git -C "$tap/tap" push -q origin HEAD:main; then
        echo "release $tag IS published; only the cask push failed." >&2
        echo "Finish by hand: bash Scripts/render-cask.sh $tag $sha256, then copy" >&2
        echo "dist/SplashControl-$tag.cask over Casks/splash-control.rb in vlewin/tap." >&2
        exit 1
    fi
    echo "Cask pushed to vlewin/tap."
fi