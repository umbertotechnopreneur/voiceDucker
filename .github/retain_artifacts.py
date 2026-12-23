# VBWR B
# Project: VibeWare projects
# Creator: Umberto Giacobbi | https://umbertogiacobbi.biz
# Created with AI: OpenAI Codex; manual artifact retention
# Copyright (c) 2026 Umberto Giacobbi | License: MIT (see LICENSE)
# VBWR E
"""Keep artifacts of the newest successful artifact-producing run per workflow."""

import json
import os
import subprocess

REPOSITORY = os.environ["GITHUB_REPOSITORY"]
CURRENT_RUN = int(os.environ["GITHUB_RUN_ID"])
SOURCE_RUN = int(os.environ.get("RETENTION_SOURCE_RUN", "0"))
APPLY = os.environ.get("RETENTION_APPLY", "false").lower() == "true"
ROOT = f"repos/{REPOSITORY}"


def api(path, *, paginate=False, delete=False):
    """Call the GitHub API and fail closed on any error."""
    command = ["gh", "api"]
    if paginate:
        command += ["--paginate", "--slurp"]
    if delete:
        command += ["--method", "DELETE"]
    result = subprocess.run(command + [path], check=True, capture_output=True, text=True)
    return json.loads(result.stdout) if result.stdout.strip() else None


def other_runs_active():
    """Protect artifacts whenever another workflow run might be using them."""
    for status in ("queued", "in_progress", "waiting", "requested", "pending"):
        pages = api(f"{ROOT}/actions/runs?status={status}&per_page=100", paginate=True)
        if any(run["id"] != CURRENT_RUN for page in pages for run in page["workflow_runs"]):
            return True
    return False


def main():
    """Remove only older runs when a later successful producer is available."""
    if other_runs_active():
        print("Another workflow run is active; leaving artifacts unchanged.")
        return

    pages = api(f"{ROOT}/actions/artifacts?per_page=100", paginate=True)
    artifacts = [artifact for page in pages for artifact in page["artifacts"] if not artifact["expired"]]
    if SOURCE_RUN and not any(a["workflow_run"]["id"] == SOURCE_RUN for a in artifacts):
        print("The current successful job produced no available artifacts; leaving artifacts unchanged.")
        return

    runs = {}
    for artifact in artifacts:
        run_id = artifact["workflow_run"]["id"]
        if run_id not in runs:
            runs[run_id] = api(f"{ROOT}/actions/runs/{run_id}")

    source_workflow = runs[SOURCE_RUN]["workflow_id"] if SOURCE_RUN else None
    latest = {}
    for run_id, run in runs.items():
        if source_workflow and run["workflow_id"] != source_workflow:
            continue
        succeeded = run["status"] == "completed" and run["conclusion"] == "success"
        if succeeded or run_id == SOURCE_RUN:
            key = (run["run_number"], run_id)
            if key > latest.get(run["workflow_id"], (0, 0)):
                latest[run["workflow_id"]] = key

    for artifact in artifacts:
        run = runs[artifact["workflow_run"]["id"]]
        workflow_id = run["workflow_id"]
        if workflow_id not in latest or (source_workflow and workflow_id != source_workflow):
            continue
        if run["status"] != "completed" or run["run_number"] >= latest[workflow_id][0]:
            continue
        artifact_id = artifact["id"]
        print(f"{'Deleting' if APPLY else 'Would delete'} older artifact {artifact_id} ({artifact['name']})")
        if APPLY:
            if other_runs_active():
                print("Another run became active; stopping before deletion.")
                return
            # Refuse deletion if the newer producer no longer has any available artifacts.
            newer_id = latest[workflow_id][1]
            newer = api(f"{ROOT}/actions/runs/{newer_id}/artifacts?per_page=100", paginate=True)
            if not any(not item["expired"] for page in newer for item in page["artifacts"]):
                raise RuntimeError("The newer run has no available artifacts; refusing deletion")
            api(f"{ROOT}/actions/artifacts/{artifact_id}", delete=True)


if __name__ == "__main__":
    main()
