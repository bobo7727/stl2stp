#!/usr/bin/env python3
"""Run store_screenshots.sh on Linux with mock Apple/Flutter tools.

Checks the orchestration only (device choice, request/answer loop, retry,
exit status); it does not validate Xcode, StoreKit or the pictures.
"""

import collections
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

DEVICES = {"devices": {
    "com.apple.CoreSimulator.SimRuntime.iOS-18-6": [{"name": "iPhone 16 Pro Max", "udid": "OLD"}],
    "com.apple.CoreSimulator.SimRuntime.iOS-26-2": [
        {"name": "iPhone 17 Pro Max", "udid": "PHONE262"}, {"name": "iPad Pro 13-inch (M5)", "udid": "PAD262"}],
    "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
        {"name": "iPhone 17 Pro", "udid": "SMALL"}, {"name": "iPhone 17 Pro Max", "udid": "PHONE"},
        {"name": "iPad Air 13-inch (M4)", "udid": "AIR"}, {"name": "iPad Pro 13-inch (M5)", "udid": "PAD"}],
    "com.apple.CoreSimulator.SimRuntime.tvOS-26-5": [{"name": "Apple TV", "udid": "TV"}],
}}

MOCK_TOOL = r'''
import json, os, pathlib, sys, time
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ['MOCK_LOG'], 'a') as log:
    log.write(json.dumps([name, args]) + '\n')
shots = pathlib.Path(os.environ['SHOTS'])
if name == 'xcrun' and args[:3] == ['simctl', 'list', 'devices']:
    print(os.environ['MOCK_DEVICES'])
if name == 'xcrun' and args[:3] == ['simctl', 'list', 'runtimes']:
    print(json.dumps({'runtimes': [{'identifier': 'com.apple.CoreSimulator.SimRuntime.' + i, 'version': v}
                                   for i, v in (('iOS-18-6', '18.6'), ('iOS-26-2', '26.2'), ('tvOS-26-5', '26.5'))]}))
if name == 'xcrun' and args[:2] == ['simctl', 'create']:
    print('MADE-' + args[-1].rsplit('.', 1)[-1])
if name == 'xcrun' and args[:2] == ['simctl', 'openurl']:
    assert (shots / 'enabled').read_text() == 'cold' and pathlib.Path(args[-1][7:]).is_file()
    if os.environ.get('MOCK_NO_OPENURL'):
        sys.exit(1)
    (shots / ('cold-ok' if args[-1].endswith('Cold.STP') else 'result.txt')).write_text('ok')
if name == 'xcrun' and args[:2] == ['simctl', 'io']:
    pathlib.Path(args[-1]).write_bytes(b'png ' + args[2].encode())
if name == 'xcodebuild' and 'test-without-building' in args:
    if '-only-testing:RunnerTests' in args:
        assert not (shots / 'enabled').exists()
        sys.exit(int(os.environ.get('MOCK_UNIT_STATUS', '0')))
    mode = (shots / 'enabled').read_text()
    if mode in ('iphone', 'small', 'ipad'):
        assert (shots / 'in/winch.step').is_file()
        request = shots / '01-home.request'
        request.write_text('')
        while request.exists():
            time.sleep(0.02)
        failed = os.environ.get('MOCK_STEP_FAILS') == mode
        (shots / 'result.txt').write_text('timeout' if failed else 'ok')
        sys.exit(65 if failed else 0)
    assert (shots / 'in/gear.stl').is_file()
    flaky = pathlib.Path(os.environ['MOCK_LOG'] + '.failed')
    if os.environ.get('MOCK_FLAKY') and not flaky.exists():
        flaky.touch()
        (shots / 'result.txt').write_text('StoreKit returned no Pro price')
        sys.exit('error: no price')
    names = ['en-01-result', 'en-02-preview', 'en-03-settings', 'en-04-share',
             'zh-01-result', 'zh-02-preview', 'zh-03-settings']
    if mode == 'viewer':
        assert (shots / 'in/winch.step').is_file()
        names = [l + p for l in ('en-', 'zh-') for p in
                 ('1-assembly', '2-part-and-list', '3-only-this-part', '4-same-size', '5-home')]
    if mode == 'iap':
        names += ['iap-tip-review-en', 'iap-pro-review-en']
    if mode == os.environ.get('MOCK_MISSING'):
        names.remove('en-04-share')
    for n in names:
        request = shots / (n + '.request')
        request.write_text('')
        end = time.time() + 20
        while request.exists():
            assert time.time() < end, n
            time.sleep(0.02)
    (shots / 'result.txt').write_text('ok')
'''


@unittest.skipUnless(os.name == "posix" and shutil.which("bash"), "requires POSIX Bash")
class StoreScreenshotsScriptTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="store shots ")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        source = Path(__file__).resolve().parents[3]
        self.app = self.root / "mobile/app"
        for relative in ("app/tool/ios/store_screenshots.sh", "app/tool/ios/sample_gear.py"):
            target = self.root / "mobile" / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / relative, target)
        tools = self.root / "tools"
        tools.mkdir()
        for name in ("xcrun", "xcodebuild", "flutter"):
            command = tools / name
            command.write_text("#!" + sys.executable + "\n" + MOCK_TOOL, encoding="utf-8")
            command.chmod(0o755)
        self.log = self.root / "calls.jsonl"
        self.env = dict(os.environ, SHOTS=str(self.root / "shots"), MOCK_LOG=str(self.log),
                        MOCK_DEVICES=json.dumps(DEVICES))
        self.env.pop("SIM_IOS", None)  # the workflow sets it for the real run
        self.env["PATH"] = str(tools) + os.pathsep + self.env["PATH"]
        self.out = self.app / "build/store-screenshots"

    def test_sample_model_is_watertight(self):
        path = self.root / "gear.stl"
        subprocess.run([sys.executable, str(self.app / "tool/ios/sample_gear.py"), str(path)], check=True)
        data = path.read_bytes()
        count = struct.unpack("<I", data[80:84])[0]
        self.assertEqual(len(data), 84 + 50 * count)
        self.assertLess(count, 50000)  # free tier
        edges = collections.Counter()
        for i in range(count):
            a, b, c = (data[84 + 50 * i + 12 * k:96 + 50 * i + 12 * k] for k in (1, 2, 3))
            edges.update([(a, b), (b, c), (c, a)])
        for (a, b), uses in edges.items():
            self.assertTrue(a != b and uses == 1 and edges[b, a] == 1)

    def run_script(self, **env):
        run = subprocess.run(["bash", str(self.app / "tool/ios/store_screenshots.sh")],
                             env=dict(self.env, **env), text=True, capture_output=True, timeout=120)
        self.calls = [json.loads(line) for line in self.log.read_text().splitlines()]
        return run

    def pictures(self, folder):
        return sorted(p.name for p in (self.out / folder).glob("*.png"))

    def logged_runs(self):
        return [args for name, args in self.calls if name == "xcodebuild" and "test-without-building" in args]

    def step_data(self):
        data = self.root / "mobile/core/tests/step/data"
        data.mkdir(parents=True)
        for name in ("winch.step", "gear.step"):
            (data / name).write_text("ISO-10303-21;")

    def test_step_viewer_on_three_devices(self):
        self.step_data()
        run = self.run_script(CHECK="step-viewer", SIM_IOS="26.2")
        self.assertEqual(run.returncode, 0, run.stderr)
        for device in ("iphone", "small", "ipad"):
            self.assertEqual(self.pictures("step-" + device), ["01-home.png"])
        self.assertIn("started by the file, and opened from the background", run.stdout)
        self.assertTrue(any("-only-testing:RunnerTests" in args for args in self.logged_runs()))
        entry = [args for name, args in self.calls if name == "flutter"][0]
        self.assertIn("integration_test/step_viewer_test.dart", entry)
        large = [args for name, args in self.calls if name == "xcrun" and "content_size" in args]
        self.assertEqual(large, [["simctl", "ui", "MADE-iOS-26-2", "content_size", "accessibility-large"]])

    def test_step_viewer_failure_is_reported_and_the_others_still_run(self):
        self.step_data()
        run = self.run_script(CHECK="step-viewer", MOCK_STEP_FAILS="small")
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("step-small", run.stderr)
        self.assertEqual(self.pictures("step-ipad"), ["01-home.png"])

    def test_a_simulator_that_opens_no_files_does_not_fail_the_run(self):
        self.step_data()
        run = self.run_script(CHECK="step-viewer", MOCK_NO_OPENURL="1")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("iOS did not open the file", run.stdout)

    def test_store_pictures_of_the_step_viewer(self):
        self.step_data()
        run = self.run_script(CHECK="step-store")
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        for folder in ("iphone-1320x2868", "ipad-2064x2752"):
            self.assertEqual(len(self.pictures(folder)), 10)
        self.assertTrue(self.pictures("step-home"))
        self.assertIn("accessibility-large", [args[-1] for name, args in self.calls if name == "xcrun"])
        entry = [args for name, args in self.calls if name == "flutter"][0]
        self.assertIn("integration_test/step_store_screenshots_test.dart", entry)

    def test_one_build_and_all_pictures(self):
        run = self.run_script()
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual(len(self.pictures("iphone-1320x2868")), 9)
        self.assertEqual(len(self.pictures("ipad-2064x2752")), 7)
        self.assertEqual((self.out / "iphone-1320x2868/en-01-result.png").read_bytes(), b"png PHONE")
        self.assertEqual((self.out / "ipad-2064x2752/en-01-result.png").read_bytes(), b"png PAD")
        builds = [args for name, args in self.calls if name == "xcodebuild" and "build-for-testing" in args]
        self.assertEqual(len(builds), 1)
        self.assertEqual(len(self.logged_runs()), 3)  # RunnerTests, iPhone pictures, iPad pictures
        for args in self.logged_runs():
            self.assertEqual(args[args.index("-parallel-testing-enabled") + 1], "NO")
            self.assertEqual(args[args.index("-test-timeouts-enabled") + 1], "YES")
        sizes = [args[-args[::-1].index("tool/ios/finish_screenshots.swift"):][:2]
                 for name, args in self.calls if name == "xcrun" and "swift" in args]
        self.assertEqual(sizes, [["1320", "2868"], ["2064", "2752"]])
        self.assertFalse((self.root / "shots").exists())

    def test_failed_unit_tests_still_take_pictures_but_fail_the_run(self):
        run = self.run_script(MOCK_UNIT_STATUS="1")
        self.assertEqual(run.returncode, 1)
        self.assertIn("RunnerTests", run.stderr)
        self.assertEqual(len(self.pictures("ipad-2064x2752")), 7)

    def test_one_retry_after_a_store_failure(self):
        run = self.run_script(MOCK_FLAKY="1")
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual(len(self.logged_runs()), 4)
        self.assertIn("no Pro price", (self.out / "logs/iphone-1320x2868-attempt1-result.txt").read_text())

    def test_a_missing_picture_fails_the_run(self):
        run = self.run_script(MOCK_MISSING="store")
        self.assertEqual(run.returncode, 1)
        self.assertIn("Missing ipad-2064x2752/en-04-share.png", run.stdout)
        self.assertEqual(len(self.pictures("ipad-2064x2752")), 6)

    def test_sim_ios_picks_that_runtime(self):
        run = self.run_script(SIM_IOS="26.2")
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual((self.out / "iphone-1320x2868/en-01-result.png").read_bytes(), b"png PHONE262")
        self.assertEqual((self.out / "ipad-2064x2752/en-01-result.png").read_bytes(), b"png PAD262")
        self.log.unlink()
        run = self.run_script(SIM_IOS="26.3")
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("on iOS 26.3", run.stderr)

    def test_no_matching_simulator_stops_before_the_build(self):
        run = self.run_script(MOCK_DEVICES=json.dumps({"devices": {}}))
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("No simulator named", run.stderr)
        self.assertFalse(any(name == "xcodebuild" for name, _ in self.calls))


if __name__ == "__main__":
    unittest.main()
