#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TEST_PAPERS="$(cd "${1:?Supply the sample folder}" && pwd)"
test -f "$TEST_PAPERS/manifest.json"
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
export TEST_LIBRARY="$d/library"
app="$d/SwitchTest.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Resources/reader.html "$app/Resources/"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string "com.xueqiusoft.YuReaderSwitchTest.$$" "$app/Info.plist"
sed '/class AppLifecycle:/r Tests/QuickSwitchProbe.swift.inc
s/lifecycle.queue = reader.queue/lifecycle.queue = reader.queue; lifecycle.testReader=reader/' Sources/App/App.swift > "$d/App.swift"
sed 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' Sources/Library/Storage.swift > "$d/Storage.swift"
grep -q TEST_LIBRARY "$d/Storage.swift"
grep -q KEYOPEN "$d/App.swift"
sources=()
for source in Sources/*/*.swift; do
    case "$source" in */App.swift|*/Storage.swift) continue;; esac
    sources+=("$source")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$d/App.swift" "$d/Storage.swift" -o "$app/MacOS/YuReader"
ulimit -c 0
"$app/MacOS/YuReader" -ApplePersistenceIgnoreState YES
