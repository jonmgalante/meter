"""Verify that the installed unversioned simulator Release created and populated the starting store."""
import json
from pathlib import Path
import plistlib
import sys
from store_audit import digest, preserve


def record(store, installed, built, root, base, runtime):
    info = plistlib.loads((installed / "Info.plist").read_bytes())
    executable = info["CFBundleExecutable"]
    assert digest(installed / executable) == digest(built / executable)
    assert info["CFBundleIdentifier"] == "com.jongalante.meter"
    old = preserve(store, root / "old-release-only")
    assert old["outcomes"] is None and len(old["workouts"]) == len(old["pieces"]) == len(old["transactions"]) == 1
    assert old["workouts"][0][5] == 3817 and old["pieces"][0][-1] == old["workouts"][0][0]
    assert len(old["changes"]) == 2
    identity = {"git": base, "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
                "bundleID": info["CFBundleIdentifier"], "executableSHA256": digest(installed / executable),
                "runtime": runtime, "logicalURL": "Library/Application Support/default.store",
                "storeUUID": old["storeUUID"], "schemaChecksum": old["schemaChecksum"], "entityHashes": old["entities"]}
    (root / "prior-identity.json").write_text(json.dumps(identity, indent=2))
    print(json.dumps(identity, indent=2))


if __name__ == "__main__":
    record(*map(Path, sys.argv[1:5]), *sys.argv[5:])
