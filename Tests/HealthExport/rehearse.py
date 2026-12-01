"""Exercise a fresh simulator containing only this fixture. Keep evidence outside Git."""
import json
import os
from pathlib import Path
import platform
import shlex
import shutil
import subprocess
import tempfile
import sys

from audit import digest, preserve, snapshot, unchanged

BASE = "d66b0a2860c2ffb2507a434a1183bced1e4625ca"
APP = "com.jongalante.meter"
NAME = "Meter-Disposable-Health-Export"
PROJECT = Path(__file__).resolve().parents[2]
PRODUCT = Path("Build/Products/Release-iphonesimulator/MeteriOS.app")


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *map(str, args)], text=True).strip()


class Rehearsal:
    def __init__(self, root, device):
        self.root = root
        self.device = device
        devices = json.loads(sim("list", "devices", "-j"))["devices"]
        assert any(row["udid"] == device and row["name"] == NAME
                   for row in devices.get("com.apple.CoreSimulator.SimRuntime.iOS-26-1", []))

    def run(self, label, args, project=PROJECT, flags=None):
        flags = flags or {}
        cmd = list(map(str, args))
        with (self.root / "commands.log").open("a") as out:
            print(f"[{project}] " + shlex.join([*(f"{k}={v}" for k,v in flags.items()), *cmd]), file=out)
        with (self.root / (label + ".log")).open("w") as out:
            subprocess.run(cmd, cwd=project, env=dict(os.environ, **flags), stdout=out, stderr=subprocess.STDOUT, check=True)

    def build(self, scheme, tag, action, project=PROJECT, config="Release"):
        self.run(tag+"-"+action, ["xcodebuild", "-project", "Meter.xcodeproj", "-scheme", scheme, "-configuration", config,
                 "-destination", "id="+self.device, "-derivedDataPath", self.root/tag, "-jobs", "2",
                 "-parallel-testing-enabled", "NO", action, "ONLY_ACTIVE_ARCH=YES"], project)

    def url(self):
        data = Path(sim("get_app_container", self.device, APP, "data"))
        assert "/CoreSimulator/Devices/"+self.device+"/" in str(data)
        return data/"Library/Application Support/default.store"

    def check(self, label):
        path = self.url()
        preserve(path, self.root/(label+"-family"))
        graph = snapshot(path)
        (self.root/(label+"-graph.json")).write_text(json.dumps(graph, indent=2, sort_keys=True))
        expected = self.root/"upgraded.json"
        if not expected.exists(): expected = self.root/"before.json"
        unchanged(json.loads(expected.read_text()), graph)

    def test(self, tag, selector, count, result, **flags):
        specs = list((self.root/tag/"Build/Products").glob("*.xctestrun"))
        assert len(specs) == 1, specs
        bundle = self.root/(result+".xcresult")
        self.run(result, ["xcodebuild", "test-without-building", "-xctestrun", specs[0], "-destination", "id="+self.device,
                 "-parallel-testing-enabled", "NO", "-only-testing:"+selector, "-resultBundlePath", bundle],
                 flags={"TEST_RUNNER_"+k:v for k,v in flags.items()})
        raw = subprocess.check_output(["xcrun","xcresulttool","get","test-results","summary","--path",bundle],text=True)
        stats = json.loads(raw)
        assert (stats["passedTests"],stats["failedTests"],stats["skippedTests"]) == (count,0,0), stats
        (self.root/(result+"-summary.json")).write_text(raw)
        self.check(result)
        print(result, count, "passed; local graph and history identical", flush=True)

    def old_driver(self):
        old = self.root/"old-build"/PRODUCT
        products = Path("Build/Products")
        dest = self.root/"old-driver"/products
        shutil.copytree(self.root/"release"/products, dest, ignore=shutil.ignore_patterns("MeteriOS.app"))
        app = self.root/"old-driver"/PRODUCT
        shutil.copytree(old,app)
        assert digest(old/"MeteriOS") == digest(app/"MeteriOS")
        self.test("old-driver","MeteriOSHealthExportUITests/HealthExportRehearsal/test00OpenOldRelease",1,"old-ui",METER_HEALTH_REHEARSAL="1")

    def stages(self):
        prefix = "MeteriOSHealthExportUITests/HealthExportRehearsal/"
        self.test("release",prefix+"test01PreviewAndCancel",1,"preview",METER_HEALTH_REHEARSAL="1")
        self.test("build","MeteriOSTests/HealthExportTests",5,"units")
        self.test("release",prefix+"test02ExportOnlyDistance",1,"distance-ui",METER_HEALTH_REHEARSAL="1")
        self.test("build","MeteriOSTests/HealthSourceChecks/testDistanceOnly",1,"distance-source",METER_HEALTH_PHASE="distance")
        self.test("release","MeteriOSHealthExportUITests/HealthDisplayChecks/testNoWorkoutsInHealth",1,"zero-workouts",METER_HEALTH_DISPLAY="1")
        self.test("release","MeteriOSHealthExportUITests/HealthDisplayChecks/testRowingDistanceInHealth",1,"health-display",METER_HEALTH_DISPLAY="1")
        self.test("release",prefix+"test03PromoteIntervals",1,"promotion-ui",METER_HEALTH_REHEARSAL="1")
        self.test("build","MeteriOSTests/HealthSourceChecks/testPromoted",1,"promotion-source",METER_HEALTH_PHASE="promoted")
        self.test("release","MeteriOSHealthExportUITests/HealthDisplayChecks/testPromotedWorkoutInHealth",1,"workout-display",METER_HEALTH_DISPLAY="1")
        self.test("build","MeteriOSTests/HealthSourceChecks/testConfirmed2kEditDeleteAndUndo",1,"lifecycle-source",METER_HEALTH_PHASE="lifecycle")
        self.test("release","MeteriOSHealthExportUITests/HealthDisplayChecks/testRemoveSyntheticSixKilometersInHealth",1,"manual-removal",METER_HEALTH_DISPLAY="1")
        self.test("build","MeteriOSTests/HealthSourceChecks/testManualRemovalAndExplicitRestore",1,"manual-restore",METER_HEALTH_PHASE="removed")
        self.test("build","MeteriOSTests/HealthSourceChecks/testRecordedZeroDistance",1,"zero-distance",METER_HEALTH_PHASE="zero-distance")


def main():
    root = Path(tempfile.mkdtemp(prefix="meter-health-rehearsal.",dir="/private/tmp"))
    device = sim("create",NAME,"com.apple.CoreSimulator.SimDeviceType.iPhone-17","com.apple.CoreSimulator.SimRuntime.iOS-26-1")
    h = Rehearsal(root,device)
    print("Simulator",device,"evidence",root,flush=True)
    try:
        sim("boot",device)
        sim("bootstatus",device,"-b")
        old = root/"old"
        old.mkdir()
        with subprocess.Popen(["git","archive",BASE],cwd=PROJECT,stdout=subprocess.PIPE) as archive:
            subprocess.run(["tar","-xf","-","-C",old],stdin=archive.stdout,check=True)
            assert archive.wait() == 0
        h.build("MeteriOS","old-build","build",old)
        sim("install",device,root/"old-build"/PRODUCT)
        sdk = subprocess.check_output(["xcrun","--sdk","iphonesimulator","--show-sdk-path"],text=True).strip()
        h.run("seed-build",["xcrun","--sdk","iphonesimulator","swiftc","-sdk",sdk,"-target",platform.machine()+"-apple-ios26.1-simulator",
              "-module-name","MeteriOS","-module-cache-path",root/"modules",old/"MeteriOS/Models/ErgWorkout.swift",
              PROJECT/"Tests/HealthExport/SeedOld.swift","-o",root/"seed"])
        h.run("seed",["xcrun","simctl","spawn",device,root/"seed",h.url()])
        initial = snapshot(h.url())
        assert len(initial["workouts"]) == len(initial["pieces"]) == 2 and sum(m for _,m in initial["dailyMeters"]) == 11000
        (root/"before.json").write_text(json.dumps(initial,indent=2,sort_keys=True))
        preserve(h.url(),root/"before-family")
        h.build("MeteriOSHealthRehearsal","release","build-for-testing")
        h.build("MeteriOS","build","build-for-testing",config="Debug")
        h.old_driver()
        # Health operations start only after the original graph passes both cold opens.
        sys.path.insert(0, str(PROJECT/"Tests/Duration"))
        from cold_opens import rehearse
        from store_audit import graph
        (root/"prior-graph.json").write_text(json.dumps(graph(h.url())))
        rehearse(device, root/"release"/PRODUCT, root)
        (root/"upgraded.json").write_text(json.dumps(snapshot(h.url()), indent=2))
        h.stages()
        sim("shutdown",device)
    except BaseException:
        try:
            if h.url().is_file(): preserve(h.url(),root/"retained-on-failure")
        finally: print("Retain simulator",device,"and evidence",root,flush=True)
        raise


if __name__ == "__main__":
    main()
