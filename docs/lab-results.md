# Lab results (full lab, live)

Run on 2026-12-13 in a personal AWS account (`us-east-2`), with the `envs/lab` stack and the
GitHub Actions workflows of this repository. Approvals and rejections were given through
the GitHub API (`pending_deployments`), exactly as a reviewer clicking in the run page would.
Traffic shares come from `scripts/measure.py` (100 requests unless stated; 200 at 50%).

| # | Test | Result | What was measured |
|---|---|---|---|
| 1 | Happy path, `lab-prod` (canary) v1 → v2 | PASS | 0%: production v1 100%, dark route v2 100%. 50%: production v1 52% / v2 48%, dark v2 100%. 100%: production v2 100%. Three jobs green, rollback skipped. |
| 2 | Reject at 0%, broken revision (`BROKEN=true`) | PASS | Dark route answered 500 on `/` while `/health` answered 200 (healthy to the load balancer, caught by the reviewer). Rejection → rollback job → `ROLLBACK_SUCCESSFUL`. Production stayed on v2 the whole time. |
| 3 | Reject at 50%, `lab-prod` | PASS | 50%: v2 49% / v3 51%. Rejection → rollback job → `ROLLBACK_SUCCESSFUL`; the whole run (release refused, rollback, wait) finished 78 s after the rejection. Production and dark route back to v2 100%. |
| 4 | Blue/green, `lab-nonprod` v1 → v2 | PASS | One approval. 0%: production v1 100%, dark route (`Host: dark.nonprod.lab.test`) v2 100%. After approval: production v2 100%. `Approve 100%` skipped (no second pause). |
| 5 | Pause timeout (timeout lowered to 5 minutes for the test) | PASS | No decision given. At `expiresAt` ECS rolled back by itself (`ROLLBACK_SUCCESSFUL`); production stayed on v2. A late approval afterwards did nothing harmful: ECS refused the release (deployment in a terminal state) and the rollback job reported "No pause is waiting; ECS state: ROLLBACK_SUCCESSFUL". |
| 6 | Emergency rollback workflow | PASS | Deployment waiting at 0% rolled back by `rollback.yml` without an approval: `ROLLBACK_SUCCESSFUL`, production and dark route on the previous version. |
| 7 | Run cancelled at 50% | PASS | 50%: v2 50% / v3 50%. Cancelling the run (instead of rejecting) still ran the rollback job: `ROLLBACK_SUCCESSFUL`, production v2 100%. |

## What the live run found (and fixed)

1. **GitHub immutable OIDC subjects.** This repository's tokens carry
   `repo:OWNER@id/NAME@id:...`, so the classic `repo:OWNER/NAME:...` trust rejected every job.
   Fixed with the optional `github_subject_prefix` (see the README).
2. **`ecs:ContinueServiceDeployment` is authorized against two resources**: the service ARN
   *and* the service-deployment ARN. Allowing only one of them denies the release. The deploy
   role now allows both, still limited to the listed services.
3. **`UpdateService` on a native blue/green service did not need `iam:PassRole` on the ECS
   infrastructure role** for the deploy role (the `start` job succeeded without it).
4. **Every pause has its own `hookId`**: the workflow saw the second canary pause as a new one
   (test 1), so the released-hooks filter works as designed.
5. **A rejected approval reports `failure` and a cancelled run reports `cancelled`**; the
   rollback job handles both (tests 2, 3 and 7).
6. Right after `terraform apply`, `ListServiceDeployments` may not list the first deployment
   yet; retry after a few seconds (the README bootstrap loop does).

Phase 0 (compatibility on EC2 bridge networking): [spike-results.md](spike-results.md).
