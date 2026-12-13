import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import ecs_gate  # noqa: E402


def deployment(status="IN_PROGRESS", hooks=None, stage="PRE_PRODUCTION_TRAFFIC_SHIFT"):
    return {
        "serviceDeploymentArn": "arn:aws:ecs:us-east-1:111122223333:service-deployment/c/s/abc",
        "status": status,
        "lifecycleStage": stage,
        "lifecycleHookDetails": hooks or [],
    }


def test_newest_deployment_is_picked_by_creation_time():
    resp = {"serviceDeployments": [
        {"serviceDeploymentArn": "old", "createdAt": "2026-12-13T10:00:00Z"},
        {"serviceDeploymentArn": "new", "createdAt": "2026-12-13T11:00:00Z"},
    ]}
    assert ecs_gate.newest_deployment_arn(resp) == "new"


def test_no_deployment_returns_none():
    assert ecs_gate.newest_deployment_arn({"serviceDeployments": []}) is None


def test_awaiting_pause_is_reported_with_its_hook_id():
    d = deployment(hooks=[
        {"hookId": "ecs-pause-1", "targetType": "PAUSE", "status": "SUCCEEDED"},
        {"hookId": "ecs-pause-2", "targetType": "PAUSE", "status": "AWAITING_ACTION"},
    ])
    assert ecs_gate.evaluate(d) == ("paused", "ecs-pause-2")


def test_an_already_released_pause_is_ignored():
    d = deployment(hooks=[{"hookId": "ecs-pause-1", "targetType": "PAUSE", "status": "AWAITING_ACTION"}])
    assert ecs_gate.evaluate(d, released={"ecs-pause-1"}) == ("running", None)


def test_lambda_hooks_are_not_pauses():
    d = deployment(hooks=[{"hookId": "lambda-1", "targetType": "AWS_LAMBDA", "status": "AWAITING_ACTION"}])
    assert ecs_gate.evaluate(d) == ("running", None)


def test_successful_deployment_is_done():
    assert ecs_gate.evaluate(deployment(status="SUCCESSFUL")) == ("done", "SUCCESSFUL")


def test_finished_rollbacks_and_stops_are_failures():
    for status in ["ROLLBACK_SUCCESSFUL", "ROLLBACK_FAILED", "STOPPED"]:
        assert ecs_gate.evaluate(deployment(status=status)) == ("failed", status), status


def test_rollbacks_and_stops_in_progress_keep_waiting():
    # Seen live: a ROLLBACK release goes through ROLLBACK_IN_PROGRESS first;
    # the result that matters is ROLLBACK_SUCCESSFUL or ROLLBACK_FAILED.
    for status in ["ROLLBACK_REQUESTED", "ROLLBACK_IN_PROGRESS", "STOP_REQUESTED"]:
        assert ecs_gate.evaluate(deployment(status=status)) == ("running", None), status


def test_pending_and_in_progress_keep_waiting():
    assert ecs_gate.evaluate(deployment(status="PENDING")) == ("running", None)
    assert ecs_gate.evaluate(deployment(status="IN_PROGRESS")) == ("running", None)


def _aws_failure(*args, **kwargs):
    import subprocess

    raise subprocess.CalledProcessError(254, ["aws"], stderr="An error occurred (ExpiredTokenException): token expired")


def test_aws_errors_are_shown_and_exit_4(monkeypatch, capsys):
    monkeypatch.setattr(ecs_gate.subprocess, "run", _aws_failure)
    code = ecs_gate.main(["latest", "--cluster", "c", "--service", "s"])
    assert code == 4
    assert "ExpiredTokenException" in capsys.readouterr().err


def test_newest_deployment_skips_the_previous_one():
    resp = {"serviceDeployments": [{"serviceDeploymentArn": "old", "createdAt": "2026-12-13T10:00:00Z"}]}
    assert ecs_gate.newest_deployment_arn(resp, exclude="old") is None
    resp["serviceDeployments"].append({"serviceDeploymentArn": "new", "createdAt": "2026-12-13T11:00:00Z"})
    assert ecs_gate.newest_deployment_arn(resp, exclude="old") == "new"


def test_latest_after_waits_for_a_new_deployment(monkeypatch, capsys):
    calls = iter([
        {"serviceDeployments": [{"serviceDeploymentArn": "old", "createdAt": "1"}]},
        {"serviceDeployments": [
            {"serviceDeploymentArn": "old", "createdAt": "1"},
            {"serviceDeploymentArn": "new", "createdAt": "2"},
        ]},
    ])
    monkeypatch.setattr(ecs_gate, "aws", lambda *a: next(calls))
    monkeypatch.setattr(ecs_gate.time, "sleep", lambda s: None)
    code = ecs_gate.main(["latest", "--cluster", "c", "--service", "s", "--after", "old"])
    assert code == 0
    assert capsys.readouterr().out.strip() == "new"


def test_release_sends_the_deployment_and_the_hook(monkeypatch):
    seen = []
    monkeypatch.setattr(ecs_gate, "aws", lambda *a: seen.append(a) or {})
    code = ecs_gate.main(["release", "--deployment", "arn:dep", "--hook", "ecs-pause-1", "--action", "CONTINUE"])
    assert code == 0
    assert seen == [(
        "ecs", "continue-service-deployment",
        "--service-deployment-arn", "arn:dep",
        "--hook-id", "ecs-pause-1",
        "--action", "CONTINUE",
    )]


def test_newest_after_ignores_deployments_older_than_the_previous_one():
    # Found live: right after update-service the new deployment is not listed
    # yet, and "anything but the previous one" picked an even older one.
    resp = {"serviceDeployments": [
        {"serviceDeploymentArn": "first", "createdAt": "2026-12-13T17:22:26Z"},
        {"serviceDeploymentArn": "previous", "createdAt": "2026-12-13T18:03:01Z"},
    ]}
    assert ecs_gate.newest_deployment_arn(resp, exclude="previous") is None
    resp["serviceDeployments"].append({"serviceDeploymentArn": "new", "createdAt": "2026-12-13T18:14:32Z"})
    assert ecs_gate.newest_deployment_arn(resp, exclude="previous") == "new"
