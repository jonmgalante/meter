#!/bin/bash
set -euo pipefail
out=$1
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -target "$(uname -m)-apple-ios26.1-simulator" \
  -module-name MeteriOS -default-isolation MainActor -module-cache-path "$out/modules" \
  MeteriOS/Models/*.swift MeteriOS/Utilities/*.swift MeteriOS/Backup/*.swift \
  MeteriOS/Services/{NewWorkoutWriter,WorkoutRecord,WorkoutEditDraft,WorkoutChanges}.swift \
  MeteriOS/HealthExport/{AppleRowStore,ExportJournal,ExportQueue,HealthDeletion,HealthExports,RowExport}.swift \
  Tests/Duration/{Reconcile,DurationProbe}.swift -o "$out/duration-probe"
