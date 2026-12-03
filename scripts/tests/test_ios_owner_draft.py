import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("stage_draft", Path(__file__).resolve().parents[1] / "stage-ios-owner-draft.py")
draft = importlib.util.module_from_spec(spec)
spec.loader.exec_module(draft)


class OwnerDraftTests(unittest.TestCase):
    repo = "joeshu/dsh-bot-ios"
    sha = "a" * 40
    run_id = "42"
    name = "DS-Bot-iOS-Standalone-v2.6.34-unsigned.ipa"

    def fixture(self, directory):
        path = Path(directory)
        data = b"verified payload"
        (path / self.name).write_bytes(data)
        (path / "candidate-verification.json").write_text(json.dumps({
            "repository": self.repo, "commit": self.sha, "run": self.run_id, "automatedGate": "passed",
            "ipa": {"file": self.name, "version": "2.6.34", "bundleIdentifier": "io.github.dsbot.ios.standalone",
                    "unsignedSha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)},
        }))
        return path

    def test_posts_only_a_draft_and_verifies_assets(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.fixture(tmp)
            state = {"isDraft": True, "isPrerelease": True, "url": "draft",
                     "assets": [{"name": self.name}, {"name": "candidate-verification.json"}]}
            with patch.object(draft.subprocess, "check_output", side_effect=["draft", json.dumps(state)]) as gh:
                self.assertEqual(draft.stage(path, self.repo, self.sha, self.run_id), "draft")
                args = gh.call_args_list[0].args[0]
                self.assertIn("--draft", args)
                self.assertIn("--prerelease", args)
                self.assertIn(self.sha, args)

    def test_rejects_other_run_or_modified_binary_before_calling_github(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.fixture(tmp)
            with patch.object(draft.subprocess, "check_output") as gh:
                with self.assertRaisesRegex(ValueError, "does not match"):
                    draft.stage(path, self.repo, self.sha, "43")
                (path / self.name).write_bytes(b"tampered payload")
                with self.assertRaisesRegex(ValueError, "digest mismatch"):
                    draft.stage(path, self.repo, self.sha, self.run_id)
                gh.assert_not_called()
