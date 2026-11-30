"""Install the candidate in place and independently verify two cold opens of the same logical store."""
import json
from pathlib import Path
import subprocess
import sys
import time
from store_audit import db_read, migrated, preserve


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *map(str, args)], text=True).strip()


def store_url(device):
    path = sim("get_app_container", device, "com.jongalante.meter", "data")
    assert f"/CoreSimulator/Devices/{device}/data/Containers/Data/Application/" in path
    return Path(path) / "Library/Application Support/default.store"


def rehearse(device, app, evidence, start=1):
    prior = json.loads((evidence / "prior-graph.json").read_text())
    if start == 1:
        sim("install", device, app)
    store = store_url(device)
    first = None if start == 1 else json.loads((evidence / "cold-1.json").read_text())
    for n in range(start, 3):
        sim("launch", device, "com.jongalante.meter")
        # Wait for the schema transition before terminating the process. XCTest checks
        # that the feature UI subsequently opens and dismisses real drafts on this store.
        try:
            until = time.monotonic() + 25
            while time.monotonic() < until:
                with db_read(store) as db:
                    ready = "ZSESSIONELAPSEDMS" in {r[1] for r in db.execute("PRAGMA table_info(ZERGWORKOUT)")}
                if ready:
                    break
                time.sleep(0.25)
            else:
                raise RuntimeError("Store did not reach the candidate schema")
            time.sleep(2)
        finally:
            try:
                sim("terminate", device, "com.jongalante.meter")
            finally:
                current = preserve(store, evidence / f"cold-{n}")
                (evidence / f"cold-{n}.json").write_text(json.dumps(current, indent=2, ensure_ascii=False))
        migrated(prior, current)
        if first is not None:
            assert first == current, "second cold open changed the migrated store"
        first = current
        print("Cold open", n, "passed. Schema", current["schemaChecksum"], "transactions", len(current["transactions"]))


if __name__ == "__main__":
    rehearse(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
