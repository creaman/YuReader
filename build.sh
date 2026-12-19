#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ "$#" -gt 1 ]; then echo "Usage: $0 [--app|--dmg|--release]" >&2; exit 2; fi
case "${1:---app}" in
    --app) release=false ;;
    --dmg|--release) release=true ;;
    *) echo "Usage: $0 [--app|--dmg|--release]" >&2; exit 2 ;;
esac
if "$release"; then
    if plutil -extract YuReaderChannel raw Info.plist >/dev/null 2>&1; then
        echo "Release blocked for a test channel. Review Docs/TESTING.md and assign a new release build." >&2
        exit 1
    fi
    # Verify the source before accessing signing credentials.
    bash Tools/release-check.sh
    : "${YUREADER_TEAM_ID:?Set YUREADER_TEAM_ID for release signing}"
    [[ $YUREADER_TEAM_ID =~ ^[A-Z0-9]{10}$ ]] || exit 2
    profile=${YUREADER_NOTARY_PROFILE:-YuReader-Notary}
    identity=$(security find-identity -v -p codesigning |
        awk -v team="$YUREADER_TEAM_ID" '/"Developer ID Application: / && index($0,"(" team ")\"") {print $2}')
    if ! [[ $identity =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "Expected one valid Developer ID Application identity for $YUREADER_TEAM_ID." >&2
        exit 1
    fi
    xcrun --find stapler >/dev/null
    xcrun notarytool history --keychain-profile "$profile" >/dev/null
fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
out=${OUTPUT_DIR:-build/$version}
mkdir -p build/engines "$out"
/bin/sh Tools/runtime.sh

stage=$(mktemp -d build/package.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
app="$stage/YuReader.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 \
    -module-cache-path "$stage/ModuleCache" Sources/*/*.swift -o "$app/MacOS/YuReader"
cp Info.plist "$app/"
cp LICENSE "$app/Resources/LICENSE.txt"
cp -R Resources/*.lproj "$app/Resources/"
cp Resources/{reader.html,help.html,translate.py,parse_paper.py} "$app/Resources/"
/bin/bash Tools/notices.sh > "$app/Resources/ThirdParty.txt"
grep -q "python3.12/LICENSE.txt" "$app/Resources/ThirdParty.txt"
grep -q "dist-info/licenses/LICENSE.txt" "$app/Resources/ThirdParty.txt"
cp Components/{install.py,resources.py,MinerU.json,Translate.json} build/engines/Runtime.tgz "$app/Resources/"
for name in MinerU Translate; do
    hash=$(shasum -a 256 "Components/$name.json" | cut -d ' ' -f 1)
    plutil -insert "${name}Lock" -string "$hash" "$app/Info.plist"
done

iconset="$stage/Reader.iconset"
swift -module-cache-path "$stage/ModuleCache" Tools/GenerateIcon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Resources/Reader.icns"

bundle="$stage/YuReader.app"
if ! "$release"; then
    /usr/bin/codesign --force --sign - "$bundle"
    /usr/bin/codesign --verify --strict "$bundle"
    if [ -e "$out/YuReader.app" ]; then mv "$out/YuReader.app" "$stage/previous.app"; fi
    mv "$bundle" "$out/"
    printf 'Built %s/YuReader.app (ad hoc)\n' "$out"
    exit 0
fi

/bin/bash Tools/sign-runtime.sh "$stage" "$identity"
/usr/bin/codesign --force --options runtime --timestamp --sign "$identity" "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
# Retain diagnostics on any failure after the first upload.
trap 'echo "Unpublished submission retained in $stage" >&2' EXIT
notarize() {
    local name=$1 artifact=$2 id result
    result="$stage/$name-result.json"
    xcrun notarytool submit "$artifact" --keychain-profile "$profile" --output-format json > "$stage/$name-submit.json"
    id=$(plutil -extract id raw "$stage/$name-submit.json")
    echo "Waiting for Apple notarization ($name $id)"
    if ! xcrun notarytool wait "$id" --keychain-profile "$profile" --output-format json > "$result" ||
       [ "$(plutil -extract status raw "$result")" != Accepted ]; then
        xcrun notarytool log "$id" --keychain-profile "$profile" > "$stage/$name-notary-log.json" || true
        return 1
    fi
}

ditto -c -k --keepParent "$bundle" "$stage/YuReader.zip"
notarize app "$stage/YuReader.zip"
xcrun stapler staple "$bundle"
xcrun stapler validate "$bundle"
codesign --verify --deep --strict "$bundle"
spctl --assess --type execute --verbose=2 "$bundle"
syspolicy_check distribution "$bundle"

dmg="$stage/YuReader.dmg"
/bin/bash Tools/package-dmg.sh "$stage"
/usr/bin/codesign --timestamp --sign "$identity" "$dmg"
/usr/bin/codesign --verify --strict "$dmg"
notarize dmg "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
/usr/bin/codesign --verify --strict "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
(
    mount="$stage/verify"
    mkdir "$mount"
    hdiutil attach -nobrowse -noautoopen -readonly -mountpoint "$mount" "$dmg"
    trap 'hdiutil detach "$mount"' EXIT
    test "$(readlink "$mount/Applications")" = /Applications
    test -s "$mount/.background/Installer.tiff"
    test -s "$mount/.DS_Store"
    xcrun stapler validate "$mount/YuReader.app"
    codesign --verify --deep --strict "$mount/YuReader.app"
    spctl --assess --type execute --verbose=2 "$mount/YuReader.app"
    syspolicy_check distribution "$mount/YuReader.app"
    hdiutil detach "$mount"
    trap - EXIT
)
(cd "$stage" && shasum -a 256 YuReader.dmg > YuReader.dmg.sha256)
mv -f "$dmg" "$out/YuReader.dmg"
mv -f "$stage/YuReader.dmg.sha256" "$out/"
trap 'rm -rf -- "$stage"' EXIT
printf 'Published %s/YuReader.dmg (signed and notarized)\n' "$out"
