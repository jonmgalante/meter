# Edit and Undo rehearsal

Run this from the feature checkout with Xcode 26.1.1 and the iOS 26.1 iPhone 17 simulator runtime.

```sh
bash Tests/EditUndo/rehearse.sh "$(git merge-base HEAD origin/main)"
```

The script creates a disposable simulator, builds the base revision and seeds its normal on-disk store with the base model. Unit tests work on separate copies. The feature then opens the original synthetic store in place. XCTest exercises the editor, both tabs, both manual Add routes and the scene’s Undo controls. The independent SQLite reader compares every raw field, owner, physical row and persistent-history entry against the agreed operations. Restoring a deletion creates new physical rows carrying their original app UUIDs.

The output directory holds reference snapshots, build logs and Xcode result bundles. The rehearsal stops at a failed check and retains the simulator, store and companions for inspection. Standalone unit tests create fresh temporary stores when the prior-build fixture is absent.
