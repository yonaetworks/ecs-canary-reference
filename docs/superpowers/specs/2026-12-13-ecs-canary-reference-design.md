# ECS native canary reference: design

Date: 2026-12-13. Status: draft for review (builder check done).

## Intent

Build a public reference repository and a lab in a personal AWS account. It proves a progressive delivery pattern for Amazon ECS services that run on EC2 container instances.

**Who it is for:**
1. First, the owner: to prove the pattern before applying it to a real service.
2. Later, other teams: the repository becomes a template they copy. Modules and workflows must therefore be clean, generic and parameterised.

**Constraint on content:** the repository is public and contains no reference to any employer, product, account, person or internal system.

## The pattern

Every deployment moves through traffic steps, with a human approval in GitHub Actions before each production traffic shift.

| Step | Production traffic on the new version | What happens |
|---|---|---|
| 0% (dark release) | 0% | The new version runs. Only the team reaches it, through a dark route. The team reviews it. |
| Canary | 50% (configurable) | Half of the production traffic goes to the new version. |
| Full | 100% | All traffic is on the new version. After a bake window, the old version is stopped. |

Two flows are supported, chosen per environment:
- **canary**: 0% → 50% → 100%. Two approvals.
- **blue_green**: 0% → 100%. One approval. This is for environments that do not want the 50% step, typically non-production.

### Dark route

The dark route reaches the new version before it gets production traffic. It is configurable per environment:
- by HTTP header (default: `Dark-Release: true`);
- or by host name (for example `dark.<domain>`).

### Rejection

Rejecting an approval in GitHub rolls the deployment back immediately. Production traffic returns to 100% old version, the dark route returns to the old version, and the new tasks stop.

| Rejected at | Customers after the rejection |
|---|---|
| 0% | Unaffected: they were always on the old version. |
| 50% | 100% old version within seconds. |

If nobody decides, the pause times out after 60 minutes and ECS rolls back by itself.

A manual rollback workflow also exists for emergencies.

### Out of scope for now

- CloudWatch alarms and automatic rollback on metrics. The deployment circuit breaker stays on, as it is a default safety net.
- HTTPS and custom domains.
- Production hardening of the network (private subnets, NAT).

## Approaches considered

### How the ECS service is defined (decided: A)

| Option | Summary | Decision |
|---|---|---|
| **A. Plain AWS provider resources, plus a mapping table** | The lab uses `aws_ecs_service` and related resources directly. The README maps each lab setting to the equivalent input of a typical shared ECS service module. | **Chosen.** Simple, public-safe. The mapping keeps the translation explicit. |
| B. Own module that mimics a private shared module's interface | Easier copy into a specific organisation. | Rejected: it would reproduce a private interface in a public repository, from memory. |
| C. Public community module | No module to write. | Rejected: support for CANARY and PAUSE hooks is unverified, and it moves away from how services are usually built. |

### What happens on rejection (decided: C)

| Option | Summary | Decision |
|---|---|---|
| A. Wait for the pause timeout | The deployment stays frozen until ECS rolls back after the timeout. | Rejected: at 50%, half of the customers stay on the rejected version for up to an hour. |
| B. Manual rollback workflow only | Whoever rejects also runs a rollback workflow. | Kept only as the emergency path: two steps are easy to forget. |
| **C. Automatic rollback on rejection** | A job that runs only when an approval is rejected tells ECS to roll back. | **Chosen.** Rejecting means going back. |

### Lab environments (decided: B)

| Option | Summary | Decision |
|---|---|---|
| A. One service, switch the mode between tests | Cheapest. | Rejected: it does not test the template the way it will be used. |
| **B. Two environments at once** | `lab-nonprod` (blue_green, 0 → 100) and `lab-prod` (canary, 0 → 50 → 100). Each has its own service, load balancer and GitHub environments, on one shared cluster. Both use the same reusable workflow with different inputs. | **Chosen.** Proves that one workflow serves different environments through configuration only. |

## Decided parts of the how

**Mechanism.** Use ECS native deployment strategies (`CANARY`, `BLUE_GREEN`) with the ECS deployment controller, and one `PAUSE` lifecycle hook at `PRE_PRODUCTION_TRAFFIC_SHIFT`:
- In CANARY this stage fires before the canary step and before the remaining shift, which gives the two approvals.
- In BLUE_GREEN it fires once.
- A pause is released with `ContinueServiceDeployment` (`CONTINUE` or `ROLLBACK`).

**Topology** (it mirrors the hard case the pattern must support):
- ECS on EC2 container instances (arm64, Amazon Linux 2023 ECS-optimised AMI);
- task network mode `bridge` with dynamic host ports;
- Application Load Balancer with two target groups of type `instance` (blue and green);
- a production listener rule and a dark (test) listener rule;
- an ECS infrastructure role that lets ECS rewrite the listener rule weights.

**Deployments run from GitHub Actions, not from Terraform.** Terraform creates the infrastructure and ignores later task definition changes. A deployment registers a new task definition revision and updates the service. Reason: a Terraform-triggered deployment does not alternate target groups (`hashicorp/terraform-provider-aws#45678`).

**Workflows:**
- one reusable workflow (`workflow_call`) that implements the steps;
- one small caller per lab environment, passing cluster, service, task family, mode and the GitHub environments used for approvals;
- an emergency rollback workflow;
- a CI workflow (format, validate, Terraform tests, script tests, image build check).

**GitHub to AWS authentication:** GitHub OIDC with a deploy role trusted only for this repository (its main branch and its approval environments). There are no static keys.

**Repository:** public, on the owner's personal GitHub account.

**AWS:** the owner's personal account.

**Infrastructure applies are run by the owner from a laptop,** after reviewing `terraform plan`. CI never applies infrastructure.

**Test app:** a tiny HTTP server that returns its version on `/` and 200 on `/health`. A build flag produces a "broken" variant that returns 500 on `/` while staying healthy, so a reviewer must catch it in the dark review.

## Calls made by the builder (owner may override)

- **Approver:** the owner is the only required reviewer on each approval environment, and self-review is allowed.
- **Budget:** an AWS Budgets alert at 10 USD per month, emailing the owner.
- **Timings:**
  - each pause times out after 60 minutes, with action ROLLBACK;
  - canary bake 2 minutes;
  - final bake 5 minutes.
- **Network:** a lab VPC with two public subnets and no NAT gateway. The load balancer accepts traffic only from the owner's IP.
- **Capacity:** one shared cluster on t4g.small instances (min 1, max 2), with managed scaling, so both versions fit during a deployment.
- **Naming:** prefix `canary-lab`; environment suffixes `nonprod` and `prod`.
- **Terraform state:** local state for the lab. The README explains moving to a remote backend for real use.
- **First deployment:** an initial image is pushed before the services are created, so the first revision is healthy.

## Settled after the builder check (builder's calls, owner may override)

- **Who owns the deployment settings:** Terraform owns the service's deployment configuration per environment (strategy, canary percent, bake times, pause hook). The workflow only registers a new task definition revision and updates the service with it. It detects the pauses as they come, so the number of approvals follows the environment's strategy. Changing the canary percent is a Terraform change, reviewed like any other.
- **Dark route:**
  - It is a second listener rule on the same port-80 listener as production, with a higher priority. ECS rewrites the weights of both rules.
  - The lab exercises both kinds: `lab-prod` uses the header `Dark-Release: true`; `lab-nonprod` uses a host name (for example `dark.nonprod.lab.test`), tested with `curl -H 'Host: ...'`, so no DNS is needed.
- **Which deployment a job acts on:**
  - The first job records the service deployment ARN, and every later job (approvals, rollback on rejection) receives it from there.
  - Deployments are serialised per service with a GitHub concurrency group.
  - If the ECS deployment is no longer waiting when a decision arrives (for example after the 60-minute timeout), the job reports the actual ECS state and does nothing else.
- **Waiting:** each job polls ECS until the next pause, the end of the deployment, or a rollback. The number of pauses in CANARY (expected: two, one before each production shift) is verified by test 1, not assumed.
- **Approval environment names:** `<env>-dark-review` for the first approval and `<env>-full-rollout` for the second. The second exists only where the strategy is CANARY. The deploy role trusts exactly these environments plus `main`.
- **Public repository safety:**
  - Deployments run only on `workflow_dispatch` from `main`. Workflows triggered by pull requests never request AWS credentials.
  - The approval environments only allow the `main` branch.
- **Existing draft:** it is treated as untrusted. The plan re-checks every kept piece against this design and its tests.

## Phase 0: compatibility spike (decided by the owner: spike first)

Nothing beyond this phase is built until it passes.

- **Goal:** prove that an ECS native deployment works on EC2 `bridge` with `instance` target groups before investing in workflows and approvals.
- **Scope:** one service, with one production rule and one dark rule. A CANARY deployment with the PAUSE hook is released by hand with the AWS CLI. There are no workflows and no second environment.
- **Pass:**
  - the dark route serves the new version while production stays on the old one;
  - after the first release, production splits about 50/50;
  - after the second release, it goes to 100% new;
  - a ROLLBACK release at a pause returns all traffic to the old version.
- **If it fails:** stop, record the exact ECS events and the error, and bring the result back to the owner with the options (for example `awsvpc` with `ip` target groups) before any further work.
- **Cost and cleanup:** the spike's resources are destroyed or reused by the full lab. Nothing stays running unattended.

## Verification (the lab's test list)

Each test records the measured traffic split, using `curl` against production and the dark route.

1. **Canary happy path** (`lab-prod`): 0% → dark route serves the new version → approve → 50% split measured → approve → 100% → the old version stops after the bake window.
2. **Reject at 0%** (`lab-prod`): the dark route returns to the old version, production is untouched, and the new tasks stop.
3. **Reject at 50%** (`lab-prod`): production returns to 100% old within seconds.
4. **Blue/green flow** (`lab-nonprod`): 0% → approve → 100%, with a single approval.
5. **Timeout:** with no decision, the deployment rolls back after the pause timeout. A shortened timeout may be used for this test.
6. **Emergency rollback workflow** releases a waiting pause with ROLLBACK.
7. **Bridge and instance compatibility:** steps 1 to 4 succeeding on EC2 `bridge` with `instance` target groups is the evidence. Any failure is documented with the exact ECS event.

## Deliverables

- Terraform modules, each with `terraform test`: network, ECS EC2 cluster, canary service, GitHub deployer.
- A lab root configuration with two environments.
- The reusable deploy workflow, the callers, the rollback workflow and CI.
- The release-pause helper script, with unit tests.
- A README covering: the pattern, how to run the lab, results of the verification list, rejection behaviour, cost and teardown, and the mapping table to a shared ECS service module.

## Left to the builder

- Exact file layout.
- Variable names, unless a name appears above.
- How the rejection-triggered rollback job detects the rejection. The lab must verify that a rejected environment approval marks the job as failed. If it does not, propose an alternative before building around it.

## Existing draft

A first draft exists locally: four modules with tests, an ecs-gate script with tests, workflows and the app. It was written before this design was agreed. The implementation plan decides what to keep. Known gaps against this design:
- a single environment instead of two;
- non-reusable workflows;
- no rejection-triggered rollback;
- no budget alert.
