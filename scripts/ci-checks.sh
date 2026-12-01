#!/usr/bin/env bash
# Runs Lanewise's diagnostic scenes and renders every snapshot scene with the preview's sample data.
# Usage: scripts/ci-checks.sh [output directory]   (after `swift build`)
#
# A diagnostic line that starts with FAIL fails the script. A few diagnostics read this Mac (global
# hotkeys, saved settings) or need OP.GG; those are listed in ALLOWED and only reported.
set -uo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-build/checks}"
BIN="$(swift build --show-bin-path)/Lanewise"
[[ -x "$BIN" ]] || { echo "error: $BIN is missing (run swift build first)" >&2; exit 1; }
mkdir -p "$OUT/screens"

# macOS has no timeout(1); a scene that hangs is stopped after this many seconds.
LIMIT=150
run() { perl -e 'alarm shift; exec @ARGV or exit 127' "$LIMIT" "$BIN" "$@"; }

DIAGNOSTICS=(mode-test decode-test opgg-test session-test grade-test objective-test discord-test timer-test window-sizing tab-stress lookup-test)
SCENES=(overview history history-detail history-timeline lookup lookup-opgg lookup-states pool progress
        champions champions-search draft draft-noslot pickboard situational probuilds players players-inspector plan plan-loading scoreboard
        settings settings-general overlays overlays-aram loading loading-aram menubar tilt)
# Checks that depend on the machine rather than the code.
ALLOWED='in-game hotkeys|settings:'

failed=0
for scene in "${DIAGNOSTICS[@]}"; do
    echo "::group::$scene"
    run --snapshot "$OUT/$scene.png" --scene "$scene" 2>&1 | tee "$OUT/$scene.log"
    status=${PIPESTATUS[0]}
    echo "::endgroup::"
    if [[ $status -ne 0 ]]; then echo "FAILED $scene: exit status $status"; failed=1; fi
    if grep -E '^FAIL' "$OUT/$scene.log" | grep -Ev "$ALLOWED" >/dev/null; then
        echo "FAILED $scene:"; grep -E '^FAIL' "$OUT/$scene.log" | grep -Ev "$ALLOWED"; failed=1
    fi
done

for scene in "${SCENES[@]}"; do
    for appearance in dark light; do
        file="$OUT/screens/$scene-$appearance.png"
        run --snapshot "$file" --scene "$scene" --appearance "$appearance" >"$OUT/$scene-$appearance.log" 2>&1
        status=$?
        if [[ $status -ne 0 || ! -s "$file" ]]; then
            echo "FAILED scene $scene ($appearance): exit status $status, $( [[ -s "$file" ]] && echo "image written" || echo "no image" )"
            tail -5 "$OUT/$scene-$appearance.log"
            failed=1
        elif grep -E '^FAIL' "$OUT/$scene-$appearance.log" | grep -Ev "$ALLOWED" >/dev/null; then
            # A few scenes print checks of their own while they render (tilt).
            echo "FAILED scene $scene ($appearance):"; grep -E '^FAIL' "$OUT/$scene-$appearance.log" | grep -Ev "$ALLOWED"
            failed=1
        else
            echo "rendered $scene ($appearance)"
        fi
    done
done

exit $failed
