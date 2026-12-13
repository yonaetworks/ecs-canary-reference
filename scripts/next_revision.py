#!/usr/bin/env python3
"""Register the next task definition revision with a new VERSION value.

Usage:
  next_revision.py --family FAMILY --version VERSION

It describes the latest revision of FAMILY, copies it, sets the VERSION
environment variable of the container named "app", registers the copy and
prints the new task definition ARN. Nothing else in the definition changes.

Only the AWS CLI is needed; every call goes through subprocess without a
shell, with UTF-8 text, so it behaves the same on macOS, Linux and Windows.
"""

from __future__ import annotations

import argparse
import copy
import json
import subprocess
import sys

CONTAINER = "app"
READ_ONLY = (
    "taskDefinitionArn",
    "revision",
    "status",
    "requiresAttributes",
    "compatibilities",
    "registeredAt",
    "registeredBy",
)


def build_next(current: dict, version: str) -> dict:
    """Return a register-task-definition input for the next revision."""
    nxt = copy.deepcopy(current)
    for key in READ_ONLY:
        nxt.pop(key, None)
    apps = [c for c in nxt.get("containerDefinitions", []) if c.get("name") == CONTAINER]
    if not apps:
        raise ValueError(f'no container named "{CONTAINER}" in the task definition')
    env = [e for e in apps[0].get("environment", []) if e.get("name") != "VERSION"]
    env.append({"name": "VERSION", "value": version})
    apps[0]["environment"] = sorted(env, key=lambda e: e["name"])
    return nxt


def aws(*args: str) -> dict:
    out = subprocess.run(
        ["aws", *args, "--output", "json"],
        check=True,
        capture_output=True,
        encoding="utf-8",
    )
    return json.loads(out.stdout)


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--family", required=True)
    p.add_argument("--version", required=True)
    a = p.parse_args(argv)

    try:
        current = aws("ecs", "describe-task-definition", "--task-definition", a.family)["taskDefinition"]
        nxt = build_next(current, a.version)
        registered = aws("ecs", "register-task-definition", "--cli-input-json", json.dumps(nxt))
    except subprocess.CalledProcessError as e:
        print(f"aws call failed (exit {e.returncode}): {(e.stderr or '').strip()}", file=sys.stderr)
        return 4
    print(registered["taskDefinition"]["taskDefinitionArn"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
