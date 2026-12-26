#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXEC_NAME="FinderX"
DISPLAY_NAME="Finder X"
APP_BUNDLE="$PROJECT_DIR/$DISPLAY_NAME.app"
STAGE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/finderx-build.XXXXXX")"
trap 'rm -rf "$STAGE_ROOT"' EXIT
STAGE_BUNDLE="$STAGE_ROOT/$DISPLAY_NAME.app"
SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
EXACT_TAG="$(git -C "$PROJECT_DIR" describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null || true)"
APP_VERSION="${APP_VERSION:-${EXACT_TAG#v}}"
APP_VERSION="${APP_VERSION:-0.6.9}"
UNIVERSAL="${UNIVERSAL:-0}"
FAST="${FAST:-0}"
for arg in "$@"; do
    case "$arg" in
        --fast) FAST=1 ;;
        --help|-h)
            echo "Usage: ./build_app.sh [--fast]"
            echo "  --fast  Incremental debug build via 'swift build'; reuses existing extensions, helper, and icon."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done
ICON_SRC="$PROJECT_DIR/Resources/AppIcon.png"
QL_NAME="FinderXQuickLookPreview"
QL_SOURCE="$PROJECT_DIR/Extensions/QuickLookPreview"
QL_BUNDLE="$STAGE_BUNDLE/Contents/PlugIns/$QL_NAME.appex"
MD_NAME="FinderXMarkdownPreview"
MD_SOURCE="$PROJECT_DIR/Extensions/MarkdownQuickLook"
MD_BUNDLE="$STAGE_BUNDLE/Contents/PlugIns/$MD_NAME.appex"
FS_NAME="FinderXFinderSync"
FS_SOURCE="$PROJECT_DIR/Extensions/FinderSync"
FS_BUNDLE="$STAGE_BUNDLE/Contents/PlugIns/$FS_NAME.appex"
SAVER_NAME="FinderXPetWorld"
SAVER_SOURCE="$PROJECT_DIR/Extensions/PetWorldScreenSaver"
SAVER_BUNDLE="$STAGE_BUNDLE/Contents/Resources/$SAVER_NAME.saver"

cd "$PROJECT_DIR"

mkdir -p "$STAGE_BUNDLE/Contents/MacOS"
mkdir -p "$STAGE_BUNDLE/Contents/Resources"
cp -R "$PROJECT_DIR/Resources/CodeHighlight" "$PROJECT_DIR/Resources/Markdown" "$STAGE_BUNDLE/Contents/Resources/"
if [[ -d "$PROJECT_DIR/Resources/Support" ]]; then
    cp -R "$PROJECT_DIR/Resources/Support" "$STAGE_BUNDLE/Contents/Resources/"
fi
cp -R "$PROJECT_DIR/Resources/zh_CN.lproj" "$STAGE_BUNDLE/Contents/Resources/"

ICON_PLIST_ENTRY=""
if [[ "$FAST" == "1" ]]; then
    if [[ "$UNIVERSAL" == "1" ]]; then
        echo "Note: --fast builds native $ARCH debug only (ignoring UNIVERSAL=1)."
    fi
    echo "Building $DISPLAY_NAME v${APP_VERSION} (fast incremental $ARCH debug)..."
    swift build -c debug --product "$EXEC_NAME"
    BIN_PATH="$(swift build -c debug --show-bin-path)"
    cp "$BIN_PATH/$EXEC_NAME" "$STAGE_BUNDLE/Contents/MacOS/$EXEC_NAME"
    if [[ -d "$BIN_PATH/FinderX_FinderX.bundle" ]]; then
        cp -R "$BIN_PATH/FinderX_FinderX.bundle" "$STAGE_BUNDLE/Contents/Resources/"
    fi

    # Reuse existing helper if available; otherwise compile the tiny C helper (~0.1s)
    if [[ -f "$APP_BUNDLE/Contents/Helpers/FinderXFanHelper" ]]; then
        cp -a "$APP_BUNDLE/Contents/Helpers" "$STAGE_BUNDLE/Contents/"
    else
        mkdir -p "$STAGE_BUNDLE/Contents/Helpers"
        clang -O0 -arch "$ARCH" -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" -framework CoreFoundation -framework IOKit -I "$PROJECT_DIR/CNVMeSMART" "$PROJECT_DIR/CNVMeSMART/fan_helper.c" -o "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
    fi

    # Reuse existing extensions/screensaver if present; otherwise skip in --fast mode
    if [[ -d "$APP_BUNDLE/Contents/PlugIns" ]]; then
        cp -a "$APP_BUNDLE/Contents/PlugIns" "$STAGE_BUNDLE/Contents/"
    fi
    if [[ -d "$APP_BUNDLE/Contents/Resources/$SAVER_NAME.saver" ]]; then
        cp -a "$APP_BUNDLE/Contents/Resources/$SAVER_NAME.saver" "$STAGE_BUNDLE/Contents/Resources/"
    fi

    # Reuse existing icon if present; otherwise copy PNG directly (no sips/iconutil overhead)
    if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
        cp -a "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_BUNDLE/Contents/Resources/"
        ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
    elif [[ -f "$ICON_SRC" ]]; then
        cp "$ICON_SRC" "$STAGE_BUNDLE/Contents/Resources/AppIcon.png"
        ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon.png</string>"
    fi
else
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
    mkdir -p "$SAVER_BUNDLE/Contents/MacOS"
    cp "$SAVER_SOURCE/Info.plist" "$SAVER_BUNDLE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$SAVER_BUNDLE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_VERSION" "$SAVER_BUNDLE/Contents/Info.plist"

    SWIFT_FILES=()
    while IFS= read -r file; do
        SWIFT_FILES+=("$file")
    done < <(find "$PROJECT_DIR" -maxdepth 3 -name "*.swift" -not -path "*/.build/*" -not -path "*/Tests/*" -not -path "$PROJECT_DIR/Extensions/*" -not -name "Package.swift" | sort)

    compile_arch() {
        local target_arch="$1"
        local output_bin="$2"
        shift 2
        mkdir -p "$(dirname "$output_bin")"
        local bridge_args=()
        if [[ "${BUILD_SPACE_BRIDGE:-0}" == "1" ]]; then
            local bridge_object="$STAGE_ROOT/space-bridge-$target_arch.o"
            clang -O2 -fobjc-arc -arch "$target_arch" -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" \
                -I "$PROJECT_DIR/SpaceBridge/include" -c "$PROJECT_DIR/SpaceBridge/SpaceBridge.m" -o "$bridge_object"
            bridge_args=(-I "$PROJECT_DIR/SpaceBridge/include" "$bridge_object")
        fi
        swiftc \
            -O \
            -swift-version 5 \
            -target "${target_arch}-apple-macosx13.0" \
            -sdk "$SDK_PATH" \
            -Xlinker -dead_strip \
            -framework AppKit \
            -framework ImageIO \
            -framework QuickLookUI \
            -framework QuickLookThumbnailing \
            -framework JavaScriptCore \
            -framework UniformTypeIdentifiers \
            -o "$output_bin" \
            ${bridge_args[@]+"${bridge_args[@]}"} "$@"
        strip -x "$output_bin"
    }

    compile_binary() {
        local output_bin="$1"
        shift
        if [[ "$UNIVERSAL" == "1" ]]; then
            local name="${output_bin##*/}"
            compile_arch arm64 "$TMP_DIR/$name-arm64" "$@"
            compile_arch x86_64 "$TMP_DIR/$name-x86_64" "$@"
            mkdir -p "$(dirname "$output_bin")"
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
        TMP_DIR="$STAGE_ROOT/slices"
        mkdir -p "$TMP_DIR"
    else
        echo "Building $DISPLAY_NAME v${APP_VERSION} (native $ARCH release)..."
    fi

    BUILD_SPACE_BRIDGE=1 compile_binary "$STAGE_BUNDLE/Contents/MacOS/$EXEC_NAME" -framework WebKit -framework Security -framework ServiceManagement -framework FinderSync -framework IOKit -framework CoreAudio -framework AudioToolbox -framework CoreBluetooth -framework IOBluetooth -I "$PROJECT_DIR/CArchive" -I "$PROJECT_DIR/CNVMeSMART" -larchive -lsqlite3 "${SWIFT_FILES[@]}"
    mkdir -p "$STAGE_BUNDLE/Contents/Helpers"
    if [[ "$UNIVERSAL" == "1" ]]; then
        clang -O2 -Wl,-dead_strip -arch arm64 -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" -framework CoreFoundation -framework IOKit -I "$PROJECT_DIR/CNVMeSMART" "$PROJECT_DIR/CNVMeSMART/fan_helper.c" -o "$TMP_DIR/FinderXFanHelper-arm64"
        clang -O2 -Wl,-dead_strip -arch x86_64 -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" -framework CoreFoundation -framework IOKit -I "$PROJECT_DIR/CNVMeSMART" "$PROJECT_DIR/CNVMeSMART/fan_helper.c" -o "$TMP_DIR/FinderXFanHelper-x86_64"
        strip -x "$TMP_DIR/FinderXFanHelper-arm64" "$TMP_DIR/FinderXFanHelper-x86_64"
        lipo -create "$TMP_DIR/FinderXFanHelper-arm64" "$TMP_DIR/FinderXFanHelper-x86_64" -output "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
    else
        clang -O2 -Wl,-dead_strip -arch "$ARCH" -mmacosx-version-min=13.0 -isysroot "$SDK_PATH" -framework CoreFoundation -framework IOKit -I "$PROJECT_DIR/CNVMeSMART" "$PROJECT_DIR/CNVMeSMART/fan_helper.c" -o "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
        strip -x "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
    fi
    compile_binary "$QL_BUNDLE/Contents/MacOS/$QL_NAME" -module-name "$QL_NAME" "${EXTENSION_ARGS[@]}" \
        "$PROJECT_DIR/Services/JSONLPreview.swift" "$PROJECT_DIR/Views/CodePreviewText.swift" "$QL_SOURCE/PreviewViewController.swift"
    compile_binary "$MD_BUNDLE/Contents/MacOS/$MD_NAME" -module-name "$MD_NAME" "${EXTENSION_ARGS[@]}" \
        "$PROJECT_DIR/Services/MarkdownPreview.swift" "$MD_SOURCE/PreviewProvider.swift"
    compile_binary "$FS_BUNDLE/Contents/MacOS/$FS_NAME" -module-name "$FS_NAME" \
        -parse-as-library -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
        -framework FinderSync "$FS_SOURCE/FinderSync.swift"
    compile_binary "$SAVER_BUNDLE/Contents/MacOS/$SAVER_NAME" -module-name FinderXPetWorldSaver \
        -parse-as-library -DPET_WORLD_SCREENSAVER -Xlinker -bundle \
        -framework ScreenSaver -framework QuartzCore \
        "$SAVER_SOURCE/PetWorldScreenSaverView.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/PixelPetSprites.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/PixelPetProceduralAnimals.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/StorybookPetRenderer.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/StorybookZodiacAnimals.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/StorybookZodiacVFX.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/InkSpiritStage.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/InkSpiritRatOxRabbit.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/InkSpiritSnakeGoatMonkey.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/InkSpiritRoosterDogPig.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/InkSpiritTigerHorse.swift" \
        "$PROJECT_DIR/Views/DesktopWidgets/PixelPetWorldWindow.swift"

    # Generate multi-resolution macOS .icns from Resources/AppIcon.png if present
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
        if iconutil -c icns "$ICONSET_DIR" -o "$STAGE_BUNDLE/Contents/Resources/AppIcon.icns" 2>/dev/null; then
            ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
        else
            # Fallback: copy PNG directly as AppIcon.png (macOS 11+ supports PNG icon in Info.plist)
            cp "$ICON_SRC" "$STAGE_BUNDLE/Contents/Resources/AppIcon.png"
            ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon.png</string>"
        fi
        rm -rf "$ICONSET_ROOT"
    fi
fi

cat > "$STAGE_BUNDLE/Contents/Info.plist" << EOF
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
    <key>NSAudioCaptureUsageDescription</key>
    <string>Finder X 需要系统音频捕获权限，仅用于实时分析音乐节拍驱动桌面宠物律动，不会录制或保存任何音频。</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Finder X 仅在你点击空间 Dock 的日程入口后申请日历访问，以本地显示即将开始的日程时间，不存储日程标题或内容。</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Finder X 仅在你点击空间 Dock 的日程入口后申请日历访问，以本地显示即将开始的日程时间，不存储日程标题或内容。</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Finder X 需要蓝牙权限以被动感知已绑定可信设备的信号强度，用于离开自动锁屏与可选靠近唤醒，不会收集位置或发送任何数据。</string>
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
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.plain-text</string>
                <string>public.text</string>
            </array>
            <key>UTTypeDescription</key>
            <string>JSON Lines Document</string>
            <key>UTTypeIdentifier</key>
            <string>com.local.FinderX.jsonl</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>jsonl</string>
                    <string>ndjson</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>application/x-ndjson</string>
                    <string>application/jsonl</string>
                </array>
            </dict>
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
    ALL_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    DETECTED_ID="$(printf '%s\n' "$ALL_IDENTITIES" | awk -F'"' '/Developer ID Application/{print $2; exit}')"
    if [[ -z "$DETECTED_ID" ]]; then
        DETECTED_ID="$(printf '%s\n' "$ALL_IDENTITIES" | awk -F'"' '/FinderX Local Dev/{print $2; exit}')"
    fi
    if [[ -z "$DETECTED_ID" ]]; then
        # Prefer any local self-signed code-signing cert (e.g. "yhy") over 7-day free Apple Development certs
        DETECTED_ID="$(printf '%s\n' "$ALL_IDENTITIES" | awk -F'"' 'NF >= 2 && $2 !~ /^(Apple Development|Mac Developer|iPhone Developer):/ {print $2; exit}')"
    fi
    if [[ -z "$DETECTED_ID" ]]; then
        DETECTED_ID="$(printf '%s\n' "$ALL_IDENTITIES" | awk -F'"' '/Apple Development/{print $2; exit}')"
    fi
    SIGNING_IDENTITY="${DETECTED_ID:--}"
fi
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
    echo "Signing with ad-hoc identity (-). Tip: create any self-signed Code Signing cert in Keychain Access (or run SIGNING_IDENTITY=\"Your Cert\" ./build_app.sh) to preserve macOS permissions across rebuilds."
else
    echo "Signing with persistent identity: $SIGNING_IDENTITY"
fi
SIGNING_OPTIONS=(--force --sign "$SIGNING_IDENTITY")
if [[ "$SIGNING_IDENTITY" != "-" ]]; then
    SIGNING_OPTIONS+=(--options runtime)
    if [[ "$SIGNING_IDENTITY" == Developer\ ID\ Application* ]]; then
        SIGNING_OPTIONS+=(--timestamp)
    fi
fi
if [[ "$FAST" != "1" ]]; then
    codesign "${SIGNING_OPTIONS[@]}" "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
    codesign "${SIGNING_OPTIONS[@]}" --entitlements "$QL_SOURCE/Preview.entitlements" "$QL_BUNDLE"
    codesign "${SIGNING_OPTIONS[@]}" --entitlements "$QL_SOURCE/Preview.entitlements" "$MD_BUNDLE"
    codesign "${SIGNING_OPTIONS[@]}" --entitlements "$FS_SOURCE/FinderSync.entitlements" "$FS_BUNDLE"
    codesign "${SIGNING_OPTIONS[@]}" "$SAVER_BUNDLE"
    codesign "${SIGNING_OPTIONS[@]}" --entitlements "$PROJECT_DIR/Resources/FinderX.entitlements" "$STAGE_BUNDLE"
    codesign --verify --deep --strict "$STAGE_BUNDLE"
else
    codesign "${SIGNING_OPTIONS[@]}" "$STAGE_BUNDLE/Contents/Helpers/FinderXFanHelper"
    codesign "${SIGNING_OPTIONS[@]}" --entitlements "$PROJECT_DIR/Resources/FinderX.entitlements" "$STAGE_BUNDLE"
fi

rm -rf "$APP_BUNDLE"
mv "$STAGE_BUNDLE" "$APP_BUNDLE"

echo "Done! App bundle created at: $APP_BUNDLE"
echo "You can double-click 'Finder X.app' or drag it into /Applications."
