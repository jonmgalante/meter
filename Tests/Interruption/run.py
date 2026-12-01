"""Run with python3 Tests/Interruption/run.py <booted-disposable-simulator-UDID> on an Apple silicon Mac."""
import pathlib
import platform
import shutil
import sqlite3
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
simulator = sys.argv[1]


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)


def graph(path):
    with sqlite3.connect(path) as db:
        workouts = db.execute("SELECT hex(ZID), ZSTARTDATE, ZDAYKEY, ZTITLE, ZTOTALMETERS, ZNOTES FROM ZERGWORKOUT").fetchall()
        pieces = db.execute("""SELECT hex(p.ZID), p.ZORDERINDEX, p.ZREPS, p.ZMETERSPERREP, p.ZRESTSECONDS,
                               p.ZAVGSPLITSECPER500, w.ZID FROM ZERGPIECE p LEFT JOIN ZERGWORKOUT w ON w.Z_PK=p.Z2PIECES""").fetchall()
        return sorted(workouts), sorted(pieces)


def history(path):
    with sqlite3.connect(path) as db:
        return (db.execute("SELECT * FROM ATRANSACTION ORDER BY Z_PK").fetchall(),
                db.execute("SELECT * FROM ACHANGE ORDER BY Z_PK").fetchall())


def execute(path, sql):
    with sqlite3.connect(path) as db:
        db.execute(sql)


def rehearse():
    temp = pathlib.Path(tempfile.mkdtemp(prefix="meter-interruption-")).resolve()
    print("Disposable interruption evidence:", temp, flush=True)
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path", capture_output=True).stdout.strip()
    target = platform.machine() + "-apple-ios26.1-simulator"
    probe = temp / "RestoreProbe"
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-sdk", sdk, "-target", target, "-module-name", "MeteriOS",
        "-module-cache-path", temp / "modules", "-default-isolation", "MainActor",
        *sorted((root / "MeteriOS/Models").glob("*.swift")), root / "MeteriOS/Utilities/WorkoutClock.swift",
        *sorted((root / "MeteriOS/Backup").glob("*.swift")), root / "Tests/Interruption/RestoreProbe.swift",
        "-o", probe)
    source = temp / "prior.store"
    target_store = temp / "target.store"
    backup = temp / "backup.json"
    shutil.copyfile(root / "MeteriOSTests/ReviewedFixture.sqlite", source)

    def invoke(mode, store, expected_marker=None):
        args = ["xcrun", "simctl", "spawn", simulator, str(probe), mode, str(store), str(backup)]
        if expected_marker is None:
            run(*args)
        else:
            result = subprocess.run(args, text=True, capture_output=True)
            assert result.returncode != 0 and expected_marker in result.stderr, (result.returncode, result.stderr)

    invoke("export", source)
    invoke("seed", target_store)
    before, prior_history = graph(target_store), history(target_store)
    execute(target_store, "CREATE TABLE test_spill(data BLOB)")
    execute(target_store, """CREATE TRIGGER interrupt_batch AFTER INSERT ON ZERGPIECE BEGIN
        INSERT INTO test_spill VALUES(zeroblob(33554432));
        SELECT sum(n) FROM (WITH RECURSIVE delay(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM delay WHERE n<1000000000) SELECT n FROM delay);
        END""")
    execute(target_store, "PRAGMA wal_checkpoint(TRUNCATE)")
    invoke("interrupt", target_store, "interrupting inside SQLite insert")
    assert graph(target_store) == before and history(target_store) == prior_history
    with sqlite3.connect(target_store) as db:
        assert db.execute("SELECT count(*) FROM test_spill").fetchone() == (0,)
    print("PASS: killed inside SQLite insert; reopened graph and history exactly equal the pre-import store.")
    execute(target_store, "DROP TRIGGER interrupt_batch")
    execute(target_store, "DROP TABLE test_spill")
    invoke("committed", target_store, "interrupting after commit")
    old_workouts, old_pieces = before
    workouts, pieces = graph(source)
    assert graph(target_store) == (sorted(old_workouts + workouts), sorted(old_pieces + pieces))
    after = history(target_store)
    assert after[0][:-1] == prior_history[0] and after[1][:len(prior_history[1])] == prior_history[1]
    changes = after[1][len(prior_history[1]):]
    assert len(changes) == len(workouts) + len(pieces)
    assert all(row[3] == 0 and row[6] == after[0][-1][0] for row in changes)
    print("PASS: killed after save; reopened graph contains the full batch and exactly one insert-only transaction.")
    invoke("repeat", target_store)
    assert history(target_store) == after
    print("PASS: repeating the confirmed import in another process added zero history.")


if __name__ == "__main__":
    rehearse()
