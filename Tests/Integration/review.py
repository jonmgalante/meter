"""Build the public baseline and the cumulative Release on a new iOS 26.1 simulator."""
import json
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import uuid

PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT / "Tests/Duration"))
from cold_opens import rehearse, sim, store_url
from store_audit import preserve

BASE = "d66b0a2860c2ffb2507a434a1183bced1e4625ca"
APP = "com.jongalante.meter"
PRODUCT = Path("Build/Products/Release-iphonesimulator/MeteriOS.app")


def review():
    root = Path(tempfile.mkdtemp(prefix="meter-combined-review."))
    name = "Meter-main-updated-Review-" + uuid.uuid4().hex[:8]
    device = sim("create", name, "com.apple.CoreSimulator.SimDeviceType.iPhone-17",
                 "com.apple.CoreSimulator.SimRuntime.iOS-26-1")
    print("Disposable simulator", device, "evidence", root, flush=True)

    def build(source, derived, scheme, *args):
        subprocess.run(["xcodebuild", "-project", "Meter.xcodeproj", "-scheme", scheme, "-configuration", "Release",
                        "-destination", "id=" + device, "-derivedDataPath", root / derived, "-jobs", "2",
                        "-parallel-testing-enabled", "NO", *args], cwd=source, check=True)

    old = root / "baseline"
    old.mkdir()
    with subprocess.Popen(["git", "archive", BASE], cwd=PROJECT, stdout=subprocess.PIPE) as archive:
        subprocess.run(["tar", "-xf", "-", "-C", old], stdin=archive.stdout, check=True)
        assert archive.wait() == 0
    sim("boot", device)
    sim("bootstatus", device, "-b")
    build(old, "old", "MeteriOS", "build")
    sim("install", device, root / "old" / PRODUCT)
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    binary = root / "seed-review"
    original = old / "MeteriOS/Models/ErgWorkout.swift"
    assert original.read_bytes() == (PROJECT / "Tests/Duration/FrozenV1/ErgWorkout.swift").read_bytes()
    subprocess.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-sdk", sdk, "-target",
                    platform.machine() + "-apple-ios26.1-simulator", "-module-name", "MeteriOS",
                    original, PROJECT / "Tests/Integration/SeedReview.swift", "-o", binary], check=True)
    sim("spawn", device, binary, store_url(device))
    sim("launch", device, APP)
    sim("terminate", device, APP)
    prior = preserve(store_url(device), root / "old-family")
    assert (len(prior["workouts"]), len(prior["pieces"]), sum(w[5] for w in prior["workouts"])) == (115, 83, 683050)
    (root / "prior-graph.json").write_text(json.dumps(prior))
    build(PROJECT, "candidate", "MeteriOSComparisonRehearsal", "build-for-testing")
    rehearse(device, root / "candidate" / PRODUCT, root)
    try:
        build(PROJECT, "candidate", "MeteriOSComparisonRehearsal", "-only-testing:MeteriOSComparisonUITests/CombinedWorkoutsReview",
              "-resultBundlePath", root / "screens.xcresult", "test-without-building")
    finally:
        current = preserve(store_url(device), root / "after-browsing")
        assert current == json.loads((root / "cold-2.json").read_text()), "A historical record or its history changed"
    sim("launch", device, APP)
    print("Verified both cold opens and read-only journeys. The simulator is ready to browse.", flush=True)


if __name__ == "__main__":
    review()
