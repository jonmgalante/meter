"""Run from the feature checkout with Xcode 26.1.1 and the iOS 26.1 runtime. Uses only newly created simulators."""
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

from cold_opens import rehearse as cold_opens, sim, store_url
from prior_identity import record
from store_audit import digest, graph, migrated, preserve
from verify_outcomes import interruptions, invoke, logical, newer

BASE = "d66b0a2860c2ffb2507a434a1183bced1e4625ca"
BUNDLE = "com.jongalante.meter"
PRODUCT = Path("Build/Products/Release-iphonesimulator/MeteriOS.app")
PROJECT = Path(__file__).resolve().parents[2]


def run(command, log, env=None):
    with log.open("w") as file:
        subprocess.run(list(map(str, command)), cwd=PROJECT, stdout=file, stderr=subprocess.STDOUT, check=True, env=env)


def result(root, name, count):
    output = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path",
                                      str(root / (name + ".xcresult"))], text=True)
    summary = json.loads(output)
    assert (summary["result"], summary["passedTests"], summary["skippedTests"], summary["failedTests"]) == ("Passed", count, 0, 0), summary
    (root / (name + "-summary.json")).write_text(output)


def create(name):
    return sim("create", name, "com.apple.CoreSimulator.SimDeviceType.iPhone-17", "com.apple.CoreSimulator.SimRuntime.iOS-26-1")


def runtime_identity(device):
    devices = json.loads(sim("list", "devices", "-j"))["devices"]
    runtime_id, = [key for key, values in devices.items() if any(row["udid"] == device for row in values)]
    runtime, = [r for r in json.loads(sim("list", "runtimes", "-j"))["runtimes"] if r["identifier"] == runtime_id]
    return f'{runtime["name"]} ({runtime["buildversion"]}), iPhone 17 simulator'


def build(project, derived, device, scheme, action, log):
    run(["xcodebuild", "-project", project / "Meter.xcodeproj", "-scheme", scheme, "-configuration", "Release",
         "-jobs", "2", "-destination", "id=" + device, "-derivedDataPath", derived, action,
         "ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO"], log)


def phase(root, device, mode, test, name, build_dir="rc-build"):
    products = root / build_dir / "Build/Products"
    native = list(products.glob("*-" + platform.machine() + ".xctestrun"))
    spec, = native or list(products.glob("*.xctestrun"))
    run(["xcodebuild", "test-without-building", "-xctestrun", spec, "-destination", "id=" + device,
         "-parallel-testing-enabled", "NO", "-resultBundlePath", root / (name + ".xcresult"),
         "-only-testing:MeteriOSEditUITests/DurationReleaseUI/" + test], root / (name + ".log"),
        dict(os.environ, TEST_RUNNER_METER_DURATION_PHASE=mode))
    result(root, name, 1)


def reopen(device):
    sim("launch", device, BUNDLE)
    time.sleep(2)
    sim("terminate", device, BUNDLE)


def old_release(root, device):
    prior = root / "prior"
    prior.mkdir()
    archive = root / "prior.tar"
    run(["git", "archive", "--output", archive, BASE], root / "archive.log")
    run(["tar", "-xf", archive, "-C", prior], root / "extract.log")
    assert (prior / "MeteriOS/Models/ErgWorkout.swift").read_bytes() == (PROJECT / "Tests/Duration/FrozenV1/ErgWorkout.swift").read_bytes()
    build(prior, root / "old-release", device, "MeteriOS", "build", root / "old-release.log")
    # Build only the UI driver with test wiring. Replace its AUT with the independently built Release.
    driver = root / "prior-ui"
    shutil.copytree(PROJECT / "Meter.xcodeproj", driver / "Meter.xcodeproj")
    shutil.copytree(prior / "MeteriOS", driver / "MeteriOS")
    (driver / "MeteriOSTests").mkdir()
    dest = driver / "Tests/EditUndo/UI"
    dest.mkdir(parents=True)
    shutil.copyfile(PROJECT / "Tests/EditUndo/UI/DurationReleaseUI.swift", dest / "DurationReleaseUI.swift")
    build(driver, root / "prior-runner", device, "MeteriOSEditRehearsal", "build-for-testing", root / "prior-runner.log")
    aut = root / "prior-runner" / PRODUCT
    aut.rename(aut.with_name("DriverBuild.app"))
    old = root / "old-release" / PRODUCT
    shutil.copytree(old, aut, symlinks=True)
    phase(root, device, "prior", "testOldReleaseWritesStartingStore", "Prior", "prior-runner")
    store = store_url(device)
    record(store, Path(sim("get_app_container", device, BUNDLE, "app")), old, root, BASE, runtime_identity(device))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-D", "PRIOR_FIXTURE", "-target", platform.machine() + "-apple-ios26.1-simulator",
         "-sdk", sdk, "-module-cache-path", root / "modules", "-module-name", "MeteriOS", "Tests/Duration/FrozenV1/ErgWorkout.swift",
         "MeteriOSTests/EditUndoFixture.swift", "Tests/Duration/SeedLegacy.swift", "-o", root / "seed-legacy"], root / "seed-build.log")
    sim("spawn", device, root / "seed-legacy", store)
    prior_graph = preserve(store, root / "pre-upgrade")
    assert (len(prior_graph["workouts"]), len(prior_graph["pieces"]), len(prior_graph["transactions"]), len(prior_graph["changes"])) == (5,7,2,12)
    (root / "prior-graph.json").write_text(json.dumps(prior_graph, indent=2, ensure_ascii=False))


def candidate_checks(root, device):
    build(PROJECT, root / "rc-build", device, "MeteriOSEditRehearsal", "build-for-testing", root / "rc-ui-build.log")
    cold_opens(device, root / "rc-build" / PRODUCT, root)
    run(["xcodebuild", "-project", "Meter.xcodeproj", "-scheme", "MeteriOS", "-configuration", "Debug", "-jobs", "2", "-destination", "id=" + device,
         "-parallel-testing-enabled", "NO", "-derivedDataPath", root / "tests", "-resultBundlePath", root / "OperationsFinal.xcresult",
         "-only-testing:MeteriOSTests/DurationWorkoutTests", "-only-testing:MeteriOSTests/WorkoutChangeTests",
         "test", "ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO"], root / "OperationsFinal.log")
    result(root, "OperationsFinal", 25)


def ui_and_exports(root, device):
    phase(root, device, "cancel", "testBrowseAndCancelOnMigratedStore", "Cancel")
    reopen(device)
    assert graph(store_url(device)) == json.loads((root / "cold-2.json").read_text())
    phase(root, device, "exact", "testSaveMeasured2kThroughRelease", "Exact")
    reopen(device)
    store = store_url(device)
    baseline = root / "baseline-working.store"
    shutil.copyfile(root / "cold-2/coherent.sqlite", baseline)
    invoke(device, root, "export", baseline, root / "baseline.json")
    newer(device, root, store)
    interruptions(device, root)


def original_v1(root, device):
    # This branch's prerequisite commit contains the original, unmodified v1 exporter.
    prior = root / "v1-exporter"
    prior.mkdir()
    for name in ("WorkoutBackup.swift", "BackupExport.swift"):
        (prior / name).write_bytes(subprocess.check_output(
            ["git", "show", "fabe2c49c20c3296e1fd10847b25e4b6e1ac761e:MeteriOS/Backup/" + name], cwd=PROJECT))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-sdk", sdk, "-target", platform.machine() + "-apple-ios26.1-simulator",
         "-module-name", "MeteriOS", "-module-cache-path", root / "modules", "Tests/Duration/FrozenV1/ErgWorkout.swift",
         prior / "WorkoutBackup.swift", prior / "BackupExport.swift", "Tests/Duration/ExportV1.swift", "-o", prior / "export"],
        root / "v1-exporter.log")
    source, archive, target = root / "v1-source.store", root / "original-v1.json", root / "v1-restored.store"
    shutil.copyfile(root / "pre-upgrade/coherent.sqlite", source)
    sim("spawn", device, prior / "export", source, archive)
    assert json.loads(archive.read_text())["version"] == 1
    invoke(device, root, "import", target, archive)
    old, restored = graph(source), graph(target)
    ws, ps = logical(restored)
    assert ws == {row[0]: row[2:] + [None] for row in old["workouts"]}
    assert ps == {row[0]: row[2:] + [None] * 4 for row in old["pieces"]}
    assert old["buckets"] == restored["buckets"]
    print("Genuine v1 export restored with all legacy fields and nil outcomes", flush=True)


def recover(root, device):
    old = root / "old-release" / PRODUCT
    sim("install", device, old)
    store = store_url(device)
    store.parent.mkdir(parents=True, exist_ok=True)
    assert not list(store.parent.glob("default.store*"))
    for name, checksum in json.loads((root / "pre-upgrade/checksums.json").read_text()).items():
        source = root / "pre-upgrade" / name
        assert digest(source) == checksum
        shutil.copyfile(source, store.parent / name)
    verify_recovery(root, device)


def verify_recovery(root, device, old_runner="prior-runner"):
    phase(root, device, "recovery-old", "testOldReleaseReadsRecoveryCopy", "RecoveredOld", old_runner)
    prior = json.loads((root / "prior-graph.json").read_text())
    recovered_old = preserve(store_url(device), root / "recovered-old")
    assert recovered_old == prior
    print("Pre-upgrade copy reopened with the verified old Release", flush=True)
    rehearsal = root / "recovery-migration"
    rehearsal.mkdir()
    shutil.copyfile(root / "prior-graph.json", rehearsal / "prior-graph.json")
    cold_opens(device, root / "rc-build" / PRODUCT, rehearsal)
    store = store_url(device)
    migrated(prior, graph(store))
    invoke(device, root, "local-edit", store, root / "unused")
    invoke(device, root, "export", store, root / "recovered.json")
    args = [root / (n + ".json") for n in ("baseline", "newer", "recovered", "reconciled")]
    invoke(device, root, "reconcile", *args)
    destination = root / "reconciled.store"
    invoke(device, root, "import", destination, args[-1])
    ws, ps = logical(graph(destination))
    expected_w, expected_p = logical(graph(root / "newer-preserved/coherent.sqlite"))
    recovered_id = next(k for k, v in expected_w.items() if v[2] == "River six")
    expected_w[recovered_id][4] = "Recovered-side revision"
    assert ws == expected_w and ps == expected_p
    # Divergent edits to the same UUID require review. The inputs and output are distinct.
    conflict = json.loads(args[2].read_text())
    next(w for w in conflict["workouts"] if w["title"] == "Historical 2k")["notes"] = "Independent conflicting edit"
    path = root / "conflicting.json"
    path.write_text(json.dumps(conflict))
    denied = root / "conflict-output.json"
    invoke(device, root, "reconcile", *args[:2], path, denied, failure=True)
    assert not denied.exists()
    preserve(destination, root / "reconciled-preserved")
    print("Reconciled later workouts and independent edits by UUID and rejected a same-workout conflict", flush=True)


def failed_open(root, device):
    store = store_url(device)
    preserve(store, root / "before-failed-open")
    retained = root / "recovery-simulator-good-family"
    retained.mkdir()
    for p in store.parent.glob("default.store*"):
        shutil.move(str(p), retained / p.name)
    corrupt = b"Synthetic unreadable Meter test store\n" * 192
    store.write_bytes(corrupt)
    # Retain an independent byte copy even if a future OS handles a failed open differently.
    (root / "failed-open-before.store").write_bytes(corrupt)
    phase(root, device, "failed-open", "testRetainedStoreFailureScreen", "FailedOpen")
    after = store_url(device)
    folder = root / "failed-open-after"
    folder.mkdir()
    for p in after.parent.glob("default.store*"):
        shutil.copyfile(p, folder / p.name)
    assert after.read_bytes() == corrupt
    print("Verified failed-open screen and retained damaged file", flush=True)


def retain_failure(root, device):
    # A stalled launch may leave simctl unable to resolve the bundle's container.
    # Inspect only this freshly created simulator and the matching bundle's metadata.
    base = Path.home() / "Library/Developer/CoreSimulator/Devices" / device / "data/Containers/Data/Application"
    for metadata in base.glob("*/.com.apple.mobile_container_manager.metadata.plist"):
        with metadata.open("rb") as file:
            if plistlib.load(file).get("MCMMetadataIdentifier") != BUNDLE:
                continue
        folder = root / "stopped-family" / metadata.parent.name
        folder.mkdir(parents=True, exist_ok=True)
        hashes = {}
        for path in (metadata.parent / "Library/Application Support").glob("default.store*"):
            if path.is_file():
                shutil.copyfile(path, folder / path.name)
                hashes[path.name] = digest(folder / path.name)
        (folder / "checksums.json").write_text(json.dumps(hashes, indent=2))


def main():
    root = Path(tempfile.mkdtemp(prefix="meter-duration-rehearsal.", dir="/private/tmp"))
    device = create("Meter-Disposable-Duration")
    print(f"Evidence {root}. Disposable simulator {device}", flush=True)
    try:
        sim("boot", device)
        sim("bootstatus", device, "-b")
        old_release(root, device)
        candidate_checks(root, device)
        run(["bash", "Tests/Duration/build_probe.sh", root], root / "probe-build.log")
        ui_and_exports(root, device)
        original_v1(root, device)
        sim("shutdown", device)
        device = create("Meter-Disposable-Duration-Recovery")
        sim("boot", device)
        sim("bootstatus", device, "-b")
        recover(root, device)
        failed_open(root, device)
        sim("shutdown", device)
    except Exception:
        # Only these freshly created simulators are eligible for inspection.
        try:
            retain_failure(root, device)
        finally:
            print(f"Stopped. Retain {root} and simulator {device}.", flush=True)
        raise
    print("PASS", root, flush=True)


if __name__ == "__main__":
    main()
