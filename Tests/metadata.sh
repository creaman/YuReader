#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 ]]; then
    echo "Usage: bash Tests/metadata.sh fixture-folder" >&2
    exit 2
fi
source Tests/native-probe.sh Tests/MetadataImport.swift
for phase in import reopen; do
    sandbox-exec -p '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny network-bind (local ip "*:*"))' "$work/probe" "$1" "$phase"
done
node Tests/metadata.cjs "$1" "$TEST_LIBRARY"
