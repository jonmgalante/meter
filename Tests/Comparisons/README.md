# Workout comparison rehearsal

On an Apple silicon Mac with Xcode 26.1.1 and the iOS 26.1 simulator runtime, run from the feature checkout.

```sh
python3 Tests/Comparisons/rehearse.py
```

The script creates a dedicated iPhone 17 simulator, builds the unmodified public Release at `d66b0a2860c2ffb2507a434a1183bced1e4625ca`, and populates its on-disk store with synthetic workouts through the old schema. It installs the comparison Release in place, opens and clears a comparison, relaunches, and compares every SQLite row, raw date and split, UUID, piece owner, day total, schema hash and persistent-history entry. Evidence and any failed store with its companions stay in the printed directory under `/private/tmp`.

For a checkout that also has the separate history and timing work, run the integration variant.

```sh
python3 Tests/Comparisons/rehearse.py --timing-ref feature/exact-times-and-duration
```

It exercises the same comparison sources with that checkout’s model and writers. A filtered log must return to the same search after clearing. A separate explicit Edit changes one group’s measured work time. The UI must recompute its best, and the independent readback permits only that update. The unit suite also exercises timed distances, Undo, and JSON restore on disposable stores.

The public fixture includes a single 2k at 1:52.6 per 500 m and a 4 × 2k group at 1:45.0. Summary’s existing pace-based highlight reports approximately 7:00.0 for 2k. A historical single-2k comparison uses the single’s estimated 7:30.4. These fixtures document the two definitions for review.
