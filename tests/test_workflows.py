"""Structural checks on the GitHub Actions workflows (safety rules from the design)."""

import pathlib
import re
import shutil
import subprocess

import pytest
import yaml

WF = pathlib.Path(__file__).resolve().parents[1] / ".github" / "workflows"


def load(name):
    with open(WF / name, encoding="utf-8") as f:
        data = yaml.safe_load(f)
    # PyYAML reads the key "on" as True.
    data["on"] = data.pop(True, data.get("on"))
    return data


def all_workflows():
    return sorted(p.name for p in WF.glob("*.yml"))


@pytest.mark.parametrize("caller,env,prefix", [
    ("deploy-lab-nonprod.yml", "lab-nonprod", "LAB_NONPROD"),
    ("deploy-lab-prod.yml", "lab-prod", "LAB_PROD"),
])
def test_callers_run_only_by_hand_one_at_a_time(caller, env, prefix):
    wf = load(caller)
    assert set(wf["on"]) == {"workflow_dispatch"}
    assert wf["concurrency"] == {"group": f"deploy-{env}", "cancel-in-progress": False}
    job = wf["jobs"]["deploy"]
    assert job["uses"] == "./.github/workflows/canary-deploy.yml"
    assert job["with"]["environment"] == env
    assert job["with"]["var_prefix"] == prefix


def test_no_pull_request_workflow_can_get_aws_credentials():
    for name in all_workflows():
        wf = load(name)
        triggers = set(wf["on"]) if isinstance(wf["on"], (dict, list)) else {wf["on"]}
        perms = [wf.get("permissions") or {}] + [j.get("permissions") or {} for j in wf["jobs"].values()]
        wants_oidc = any(p.get("id-token") == "write" for p in perms if isinstance(p, dict))
        if "pull_request" in triggers or "pull_request_target" in triggers:
            assert not wants_oidc, f"{name} runs on pull requests and asks for AWS credentials"


def test_reusable_workflow_approval_environments():
    jobs = load("canary-deploy.yml")["jobs"]
    assert jobs["first-shift"]["environment"] == "${{ inputs.environment }}-dark-review"
    assert jobs["full-rollout"]["environment"] == "${{ inputs.environment }}-full-rollout"
    assert "environment" not in jobs["start"]
    assert "environment" not in jobs["rollback-on-rejection"]


def test_rejection_at_either_approval_rolls_back():
    cond = load("canary-deploy.yml")["jobs"]["rollback-on-rejection"]["if"]
    assert "always()" in cond


def test_full_rollout_only_after_a_second_pause():
    job = load("canary-deploy.yml")["jobs"]["full-rollout"]
    assert job["if"] == "needs.first-shift.outputs.hook != ''"


def test_every_release_names_the_deployment():
    for name in all_workflows():
        text = (WF / name).read_text(encoding="utf-8")
        for line in re.findall(r"ecs_gate\.py release[^\n]*", text):
            assert "--deployment" in line, f"{name}: {line}"


@pytest.mark.skipif(shutil.which("actionlint") is None, reason="actionlint not installed")
def test_actionlint_is_clean():
    out = subprocess.run(["actionlint"], cwd=WF.parents[1], capture_output=True, encoding="utf-8")
    assert out.returncode == 0, out.stdout + out.stderr


def test_cancelled_approval_also_rolls_back():
    cond = load("canary-deploy.yml")["jobs"]["rollback-on-rejection"]["if"]
    assert "contains(fromJSON('[\"failure\",\"cancelled\"]'), needs.first-shift.result)" in cond
    assert "contains(fromJSON('[\"failure\",\"cancelled\"]'), needs.full-rollout.result)" in cond


def test_inputs_never_reach_a_shell_directly():
    # Inputs go through env: so a crafted value cannot run as shell code.
    for name in all_workflows():
        wf = load(name)
        for job in wf["jobs"].values():
            for step in job.get("steps", []):
                assert "${{ inputs." not in step.get("run", ""), f"{name}: inputs used inside run"


def test_reusable_workflow_runs_the_platform_scripts_even_when_called_from_another_repo():
    wf = load("canary-deploy.yml")
    inputs = wf["on"]["workflow_call"]["inputs"]
    assert inputs["platform_repository"]["default"] == ""
    assert inputs["platform_ref"]["default"] == "main"
    for name, job in wf["jobs"].items():
        checkouts = [s for s in job["steps"] if str(s.get("uses", "")).startswith("actions/checkout")]
        assert len(checkouts) == 1, name
        w = checkouts[0]["with"]
        assert w["repository"] == "${{ inputs.platform_repository || github.repository }}", name
        assert w["path"] == "platform", name
        for step in job["steps"]:
            run = step.get("run", "")
            assert "python3 scripts/" not in run, f"{name}: scripts must be read from platform/"
