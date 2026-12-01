# Apple Health export rehearsal

Run on an Apple silicon Mac with Xcode 26.1.1 and the iOS 26.1 simulator runtime. The Apple Health display assertions use English and kilometers.

```sh
python3 Tests/HealthExport/rehearse.py
```

The driver creates a new simulator named `Meter-Disposable-Health-Export`. It builds the pinned old release, seeds its normal on-disk SwiftData store with two synthetic sessions on June 12, 2025 and a detached piece, and installs the candidate over that app. The UI and real Health checks require that simulator name and an explicit test phase. Every stage compares all entity columns, raw date and split values, UUIDs, owners, daily meters, schema hashes, store UUID and persistent history with the initial independent SQLite snapshot. The printed local evidence folder holds the store families, checksums, commands and XCTest bundles.

The first authorization is for Rowing Distance. The 5,000 m row includes four 1,000 m intervals and 1,000 m of extras. Its same-day companion has 6,000 m. Apple Health shows an 11 km day containing two noon samples and an empty Workouts history. The test opens both samples’ details. After the test confirms the interval session’s actual finish and whole-session elapsed time, it allows Workouts. The source check requires exactly one indoor rowing workout linked to the replacement quantity and the same 11,000 m total. The display checks keep screenshots and accessibility hierarchies in the XCTest results.

The isolated writer tests cover DST, travel, a missing or ambiguous local row, changed totals, denied grants, an unverified association, lost acknowledgments, pause and retry, either deletion choice, Undo and a restored UUID. A separate synthetic log exercises a confirmed 2k in 7:30.7, timed revisions, deletion, Undo, opt-in from manual Save and external removal using the simulator’s real HealthKit store. All authorization requests have an empty read set.

The manual-removal test swipes the unique synthetic 6 km entry in Apple Health and confirms that only the 5 km entry remains. Meter must leave that deletion alone on relaunch. An explicit restore recreates the selected distance at a higher revision. A second journal recognizes both restored app UUIDs and adopts receipts without changing any Health object. A separate zero-meter fixture verifies that an explicitly recorded zero can be saved once, read back and recognized on another preview.

Physical-device checks remain a separate approval step. The primary phone requires independently verified recovery of its history and a passing in-place upgrade rehearsal.
