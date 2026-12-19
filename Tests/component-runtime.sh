#!/bin/bash
# Run only the application's private runtime, using a fresh, disposable macOS home.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
app="$work/Test.app"
cp -R "build/$version/YuReader.app" "$app"
home="$work/Clean Library"
mkdir "$home"
sources=()
for file in Sources/*/*.swift; do
    if [[ "$file" != Sources/App/App.swift ]]; then sources+=("$file"); fi
done
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift >"$work/App.swift"
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$work/App.swift" Tests/ComponentLifecycle.swift -o "$app/Contents/MacOS/YuReader"
plutil -replace CFBundleIdentifier -string com.xueqiusoft.yureader.componenttest "$app/Contents/Info.plist"
codesign --force -s - "$app"
ulimit -c 0
CFFIXED_USER_HOME="$home" HOME="$home" "$app/Contents/MacOS/YuReader" "$home" "$@"
