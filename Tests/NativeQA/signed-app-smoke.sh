#!/bin/bash
# Deliberately refuses a normal user session. Run only in a disposable GUI VM.
set -euo pipefail
fail() { printf 'REFUSED: %s\n' "$*" >&2; exit 64; }
[[ "${FINDERX_QA_DISPOSABLE_VM:-}" == "1" ]] || fail "set FINDERX_QA_DISPOSABLE_VM=1 inside a disposable GUI VM"
[[ "$(/usr/bin/id -un)" == "finderxqa" ]] || fail "requires dedicated finderxqa VM user"
[[ "$(/usr/sbin/sysctl -n kern.hv_vmm_present 2>/dev/null || echo 0)" == "1" ]] || fail "VM evidence unavailable"
[[ -f "$HOME/.finderx-disposable-qa-vm" ]] || fail "missing dedicated account marker"
[[ "$(/bin/cat "$HOME/.finderx-disposable-qa-vm")" == "FinderX disposable QA VM" ]] || fail "incorrect marker"
[[ "$(stat -f %Su /dev/console)" == "finderxqa" ]] || fail "requires foreground GUI session"
[[ "$#" == 1 && -d "$1" && ! -L "$1" ]] || fail "provide a staged .app bundle"
stage="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
[[ "$stage" == "$HOME"/FinderX-QA/*.app ]] || fail "staged bundle must be in dedicated ~/FinderX-QA directory"
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$stage/Contents/Info.plist")" == "com.local.FinderX" ]] || fail "not FinderX"
if /usr/bin/pgrep -x FinderX >/dev/null; then fail "FinderX already running"; fi
/usr/bin/codesign --verify --deep --strict "$stage"
# Only a graceful quit of the process launched by the helper is permitted.
/usr/bin/xcrun swift "$(cd "$(dirname "$0")" && pwd -P)/SignedAppSmoke.swift" "$stage"
