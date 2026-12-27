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
- P5: adding web-3 is one roster entry plus the rows the census names.

**Cut list.**

- Private load balancer: buys nothing the Cloudflare load balancer does not already give (ADR-100).
- Wildcard `deploy-*` Access app: would cover hostnames nobody reviewed.
- Removing the host-to-host fan-out now: it is PR 3's way back.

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
| New Access apps are an ordinary Terraform addition | `deploy-policy-gate.sh` refuses any Access create on a routine apply | PR 2 carries a reviewed create rule for exact addresses |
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

### PR 1 — bastion origins and one host list

- [ ] Add `apps/web-platform/infra/web-hosts.lock` (key, private IP, deploy flag), pinned by test to `var.web_hosts`.
- [ ] Add a `deploy` boolean to `var.web_hosts`, true for web-1 and web-2.
- [ ] Read that file in the workflows that hardcode the IP list today, except `cutover-inngest.yml`, which step 7 owns.
- [ ] List every deploying host's `:9443` in `local.bastion_connector_origins` and in `bastion-connector-origins.lock`.
- [ ] Change the probe in `bastion-connector.sh`. The host that `deploy.` targets (web-1) must still verify, or the connector stays off. Any other unreachable origin becomes a named warning that alerts through Sentry. A certificate fault stays fatal (CPO condition C1).
- [ ] Accept one or two certificates in the trust anchor. A rotation (ADR-346) holds two, and today's probe demands exactly one.
- [ ] Keep the replace route strict: it fails unless each unreachable origin is declared down or not yet born.

Inert until the bastion is replaced: its `user_data` is read only at birth. After the merge comes a `plan_only` rehearsal,
then the real replace, each on its own go. Revert: plain before the replace, or a second replace after it.

### PR 2 — hostnames

- [ ] One Access app and one policy per deploying host, using `local.deploy_service_token_ids`.
- [ ] One proxied DNS record per host, with `depends_on` its policy, so no hostname exists before its gate.
- [ ] One tunnel ingress rule per host above the 404 rule, with the same `ca_pool`, verification and timeouts as `deploy.`.
- [ ] Extend the origin precondition in `tunnel.tf` to every per-host rule.
- [ ] A one-time create rule for the exact new addresses in the Access guard. It allows only `non_identity` and the committed token list.
- [ ] Update `web1-mgmt-failover-gate.sh` to the exact new ingress set, still closed.
- [ ] Show in the plan output that `deploy.`'s own Access app, policy, DNS record and ingress rule do not change (C2).
- [ ] Per-host rows in `verify-tunnel-ingress-origin.sh`, plus `-target` lines, the `noindex` rule and the factory deny lists.
- [ ] Update the C4 edge and the encryption ledger, and cite the bastion replace run's probe result in the PR.

`deploy.` keeps pointing at web-1 until step 7. Revert: an acknowledged destroy, with DNS and ingress removed before Access.

### PR 3 — releases per host

- [ ] Before the PR: read `deploy-status` through each hostname and match `host_id` to the right host.
- [ ] Order hosts by serving weight, serving hosts first. Today that means web-1, then web-2 (C5).
- [ ] Keep the `deploy` job for the serving host, sent through its own hostname without `peers`, so each host is deployed once (C3).
- [ ] Replace `verify-peer-deploy` with a separate serial job for the other hosts. Each leg posts to its own hostname and reads its own `deploy-status`.
- [ ] Failure rules. A host that accepts and then fails stops the rollout. An unreachable serving host stops it too. An unreachable drained host is recorded, the rollout continues, and the run ends red. After a 202, a timeout is a failure, never "unreachable" (C5).
- [ ] A failure on a later host ends the run red, but `live-verify` still runs and the email says production was updated. Its wait does not hold web-1's lock (C4).
- [ ] Allow a retry of one host without swapping the others (C5).
- [ ] Each leg has its own concurrency group and its own check against moving that host to an older version.
- [ ] Move `track.sh` and `key-rotate.sh` to the per-host loop. This closes #14362, #14363 and #14364.
- [ ] Leave `fan_out_to_peers`, `/hooks/deploy-peer` and `.peers` in place as the way back.

Revert: plain. It brings `peers` and the old fan-out back together.

## How step 5 (#12869) adds web-3

1. Rotate the webhook certificate to include web-3's IP (ADR-346, three PRs). `webhook-tls.tf` refuses the roster change without it.
   Every connector must load the two-certificate bundle, which may itself need a bastion replace.
2. If the bastion holds the jump, merge the drain to web-1.
3. Merge the web-3 entry with `lb_weight = 0` and `deploy = false`, its `host_kernel_web_3` heartbeat (C4) and its expense rows.
4. Replace the bastion, then the Inngest host, whose allowlist names web hosts. Then switch the jump back.
5. Create web-3. Then the C6 roster values, a fleet redeploy (C5) and the host-key pin (C7).
6. Set `deploy = true`: the hostname, Access gate, ingress rule and release leg all appear from that one flag. Check `host_id`, then run one release.
7. Before any host's weight is raised, the serve gate must refuse a host whose version differs from the serving host's (C6).
8. After the 3-day soak, serve it. A third Cloudflare load balancer endpoint is a new purchase for the owner to approve.

## Files to Edit

- PR 0: ADR-327, ADR-100, `knowledge-base/engineering/operations/web-host-bound-state-census.md`.
- PR 1:
  - `apps/web-platform/infra/`: `variables.tf`, `bastion.tf`, `bastion-connector.sh`, `bastion-connector-origins.lock`,
    `bastion-connector.test.sh`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh`, `web-hosts-fanout-parity.test.sh`
  - `tests/scripts/lib/bastion-host-replace-gate.sh`
  - `.github/workflows/`: `web-platform-release.yml`, `key-rotate.yml`, `inngest-key-rotate.yml`, `inngest-link-flip.yml`,
    `git-data-cutover.yml`, `apply-web-platform-infra.yml`
- PR 2:
  - `apps/web-platform/infra/`: `tunnel.tf`, `dns.tf`, `seo-rulesets.tf`, `scripts/verify-tunnel-ingress-origin.sh`,
    `tunnel-origin-relative-ingress.test.sh`, `tunnel-origin-request-types.test.sh`
  - `tests/scripts/lib/`: `destroy-guard-filter-web-platform.jq`, `deploy-policy-gate.sh`, `web1-mgmt-failover-gate.sh`
  - `.github/workflows/apply-web-platform-infra.yml`, `scripts/encryption-posture-ledger.json`,
    `apps/factory-orchestrator/worker/src/contracts.ts`, `knowledge-base/engineering/architecture/diagrams/model.c4`
- PR 3: `.github/workflows/web-platform-release.yml`, `apps/web-platform/infra/web-platform-release-peer-gate.test.sh`,
  `.github/actions/dispatch-web-redeploy/track.sh`, `scripts/key-rotate.sh`

## Files to Create

- `apps/web-platform/infra/web-hosts.lock` (PR 1)

## Infrastructure (IaC)

### Terraform changes

The existing `apps/web-platform/infra` root only. No new provider, secret or variable value.

### Apply path

PR 1 reaches the bastion only through `apply_target=bastion-host-replace`. PR 2 applies on merge through the `-target` list.

### Host fan-out

No SSH provisioner is added or changed.

### Distinctness / drift safeguards

The roster file is pinned to `var.web_hosts`, and the origins lock to `local.bastion_connector_origins`.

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
    detection: named warning from bastion-connector.sh probe
    alert_route: Sentry, stage tunnel_connector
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

**Property.** Every workflow and Terraform consumer deploys to exactly the hosts `var.web_hosts` marks `deploy = true`.

**Assembly.** `var.web_hosts` is the source. `web-hosts.lock` is the only copy, and a sweep of `.github/` and `scripts/` for web host IP lists finds every reader.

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

**Property.** The connector starts only if the `deploy.` target's `:9443` verifies and no reachable `:9443` origin fails verification.

**Assembly.** The single `probe` mode of `bastion-connector.sh`, which reads its origins from the rendered nft set, the same set the kernel enforces.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Second reachable origin serves a wrong certificate after a good first | RED |
| 2 | The `deploy.` target unreachable while web-2 verifies | RED |
| 3 | The parser returns fewer origins than the lock file | RED |
| 4 | The parser returns no origins | RED |
| 5 | Suite: the fake dialer always succeeds | RED |
| 6 | web-2 unreachable, web-1 verified | PASS with a named warning |

### Guard 3 — Access create rule

**Property.** A routine apply can create only the exact per-host Access addresses, each bound to the committed deploy token list.

**Assembly.** `access_family_table` in the destroy-guard filter, which every planned Access change passes through, and `deploy-policy-gate.sh`, which judges it.

**Threat model.** Deliberate evasion as well as drift: this gate fronts the deploy webhook.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Create an app for a key outside the roster | RED |
| 2 | A second policy after a compliant first, with a different token | RED |
| 3 | A policy with decision `allow` or `bypass` | RED |
| 4 | A create together with a delete of an existing gated app | RED |
| 5 | The filter counts zero Access changes on a plan that has some | RED |
| 6 | Suite: drop the token comparison | RED |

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

**Assembly.** The release job for web-1 and the serial job for the other hosts, both fed from `web-hosts.lock`.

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
| 8 | Suite: the status fixture is always success | RED |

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
| PR 1 probe change | — | inferred — justification: with every host listed, one host down would leave the bastion's connector off |
| PR 1 roster file | "how step 5 (#12869) adds web-3 to both" | asked |
| PR 2 | "one deploy-<key>. hostname per web host" | asked |
| PR 2 guard updates | — | inferred — justification: two existing guards refuse the new resources |
| PR 3 | "a release deploying to every web host" | asked |

### Split Assessment

- Subsystems touched: 6 — apps/web-platform, apps/factory-orchestrator, .github, scripts, tests, knowledge-base
- Planned files: about 35 | Estimated changed lines: about 1500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 0, 1, 2 and 3 as above

## Acceptance Criteria

- [ ] PR 0: ADR-327, ADR-100, the census and the four issues state the owner's decisions of 2026-12-27.
- [ ] PR 1: after the bastion replace, the tunnel census reads two connectors, and the probe result names every deploying host's `:9443` as verified.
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
**Assessment:** The CTO agent ruled ten forks on 2026-12-27. Do not build the load balancer. Dispatch per host, serially, web-1 first. One
Access app per host. Keep `deploy.` until step 7. Replace the bastion before the last jump switch. #14081 does not block step 4.

### Product

**Status:** reviewed
**Assessment:** The CPO agent signed off with conditions on 2026-12-27. The six conditions (C1 to C6) are in the phases and acceptance criteria above.

## Risks

- **web-1's future is undecided.** #14081 plans to replace web-1 in place, and ADR-327 says to retire it. This does not block step 4.
  The owner must settle it before any web-1 replacement.
- **A tolerant probe can serve errors for one host.** The named warning and the per-host release verdict are what surface it.
- **The apply workflow is near its size gate** (`workflow-file-size.test.ts`). New `-target` lines stay minimal.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- Merging PR 2 changes live Access, DNS and the tunnel. Merging PR 3 changes how the next release deploys.
- A real bastion replace needs `confirm=REPLACE-bastion@<sha>`, with the value copied from the rehearsal's summary.
