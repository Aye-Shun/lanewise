#!/usr/bin/env bash
# Publishes build/Lanewise.zip as the GitHub release of the app's version, unless that version already has one.
# The app's Update button installs the latest release, so this is what delivers a new version to everyone.
# Run by GitHub Actions when main changes (needs GH_TOKEN and GITHUB_REPOSITORY); DRY_RUN=1 only says what it would do.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\([^<]*\)<\/string>.*/\1/p' scripts/build-app.sh)
[[ -n "$version" ]] || { echo "error: no version in scripts/build-app.sh" >&2; exit 1; }
tag="v$version"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"

if gh api "repos/$repo/releases/tags/$tag" >/dev/null 2>&1; then
    echo "$tag is already released; nothing to do."
    exit 0
fi

notes=$(scripts/release-notes.sh "$version")
[[ -n "$notes" ]] || notes="- See Help → Lanewise Release Notes in the app."

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    echo "Would release $tag from ${GITHUB_SHA:-HEAD} with build/Lanewise.zip and these notes:"
    echo "$notes"
    exit 0
fi

[[ -s build/Lanewise.zip ]] || { echo "error: build/Lanewise.zip is missing" >&2; exit 1; }
gh release create "$tag" build/Lanewise.zip --repo "$repo" --target "${GITHUB_SHA:?GITHUB_SHA is not set}" \
    --title "Lanewise $version" --notes "$notes"
echo "Released $tag."
