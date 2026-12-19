#!/bin/bash
# Regenerate the supplement offline from the pinned source archives.
set -euo pipefail
cd "$(dirname "$0")/.."
archives=${1:?Supply the directory containing rt-*.tarball}
printf '内置运行时 · 第三方补充声明\n'
printf 'CPython 3.12.16 · python-build-standalone 20261211 · macOS arm64\n'
printf '以下汇集构建依赖的上游声明，含备选库。实际链接范围以对应构建为准。\n'
for component in bzip2 expat libedit libffi mpdecimal ncurses openssl-3.5 sqlite tcl tk xz zlib-ng zlib zstd; do
    name="rt-$component.tarball"
    file="$archives/$name"
    hash=$(awk -F '\t' -v key="files/$name" '$1==key {print $3}' Docs/SourceArchives.tsv)
    [[ -n $hash && $(shasum -a 256 "$file" | cut -d ' ' -f1) == "$hash" ]] || { echo "Invalid $name" >&2; exit 1; }
    case "$component" in
        bzip2|libffi|zlib|zstd) paths="LICENSE" ;;
        expat|libedit|ncurses) paths="COPYING" ;;
        mpdecimal) paths="COPYRIGHT.txt" ;;
        openssl-3.5) paths="LICENSE.txt" ;;
        sqlite) paths="sqlite3.h" ;;
        tcl) paths="license.terms pkgs/itcl4.3.9/license.terms pkgs/thread3.0.7/license.terms" ;;
        tk) paths="license.terms macosx/license.terms" ;;
        xz) paths="COPYING.0BSD" ;;
        zlib-ng) paths="LICENSE.md" ;;
    esac
    root=$(tar tf "$file" | sed -n '1s@/.*@@p')
    for path in $paths; do
        printf '\n%s · %s/%s\n\n' "$component" "$root" "$path"
        if [[ $component == sqlite ]]; then
            tar xOf "$file" "$root/$path" | sed -n '2,10p'
        else
            tar xOf "$file" "$root/$path"
        fi
        printf '\n'
    done
done
