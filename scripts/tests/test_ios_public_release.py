import hashlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tarfile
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


package = load_script("package-ios-unsigned-release.py", "package_ios_release")
publish = load_script("publish-ios-unsigned-release.py", "publish_ios_release")


class PublicUnsignedReleaseTests(unittest.TestCase):
    repo = "joeshu/dsh-bot-ios"
    sha = "a" * 40
    run_id = "42"
    version = "2.6.36"
    ipa_name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"

    def fixture(self, directory):
        base = Path(directory)
        candidate = base / "candidate"
        ish = base / "ish"
        alpine = base / "alpine"
        alpine_packages = base / "alpine-packages.tar.gz"
        repository = base / "repo"
        for root in (candidate, ish / "source", ish / "licenses", ish / "rootfs", alpine, repository):
            root.mkdir(parents=True, exist_ok=True)

        ipa_data = b"verified unsigned IPA fixture"
        (candidate / self.ipa_name).write_bytes(ipa_data)
        digest = hashlib.sha256(ipa_data).hexdigest()
        (candidate / "ipa-report.json").write_text(json.dumps({
            "commit": self.sha, "file": self.ipa_name, "sha256": digest,
            "size": len(ipa_data), "bundleIdentifier": "io.github.dsbot.ios.standalone",
            "version": self.version, "build": "90",
            "guestRuntime": {"rootfsSha256": "b" * 64, "distributionVersion": "3.23.8"},
        }))
        (candidate / "source.json").write_text(json.dumps({"apps": [{"versions": [{
            "version": self.version, "sha256": digest, "size": len(ipa_data),
        }]}]}))
        (candidate / "candidate-verification.json").write_text(json.dumps({
            "repository": self.repo, "commit": self.sha, "run": self.run_id,
            "automatedGate": "passed", "ipa": {
                "file": self.ipa_name, "version": self.version, "build": "90",
                "bundleIdentifier": "io.github.dsbot.ios.standalone",
                "unsignedSha256": digest, "bytes": len(ipa_data),
            },
        }))
        for name in ("OpenMinis.tar.gz", "ish-arm64.tar.gz", "LICENSE.IOS"):
            (ish / "source" / name).write_bytes(b"pinned source material")
        (ish / "licenses" / "LICENSE.md").write_text("GPL notice\n")
        installed_packages = [{
            "P": "busybox", "V": "1.37.0-r30", "A": "aarch64", "o": "busybox",
            "c": "1e823a60eb85606954b3a5af5f8e5bbd1ea680cf", "L": "GPL-2.0-only",
        }]
        (ish / "rootfs" / "base-packages.json").write_text(json.dumps(installed_packages))
        (ish / "rootfs" / "THIRD-PARTY-NOTICES.txt").write_text("Alpine packages\n")
        (ish / "runtime-manifest.json").write_text("{}\n")
        (ish / "THIRD-PARTY-NOTICES.txt").write_text("iSH source notice\n")
        (ish / "build-report.md").write_text("# iSH build\n")

        alpine_data = b"pinned Alpine source archive"
        alpine_name = "alpine-minirootfs-3.23.8-aarch64.tar.gz"
        alpine_digest = hashlib.sha256(alpine_data).hexdigest()
        (alpine / alpine_name).write_bytes(alpine_data)
        (alpine / "source-manifest.json").write_text(json.dumps({
            "distribution": "Alpine Linux", "architecture": "aarch64", "version": "3.23.8",
            "upstream": {"sha256": alpine_digest}, "file": {
                "path": alpine_name, "sha256": alpine_digest, "bytes": len(alpine_data),
            },
        }))
        (ish / "rootfs" / "rootfs-manifest.json").write_text(json.dumps({
            "distributionVersion": "3.23.8", "source": {"sha256": alpine_digest},
            "image": {"sha256": "b" * 64, "basePackageCount": 1},
        }))
        with tarfile.open(alpine_packages, "w:gz") as archive:
            for name, contents in (
                ("base-packages.json", json.dumps(installed_packages)),
                ("aports-recipes.json", json.dumps([[
                    "busybox",
                    "https://raw.githubusercontent.com/alpinelinux/aports/1e823a60eb85606954b3a5af5f8e5bbd1ea680cf/main/busybox/APKBUILD",
                    ["pkgver=1.37.0", "pkgrel=30"],
                ]])),
                ("verified-inputs.json", json.dumps([["busybox", "APKBUILD", "verified"]])),
                ("busybox/APKBUILD", "pkgver=1.37.0\npkgrel=30\n"),
            ):
                data = contents.encode()
                info = tarfile.TarInfo(f"./{name}")
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        (repository / "LICENSE").write_text("GNU GPL v3\n")
        return candidate, ish, alpine, alpine_packages, repository, alpine_name, alpine_digest

    def package_fixture(self, tmp):
        candidate, ish, alpine, alpine_packages, repository, alpine_name, alpine_digest = self.fixture(tmp)
        lock = {
            "filename": alpine_name, "url": "https://example.invalid/alpine.tar.gz",
            "sha256": alpine_digest, "maxBytes": 1000,
        }
        package_pin = dict(package.ALPINE_PACKAGE_SOURCE_PIN,
                           sha256=hashlib.sha256(alpine_packages.read_bytes()).hexdigest())
        with patch.object(package, "MINIROOTFS_ARTIFACT", lock), patch.object(package, "ALPINE_PACKAGE_SOURCE_PIN", package_pin):
            assets = package.package_release(candidate, ish, alpine, alpine_packages, repository,
                                             self.repo, self.sha, self.run_id)
        return candidate, assets

    def test_packages_verified_source_and_publishes_prerelease(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate, assets = self.package_fixture(tmp)
            expected_names = {path.name for path in assets}
            draft_state = {
                "isDraft": True, "isPrerelease": True, "tagName": f"v{self.version}-unsigned-{self.run_id}",
                "targetCommitish": self.sha, "url": "https://github.com/example/release",
                "assets": [{"name": name} for name in expected_names],
            }
            state = dict(draft_state, isDraft=False)
            package_source = candidate / f"DS-Bot-v{self.version}-Alpine-source.tar.gz"
            with patch.object(publish, "ALPINE_PACKAGE_SOURCE_SHA256",
                              hashlib.sha256(package_source.read_bytes()).hexdigest()), \
                    patch.object(publish.subprocess, "check_output", side_effect=[
                        "", json.dumps(draft_state), "", json.dumps(state),
                    ]) as gh:
                url = publish.publish(candidate, self.repo, self.sha, self.run_id)
            self.assertEqual(url, state["url"])
            create_args = gh.call_args_list[0].args[0]
            self.assertIn("--prerelease", create_args)
            self.assertIn("--draft", create_args)
            self.assertIn(self.sha, create_args)
            self.assertEqual(expected_names, {Path(item).name for item in create_args[-len(expected_names):]})
            source = json.loads((candidate / "source.json").read_text())
            self.assertEqual(
                source["apps"][0]["versions"][0]["downloadURL"],
                f"https://github.com/{self.repo}/releases/download/v{self.version}-unsigned-{self.run_id}/{self.ipa_name}",
            )
            edit_args = gh.call_args_list[2].args[0]
            self.assertIn("--draft=false", edit_args)

    def test_rejects_wrong_run_or_tampered_asset_before_github_call(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate, _ = self.package_fixture(tmp)
            with patch.object(publish.subprocess, "check_output") as gh:
                with self.assertRaisesRegex(ValueError, "does not match"):
                    publish.publish(candidate, self.repo, self.sha, "43")
                (candidate / self.ipa_name).write_bytes(b"tampered")
                with self.assertRaisesRegex(ValueError, "does not match"):
                    publish.publish(candidate, self.repo, self.sha, self.run_id)
                gh.assert_not_called()

    def test_rejects_unlocked_alpine_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate, ish, alpine, alpine_packages, repository, _, _ = self.fixture(tmp)
            with patch.object(package, "MINIROOTFS_ARTIFACT", {
                "filename": "alpine-minirootfs-3.23.8-aarch64.tar.gz",
                "url": "https://example.invalid/alpine.tar.gz", "sha256": "0" * 64,
                "maxBytes": 1000,
            }):
                with self.assertRaisesRegex(ValueError, "locked input"):
                    package.package_release(candidate, ish, alpine, alpine_packages, repository,
                                            self.repo, self.sha, self.run_id)


if __name__ == "__main__":
    unittest.main()
