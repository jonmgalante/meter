#!/bin/bash
# Creates its own simulator and retains it and all evidence, including on failure.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
prior=${1:?Pass the accepted base SHA}
out=$(mktemp -d /private/tmp/meter-edit-rehearsal.XXXXXXXX)
mkdir "$out/prior"
git archive "$prior" | tar -x -C "$out/prior"
device=$(xcrun simctl create Meter-Disposable-Edit-Undo \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-1)
echo "Disposable simulator $device. Results $out"
bundle=com.jongalante.meter
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild -project "$out/prior/Meter.xcodeproj" -scheme MeteriOS -configuration Debug -destination "id=$device" \
    -derivedDataPath "$out/prior-build" build CODE_SIGNING_ALLOWED=NO > "$out/prior-build.log"
xcrun simctl install "$device" "$out/prior-build/Build/Products/Debug-iphonesimulator/MeteriOS.app"
data_path() {
    local path
    path=$(xcrun simctl get_app_container "$device" "$bundle" data) || return 1
    case "$path" in
        */CoreSimulator/Devices/"$device"/data/Containers/Data/Application/*) echo "$path" ;;
        *) return 1 ;;
    esac
}
store_path() { echo "$(data_path)/Library/Application Support/default.store"; }
audit() { python3 Tests/EditUndo/audit.py "$1" "$(store_path)" "$out/$2.json"; }
reopen() { xcrun simctl launch --terminate-running-process "$device" "$bundle"; }
initial=$(data_path)
mkdir -p "$initial/Library/Application Support" "$initial/Documents"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -D PRIOR_FIXTURE -sdk "$sdk" -target "$(uname -m)-apple-ios26.1-simulator" \
    -module-name MeteriOS -module-cache-path "$out/modules" "$out/prior/MeteriOS/Models/ErgWorkout.swift" \
    MeteriOSTests/EditUndoFixture.swift Tests/EditUndo/MakePriorStore.swift -o "$out/seed"
xcrun simctl spawn "$device" "$out/seed" "$(store_path)"
python3 - "$(store_path)" "$initial/Documents/EditUndoPrior.store" <<'PY'
from pathlib import Path
import sqlite3, sys
source, target = map(Path, sys.argv[1:])
assert source.is_file() and not target.exists()
with sqlite3.connect(source.as_uri() + "?mode=ro", uri=True) as src, sqlite3.connect(target) as dst:
    src.backup(dst)
PY
audit record prior
reopen
sleep 3
xcrun simctl terminate "$device" "$bundle"
audit unchanged prior

run_test() {
    local name=$1 scheme=$2 method=$3
    xcodebuild -project Meter.xcodeproj -scheme "$scheme" -configuration Debug -destination "id=$device" \
        -parallel-testing-enabled NO -derivedDataPath "$out/build" -resultBundlePath "$out/$name.xcresult" \
        "-only-testing:$method" test CODE_SIGNING_ALLOWED=NO > "$out/$name.log"
}
ui=MeteriOSEditUITests/EditUndoRehearsal
scheme=MeteriOSEditRehearsal
run_test Unit MeteriOS MeteriOSTests/WorkoutChangeTests
audit migrated prior
audit record upgraded
run_test Cancel "$scheme" "$ui/testCancelBackgroundSwipeAndUnchangedSave"
reopen
audit unchanged upgraded
audit record after-cancel
TEST_RUNNER_METER_EDIT_PHASE=notes run_test Notes "$scheme" "$ui/testNotesOnlyEdit"
reopen
audit notes upgraded
audit record notes
TEST_RUNNER_METER_EDIT_PHASE=workflow run_test Workflow "$scheme" "$ui/testDeleteEditUndoAcrossTabs"
reopen
audit workflow notes
audit record workflow
TEST_RUNNER_METER_EDIT_PHASE=adds run_test Adds "$scheme" "$ui/testBothManualAddRoutes"
reopen
audit adds workflow
audit record adds
TEST_RUNNER_METER_EDIT_PHASE=expiry run_test Expiry "$scheme" "$ui/testStackUsesDisplayedTokenAndExpiresOnRelaunch"
reopen
audit expired adds
audit record after-relaunch
xcrun simctl shutdown "$device"
