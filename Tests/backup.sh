#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${1:?Provide a fixture directory with paper.pdf, quick.notes.json and deep.notes.json in each subfolder}"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift > "$work/App.swift"
sources=()
for file in Sources/*/*.swift; do
    [[ $file == Sources/App/App.swift ]] || sources+=("$file")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -module-cache-path "$work/cache" -target arm64-apple-macos14.0 "${sources[@]}" "$work/App.swift" Tests/BackupTests.swift -o "$work/check"
"$work/check" "$1"
