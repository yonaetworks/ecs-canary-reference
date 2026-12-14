# What happens when a step is rejected

Pattern: 0% (dark release, team review) → 50% → 100%, with an approval in GitHub Actions
before every production traffic shift. A rejected approval rolls back at once (the
`rollback-on-rejection` job of `canary-deploy.yml`).

## Rejecting at 0% (dark review)

| | Before the rejection | After the rejection |
|---|---|---|
| Customers | 100% old version | 100% old version (no impact) |
| Dark route (team) | New version | Back to the old version |
| New version tasks | Running | Stopped |

## Rejecting at 50%

| | Before the rejection | After the rejection |
|---|---|---|
| Customers | 50% old, 50% new | 100% old (measured: the whole rollback finished 78 s after the rejection) |
| Dark route | New version | Old version |
| New version tasks | Running | Stopped |

## Why the rollback is immediate

ECS keeps the old version running for the whole deployment, so a rollback reinstalls
nothing: it moves the traffic back to what is already running.

## Without an automatic rollback on rejection

Rejecting in GitHub alone does not tell ECS anything. The deployment would stay frozen at
that step until the pause times out (60 minutes in the lab) and ECS rolls back by itself.

## After approving 100%

No approval is left after 100%: ECS finishes the deployment after the final bake window
(5 minutes) and stops the old version. Going back then means deploying the previous version
again as a normal deployment.

Measured live: rejection at 0% and at 50%, a pause timeout and a cancelled run all ended in
`ROLLBACK_SUCCESSFUL` with production on the previous version (`docs/lab-results.md`).
