#!/usr/bin/env bash
# Explicit opt-in. Default background mode leaves user's foreground unchanged.
# --foreground creates a disposable window for 2–4 seconds and restores focus
# only if the fixture is still foreground. Never registers the real Finder X.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODE="${1:---background}"
[[ "$MODE" == "--background" || "$MODE" == "--foreground" ]] || exit 2
SDK="$(xcrun --show-sdk-path)"
SDK_VERSION="$(xcrun --show-sdk-version)"
python3 - "$SDK_VERSION" <<'PYSDK'
import sys
if tuple(map(int, sys.argv[1].split(".")[:2])) < (27,3):
    raise SystemExit("Native fixture requires macOS 27.3+ SDK")
PYSDK
UUID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
ID="com.local.FinderX.IslandQA.$UUID"
PARENT="$HOME/Applications"
mkdir -p "$PARENT"
APP="$PARENT/FinderX-IslandQA-$UUID.app"
EXT="$APP/Contents/PlugIns/FinderXLiveActivity.appex"
RESULT="$(mktemp /tmp/finderx-island-native-result.XXXXXX)"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanup() {
    pluginkit -r "$EXT" >/dev/null 2>&1 || true
    "$LSREG" -u "$APP" >/dev/null 2>&1 || true
    rm -rf "$APP"
}
trap cleanup EXIT
mkdir -p "$APP/Contents/MacOS" "$EXT/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleExecutable</key><string>FixtureHost</string>
<key>CFBundleName</key><string>Finder X Island QA</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>0.7.0</string>
<key>CFBundleShortVersionString</key><string>0.7.0</string>
<key>LSMinimumSystemVersion</key><string>27.3</string>
<key>NSSupportsLiveActivities</key><true/>
</dict></plist>
PLIST
cp "$ROOT/Extensions/LiveActivity/Info.plist" "$EXT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID.LiveActivity" "$EXT/Contents/Info.plist"
COMMON=(-swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx27.3" -sdk "$SDK" -module-name FinderX -D FINDERX_NATIVE_ACTIVITYKIT)
swiftc "${COMMON[@]}" -application-extension "$ROOT/Models/NativeIslandActivityAttributes.swift" "$ROOT/Extensions/LiveActivity/LiveActivityWidget.swift" -o "$EXT/Contents/MacOS/FinderXLiveActivity"
swiftc "${COMMON[@]}" "$ROOT/Models/IslandPresentationPolicy.swift" "$ROOT/Models/NativeIslandActivityAttributes.swift" "$ROOT/Services/NativeIslandProgressCoordinator.swift" "$ROOT/Tests/Fixtures/NativeIslandFixtureHost.swift" -o "$APP/Contents/MacOS/FixtureHost"
codesign --force --sign - --entitlements "$ROOT/Extensions/LiveActivity/LiveActivity.entitlements" "$EXT"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$LSREG" -f "$APP"
pluginkit -a "$EXT"
pluginkit -m -i "$ID.LiveActivity"
sleep 0.7
"$APP/Contents/MacOS/FixtureHost" "$MODE" "$RESULT" &
PID=$!
for _ in $(seq 1 100); do
    if ! kill -0 "$PID" 2>/dev/null; then break; fi
    sleep 0.1
done
if kill -0 "$PID" 2>/dev/null; then kill -TERM "$PID"; fi
wait "$PID" || true
cat "$RESULT"
printf '\n'
grep -q 'done=true' "$RESULT"
rm -f "$RESULT"
