"""Run the comparison feature against a disposable old-build store on iOS 26.1."""
import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import shlex
import shutil
import sqlite3
import subprocess
import tempfile
import time

from audit import digest, preserve, snapshot, timing_upgrade, unchanged

BASE = "d66b0a2860c2ffb2507a434a1183bced1e4625ca"
PROJECT = Path(__file__).resolve().parents[2]
APP = "com.jongalante.meter"
NAME = "Meter-Disposable-Comparisons"
PRODUCT = Path("Build/Products/Release-iphonesimulator/MeteriOS.app")


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *map(str, args)], text=True).strip()


def run(command, root, label, project=PROJECT, env=None):
    command = list(map(str, command))
    flags = [f"{k}={v}" for k, v in sorted((env or {}).items()) if k.startswith("TEST_RUNNER_METER_COMPARISON_")]
    with (root / "commands.log").open("a") as log:
        print(f"[{project}] {shlex.join([*flags, *command])}", file=log)
    with (root / (label + ".log")).open("w") as log:
        subprocess.run(command, check=True, cwd=project, stdout=log, stderr=subprocess.STDOUT, env=env)


def checkout(root, tag, ref):
    path = root / tag
    path.mkdir()
    with subprocess.Popen(["git", "archive", ref], cwd=PROJECT, stdout=subprocess.PIPE) as archive:
        subprocess.run(["tar", "-xf", "-", "-C", path], stdin=archive.stdout, check=True)
        assert archive.wait() == 0
    return path


def build(root, device, project, scheme, derived, action, config="Release", extra=()):
    run(["xcodebuild", "-project", "Meter.xcodeproj", "-scheme", scheme, "-configuration", config, "-jobs", "2",
         "-destination", "id=" + device, "-parallel-testing-enabled", "NO", "-derivedDataPath", root / derived,
         *extra, action, "ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO"], root, derived + "-" + action, project)


def store_url(device):
    data = Path(sim("get_app_container", device, APP, "data"))
    assert f"/CoreSimulator/Devices/{device}/data/Containers/Data/Application/" in str(data)
    return data / "Library/Application Support/default.store"


def cold_open(device, timed=False):
    path = store_url(device)
    sim("launch", device, APP)
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        if path.is_file():
            with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as db:
                columns = [r[1] for r in db.execute("PRAGMA table_info(ZERGWORKOUT)")]
            if ("ZSESSIONELAPSEDMS" if timed else "ZTOTALMETERS") in columns:
                break
        time.sleep(0.25)
    else:
        raise RuntimeError("The expected store did not open. Retain the simulator and its companions.")
    time.sleep(2)
    sim("terminate", device, APP)
    return path


def seed(root, device, project, timed=False):
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    name = "SeedTiming" if timed else "Seed"
    exe = root / name
    run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-sdk", sdk, "-target", platform.machine() + "-apple-ios26.1-simulator",
         "-module-name", "MeteriOS", "-module-cache-path", root / "modules", *sorted((project / "MeteriOS/Models").glob("*.swift")),
         PROJECT / ("Tests/Comparisons/" + name + ".swift"), "-o", exe], root, name + "-build")
    run(["xcrun", "simctl", "spawn", device, exe, store_url(device)], root, name)


def capture(root, device, label):
    path = store_url(device)
    preserve(path, root / label)
    result = snapshot(path)
    (root / (label + ".json")).write_text(json.dumps(result, indent=2))
    return result


def summary(root, label, expected):
    path = root / (label + ".xcresult")
    raw = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", path], text=True)
    result = json.loads(raw)
    assert (result["passedTests"], result["failedTests"], result["skippedTests"]) == (expected, 0, 0), result
    (root / (label + "-summary.json")).write_text(raw)


def ui_test(root, device, spec, name, label, **flags):
    run(["xcodebuild", "test-without-building", "-xctestrun", spec, "-destination", "id=" + device,
         "-parallel-testing-enabled", "NO", "-resultBundlePath", root / (label + ".xcresult"),
         "-only-testing:MeteriOSComparisonUITests/ComparisonRehearsal/" + name], root, label,
        env=dict(os.environ, **{"TEST_RUNNER_METER_COMPARISON_" + k: v for k, v in flags.items()}))
    summary(root, label, 1)


def old_ui_driver(root, device, old_app):
    # Use our test runner to read the unmodified Release. The executable in
    # the runner's app slot must be the one built from the public base.
    build(root, device, PROJECT, "MeteriOSComparisonRehearsal", "old-driver", "build-for-testing")
    app = root / "old-driver" / PRODUCT
    app.rename(app.with_name("DriverBuild.app"))
    shutil.copytree(old_app, app, symlinks=True)
    assert digest(app / "MeteriOS") == digest(old_app / "MeteriOS")
    spec, = (root / "old-driver/Build/Products").glob("*.xctestrun")
    return spec


def exercise(root, device, project, tag, timed):
    before = capture(root, device, tag + "-before")
    build(root, device, project, "MeteriOSComparisonRehearsal", tag, "build-for-testing")
    sim("install", device, root / tag / PRODUCT)
    cold_open(device, timed)
    unchanged(before, capture(root, device, tag + "-installed"))
    spec, = (root / tag / "Build/Products").glob("*.xctestrun")
    ui = tag + "-ui"
    ui_test(root, device, spec, "testOpenAndClearComparison", ui, FIXTURE="1", FILTERED="1" if timed else "0")
    cold_open(device, timed)
    unchanged(before, capture(root, device, tag + "-reopened"))
    unit = tag + "-unit"
    args = ["-resultBundlePath", root / (unit + ".xcresult")]
    if timed:
        args.append("OTHER_SWIFT_FLAGS=$(inherited) -D COMPARISON_TIMING_TESTS")
    build(root, device, project, "MeteriOS", unit, "test", config="Debug", extra=args)
    summary(root, unit, 6 if timed else 5)
    unchanged(before, capture(root, device, tag + "-after-unit"))
    print(tag, "passed, including every row, link and history entry after relaunch", flush=True)
    if timed:
        ui_test(root, device, spec, "testEditPriorResultRefreshesComparison", "edit-best-ui", EDIT="1")
        after = capture(root, device, "after-explicit-edit")
        check_explicit_edit(before, after)


def check_explicit_edit(before, after):
    for key in ("workouts", "schema", "owners", "uuid", "dailyMeters"):
        assert before[key] == after[key], key
    assert before["transactions"] == after["transactions"][:-1]
    assert before["changes"] == after["changes"][:-1]
    owner, = [w["Z_PK"] for w in before["workouts"] if w["ZTITLE"] == "Earlier tie A"]
    assert len(before["pieces"]) == len(after["pieces"])
    updated = 0
    for old, new in zip(before["pieces"], after["pieces"]):
        expected = dict(old)
        if old["Z2PIECES"] == owner:
            expected.update(ZMEASUREDGROUPWORKMS=959007, Z_OPT=old["Z_OPT"] + 1)
            updated += 1
        assert expected == new
    assert updated == 1


def integrate(root, old):
    # Exercise exactly the PR's comparison sources with the separate timing checkout.
    # Keep its filter state, Edit, Undo, restore, Summary and native model definitions.
    candidate = root / "with-timing"
    candidate.mkdir()
    shutil.copytree(old / "MeteriOS", candidate / "MeteriOS")
    for folder in ["Meter.xcodeproj", "MeteriOSTests", "Tests/Comparisons/UI", "MeteriOS/Comparisons"]:
        shutil.copytree(PROJECT / folder, candidate / folder)
    views = candidate / "MeteriOS/Views"
    base = subprocess.check_output(["git", "show", BASE + ":MeteriOS/Views/RootView.swift"], cwd=PROJECT, text=True)
    block = base[base.index("        TabView {"):base.index("\n    }\n}")]
    source = (views / "RootView.swift").read_text()
    # The scene-scoped Undo bar wraps the same two tabs in a VStack.
    indented = "\n".join("    " + ln if ln else "" for ln in block.splitlines())
    assert source.count(indented) == 1
    (views / "RootView.swift").write_text(source.replace(indented, "            WorkoutTabs()"))
    detail = views / "WorkoutDetailView.swift"
    marker = "                Spacer(minLength: 8)"
    source = detail.read_text()
    assert source.count(marker) == 1
    detail.write_text(source.replace(marker, "                WorkoutComparisonButton(workout: workout)\n" + marker))
    return candidate


def retain_on_failure(root, device):
    containers = Path.home() / "Library/Developer/CoreSimulator/Devices" / device / "data/Containers/Data/Application"
    for meta in containers.glob("*/.com.apple.mobile_container_manager.metadata.plist"):
        if plistlib.loads(meta.read_bytes()).get("MCMMetadataIdentifier") == APP:
            path = meta.parent / "Library/Application Support/default.store"
            if path.exists():
                preserve(path, root / "retained" / meta.parent.name)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--timing-ref", help="Optional local ref with the timing and history features")
    args = parser.parse_args()
    root = Path(tempfile.mkdtemp(prefix="meter-comparison-rehearsal.", dir="/private/tmp"))
    device = sim("create", NAME, "com.apple.CoreSimulator.SimDeviceType.iPhone-17", "com.apple.CoreSimulator.SimRuntime.iOS-26-1")
    print("Disposable simulator", device, "evidence", root, flush=True)
    try:
        sim("boot", device)
        sim("bootstatus", device, "-b")
        old = checkout(root, "prior-source", BASE)
        build(root, device, old, "MeteriOS", "old", "build")
        app = root / "old" / PRODUCT
        sim("install", device, app)
        installed = Path(sim("get_app_container", device, APP, "app"))
        assert digest(installed / "MeteriOS") == digest(app / "MeteriOS")
        spec = old_ui_driver(root, device, app)
        ui_test(root, device, spec, "testShippedWorkoutsOpens", "shipped-ui", OLD="1")
        assert digest(Path(sim("get_app_container", device, APP, "app")) / "MeteriOS") == digest(app / "MeteriOS")
        seed(root, device, old)
        before = capture(root, device, "old-seeded")
        assert [len(before[k]) for k in ("workouts", "pieces", "transactions", "changes")] == [16, 17, 1, 33]
        cold_open(device)
        unchanged(before, capture(root, device, "old-reopened"))
        exercise(root, device, PROJECT, "public", False)
        if args.timing_ref:
            timing = checkout(root, "prior-timing", args.timing_ref)
            build(root, device, timing, "MeteriOS", "old-timing", "build")
            sim("install", device, root / "old-timing" / PRODUCT)
            cold_open(device, timed=True)
            timing_upgrade(json.loads((root / "public-before.json").read_text()), capture(root, device, "timing-upgrade"))
            seed(root, device, timing, timed=True)
            exercise(root, device, integrate(root, timing), "timing", True)
        sim("shutdown", device)
    except BaseException:
        retain_on_failure(root, device)
        print("Stopped. Retain", root, "and", device, flush=True)
        raise


if __name__ == "__main__":
    main()
