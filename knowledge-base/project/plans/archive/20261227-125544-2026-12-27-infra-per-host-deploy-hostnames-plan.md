---
title: "infra: one deploy hostname per web host (web-1 retirement step 4)"
date: 2026-12-27
slug: infra-per-host-deploy-hostnames
branch: feat-12868-per-host-deploy-hostnames
issue: 12868
type: enhancement
priority: p3
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# infra: one deploy hostname per web host (web-1 retirement step 4)

## Overview

Step 4 of the web-1 retirement (#9421, ADR-327). Today a release goes to one hostname, `deploy.`, which always
reaches web-1. web-1 then passes the release on to web-2, and CI reads web-2's result through web-1. After this
step each web host has its own `deploy-<key>.` hostname, and CI deploys to each host and reads each host's own result.

The owner decided three things on 2026-12-27:

1. The private Hetzner load balancer is dropped. ADR-327 and ADR-100 are corrected in PR 0.
2. "No Inngest path names web-1" moves to step 7 (#12871). The census lists the paths.
3. PR 1 and its bastion replace go before step 3's last jump switch (#12867).

Production acts stay gated. Every merge and every dispatch below waits for the owner's typed go on the exact command.

## Research Insights

**Premise validation (2026-12-27, `origin/main` 06f0974c78).** #12868, #12867, #12869, #12871 and #13918 are open.
The load balancer half was stale: ADR-100's 2026-11-13 amendment had superseded it. #13918 item 3 has not landed;
its PR #14800 is an empty draft. The collision check found no pull request that names #12868.

**Property list.**

- P1: a release reaches every web host through that host's own hostname.
- P2: a host that did not take the release turns the run red, whichever host it is.
- P3: a hostname can never be answered by the wrong host.
- P4: one host being down does not take the bastion's connector down.
- P5: adding web-3 is one reviewed PR that a parity test checks for completeness.

**Cut list.**

- Private load balancer: buys nothing the Cloudflare load balancer does not already give (ADR-100).
- Wildcard `deploy-*` Access app: would cover hostnames nobody reviewed.
- Removing the host-to-host fan-out now: it is PR 3's way back.
- A `deploy` flag in this step: both hosts deploy, so it arrives with web-3 in step 5.
- Accepting two certificates in the bastion probe: the ADR-346 rotation owns it, and that rotation replaces the bastion anyway.
- A concurrency group per release leg: the lock on each host already refuses overlap, and a group can cancel a waiting leg.
- New single-host retry machinery: `gh run rerun --failed` reruns only the failed job.

**Learnings that apply.**

- `2026-10-19-the-fan-out-proved-acceptance-and-the-release-gate-read-only-web-1.md`: releases stayed green for about
  25 days while web-2 aborted, because both verdicts came from web-1.
- `2026-03-21-cloudflare-tunnel-server-provisioning.md`: bot protection once blocked the webhook before Access read the token,
  so each hostname is tested end to end with the token.
- `2026-05-29-target-allowlist-extension-must-sweep-all-guard-suites.md`: a `-target` change must run every guard suite.

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| A private load balancer replaces the web-1 Inngest SDK URL | The SDK URL has been public since ADR-100's 2026-11-13 amendment | Dropped; records corrected in PR 0 |
| No Inngest path names web-1 after step 4 | Pinned step execution follows the workspaces volume | Moved to step 7 |
| Hostnames go "through the bastion's connector" | One tunnel, two connectors (web-2 and the bastion); either may answer | Both must reach every origin; PR 1 widens the bastion's list first |
| New Access apps are an ordinary Terraform addition | The Access guard refuses every create, and treats an indexed (`for_each`) address as unknown | One static pair per host, admitted by an exact address list |
| (not in the issue) | `web1-mgmt-failover-gate.sh` demands exactly four ingress rules | PR 2 updates it to the exact new set |

## User-Brand Impact

**If this lands broken, the user experiences:** a release that leaves web hosts on different versions, or a hotfix that cannot ship.

**If this leaks, the user's data is exposed via:** an unauthenticated deploy hostname, which would let an outsider reach a host's deploy webhook.

**Brand-survival threshold:** single-user incident

## What this assumes about step 3 (#12867)

- The tunnel runs on web-2 and the bastion (`tunnel_connector_holders = ["web-2", "bastion"]`).
- `local.jump_holder` is `web-1` (since #14398, 2026-12-26).

Re-check before PR 1 starts. Stop and re-plan the order if any fails:

- [ ] #13918 item 3 is merged. This is a hard gate.
- [ ] `git show origin/main:apps/web-platform/infra/tunnel.tf` still sets `jump_holder` to `web-1`. If it is `bastion`, a drain comes first and a switch back comes last.
- [ ] The tunnel census reads two connectors.
- [ ] No bastion replace, web-1 failover or web-1 replacement is running, and #14408 and #14414 are still on hold.
- [ ] web-2's host key from its 2026-12-26 rebuild is committed and accepted.

Re-check before PR 2 starts: #12867 is closed, and the live bastion was built from PR 1's origin list.

## Implementation Phases

### PR 0 — records (this branch)

- [ ] Correct ADR-327, ADR-100 and the census; add this plan and `tasks.md`.
- [ ] Update the text of #12868, #12869, #12871 and #9421 to match the owner's decisions.

No live effect. Revert: plain.

### PR 1 — bastion origins and start rule

- [ ] List every `var.web_hosts` key's `:9443` in `local.bastion_connector_origins` and in `bastion-connector-origins.lock`.
- [ ] Write `DEPLOY_ORIGIN=<ip>:9443` into the bastion connector's env file, derived from `var.web_hosts`. A test pins it equal to `local.tunnel_origin_deploy`. The probe fails if it is empty or absent from the nft set.
- [ ] New start rule in `bastion-connector.sh`:
  - Any unreachable origin on the `deploy.` target's own address keeps the connector off. Today that is web-1 `:9443` and `:22` (CPO condition C1).
  - An unreachable registry, or another host's `:9443`, is a warning.
  - Any reachable `:9443` that fails verification keeps the connector off.
- [ ] Alerting: send a new stage, `tunnel_connector_degraded`, when the connector starts with an origin missing. Add one Sentry rule for the install, probe, start and degraded stages. It leaves out plain `tunnel_connector`, the healthy message.
- [ ] The replace route tolerates no unreachable origin. It also requires the new server's connector id, and no degraded or probe event.

Inert until the bastion is replaced: its `user_data` is read only at birth. After the merge comes a `plan_only` rehearsal,
then the real replace, each on its own go. Revert: plain before the replace, or a second replace after it.

### PR 2 — hostnames

- [ ] One static Access app, policy and DNS record per host, named with underscores (`deploy_web_1`, `deploy_web_2`), using `local.deploy_service_token_ids`. The target parity test reads only underscore names.
- [ ] Each DNS record is proxied and has `depends_on` its policy, so no hostname exists before its gate.
- [ ] One tunnel ingress rule per host above the 404 rule, with the same `ca_pool`, verification and timeouts as `deploy.`.
- [ ] Extend the origin precondition in `tunnel.tf` to every per-host rule.
- [ ] Access guard:
  - Add the four addresses to `access_family_table` and to a new literal `access_birth_addrs` list, which admits only a pure create in the committed shape.
  - Turn `_` into `-` before the domain check.
  - Compare token ids for every policy that references `local.deploy_service_token_ids`. Today only the original policy gets that check.
- [ ] Update `web1-mgmt-failover-gate.sh` to the exact new ingress set, still closed.
- [ ] Show in the plan output that `deploy.`'s own Access app, policy, DNS record and ingress rule do not change (C2).
- [ ] Per-host rows and a `host_id` comparison in `verify-tunnel-ingress-origin.sh`, plus `-target` lines, the `noindex` rule and the factory deny lists.
- [ ] Update the C4 edge and the encryption ledger, and cite the bastion replace run's probe result in the PR.

The merge commit needs `[ack-deploy-policy]` alone on a line, because a gated create counts as a policy change.
`deploy.` keeps pointing at web-1 until step 7.

Revert: remove only DNS and ingress, with `[ack-destroy]`. The Access pairs stay, because the guard refuses their deletion and no
acknowledgement admits it. An Access app without a hostname exposes nothing.

### PR 3 — releases per host

- [ ] Before the PR: read `deploy-status` through each hostname and match `host_id` to the right host.
- [ ] Add `web-hosts.lock` (key, private IP), pinned by test to `var.web_hosts`. The release workflows and senders read it, and the hardcoded IP lists go. `MIN_COPIES=8` becomes a check that none remain outside a named allow-list.
- [ ] Order hosts by serving weight, serving hosts first. Today that means web-1, then web-2 (C5).
- [ ] One shared per-host dispatch helper in `scripts/lib/`, used by both release jobs, `track.sh` and `key-rotate.sh`:
  1. Wait until the host's last deploy has settled.
  2. For a release, re-check that host's version. If a newer one is there, end green as superseded.
  3. Post without `peers`, then poll for this run's own result, so each host is deployed once (C3).
  4. On `lock_contention`, wait and start again, within a time limit.
- [ ] Keep the `deploy` job for the serving host. Convert `verify-peer-deploy` into the serial job for the other hosts. It holds no concurrency group, so web-2's wait cannot delay a web-1 hotfix (C4).
- [ ] Failure rules. A host that accepts and then fails stops the rollout. An unreachable serving host stops it too. An unreachable drained host is recorded, the rollout continues, and the run ends red. After a 202, a timeout is a failure, never "unreachable" (C5).
- [ ] A failure on a later host ends the run red, but `live-verify` still runs and the email says production was updated (C4).
- [ ] Prove that rerunning only the failed job retries web-2 without swapping web-1 (C5).
- [ ] Recompute the callers' time limits (900, 1200 and 2400 seconds, and `KK_SETTLE_S`), since `track.sh` now confirms each host in turn.
- [ ] Empty `access_birth_addrs`, once PR 2's apply is green and all four addresses read back.
- [ ] Close #14362, #14363 and #14364 with this change.
- [ ] Leave `fan_out_to_peers`, `/hooks/deploy-peer` and `.peers` in place as the way back.

Revert: plain. It brings `peers` and the old fan-out back together.

## How step 5 (#12869) adds web-3

1. Rotate the webhook certificate to include web-3's IP (ADR-346, three PRs). `webhook-tls.tf` refuses the roster change without it.
   The rotation also teaches the bastion probe to accept two certificates, and it replaces the bastion to deliver both.
2. If the bastion holds the jump, merge the drain to web-1.
3. Merge the web-3 entry with `lb_weight = 0`, its `host_kernel_web_3` heartbeat (census C4) and its expense rows. This PR adds the
   `deploy` flag, false for web-3. The bastion's origins include web-3 at once, because they cover every roster host.
4. Replace the bastion. The route tolerates an unreachable origin only for a `deploy = false` host. Then replace the Inngest host, whose
   allowlist names web hosts. Then switch the jump back.
5. Create web-3. Then set the roster values (census C6), redeploy the fleet (census C5) and commit the host-key pin (census C7).
6. One reviewed PR gives web-3 its Access pair, DNS record and ingress rule, admits those two Access addresses, and sets `deploy = true`.
   A parity test requires all of them for a deploying host, and none for the others. Check `host_id`, then run one release.
7. Before any host's weight is raised, the serve gate must refuse a host whose version differs from the serving host's (CPO condition C6).
8. After the 3-day soak, serve it. A third Cloudflare load balancer endpoint is a new purchase for the owner to approve.

## Files to Edit

- PR 0: ADR-327, ADR-100, `knowledge-base/engineering/operations/web-host-bound-state-census.md`.
- PR 1:
  - `apps/web-platform/infra/`: `bastion.tf`, `bastion-cloud-init.yml`, `bastion-connector.sh`, `bastion-connector-origins.lock`,
    `bastion-connector.test.sh`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh`, `tests/bastion-jump-locals.tftest.hcl`,
    `sentry/issue-alerts.tf` and its contract test
  - `scripts/lib/bastion-boot-verify.sh`, `tests/scripts/lib/bastion-host-replace-gate.sh`, `.github/workflows/bastion-host-replace.yml`
- PR 2:
  - `apps/web-platform/infra/`: `tunnel.tf`, `dns.tf`, `seo-rulesets.tf`, `scripts/verify-tunnel-ingress-origin.sh`,
    `tunnel-origin-relative-ingress.test.sh`, `tunnel-origin-request-types.test.sh`, `ci-deploy-test-06-ghcr-retirement-key-overlay.sh`
  - `tests/scripts/lib/`: `destroy-guard-filter-web-platform.jq`, `deploy-policy-gate.sh`, `web1-mgmt-failover-gate.sh`
  - `tests/scripts/`: `test-deploy-access-token-forget.sh`, `test-destroy-guard-counter-web-platform.sh`,
    `test-web1-mgmt-failover-gate.sh`, `argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh`
  - `apps/factory-orchestrator/worker/src/contracts.ts`, `apps/factory-orchestrator/infra/main.test.sh`,
    `apps/web-platform/server/factory-orchestrator-privacy.ts`
  - `.github/workflows/apply-web-platform-infra.yml`, `scripts/encryption-posture-ledger.json`,
    `knowledge-base/engineering/architecture/diagrams/model.c4`
- PR 3:
  - `.github/workflows/`: `web-platform-release.yml`, `key-rotate.yml`, `inngest-key-rotate.yml`, `inngest-link-flip.yml`,
    `git-data-cutover.yml`, `apply-web-platform-infra.yml`
  - `.github/actions/dispatch-web-redeploy/track.sh`, `scripts/key-rotate.sh`, `scripts/inngest-key-rotate.sh`, `scripts/inngest-link-flip.sh`
  - `apps/web-platform/infra/`: `web-hosts-generic.test.sh`, `web-hosts-fanout-parity.test.sh`, `web-platform-release-peer-gate.test.sh`,
    `cutover-inngest-workflow.test.sh`, `key-rotate-workflow.test.sh`, `inngest-key-rotate-workflow.test.sh`, `inngest-link-flip-workflow.test.sh`
  - `tests/scripts/test-dispatch-web-redeploy.sh`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`

## Files to Create

- `apps/web-platform/infra/web-hosts.lock` (PR 3)
- `scripts/lib/web-host-dispatch.sh` (PR 3)

## Infrastructure (IaC)

### Terraform changes

The existing `apps/web-platform/infra` root only. No new provider, secret or variable value.

### Apply path

PR 1 reaches the bastion only through `apply_target=bastion-host-replace`. PR 2 applies on merge through the `-target` list.

### Host fan-out

No SSH provisioner is added or changed.

### Distinctness / drift safeguards

The origins lock is pinned to `local.bastion_connector_origins` (PR 1), and the roster file to `var.web_hosts` (PR 3).

### Vendor-tier reality check

Universal SSL covers first-level names such as `deploy-web-1`. The Access app count limit on the account's plan is not verified; read it before PR 2.

## Downtime & Cutover

- **Bastion replace (PR 1).** The bastion's connector is down while it is rebuilt. web-2's connector keeps the tunnel up, and web-1 holds the
  jump. No user traffic passes through the bastion.
- **Hostnames (PR 2).** Additive. `deploy.` is unchanged, so nothing is cut over.
- **Releases (PR 3).** Each host still swaps behind its own canary, one host at a time, web-1 first as today.

## Hypotheses

Not an outage plan. The network layers are checked in this order for each hostname, and none is verified yet for web-2's `:9443` from the bastion:

- L3 allowlist: the bastion's nft rows and the target host's own firewall rules.
- L3 DNS and routing: the proxied record resolves, and both connectors reach 10.0.1.0/24.
- L7 TLS: `:9443` verifies against the pinned certificate by IP.
- L7 application: `deploy-status` answers with the right `host_id`.

## Observability

```yaml
liveness_signal:
  what: per-host deploy verdict in every release run, and SOLEUR_WEBHOOK_TLS_HEALTH rows per host
  cadence: every release, and every 5 minutes for the TLS rows
  alert_target: the release run's failure notification, and the webhook_tls_probe_silent alert
  configured_in: .github/workflows/web-platform-release.yml and the infra root's webhook TLS alerts
error_reporting:
  destination: the release run (red, naming the host) and Better Stack for host-side rows
  fail_loud: true
failure_modes:
  - mode: a host did not take the release
    detection: that host's own deploy-status through its own hostname
    alert_route: red release run
  - mode: a hostname answers from the wrong host
    detection: host_id mismatch in verify-tunnel-ingress-origin.sh
    alert_route: red apply run
  - mode: the bastion connector started with an origin unreachable
    detection: Sentry event at stage tunnel_connector_degraded, sent by the bastion itself and naming the origin
    alert_route: new Sentry issue alert in apps/web-platform/infra/sentry/issue-alerts.tf
logs:
  where: GitHub Actions run logs and Better Stack
  retention: 90 days
discoverability_test:
  command: curl -s -o /dev/null -m 10 -w '%{http_code}' https://deploy-web-1.soleur.ai/hooks/deploy-status
  expected_output: "403"
```

The probe reads 403 only after PR 2. On 2026-12-27 it read 000, because the name does not exist yet; `deploy.` reads 403.

## Encryption Posture

```yaml
in_transit:
  - connection: tunnel connectors -> each web host's private_ip:9443 (new for web-2; web-1 exists)
    enforced_at: apps/web-platform/infra/tunnel.tf (per-host origin_request, ca_pool, no_tls_verify = false)
    tls: TLS 1.3 only, stunnel4
    min_tls_version: "1.3"
    cert_verification: on
    pqc_kex: classical-exception
    pqc_evidence: same terminator and OpenSSL as the existing deploy. ledger row
    pqc_exception:
      justification: the pinned stunnel4 links an OpenSSL without ML-KEM on web-1; web-2 is measured before its row is written
      tracking_issue: "#13778"
      reevaluate_when: stunnel4 links an OpenSSL with X25519MLKEM768
      expires_on: 2027-03-06
    does_not_defend: a leaked deploy service token together with the webhook secret, or a compromised web host
    disclosed_as: not-publicly-claimed
```

## Architecture Decision (ADR/C4)

### ADR

- PR 0 amends ADR-327 and ADR-100 (load balancer dropped, order against step 3).
- PR 1 adds the probe's new start rule to ADR-327's connector addendum. PR 3 records the per-host release model there.

### C4 views

`model.c4`, `views.c4` and `spec.c4` were searched for the bastion, tunnel, deploy, load balancer and Inngest edges. The private
load balancer was never modelled, so PR 0 changes nothing there. No new actor, vendor or store appears. PR 2 updates the
`tunnel -> hetzner` edge from "deploy. to web-1" to one hostname per host. All three files are read in full before that edit.

### Sequencing

Each record changes in the PR that makes it true.

## Guard Contract

### Guard 1 — web host roster

**Property.** Every release and redeploy sender reaches exactly the hosts in `var.web_hosts`.

**Assembly.** `var.web_hosts` is the source, and senders get hosts only through the shared dispatch helper, which reads `web-hosts.lock`. A sweep of
`.github/` and `scripts/` for web host addresses finds any other copy. Copies with another owner sit on a named allow-list: `CUTOVER_HOSTS` in
`cutover-inngest.yml`, `write-ssh-config.sh`, `command-manifest.py` and `web1-mgmt-failover-gate.sh`.

**Threat model.** Accidental drift. A deliberate edit of both the variable and the file in one PR is accepted, because review sees it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop web-2 from the lock file only | RED |
| 2 | Add a hardcoded IP list to one more workflow after a compliant one | RED |
| 3 | Make the sweep match no files, so it checks nothing | RED |
| 4 | Suite: replace the comparison with a constant success | RED |
| 5 | Reorder the lock file's rows | PASS |

### Guard 2 — bastion connector start rule

**Property.** The connector starts only if every origin on the `deploy.` target's address is reachable and no reachable `:9443` origin fails verification.

**Assembly.** The single `probe` mode of `bastion-connector.sh`, which reads its origins from the rendered nft set, the same set the kernel enforces, and the target from `DEPLOY_ORIGIN` in the env file Terraform renders.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Second reachable origin serves a wrong certificate after a good first | RED |
| 2 | The `deploy.` target unreachable while web-2 verifies | RED |
| 3 | The parser returns fewer origins than the lock file | RED |
| 4 | The parser returns no origins | RED |
| 5 | Suite: the fake dialer always succeeds | RED |
| 6 | `DEPLOY_ORIGIN` empty, or absent from the nft set | RED |
| 7 | web-1 `:22` unreachable while its `:9443` verifies | RED |
| 8 | web-2 unreachable, web-1 verified | PASS with a named warning |

### Guard 3 — Access create rule

**Property.** A routine apply can create only the exact per-host Access addresses, each bound to the committed deploy token list.

**Assembly.** The destroy-guard filter, which every planned Access change passes through: `access_family_table` and `access_birth_addrs`. `deploy-policy-gate.sh` judges its counts, and Q12 pins the table to the static resource blocks.

**Threat model.** Deliberate evasion as well as drift: this gate fronts the deploy webhook.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Create an app for a key outside the roster | RED |
| 2 | A second policy after a compliant first, with a different token | RED |
| 3 | A policy with decision `allow` or `bypass` | RED |
| 4 | A create together with a delete of an existing gated app | RED |
| 5 | The filter counts zero Access changes on a plan that has some | RED |
| 6 | A create at an address in the table but not in `access_birth_addrs` | RED |
| 7 | Suite: drop the token comparison | RED |

### Guard 4 — closed ingress set

**Property.** The live tunnel serves exactly the committed hostnames, each from its own host.

**Assembly.** The whole ingress list of the one tunnel config, read by `verify-tunnel-ingress-origin.sh` after apply and by `web1-mgmt-failover-gate.sh` on a plan.

**Threat model.** Accidental drift, including edits made outside Terraform.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Swap the web-1 and web-2 origins | RED |
| 2 | Add a wildcard rule above the per-host rules | RED |
| 3 | Add a second rule for a hostname after a compliant first | RED |
| 4 | Remove `ca_pool` from one per-host rule | RED |
| 5 | The route loop checks zero hosts | RED |
| 6 | Suite: the `host_id` comparison always matches | RED |

### Guard 5 — per-host release verdict

**Property.** A release run is green only if every deploying host reported this run's version from its own `deploy-status`.

**Assembly.** The shared dispatch helper, the only code that posts a release and reads its result. Both release jobs call it with hosts from `web-hosts.lock`.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | web-2 accepts, then its deploy fails | RED |
| 2 | web-2 is unreachable | RED |
| 3 | web-2 reports success from an earlier run of the same version | RED |
| 4 | The answer carries web-1's `host_id` on web-2's leg | RED |
| 5 | The host list is empty | RED |
| 6 | A host accepts with 202, then the poll times out | RED |
| 7 | The request carries `peers`, so web-2 is deployed twice | RED |
| 8 | `lock_contention` is read as this run's own failure or success | RED |
| 9 | Suite: the status fixture is always success | RED |

## Open Code-Review Overlap

- #14362, #14363 and #14364: fold into PR 3. All three are false-green reads of peer status, which per-host reads replace.
- #14386 (release health poll counts attempts): acknowledged. Same workflow, separate fault; it stays open.
- #14367 (empty `--capath` on pinned-CA calls): acknowledged. PR 3 does not touch the fan-out calls it names.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "one deploy-<key>. hostname per web host through the bastion's connector" | PR 1, PR 2 | mapped |
| 2 | "a private Hetzner load balancer in front of the web hosts for Inngest" | PR 0 records the drop | descoped — justification: the owner wrote "Drop the load balancer" on 2026-12-27 |
| 3 | "The plan must name what it assumes about step 3 and what to re-check before work starts" | "What this assumes about step 3" | mapped |
| 4 | "#13918 item 3 must land before the work starts" | Hard gate before PR 1 | mapped |
| 5 | "a release deploying to every web host" | PR 3 | mapped |
| 6 | "no Inngest path naming web-1" | Census section in PR 0 | descoped — justification: the owner wrote "move the Inngest criterion to step 7" on 2026-12-27 |
| 7 | "the load balancer cost (about EUR 5-6/month, already approved) in the expense ledger" | — | descoped — justification: nothing is bought once the load balancer is dropped |
| 8 | "how step 5 (#12869) adds web-3 to both" | "How step 5 adds web-3" | mapped |
| 9 | "Every production act needs my typed go naming the exact command" | Every merge and dispatch | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| PR 0 | "Drop the load balancer, move the Inngest criterion to step 7" | asked |
| PR 1 origins and bastion replace | "PR 1 before step 3's switch" | asked |
| PR 1 probe change and its alert | — | inferred — justification: with every host listed, one host down would leave the bastion's connector off |
| PR 2 | "one deploy-<key>. hostname per web host" | asked |
| PR 2 guard updates | — | inferred — justification: two existing guards refuse the new resources |
| PR 3 | "a release deploying to every web host" | asked |
| PR 3 roster file and dispatch helper | — | inferred — justification: five senders deploy to web hosts, and separate copies are how they drifted before |

### Split Assessment

- Subsystems touched: 6 — apps/web-platform, apps/factory-orchestrator, .github, scripts, tests, knowledge-base
- Planned files: about 50 | Estimated changed lines: about 1800
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 0, 1, 2 and 3 as above

## Acceptance Criteria

- [ ] PR 0: ADR-327, ADR-100, the census and the four issues state the owner's decisions of 2026-12-27.
- [ ] PR 1: after the bastion replace, the tunnel census reads two connectors, and the probe result names every roster host's `:9443` as verified.
- [ ] PR 2: `deploy-status` through each `deploy-<key>.` hostname returns that host's `host_id`, repeated enough to be served by both connectors.
- [ ] PR 2: a request without the service token gets 403 on every new hostname.
- [ ] PR 1: a test shows the connector stays off when web-1 is unreachable, and starts with an alert when only web-2 is.
- [ ] PR 2: `deploy.` is unchanged in the plan, and signed `deploy.` status reads succeed through both connectors after the apply.
- [ ] PR 3: a test proves one deploy per host per release, and that one host can be retried alone.
- [ ] PR 3: when only web-2 fails, `live-verify` runs and the email says production was updated.
- [ ] #12869 carries the version check in the serve gate (C6).
- [ ] PR 3: one release shows the new version on web-1 and web-2, each read through its own hostname.
- [ ] PR 3: tests show a red run for a host that fails, a host that is unreachable and a host that reports an old success.
- [ ] Every guard's mutation matrix runs in CI and behaves as listed.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled ten forks on 2026-12-27, and four more after two plan reviews the same day. Do not build the load balancer.
Dispatch per host, serially, serving host first. One static Access app per host. Keep `deploy.` until step 7. Replace the bastion before the
last jump switch. #14081 does not block step 4.

### Product

**Status:** reviewed
**Assessment:** The CPO agent signed off with conditions on 2026-12-27. The six conditions (C1 to C6) are in the phases and acceptance criteria above.

## Risks

- **web-1's future is undecided.** #14081 plans to replace web-1 in place, and ADR-327 says to retire it. This does not block step 4.
  The owner must settle it before any web-1 replacement.
- **A tolerant probe can serve errors for one host.** The Sentry alert and the per-host release verdict are what surface it.
- **PR 2 has no full revert.** Its Access pairs stay behind, unused.
- **The apply workflow is near its size gate** (`workflow-file-size.test.ts`). New `-target` lines stay minimal.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- Merging PR 2 changes live Access, DNS and the tunnel. Merging PR 3 changes how the next release deploys.
- A real bastion replace needs `confirm=REPLACE-bastion@<sha>`, with the value copied from the rehearsal's summary.
