"""Read back quiescent, disposable stores independently of any Meter model or calculation."""
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import sqlite3
import struct


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def preserve(path, directory):
    directory.mkdir(parents=True)
    hashes = {}
    for file in path.parent.glob(path.name + "*"):
        if file.is_file():
            copy = directory / file.name
            shutil.copyfile(file, copy)
            hashes[file.name] = digest(copy)
            assert hashes[file.name] == digest(file)
    (directory / "checksums.json").write_text(json.dumps(hashes, indent=2))
    assert path.name in hashes


def snapshot(path):
    assert path.is_file(), path
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
    def raw(value):
        if isinstance(value, bytes):
            return value.hex()
        if isinstance(value, float):
            return struct.pack(">d", value).hex()
        return value
    try:
        db.execute("BEGIN")
        def table(name):
            cursor = db.execute("SELECT * FROM " + name + " ORDER BY Z_PK")
            keys = [col[0] for col in cursor.description]
            return [dict(zip(keys, map(raw, row))) for row in cursor]
        metadata = plistlib.loads(db.execute("SELECT Z_PLIST FROM Z_METADATA").fetchone()[0])
        return {"workouts": table("ZERGWORKOUT"), "pieces": table("ZERGPIECE"),
                "transactions": table("ATRANSACTION"), "changes": table("ACHANGE"),
                "owners": [[raw(pid), raw(wid)] for pid, wid in db.execute(
                    "SELECT p.ZID,w.ZID FROM ZERGPIECE p LEFT JOIN ZERGWORKOUT w ON p.Z2PIECES=w.Z_PK ORDER BY p.Z_PK")],
                "dailyMeters": [[raw(day), meters] for day, meters in db.execute(
                    "SELECT ZDAYKEY,SUM(ZTOTALMETERS) FROM ZERGWORKOUT GROUP BY ZDAYKEY ORDER BY ZDAYKEY")],
                "uuid": db.execute("SELECT Z_UUID FROM Z_METADATA").fetchone()[0],
                "schema": {k: raw(v) for k, v in metadata["NSStoreModelVersionHashes"].items()}}
    finally:
        db.close()


def unchanged(before, after):
    for key in before:
        assert before[key] == after[key], "Unexpected difference in " + key


def timing_upgrade(old, new):
    for key in ("owners", "dailyMeters", "uuid", "changes"):
        assert old[key] == new[key], key
    for key in ("workouts", "pieces"):
        assert len(old[key]) == len(new[key])
        for a, b in zip(old[key], new[key]):
            assert a == {k: b[k] for k in a}
            assert all(b[k] is None for k in b.keys() - a.keys())
    assert new["transactions"][:len(old["transactions"])] == old["transactions"]
