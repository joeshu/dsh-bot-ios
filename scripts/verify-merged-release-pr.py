#!/usr/bin/env python3
"""Require successful PR CI for the exact tree published from main."""
from __future__ import annotations

import argparse
import json
import subprocess


REQUIRED_WORKFLOW = "iOS Chat Design Checks"


def github_json(endpoint: str) -> dict | list:
    return json.loads(subprocess.check_output(["gh", "api", endpoint], text=True))


def tree_sha(repo: str, commit: str) -> str:
    result = github_json(f"repos/{repo}/commits/{commit}")
    return result["commit"]["tree"]["sha"]


def verify_merged_pr_ci(repo: str, commit: str) -> str:
    pull_requests = github_json(f"repos/{repo}/commits/{commit}/pulls?per_page=100")
    matching = [
        pr for pr in pull_requests
        if pr.get("base", {}).get("ref") == "main"
        and pr.get("merged_at")
        and pr.get("merge_commit_sha") == commit
    ]
    if len(matching) != 1:
        raise ValueError("release commit must come from exactly one merged PR targeting main")

    pr = matching[0]
    head_sha = pr.get("head", {}).get("sha", "")
    if not head_sha or tree_sha(repo, head_sha) != tree_sha(repo, commit):
        raise ValueError("merged main commit tree differs from its tested PR head")

    runs = github_json(
        f"repos/{repo}/actions/runs?head_sha={head_sha}&event=pull_request&per_page=100"
    )
    successful = [
        run for run in runs.get("workflow_runs", [])
        if run.get("name") == REQUIRED_WORKFLOW
        and run.get("head_sha") == head_sha
        and run.get("event") == "pull_request"
        and run.get("status") == "completed"
        and run.get("conclusion") == "success"
    ]
    if not successful:
        raise ValueError(f"PR head {head_sha} has no successful {REQUIRED_WORKFLOW} run")
    return f"Verified PR #{pr['number']} CI and exact tree {tree_sha(repo, commit)}"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository")
    parser.add_argument("commit")
    args = parser.parse_args()
    try:
        print(verify_merged_pr_ci(args.repository, args.commit))
    except (KeyError, OSError, TypeError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release PR validation failed: {error}\n")


if __name__ == "__main__":
    main()
