"""Read only the disposable simulator fixture. Compare complete records independently of SwiftData."""
import argparse
import copy
import json
from pathlib import Path
import sqlite3
import struct
import uuid


def fixture_id(n):
    return uuid.UUID(f"51000000-0000-0000-0000-{n:012d}").hex


def snapshot(path):
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
    try:
        db.execute("BEGIN")
        def raw(value):
            if isinstance(value, bytes):
                return value.hex()
            if isinstance(value, float):
                return struct.pack(">d", value).hex()
            return value

        def rows(sql):
            return [[raw(v) for v in row] for row in db.execute(sql)]

        workouts = rows("SELECT ZID,Z_PK,ZSTARTDATE,ZDAYKEY,ZTITLE,ZTOTALMETERS,ZNOTES FROM ZERGWORKOUT ORDER BY Z_PK")
        pieces = rows("SELECT p.ZID,p.Z_PK,p.ZORDERINDEX,p.ZREPS,p.ZMETERSPERREP,p.ZRESTSECONDS,"
                      "p.ZAVGSPLITSECPER500,w.ZID FROM ZERGPIECE p LEFT JOIN ZERGWORKOUT w ON w.Z_PK=p.Z2PIECES ORDER BY p.Z_PK")
        assert len({r[0] for r in workouts}) == len(workouts)
        assert len({r[0] for r in pieces}) == len(pieces)
        return {"workouts": {r[0]: r[1:] for r in workouts}, "pieces": {r[0]: r[1:] for r in pieces},
                "authors": rows("SELECT COALESCE(s.ZNAME,t.ZAUTHOR) FROM ATRANSACTION t LEFT JOIN ATRANSACTIONSTRING s "
                                "ON s.Z_PK=t.ZAUTHORTS ORDER BY t.Z_PK"),
                "transactions": rows("SELECT * FROM ATRANSACTION ORDER BY Z_PK"), "changes": rows("SELECT * FROM ACHANGE ORDER BY Z_PK")}
    finally:
        db.close()


def expected_changes(before, after, batches):
    transactions = after["transactions"]
    changes = after["changes"]
    old = before["transactions"]
    assert transactions[:len(old)] == old and len(transactions) == len(old) + len(batches), "unexpected transaction history"
    assert changes[:len(before["changes"])] == before["changes"], "prior history changed"
    new = changes[len(before["changes"]):]
    assert len(new) == sum(len(batch) for batch in batches)
    for tx, batch in zip(transactions[len(old):], batches):
        assert sorted((c[3], c[4], c[5]) for c in new if c[6] == tx[0]) == sorted(batch), "unexpected changed rows"


def check(mode, old, now):
    a, b, c = map(fixture_id, (1, 2, 3))
    ws, ps = copy.deepcopy(old["workouts"]), copy.deepcopy(old["pieces"])
    owned = [i for i, p in ps.items() if p[-1] == a]
    if mode == "unchanged":
        assert old == now, "history or records changed"
        return
    if mode == "migrated":
        assert ws == now["workouts"] and ps == now["pieces"] and old["changes"] == now["changes"]
        n = len(old["transactions"])
        assert old["transactions"] == now["transactions"][:n] and old["authors"] == now["authors"][:n]
        added = now["authors"][n:]
        assert not added or (len(added) == 1 and added[0][0].startswith("com.apple.coredata.schemamigrator: lightweight migration "))
        return
    if mode == "notes":
        ws[a][5] = "Dock note revised"
        expected_changes(old, now, [[(1, 2, ws[a][0])]])
    elif mode == "workflow":
        # Undo restores app UUIDs and links into new physical rows. All other PKs must survive.
        delete = [(2, 2, ws[a][0])] + [(2, 1, ps[i][0]) for i in owned]
        ws[b][4] = 6100
        ws[a][0] = now["workouts"][a][0]
        for i in owned:
            ps[i][0] = now["pieces"][i][0]
        insert = [(0, 2, ws[a][0])] + [(0, 1, ps[i][0]) for i in owned]
        expected_changes(old, now, [delete, [(1, 2, ws[b][0])], insert])
    elif mode == "adds":
        added = {k: v for k, v in now["workouts"].items() if k not in ws}
        assert sorted(w[4] for w in added.values()) == [2101, 2303]
        groups = {k: v for k, v in now["pieces"].items() if k not in ps}
        assert len(groups) == 2 and {g[-1] for g in groups.values()} == set(added)
        assert set(added).isdisjoint(set(ws) | set(ps) | set(groups))
        batches = []
        for key, w in sorted(added.items(), key=lambda item: item[1][4]):
            assert w[3] == "" and w[5] == "" and w[1] == w[2]
            (g,) = [x for x in groups.values() if x[-1] == key]
            assert g[1:6] == [0, 1, 2000, None, None]
            batches.append([(0, 2, w[0]), (0, 1, g[0])])
        expected_changes(old, now, batches)
        ws.update(added)
        ps.update(groups)
    elif mode == "expired":
        delete_a = [(2, 2, ws[a][0])] + [(2, 1, ps[i][0]) for i in owned]
        delete_c = [(2, 2, ws.pop(c)[0])]
        ws[a][0] = now["workouts"][a][0]
        for i in owned:
            ps[i][0] = now["pieces"][i][0]
        restore_a = [(0, 2, ws[a][0])] + [(0, 1, ps[i][0]) for i in owned]
        expected_changes(old, now, [delete_a, delete_c, restore_a])
    assert ws == now["workouts"], "unexpected workout difference"
    assert ps == now["pieces"], "unexpected piece or ownership difference"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["record", "unchanged", "migrated", "notes", "workflow", "adds", "expired"])
    parser.add_argument("store", type=Path)
    parser.add_argument("reference", type=Path)
    args = parser.parse_args()
    current = snapshot(args.store)
    if args.mode == "record":
        with args.reference.open("x") as file:
            json.dump(current, file, ensure_ascii=False, sort_keys=True)
    else:
        check(args.mode, json.loads(args.reference.read_text()), current)
    print("PASS", args.mode, *(len(current[k]) for k in ("workouts", "pieces", "transactions", "changes")))
