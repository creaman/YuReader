#!/bin/sh
# Exercise the download script in an isolated, offline test container.
set -eu
mkdir -p /tmp/project/Tools /tmp/project/build/engines
cd /tmp/project
sed 's|/usr/bin/shasum -a 256|sha256sum|; s|/usr/bin/curl|/tmp/mock-download|' /reader/Tools/runtime.sh > Tools/runtime.sh
cat >/tmp/mock-download <<'MOCK'
#!/bin/sh
set -eu
echo call >> /tmp/requests
while [ "$1" != "-o" ]; do shift; done
case "$3" in
    https://github.com/*) if [ "${FAIL_BOTH:-0}" = 0 ]; then cp /reader/build/engines/Runtime.tgz "$2"; exit 0; fi ;;
esac
echo corrupt > "$2"
MOCK
chmod +x /tmp/mock-download
echo corrupt > build/engines/Runtime.tgz
sh Tools/runtime.sh >/dev/null 2>&1
test "$(wc -l < /tmp/requests)" -eq 2
sh Tools/runtime.sh >/dev/null
test "$(wc -l < /tmp/requests)" -eq 2
if REBUILD_RUNTIME=1 FAIL_BOTH=1 sh Tools/runtime.sh >/dev/null 2>&1; then exit 1; fi
test "$(wc -l < /tmp/requests)" -eq 4
cmp /reader/build/engines/Runtime.tgz build/engines/Runtime.tgz
test "$(ls build/engines | wc -l)" -eq 1
echo "PASS cache validation, fallback, offline reuse, failed refresh preserves verified archive"
