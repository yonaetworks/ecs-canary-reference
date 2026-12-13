#!/usr/bin/env python3
"""Wait for and release ECS deployment pauses (PAUSE lifecycle hooks).

Commands:
  latest   --cluster C --service S [--after ARN] [--timeout SECONDS]
      Print the ARN of the newest service deployment. With --after, wait
      (up to --timeout, default 120) for a deployment newer than ARN.
  wait     --deployment ARN [--released ID ...] [--timeout SECONDS]
      Poll until the deployment pauses, succeeds or fails. Prints a JSON line
      {"state": "paused"|"done"|"failed", "detail": ...}. Exit code 0 for
      paused/done, 1 for failed, 2 for timeout.
  release  --deployment ARN --hook ID --action CONTINUE|ROLLBACK
      Release a pause.

Any failed AWS CLI call prints its error and exits 4.

Only the AWS CLI is needed (no SDK); every call goes through subprocess
without a shell.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time

# Only final states: ROLLBACK_REQUESTED, ROLLBACK_IN_PROGRESS and
# STOP_REQUESTED keep waiting so the caller sees how the rollback ended.
FAILED_STATUSES = {
    "ROLLBACK_SUCCESSFUL",
    "ROLLBACK_FAILED",
    "STOPPED",
}
TRANSITIONAL_STATUSES = {"ROLLBACK_REQUESTED", "ROLLBACK_IN_PROGRESS", "STOP_REQUESTED"}


def newest_deployment_arn(list_response: dict, exclude: str | None = None) -> str | None:
    """Newest deployment; with exclude, only one created after that deployment."""
    deployments = list_response.get("serviceDeployments", [])
    if exclude:
        previous = [d.get("createdAt", "") for d in deployments if d.get("serviceDeploymentArn") == exclude]
        floor = max(previous) if previous else ""
        deployments = [
            d for d in deployments
            if d.get("serviceDeploymentArn") != exclude and str(d.get("createdAt", "")) > str(floor)
        ]
    if not deployments:
        return None
    newest = max(deployments, key=lambda d: d.get("createdAt", ""))
    return newest["serviceDeploymentArn"]


def evaluate(deployment: dict, released: set[str] | None = None) -> tuple[str, str | None]:
    released = released or set()
    status = deployment.get("status", "")
    if status == "SUCCESSFUL":
        return ("done", status)
    if status in FAILED_STATUSES:
        return ("failed", status)
    if status in TRANSITIONAL_STATUSES:
        return ("running", None)
    for hook in deployment.get("lifecycleHookDetails", []):
        if (
            hook.get("targetType") == "PAUSE"
            and hook.get("status") == "AWAITING_ACTION"
            and hook.get("hookId") not in released
        ):
            return ("paused", hook["hookId"])
    return ("running", None)


def aws(*args: str) -> dict:
    out = subprocess.run(
        ["aws", *args, "--output", "json"],
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
    ).stdout
    return json.loads(out) if out.strip() else {}


def cmd_latest(a: argparse.Namespace) -> int:
    # With --after, keep asking until a deployment other than that one shows
    # up: right after update-service the new deployment may not be listed yet.
    deadline = time.monotonic() + a.timeout
    while True:
        resp = aws("ecs", "list-service-deployments", "--cluster", a.cluster, "--service", a.service)
        arn = newest_deployment_arn(resp, exclude=a.after)
        if arn or not a.after or time.monotonic() >= deadline:
            break
        time.sleep(a.interval)
    if not arn:
        print("no deployment found", file=sys.stderr)
        return 1
    print(arn)
    return 0


def cmd_wait(a: argparse.Namespace) -> int:
    deadline = time.monotonic() + a.timeout
    released = set(a.released or [])
    while time.monotonic() < deadline:
        resp = aws("ecs", "describe-service-deployments", "--service-deployment-arns", a.deployment)
        deployments = resp.get("serviceDeployments", [])
        if deployments:
            d = deployments[0]
            state, detail = evaluate(d, released)
            print(
                f"status={d.get('status')} stage={d.get('lifecycleStage')} -> {state}",
                file=sys.stderr,
            )
            if state != "running":
                print(json.dumps({"state": state, "detail": detail}))
                return 1 if state == "failed" else 0
        time.sleep(a.interval)
    print(json.dumps({"state": "timeout", "detail": None}))
    return 2


def cmd_release(a: argparse.Namespace) -> int:
    resp = aws(
        "ecs", "continue-service-deployment",
        "--service-deployment-arn", a.deployment,
        "--hook-id", a.hook,
        "--action", a.action,
    )
    print(json.dumps(resp))
    return 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="command", required=True)

    latest = sub.add_parser("latest")
    latest.add_argument("--cluster", required=True)
    latest.add_argument("--service", required=True)
    latest.add_argument("--after", help="ARN of the previous deployment; wait for a newer one")
    latest.add_argument("--timeout", type=int, default=120)
    latest.add_argument("--interval", type=int, default=5)
    latest.set_defaults(func=cmd_latest)

    wait = sub.add_parser("wait")
    wait.add_argument("--deployment", required=True)
    wait.add_argument("--released", nargs="*")
    wait.add_argument("--timeout", type=int, default=1800)
    wait.add_argument("--interval", type=int, default=15)
    wait.set_defaults(func=cmd_wait)

    release = sub.add_parser("release")
    release.add_argument("--deployment", required=True)
    release.add_argument("--hook", required=True)
    release.add_argument("--action", choices=["CONTINUE", "ROLLBACK"], required=True)
    release.set_defaults(func=cmd_release)

    a = p.parse_args(argv)
    try:
        return a.func(a)
    except subprocess.CalledProcessError as e:
        print(f"aws call failed (exit {e.returncode}): {(e.stderr or '').strip()}", file=sys.stderr)
        return 4


if __name__ == "__main__":
    sys.exit(main())
