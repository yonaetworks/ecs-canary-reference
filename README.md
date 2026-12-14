# ECS canary reference

A reference lab for **progressive delivery on Amazon ECS with EC2 container instances**,
using ECS native deployment strategies (`CANARY`, `BLUE_GREEN`), a `PAUSE` lifecycle hook and
approvals in GitHub Actions.

| Step | Production traffic on the new version | What happens |
|---|---|---|
| 0% (dark release) | 0% | The new version runs; only the team reaches it on the dark route and reviews it |
| Canary | 50% (configurable) | Half of production traffic goes to the new version |
| Full | 100% | All traffic on the new version; the old one stops after a bake window |

An approval in GitHub Actions comes before every production traffic shift. Rejecting it
rolls back at once ([what each rejection does](docs/rejection-behaviour.md)). Each
environment picks its flow:

- **canary**: 0% → 50% → 100%, two approvals (for production);
- **blue_green**: 0% → 100%, one approval (for environments that do not want the 50% step).

Every flow was run live, including rejections at 0% and 50%, a pause timeout, a cancelled
run and the emergency rollback: [lab results](docs/lab-results.md).

It targets the hard case on purpose: **EC2 `bridge` networking, dynamic host ports and
`instance` target groups**. Phase 0 proved that ECS native canary works there:
[spike results](docs/spike-results.md).

## How it works

```
GitHub Actions (OIDC, no static keys)
  start         register a new task definition revision, update the service,
                wait for the first ECS pause                        -> 0%, dark route only
  first-shift   environment <env>-dark-review (approval), release   -> 50% (canary) or 100%
  full-rollout  environment <env>-full-rollout (approval), release  -> 100% (canary only)
  rollback-on-rejection   a rejected/failed approval releases the pause with ROLLBACK
```

- **Terraform** owns the infrastructure and each service's deployment settings (strategy,
  canary percent, bake times, the pause hook and its timeout). It ignores later task
  definition changes: deployments come from the pipeline, because a Terraform-triggered
  deployment does not alternate target groups (hashicorp/terraform-provider-aws#45678).
- **ECS** shifts the traffic by rewriting the weights of the production listener rule and
  points the dark (test) listener rule at the new version.
- **`scripts/ecs_gate.py`** waits for and releases ECS pauses
  (`ContinueServiceDeployment`); **`scripts/next_revision.py`** registers the next revision;
  **`scripts/measure.py`** measures the traffic split.

## Layout

| Path | What it is |
|---|---|
| `modules/canary-service` | ALB, blue/green target groups, production and dark listener rules, roles, task definition (`bridge`), ECS service with the strategy and the pause hook |
| `modules/ecs-ec2-cluster` | ECS cluster on EC2 (arm64, AL2023), capacity provider with managed scaling |
| `modules/network` | Lab VPC with two public subnets (no NAT) |
| `modules/github-deployer` | GitHub OIDC provider and a deploy role trusted only for this repository's `main` branch and its approval environments, limited to the listed services |
| `envs/lab` | The lab: `lab-nonprod` (blue_green, dark route by host `dark.nonprod.lab.test`) and `lab-prod` (canary 50%, dark route by header `Dark-Release: true`) on one cluster |
| `envs/spike` | Phase 0: one service to test compatibility |
| `.github/workflows/canary-deploy.yml` | The reusable deployment workflow |
| `.github/workflows/deploy-lab-*.yml` | One small caller per environment (`workflow_dispatch` only) |
| `.github/workflows/rollback.yml` | Emergency rollback of a waiting deployment |

## Run the lab

Needs Terraform ≥ 1.9, AWS CLI v2 (recent enough to have `aws ecs continue-service-deployment`),
Python 3, `jq` and `gh`.

1. **Credentials**: `aws login --profile canary-lab` (temporary credentials), then
   `export AWS_PROFILE=canary-lab`.
2. **Infrastructure**: copy `envs/lab/terraform.tfvars.example` to `terraform.tfvars`, fill in
   your repository, your public IP (`/32`) and a budget email. If
   `gh api repos/OWNER/NAME/actions/oidc/customization/sub` shows `"use_immutable_subject": true`,
   also set `github_subject_prefix` to its `sub_claim_prefix` (GitHub then sends
   `repo:OWNER@id/NAME@id:...` subjects and the classic `repo:OWNER/NAME:...` trust would reject them). Then
   `terraform -chdir=envs/lab init && terraform -chdir=envs/lab apply`.
3. **First deployment of each service**: creating a service also pauses once before it gets
   traffic. Release it:
   ```bash
   for s in canary-lab-nonprod canary-lab-prod; do
     until d=$(python3 scripts/ecs_gate.py latest --cluster canary-lab --service $s); do sleep 10; done
     h=$(python3 scripts/ecs_gate.py wait --deployment "$d" | jq -r .detail)
     python3 scripts/ecs_gate.py release --deployment "$d" --hook "$h" --action CONTINUE
   done
   ```
4. **GitHub**: set the repository variables from `terraform -chdir=envs/lab output github_variables`
   (`gh variable set NAME --body VALUE`), and create the environments `lab-nonprod-dark-review`,
   `lab-prod-dark-review` and `lab-prod-full-rollout` with yourself as required reviewer and
   deployments limited to `main`. Required reviewers on a free plan need a public repository.
5. **Deploy**: Actions → *deploy lab-prod* → version `v2`. Approve or reject each step in the
   run page.
6. **Look**: `terraform -chdir=envs/lab output dark_routes`, or measure:
   ```bash
   python3 scripts/measure.py --host <prod alb> --expect v2=0.5          # production split
   python3 scripts/measure.py --host <prod alb> --dark --expect v2=1.0   # dark route
   python3 scripts/measure.py --host <nonprod alb> --dark-host dark.nonprod.lab.test
   ```
   Tick *broken* when deploying to get a revision that answers 500 on `/` while staying healthy:
   the reviewer has to catch it on the dark route and reject.

### Cost and teardown

About 1.5–2.5 USD a day while running (two load balancers and one or two t4g.small instances).
A 10 USD monthly budget alert is created. Tear everything down with
`terraform -chdir=envs/lab destroy`.

## Application teams: deploy from your own repository

The deployment logic lives here, once. An application repository builds its image and calls the
shared workflow; it inherits the pauses, approvals and rollback, and any fix here reaches every
team. A working example is [canary-demo-app](https://github.com/yonaetworks/canary-demo-app): its
version is the first line of `CHANGEME.md`, a merge to `main` deploys to `lab-nonprod`, and prod is
run by hand.

```yaml
jobs:
  build:
    uses: ./.github/workflows/build.yml          # your build: tests, image push, outputs
  deploy:
    needs: build
    uses: yonaetworks/ecs-canary-reference/.github/workflows/canary-deploy.yml@main
    with:
      environment: lab-nonprod
      var_prefix: LAB_NONPROD
      version: ${{ needs.build.outputs.version }}
      image: ${{ needs.build.outputs.image }}
      platform_repository: yonaetworks/ecs-canary-reference   # where the scripts live
```

To connect a repository:

1. Add its OIDC subject prefix to `application_subject_prefixes` in `envs/lab` and apply. The
   deploy role then trusts that repository on `main` and on the approval environments, and may push
   to the `canary-demo-app` ECR repository.
2. In that repository, create the three approval environments (reviewers, `main` only) and set the
   repository variables from `terraform output github_variables`.
3. Its first deployment replaces the lab's nginx image; a different image drops the nginx command
   override, so the application image starts with its own entrypoint.

Concurrency groups are per repository: do not deploy the same service from two repositories at
once.



The lab uses plain AWS provider resources. If your organisation wraps `aws_ecs_service` in a
shared module, these are the settings to look for (or add) there:

| Lab setting (`aws_ecs_service`) | What a shared ECS service module needs to expose |
|---|---|
| `deployment_controller.type = "ECS"` | ECS deployment controller (not CodeDeploy) |
| `deployment_configuration.strategy` = `CANARY` / `BLUE_GREEN` | deployment strategy |
| `deployment_configuration.canary_configuration.canary_percent` | canary percent |
| `canary_configuration.canary_bake_time_in_minutes`, `bake_time_in_minutes` | canary bake and final bake times |
| `deployment_configuration.lifecycle_hook { target_type = "PAUSE", lifecycle_stages = ["PRE_PRODUCTION_TRAFFIC_SHIFT"], timeout_configuration { timeout_in_minutes, action } }` | lifecycle hooks, including `PAUSE` and its timeout (AWS provider ≥ 6.66) |
| `load_balancer.advanced_configuration { alternate_target_group_arn, production_listener_rule, test_listener_rule, role_arn }` | alternate target group, production and test listener rules, infrastructure role |
| `lifecycle { ignore_changes = [task_definition, load_balancer] }` | let the pipeline own the task definition |
| listener rules with `ignore_changes = [action]` | let ECS own the rule weights |

The reusable workflow only needs `AWS_REGION`, `AWS_ROLE_ARN` and the cluster, service and
task family as repository variables, and accepts an optional `image` input for services that build images.

## Tests

`terraform test` in every module and environment, and `pytest -q scripts/tests tests`
(script units, workflow structure, `actionlint`, resource ordering). CI runs both.
