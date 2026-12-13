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


def test_rollbacks_and_stops_are_failures():
    for status in ["ROLLBACK_REQUESTED", "ROLLBACK_IN_PROGRESS", "ROLLBACK_SUCCESSFUL",
                   "ROLLBACK_FAILED", "STOPPED", "STOP_REQUESTED"]:
        assert ecs_gate.evaluate(deployment(status=status)) == ("failed", status), status


def test_pending_and_in_progress_keep_waiting():
    assert ecs_gate.evaluate(deployment(status="PENDING")) == ("running", None)
    assert ecs_gate.evaluate(deployment(status="IN_PROGRESS")) == ("running", None)
