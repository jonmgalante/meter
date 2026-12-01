"""Compare both Files attachments with the independent prior-build SQLite snapshot."""
import argparse
import collections
import csv
import datetime
import json
import pathlib
import struct
import uuid


def raw_id(value):
    return value.lower().replace("-", "")


def compare(reference, archive, table):
    old = json.loads(reference.read_text())
    backup = json.loads(archive.read_text())
    assert backup["format"] == "com.jongalante.meter.workouts" and backup["version"] == 2
    assert all(w["sessionElapsedMs"] is None for w in backup["workouts"])
    fields = ("targetDurationMsPerRep", "measuredGroupWorkMs", "achievedGroupMeters", "achievedMetersByRepData")
    assert all(p[k] is None for p in backup["pieces"] for k in fields)
    groups = collections.defaultdict(list)
    for _, uid, order, reps, meters, rest, split, owner in old["pieces"]:
        groups[owner].append((uid, order, reps, meters, rest, split))

    def group(p):
        return (raw_id(p["id"]), p["orderIndex"], p["reps"], p["metersPerRep"], p["restSeconds"], p["avgSplitSecPer500"])

    expected = collections.Counter()
    for pk, uid, start, day, title, total, notes in old["workouts"]:
        expected[uid, start, day, title, total, notes, tuple(sorted(groups[pk]))] += 1
    actual = collections.Counter()
    used = set()
    for w in backup["workouts"]:
        linked = w["pieces"]
        assert all(0 <= i < len(backup["pieces"]) for i in linked)
        actual[raw_id(w["id"]), w["startDate"], w["dayKey"], w["title"], w["totalMeters"], w["notes"],
               tuple(sorted(group(backup["pieces"][i]) for i in linked))] += 1
        used.update(linked)
    assert actual == expected, "JSON workouts or linked groups differ"
    assert collections.Counter(group(p) for i, p in enumerate(backup["pieces"]) if i not in used) == collections.Counter(groups[None])

    with table.open(newline="") as handle:
        reader = csv.DictReader(handle)
        actual_rows = collections.Counter((datetime.datetime.fromisoformat(row[reader.fieldnames[0]].replace("Z", "+00:00")),
                                          *(row[key] for key in reader.fieldnames[1:])) for row in reader)
        num_groups = (len(reader.fieldnames) - 7) // 11
    expected_rows = collections.Counter()
    epoch = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)
    for pk, uid, start, _, title, total, notes in old["workouts"]:
        stamp = epoch + datetime.timedelta(seconds=struct.unpack(">d", bytes.fromhex(start))[0])
        row = [stamp, str(uuid.UUID(uid)).upper(), title, str(total), notes, "", ""]
        for _, order, reps, meters, rest, split in sorted(groups[pk], key=lambda p: (p[1], p[0])):
            seconds = struct.unpack(">d", bytes.fromhex(split))[0] if split is not None else None
            row.extend([str(order), str(reps), str(meters), "" if rest is None else str(rest), "" if seconds is None else str(seconds)] + [""] * 6)
        row.extend([""] * (11 * (num_groups - len(groups[pk]))))
        expected_rows[tuple(row)] += 1
    assert actual_rows == expected_rows, "CSV workouts or recorded groups differ"
    print(f"PASS filtered share: {sum(actual.values())} JSON workouts, {len(backup['pieces'])} pieces, "
          f"{len(backup['pieces']) - len(used)} orphan, {sum(actual_rows.values())} CSV rows")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for name in ("reference", "archive", "csv"):
        parser.add_argument(name, type=pathlib.Path)
    args = parser.parse_args()
    compare(args.reference, args.archive, args.csv)
