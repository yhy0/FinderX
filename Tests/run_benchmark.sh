#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
OUT_BIN="$(mktemp -d)/FinderXBenchmark"

swiftc \
    -O \
    -swift-version 5 \
    -target "${ARCH}-apple-macosx13.0" \
    -sdk "$SDK_PATH" \
    -framework AppKit \
    -framework UniformTypeIdentifiers \
    -o "$OUT_BIN" \
    "$PROJECT_DIR/Models/L10n.swift" \
    "$PROJECT_DIR/Models/FileItem.swift" \
    "$PROJECT_DIR/Models/FileClipboard.swift" \
    "$PROJECT_DIR/Models/AppSettings.swift" \
    "$PROJECT_DIR/Services/FileOperations.swift" \
    "$PROJECT_DIR/Services/FolderSizeCalculator.swift" \
    "$PROJECT_DIR/Services/DirectoryWatcher.swift" \
    "$PROJECT_DIR/Tests/PerformanceBenchmark.swift"

"$OUT_BIN"
rm -rf "$(dirname "$OUT_BIN")"
