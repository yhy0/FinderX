#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXEC_NAME="FinderX"
DISPLAY_NAME="Finder X"
APP_BUNDLE="$PROJECT_DIR/$DISPLAY_NAME.app"
SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
LOCAL_TAG="$(git -C "$PROJECT_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"
APP_VERSION="${APP_VERSION:-${LOCAL_TAG#v}}"
APP_VERSION="${APP_VERSION:-0.0.0}"
UNIVERSAL="${UNIVERSAL:-0}"
ICON_SRC="$PROJECT_DIR/Resources/AppIcon.png"

cd "$PROJECT_DIR"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp -R "$PROJECT_DIR/Resources/CodeHighlight" "$APP_BUNDLE/Contents/Resources/"

SWIFT_FILES=()
while IFS= read -r file; do
    SWIFT_FILES+=("$file")
done < <(find "$PROJECT_DIR" -maxdepth 3 -name "*.swift" -not -path "*/.build/*" -not -path "*/Tests/*" -not -name "Package.swift" | sort)

compile_arch() {
    local target_arch="$1"
    local output_bin="$2"
    swiftc \
        -O \
        -swift-version 5 \
        -target "${target_arch}-apple-macosx13.0" \
        -sdk "$SDK_PATH" \
        -framework AppKit \
        -framework QuickLookUI \
        -framework JavaScriptCore \
        -framework UniformTypeIdentifiers \
        -o "$output_bin" \
        "${SWIFT_FILES[@]}"
}

if [[ "$UNIVERSAL" == "1" ]]; then
    echo "Building $DISPLAY_NAME v${APP_VERSION} (universal arm64 + x86_64)..."
    TMP_DIR="$(mktemp -d)"
    compile_arch "arm64" "$TMP_DIR/${EXEC_NAME}-arm64"
    compile_arch "x86_64" "$TMP_DIR/${EXEC_NAME}-x86_64"
    lipo -create "$TMP_DIR/${EXEC_NAME}-arm64" "$TMP_DIR/${EXEC_NAME}-x86_64" -output "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
    rm -rf "$TMP_DIR"
else
    echo "Building $DISPLAY_NAME v${APP_VERSION} (native $ARCH release)..."
    compile_arch "$ARCH" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
fi

# Generate multi-resolution macOS .icns from Resources/AppIcon.png if present
ICON_PLIST_ENTRY=""
if [[ -f "$ICON_SRC" ]]; then
    echo "Generating AppIcon.icns..."
    ICONSET_ROOT="$(mktemp -d)"
    ICONSET_DIR="$ICONSET_ROOT/AppIcon.iconset"
    mkdir -p "$ICONSET_DIR"
    for sz in 16 32 128 256 512; do
        sips -s format png -z "$sz" "$sz" "$ICON_SRC" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
        sz2=$((sz * 2))
        sips -s format png -z "$sz2" "$sz2" "$ICON_SRC" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
    done
    if iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns" 2>/dev/null; then
        ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
    else
        # Fallback: copy PNG directly as AppIcon.png (macOS 11+ supports PNG icon in Info.plist)
        cp "$ICON_SRC" "$APP_BUNDLE/Contents/Resources/AppIcon.png"
        ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon.png</string>"
    fi
    rm -rf "$ICONSET_ROOT"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>FinderX</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.FinderX</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Finder X</string>
    <key>CFBundleDisplayName</key>
    <string>Finder X</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Finder X 需要访达自动化权限来打开废纸篓，并在使用自定义右键菜单时识别当前文件夹。</string>
${ICON_PLIST_ENTRY}
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Folder</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

codesign --force --sign - "$APP_BUNDLE"
codesign --verify --strict "$APP_BUNDLE"

echo "Done! App bundle created at: $APP_BUNDLE"
echo "You can double-click 'Finder X.app' or drag it into /Applications."
