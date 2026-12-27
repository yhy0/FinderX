#!/bin/bash
# Apple's lipo accepts a single -verify_arch argument reliably on SDK 27.3.
# Verify both slices independently; checking only -info output is not enough.
set -euo pipefail
binary="${1:?Usage: verify_universal_binary.sh binary}"
xcrun lipo -info "$binary"
for arch in arm64 x86_64; do
    if ! xcrun lipo "$binary" -verify_arch "$arch"; then
        echo "Missing required $arch architecture: $binary" >&2
        exit 1
    fi
    xcrun vtool -arch "$arch" -show-build "$binary"
done
