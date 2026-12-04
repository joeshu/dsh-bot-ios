#!/usr/bin/env python3
"""Prepare source, license, provenance, and checksum assets for an iOS prerelease."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import tarfile

from arm64_guest_common import MINIROOTFS_ARTIFACT


ALPINE_PACKAGE_SOURCE_PIN = {
    "releaseTag": "v2.6.34-owner-preview-47114039559",
    "filename": "DS-Bot-v2.6.34-Alpine-source.tar.gz",
    "sha256": "06387f5a983ea4504d19630dcf53a40adc362237a4024151c9484073d62842cb",
}


REQUIRED_ISH_FILES = (
    "source",
    "licenses",
    "rootfs/base-packages.json",
    "rootfs/THIRD-PARTY-NOTICES.txt",
    "rootfs/rootfs-manifest.json",
    "runtime-manifest.json",
    "THIRD-PARTY-NOTICES.txt",
    "build-report.md",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def checked_regular_file(path: Path) -> Path:
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"expected a regular file: {path}")
    return path


def add_tree(archive: tarfile.TarFile, source: Path, archive_root: str) -> None:
    for path in sorted(source.rglob("*"), key=lambda item: item.relative_to(source).as_posix()):
        if path.is_symlink():
            raise ValueError(f"source bundle contains a symlink: {path}")
        if not path.is_file() and not path.is_dir():
            raise ValueError(f"unsupported source bundle entry: {path}")
        relative = PurePosixPath(archive_root) / path.relative_to(source).as_posix()
        info = archive.gettarinfo(str(path), arcname=relative.as_posix())
        info.uid = info.gid = 0
        info.uname = info.gname = ""
        info.mtime = 0
        if path.is_file():
            with path.open("rb") as stream:
                archive.addfile(info, stream)
        else:
            archive.addfile(info)


def write_ish_source_archive(ish_dir: Path, destination: Path, version: str) -> None:
    for relative in REQUIRED_ISH_FILES:
        path = ish_dir / relative
        if not path.exists() or path.is_symlink():
            raise ValueError(f"missing iSH source or notice material: {path}")
    archive_root = f"DS-Bot-v{version}-iSH-source"
    with tarfile.open(destination, "w", format=tarfile.PAX_FORMAT) as archive:
        for relative in REQUIRED_ISH_FILES:
            path = ish_dir / relative
            if path.is_dir():
                add_tree(archive, path, f"{archive_root}/{relative}")
            else:
                info = archive.gettarinfo(str(path), arcname=f"{archive_root}/{relative}")
                info.uid = info.gid = 0
                info.uname = info.gname = ""
                info.mtime = 0
                with path.open("rb") as stream:
                    archive.addfile(info, stream)


def verify_alpine_package_sources(source_archive: Path, installed_packages_path: Path) -> list[dict]:
    if sha256(source_archive) != ALPINE_PACKAGE_SOURCE_PIN["sha256"]:
        raise ValueError("Alpine source package archive differs from its published hash pin")
    installed_packages = json.loads(installed_packages_path.read_text(encoding="utf-8"))
    with tarfile.open(source_archive, "r:gz") as archive:
        names = {member.name.lstrip("./") for member in archive.getmembers()}

        def read_json(name: str):
            member = next((item for item in archive.getmembers() if item.name.lstrip("./") == name), None)
            stream = archive.extractfile(member) if member else None
            if stream is None:
                raise ValueError(f"Alpine source package archive is missing {name}")
            return json.load(stream)

        archived_packages = read_json("base-packages.json")
        recipes = read_json("aports-recipes.json")
        verified_inputs = read_json("verified-inputs.json")
        archived_subset = [
            tuple(package.get(key, "") for key in ("P", "V", "A", "o", "c", "L"))
            for package in archived_packages
        ]
        installed_subset = [
            tuple(package.get(key, "") for key in ("P", "V", "A", "o", "c", "L"))
            for package in installed_packages
        ]
        if archived_subset != installed_subset:
            raise ValueError("Alpine source archive package inventory differs from the linked guest rootfs")
        recipe_by_origin = {record[0]: record[1:] for record in recipes}
        for origin in sorted({package.get("o", package.get("P", "")) for package in installed_packages}):
            record = recipe_by_origin.get(origin)
            if record is None:
                raise ValueError(f"Alpine source package archive lacks the {origin} build recipe")
            recipe_url, variables = record
            path = f"{origin}/APKBUILD"
            if f"{path}" not in names and f"./{path}" not in names:
                raise ValueError(f"Alpine source package archive is missing {path}")
            for package in (item for item in installed_packages if item.get("o", item.get("P", "")) == origin):
                commit = package.get("c", "")
                if f"/{commit}/main/{origin}/APKBUILD" not in recipe_url:
                    raise ValueError(f"Alpine recipe pin does not match package source commit for {origin}")
                expected_variables = (f"pkgver={package['V'].rsplit('-r', 1)[0]}", f"pkgrel={package['V'].rsplit('-r', 1)[1]}")
                if not all(value in variables for value in expected_variables):
                    raise ValueError(f"Alpine recipe version does not match installed package {package['P']}")
        for entry in verified_inputs:
            if len(entry) != 3 or entry[2] != "verified" or f"{entry[0]}/{entry[1]}" not in names:
                raise ValueError("Alpine source archive has an unverified or missing source input")
    return installed_packages


def package_release(
    candidate_dir: Path, ish_dir: Path, alpine_dir: Path, alpine_package_source: Path, repo_dir: Path,
    repo: str, commit: str, run: str,
) -> list[Path]:
    proof_path = checked_regular_file(candidate_dir / "candidate-verification.json")
    proof = json.loads(proof_path.read_text(encoding="utf-8"))
    if (repo != "joeshu/dsh-bot-ios" or not re.fullmatch(r"[0-9a-f]{40}", commit or "")
            or not re.fullmatch(r"[1-9][0-9]*", run or "")
            or (proof.get("repository"), proof.get("commit"), proof.get("run"), proof.get("automatedGate"))
            != (repo, commit, run, "passed")):
        raise ValueError("candidate is not a verified build from the public DS Bot iOS repository")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", proof.get("ipa", {}).get("version", "")):
        raise ValueError("candidate has an invalid version")
    version = proof["ipa"]["version"]
    ipa_name = f"DS-Bot-iOS-Standalone-v{version}-unsigned.ipa"
    ipa_path = checked_regular_file(candidate_dir / ipa_name)
    if proof.get("ipa", {}).get("file") != ipa_name:
        raise ValueError("candidate proof names a different IPA")
    if proof["ipa"].get("unsignedSha256") != sha256(ipa_path) or proof["ipa"].get("bytes") != ipa_path.stat().st_size:
        raise ValueError("candidate IPA does not match its proof")
    ipa_report_path = checked_regular_file(candidate_dir / "ipa-report.json")
    ipa_report = json.loads(ipa_report_path.read_text(encoding="utf-8"))
    if (ipa_report.get("commit"), ipa_report.get("file"), ipa_report.get("sha256"), ipa_report.get("size"),
            ipa_report.get("bundleIdentifier"), ipa_report.get("version"), ipa_report.get("build")) != (
        commit, ipa_name, proof["ipa"]["unsignedSha256"], proof["ipa"]["bytes"],
        "io.github.dsbot.ios.standalone", version, proof["ipa"].get("build"),
    ):
        raise ValueError("IPA report does not match the verified candidate")

    source_manifest_path = checked_regular_file(alpine_dir / "source-manifest.json")
    source_manifest = json.loads(source_manifest_path.read_text(encoding="utf-8"))
    alpine_name = MINIROOTFS_ARTIFACT["filename"]
    alpine_path = checked_regular_file(alpine_dir / alpine_name)
    recorded = source_manifest.get("file", {})
    if (recorded.get("path"), recorded.get("sha256"), recorded.get("bytes")) != (
        alpine_name, MINIROOTFS_ARTIFACT["sha256"], alpine_path.stat().st_size,
    ) or sha256(alpine_path) != MINIROOTFS_ARTIFACT["sha256"]:
        raise ValueError("Alpine minirootfs source differs from the locked input")

    source_json_path = checked_regular_file(candidate_dir / "source.json")
    source_json = json.loads(source_json_path.read_text(encoding="utf-8"))
    try:
        source_version = source_json["apps"][0]["versions"][0]
    except (KeyError, IndexError, TypeError) as error:
        raise ValueError("source.json is missing its app download record") from error
    if (source_version.get("version"), source_version.get("sha256"), source_version.get("size")) != (
        version, proof["ipa"]["unsignedSha256"], proof["ipa"]["bytes"],
    ):
        raise ValueError("source.json does not describe this exact IPA")
    tag = f"v{version}-unsigned-{run}"
    source_version["downloadURL"] = f"https://github.com/{repo}/releases/download/{tag}/{ipa_name}"
    source_json_path.write_text(json.dumps(source_json, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    assets: list[Path] = [
        ipa_path,
        ipa_report_path,
        source_json_path,
        proof_path,
    ]
    ish_archive = candidate_dir / f"DS-Bot-v{version}-iSH-source.tar"
    write_ish_source_archive(ish_dir, ish_archive, version)
    with tarfile.open(ish_archive, "r:") as source_tar:
        source_rootfs_path = f"DS-Bot-v{version}-iSH-source/rootfs/rootfs-manifest.json"
        source_rootfs_member = source_tar.getmember(source_rootfs_path)
        source_rootfs_stream = source_tar.extractfile(source_rootfs_member)
        if source_rootfs_stream is None:
            raise ValueError("iSH source archive is missing its rootfs manifest")
        source_rootfs = json.load(source_rootfs_stream)
    if source_rootfs.get("image", {}).get("sha256") != ipa_report.get("guestRuntime", {}).get("rootfsSha256"):
        raise ValueError("iSH source archive does not match the rootfs linked into this IPA")
    if source_rootfs.get("distributionVersion") != source_manifest.get("version"):
        raise ValueError("Alpine source manifest does not match the guest rootfs version")
    verify_alpine_package_sources(alpine_package_source, ish_dir / "rootfs/base-packages.json")
    alpine_archive = candidate_dir / f"DS-Bot-v{version}-Alpine-minirootfs.tar.gz"
    shutil.copyfile(alpine_path, alpine_archive)
    alpine_sources_archive = candidate_dir / f"DS-Bot-v{version}-Alpine-source.tar.gz"
    shutil.copyfile(alpine_package_source, alpine_sources_archive)
    alpine_manifest_asset = candidate_dir / f"DS-Bot-v{version}-Alpine-minirootfs-manifest.json"
    shutil.copyfile(source_manifest_path, alpine_manifest_asset)
    assets.extend((ish_archive, alpine_sources_archive, alpine_archive, alpine_manifest_asset))

    gpl = checked_regular_file(repo_dir / "LICENSE")
    gpl_asset = candidate_dir / "DS-Bot-GPL-3.0.txt"
    shutil.copyfile(gpl, gpl_asset)
    notices = candidate_dir / f"DS-Bot-v{version}-SOURCE-NOTICES.md"
    notices.write_text(
        "\n".join((
            f"# DS Bot iOS v{version} source and license materials",
            "",
            f"- Source commit: `{proof['commit']}`; verified Actions run: `{proof['run']}`.",
            f"- Unsigned IPA: `{ipa_name}`; SHA-256: `{proof['ipa']['unsignedSha256']}`.",
            "- The IPA is unsigned. Automated build and iOS Simulator gates passed; physical iPhone acceptance was not run.",
            "- `DS-Bot-GPL-3.0.txt` contains the repository's GPL-3.0-only license.",
            "- The iSH source archive contains the exact pinned source archives, build script, lock file, integration patch, and iSH license notices used by the build.",
            "- The Alpine source asset contains the matching installed package inventory, verified APKBUILD recipes, patches, upstream source archives, and per-package license materials; its hash is checked against the published pin.",
            f"- The Alpine minirootfs asset is the pinned Alpine {source_manifest.get('version')} aarch64 input used to build the guest rootfs. Its manifest records upstream URL and SHA-256.",
            "- The iSH archive also includes the generated Alpine base package inventory, rootfs manifest, and third-party notices.",
            "- App-bundled third-party notices and licenses remain applicable; see the files included in the IPA and the linked project source at the commit above.",
            "- SHA-256 checksums for all release assets are in `SHA256SUMS.txt`.",
            "",
        )),
        encoding="utf-8",
    )
    assets.extend((gpl_asset, notices))

    sums = candidate_dir / "SHA256SUMS.txt"
    lines = [f"{sha256(path)}  {path.name}" for path in sorted(assets, key=lambda item: item.name)]
    sums.write_text("\n".join(lines) + "\n", encoding="utf-8")
    assets.append(sums)
    return assets


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate-dir", type=Path, required=True)
    parser.add_argument("--ish-dir", type=Path, required=True)
    parser.add_argument("--alpine-source-dir", type=Path, required=True)
    parser.add_argument("--alpine-package-source", type=Path, required=True)
    parser.add_argument("--repo-dir", type=Path, required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--run", required=True)
    args = parser.parse_args()
    try:
        assets = package_release(args.candidate_dir, args.ish_dir, args.alpine_source_dir,
                                 args.alpine_package_source, args.repo_dir,
                                 args.repo, args.commit, args.run)
        print("\n".join(str(path) for path in assets))
    except (OSError, ValueError, KeyError, TypeError, tarfile.TarError) as error:
        parser.exit(1, f"Cannot package unsigned iOS release: {error}\n")


if __name__ == "__main__":
    main()
