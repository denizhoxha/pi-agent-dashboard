#!/usr/bin/env bash
# Retake the App Store screenshots from the built-in demo (Midnight, light mode).
# Run after visible UI changes, review the PNGs, commit them in a PR; 07-production.sh
# uploads whatever is committed in ios/AppStore/screenshots/.
#   ios/ops/screenshots.sh
# Override simulators with PI_SHOT_IPHONE / PI_SHOT_IPAD (6.9" iPhone, 13" iPad).
# RESULT: SCREENSHOTS_UPDATED | ERROR
. "$(dirname "$0")/lib.sh"

need_tools
cd "$REPO/ios"
IPHONE="${PI_SHOT_IPHONE:-iPhone 18 Pro Max}"
IPAD="${PI_SHOT_IPAD:-iPad Pro 13-inch (M5)}"
BUNDLE=com.gitrealm.pimobile

say "Building the Debug app for the simulator (demo launch arguments are Debug-only)"
xcodegen generate --quiet
xcodebuild build -project PiDashboard.xcodeproj -scheme PiDashboard -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/DerivedData-shots" >"$OUT/shots-build.log" 2>&1 \
  || die "simulator build failed — see ios/ops/out/shots-build.log"
APP="$(ls -d "$WORK"/DerivedData-shots/Build/Products/Debug-iphonesimulator/*.app | head -1)"

udid_of() {
  xcrun simctl list devices available -j \
    | jq -r --arg n "$1" '[.devices[][] | select(.name==$n)][0].udid // empty'
}

shoot() {  # device-name target-dir "file|launch args" ...
  local name="$1" dir="$2"; shift 2
  local id; id="$(udid_of "$name")"; [ -n "$id" ] || die "simulator '$name' is not installed"
  say "$name → AppStore/$dir"
  xcrun simctl boot "$id" 2>/dev/null || true
  xcrun simctl bootstatus "$id" -b >/dev/null
  xcrun simctl ui "$id" appearance light
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4 --dataNetwork wifi
  xcrun simctl uninstall "$id" "$BUNDLE" 2>/dev/null || true
  xcrun simctl install "$id" "$APP"
  mkdir -p "AppStore/$dir"
  local spec file launch
  for spec in "$@"; do
    file="${spec%%|*}"; launch="${spec#*|}"
    xcrun simctl terminate "$id" "$BUNDLE" 2>/dev/null || true
    # shellcheck disable=SC2086
    xcrun simctl launch "$id" "$BUNDLE" $launch >/dev/null
    sleep "${PI_SHOT_WAIT:-5}"
    xcrun simctl io "$id" screenshot "$WORK/$file" >/dev/null 2>&1
    cp "$WORK/$file" "AppStore/$dir/$file"
    echo "   $file"
  done
  xcrun simctl status_bar "$id" clear
}

shoot "$IPHONE" screenshots/iphone-6.9 \
  "5-pair.png|" \
  "1-sessions.png|-PiDemo" \
  "2-answer.png|-PiDemo -PiOpen demo-dark-mode" \
  "3-live.png|-PiDemo -PiOpen demo-flaky-test" \
  "4-question.png|-PiDemo -PiOpen demo-release-notes"
shoot "$IPAD" screenshots/ipad-13 \
  "1-answer.png|-PiDemo -PiOpen demo-dark-mode" \
  "2-live.png|-PiDemo -PiOpen demo-flaky-test" \
  "3-question.png|-PiDemo -PiOpen demo-release-notes"

git -C "$REPO" status --short -- ios/AppStore/screenshots
result SCREENSHOTS_UPDATED
