#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 2 ]]; then
    echo "Usage: bash Tests/find.sh fixture-folder paired-folder" >&2
    exit 2
fi
suite=PDFFindTests
if [[ ${RECOVERY_ONLY:-0} == 1 ]]; then suite=AnnotationRecovery; fi
if [[ ${HIGHLIGHTS_ONLY:-0} == 1 ]]; then suite=HighlightTests; fi
if [[ ${HIGHLIGHT_WINDOW:-0} == 1 ]]; then suite=HighlightWindow; fi
if [[ ${SCROLL_ONLY:-0} == 1 ]]; then suite=ScrollTests; fi
source Tests/native-probe.sh "Tests/${suite}.swift"
if [[ "$suite" == AnnotationRecovery ]]; then
    for round in {1..10}; do
        result=0
        "$work/probe" kill || result=$?
        [[ "$result" == 137 ]]
        "$work/probe" restore
        echo "RECOVER $round"
    done
    exit 0
fi
sandbox-exec -p '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny network-bind (local ip "*:*"))' "$work/probe" "$1" "$2"
