# Meter backup rehearsal

## On a Mac

Use the shared MeteriOS scheme and a disposable iOS 26.1 or later simulator. The app keeps its production bundle ID. Each unit test creates a separate temporary on-disk store.

```sh
xcodebuild -project Meter.xcodeproj -scheme MeteriOS \
  -destination "id=$DISPOSABLE_SIMULATOR_UDID" -parallel-testing-enabled NO test
python3 Tests/Interruption/run.py "$DISPOSABLE_SIMULATOR_UDID"
```

The second command runs a separate importer process on the booted simulator. An AFTER INSERT trigger writes enough uncommitted pages to spill into the SQLite WAL. The probe kills itself inside that transaction and, on a second run, immediately after a successful commit. An independent SQLite reader checks every row and ownership link plus the history transactions after each kill.

The fixture was created using `ErgWorkout.swift` from commit `d66b0a2860c2ffb2507a434a1183bced1e4625ca`, Xcode 26.1.1 and the iOS 26.1 simulator. The generator is `Tests/Fixture/MakePriorStore.swift`. Compile it with that revision’s model source and the simulator SDK, using module name `MeteriOS`. Run it with a fresh file URL path, close it, then use SQLite’s `.backup` to consolidate the database and WAL. The bundled result is `MeteriOSTests/ReviewedFixture.sqlite`. `StoreFixture.swift` contains the independent field-by-field expectations.

The fixture has three workouts, three pieces and one unattached piece. Two November 25 workouts total 7,100 m. The earlier 17 m workout brings the full history to 7,117 m. The mixed session includes two ordered groups, a fractional split, a stored zero rep count, a non-midnight day key and quoted Unicode notes with a line break.

## Spare iPhone and Mail

1. On a spare iPhone running the prior build, enter disposable same-day mixed and total-only workouts. Record their dates, session totals, rest, splits and notes independently. Include a blank rest, a zero rest and notes with a comma, quotes and a line break.
2. Install the candidate over that copy in place. Relaunch. Compare Workouts, detail and Summary with the recorded values.
3. In Workouts, open **Workout backups → Export & Share → Mail**. Send the synthetic history to a test mailbox. On the receiving device confirm that both dated attachments arrived in the same message.
4. Open the received CSV in Numbers or a CSV reader. Check one row per workout, group order, split units, blank versus zero rest, multiline notes and session totals. Save the received JSON attachment to Files.
5. On a clean, disposable installation, choose **Workouts → Workout backups → Import Backup** and pick the saved attachment. Check the dates and new counts, cancel, and verify the log is still empty. Import again, confirm once, then relaunch. Compare Workouts, detail and Summary with the independent record.
6. Pick the same file again. Expect all records to be identical and zero new or conflicting records. Also test **Save to Files** from the share sheet and confirm both files arrive together.

The filenames and CSV timestamps use UTC. The CSV gives distances in meters and times in seconds. Version 1 JSON stores both dates as seconds since 2001-01-01 UTC and the recorded split as seconds per 500 m. Each is encoded as 16 hexadecimal digits holding its exact binary64 bit pattern. Nullable piece fields have explicit JSON nulls. Piece links index the archive’s piece table, starting at zero. During import, records connected by overlapping UUIDs are compared together, including piece ownership and record multiplicity.

Distribution and installation on the everyday iPhone require verified independent recovery of its actual history and a passing in-place update rehearsal.
