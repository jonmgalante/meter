"""Independent SQLite readback for disposable stores. No SwiftData decoding or model helpers."""
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import sqlite3
import struct


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def raw(v):
    if isinstance(v, float):
        return struct.pack(">d", v).hex()
    if isinstance(v, bytes):
        return v.hex()
    return v


def db_read(path):
    assert path.is_file(), path
    return sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)


def graph(path):
    db = db_read(path)
    try:
        db.execute("BEGIN")
        def rows(sql):
            return [[raw(v) for v in row] for row in db.execute(sql)]
        workouts = rows("SELECT ZID,Z_PK,ZSTARTDATE,ZDAYKEY,ZTITLE,ZTOTALMETERS,ZNOTES FROM ZERGWORKOUT ORDER BY Z_PK")
        pieces = rows("SELECT p.ZID,p.Z_PK,p.ZORDERINDEX,p.ZREPS,p.ZMETERSPERREP,p.ZRESTSECONDS,"
                      "p.ZAVGSPLITSECPER500,w.ZID FROM ZERGPIECE p LEFT JOIN ZERGWORKOUT w ON w.Z_PK=p.Z2PIECES ORDER BY p.Z_PK")
        columns = {r[1] for r in db.execute("PRAGMA table_info(ZERGPIECE)")}
        outcomes = None
        if "ZTARGETDURATIONMSPERREP" in columns:
            outcomes = {
                "sessions": rows("SELECT ZID,ZSESSIONELAPSEDMS FROM ZERGWORKOUT ORDER BY Z_PK"),
                "groups": rows("SELECT ZID,ZTARGETDURATIONMSPERREP,ZMEASUREDGROUPWORKMS,ZACHIEVEDGROUPMETERS,"
                               "ZACHIEVEDMETERSBYREPDATA FROM ZERGPIECE ORDER BY Z_PK"),
            }
        metadata = plistlib.loads(db.execute("SELECT Z_PLIST FROM Z_METADATA").fetchone()[0])
        return {"workouts": workouts, "pieces": pieces, "outcomes": outcomes,
                "transactions": rows("SELECT * FROM ATRANSACTION ORDER BY Z_PK"),
                "authors": rows("SELECT COALESCE(s.ZNAME,t.ZAUTHOR) FROM ATRANSACTION t LEFT JOIN ATRANSACTIONSTRING s "
                                "ON s.Z_PK=t.ZAUTHORTS ORDER BY t.Z_PK"),
                "changes": rows("SELECT * FROM ACHANGE ORDER BY Z_PK"),
                "buckets": rows("SELECT ZDAYKEY,SUM(ZTOTALMETERS) FROM ZERGWORKOUT GROUP BY ZDAYKEY ORDER BY ZDAYKEY"),
                "storeUUID": db.execute("SELECT Z_UUID FROM Z_METADATA").fetchone()[0],
                "entities": {key: raw(val) for key, val in metadata["NSStoreModelVersionHashes"].items()},
                "schemaChecksum": metadata.get("NSStoreModelVersionChecksumKey"),
                "modelIdentifiers": metadata.get("NSStoreModelVersionIdentifiers", [])}
    finally:
        db.close()


def preserve(store, folder):
    """Call with the synthetic store quiescent. Keep an untouched family and a coherent copy for opening."""
    folder.mkdir(parents=True)
    files = [store] + [p for suffix in ("-wal", "-shm", "-journal") if (p := Path(str(store) + suffix)).exists()]
    expected = {p.name: digest(p) for p in files}
    for p in files:
        shutil.copyfile(p, folder / p.name)
    assert expected == {p.name: digest(p) for p in files} == {p.name: digest(folder / p.name) for p in files}
    (folder / "checksums.json").write_text(json.dumps(expected, indent=2))
    db = db_read(store)
    clone = sqlite3.connect(folder / "coherent.sqlite")
    try:
        db.backup(clone)
        clone.execute("PRAGMA journal_mode=DELETE")
    finally:
        clone.close()
        db.close()
    return graph(folder / "coherent.sqlite")


def migrated(prior, current):
    for key in ("workouts", "pieces", "buckets", "storeUUID"):
        assert prior[key] == current[key], key
    assert prior["outcomes"] is None and prior["entities"] != current["entities"]
    assert all(all(v is None for v in row[1:]) for table in current["outcomes"].values() for row in table)
    assert prior["changes"] == current["changes"]
    count = len(prior["transactions"])
    assert prior["transactions"] == current["transactions"][:count]
    assert prior["authors"] == current["authors"][:count]
    markers = current["authors"][count:]
    assert not markers or (len(markers) == 1 and markers[0][0].startswith(
        "com.apple.coredata.schemamigrator: lightweight migration from model with digest ")), markers
