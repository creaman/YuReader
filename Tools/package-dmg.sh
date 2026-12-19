#!/bin/bash
set -euo pipefail
stage=$1
rw="$stage/Installer.dmg"
swift -module-cache-path "$stage/ModuleCache" Tools/Installer.swift "$stage/Installer.tiff"
hdiutil create -ov -type UDIF -size 128m -fs HFS+ -volname YuReader "$rw"
# Resolve the actual mount point even when another YuReader image is open.
hdiutil attach -nobrowse -noautoopen -plist "$rw" > "$stage/attach.plist"
volume=$(plutil -extract system-entities xml1 -o - "$stage/attach.plist" |
    awk '/<key>mount-point<\/key>/ {getline; sub(/^.*<string>/,""); sub(/<\/string>.*/,""); print; exit}')
[[ "$volume" == /Volumes/YuReader* ]]
trap 'hdiutil detach "$volume" || hdiutil detach -force "$volume"' EXIT
ditto "$stage/YuReader.app" "$volume/YuReader.app"
ln -s /Applications "$volume/Applications"
mkdir "$volume/.background"
cp "$stage/Installer.tiff" "$volume/.background/"
clang -Wno-deprecated-declarations -framework CoreServices Tools/BackgroundAlias.c -o "$stage/background-alias"
"$stage/background-alias" "$volume/.background/Installer.tiff" > "$stage/alias"
swift -module-cache-path "$stage/ModuleCache" Tools/WindowLayout.swift "$volume" "$stage/alias"
codesign --verify --strict "$volume/YuReader.app"
hdiutil detach "$volume"
trap - EXIT
hdiutil convert -ov "$rw" -format UDZO -o "$stage/YuReader.dmg"
