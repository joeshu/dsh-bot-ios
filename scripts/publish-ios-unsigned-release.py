#!/usr/bin/env python3
"""Publish a CI-verified unsigned iOS prerelease with only its IPA attached."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess


REPOSITORY = "joeshu/dsh-bot-ios"
BUNDLE_IDENTIFIER = "io.github.dsbot.ios.standalone"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def regular_file(path: Path) -> Path:
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"expected a regular file: {path.name}")
    return path


def verify_candidate(directory: Path, repo: str, commit: str, run: str) -> tuple[str, Path]:
    if (repo != REPOSITORY or not re.fullmatch(r"[0-9a-f]{40}", commit or "")
            or not re.fullmatch(r"[1-9][0-9]*", run or "")):
        raise ValueError("unexpected repository or missing exact CI identity")

    proof_path = regular_file(directory / "candidate-verification.json")
    report_path = regular_file(directory / "ipa-report.json")
    proof = json.loads(proof_path.read_text(encoding="utf-8"))
    report = json.loads(report_path.read_text(encoding="utf-8"))
    if not isinstance(proof, dict) or not isinstance(report, dict):
        raise ValueError("candidate evidence must contain JSON objects")
    if (proof.get("repository"), proof.get("commit"), proof.get("run"), proof.get("automatedGate")) != (
        repo, commit, run, "passed",
    ):
        raise ValueError("candidate proof does not match this completed main-branch run")

    ipa_info = proof.get("ipa")
    if not isinstance(ipa_info, dict):
        raise ValueError("candidate proof is missing IPA evidence")
    version = ipa_info.get("version", "")
    build = str(ipa_info.get("build", ""))
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("invalid candidate version")
    if not re.fullmatch(r"[0-9]+", build):
        raise ValueError("invalid candidate build number")

    ipa_name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"
    ipas = list(directory.glob("*.ipa"))
    if len(ipas) != 1 or ipas[0].name != ipa_name:
        raise ValueError("candidate directory must contain exactly the expected unsigned IPA")
    ipa_path = regular_file(ipas[0])
    digest = sha256(ipa_path)
    size = ipa_path.stat().st_size
    if (ipa_info.get("file"), ipa_info.get("bundleIdentifier"), ipa_info.get("bytes"),
            ipa_info.get("unsignedSha256")) != (ipa_name, BUNDLE_IDENTIFIER, size, digest):
        raise ValueError("unsigned IPA does not match the completed verification proof")
    if (report.get("commit"), report.get("file"), report.get("sha256"), report.get("size"),
            report.get("bundleIdentifier"), report.get("version"), str(report.get("build", ""))) != (
        commit, ipa_name, digest, size, BUNDLE_IDENTIFIER, version, build,
    ):
        raise ValueError("IPA report does not match the candidate proof")
    return version, ipa_path


def publish(directory: Path, repo: str, commit: str, run: str) -> str:
    version, ipa_path = verify_candidate(directory, repo, commit, run)
    tag = f"v{version}-unsigned-{run}"
    notes = (
        "Unsigned DS Bot iOS preview build. The native build, packaging checks, runtime smoke tests, "
        "and required PR iOS Simulator suite passed for this exact source tree. Only the IPA is attached. "
        "Physical iPhone acceptance was not run. Re-sign with your own Apple development identity before installing. "
        f"Source commit: https://github.com/{repo}/tree/{commit}. "
        f"Build evidence: https://github.com/{repo}/actions/runs/{run}."
    )
    subprocess.check_output([
        "gh", "release", "create", tag, "--repo", repo, "--target", commit,
        "--draft", "--prerelease", "--title", f"DS Bot iOS v{version} · unsigned preview",
        "--notes", notes, str(ipa_path),
    ], text=True)
    state = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "--repo", repo,
        "--json", "isDraft,isPrerelease,assets,url,tagName,targetCommitish",
    ], text=True))
    uploaded = {asset["name"] for asset in state.get("assets", [])}
    expected = {ipa_path.name}
    if (not state.get("isDraft") or not state.get("isPrerelease") or state.get("tagName") != tag
            or uploaded != expected or state.get("targetCommitish") != commit):
        raise ValueError("GitHub release draft does not contain only the verified IPA for this commit")

    subprocess.check_output([
        "gh", "release", "edit", tag, "--repo", repo, "--draft=false", "--prerelease",
        "--target", commit,
    ], text=True)
    state = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "--repo", repo,
        "--json", "isDraft,isPrerelease,assets,url,tagName,targetCommitish",
    ], text=True))
    uploaded = {asset["name"] for asset in state.get("assets", [])}
    if (state.get("isDraft") or not state.get("isPrerelease") or state.get("tagName") != tag
            or uploaded != expected or state.get("targetCommitish") != commit):
        raise ValueError("published prerelease does not contain only the verified IPA for this commit")
    return state.get("url") or f"https://github.com/{repo}/releases/tag/{tag}"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        url = publish(args.directory, os.environ.get("GITHUB_REPOSITORY", ""),
                      os.environ.get("GITHUB_SHA", ""), os.environ.get("GITHUB_RUN_ID", ""))
        print(url)
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Unsigned IPA release failed verification: {error}\n")


if __name__ == "__main__":
    main()
