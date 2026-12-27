---
title: A fail-closed gate must census the callers that can never satisfy it
date: 2026-12-01
category: workflow-issues
module: infra/ci
tags: [fail-closed, reverse-census, cf-account-migration, deploy-channel, least-privilege, incident]
issue: 9294
pr: 13239
---

# Learning: a fail-closed gate must census the callers that can never satisfy it

## Problem

PR #13006 moved the deploy-channel trio consumers onto the narrow `soleur-deploy-channel` loader. After it merged, every web-platform deploy failed in `deploy` with:

```text
cf-account-migration-complete verdict=cf-account-migration-state-unreadable reason=no-credentials-none
```

The same shape hard-blocked the Inngest Health Watchdog and the other probe/operational jobs. Production stayed up, but it kept serving stale build `4d9d20efb5` while migrations could land ahead of their code.

The root cause was not a missing credential. It was a credential the jobs deliberately must never hold. The deploy-channel loader runs `cf-account-migration-complete.sh --from-r2`; that gate reads Terraform state and therefore needs Terraform-state credentials or the legacy privileged fallback. The narrow deploy-channel jobs hold neither by design. For those jobs the fail-closed gate could never evaluate successfully at any migration state, so “fail closed” was not a safety decision — it was an unconditional outage.

## What didn't work

**Wiring the legacy token into the redeploy/deploy jobs** was implemented and then reverted. It would have made the gate readable, but it violated the least-privilege invariant the workflow suites pin: the redeploy job holds only the deploy-channel token. Giving the job the legacy privileged credential to satisfy a gate that protects Terraform state would recreate the exposure the migration existed to remove.

**Treating the gate's caller census as sufficient because it enumerated Terraform callers** also failed conceptually. A census of callers that need the gate does not enumerate callers that can never pass it. The missing direction is the reverse census.

## Solution

PR #13239 landed the durable repair: `cfam_scope` now classifies a narrow deploy-channel credential load as `exempt-load deploy-channel`, but only when the deploy-channel arm actually ran, the broad-token flag is literal false, and seven named credentials are empty. Refusals surface `narrow_refused=<name>` without values. This load-level classification covers both probe jobs and the `web-platform-release.yml` deploy/verify jobs that a workflow-level exemption could not express, while keeping the gate active for jobs that can read Terraform state.

PR #13277 was a parallel narrower hotfix that exempted six probe-only workflows and four latent `<workflow>/<job>` pairs and introduced reverse-census row A7. It was closed as superseded after #13239 merged, but its review arc remains valuable: A7's first mutation exposed the zero-Terraform parser blind spot described in the companion learning.

## Key Insight

When introducing or widening a fail-closed gate, census both directions:

1. **Forward:** every caller that can reach the protected action must be gated.
2. **Reverse:** every gated caller must be capable of satisfying the gate.

The reverse census is where least-privilege callers live. If a caller is intentionally unable to hold the credential or capability the gate requires, the correct design is an explicit narrow exemption plus a regression census, not a broader credential.

## Session Errors

**The first hotfix reverse-census test itself had a zero-Terraform blind spot.** The analyzer prefiltered workflow files that lacked a literal `terraform` mention, so it skipped exactly the probe-only files the row existed to census; the first mutation target contained prose mentions and never exercised the blind spot. Recovery: the review seat found it; the mutation target moved to zero-Terraform `canary-status.yml`, and A7 learned to parse gated callers on demand. Prevention: mutation fixtures for absence/negative-shape logic must use the discriminating absence shape, not the nearest convenient file. See `2026-12-01-the-obvious-hotfix-still-needed-a-review-seat.md`.

## Related Issues

- PR #13006 — deploy-channel trio consumer migration that exposed the reverse-census gap.
- PR #13239 — merged load-level production fix.
- PR #13277 — parallel hotfix closed as superseded; source of the review-seat lesson.
- Issue #13279 — residual mode-separation depth gap for shared scripts.
- See also: `2026-12-01-the-obvious-hotfix-still-needed-a-review-seat.md`.
