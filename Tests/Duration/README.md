# Exact times, duration targets and store recovery

Run the complete Release rehearsal from the feature checkout on an Apple silicon Mac with Xcode and the iOS 26.1 iPhone 17 simulator runtime.

```sh
python3 Tests/Duration/rehearse.py
```

The driver creates two disposable simulators and prints the evidence directory under `/private/tmp`. The first simulator installs the unversioned Release from `d66b0a2860c2ffb2507a434a1183bced1e4625ca`. A UI test enters a synthetic workout through its normal Add screen. The driver verifies the installed executable against an independent Release build and records the bundle version, build, logical store URL, runtime, store UUID and both entity hashes. The frozen model in `FrozenV1` is the exact source blob `db649dbd4983825b881c314f825f7a450b40a5a8`. A separately identified old-schema writer adds legacy edge cases to that disposable store.

The driver preserves the SQLite database and its companions before installing the candidate over the old Release. Each cold open gets an independent SQLite readback of all historical fields, binary64 bits, physical rows, UUIDs, owner links, stored day buckets, session totals and change history. The first open may append Core Data’s identified lightweight-migration transaction with zero record changes. The second open, browsing and canceled drafts must match the migrated store exactly. XCTest also exercises the value editor, filters, Repeat, Edit, Undo, failure and retry.

Version 2 uses nullable integer milliseconds. Its ordered per-rep result is the base64 representation of the stored JSON array bytes. This preserves both the ordered numbers and their original bytes. A group-total achievement and per-rep achievements are mutually exclusive. Archive-local indices retain ownership independently of app UUIDs. Version 1 imports leave the five additional fields nil. The CSV includes integer milliseconds and readable clocks.

## Recovery rehearsal

The second simulator installs the verified old binary and receives a separate copy of the preserved **pre-upgrade** file family. The old Workouts UI opens the restored 6,000 m “River six” session. The driver then compares the quiescent store with the original legacy graph before upgrading it again. The migrated store, its companions and the newer lossless export stay separate. Changing the source revision does not reverse a store migration.

The recovery simulator then upgrades forward. The offline probe compares three validated v2 exports by UUID and complete workout graph. It carries forward later additions and edits, preserves a distinct edit from the recovered copy, and rejects ambiguous IDs, missing baseline groups or divergent edits to the same graph. Its output must be a new file. The rehearsal restores that output into an empty candidate store and independently verifies every field, raw result and link. Normal in-app import continues to skip conflicts.

To reconcile three synthetic exports during a disposable rehearsal, run the probe on its simulator.

```sh
xcrun simctl spawn "$DISPOSABLE_UDID" "$EVIDENCE/duration-probe" reconcile \
  "$EVIDENCE/baseline.json" "$EVIDENCE/newer.json" \
  "$EVIDENCE/recovered.json" "$EVIDENCE/reconciled.json"
```

The driver also injects an SQLite Save failure, interrupts an insert while uncommitted pages are in the WAL, interrupts after commit and verifies idempotent retry. The failed-open phase uses an intentionally damaged disposable copy and checks the error screen and retained bytes. The evidence directory and simulator files remain available after a failed check.
