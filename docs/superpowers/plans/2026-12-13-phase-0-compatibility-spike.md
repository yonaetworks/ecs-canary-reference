# Phase 0: bridge/instance compatibility spike — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prove, in the owner's AWS account, that an ECS native CANARY deployment with a PAUSE hook works on EC2 `bridge` with `instance` target groups. Nothing else gets built until this passes.

**Architecture:**
- One spike root (`envs/spike`) reuses three draft modules: `network`, `ecs-ec2-cluster` and `canary-service`. It runs one service with a header-based dark route.
- Versions are produced without Docker or a registry: a public nginx image plus a startup command that writes the version into the nginx config.
- A small Python helper registers the next task definition revision. The existing `ecs_gate.py` waits for and releases pauses by hand.

**Tech Stack:** Terraform ≥ 1.7 with the AWS provider `>= 6.66.0, < 7.0.0`, AWS CLI v2, Python 3 (pytest), bash, curl.

**Spec:** `docs/superpowers/specs/2026-12-13-ecs-canary-reference-design.md`, sections "Phase 0" and "Decided parts of the how".

**Scope note:** this plan covers Phase 0 only. The full-lab plan (two environments, reusable workflows, rollback on rejection, CI, README) is written after the spike passes, because its result can change that design.

## Global Constraints

- No reference to any employer, product, account, person or internal system anywhere in the repository.
- Resource name prefix: `canary-lab`. The spike uses `canary-lab-spike`.
- Use the ECS native deployment controller, strategy `CANARY` with `canary_percent = 50`, and one `PAUSE` hook at `PRE_PRODUCTION_TRAFFIC_SHIFT`.
- Topology:
  - EC2 arm64 ECS-optimised AL2023 instances on `t4g.small` (min 1, max 2);
  - task network mode `bridge` with `hostPort = 0`;
  - target groups of type `instance`.
- Dark route for the spike: the header `Dark-Release: true`.
- The load balancer accepts traffic only from the owner's IP (`/32`).
- AWS Budgets alert: 10 USD per month, emailed to the owner.
- **Owner gates:**
  - No AWS call that creates, changes or deletes anything, and no GitHub action, without the owner's explicit go in chat.
  - Every `terraform apply` or `destroy` is shown as a plan first.
  - The owner configures AWS credentials himself, and the plan never handles secrets.
- **Commits:**
  - No `Co-Authored-By` lines and no AI attribution.
  - Commits use the owner's personal GitHub identity (confirmed by the owner).

## Review Focus

1. **The service creation itself may stop at the PAUSE hook.** The first deployment on create can wait at `PRE_PRODUCTION_TRAFFIC_SHIFT`. Expected handling: the runbook checks for a waiting pause right after apply and releases it (Task 4, step 3).
2. **The owner's public IP may change mid-spike.** `curl` then times out, which looks like an ECS failure. Expected handling: the measure script first checks that the current IP is in the allowed CIDRs (Task 3 test).
3. **A 50/50 split measured over few requests is noisy.** Expected handling: 200 requests, and a pass if the new version gets between 35% and 65% (Task 3 test).
4. **A pause can time out while the owner is reading.** The default ECS rollback hides the real result. Expected handling: the spike uses a 120-minute pause timeout (Task 2 test).
5. **A new revision must change only the version.** Re-registering a task definition with stale read-only fields fails. Expected handling: the helper strips the read-only fields and changes only the `VERSION` value (Task 1 tests).

---

### Task 1: Version without Docker: container command and environment in `canary-service`, plus the next-revision helper

**Files:**
- Modify: `modules/canary-service/variables.tf` (add `container_command`, `container_environment`)
- Modify: `modules/canary-service/main.tf` (container definition)
- Test: `modules/canary-service/tests/canary_service.tftest.hcl` (new runs)
- Create: `scripts/next_revision.py`
- Test: `scripts/tests/test_next_revision.py`

**Interfaces:**
- Produces, in the module:
  - variable `container_command` (`list(string)`, default `null`);
  - variable `container_environment` (`map(string)`, default `{}`).
- Produces, in the helper: `build_next(current: dict, version: str) -> dict`. It returns a `register-task-definition` input:
  - read-only fields removed (`taskDefinitionArn`, `revision`, `status`, `requiresAttributes`, `compatibilities`, `registeredAt`, `registeredBy`);
  - the `VERSION` environment value of container `app` set to `version`;
  - everything else unchanged.
- Produces the CLI: `next_revision.py --family F --version V`. It describes the family, registers the next revision and prints its ARN.

- [ ] **Step 1: Add failing Terraform runs**

  Add `run "command_and_environment_reach_the_container"`, setting:
  - `container_command = ["sh","-c","echo hi"]`
  - `container_environment = { VERSION = "v1" }`

  Assert:
  - `jsondecode(aws_ecs_task_definition.this.container_definitions)[0].command == ["sh","-c","echo hi"]`;
  - its `environment` contains `{ name = "VERSION", value = "v1" }`.

  Add `run "no_command_by_default"`: assert that the `command` key is absent or null.

- [ ] **Step 2:** Run `terraform test` in `modules/canary-service`. Expected: the new runs FAIL, the old 8 pass.

- [ ] **Step 3: Implement the two variables in the container definition**

  Emit `command` only when it is non-null. Emit `environment` as a list of `{name, value}` sorted by name.

- [ ] **Step 4:** Run `terraform test`. Expected: 10 passed.

- [ ] **Step 5: Write the failing helper tests**

  - `test_read_only_fields_are_removed`: none of the 7 keys is in the result.
  - `test_only_version_changes`: from a current definition with `VERSION=v1` and `OTHER=x`, the result has `VERSION=v2`, `OTHER=x`, and an unchanged command and image.
  - `test_version_is_added_when_missing`: no `environment` in the input gives `[{"name":"VERSION","value":"v2"}]`.
  - `test_unknown_container_name_raises`: a definition without a container `app` raises `ValueError`.

- [ ] **Step 6:** Run `python3 -m pytest -q scripts/tests/test_next_revision.py`. Expected: FAIL.

- [ ] **Step 7: Implement `build_next` and the CLI**

  Use the same subprocess-without-shell, UTF-8 style as `scripts/ecs_gate.py`.

- [ ] **Step 8:** Run `python3 -m pytest -q scripts/tests`. Expected: all pass, including the 8 existing `ecs_gate` tests.

- [ ] **Step 9: Commit** (after the identity is confirmed):

  ```bash
  git add modules/canary-service scripts/next_revision.py scripts/tests/test_next_revision.py
  git commit -m "feat: container command/environment and next-revision helper"
  ```

### Task 2: Spike root configuration with budget alert

**Files:**
- Create:
  - `envs/spike/versions.tf`
  - `envs/spike/main.tf`
  - `envs/spike/variables.tf`
  - `envs/spike/outputs.tf`
  - `envs/spike/terraform.tfvars.example`
- Test: `envs/spike/tests/spike.tftest.hcl`

**Interfaces:**
- Consumes:
  - `modules/network` (outputs `vpc_id`, `public_subnet_ids`);
  - `modules/ecs-ec2-cluster` (outputs `cluster_arn`, `cluster_name`, `capacity_provider_name`, `instance_sg_id`);
  - `modules/canary-service`, including Task 1's variables.
- Variables:
  - `aws_region` (default `us-east-1`);
  - `alb_ingress_cidrs` (`list(string)`, required);
  - `budget_email` (`string`, required);
  - `approval_timeout_in_minutes` (default `120`).
- Produces outputs: `alb_dns_name`, `cluster_name`, `service_name`, `task_family`, `alb_ingress_cidrs`.
- Fixed values:
  - `name = "canary-lab-spike"`;
  - `deployment_mode = "canary"`;
  - `canary_percent = 50`;
  - `dark_release = { type = "header" }`;
  - `container_image = "public.ecr.aws/nginx/nginx:stable-alpine"`;
  - `container_environment = { VERSION = "v1" }`;
  - `container_command`: writes `/etc/nginx/conf.d/default.conf` (`/health` returns 200 `ok`; `/` returns 200 `{"version":"$VERSION"}`), then runs `nginx -g 'daemon off;'`.

- [ ] **Step 1: Write the failing test** (mock provider, `command = plan`)

  Assert:
  - the service strategy is `CANARY`, with canary percent `50`;
  - the pause hook timeout is `120`;
  - the container command contains `nginx -g 'daemon off;'` and writes the `/health` location;
  - `aws_budgets_budget.monthly.limit_amount == "10"`, its `limit_unit == "USD"`, and its notification uses `budget_email`;
  - `expect_failures` on `var.alb_ingress_cidrs` when given `["0.0.0.0/0"]`. The validation requires `/32` entries.

- [ ] **Step 2:** Run `terraform test` in `envs/spike`. Expected: FAIL (missing resources).

- [ ] **Step 3: Implement the root**

  Wire the modules. Add `aws_budgets_budget.monthly`:
  - `COST`, monthly, 10 USD;
  - one notification at 80% `ACTUAL` to `budget_email`.

  Add the `/32` validation and a `terraform.tfvars.example` with placeholders only.

- [ ] **Step 4:** Run `terraform fmt -check -recursive && terraform validate && terraform test`. Expected: all pass.

- [ ] **Step 5: Commit**

  ```bash
  git add envs/spike
  git commit -m "feat: spike root for the bridge/instance compatibility test"
  ```

### Task 3: Traffic measurement with an IP precheck

**Files:**
- Create: `scripts/measure.py` (replaces `scripts/measure-traffic.sh`, which is deleted)
- Test: `scripts/tests/test_measure.py`

**Interfaces:**
- `split(responses: list[str]) -> dict[str, float]`: maps a version label to its share. Errors are counted under `"error"`.
- `within(share: float, target: float, tolerance: float) -> bool`.
- `ip_allowed(ip: str, cidrs: list[str]) -> bool`.
- CLI: `measure.py --host H --requests 200 [--dark] [--allowed-cidrs C ...] [--expect VERSION=SHARE ...]`.
  - It refuses to run, with exit 3, if the current public IP (from `https://checkip.amazonaws.com`) is not allowed.
  - It prints the split.
  - It exits 1 if an `--expect` fails, using a tolerance of ±15 points.

- [ ] **Step 1: Write the failing tests**

  - `test_split_counts_versions`: 100× `{"version":"v1"}` and 100× `{"version":"v2"}` give `{"v1":0.5,"v2":0.5}`.
  - `test_errors_are_counted`: a non-JSON body or an exception becomes `"error"`.
  - `test_within_tolerance`: 0.36 is within (0.5, 0.15); 0.34 is not.
  - `test_ip_allowed`: `203.0.113.10` is in `["203.0.113.10/32"]`, and `203.0.113.11` is not.

- [ ] **Step 2:** Run `python3 -m pytest -q scripts/tests/test_measure.py`. Expected: FAIL.

- [ ] **Step 3: Implement**

  Use `urllib.request` from the standard library, with a 5-second timeout per request. With `--dark`, send the header `Dark-Release: true`.

- [ ] **Step 4:** Run `python3 -m pytest -q scripts/tests`. Expected: all pass.

- [ ] **Step 5: Commit**

  ```bash
  git rm scripts/measure-traffic.sh
  git add scripts/measure.py scripts/tests/test_measure.py
  git commit -m "feat: traffic split measurement with IP precheck"
  ```

### Task 4: Run the spike (owner-gated, in AWS)

**Files:**
- Create: `docs/spike-results.md` (the evidence: commands, outputs, measured splits, ECS events; no account ids, no IPs)

**Interfaces:**
- Consumes:
  - the `envs/spike` outputs;
  - `next_revision.py`;
  - `ecs_gate.py latest|wait|release`;
  - `measure.py`.

Every step below that touches AWS waits for the owner's go in chat.

- [ ] **Step 0: Pre-flight on the tools** (from the review)

  The local AWS CLI must know the pause API. Check that `aws ecs continue-service-deployment help` exists; if not, the owner upgrades the CLI. Then confirm in the current ECS API reference that `PAUSE` and `PRE_PRODUCTION_TRAFFIC_SHIFT` are valid hook values, because Terraform accepts any string there. At the first real pause, save the raw `describe-service-deployments` JSON and check that `ecs_gate.evaluate` reads it correctly before relying on it.

- [ ] **Step 1: Owner sets up AWS**

  The owner gives the profile name and region, his `/32` and the budget email, and creates `envs/spike/terraform.tfvars` himself. Run `aws sts get-caller-identity --profile <p>` and show the result.

- [ ] **Step 2: Plan and apply**

  Run `terraform init && terraform plan -out spike.tfplan` and show the plan summary to the owner. After his go, run `terraform apply spike.tfplan`.

- [ ] **Step 3: Release the creation pause, if any**

  Run `ecs_gate.py latest` and then `wait --timeout 900`; a fresh instance must boot and pull the image first, so a timeout here means "rerun", not "failed". If the result is `paused`, release it with CONTINUE and wait for `done`. Expected: v1 serves production, and `measure.py` shows `v1` at 100% on production and on the dark route.

- [ ] **Step 4: Deploy v2**

  Run `next_revision.py --family canary-lab-spike --version v2`, then `aws ecs update-service --task-definition <arn>`, then `ecs_gate.py latest --after <previous deployment ARN>` and `wait` on the ARN it prints. Expected: `paused`.

- [ ] **Step 5: Check the dark review state (0%)**

  `measure.py --dark --expect v2=1.0` passes, and `measure.py --expect v1=1.0` passes on production.

- [ ] **Step 6: Release the first pause** (owner go)

  Release CONTINUE, then wait. Expected: `paused` again; record whether it is a second pause, which is test 1's open point. Then `measure.py --expect v2=0.5` passes (±15 points; with 200 requests about 3% of runs fall outside by chance, so one rerun is allowed before judging). Checks at 0% and 100% are exact.

- [ ] **Step 7: Release the second pause** (owner go)

  Release CONTINUE, then wait for `done`. Expected: `measure.py --expect v2=1.0` passes, and after the 5-minute bake the old tasks stop (check with `aws ecs list-tasks`).

- [ ] **Step 8: Rollback check**

  Deploy v3, wait for the first pause, then release **ROLLBACK** and wait. Expected: `failed` with `ROLLBACK_SUCCESSFUL`. `measure.py --expect v2=1.0` passes on production and on the dark route.

- [ ] **Step 9: Write `docs/spike-results.md`**

  Record pass or fail per step, with the measured splits and the relevant ECS events (`aws ecs describe-services` events, trimmed). On any failure, stop: record the exact error and bring the options to the owner (spec "If it fails").

- [ ] **Step 10: Owner decision on the resources**

  Either keep them for the full lab, or `terraform plan -destroy` and then, after the go, `terraform destroy`.

- [ ] **Step 11: Commit**

  ```bash
  git add docs/spike-results.md
  git commit -m "docs: phase 0 spike results"
  ```
