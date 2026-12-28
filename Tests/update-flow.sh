#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
cleanup() {
    if [[ -s "$d/mount" ]]; then
        hdiutil detach "$(cat "$d/mount")" || return 1
    fi
    rm -rf -- "$d"
}
trap cleanup EXIT
export TEST_LIBRARY="$d/library"
export PROBE_OUTPUT="$PWD/build/update-flow"
mkdir -p "$PROBE_OUTPUT"
app="$d/YuReader.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Resources/reader.html "$app/Resources/"
icon=build/$(plutil -extract CFBundleShortVersionString raw Info.plist)/YuReader.app/Contents/Resources/Reader.icns
if [[ -f "$icon" ]]; then cp "$icon" "$app/Resources/"; fi
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string "com.xueqiusoft.UpdateTest.$$" "$app/Info.plist"
plutil -replace CFBundleShortVersionString -string "1.0.0" "$app/Info.plist"
sed '/class AppLifecycle:/r Tests/UpdateFlow.swift.inc
' Sources/App/App.swift > "$d/App.swift"
sed -e 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' -e 's@static let cache = .*@static let cache = root.appendingPathComponent("Cache")@' -e 's@static let logs = .*@static let logs = root.appendingPathComponent("Logs")@' Sources/Library/Storage.swift > "$d/Storage.swift"
sed -e '/Button("检查更新")/s/$/.background(UpdateMarker(name:"check"))/' \
-e '/Button("下载 .*updater.download()/s/$/.background(UpdateMarker(name:"download"))/' \
-e '/Button("暂停",systemImage:/s/$/.background(UpdateMarker(name:"pause"))/' \
-e '/systemImage:"arrow.clockwise"){updater.download()}/s/$/.background(UpdateMarker(name:"resume"))/' \
-e '/Button("安装更新"/s/$/.background(UpdateMarker(name:"open"))/' Sources/App/HelpView.swift > "$d/HelpView.swift"
cat >> "$d/HelpView.swift" <<'SWIFT'
@MainActor struct UpdateMarker:NSViewRepresentable {
    final class Weak {weak var value:NSView?}
    static var views=[String:Weak]()
    let name:String
    final class Marker:NSView {override func hitTest(_ point:NSPoint)->NSView? {nil}}
    func makeNSView(context:Context)->NSView { Marker() }
    func updateNSView(_ view:NSView,context:Context){let box=Weak();box.value=view;Self.views[name]=box}
}
SWIFT
ulimit -c 0
swiftc -swift-version 5 -whole-module-optimization -parse-as-library "$d/"*.swift $(ls Sources/*/*.swift |grep -vE '/(App|Storage|HelpView).swift$') -o "$app/MacOS/YuReader"
"$app/MacOS/YuReader" -ApplePersistenceIgnoreState YES
