import csv
import json
import sqlite3
import subprocess
from store_audit import graph, preserve


def logical(g):
    sessions = {row[0]: row[1:] for row in g["outcomes"]["sessions"]}
    results = {row[0]: row[1:] for row in g["outcomes"]["groups"]}
    return ({row[0]: row[2:] + sessions[row[0]] for row in g["workouts"]},
            {row[0]: row[2:] + results[row[0]] for row in g["pieces"]})


def invoke(device, root, mode, *args, failure=False):
    result = subprocess.run(["xcrun", "simctl", "spawn", device, str(root / "duration-probe"), mode, *map(str, args)],
                            capture_output=True, text=True)
    if failure:
        assert result.returncode != 0, mode
    elif result.returncode:
        raise RuntimeError(f"{mode} failed: {result.stderr}")
    return result.stderr


def assert_prior_rows(prior, current):
    for field in ["workouts", "pieces"]:
        by_id = {row[0]: row for row in current[field]}
        for row in prior[field]:
            assert by_id[row[0]] == row, (field, row[0])


def verify_exact(prior, actual):
    assert_prior_rows(prior, actual)
    ws, ps = logical(actual)
    before_w, before_p = logical(prior)
    assert all(ws[k] == v for k, v in before_w.items()) and all(ps[k] == v for k, v in before_p.items())
    (workout,) = ws.keys() - before_w.keys()
    (piece,) = ps.keys() - before_p.keys()
    assert ws[workout][3] == 2000 and ws[workout][-1] == 480030
    assert ps[piece][:3] == [0, 1, 2000]
    assert ps[piece][5:] == [workout, None, 450700, None, None]
    assert actual["transactions"][:-1] == prior["transactions"] and actual["changes"][:-2] == prior["changes"]
    assert all(row[3] == 0 for row in actual["changes"][-2:])


def newer(device, root, store):
    prior = json.loads((root / "cold-2.json").read_text())
    exact = preserve(store, root / "exact-reopened")
    verify_exact(prior, exact)
    invoke(device, root, "new-results", store, root / "unused")
    current = preserve(store, root / "newer-preserved")
    (root / "newer-graph.json").write_text(json.dumps(current, ensure_ascii=False, indent=2))
    assert len(current["transactions"]) == len(exact["transactions"]) + 3
    assert current["transactions"][:-3] == exact["transactions"] and current["changes"][:-5] == exact["changes"]
    ws, ps = logical(current)
    oldw, oldp = logical(exact)
    original_id = next(k for k, v in oldw.items() if v[2] == "Historical 2k")
    expected = oldw[original_id].copy()
    expected[4], expected[-1] = "Newer notes, 雪\nRecorded later", 561007
    for k, v in oldw.items():
        assert ws[k] == (expected if k == original_id else v)
    assert all(ps[k] == v for k, v in oldp.items())
    newpieces = [ps[k] for k in ps.keys() - oldp.keys()]
    assert len(newpieces) == 2
    assert all(p[1:4] == [4, 0, 45] and p[6:8] == [300000,1200007] for p in newpieces)
    assert sorted((p[8] or 0) for p in newpieces) == [0,4803]
    assert [bytes.fromhex(p[9]).decode() for p in newpieces if p[9]] == ["[1199,1200,1201,1203]"]
    invoke(device, root, "export", store, root / "newer.json")
    with (root / "newer.csv").open(newline="") as file:
        rows = list(csv.DictReader(file))
    assert len(rows) == len(ws)
    for name, total, reps in [("Four unequal reps", "", "1199, 1200, 1201, 1203"), ("Group distance only", "4803", "")]:
        row, = [entry for entry in rows if entry["Notes"] == name]
        assert row["Group 1 meters per rep (m)"] == ""
        assert row["Group 1 target per rep (m:ss.fff)"] == "5:00"
        assert row["Group 1 measured work (m:ss.fff)"] == "20:00.007"
        assert row["Group 1 achieved total (m)"] == total and row["Group 1 achieved meters by rep (ordered)"] == reps
        assert row["Session elapsed including rest (ms)"] == ""
    exact_row, = [entry for entry in rows if entry["Session elapsed including rest (ms)"] == "480030"]
    assert exact_row["Group 1 measured work (m:ss.fff)"] == "7:30.7"
    clean = root / "clean-import.store"
    invoke(device, root, "import", clean, root / "newer.json")
    clean_graph = graph(clean)
    assert logical(clean_graph) == (ws, ps) and clean_graph["buckets"] == current["buckets"]
    assert len(clean_graph["transactions"]) == 1 and len(clean_graph["changes"]) == len(ws) + len(ps)
    invoke(device, root, "import", clean, root / "newer.json")
    assert graph(clean) == clean_graph
    print("Verified later edit, exact 2k, both timed results and lossless clean import/reimport")


def interruptions(device, root):
    path = root / "interrupt.store"
    archive = root / "newer.json"
    invoke(device, root, "open", path, archive)
    before = graph(path)
    def sql(*commands):
        with sqlite3.connect(path) as db:
            for command in commands:
                db.execute(command)
    sql("CREATE TRIGGER fail_save BEFORE INSERT ON ZERGPIECE BEGIN SELECT RAISE(ABORT,'synthetic disk failure'); END")
    failure = invoke(device, root, "import", path, archive, failure=True)
    (root / "rejected-save.log").write_text(failure)
    # Core Data 26.1 maps SQLITE_CONSTRAINT_TRIGGER to an optimistic locking failure.
    assert "synthetic disk failure" in failure or (
        "ROLLBACK" in failure and "Unable to recover from optimistic locking failure" in failure)
    assert graph(path) == before
    sql("DROP TRIGGER fail_save", "CREATE TABLE test_spill(bytes BLOB)",
        """CREATE TRIGGER stall AFTER INSERT ON ZERGPIECE BEGIN INSERT INTO test_spill VALUES(zeroblob(33554432));
           SELECT sum(n) FROM (WITH RECURSIVE delay(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM delay WHERE n<1000000000) SELECT n FROM delay); END""",
        "PRAGMA wal_checkpoint(TRUNCATE)")
    err = invoke(device, root, "interrupt", path, archive, failure=True)
    assert "interrupted inside insert" in err
    assert preserve(path, root / "interrupted-preserved") == before
    sql("DROP TRIGGER stall", "DROP TABLE test_spill")
    err = invoke(device, root, "after-commit", path, archive, failure=True)
    assert "interrupted after commit" in err
    after = graph(path)
    assert logical(after) == logical(graph(root / "clean-import.store")) and len(after["transactions"]) == 1
    invoke(device, root, "import", path, archive)
    assert graph(path) == after
    print("Failed save, pre-commit kill, post-commit kill and retry passed")
