#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 ]]; then
    echo "Usage: bash Tests/interaction.sh fixture-folder" >&2
    exit 2
fi
source Tests/native-probe.sh Tests/Interaction.swift
"$work/probe" "$@"
