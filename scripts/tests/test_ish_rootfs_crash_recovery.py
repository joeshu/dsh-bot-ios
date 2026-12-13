import hashlib
import json
import plistlib
import signal
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "ios/Sources/Runtime"


@unittest.skipUnless(sys.platform == "darwin", "Requires the Apple Swift SDK")
class ISHRootfsCrashRecoveryTests(unittest.TestCase):
    def test_restarts_after_both_directory_moves(self):
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            bundle = work / "Fixture.bundle"
            contents = bundle / "Contents"
            resources = contents / "Resources/DSBotISHRuntime"
            resources.mkdir(parents=True)
            (contents / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": "org.dsbot.test.rootfs",
                "CFBundlePackageType": "BNDL",
                "CFBundleVersion": "1",
            }))
            metadata = work / "meta.db"
            with sqlite3.connect(metadata) as db:
                db.execute("CREATE TABLE paths (name TEXT)")
                db.execute("INSERT INTO paths VALUES ('/')")
            files = {
                "data/bin/ash": b"ash",
                "data/bin/busybox": b"busybox",
                "data/lib/apk/db/installed": b"apk",
                "meta.db": metadata.read_bytes(),
            }
            archive = resources / "alpine-rootfs.zip"
            with zipfile.ZipFile(archive, "w") as image:
                image.writestr("alpine-rootfs/", b"")
                for name, data in files.items():
                    image.writestr(f"alpine-rootfs/{name}", data)
            (resources / "rootfs-manifest.json").write_text(json.dumps({
                "format": "iSH fakefs rootfs ZIP", "architecture": "aarch64",
                "distributionVersion": "fixture", "source": {"sha256": "0" * 64},
                "image": {
                    "path": "rootfs/alpine-rootfs.zip",
                    "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
                    "bytes": archive.stat().st_size,
                    "expandedFakefsBytes": sum(map(len, files.values())),
                    "metadataPathCount": 1,
                    "archiveEntryCount": len(files),
                    "metaDatabaseBytes": metadata.stat().st_size,
                },
            }))

            harness = work / "CrashHarness.swift"
            harness.write_text("""
import Darwin
import Foundation

@main struct CrashHarness {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let bundle = Bundle(path: arguments[1])!
        let support = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let mode = arguments[3]
        let store = ISHRootfsStore(bundle: bundle, supportDirectory: support) { destination in
            let promoted = destination.lastPathComponent == "AlpineRootfs"
            if (mode == "rotate" && !promoted) || (mode == "promote" && promoted) {
                // Darwin can return from kill before the process has stopped.
                // Never allow this worker to reach the next directory move.
                guard kill(getpid(), SIGKILL) == 0 else { _exit(70) }
                while true { _ = pause() }
            }
        }
        if mode == "schedule" {
            let root = try await store.installIfNeeded()
            try Data("original user data".utf8).write(to: root.appendingPathComponent("user-data"))
            try await store.scheduleRecovery()
        } else if mode == "confirm" {
            try await store.confirmRecoveryMounted()
        } else {
            _ = try await store.installIfNeeded()
            let status = await store.status()
            guard status.recoveryState == .awaitingMount, status.backupCount == 1 else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }
}
""")
            obj = work / "deflate.o"
            executable = work / "rootfs-crash-test"
            subprocess.run(["xcrun", "clang", "-c", str(RUNTIME / "ISHRawDeflate.c"),
                            "-o", str(obj)], check=True, timeout=60)
            subprocess.run([
                "xcrun", "swiftc", "-import-objc-header", str(RUNTIME / "ISHRawDeflate.h"),
                str(RUNTIME / "ISHRootfsStore.swift"), str(harness), str(obj),
                "-lsqlite3", "-lz", "-o", str(executable),
            ], check=True, timeout=90)
            for phase in ("rotate", "promote"):
                with self.subTest(phase=phase):
                    support = work / phase
                    root = support / "AlpineRootfs"
                    request = support / "rootfs-recovery-request.json"

                    def run(mode, check=True):
                        return subprocess.run([str(executable), str(bundle), str(support), mode],
                                              check=check, timeout=20)

                    run("schedule")
                    receipt = json.loads(request.read_text())
                    self.assertEqual(run(phase, check=False).returncode, -signal.SIGKILL)
                    self.assertEqual(json.loads(request.read_text())["phase"], "requested")
                    backup = support / f"AlpineRootfs.backup-{receipt['id'].lower()}"
                    self.assertEqual((backup / "user-data").read_text(), "original user data")
                    self.assertEqual(root.exists(), phase == "promote")
                    if phase == "promote":
                        (root / "new-data").write_text("retain promoted directory")

                    run("restart")
                    self.assertEqual(json.loads(request.read_text())["phase"], "promoted")
                    self.assertEqual(list(support.glob("AlpineRootfs.backup-*")), [backup])
                    self.assertFalse((root / "user-data").exists())
                    self.assertEqual((root / "data/bin/busybox").read_bytes(), files["data/bin/busybox"])
                    if phase == "promote":
                        self.assertEqual((root / "new-data").read_text(), "retain promoted directory")
                    run("confirm")
                    self.assertFalse(request.exists())
                    self.assertTrue((backup / "user-data").exists())
