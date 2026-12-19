#!/bin/bash
# Assemble the static site locally. No credentials or deployment steps.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d build-site.XXXXXXXX)
trap 'rm -rf -- "$out"' EXIT
cp Website/{CNAME,index.html,contact.html,privacy.html,licenses.html,icon.png,style.css} "$out/"
cp Docs/images/reading.png "$out/"
cp LICENSE "$out/LICENSE.txt"
cp Docs/ComponentSources.tsv "$out/components.tsv"
cp Resources/ComponentLicenses.txt "$out/notices.txt"
cp Resources/RuntimeLicenses.txt "$out/runtime-notices.txt"
mkdir -p build
target=$(mktemp -d build/website.XXXXXXXX)
cp "$out"/* "$target/"
echo "$target"
