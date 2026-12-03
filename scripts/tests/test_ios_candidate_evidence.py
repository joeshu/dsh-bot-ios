import hashlib
import json
from pathlib import Path
import runpy
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
record_candidate = runpy.run_path(str(ROOT / "scripts/write-ios-candidate-evidence.py"))["record_candidate"]


class CandidateIdentityTests(unittest.TestCase):
    def fixture(self, out):
        data = b"candidate fixture"
        name = "DSBot-unsigned.ipa"
        (out / name).write_bytes(data)
        (out / "ipa-report.json").write_text(json.dumps({
            "commit": "1" * 40, "file": name, "sha256": hashlib.sha256(data).hexdigest(),
            "size": len(data), "bundleIdentifier": "io.github.dsbot.ios.standalone",
            "version": "2.6.32", "build": "86", "minOSVersion": "16.4",
        }))
        return data
    def test_binds_exact_unsigned_bytes_to_commit_without_claiming_device_result(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            data = self.fixture(out)
            result = json.loads(record_candidate(out, "1" * 40, "local/private-fixture", "123").read_text())
            self.assertEqual(result["ipa"]["unsignedSha256"], hashlib.sha256(data).hexdigest())
            self.assertEqual(result["ipa"]["bytes"], len(data))
            self.assertEqual(result["commit"], "1" * 40)
            self.assertEqual(result["run"], "123")
            self.assertEqual(result["physicalIPhone"], "not_run")

    def test_refuses_unknown_identity_or_multiple_packages(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            (out / "first.ipa").write_bytes(b"first")
            with self.assertRaisesRegex(ValueError, "source commit"):
                record_candidate(out, "latest", "local/private-fixture", "123")
            (out / "second.ipa").write_bytes(b"second")
            with self.assertRaisesRegex(ValueError, "exactly one"):
                record_candidate(out, "1" * 40, "local/private-fixture", "123")

    def test_rejects_package_not_matching_verified_report(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            self.fixture(out)
            (out / "DSBot-unsigned.ipa").write_bytes(b"different data")
            with self.assertRaisesRegex(ValueError, "verifier report"):
                record_candidate(out, "1" * 40, "local/private-fixture", "123")

    def test_simulator_precedes_candidate_stamp_and_upload(self):
        workflow = (ROOT / ".github/workflows/ios-ipa-build.yml").read_text()
        simulator = workflow.index("Test the native runtime on iOS Simulator")
        stamp = workflow.index("Record verified candidate identity")
        upload = workflow.index("name: dsbot-native-ios-candidate")
        self.assertLess(simulator, stamp)
        self.assertLess(stamp, upload)
        self.assertIn("if: success()", workflow[stamp:upload])
        block = workflow[upload:workflow.index("verify-native-python-route-c:", upload)]
        self.assertIn("candidate-verification.json", block)
        self.assertNotIn("source.json", block)
