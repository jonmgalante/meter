# Workouts history rehearsal

On a Mac with Xcode 26.1.1 and the iOS 26.1 simulator runtime, run the following from the feature checkout.

```sh
bash Tests/History/rehearse.sh
```

The script creates a new iPhone 17 simulator and prints its identifier and results directory. It compiles the fixture generator with the reviewed model, installs the reviewed app, then updates the same app container in place. Results include XCTest bundles, the timed lookup and independent SQLite snapshots. A failure stops the script and retains the simulator and its store for inspection.

The fixture spans nearly two years. A and B are on the same stored day and share their workout UUID and one group UUID. A is first in the full log. B is first for `4x1k 2:30`. B's recorded split is 1:53.7/500 m, with 4,500 m of work and a 4,950 m session. Only B and C have the same full ordered structure. The fixture also includes reversed groups, unknown and zero rest, an incomplete group, total-only sessions and an unattached piece.

The read-only audit compares every stored workout and piece field, physical row key, ownership link and persistent-history entry. It checks the two Files attachments against that same reference while just B is visible. A separate phase explicitly deletes B after sorting. The audit expects one transaction deleting B and its two pieces. The final phase saves one workout through each Add entry point and verifies the four expected inserts.

## Spare iPhone

1. Prepare a disposable prior-build history on a spare iPhone. Independently record the fields, ownership, totals and latest matching split. Rehearse the signed in-place update over the same app installation and compare the records again after relaunch.
2. Start a stopwatch in the full, newest-first Workouts tab. Search for `4x1k 2:30` and read the first matching group's recorded split. Record the time, model and iOS version. The target is under 10 seconds.
3. With VoiceOver, open B and check its notes. Use the row actions for Show Similar and Delete on disposable data. Check the direction of both swipes, full-swipe deletion, the delete announcement, Clear Filters and the surviving workouts after relaunch.
4. Send a filtered export to a test mailbox. On the receiving spare device, open the CSV, save the JSON to Files and restore it into a clean disposable installation. Compare the restored graph and totals with the independent record. The backup rehearsal gives the attachment and repeat-import checks. [Backup rehearsal](../BackupRehearsal.md)

Verified independent recovery of the everyday phone's actual history and a passing in-place update rehearsal are prerequisites for distribution or installation there.
