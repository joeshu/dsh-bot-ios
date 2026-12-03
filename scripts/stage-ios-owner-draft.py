#!/usr/bin/env python3
"""Attach an exact CI-verified IPA to a non-public GitHub Release draft."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess


def stage(directory: Path, repo: str, sha: str, run: str) -> str:
    if repo != "joeshu/dsh-bot-ios" or not re.fullmatch(r"[0-9a-f]{40}", sha) or not re.fullmatch(r"[1-9][0-9]*", run):
        raise ValueError("unexpected repository or missing exact CI identity")
    proof_file = directory / "candidate-verification.json"
    proof = json.loads(proof_file.read_text(encoding="utf-8"))
    if (proof.get("repository"), proof.get("commit"), proof.get("run"), proof.get("automatedGate")) != (
        repo, sha, run, "passed"
    ):
        raise ValueError("candidate does not match the completed native verification for this run")
    entry = proof["ipa"]
    version = entry.get("version", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or entry.get("bundleIdentifier") != "io.github.dsbot.ios.standalone":
        raise ValueError("unexpected app version or identifier")
    name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"
    if entry.get("file") != name:
        raise ValueError("unexpected unsigned IPA filename")
    path = directory / name
    if not path.is_file() or path.is_symlink() or path.stat().st_size != entry.get("bytes"):
        raise ValueError("missing verified IPA or incorrect size")
    with path.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    if digest != entry.get("unsignedSha256"):
        raise ValueError("candidate digest mismatch")
    tag = f"v{version}-owner-preview-{run}"
    # This operation creates a draft only. It never edits an existing release.
    url = subprocess.check_output([
        "gh", "release", "create", tag, "--repo", repo, "--target", sha,
        "--draft", "--prerelease", "--title", f"DS Bot iOS {version} — owner verification",
        "--notes", (
            "Maintainer-only unsigned candidate. Re-sign on your own device before installing. "
            "Do not publish this draft while bundled iSH/Alpine redistribution is under review. "
            "Simulator checks passed; physical-device acceptance has not been recorded."
        ), str(path), str(proof_file),
    ], text=True).strip()
    state = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "--repo", repo, "--json", "isDraft,isPrerelease,assets,url",
    ], text=True))
    artifacts = {a["name"] for a in state.get("assets", [])}
    if not state.get("isDraft") or not state.get("isPrerelease") or not {name, proof_file.name}.issubset(artifacts):
        raise ValueError("expected an unpublished pre-release draft with both verified assets")
    return state.get("url") or url


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        print(stage(args.directory, os.environ.get("GITHUB_REPOSITORY", ""), os.environ.get("GITHUB_SHA", ""),
                    os.environ.get("GITHUB_RUN_ID", "")))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Draft not verified: {error}\n")
