#!/usr/bin/env bash
# Prints the in-app release notes for a version as a Markdown list: scripts/release-notes.sh 1.3.0
# (The app's notes call 1.3.0 "1.3"; both spellings are looked for.)
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?usage: release-notes.sh <version>}"
short="${version%.0}"
awk -v full="(\"$version\", [" -v brief="(\"$short\", [" '
    index($0, full) || index($0, brief) { on = 1; next }
    on && /^[[:space:]]*\]\),/ { exit }
    on {
        line = $0
        sub(/^[[:space:]]*"/, "", line)
        sub(/",?[[:space:]]*$/, "", line)
        gsub(/\\"/, "\"", line)
        if (line != "") print "- " line
    }
' Sources/Lanewise/Views/OverviewAndSettings.swift
