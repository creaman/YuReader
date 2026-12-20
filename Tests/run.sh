#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cd "$(dirname "$PWD")"
run=(docker run --rm --network none -v "$PWD:/reader:ro" -w /reader)
"${run[@]}" swift:6.0-jammy sh -ec '
    swiftc -parse-as-library -swift-version 5 Sources/Library/ReadingPlace.swift Sources/Library/PDFTextMatch.swift Tests/ReadingPlaceTests.swift -o /tmp/places
    /tmp/places
    swiftc -parse-as-library -swift-version 5 Sources/App/ChatGeometry.swift Tests/ChatGeometryTests.swift -o /tmp/chat-geometry
    /tmp/chat-geometry
    swiftc Sources/Services/ModelScheduler.swift -parse-as-library -swift-version 5 Sources/Services/ModelPolicy.swift Sources/Reading/Evidence.swift Tests/EvidenceTests.swift -o /tmp/evidence
    /tmp/evidence
    swiftc -parse-as-library -swift-version 5 Sources/Services/JobQueue.swift Tests/JobQueueTests.swift -o /tmp/queue
    /tmp/queue
    sh Tests/stability.sh
    swiftc -parse-as-library -swift-version 5 Sources/Library/Storage.swift Tests/PreferencesTests.swift -o /tmp/prefs
    /tmp/prefs
    swiftc -parse-as-library -swift-version 5 Sources/Services/ModelPolicy.swift Sources/Services/ModelPreferences.swift Tests/ServiceCardTests.swift -o /tmp/cards
    /tmp/cards
    swiftc -parse-as-library -swift-version 5 Sources/Library/Storage.swift Sources/Library/Import.swift Tests/ImportTests.swift -o /tmp/imports
    /tmp/imports
    sh Tests/reading.sh'
"${run[@]}" node:22-alpine node Tests/reader.js
"${run[@]}" --entrypoint bash mcr.microsoft.com/playwright:v1.63.0-noble -ec '
    /ms-playwright/chromium-*/chrome-linux*/chrome --no-sandbox --headless --disable-gpu --disable-dev-shm-usage --remote-debugging-port=9222 >/tmp/log 2>&1 &
    sleep 1
    timeout 30 node Tests/browser.mjs'
"${run[@]}" yureader-checks:local sh -ec 'python -B Tests/components.py && python -B Tests/engines.py && sh Tests/runtime.sh'
