#!/usr/bin/env bash
# Uses the shipped iPhone and iPad code on new simulators: first launch, share sheet, pins, widgets, deletion. Look at every picture.
# Run on the Mini: sane-sim-run --book 60 saneclip-ios-release-check -- scripts/ios_release_check.sh
# Add iphone or ipad to try one of them. Only a run of both can clear a release.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root="$PWD/outputs/customer-ui/ios-release"
out="$root/$(date -u +%Y%m%dT%H%M%SZ)"
derived="$PWD/outputs/build.noindex/ios-release-check"
mkdir -p "$out"
[[ -z "$(git status --porcelain)" ]] || { echo "Commit first: the proof names one commit" >&2; exit 1; }
runtime="$(xcrun simctl list runtimes available | awk '/^iOS/ {print $NF}' | tail -1)"

# Release-AppStore code, signed for the simulator only.
nice -n 10 xcodebuild build-for-testing -quiet -project SaneClip.xcodeproj -scheme SaneClipIOS -configuration Release-AppStore \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$derived" ARCHS=arm64 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= >"$out/build.log" 2>&1 \
  || { tail -30 "$out/build.log" >&2; exit 1; }

# The Mini stops a job that keeps every core busy for 90 seconds. The build, a simulator's start and the tests
# would run together past that, so let the Mini go quiet between them.
settle() {
  for _ in {1..30}; do
    top -l 2 -n 0 -s 3 | awk '/CPU usage/ {for (i = 2; i <= NF; i++) if ($i ~ /^idle/) v = $(i-1)} END {exit !(v+0 >= 60)}' && return
    sleep 3
  done
}

udid=""
trap 'rm -f "$root/picture-folder.txt"; [[ -z "$udid" ]] || xcrun simctl delete "$udid" >/dev/null 2>&1 || true' EXIT
results=()
for device in iphone:iPhone-17-Pro-Max ipad:iPad-Pro-13-inch-M5-12GB; do
  name="${device%%:*}"
  [[ $# -eq 0 || "$1" == "$name" ]] || continue
  mkdir "$out/$name"
  # A first start can overload the Mini. A simulator made earlier under this name is reused and kept, without its SaneClip data.
  kept="$(xcrun simctl list devices available | sed -nE "s/^ *SaneClip check $name \(([0-9A-F-]{36})\).*/\1/p" | head -1)"
  [[ -n "$kept" ]] ||
    udid="$(xcrun simctl create "SaneClip check $name" "com.apple.CoreSimulator.SimDeviceType.${device#*:}" "$runtime")"
  id="${kept:-$udid}"
  settle
  xcrun simctl boot "$id"
  xcrun simctl bootstatus "$id" >/dev/null 2>&1
  xcrun simctl uninstall "$id" com.saneclip.app 2>/dev/null || true
  settle
  rc=0
  echo "$out/$name" >"$root/picture-folder.txt"
  nice -n 10 xcodebuild test-without-building \
    -project SaneClip.xcodeproj -scheme SaneClipIOS -configuration Release-AppStore -destination "id=$id" \
    -derivedDataPath "$derived" >"$out/$name/test.log" 2>&1 || rc=$?
  grep -E "error:|Test Case.*(passed|failed|skipped)|Executed" "$out/$name/test.log" || true
  results+=("$name=$rc")
  xcrun simctl shutdown "$id" >/dev/null 2>&1 || true
  [[ -z "$udid" ]] || xcrun simctl delete "$udid"
  udid=""
done

python3 -I scripts/ios_release_proof.py "$out" \
  "$derived/Build/Products/Release-AppStore-iphonesimulator/SaneClip.app" "$(git rev-parse HEAD)" "${results[@]}"
