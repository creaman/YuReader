#!/bin/bash
# Sign only the staged copy. Never execute the interpreter during packaging.
set -euo pipefail
stage=$1
identity=$2
archive="$stage/YuReader.app/Contents/Resources/Runtime.tgz"
work="$stage/runtime"
mkdir "$work"
tar -xzf "$archive" -C "$work"
interpreter="$work/python/bin/python3.12"
test -x "$interpreter"
find "$work/python" -type f -exec file -N {} + | awk -F ': ' '/: *Mach-O/ { print $1 }' > "$work/macho"
grep -Fxq "$interpreter" "$work/macho"
echo "Signing $(wc -l < "$work/macho" | tr -d ' ') runtime binaries..."
# Finish the first private-key request before starting the batch.
echo "若钥匙串提示 /usr/bin/codesign 使用本团队的 Developer ID 私钥，可选择「始终允许」以记住授权。"
/usr/bin/codesign --force --timestamp --options runtime --sign "$identity" \
    --entitlements Tools/Python.entitlements "$interpreter"
/usr/bin/codesign --verify --strict "$interpreter"

# The remaining binaries share signing options, without the interpreter entitlement.
libraries=()
while IFS= read -r binary; do
    if [[ "$binary" != "$interpreter" ]]; then
        libraries+=("$binary")
    fi
done < "$work/macho"
if (( ${#libraries[@]} )); then
    /usr/bin/codesign --force --timestamp --options runtime --sign "$identity" "${libraries[@]}"
    /usr/bin/codesign --verify --strict "${libraries[@]}"
fi
COPYFILE_DISABLE=1 tar -czf "$archive" -C "$work" python
