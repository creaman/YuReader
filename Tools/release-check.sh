#!/bin/bash
# Local checks only. Never create a tag or change the working tree.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "Release blocked: $1" >&2; exit 1; }
plutil -lint Info.plist >/dev/null
if plutil -extract YuReaderChannel raw Info.plist >/dev/null 2>&1; then fail "test channel"; fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]] || fail "invalid version or build"
[[ $(git rev-parse --show-toplevel) == "$PWD" ]] || fail "use a repository checkout"
state=$(git status --porcelain --untracked-files=all)
[[ -z $state ]] || fail "uncommitted source changes"
tag="v$version"
if git show-ref --verify --quiet "refs/tags/$tag-build.$build"; then tag="$tag-build.$build"; fi
[[ $(git rev-parse --verify "refs/tags/$tag^{commit}") == "$(git rev-parse HEAD)" ]] || fail "expected $tag on HEAD"
for file in LICENSE README.md README.en.md SECURITY.md CHANGELOG.md CONTRIBUTING.md Docs/images/reading.png Docs/ComponentSources.tsv Docs/ResourceHashes.tsv Docs/{PRIVACY,THIRD_PARTY,BUILD,TESTING,DISTRIBUTION,RELEASE_REVIEW,ACCEPTANCE,COPYRIGHT}.md Tools/runtime-notices.sh Resources/{Dependencies.tsv,ComponentLicenses.txt,RuntimeLicenses.txt}; do
    git ls-files --error-unmatch "$file" >/dev/null && test -s "$file" || fail "missing $file"
done
echo "Verified v$version ($build) source tree"
