#!/bin/bash
set -euo pipefail
runtime=build/engines/Runtime.tgz
cat Resources/ComponentLicenses.txt
inventory=Resources/Dependencies.tsv
for engine in Translate MinerU; do
    lock="Components/$engine.json"
    digest=$(shasum -a 256 "$lock" | awk '{print $1}')
    if ! awk -F '\t' -v name="$engine" -v hash="$digest" 'NF==2 && $1==name && $2==hash {ok=1} END {exit !ok}' "$inventory"; then
        echo "Refresh $inventory for $engine before building." >&2
        exit 1
    fi
done
printf '\n\n按需安装的组件依赖 · 名称、版本、上游许可元数据和项目链接\n'
printf '各组首行附组件清单 SHA-256。摘要仅供检索，完整条款及版权声明请查阅相应版本的许可文件。\n'
cat "$inventory"
printf '\n\n内置运行时 · CPython 3.12.16 · python-build-standalone\nhttps://github.com/astral-sh/python-build-standalone\n'
tar -tzf "$runtime" | grep -E 'python3.12/LICENSE.txt$|pip-[^/]+.dist-info/licenses/.+(LICENSE[^/]*|COPYING)$|dist-info/licenses/(LICENSE|AUTHORS).txt$' |
while IFS= read -r path; do
    printf '\n\n%s\n\n' "$path"
    tar -xOzf "$runtime" "$path"
done

cat Resources/RuntimeLicenses.txt
