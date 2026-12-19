#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 ]]; then
    echo "Usage: bash Tests/library.sh fixture-folder" >&2
    exit 2
fi
source Tests/native-probe.sh Tests/LibraryBrowserTests.swift
sandbox-exec -p '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny network-bind (local ip "*:*"))' "$work/probe" "$1"
