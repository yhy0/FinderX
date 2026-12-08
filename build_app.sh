#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXEC_NAME="FinderX"
DISPLAY_NAME="Finder X"
APP_BUNDLE="$PROJECT_DIR/$DISPLAY_NAME.app"
SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
EXACT_TAG="$(git -C "$PROJECT_DIR" describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null || true)"
APP_VERSION="${APP_VERSION:-${EXACT_TAG#v}}"
APP_VERSION="${APP_VERSION:-0.4.1}"
UNIVERSAL="${UNIVERSAL:-0}"
ICON_SRC="$PROJECT_DIR/Resources/AppIcon.png"
QL_NAME="FinderXQuickLookPreview"
QL_SOURCE="$PROJECT_DIR/Extensions/QuickLookPreview"
QL_BUNDLE="$APP_BUNDLE/Contents/PlugIns/$QL_NAME.appex"
MD_NAME="FinderXMarkdownPreview"
MD_SOURCE="$PROJECT_DIR/Extensions/MarkdownQuickLook"
MD_BUNDLE="$APP_BUNDLE/Contents/PlugIns/$MD_NAME.appex"
FS_NAME="FinderXFinderSync"
FS_SOURCE="$PROJECT_DIR/Extensions/FinderSync"
FS_BUNDLE="$APP_BUNDLE/Contents/PlugIns/$FS_NAME.appex"

cd "$PROJECT_DIR"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp -R "$PROJECT_DIR/Resources/CodeHighlight" "$PROJECT_DIR/Resources/Markdown" "$APP_BUNDLE/Contents/Resources/"
cp -R "$PROJECT_DIR/Resources/zh_CN.lproj" "$APP_BUNDLE/Contents/Resources/"

prepare_extension() {
    local bundle="$1"
    local source="$2"
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
    cp -R "$PROJECT_DIR/Resources/CodeHighlight" "$bundle/Contents/Resources/"
    cp "$source/Info.plist" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_VERSION" "$bundle/Contents/Info.plist"
}

prepare_extension "$QL_BUNDLE" "$QL_SOURCE"
prepare_extension "$MD_BUNDLE" "$MD_SOURCE"
cp -R "$PROJECT_DIR/Resources/Markdown" "$MD_BUNDLE/Contents/Resources/"
mkdir -p "$FS_BUNDLE/Contents/MacOS"
cp "$FS_SOURCE/Info.plist" "$FS_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$FS_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_VERSION" "$FS_BUNDLE/Contents/Info.plist"

SWIFT_FILES=()
while IFS= read -r file; do
    SWIFT_FILES+=("$file")
done < <(find "$PROJECT_DIR" -maxdepth 3 -name "*.swift" -not -path "*/.build/*" -not -path "*/Tests/*" -not -path "$PROJECT_DIR/Extensions/*" -not -name "Package.swift" | sort)

compile_arch() {
    local target_arch="$1"
    local output_bin="$2"
    shift 2
    swiftc \
        -O \
        -swift-version 5 \
        -target "${target_arch}-apple-macosx13.0" \
        -sdk "$SDK_PATH" \
        -framework AppKit \
        -framework ImageIO \
        -framework QuickLookUI \
        -framework QuickLookThumbnailing \
        -framework JavaScriptCore \
        -framework UniformTypeIdentifiers \
        -o "$output_bin" \
        "$@"
}

compile_binary() {
    local output_bin="$1"
    shift
    if [[ "$UNIVERSAL" == "1" ]]; then
        local name="${output_bin##*/}"
        compile_arch arm64 "$TMP_DIR/$name-arm64" "$@"
        compile_arch x86_64 "$TMP_DIR/$name-x86_64" "$@"
        lipo -create "$TMP_DIR/$name-arm64" "$TMP_DIR/$name-x86_64" -output "$output_bin"
    else
        compile_arch "$ARCH" "$output_bin" "$@"
    fi
}

EXTENSION_ARGS=(
    -parse-as-library
    -application-extension
    -Xlinker -e -Xlinker _NSExtensionMain
    "$PROJECT_DIR/Services/CodeHighlighter.swift"
)

if [[ "$UNIVERSAL" == "1" ]]; then
    echo "Building $DISPLAY_NAME v${APP_VERSION} (universal arm64 + x86_64)..."
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
else
    echo "Building $DISPLAY_NAME v${APP_VERSION} (native $ARCH release)..."
fi

compile_binary "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME" -framework WebKit -framework Security -framework ServiceManagement -framework FinderSync -framework IOKit -I "$PROJECT_DIR/CArchive" -I "$PROJECT_DIR/CNVMeSMART" -larchive "${SWIFT_FILES[@]}"
mkdir -p "$APP_BUNDLE/Contents/Helpers"
clang -O2 -arch "$ARCH" -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" -framework CoreFoundation -framework IOKit -I "$PROJECT_DIR/CNVMeSMART" "$PROJECT_DIR/CNVMeSMART/fan_helper.c" -o "$APP_BUNDLE/Contents/Helpers/FinderXFanHelper"
compile_binary "$QL_BUNDLE/Contents/MacOS/$QL_NAME" -module-name "$QL_NAME" "${EXTENSION_ARGS[@]}" \
    "$PROJECT_DIR/Views/CodePreviewText.swift" "$QL_SOURCE/PreviewViewController.swift"
compile_binary "$MD_BUNDLE/Contents/MacOS/$MD_NAME" -module-name "$MD_NAME" "${EXTENSION_ARGS[@]}" \
    "$PROJECT_DIR/Services/MarkdownPreview.swift" "$MD_SOURCE/PreviewProvider.swift"
compile_binary "$FS_BUNDLE/Contents/MacOS/$FS_NAME" -module-name "$FS_NAME" \
    -parse-as-library -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
    -framework FinderSync "$FS_SOURCE/FinderSync.swift"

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
    <string>Finder X 需要访达自动化权限来显示原生简介、打开废纸篓，并在使用自定义右键菜单时识别当前文件夹。</string>
${ICON_PLIST_ENTRY}
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict>
                <key>default</key>
                <string>Open in Finder X</string>
            </dict>
            <key>NSMessage</key>
            <string>openItemsInFinderX</string>
            <key>NSPortName</key>
            <string>Finder X</string>
            <key>NSRequiredContext</key>
            <dict/>
            <key>NSSendFileTypes</key>
            <array>
                <string>public.item</string>
            </array>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.local.FinderX.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>finderx</string>
            </array>
        </dict>
    </array>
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

# Apple Events are used for the Finder menu and Trash. Hardened Runtime requires
# the automation entitlement to retain those features in Developer ID builds.
# Prefer a persistent local signing certificate (e.g. "FinderX Local Dev" or Apple Development)
# so macOS TCC permissions (Accessibility, Screen Recording, Full Disk Access) survive rebuilds.
if [[ -z "${SIGNING_IDENTITY:-}" ]]; then
    DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/FinderX Local Dev|Apple Development|Developer ID Application/{print $2; exit}')"
    SIGNING_IDENTITY="${DETECTED_ID:--}"
fi
SIGNING_OPTIONS=(--force --sign "$SIGNING_IDENTITY")
if [[ "$SIGNING_IDENTITY" != "-" ]]; then
    SIGNING_OPTIONS+=(--options runtime)
    if [[ "$SIGNING_IDENTITY" == Developer\ ID\ Application* ]]; then
        SIGNING_OPTIONS+=(--timestamp)
    fi
fi
codesign "${SIGNING_OPTIONS[@]}" --entitlements "$QL_SOURCE/Preview.entitlements" "$QL_BUNDLE"
codesign "${SIGNING_OPTIONS[@]}" --entitlements "$QL_SOURCE/Preview.entitlements" "$MD_BUNDLE"
codesign "${SIGNING_OPTIONS[@]}" --entitlements "$FS_SOURCE/FinderSync.entitlements" "$FS_BUNDLE"
codesign "${SIGNING_OPTIONS[@]}" --entitlements "$PROJECT_DIR/Resources/FinderX.entitlements" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Done! App bundle created at: $APP_BUNDLE"
echo "You can double-click 'Finder X.app' or drag it into /Applications."
