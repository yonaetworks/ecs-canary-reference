# Phase 0 results: ECS native CANARY on EC2 bridge with instance target groups

Date: 2026-12-13. Region: us-east-1. AWS CLI 2.43.7, Terraform AWS provider 6.x.
Root: `envs/spike` (one service, CANARY 50%, PAUSE hook at `PRE_PRODUCTION_TRAFFIC_SHIFT`,
dark route by header `Dark-Release: true`, 2 tasks on t4g.small, task network mode `bridge`,
host port 0, target groups of type `instance`).

**Verdict: PASS.** Native CANARY with PAUSE hooks works on EC2 `bridge` networking with
`instance` target groups. Every step below was measured with `scripts/measure.py`.

## Measured steps

| Step | What was done | Production (200 requests) | Dark route | Result |
|---|---|---|---|---|
| Create | `terraform apply` (37 resources); the creation deployment paused once | errors (no previous version yet) | v1 100% | as expected |
| Release creation pause | `CONTINUE` → `SUCCESSFUL` | v1 100% | v1 100% | PASS |
| Deploy v2 → pause 1 (0%) | new revision, deployment paused before the first production shift | v1 100% | v2 100% | PASS |
| Release pause 1 → pause 2 (50%) | `CONTINUE`, the deployment paused again | v1 52% / v2 48% | v2 100% | PASS |
| Release pause 2 → 100% | `CONTINUE` → bake → clean-up → `SUCCESSFUL` | v2 100% | — | PASS; the 2 old tasks were stopped |
| Deploy v3 → pause 1, then ROLLBACK | `ROLLBACK` → `ROLLBACK_SUCCESSFUL` | v2 100% (before and after) | v3 100% before, v2 100% after | PASS |

## What the spike taught

1. **CANARY gives exactly two pauses** with one hook at `PRE_PRODUCTION_TRAFFIC_SHIFT`: before
   the canary shift and before the remaining shift. Both show stage `PRODUCTION_TRAFFIC_SHIFT`
   while waiting.
2. **The very first deployment (service creation) also pauses, once.** During that pause
   production has no healthy target and returns errors; only the dark route answers. A new
   service therefore needs its first approval too, and there is no canary step on creation.
3. **Before a pause, the deployment goes through `TEST_TRAFFIC_SHIFT` and
   `POST_TEST_TRAFFIC_SHIFT`**: the dark route serves the new version from the first pause on.
4. **A ROLLBACK release** passes through `ROLLBACK_IN_PROGRESS` and ends in
   `ROLLBACK_SUCCESSFUL`, with status reason "lifecycle hook(s) failed". The dark route returns
   to the old version.
5. **`continue-service-deployment` needs both `--service-deployment-arn` and `--hook-id`.**
6. **Right after `update-service` the new deployment may not be listed yet**; a helper must wait
   for a deployment newer than the previous one, not just a different one.

The raw `describe-service-deployments` JSON at a pause has `lifecycleHookDetails[]` with
`hookId`, `targetType: PAUSE`, `status: AWAITING_ACTION`, `expiresAt` and `timeoutAction`.

## Bugs found live and fixed (each with a failing test first)

- `release` did not send the service deployment ARN.
- `latest --after` could return an older, finished deployment.
- `wait` stopped at `ROLLBACK_IN_PROGRESS` instead of the final rollback state.
