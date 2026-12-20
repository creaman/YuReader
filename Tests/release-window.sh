#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 ]]; then
    echo "Usage: bash Tests/release-window.sh source.pdf" >&2
    exit 2
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export TEST_LIBRARY="$work/library"
# Compile a separate native executable with no access to the user's task queue.
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift > "$work/App.swift"
sed 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' Sources/Library/Storage.swift > "$work/Storage.swift"
grep -q TEST_LIBRARY "$work/Storage.swift"
export TEST_CAPTURE="${TEST_CAPTURE:-$work}"
mkdir -p "$TEST_CAPTURE"
sed '/.onDisappear { form.keys/i\
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestStatus"))) { event in form.testing = event.userInfo?["busy"] as? Bool ?? false; form.status = event.object as? String ?? "" }\
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestPage"))) { event in if let page = event.object as? Page { form.page = page } }
' Sources/App/Settings.swift > "$work/Settings.swift"
grep -q TestPage "$work/Settings.swift"
sed '/^            \.listStyle(\.sidebar)$/a\
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestKnowledge"))) { event in precondition(drop([.paper(event.object as! String)],into:"knowledge")) }\
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestDrop"))) { event in target(event.object as! String, active:true) }
' Sources/Library/Collections.swift > "$work/Collections.swift"
grep -q TestDrop "$work/Collections.swift"
sources=()
for source in Sources/*/*.swift; do
    case "$source" in */App.swift|*/Storage.swift|*/Settings.swift|*/Collections.swift) continue;; esac
    sources+=("$source")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$work/App.swift" "$work/Storage.swift" "$work/Settings.swift" "$work/Collections.swift" Tests/ReleaseWindow.swift -o "$work/probe"
ulimit -c 0
"$work/probe" "$@"
