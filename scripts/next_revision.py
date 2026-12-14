#!/usr/bin/env python3
"""Register the next task definition revision with a new VERSION value.

Usage:
  next_revision.py --family FAMILY --version VERSION [--image IMAGE] [--env KEY=VALUE ...]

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


def build_next(
    current: dict, version: str, image: str | None = None, env: dict[str, str] | None = None
) -> dict:
    """Return a register-task-definition input for the next revision.

    VERSION is always set to `version`; `env` adds or replaces other values;
    `image` replaces the image only when given; a different image also drops
    the command override, since the new image brings its own entrypoint.
    """
    nxt = copy.deepcopy(current)
    for key in READ_ONLY:
        nxt.pop(key, None)
    apps = [c for c in nxt.get("containerDefinitions", []) if c.get("name") == CONTAINER]
    if not apps:
        raise ValueError(f'no container named "{CONTAINER}" in the task definition')
    app = apps[0]
    if image and image != app.get("image"):
        # A different image brings its own entrypoint: drop any command override.
        app.pop("command", None)
        app["image"] = image
    values = {e["name"]: e["value"] for e in app.get("environment", [])}
    values.update(env or {})
    values["VERSION"] = version
    app["environment"] = [{"name": k, "value": values[k]} for k in sorted(values)]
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
    p.add_argument("--image", help="New image; default keeps the current one")
    p.add_argument("--env", action="append", default=[], metavar="KEY=VALUE", help="Extra environment value")
    a = p.parse_args(argv)
    extra = dict(item.split("=", 1) for item in a.env)

    try:
        current = aws("ecs", "describe-task-definition", "--task-definition", a.family)["taskDefinition"]
        nxt = build_next(current, a.version, image=a.image, env=extra)
        registered = aws("ecs", "register-task-definition", "--cli-input-json", json.dumps(nxt))
    except subprocess.CalledProcessError as e:
        print(f"aws call failed (exit {e.returncode}): {(e.stderr or '').strip()}", file=sys.stderr)
        return 4
    print(registered["taskDefinition"]["taskDefinitionArn"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
