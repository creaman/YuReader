#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
export TEST_LIBRARY="$d/library"
app="$d/YuReader.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Resources/reader.html "$app/Resources/"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string "com.xueqiusoft.MenuTest.$$" "$app/Info.plist"
sed '/class AppLifecycle:/r Tests/UpdateMenuProbe.swift.inc
' Sources/App/App.swift > "$d/App.swift"
sed 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' Sources/Library/Storage.swift > "$d/Storage.swift"
sed '/.onDisappear { form.keys/i\
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestEdit"))) { _ in form.draft.addService(.openAI); taskSetting(\\.concurrency,3) }\
        .onChange(of:form.page, initial:true) { AppLifecycle.settingsPage = form.page.rawValue }
' Sources/App/Settings.swift > "$d/Settings.swift"
grep -q TEST_LIBRARY "$d/Storage.swift"
grep -q 'PASS menu' "$d/App.swift"
sources=()
for source in Sources/*/*.swift; do
    case "$source" in */App.swift|*/Storage.swift|*/Settings.swift) continue;; esac
    sources+=("$source")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "$d/"*.swift "${sources[@]}" -o "$app/MacOS/YuReader"
"$app/MacOS/YuReader" -ApplePersistenceIgnoreState YES
