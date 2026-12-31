#!/bin/bash
# Opt-in real cross-process AX command execution using an owned, no-window
# test app. No real application commands, file dialogs or settings changes.
set -euo pipefail
cd "$(dirname "$0")/../.."
swift test --jobs 4 --filter SpatialDockContextMenuTests/testExplicitActionRankingKeepsDistinctWindowAndCreationCommands
work="$(mktemp -d ${TMPDIR:-/tmp}/finderx-quick-action.XXXXXX)"
pid=""
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    rm -rf "$work"
}
trap cleanup EXIT
app="$work/QuickActionFixture.app"
mkdir -p "$app/Contents/MacOS"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>QuickActionFixture</string><key>CFBundleIdentifier</key><string>local.finderx.dockfixture.quickactions.disposable</string><key>CFBundleName</key><string>QuickActionFixture</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
cat >"$work/fixture.swift" <<'SWIFT'
import AppKit
class Fixture: NSObject, NSApplicationDelegate {
 let marker: String
 var counter=0
 init(marker:String){ self.marker=marker }
 @objc func count(_ sender:Any?) { counter += 1; try? String(counter).write(toFile:marker,atomically:true,encoding:.utf8) }
 @objc func noop(_ sender:Any?) {}
 func applicationDidFinishLaunching(_ notification:Notification) {
   let main=NSMenu()
   let app=NSMenuItem();main.addItem(app);app.submenu=NSMenu(title:"QuickActionFixture")
   let fileItem=NSMenuItem(title:"File",action:nil,keyEquivalent:"");main.addItem(fileItem)
   let file=NSMenu(title:"File");file.autoenablesItems=false;fileItem.submenu=file
   for (title,key,enabled) in [("New Window","n",true),("New Tab","t",true),("New Private Window","N",false)] {
     let item=NSMenuItem(title:title,action:#selector(count(_:)),keyEquivalent:key);item.target=self;item.isEnabled=enabled;file.addItem(item)
   }
   let editItem=NSMenuItem(title:"Edit",action:nil,keyEquivalent:"");main.addItem(editItem);editItem.submenu=NSMenu(title:"Edit")
   NSApp.mainMenu=main
   try? "0".write(toFile:marker,atomically:true,encoding:.utf8)
 }
}
let ns=NSApplication.shared
ns.setActivationPolicy(.regular)
let fixture=Fixture(marker:CommandLine.arguments.last!)
ns.delegate=fixture
ns.run()
SWIFT
swiftc "$work/fixture.swift" -o "$app/Contents/MacOS/QuickActionFixture"
codesign --force --sign - "$app"
"$app/Contents/MacOS/QuickActionFixture" "$work/count" >"$work/fixture.log" 2>&1 &
pid=$!
for _ in {1..50}; do [[ -f "$work/count" ]] && break; sleep .1; done
test -f "$work/count"
FINDERX_DOCK_QUICK_ACTION_FIXTURE_PID="$pid" FINDERX_DOCK_QUICK_ACTION_FIXTURE_MARKER="$work/count" \
    swift test --skip-build --filter SpatialDockContextMenuTests/testLiveExactQuickActionExecutesOnceAndRejectsStaleTitle
# XCTest skip is not execution evidence.
test "$(cat "$work/count")" = 1
