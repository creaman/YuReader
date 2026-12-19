#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 5 ]]; then
    echo "Usage: bash Tests/soak.sh seconds folder1 folder2 folder3 folder4" >&2
    exit 2
fi
source Tests/native-probe.sh Tests/ReadingSoak.swift
"$work/probe" "$@"
