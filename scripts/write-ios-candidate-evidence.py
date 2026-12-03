#!/usr/bin/env python3
"""Stamp the exact unsigned IPA after the private native CI gates succeed."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re


def record_candidate(directory: Path, commit: str, repository: str, run: str) -> Path:
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""):
        raise ValueError("missing full source commit")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository or ""):
        raise ValueError("missing source repository")
    if not re.fullmatch(r"[1-9][0-9]*", run or ""):
        raise ValueError("missing CI run ID")

    ipas = sorted(directory.glob("*.ipa"))
    if len(ipas) != 1 or not ipas[0].is_file() or ipas[0].is_symlink():
        raise ValueError("expected exactly one regular unsigned IPA")
    ipa = ipas[0]
    if not ipa.name.endswith("-unsigned.ipa"):
        raise ValueError("unexpected IPA name (not an unsigned candidate)")
    if ipa.stat().st_size == 0:
        raise ValueError("candidate IPA is empty")
    with ipa.open("rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()
    checked = json.loads((directory / "ipa-report.json").read_text(encoding="utf-8"))
    if not isinstance(checked, dict) or (
        checked.get("commit"), checked.get("file"), checked.get("sha256"), checked.get("size")
    ) != (commit, ipa.name, digest, ipa.stat().st_size):
        raise ValueError("IPA differs from the archived verifier report")
    if checked.get("bundleIdentifier") != "io.github.dsbot.ios.standalone":
        raise ValueError("unexpected DS Bot bundle identifier")
    report = {
        "schemaVersion": 1,
        "repository": repository,
        "commit": commit,
        "run": run,
        "ipa": {
            "file": ipa.name, "unsignedSha256": digest, "bytes": ipa.stat().st_size,
            "bundleIdentifier": checked["bundleIdentifier"], "version": checked.get("version"),
            "build": checked.get("build"), "minimumIOS": checked.get("minOSVersion"),
        },
        "automatedGate": "passed",
        "physicalIPhone": "not_run",
    }
    destination = directory / "candidate-verification.json"
    with destination.open("x", encoding="utf-8") as file:
        json.dump(report, file, ensure_ascii=False, indent=2)
        file.write("\n")
    return destination


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        print(record_candidate(args.directory, os.environ.get("GITHUB_SHA", ""),
                               os.environ.get("GITHUB_REPOSITORY", ""), os.environ.get("GITHUB_RUN_ID", "")))
    except (OSError, ValueError) as error:
        parser.exit(1, f"Cannot stamp verified iOS candidate: {error}\n")


if __name__ == "__main__":
    main()
