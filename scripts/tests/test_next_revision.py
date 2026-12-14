import copy
import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from next_revision import build_next  # noqa: E402

READ_ONLY = [
    "taskDefinitionArn",
    "revision",
    "status",
    "requiresAttributes",
    "compatibilities",
    "registeredAt",
    "registeredBy",
]


def current(environment=None):
    app = {
        "name": "app",
        "image": "public.ecr.aws/nginx/nginx:stable-alpine",
        "command": ["sh", "-c", "run"],
    }
    if environment is not None:
        app["environment"] = environment
    td = {
        "family": "canary-lab-spike",
        "networkMode": "bridge",
        "containerDefinitions": [app],
    }
    for key in READ_ONLY:
        td[key] = "x"
    return td


def test_read_only_fields_are_removed():
    result = build_next(current([{"name": "VERSION", "value": "v1"}]), "v2")
    assert not set(READ_ONLY) & set(result)


def test_only_version_changes():
    before = current([{"name": "VERSION", "value": "v1"}, {"name": "OTHER", "value": "x"}])
    snapshot = copy.deepcopy(before)
    result = build_next(before, "v2")
    app = result["containerDefinitions"][0]
    assert app["environment"] == [{"name": "OTHER", "value": "x"}, {"name": "VERSION", "value": "v2"}]
    assert app["command"] == ["sh", "-c", "run"]
    assert app["image"] == "public.ecr.aws/nginx/nginx:stable-alpine"
    assert result["family"] == "canary-lab-spike"
    assert result["networkMode"] == "bridge"
    assert before == snapshot


def test_version_is_added_when_missing():
    result = build_next(current(), "v2")
    assert result["containerDefinitions"][0]["environment"] == [{"name": "VERSION", "value": "v2"}]


def test_unknown_container_name_raises():
    td = current()
    td["containerDefinitions"][0]["name"] = "web"
    with pytest.raises(ValueError):
        build_next(td, "v2")


def test_aws_errors_are_shown_and_exit_4(monkeypatch, capsys):
    import subprocess

    import next_revision

    def fail(*args, **kwargs):
        raise subprocess.CalledProcessError(254, ["aws"], stderr="An error occurred (AccessDeniedException)")

    monkeypatch.setattr(next_revision.subprocess, "run", fail)
    assert next_revision.main(["--family", "f", "--version", "v2"]) == 4
    assert "AccessDeniedException" in capsys.readouterr().err


def test_image_changes_only_when_given():
    td = current([{"name": "VERSION", "value": "v1"}])
    assert build_next(td, "v2")["containerDefinitions"][0]["image"] == "public.ecr.aws/nginx/nginx:stable-alpine"
    assert build_next(td, "v2", image="example.com/app:v2")["containerDefinitions"][0]["image"] == "example.com/app:v2"


def test_extra_environment_is_set_and_replaced():
    td = current([{"name": "VERSION", "value": "v1"}, {"name": "BROKEN", "value": "false"}])
    result = build_next(td, "v2", env={"BROKEN": "true"})
    assert result["containerDefinitions"][0]["environment"] == [
        {"name": "BROKEN", "value": "true"},
        {"name": "VERSION", "value": "v2"},
    ]


def test_version_wins_over_extra_environment():
    result = build_next(current(), "v2", env={"VERSION": "other"})
    assert result["containerDefinitions"][0]["environment"] == [{"name": "VERSION", "value": "v2"}]


def test_cli_passes_image_and_env(monkeypatch, capsys):
    import next_revision

    calls = []

    def fake_aws(*args):
        calls.append(args)
        if args[1] == "describe-task-definition":
            return {"taskDefinition": current([{"name": "VERSION", "value": "v1"}])}
        return {"taskDefinition": {"taskDefinitionArn": "arn:new"}}

    monkeypatch.setattr(next_revision, "aws", fake_aws)
    code = next_revision.main(["--family", "f", "--version", "v2", "--image", "example.com/app:v2", "--env", "BROKEN=true"])
    assert code == 0
    registered = __import__("json").loads(calls[1][3])
    app = registered["containerDefinitions"][0]
    assert app["image"] == "example.com/app:v2"
    assert {"name": "BROKEN", "value": "true"} in app["environment"]


def test_new_image_drops_the_old_command():
    # The lab's first image (nginx) is started by a command override; an
    # application image brings its own entrypoint, so the override must go.
    cur = current()
    cur["containerDefinitions"][0]["command"] = ["sh", "-c", "exec nginx"]
    nxt = build_next(cur, "v2", image="example/app:abc")
    assert "command" not in nxt["containerDefinitions"][0]


def test_same_image_keeps_the_command():
    cur = current()
    cur["containerDefinitions"][0]["command"] = ["sh", "-c", "exec nginx"]
    nxt = build_next(cur, "v2")
    assert nxt["containerDefinitions"][0]["command"] == ["sh", "-c", "exec nginx"]
