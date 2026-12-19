#!/bin/sh
# Fetch the original macOS standalone archive. Never extract or run it here.
set -eu
cd "$(dirname "$0")"
cd ..
dest=build/engines/Runtime.tgz
file=cpython-3.12.16%2B20261211-aarch64-apple-darwin-install_only_stripped.tar.gz
path=python-build-standalone/releases/download/20261211/$file
digest=3bd0bed8be496ce15ab7cd4e6d0426a43d72c238c3e101a618f078b8204ce937

verify() {
    printf '%s  %s\n' "$digest" "$1" | /usr/bin/shasum -a 256 -c - >/dev/null
}

mkdir -p build/engines
if [ "${REBUILD_RUNTIME:-0}" != 1 ] && [ -s "$dest" ] && verify "$dest"; then
    echo "Verified cached runtime"
    exit 0
fi

tmp=$(mktemp "$dest.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
for origin in https://releases.astral.sh/github https://github.com/astral-sh; do
    echo "Downloading $file from $origin"
    if /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 300 \
        -o "$tmp" "$origin/$path" && verify "$tmp"; then
        chmod 644 "$tmp"
        mv -f "$tmp" "$dest"
        echo "Verified runtime SHA-256: $digest"
        exit 0
    fi
    echo "Runtime download or verification failed: $origin" >&2
done
echo "Cannot obtain the pinned runtime. Check network access and the release digest." >&2
exit 1
