#!/bin/bash
# Run from a checkout containing the reviewed commit. Requires Xcode 26.1.1 and its iOS 26.1 runtime.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
reviewed=d66b0a2860c2ffb2507a434a1183bced1e4625ca
out=$(mktemp -d /private/tmp/meter-history-rehearsal.XXXXXXXX)
mkdir "$out/prior"
git archive "$reviewed" | tar -x -C "$out/prior"
device=$(xcrun simctl create Meter-Disposable-History-Rehearsal \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-1)
echo "Disposable simulator $device. Store and evidence retained in this simulator and $out."
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
common=(-destination "id=$device" -configuration Debug CODE_SIGNING_ALLOWED=NO)
xcodebuild -project "$out/prior/Meter.xcodeproj" -scheme MeteriOS "${common[@]}" \
    -derivedDataPath "$out/prior-build" build > "$out/prior-build.log"
bundle=com.jongalante.meter
xcrun simctl install "$device" "$out/prior-build/Build/Products/Debug-iphonesimulator/MeteriOS.app"
store_path() {
    local container
    container=$(xcrun simctl get_app_container "$device" "$bundle" data) || return 1
    case "$container" in
        */CoreSimulator/Devices/"$device"/data/Containers/Data/Application/*)
            echo "$container/Library/Application Support/default.store" ;;
        *) return 1 ;;
    esac
}
store=$(store_path)
mkdir -p "$(dirname "$store")"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -target "$(uname -m)-apple-ios26.1-simulator" \
    -module-name MeteriOS -module-cache-path "$out/modules" "$out/prior/MeteriOS/Models/ErgWorkout.swift" \
    Tests/History/MakeHistoryFixture.swift -o "$out/make-history"
xcrun simctl spawn "$device" "$out/make-history" "$store"
python3 Tests/History/audit.py "$store" "$out/prior.json" record
xcrun simctl launch --terminate-running-process "$device" "$bundle"
sleep 3
xcrun simctl terminate "$device" "$bundle"
python3 Tests/History/audit.py "$(store_path)" "$out/prior.json" unchanged

run_tests() {
    local name=$1 scheme=$2
    shift 2
    xcodebuild -project Meter.xcodeproj -scheme "$scheme" "${common[@]}" -parallel-testing-enabled NO \
        -derivedDataPath "$out/build" -resultBundlePath "$out/$name.xcresult" "$@" test > "$out/$name.log"
}
python3 Tests/EditUndo/audit.py record "$(store_path)" "$out/before-upgrade.json"
run_tests Unit MeteriOS -only-testing:MeteriOSTests/WorkoutHistoryTests -only-testing:MeteriOSTests/ExportTests
python3 Tests/EditUndo/audit.py migrated "$(store_path)" "$out/before-upgrade.json"
python3 Tests/History/audit.py "$(store_path)" "$out/upgraded.json" record
ui=MeteriOSHistoryUITests/HistoryRehearsal
scheme=MeteriOSHistoryRehearsal
run_tests Browse "$scheme" "-only-testing:$ui/testTimedLookupAndOpenFilteredB" \
    "-only-testing:$ui/testShowSimilarSortClearAndNumericFilters" "-only-testing:$ui/testFilteredShareAndBothAddAndDetailEntrypoints"
xcrun simctl launch --terminate-running-process "$device" "$bundle"
python3 Tests/History/audit.py "$(store_path)" "$out/upgraded.json" unchanged

# Only read the Files provider of the simulator created above. It starts empty.
storage="$HOME/Library/Developer/CoreSimulator/Devices/$device/data/Containers/Shared/AppGroup"
archives=("$storage"/*/"File Provider Storage"/Meter-Backup-*.json)
tables=("$storage"/*/"File Provider Storage"/Meter-Workouts-*.csv)
python3 Tests/History/audit_export.py "$out/prior.json" "${archives[@]}" "${tables[@]}"
TEST_RUNNER_METER_HISTORY_PHASE=delete run_tests Delete "$scheme" "-only-testing:$ui/testExplicitlyDeleteSortedB"
xcrun simctl launch --terminate-running-process "$device" "$bundle"
python3 Tests/History/audit.py "$(store_path)" "$out/upgraded.json" deleted-b
python3 Tests/History/audit.py "$(store_path)" "$out/post-delete.json" record
TEST_RUNNER_METER_HISTORY_PHASE=add run_tests Add "$scheme" "-only-testing:$ui/testSaveThroughBothAddEntrypoints"
xcrun simctl launch --terminate-running-process "$device" "$bundle"
python3 Tests/History/audit.py "$(store_path)" "$out/post-delete.json" added-two
grep 'Full Workouts tab' "$out/Browse.log"
xcrun simctl shutdown "$device"
