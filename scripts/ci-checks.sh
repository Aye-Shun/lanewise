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

DIAGNOSTICS=(mode-test decode-test opgg-test session-test grade-test objective-test discord-test update-test timer-test window-sizing tab-stress lookup-test)
SCENES=(overview history history-detail history-timeline lookup lookup-opgg lookup-lobby lookup-states pool progress
        champions champions-search champions-aram tft tft-search tft-units tft-items draft draft-noslot pickboard situational probuilds players
        players-inspector plan plan-loading scoreboard settings settings-general overlays overlays-aram overlays-item loading loading-aram menubar tilt)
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

# The updater's install step, on throwaway bundles: an "installed" 0.9.0 is replaced from a zipped 9.9.9, a copy
# changed after signing is refused, and so is one this Mac would be too old for. The script that reopens the app is
# run with a stand-in for `open`: a new version that won't open is swapped back for the old one. Nothing outside $OUT
# and a temporary folder is touched.
echo "::group::update-install-test"
UPDATE="$OUT/update-install"
rm -rf "$UPDATE"
make_app() {  # make_app <folder> <version>
    local app="$1/Lanewise.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$BIN" "$app/Contents/MacOS/Lanewise"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Lanewise</string>
    <key>CFBundleIdentifier</key><string>local.lanewise.app</string>
    <key>CFBundleExecutable</key><string>Lanewise</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$2</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict>
</plist>
PLIST
    codesign --force --sign - "$app" >/dev/null 2>&1
}
make_app "$UPDATE/installed" 0.9.0
make_app "$UPDATE/new" 9.9.9
make_app "$UPDATE/changed" 9.9.9
printf 'x' >> "$UPDATE/changed/Lanewise.app/Contents/MacOS/Lanewise"
ditto -c -k --keepParent "$UPDATE/new/Lanewise.app" "$UPDATE/Lanewise.zip"
ditto -c -k --keepParent "$UPDATE/changed/Lanewise.app" "$UPDATE/Changed.zip"
run --snapshot "$OUT/update-install-test.png" --scene update-install-test --zip "$UPDATE/Lanewise.zip" \
    --bad-zip "$UPDATE/Changed.zip" --target "$UPDATE/installed/Lanewise.app" 2>&1 | tee "$OUT/update-install-test.log"
status=${PIPESTATUS[0]}
echo "::endgroup::"
if [[ $status -ne 0 ]]; then echo "FAILED update-install-test: exit status $status"; failed=1; fi
if grep -E '^FAIL' "$OUT/update-install-test.log" >/dev/null; then
    echo "FAILED update-install-test:"; grep -E '^FAIL' "$OUT/update-install-test.log"; failed=1
fi
# Seven checks must have run: a scene that printed nothing proves nothing.
if [[ $(grep -cE '^ok  ' "$OUT/update-install-test.log") -lt 7 ]]; then echo "FAILED update-install-test: fewer than 7 checks ran"; failed=1; fi
rm -rf "$UPDATE"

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
