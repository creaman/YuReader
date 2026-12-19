#!/bin/bash
# Exercise scan review without a network connection or an application library.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sources=()
for file in Sources/*/*.swift; do
    if [[ "$file" != Sources/App/App.swift ]]; then sources+=("$file"); fi
done
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift >"$work/App.swift"
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$work/App.swift" Tests/ScanReviewTests.swift -o "$work/scan-tests"
"$work/scan-tests"
