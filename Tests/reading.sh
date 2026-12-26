#!/bin/sh
set -eu
cd /reader
swiftc Sources/Services/ModelScheduler.swift -parse-as-library -swift-version 5 Sources/Library/Storage.swift \
  Sources/Reading/Note.swift Sources/Reading/DeepReading.swift \
  Sources/Reading/Illustration.swift \
  Sources/Reading/ArticleHTML.swift \
  Sources/Reading/ReadingLimits.swift Sources/Reading/Decode.swift \
  Sources/Reading/Evidence.swift Sources/Services/ModelPolicy.swift Sources/Reading/EvidenceAudit.swift Sources/Reading/FactSheet.swift Sources/Reading/FactAudit.swift Sources/Reading/TeachingPlan.swift Sources/Reading/Study.swift Sources/Reading/ReadingGuide.swift Sources/Reading/StudyNotes.swift Sources/Reading/Reranking.swift Sources/Knowledge/*.swift Sources/Chat/*.swift Tests/ChatTests.swift -I Tests/SQLite3 -Xlinker -l:libsqlite3.so.0 Tests/ReadingTests.swift -o /tmp/reading
/tmp/reading
