#!/bin/bash
# Rehearse the upload and acceptance gates using inert substitutes only.
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n build.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sed -n '/^# Retain diagnostics/,$p' build.sh |sed 's@/usr/bin/codesign@codesign@g;s@/bin/bash Tools/package-dmg.sh@make_image@g' > "$work/flow"
grep -q 'notarize app' "$work/flow"
mkdir "$work/candidate"
cp Info.plist "$work/candidate/"
plutil -remove YuReaderChannel "$work/candidate/Info.plist" 2>/dev/null || true
plutil -insert YuReaderChannel -string "Test" "$work/candidate/Info.plist"
# Only exercise the channel check, with no signing commands in the fixture.
awk '/^    # Verify the source/ {found=1;exit} {print} END {if (!found) exit 1}' build.sh > "$work/candidate/guard.sh"
echo 'fi' >> "$work/candidate/guard.sh"
bash "$work/candidate/guard.sh" --app
if bash "$work/candidate/guard.sh" --release 2>"$work/reason"; then exit 1; fi
grep -q 'Release blocked' "$work/reason"
plutil -remove YuReaderChannel "$work/candidate/Info.plist"
bash "$work/candidate/guard.sh" --release
echo "PASS test channel guard before signing"
cd "$work"
trace="$work/trace"
event(){ echo "$*" >> "$trace"; }
xcrun(){
    event "$@"
    if [[ $1 == notarytool && $2 == submit ]]; then echo id; fi
    if [[ $1 == notarytool && $2 == wait ]]; then echo status; fi
}
plutil(){
    if [[ $2 == id ]]; then echo fake
    elif [[ $4 == *"$reject-result.json" ]]; then echo Invalid
    else echo Accepted; fi
}
ditto(){ event zip; }
make_image(){ event package; echo test > "$dmg"; }
codesign(){ event codesign; }
spctl(){ event spctl; }
syspolicy_check(){ event "distribution $2"; }
hdiutil(){
    event "$1"
    if [[ $1 == attach ]]; then
        mkdir -p "$mount/.background"
        ln -s /Applications "$mount/Applications"
        echo layout > "$mount/.DS_Store"
        echo image > "$mount/.background/Installer.tiff"
    fi
}
stage=stage
bundle=stage/YuReader.app
profile=test
identity=test
out=out
mkdir out
for reject in app dmg neither; do
    stage="stage-$reject"
    bundle="$stage/YuReader.app"
    mkdir "$stage"
    : > "$trace"
    set +e
    (set -e; source ./flow)
    code=$?
    set -e
    if [[ $reject != neither ]]; then
        [[ $code != 0 && ! -f out/YuReader.dmg ]]
        if [[ $reject == app ]]; then ! grep -qx package "$trace" || exit 1; fi
    else
        [[ $code == 0 ]]
        (cd out && shasum -a 256 -c YuReader.dmg.sha256)
        grep -E '^(stapler staple|package|distribution|attach|detach)' "$trace" >actual
        printf '%s\n' "stapler staple $bundle" "distribution $bundle" package "stapler staple $stage/YuReader.dmg" attach "distribution $stage/verify/YuReader.app" detach >expected
        diff -u expected actual
    fi
done
echo "PASS release gates with mock app rejection, image rejection and double stapling"
