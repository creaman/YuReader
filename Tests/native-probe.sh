#!/bin/bash
# Source from a test driver after validating its arguments.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export TEST_LIBRARY="$work/library"
# Compile a separate native executable with no access to the user's task queue.
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift > "$work/App.swift"
sed -e 's@static let cache = .*@static let cache = root.appendingPathComponent("Cache")@' -e 's@static let logs = .*@static let logs = root.appendingPathComponent("Logs")@' -e 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' Sources/Library/Storage.swift > "$work/Storage.swift"
grep -q TEST_LIBRARY "$work/Storage.swift"
sources=()
for source in Sources/*/*.swift; do
    case "$source" in */App.swift|*/Storage.swift) continue;; esac
    sources+=("$source")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$work/App.swift" "$work/Storage.swift" "$1" -o "$work/probe"
ulimit -c 0
