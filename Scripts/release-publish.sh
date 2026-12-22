#!/usr/bin/env bash
# The publishing half of the Release workflow, split into phases so each
# workflow step stays its own step and release-local.sh can run them one at a
# time. Behaviour is the workflow's, unchanged.
#
# Usage: Scripts/release-publish.sh <phase> <tag> [notes-file] [commit-sha]
#   build    <tag>                     stamp, verify and zip dist/Splash.app
#   draft    <tag> <notes-file> <sha>  draft release from a notes file
#   upload   <tag>                     upload assets, verify the download
#   publish  <tag>                     point of no return
set -euo pipefail
cd "$(dirname "$0")/.."

phase="${1:?Usage: release-publish.sh <build|draft|upload|publish> <tag> [notes-file] [commit-sha]}"
tag="${2:?Usage: release-publish.sh <phase> <tag>}"
notes="${3:-}"
target="${4:-}"

build() {
    bash Scripts/make-app.sh "$tag"

    # The built bundle is the only place the version is written, so it is the
    # only thing worth checking. Resources/Info.plist is a placeholder.
    EXPECTED="${tag#v}"
    STAMPED=$(defaults read "$PWD/dist/Splash.app/Contents/Info.plist" CFBundleShortVersionString)
    if [ "$STAMPED" != "$EXPECTED" ]; then
        echo "release version mismatch: bundle has '$STAMPED', expected '$EXPECTED'" >&2
        exit 1
    fi

    # Structural only: the ad-hoc seal matches the files in the bundle.
    # Proves an intact assembly, not who assembled it.
    codesign --verify --deep --strict dist/Splash.app

    # Asset names carry the tag verbatim ("v" included): the upload step and
    # render-cask.sh both look for SplashControl-<tag>.zip.
    cd dist
    rm -f "SplashControl-$tag.zip" "SplashControl-$tag.zip.sha256"
    zip -r "SplashControl-$tag.zip" Splash.app >/dev/null
    shasum -a 256 "SplashControl-$tag.zip" >"SplashControl-$tag.zip.sha256"
}

# Draft first: nothing is immutable until publish.
draft() {
    gh release create "$tag" --draft \
        --target "$target" \
        --title "Release $tag" \
        --notes-file "$notes"
}

upload() {
    gh release upload "$tag" \
        "dist/SplashControl-$tag.zip" \
        "dist/SplashControl-$tag.zip.sha256" \
        --clobber
    rm -rf verify-assets && mkdir verify-assets
    gh release download "$tag" --dir verify-assets
    (cd verify-assets && shasum -a 256 -c "SplashControl-$tag.zip.sha256")
}

# Publishing is the point of no return: from here the tag is locked and
# /releases/latest starts returning it, which is what the app polls.
publish() {
    gh release edit "$tag" --draft=false --latest
}

case "$phase" in
    build) build ;;
    draft) draft ;;
    upload) upload ;;
    publish) publish ;;
    *) echo "release-publish: unknown phase '$phase'" >&2; exit 1 ;;
esac