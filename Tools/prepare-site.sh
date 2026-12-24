#!/bin/bash
# Assemble the static site locally. No credentials or deployment steps.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d build-site.XXXXXXXX)
trap 'rm -rf -- "$out"' EXIT
cp Website/{CNAME,contact.html,privacy.html,licenses.html,site.css,reader.css,legal.css,cinema.css,site.js,field.js,light.js} "$out/"
cp -R Website/assets "$out/"
sed "s@[.][.]/Docs/images/@assets/@g" Website/index.html > "$out/index.html"
cp Docs/images/{discovery,following,reading,explainer,sidechat}.png "$out/assets/"
cp LICENSE "$out/LICENSE.txt"
cp Docs/ComponentSources.tsv "$out/components.tsv"
cp Resources/ComponentLicenses.txt "$out/notices.txt"
cp Resources/RuntimeLicenses.txt "$out/runtime-notices.txt"
mkdir -p build
target=$(mktemp -d build/website.XXXXXXXX)
cp -R "$out"/* "$target/"
echo "$target"
