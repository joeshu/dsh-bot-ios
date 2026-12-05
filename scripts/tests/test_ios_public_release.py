import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))


def load_script(name, module_name):
    spec = importlib.util.spec_from_file_location(module_name, SCRIPTS / name)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


publish = load_script("publish-ios-unsigned-release.py", "publish_ios_release")


class PublicUnsignedReleaseTests(unittest.TestCase):
    repo = "joeshu/dsh-bot-ios"
    sha = "a" * 40
    run_id = "42"
    version = "2.6.37"
    build = "90"
    ipa_name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"

    def fixture(self, directory):
        candidate = Path(directory) / "candidate"
        candidate.mkdir()
        ipa_data = b"verified unsigned IPA fixture"
        ipa_path = candidate / self.ipa_name
        ipa_path.write_bytes(ipa_data)
        digest = hashlib.sha256(ipa_data).hexdigest()
        (candidate / "ipa-report.json").write_text(json.dumps({
            "commit": self.sha, "file": self.ipa_name, "sha256": digest,
            "size": len(ipa_data), "bundleIdentifier": "io.github.dsbot.ios.standalone",
            "version": self.version, "build": self.build,
        }))
        (candidate / "candidate-verification.json").write_text(json.dumps({
            "repository": self.repo, "commit": self.sha, "run": self.run_id,
            "automatedGate": "passed", "ipa": {
                "file": self.ipa_name, "version": self.version, "build": self.build,
                "bundleIdentifier": "io.github.dsbot.ios.standalone",
                "unsignedSha256": digest, "bytes": len(ipa_data),
            },
        }))
        return candidate, ipa_path

    def test_publishes_only_the_verified_ipa_as_prerelease(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate, ipa_path = self.fixture(tmp)
            tag = f"v{self.version}-unsigned-{self.run_id}"
            draft_state = {
                "isDraft": True, "isPrerelease": True, "tagName": tag,
                "targetCommitish": self.sha, "url": "https://github.com/example/release",
                "assets": [{"name": self.ipa_name}],
            }
            published_state = dict(draft_state, isDraft=False)
            with patch.object(publish.subprocess, "check_output", side_effect=[
                "", json.dumps(draft_state), "", json.dumps(published_state),
            ]) as gh:
                url = publish.publish(candidate, self.repo, self.sha, self.run_id)

            self.assertEqual(url, published_state["url"])
            create_args = gh.call_args_list[0].args[0]
            self.assertIn("--prerelease", create_args)
            self.assertIn("--draft", create_args)
            self.assertIn(self.sha, create_args)
            self.assertEqual(create_args[-1], str(ipa_path))
            self.assertEqual([Path(create_args[-1]).name], [self.ipa_name])
            edit_args = gh.call_args_list[2].args[0]
            self.assertIn("--draft=false", edit_args)

    def test_rejects_wrong_run_or_tampered_ipa_before_github_call(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate, ipa_path = self.fixture(tmp)
            with patch.object(publish.subprocess, "check_output") as gh:
                with self.assertRaisesRegex(ValueError, "does not match"):
                    publish.publish(candidate, self.repo, self.sha, "43")
                ipa_path.write_bytes(b"tampered")
                with self.assertRaisesRegex(ValueError, "does not match"):
                    publish.publish(candidate, self.repo, self.sha, self.run_id)
                gh.assert_not_called()


if __name__ == "__main__":
    unittest.main()
