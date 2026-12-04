#!/usr/bin/env python3
"""Publish a CI-verified unsigned iOS prerelease and verify its GitHub assets."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile


REPOSITORY = "joeshu/dsh-bot-ios"
ALPINE_PACKAGE_SOURCE_SHA256 = "06387f5a983ea4504d19630dcf53a40adc362237a4024151c9484073d62842cb"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_assets(directory: Path, repo: str, commit: str, run: str) -> tuple[str, list[Path]]:
    if repo != REPOSITORY or not re.fullmatch(r"[0-9a-f]{40}", commit or "") or not re.fullmatch(r"[1-9][0-9]*", run or ""):
        raise ValueError("unexpected repository or missing exact CI identity")
    proof_path = directory / "candidate-verification.json"
    proof = json.loads(proof_path.read_text(encoding="utf-8"))
    if (proof.get("repository"), proof.get("commit"), proof.get("run"), proof.get("automatedGate")) != (
        repo, commit, run, "passed",
    ):
        raise ValueError("candidate proof does not match this completed main-branch run")
    version = proof.get("ipa", {}).get("version", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("invalid candidate version")
    ipa_name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"
    ipa_path = directory / ipa_name
    if proof.get("ipa", {}).get("file") != ipa_name or not ipa_path.is_file() or ipa_path.is_symlink():
        raise ValueError("missing expected unsigned IPA")
    if (proof.get("ipa", {}).get("bundleIdentifier") != "io.github.dsbot.ios.standalone"
            or proof["ipa"].get("bytes") != ipa_path.stat().st_size
            or proof["ipa"].get("unsignedSha256") != sha256(ipa_path)):
        raise ValueError("unsigned IPA does not match the completed verification proof")
    report = json.loads((directory / "ipa-report.json").read_text(encoding="utf-8"))
    if (report.get("commit"), report.get("file"), report.get("sha256"), report.get("size"),
            report.get("bundleIdentifier"), report.get("version"), report.get("build")) != (
        commit, ipa_name, proof["ipa"]["unsignedSha256"], proof["ipa"]["bytes"],
        "io.github.dsbot.ios.standalone", version, proof["ipa"].get("build"),
    ):
        raise ValueError("IPA report does not match the candidate proof")
    source = json.loads((directory / "source.json").read_text(encoding="utf-8"))
    try:
        source_version = source["apps"][0]["versions"][0]
    except (KeyError, IndexError, TypeError) as error:
        raise ValueError("source.json is missing its app download record") from error
    expected_url = f"https://github.com/{repo}/releases/download/v{version}-unsigned-{run}/{ipa_name}"
    if (source_version.get("version"), source_version.get("sha256"), source_version.get("size"),
            source_version.get("downloadURL")) != (
        version, proof["ipa"]["unsignedSha256"], proof["ipa"]["bytes"], expected_url,
    ):
        raise ValueError("source.json does not point at this exact release asset")

    sums_path = directory / "SHA256SUMS.txt"
    checksum_entries: dict[str, str] = {}
    for line in sums_path.read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  ([A-Za-z0-9_.+-]+)", line)
        if not match or match.group(2) in checksum_entries:
            raise ValueError("invalid or duplicated SHA256SUMS entry")
        checksum_entries[match.group(2)] = match.group(1)
    required_names = {
        ipa_name, "ipa-report.json", "source.json", "candidate-verification.json",
        f"DS-Bot-v{version}-iSH-source.tar", f"DS-Bot-v{version}-Alpine-source.tar.gz",
        f"DS-Bot-v{version}-Alpine-minirootfs.tar.gz",
        f"DS-Bot-v{version}-Alpine-minirootfs-manifest.json", "DS-Bot-GPL-3.0.txt",
        f"DS-Bot-v{version}-SOURCE-NOTICES.md",
    }
    if not required_names.issubset(checksum_entries):
        raise ValueError("release is missing source, license, or verification assets")
    assets: list[Path] = []
    for name, expected_hash in checksum_entries.items():
        path = directory / name
        if not path.is_file() or path.is_symlink() or sha256(path) != expected_hash:
            raise ValueError(f"release asset is absent or fails SHA-256: {name}")
        assets.append(path)
    if set(checksum_entries) != {path.name for path in assets}:
        raise ValueError("checksum entries do not exactly match release assets")
    alpine_manifest_path = directory / f"DS-Bot-v{version}-Alpine-minirootfs-manifest.json"
    alpine_manifest = json.loads(alpine_manifest_path.read_text(encoding="utf-8"))
    alpine_asset = directory / f"DS-Bot-v{version}-Alpine-minirootfs.tar.gz"
    alpine_record = alpine_manifest.get("file", {})
    if (alpine_record.get("sha256") != sha256(alpine_asset)
            or alpine_record.get("bytes") != alpine_asset.stat().st_size
            or alpine_manifest.get("version") != report.get("guestRuntime", {}).get("distributionVersion")
            or alpine_record.get("path") != f"alpine-minirootfs-{alpine_manifest.get('version')}-aarch64.tar.gz"
            or alpine_manifest.get("distribution") != "Alpine Linux"
            or alpine_manifest.get("architecture") != "aarch64"
            or alpine_manifest.get("upstream", {}).get("sha256") != alpine_record.get("sha256")):
        raise ValueError("Alpine source asset does not match the IPA guest runtime")
    alpine_package_sources = directory / f"DS-Bot-v{version}-Alpine-source.tar.gz"
    if sha256(alpine_package_sources) != ALPINE_PACKAGE_SOURCE_SHA256:
        raise ValueError("Alpine package source archive differs from its published hash pin")
    ish_archive = directory / f"DS-Bot-v{version}-iSH-source.tar"
    source_root = f"DS-Bot-v{version}-iSH-source"
    with tarfile.open(ish_archive, "r:") as source_tar:
        expected_members = {
            f"{source_root}/rootfs/rootfs-manifest.json",
            f"{source_root}/rootfs/base-packages.json",
            f"{source_root}/rootfs/THIRD-PARTY-NOTICES.txt",
            f"{source_root}/runtime-manifest.json",
        }
        names = {member.name for member in source_tar.getmembers()}
        if not expected_members.issubset(names):
            raise ValueError("iSH source archive is missing a required manifest or notice")
        rootfs_stream = source_tar.extractfile(f"{source_root}/rootfs/rootfs-manifest.json")
        packages_stream = source_tar.extractfile(f"{source_root}/rootfs/base-packages.json")
        if rootfs_stream is None or packages_stream is None:
            raise ValueError("iSH source archive has unreadable package provenance")
        rootfs_manifest = json.load(rootfs_stream)
        packages = json.load(packages_stream)
    with tarfile.open(alpine_package_sources, "r:gz") as package_tar:
        base_packages_member = next(
            (member for member in package_tar.getmembers() if member.name.lstrip("./") == "base-packages.json"),
            None,
        )
        package_stream = package_tar.extractfile(base_packages_member) if base_packages_member else None
        if package_stream is None:
            raise ValueError("Alpine package source archive has no installed package inventory")
        source_packages = json.load(package_stream)
    source_package_set = {
        tuple(package.get(key, "") for key in ("P", "V", "A", "o", "c", "L"))
        for package in source_packages
    }
    installed_package_set = {
        tuple(package.get(key, "") for key in ("P", "V", "A", "o", "c", "L"))
        for package in packages
    }
    if source_package_set != installed_package_set:
        raise ValueError("Alpine source package inventory does not match the IPA guest")
    image = rootfs_manifest.get("image", {})
    if (image.get("sha256") != report.get("guestRuntime", {}).get("rootfsSha256")
            or rootfs_manifest.get("distributionVersion") != alpine_manifest.get("version")
            or rootfs_manifest.get("source", {}).get("sha256") != alpine_record.get("sha256")
            or image.get("basePackageCount") != len(packages)):
        raise ValueError("iSH source archive does not correspond to the IPA guest rootfs")
    assets.append(sums_path)
    return version, assets


def publish(directory: Path, repo: str, commit: str, run: str) -> str:
    version, assets = verify_assets(directory, repo, commit, run)
    tag = f"v{version}-unsigned-{run}"
    notes = (
        "Unsigned DS Bot iOS preview build. The native build, packaging checks, runtime smoke tests, "
        "and iOS Simulator suite passed for this exact source commit. Physical iPhone acceptance "
        "was not run. Re-sign with your own Apple development identity before installing. "
        f"Source commit: https://github.com/{repo}/tree/{commit}. "
        f"Build evidence: https://github.com/{repo}/actions/runs/{run}. "
        "Pinned iSH and Alpine sources, licenses, provenance, and SHA-256 materials are attached."
    )
    subprocess.check_output([
        "gh", "release", "create", tag, "--repo", repo, "--target", commit,
        "--draft", "--prerelease", "--title", f"DS Bot iOS v{version} · unsigned preview",
        "--notes", notes, *(str(path) for path in assets),
    ], text=True)
    state = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "--repo", repo,
        "--json", "isDraft,isPrerelease,assets,url,tagName,targetCommitish",
    ], text=True))
    uploaded = {asset["name"] for asset in state.get("assets", [])}
    expected = {path.name for path in assets}
    if not state.get("isDraft") or not state.get("isPrerelease") or state.get("tagName") != tag:
        raise ValueError("GitHub release draft identity does not match the verified candidate")
    if uploaded != expected:
        raise ValueError("GitHub release draft assets do not exactly match the verified asset set")
    if state.get("targetCommitish") != commit:
        raise ValueError("GitHub release points at an unexpected commit")
    subprocess.check_output([
        "gh", "release", "edit", tag, "--repo", repo, "--draft=false", "--prerelease",
        "--target", commit,
    ], text=True)
    state = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "--repo", repo,
        "--json", "isDraft,isPrerelease,assets,url,tagName,targetCommitish",
    ], text=True))
    uploaded = {asset["name"] for asset in state.get("assets", [])}
    if state.get("isDraft") or not state.get("isPrerelease") or state.get("tagName") != tag:
        raise ValueError("GitHub did not publish the release as a public prerelease")
    if uploaded != expected or state.get("targetCommitish") != commit:
        raise ValueError("published prerelease assets or source commit do not match the verified draft")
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
