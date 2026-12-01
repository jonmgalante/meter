"""Independently audit the reviewed SQLite schema in a disposable simulator. Requires a closed or committed store."""
import argparse
import json
import pathlib
import sqlite3
import struct


def snapshot(path):
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
    db.execute("BEGIN")
    def scalar(x):
        if isinstance(x, bytes):
            return x.hex()
        if isinstance(x, float):
            return struct.pack(">d", x).hex()
        return x
    def rows(sql):
        return [[scalar(v) for v in row] for row in db.execute(sql)]
    try:
        return dict(workouts=rows("SELECT Z_PK,ZID,ZSTARTDATE,ZDAYKEY,ZTITLE,ZTOTALMETERS,ZNOTES FROM ZERGWORKOUT ORDER BY Z_PK"),
                    pieces=rows("SELECT Z_PK,ZID,ZORDERINDEX,ZREPS,ZMETERSPERREP,ZRESTSECONDS,ZAVGSPLITSECPER500,Z2PIECES FROM ZERGPIECE ORDER BY Z_PK"),
                    transactions=rows("SELECT * FROM ATRANSACTION ORDER BY Z_PK"),
                    changes=rows("SELECT * FROM ACHANGE ORDER BY Z_PK"))
    finally:
        db.close()


def check_delete(before, after):
    (target,) = [w for w in before["workouts"] if w[4] == "Race rehearsal B" and w[6] == "Orchid finish · B detail"]
    owned = [p for p in before["pieces"] if p[-1] == target[0]]
    assert len(owned) == 2
    assert after["workouts"] == [w for w in before["workouts"] if w[0] != target[0]]
    assert after["pieces"] == [p for p in before["pieces"] if p[-1] != target[0]]
    assert after["transactions"][:-1] == before["transactions"]
    old = before["changes"]
    assert after["changes"][:len(old)] == old
    changes = after["changes"][len(old):]
    assert len(changes) == 3
    assert all(c[3] == 2 and c[6] == after["transactions"][-1][0] for c in changes)
    assert {(row[4], row[5]) for row in changes} == {(2, target[0]), *((1, p[0]) for p in owned)}


def check_add(before, after):
    # Keep the exact surviving rows from the audited deletion. Only two deliberate
    # Add saves, each with its default 1 × 2,000 group, may appear in this phase.
    inserted = {}
    for table in ("workouts", "pieces"):
        old = {row[0]: row for row in before[table]}
        assert [row for row in after[table] if row[0] in old] == before[table]
        inserted[table] = [row for row in after[table] if row[0] not in old]
        assert len(inserted[table]) == 2
    workouts, pieces = inserted["workouts"], inserted["pieces"]
    assert {w[5] for w in workouts} == {4321, 5432}
    assert all(w[2] == w[3] and w[4] == "" and w[6] == "" for w in workouts)
    assert {p[-1] for p in pieces} == {w[0] for w in workouts}
    assert all(p[2:7] == [0, 1, 2000, None, None] for p in pieces)
    for table in ("transactions", "changes"):
        assert after[table][:len(before[table])] == before[table]
    changes = after["changes"][len(before["changes"]):]
    assert len(changes) == 4 and all(c[3] == 0 for c in changes)
    assert {(c[4], c[5]) for c in changes} == {(2, w[0]) for w in workouts} | {(1, p[0]) for p in pieces}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("store", type=pathlib.Path)
    parser.add_argument("reference", type=pathlib.Path)
    parser.add_argument("mode", choices=("record", "unchanged", "deleted-b", "added-two"))
    args = parser.parse_args()
    current = snapshot(args.store)
    if args.mode == "record":
        with args.reference.open("x") as out:
            json.dump(current, out, ensure_ascii=False)
        print(len(current["workouts"]), "workouts,", len(current["pieces"]), "pieces recorded")
    else:
        before = json.loads(args.reference.read_text())
        if args.mode == "unchanged":
            assert current == before, "STOP: browsing changed the store or its history"
        elif args.mode == "deleted-b":
            check_delete(before, current)
        else:
            check_add(before, current)
        print("PASS", args.mode)
