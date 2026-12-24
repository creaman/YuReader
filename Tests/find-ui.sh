#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TEST_PAPERS="$(cd "${1:?Supply the sample folder}" && pwd)"
export TEST_TRANSLATIONS="$(cd "${2:?Supply paired PDF folders}" && pwd)"
test -f "$TEST_PAPERS/manifest.json"
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
mkdir "$d/samples" "$d/pairs"
cp -R "$TEST_PAPERS/." "$d/samples/"
cp -R "$TEST_TRANSLATIONS/1609.04747" "$d/pairs/"
export TEST_PAPERS="$d/samples" TEST_TRANSLATIONS="$d/pairs"
export TEST_LIBRARY="$d/library"
app="$d/FindTest.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Resources/reader.html Resources/help.html "$app/Resources/"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string "com.xueqiusoft.YuReaderFindTest.$$" "$app/Info.plist"
sed '1i\
import WebKit
/class AppLifecycle:/r Tests/FindProbe.swift.inc
s/lifecycle.queue = reader.queue/lifecycle.queue = reader.queue; lifecycle.testReader=reader/' Sources/App/App.swift > "$d/App.swift"
sed -e 's@static let cache = .*@static let cache = root.appendingPathComponent("Cache")@' -e 's@static let logs = .*@static let logs = root.appendingPathComponent("Logs")@' -e 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' Sources/Library/Storage.swift > "$d/Storage.swift"
grep -q TEST_LIBRARY "$d/Storage.swift"
grep -q FINDUI "$d/App.swift"
sources=()
for source in Sources/*/*.swift; do
    case "$source" in */App.swift|*/Storage.swift) continue;; esac
    sources+=("$source")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macos14.0 \
    "${sources[@]}" "$d/App.swift" "$d/Storage.swift" -o "$app/MacOS/YuReader"
ulimit -c 0
codesign -s - --force "$d/FindTest.app"
envs=(--env "TEST_LIBRARY=$TEST_LIBRARY" --env "TEST_PAPERS=$TEST_PAPERS" --env "TEST_TRANSLATIONS=$TEST_TRANSLATIONS")
if [[ -n ${FIND_CAPTURE:-} ]]; then envs+=(--env "FIND_CAPTURE=$FIND_CAPTURE"); fi
touch "$d/output" "$d/errors"
open -n -W "${envs[@]}" --stdout "$d/output" --stderr "$d/errors" "$d/FindTest.app" --args -ApplePersistenceIgnoreState YES &
launcher=$!
for attempt in {1..50}; do
    kill -0 "$launcher" 2>/dev/null || break
    if [[ -f "$TEST_LIBRARY/Papers/papers.json" ]]; then
        open "$d/FindTest.app"
        break
    fi
    sleep 0.2
done
wait "$launcher"
cat "$d/output"
grep -q '^PASS complete native reading workflow' "$d/output" || { tail -30 "$d/errors" >&2; exit 1; }
