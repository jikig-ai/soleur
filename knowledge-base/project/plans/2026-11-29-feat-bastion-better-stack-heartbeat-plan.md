---
title: "infra: bastion Better Stack heartbeat (ADR-327 step 2b follow-up)"
date: 2026-11-29
slug: feat-bastion-better-stack-heartbeat
branch: feat-one-shot-13113-bastion-heartbeat
issue: 13113
refs: [13113, 9421, 12867, 12879, 12931, 13149, 12385, 8124]
type: feat
lane: cross-domain
priority: p3-low
domain: engineering
brand_survival_threshold: none
---

# infra: bastion Better Stack heartbeat (ADR-327 step 2b follow-up)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

The dedicated bastion (`soleur-bastion`, born 2026-11-28) has no liveness signal. This plan gives it a
Better Stack heartbeat it pings itself every 60 s from a cloud-init systemd timer. When the egress
allowlist refresh is stale it sends `<url>/fail` with a reason instead of the beat. The heartbeat is
created paused by the per-merge apply, before any bastion replace. The host change is delivered later by an
owner-authorized `bastion-host-replace`, and the monitor is armed after a measured beat.

The PR says `Ref #13113`, not a closing keyword: Done-when needs a visible ping, and that needs two owner
acts after merge. The PR is built, reviewed and left unqueued while the #12931 merge freeze holds (Merge Hold).

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| A cloud-init edit plans a bastion replace | True: `hcloud_server.bastion` has `ignore_changes = [ssh_keys]` only | Delivered only by `bastion-host-replace` |
| The per-merge apply might replace or HALT on it | It cannot: the apply plans an explicit `-target` list, no listed address depends on a bastion address (grep of `*.tf`), and `-target` pulls upstream only. `host_creates` stays 0 | The heartbeat joins that list; nothing else of the bastion's does |
| `bastion-resources.txt` and both gates must be widened if the address can appear in a bastion plan | It can appear: `user_data` references its `.url`, so `-target=hcloud_server.bastion` includes it. It appears as `no-op`, because the per-merge apply created it first. `out_of_scope` in both gates already refuses any other action. A list member may not be per-merge targeted, so listing it would forbid that order | No list change; fixtures pin both directions, and both ABORT lines gain a hint (CTO Q2) |
| #13149 may block delivery | It does not block creation: the failing check runs after the main `Terraform apply` step. PR #13155 (another session) fixes it, and the #12931 reopen must be green end to end, so the hold also clears it | Nothing here touches either |
| The kernel marker ships here and both census exemptions go | No compliant transport exists in this PR: the shared ingest token (source 2457081) fails ADR-198 leg 3 (single-purpose to the host), and a Terraform-managed source is declined by ADR-218 (#8124, `logtail_source.token` is not Sensitive) | Role row ships; its exemption goes. The marker and its exemption move to a tracked issue (CTO Q6). This narrows the brief, so it is also a scope row in `decision-challenges.md` |
| `host-kernel-cadence-12008.sh` not mentioned | Any ROLE_TABLE role in neither `REQUIRED_ROLES` nor `IGNORED_ROLES` is a problem row, and its suite compares the sets | `IGNORED_ROLES` gains `bastion`, tied to the ratchet by a test (CTO Q12) |
| Cost | 17 active heartbeats of 20 billed (expenses.md, 2026-11-14 invoice). Paused ones are unbilled; arming makes 18 | EUR/USD 0 incremental; a note in expenses.md and cost-model.md |

## Research Insights

**Premise validation (2026-11-29).** #13113, #12879, #12866, #12867, #13127, #13149, #9421, #12931, #12385, #8124
read OPEN. The route merged as 73904a4b4d. Collision pre-check: only this branch's own draft PR #13154. The
mechanism matches ADR-103 and ADR-117 (executable arming) and no ADR rejects it.

**Property list.** P1 a dead or cut-off bastion is seen. P2 a stale egress refresh is seen and told apart from
P1. P3 merging changes nothing on the host and pages nobody. P4 the parity guard passes on the bastion row for
the right reason. P5 both bastion gates admit the delivery plan and nothing more. P6 the exposure reader names
the bastion honestly.

**Cut list.** Logs shipping for egress health (P2 is bought by `/fail`). A second committed list of upstream
no-op addresses (P5 is bought by `out_of_scope` plus a static pin). A dedicated monitor for egress. A fatal first
ping at boot. A new workflow or a feeder. A new `*.test.sh` file (rows go into `bastion.test.sh`).

**Precedents.** `git_data_host_prd` (#9438): per-merge target, born paused, not in the per-merge arm list,
`arming_pending`, armed by `arm-heartbeats.sh --arm-one`. `registry_prd`: URL baked by `templatefile`, root curl
through a stdin config, and `registry-host-replace-gate.sh` keeps its two heartbeats out of its allow-set, so
they must plan `no-op`. `web-bash-synthetic.sh`: `/fail`.

**Learnings that shape this plan** (`knowledge-base/project/learnings/`):

- `best-practices/2026-07-09-terraform-source-guard-must-key-on-arming-class-not-ignore-changes-value.md`: the
  parity requirement keys on `arming`, never on `paused`. Unchanged here.
- `2026-11-19-a-reusable-workflow-hides-its-steps-from-every-suite-that-reads-the-caller.md`: the reason for Guard 1.
- `2026-07-20-adding-a-second-copy-of-a-guarded-literal-disarms-the-first.md`: resolve per choice, not whole-file.
- `2026-09-14-the-birth-gate-refused-the-real-birth-because-its-fixtures-never-showed-it-a-real-plan.md`,
  `2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`:
  gate by address; take the heartbeat's plan entry shape from the locked provider's schema (`terraform providers schema -json`).
- `best-practices/2026-07-14-cloud-init-templatefile-escaping-and-ci-deploy-payload-testing.md`: `$${}` and no `%{` in comments.
  The new script travels base64 (like `bastion-egress.sh`), so it needs no escaping.
- `best-practices/2026-06-03-oneshot-systemd-unit-inactive-is-healthy-report-the-timer.md`: never assert the oneshot is active.

**Measured.** Template plus base64 egress script is about 22 KB raw against Hetzner's 32,768-byte cap.
`uptime.betterstack.com` resolved to the same two addresses on three reads. `apply-web-platform-infra.yml` is
487,032 bytes; the ceiling this repo holds is 488,000, so the new `-target` line stays bare.

Functional-overlap and community discovery were skipped: the work is this repo's own infrastructure, so a
community registry has nothing to match.

## Proposed Solution

### 1. The monitor (`uptime-alerts.tf`)

`resource "betteruptime_heartbeat" "bastion"`: `name = "soleur-bastion-prd"`, `period = 60`, `grace = 1200`,
`call/sms/push = false`, `email = true`, `team_wait = 0`, `team_name = "Your team"`, `policy_id` as
`git_data_host_prd`, `paused = true`, `sort_index = 0`, `lifecycle { ignore_changes = [paused] }`. It is not in
`bastion.tf`: that file must declare exactly `bastion-resources.txt`.

Add `-target=betteruptime_heartbeat.bastion \` after `git_data_host_prd`'s pair in the `apply` job, with no comment. It is
NOT added to the per-merge arm list: an arm line would wait, roll back and fail every merge until the replace.

`grace = 1200` covers one 15-minute refresh window in which the vendor's address could move out of the allow set.
The page lands about 21 minutes after the last beat. #12867 must revisit it when the bastion gains a consumer.

### 2. The URL on the host

`bastion.tf`'s `templatefile` map gains `bastion_heartbeat_url = betteruptime_heartbeat.bastion.url` and
`bastion_heartbeat_b64 = base64encode(file("${path.module}/bastion-heartbeat.sh"))`. The render writes
`/etc/soleur/bastion-heartbeat.env` (`HEARTBEAT_URL=...`, root, `0600`). A precondition on `hcloud_server.bastion`
refuses a URL that is not `https://uptime.betterstack.com/api/v1/heartbeat/[A-Za-z0-9_-]+`. Under
`mock_provider "betteruptime" {}` with `command = plan` the URL is unknown, so the precondition defers; confirm by
running `tests/web-hosts-eu-pin.tftest.hcl`, and add an `override_resource` only if it does not.

### 3. The egress stamp and row (`bastion-egress.sh`)

- New ALLOW row: `uptime.betterstack.com  soleur-egress: bastion-heartbeat.service`. It is mandatory like the others:
  an optional row would break the header's rule 2. Consequence, recorded: an HTTP outage of the vendor never wastes
  a replace, but losing that name's DNS at boot would (stage `egress_load`).
- After the successful `nft -f`, write the integer seconds of `/proc/uptime` to
  `${BASTION_EGRESS_STAMP:-/run/soleur/bastion-egress.ok}` (temp file, then `mv`). A stamp write that fails is logged
  and does not fail the refresh; the beat then reports stale, which is visible.

### 4. The beat (`bastion-heartbeat.sh`, `.service`, `.timer`)

`apps/web-platform/infra/bastion-heartbeat.sh`, installed at `/usr/local/sbin/bastion-heartbeat.sh` (0755, base64):

- `set -uo pipefail`; refuse xtrace (exit 78); `umask 077`; test seams by env (`BASTION_HEARTBEAT_ENV`,
  `BASTION_EGRESS_STAMP`, `BASTION_HEARTBEAT_UPTIME`).
- Read `HEARTBEAT_URL` with `sed`, never `source`; refuse a shape other than §2's (one journal line, exit 1, no request).
- Read the stamp and the uptime; only `^(0|[1-9][0-9]{0,9})$` counts.
- Fresh (`0 <= now - stamp <= 2700`): a plain request to the URL.
- Otherwise: `POST <url>/fail` with body `reason=egress_refresh_stale age_s=<n>` or, for a missing, malformed or
  future stamp, `reason=egress_stamp_unreadable`.
- `curl --disable --noproxy '*' --proto =https --tlsv1.2 -g -fsS --connect-timeout 5 -m 10 -o /dev/null`, URL on a stdin
  config, so it is never in argv. A failed request prints one line without the URL and exits 1.

2700 s is "45 minutes", not "three misses": refresh runs every 15 minutes with systemd's default 1-minute accuracy, so
it can trip after two failed runs. Uptime seconds, not wall clock, so a clock step cannot fake staleness; `/run` and
uptime both reset on reboot. If egress never loaded, tcp/443 is closed and absence pages.

`bastion-heartbeat.service`: oneshot, `After=bastion-egress.service network-online.target`, `TimeoutStartSec=30`,
`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`. It runs as root: the nft
accept admits only root and `_apt`. `bastion-heartbeat.timer`: `OnBootSec=60`, `OnUnitActiveSec=60`,
`AccuracySec=1s`, `WantedBy=timers.target`.

In the post-settle runcmd item, after the `ssh_masked` check and before `cloud_init_complete`:

```sh
STAGE=heartbeat_timer
systemctl enable --now bastion-heartbeat.timer
```

Enabling is under `set -e` (a config bug is fatal, named `fresh_boot_not_ready_heartbeat_timer`). The ping itself is
not a readiness check, so it emits no stage and `HEALTHY_TRAIL` is unchanged. Neither `host-kernel-marker` nor
`SOLEUR_HOST_KERNEL` may appear in the template, comments included: the ratchet reads the file.

### 5. Manifest row

```ts
{
  name: "bastion",
  arming: "dedicated-host-boot",
  paused: true,
  feeder: { kind: "timer", evidence: { file: "apps/web-platform/infra/bastion-cloud-init.yml",
    pattern: "systemctl enable --now bastion-heartbeat.timer" } },
  replace_target: { choice: "bastion-host-replace", server: "hcloud_server.bastion" },
  arming_pending: { tracking_issue: 13113, expires: "2027-02-15" },
}
```

`expires` matches the encryption-ledger exception. If the merge slips past early February 2027, re-date it.

### 6. Replace-route resolution in the parity test

Keep `hasReplaceLine(text, server)` as the text primitive (its fixtures stand). Add
`hasReplaceRoute(workflow, choice, server, readLocal)`, used by `checkHeartbeatParity`:

1. Parse the workflow YAML (`yaml`, as `terraform-target-parity.test.ts` does). An unparseable text is `false`.
2. The candidate jobs are those whose `if` contains the exact token `inputs.apply_target == '<choice>'`, where the
   choice is one `||` disjunct (git-data's `if` has two). A `!=` never matches. Zero candidates is `false`.
3. A candidate with `uses:`: only `^\./\.github/workflows/[\w.-]+\.yml$` is followed, read through
   `readLocal` (default: the repo tree). Remote, unreadable, or unparseable is `false`. Check the `run:` strings of
   that callee's steps. One hop only: a callee job that itself `uses:` is not followed.
4. An inline candidate: check that job's own `run:` strings.
5. `hasReplaceLine` runs over the joined `run:` strings, so YAML comments, `name:` and `description:` text never count,
   and shell comments are stripped. Any candidate satisfying it passes.

This tightens the inline rows (registry, inngest, git-data) from "anywhere in the file" to "in the choice's own job".
Residual, recorded in the header: an `echo` of the literal in a `run:` string still counts.

### 7. Gates

`bastion-resources.txt` is unchanged, with one added comment naming `betteruptime_heartbeat.bastion` as a referenced
upstream address that must plan `no-op`. In both gates the `out_of_scope` ABORT gains one clause, printed only when
the offenders include that address: the per-merge apply creates it, so confirm `--status soleur-bastion-prd` and
re-dispatch. No verdict changes. Both suites' canonical PASS fixtures carry the heartbeat as `no-op`.

### 8. Exposure reader

`ROLE_TABLE` gains `bastion|-` before `grok-dogfood|...` (the test's awk stops there). The decode treats
`bastion` as it treats `git-data`: `unknown`, `source-not-read`. The role-row exemption in `host-state.test.sh` is
removed and `bastion:bastion` joins its block-to-role loop. The `km_census` arm stays, re-worded as a tracked
exemption citing the new issue, with the `STALE-BASTION-EXEMPTION` ratchet kept; `cen_fresh` copies
`bastion-cloud-init.yml`, and a mutation row proves the ratchet plus a `NO-BASTION-CLOUD-INIT` arm (as the registry has).

### 9. New issue (filed in Phase 0)

"feat(infra): SOLEUR_HOST_KERNEL marker for the bastion (its own Logs source)". Blocked on #8124 or an owner-authorized
source like git-data's; tied to #12385 (second-source reader). A bastion-own emitter with the shared grammar pinned by a
parity test (CTO Q7). It must land before #12867 gives the bastion a consumer; it then flips the `km_census` exemption
and moves `bastion` from `IGNORED_ROLES` to `REQUIRED_ROLES` with an owner-set cadence.

## Merge Hold (#12931, CTO ruling D5)

`cloudflare-account-migration.md` "Merge freeze": no change under `apps/web-platform/infra/**` merges until the Phase 3
step 6 reopen, unless it belongs to #12931 or an exception is recorded there. `.github/workflows/apply-web-platform-infra.yml`
also wakes the push apply, so dropping the infra files would not avoid the hold. The PR is finished, reviewed and
**left unqueued**: no merge queue, no auto-merge. The hold is read, not asked:

```bash
# H1: a manual-rerun whose `apply` job succeeded (every other dispatch target skips that job). Needs >= 1.
for id in $(gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --branch main \
    --created '>=2026-11-29' -L 50 --json databaseId,conclusion -q '.[]|select(.conclusion=="success")|.databaseId'); do
  gh run view "$id" --json jobs -q ".jobs[]|select(.name==\"apply\" and .conclusion==\"success\")|\"$id\""
done
# H2: #12931 names that run as the reopen. Needs >= 1 (substitute H1's id).
gh api repos/jikig-ai/soleur/issues/12931/comments --paginate --jq '.[]|select(.body|contains("<H1 id>"))|.html_url'
```

H1 printed nothing on 2026-11-29, so the hold is on. Lifted only when H1 and H2 both print. An exception is the owner's
own typed words on #12931 naming #13154; agents post under the same login, so a comment alone is not that.
A read that errors is a hold. Once lifted: merge main, re-run CI, confirm no bastion plan is in flight, then queue.

## Delivery after merge (not part of this PR)

| # | Act | Class |
|---|---|---|
| D1 | Confirm the push apply created the heartbeat: `arm-heartbeats.sh --status soleur-bastion-prd` reads `paused=true` and exactly one match. If the run was cancelled in the shared group (it happened on 2026-11-28, run 46194870154), the heartbeat is absent: do not dispatch any bastion route; re-run the apply per its runbook | agent, read-only |
| D2 | `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<live id> -f plan_only=true -f reason='bastion heartbeat rehearsal (#13113)'` | owner's typed go naming the command |
| D3 | The same with `-f plan_only=false`, same commit as D2, quoting D2's run id | owner's typed go naming the command |
| D4 | `--status` again (the id), then `arm-heartbeats.sh --arm-one soleur-bastion-prd --id <id>` with the runbook's `doppler run` form. `outcome=armed` and a following `status=up` are the ping proof | owner's typed go naming the command |
| D5 | Record PR: drop `arming_pending`, runbook state line, 18 active heartbeats in expenses.md; closes #13113 | agent |

#12879's AC13 rehearsal belongs to another session. It is safe before this merge or after D1. In between, a bastion plan
shows the heartbeat as a create and the gate refuses it harmlessly. This is written to the runbook, not acted on.

## Implementation Phases

**Phase 0 — setup.** File the §9 issue (label `domain/engineering`, milestone `Post-MVP / Later`, `--add-blocked-by 8124`
if the flag is supported). Re-check `gh pr view 13155` so line anchors near the apply job are current.

**Phase 1 — Guard 1, test first.** Write the `hasReplaceRoute` fixtures (RED), then the resolver. All four existing
dedicated-host rows stay green.

**Phase 2 — the script, test first.** `bastion.test.sh` section HEARTBEAT (fake `curl` on PATH recording argv and stdin):
fresh beat, boundary 2700/2701, missing, malformed, future stamp, bad URL, xtrace, curl failure, URL never in argv or output.
Then `bastion-heartbeat.sh`. Extend the egress fixture resolver with `uptime.betterstack.com` and assert the stamp:
written on success, absent on a failed lookup, unchanged on a failed `nft`.

**Phase 3 — render.** `bastion.tf`, `bastion-cloud-init.yml`, `bastion-egress.sh`, `uptime-alerts.tf`, the `-target` line,
the manifest row. `bastion.test.sh` `render()` gains the new map keys; EGRESS row for the new citation; BUDGET re-measured.
The rehearsal suite: new map keys in `render()`, an `--add-host uptime.betterstack.com:<stub>`, its name in the
stub certificate's SANs, and B1 assertions that the first beat reached the stub, that a forced-old stamp yields one
`/fail` with the reason, and that the timer is active. Update `ROW_CASES`/`STATIC_CASES` from the measured counts.

**Phase 4 — parity and gates.** `terraform-target-parity.test.ts` rows (Guard 3) and `TEST_FLOOR`; both gate suites (Guard 2).

**Phase 5 — exposure reader and cadence probe** (Guard 4).

**Phase 6 — docs.** ADR-327 addendum, `model.c4` (+ `scripts/regenerate-c4-model.sh`), runbook `bastion-host.md`,
encryption ledger, expenses.md, cost-model.md, `component-map.md`, stale "no heartbeat" comments.

**Phase 7 — verify.** The suites named in the ACs, `terraform fmt -check`, `terraform validate`, full registered infra suites in CI.

## Files to Edit

- `apps/web-platform/infra/uptime-alerts.tf`
- `apps/web-platform/infra/bastion.tf`
- `apps/web-platform/infra/bastion-cloud-init.yml`
- `apps/web-platform/infra/bastion-egress.sh`
- `apps/web-platform/infra/bastion.test.sh`
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `apps/web-platform/infra/lib/bastion-lint.py` (only if a HEARTBEAT structural row belongs there)
- `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` (stale comment "running with no heartbeat (#12879)")
- `.github/workflows/apply-web-platform-infra.yml` (one `-target` line)
- `plugins/soleur/lib/heartbeat-manifest.ts`
- `plugins/soleur/test/heartbeat-reprovision-parity.test.ts`
- `plugins/soleur/test/terraform-target-parity.test.ts`
- `tests/scripts/lib/bastion-resources.txt` (comment only)
- `tests/scripts/lib/bastion-host-birth-gate.sh`, `tests/scripts/lib/bastion-host-replace-gate.sh` (ABORT hint)
- `tests/scripts/test-bastion-host-birth-gate.sh`, `tests/scripts/test-bastion-host-replace-gate.sh`
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`, `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
- `plugins/soleur/skills/cve-exposure/references/component-map.md`
- `scripts/followthroughs/host-kernel-cadence-12008.sh`, `scripts/followthroughs/host-kernel-cadence-12008.test.sh`
- `scripts/encryption-posture-ledger.json`
- `scripts/lib/bastion-boot-verify.sh` (header sentence "The bastion has no heartbeat until #13113")
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated)
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`
- `knowledge-base/operations/expenses.md`, `knowledge-base/finance/cost-model.md`

## Files to Create

- `apps/web-platform/infra/bastion-heartbeat.sh`

## Open Code-Review Overlap

1 open scope-out names a planned file: #7098 (audit of `run:` bodies against `bash -e`, names
`apply-web-platform-infra.yml`). **Acknowledge:** this PR adds one `-target` line and changes no `run:` body's flags. #7098 stays open.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. No user path uses the bastion; a broken beat is a
  false or missing email to the owner.
- **If this leaks, the user's data is exposed via:** no route. The URL can only spoof a beat for one monitor; the host
  holds no user data.
- **Brand-survival threshold:** none
- threshold: none, reason: the change touches only the consumer-less bastion and one paused monitor, and cannot reach user data, money or a serving path.
- **Threshold decision (challengeable):** `none` and not `single-user incident`, because step 3 (#12867), the first
  consumer, is gated on this work and carries its own threshold.

## Infrastructure (IaC)

### Terraform changes

Root `apps/web-platform/infra` (existing R2 backend). New: `betteruptime_heartbeat.bastion`. Changed: `hcloud_server.bastion`
`user_data` and one precondition. No new provider, variable or secret. `provider "betteruptime"` reads
`var.betterstack_api_token` through the `doppler run --name-transformer tf-var` both bastion jobs already use.

### Apply path

(b) replace, for the host: `bastion-host-replace` (D2, D3), destroy then create, about 10-20 minutes with no bastion, no
consumer affected. The monitor rides the per-merge apply. A bastion plan now needs the Better Stack API at refresh time.

### Distinctness / drift safeguards

`ignore_changes = [paused]`. After merge the nightly drift plan shows `hcloud_server.bastion must be replaced` until D3; it
lands in the already-open drift issue #10835 and applies nothing. The URL sits in state, in user_data, and in cloud-init's copies.

### Vendor-tier reality check

`policy_id` is null on `betterstack_paid_tier = false`, as its siblings. 18 of 20 billed heartbeats after arming.

## Observability

```yaml
liveness_signal:
  what: "Better Stack heartbeat soleur-bastion-prd (betteruptime_heartbeat.bastion), pinged by bastion-heartbeat.timer"
  cadence: "60s beat, period 60 s, grace 1200 s"
  alert_target: "operator email from Better Stack"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf and apps/web-platform/infra/bastion-cloud-init.yml"
error_reporting:
  destination: "Better Stack incident through <url>/fail with a reason body; boot failures through the baked Sentry DSN"
  fail_loud: "an explicit /fail incident for stale egress; absence after 21 minutes for everything that stops the beat"
failure_modes:
  - mode: "bastion down, wedged, or cut off from the internet"
    detection: "absence of the beat (the host emits nothing)"
    alert_route: "Better Stack email"
  - mode: "egress allowlist refresh failing for 45 minutes"
    detection: "in-surface: bastion-heartbeat.sh reads bastion-egress.sh's stamp and posts /fail reason=egress_refresh_stale age_s=N"
    alert_route: "Better Stack email"
  - mode: "stamp missing, malformed or from the future"
    detection: "in-surface: /fail reason=egress_stamp_unreadable"
    alert_route: "Better Stack email"
  - mode: "the heartbeat timer cannot be enabled at boot"
    detection: "in-surface: fresh_boot_not_ready_heartbeat_timer in Sentry; boot-verify powers the host off"
    alert_route: "Sentry, the replace run, and its comment on #9421"
  - mode: "monitor left paused after delivery"
    detection: "heartbeat-live-reconcile fed-but-paused once arming_pending expires on 2027-02-15"
    alert_route: "the nightly reconcile"
logs:
  where: "journald on the host (bastion-heartbeat.service, bastion-egress*.service); no shipper"
  retention: "the host's journald; not read off-box, so every alertable state is also a beat, a /fail or a Sentry event"
discoverability_test:
  command: "bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd"
  expected_output: "name=soleur-bastion-prd"
  credentials_required: "Better Stack read-scope API token in BS_TOKEN - a heartbeat's live state has no unauthenticated read"
```

No soak criterion: closure is event-gated (D4), so no follow-through probe is enrolled. `arming_pending.expires` is the backstop.

## Encryption Posture

```yaml
at_rest:
  - store: "bastion.baked_credentials_on_host (existing ledger row, amended in place)"
    mechanism: "plaintext-exception"
    evidence: "apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/soleur/bastion-heartbeat.env 0600 root, plus cloud-init's user-data copies, hcloud user_data and Terraform state"
    defends_against: "nothing at rest; the disk holds no user data"
    does_not_defend: "any root on the host or a state reader obtains the heartbeat URL and can spoof or fail this one monitor's beat"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:no inbound path to the bastion"
in_transit:
  - connection: "bastion -> uptime.betterstack.com (heartbeat)"
    enforced_at: "apps/web-platform/infra/bastion-heartbeat.sh curl --proto =https --tlsv1.2 over the bastion-egress.sh allowlist"
    tls: "https / TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a holder of the URL spoofing beats; a rooted bastion beating while compromised"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "unchanged: LUKS would need an unlock secret on the same disk; the new value only spoofs one monitor"
  tracking_issue: "#12867"
  reevaluate_when: "the bastion stores anything beyond the OS, its host key, the Sentry DSN, its heartbeat URL and journald"
  expires_on: "2027-02-15"
```

The ledger's expiry is the existing one. Its "only secret is its own host key" wording is corrected in the same edit.

## Task Design

```yaml
tasks:
  - task: "bastion-heartbeat.timer on soleur-bastion"
    trigger: "systemd timer, OnBootSec=60 then every 60 s"
    services: "reads /run/soleur/bastion-egress.ok and /proc/uptime; sends one request to the Better Stack heartbeat"
    next: "nothing; Better Stack opens or resolves an incident"
    human_reentry: "pause the monitor in Better Stack, or ship a template change through bastion-host-replace"
    dedupe: "each beat is an idempotent state report on one monitor; Better Stack keeps one open incident per heartbeat"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with an addendum dated at implementation: monitor home and apply order; why the list is not widened; the
`/fail` semantics and numbers; the mandatory DNS row; no log shipper and no kernel marker on the bastion, with the
ADR-198 leg 3 and ADR-218 reasons; step 3 must revisit grace and needs the marker issue first. No new ordinal.

### C4 views

All three model files are read before the edit. External actors: none new. External systems: Better Stack is modelled
(`betterstack = system`). Containers: `bastion` is modelled, its description changes (egress list, "Its heartbeat is
#13113"). New edge: `bastion -> betterstack` beside `bastion -> sentry`. `views.c4` already includes both ends. Access
relationships: none change. Regenerate `model.likec4.json` and run `c4-code-syntax`, `c4-render` and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The addendum says "adopting" until D4; the record PR flips the state line.

## Guard Contract

### Guard 1 — replace-route resolution (`hasReplaceRoute`)

**Property.** A dedicated-host-boot heartbeat passes only if the job its own `apply_target` choice dispatches runs, inline or in its local callee, a live `-replace='<its server>'`.

**Assembly.** Every MANIFEST row with `arming: "dedicated-host-boot"` flows through `checkHeartbeatParity`, the one call site; the code read is the `run:` strings of the candidate jobs of `apply-web-platform-infra.yml` and of the one local file each `uses:` names.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | literal on a real callee `run:` line | PASS |
| 2 | literal only in a caller comment | RED |
| 3 | literal only in a callee comment (YAML, then shell) | RED |
| 4 | remote `uses: org/repo/.github/workflows/x.yml@sha` whose text holds the literal | RED |
| 5 | literal only in a different choice's callee | RED |
| 6 | literal only in a different choice's inline job of the same file | RED |
| 7 | `if: inputs.apply_target != '<choice>'` on the only job | RED |
| 8 | second manifest row with no route after a compliant first | RED naming the second |
| 9 | dispatch: `checkHeartbeatParity` ignores the resolver (always true) | the RED fixtures 2-7 driven through it fail |
| 10 | callee unreadable, unparseable, or the literal only in `name:`/`description:` | RED |

**Harness rows.** Must-PASS, not canonical: a two-disjunct `if` (git-data's shape) and a two-candidate choice where the second job carries the literal. Suite edit that must red: replacing `readLocal` with one that returns the caller's text.

**Anchor.** The real tree test resolves all declared rows; the choice option check stays independent.

### Guard 2 — both bastion gates on the heartbeat address

**Property.** A bastion plan passes either gate only if `betteruptime_heartbeat.bastion`, when present, is exactly `no-op`.

**Assembly.** Every `resource_changes` entry flows through each gate's `out_of_scope` counter; the allow-set is the list file beside it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | heartbeat `no-op` in the canonical birth, replace and recovery plans | PASS |
| 2 | `["create"]` | RED naming the address and the hint |
| 3 | `["update"]` | RED |
| 4 | `["delete"]`, `["delete","create"]`, `["create","delete"]`, `["forget"]` | RED each |
| 5 | heartbeat `no-op` first, then a second foreign address `update` | RED naming the second, without the hint |
| 6 | the list gains the heartbeat address (scratch copy) | birth: `create` then PASSES, so the shipped-list row asserting its absence is RED |
| 7 | gate's `out_of_scope` arm deleted (gate mutant) | rows 2-4 fail |

**Harness rows.** Must-PASS, not canonical: the heartbeat absent from the plan (the pre-merge shape) still passes; its presence is pinned statically (Guard 3). The suite's row counts are exact.

### Guard 3 — delivery shape (`terraform-target-parity.test.ts`)

**Property.** The bastion heartbeat is created paused by the per-merge apply, is in no bastion dispatch's `-target` list, and is baked by exactly one reference in `hcloud_server.bastion`.

**Assembly.** The saved-plan `-target` set, `OPERATOR_APPLIED_EXCLUSIONS`, `bastion-resources.txt`, both dispatch jobs' targets, the heartbeat block, and the comment-stripped `user_data` expression of `bastion.tf`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the `-target` line | RED |
| 2 | add the address to `bastion-resources.txt` or to a bastion job | RED |
| 3 | `paused = false`, or `ignore_changes` removed | RED |
| 4 | the `.url` reference moved to a comment or removed | RED |
| 5 | an arm line for it added to the per-merge arm list | RED |
| 6 | the heartbeat block references a bastion address | RED (closure) |
| 7 | the block renamed, so the extractor finds nothing | RED (non-vacuity) |

**Harness rows.** A compliant block with reordered attributes passes. `TEST_FLOOR` moves by the exact number of tests added.

### Guard 4 — role row, ratchet and cadence agree

**Property.** The bastion is a named role that reads `unknown` while its template emits no kernel marker, and the cadence probe ignores it exactly as long as that holds.

**Assembly.** `ROLE_TABLE`, the reader's per-role decode, the `hcloud_server` block census, `km_census`, and the probe's two role sets.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the `bastion` row | RED (block has no role row) |
| 2 | a forged `SOLEUR_HOST_KERNEL v=1 role=bastion` row in the fixture | bastion stays `unknown`; the row reads `unmapped` |
| 3 | the marker name appended to `bastion-cloud-init.yml` (a comment) | `STALE-BASTION-EXEMPTION` |
| 4 | `bastion-cloud-init.yml` removed | `NO-BASTION-CLOUD-INIT` |
| 5 | `bastion` moved to `REQUIRED_ROLES` while the exemption stands | RED |
| 6 | `bastion` in neither set | RED |

**Harness rows.** An untouched tree copy is clean; a reordered `IGNORED_ROLES` passes.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "`betteruptime_heartbeat.bastion` in `apps/web-platform/infra/`" [issue #13113] | Solution 1 | mapped |
| 2 | "an on-host timer in `bastion-cloud-init.yml`" [issue] | Solution 4 | mapped |
| 3 | "its row in `plugins/soleur/lib/heartbeat-manifest.ts`" [issue] | Solution 5 | mapped |
| 4 | "the egress allowlist row for the heartbeat endpoint" [issue] | Solution 3 | mapped |
| 5 | "the ping proof" [issue] | D4 | mapped (after merge, owner go) |
| 6 | "Teach `hasReplaceLine` ... to resolve the choice's caller job ... and follow its local `uses:` into the callee" [issue] | Solution 6, Guard 1 | mapped |
| 7 | "Add synthesized fixtures: the literal on a real callee line PASS, the literal only in a caller or callee comment RED, a remote `uses:` RED, and the literal in a different choice's callee RED." [issue] | Guard 1 rows 1-5 | mapped |
| 8 | "Widen `tests/scripts/lib/bastion-resources.txt` and both bastion gates (birth and replace), with fixtures, if the heartbeat's address can appear in a bastion plan." [issue] | Solution 7, Guard 2 | mapped: fixtures and hint; the list is deliberately not widened (CTO Q2) |
| 9 | "The heartbeat carries the bastion's egress-refresh health (for example the time of the last OK `bastion-egress.sh` run)." [comment] | Solutions 3, 4 | mapped |
| 10 | "Add the bastion's role row (and its kernel marker) to `plugins/soleur/skills/cve-exposure/scripts/host-state.sh` ROLE_TABLE." [comment] | Solution 8 | mapped for the row; marker descoped — justification: no compliant transport in this PR (ADR-198 leg 3, ADR-218/#8124); Solution 9 tracks it |
| 11 | "Both ratcheted census exemptions ... must then be removed." [comment] | Solution 8 | one removed; the second descoped — justification: it can go only when the marker exists (ask 10) |
| 12 | "It must land before step 3 (#12867) gives the bastion its first consumer." [issue] | ADR addendum, D1-D5 | mapped |
| 13 | "must not leave a heartbeat paging for a host that does not ping yet" [brief] | Solution 1 | mapped |
| 14 | "the per-merge apply must not replace the bastion (nor HALT or go red on it ...)" [brief] | Reconciliation, Guard 3 | mapped |
| 15 | "Add it as a merge hold with a machine-checkable read (not an operator question)" [coordinator] | Merge Hold | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Solutions 1-8, Guards 1-4, Merge Hold | asks 1-15 | asked |
| `host-kernel-cadence-12008.sh` and its test | — | inferred — justification: its suite compares role sets and reds on a new ROLE_TABLE role |
| encryption ledger, ADR-327, C4, runbook | — | inferred — justification: plan phases 2.10/2.11 and the ledger's own `reevaluate_when` |
| expenses.md, cost-model.md | — | inferred — justification: the heartbeat count those rows state changes on arming |
| stale-comment edits (`bastion-boot-verify.sh`, observability test) | — | inferred — justification: both say the bastion has no heartbeat |
| Solution 9 issue | — | inferred — justification: wg-when-deferring-a-capability-create-a |

### Split Assessment

- Subsystems touched: 6 — `apps/web-platform`, `plugins/soleur`, `.github`, `tests`, `scripts`, `knowledge-base`
- Planned files: 32 | Estimated changed lines: about 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR, over threshold by design. The manifest row reds without the resolver, its evidence needs the cloud-init line, and the role row reds without the probe edit (CTO Q10). Most files are tests and records.

## Acceptance Criteria

- [ ] AC1 `bun test plugins/soleur/test/heartbeat-reprovision-parity.test.ts` passes with the `bastion` row and every Guard 1 row.
- [ ] AC2 `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes with Guard 3; `TEST_FLOOR` equals the declared count rule.
- [ ] AC3 `bash tests/scripts/test-bastion-host-birth-gate.sh` and `bash tests/scripts/test-bastion-host-replace-gate.sh` pass with Guard 2; `bastion-resources.txt` still lists exactly five addresses.
- [ ] AC4 `bash apps/web-platform/infra/bastion.test.sh` passes: HEARTBEAT section, EGRESS with the new row, stamp rows, BUDGET under 32,768 bytes (measured number recorded in the PR).
- [ ] AC5 CI's `bastion-boot-rehearsal` concludes `success` with `bastion-runcmd-rehearsal: PASS (`: the beat reached the stub, a stale stamp gave `/fail`, the healthy trail is unchanged.
- [ ] AC6 `bash plugins/soleur/skills/cve-exposure/test/host-state.test.sh` and `bash scripts/followthroughs/host-kernel-cadence-12008.test.sh` pass with Guard 4.
- [ ] AC7 `terraform validate`, `terraform fmt -check` and the tftest pass; `rg -n 'resource "hcloud_server" "bastion"' -A60` shows no new `ignore_changes`.
- [ ] AC8 The URL is never in argv, logs or the world-readable script (HEARTBEAT rows; `/etc/soleur/bastion-heartbeat.env` is 0600 in the render).
- [ ] AC9 `wc -c .github/workflows/apply-web-platform-infra.yml` is at most 488000.
- [ ] AC10 `python3 scripts/lint-encryption-posture.py`, the C4 suites and `c4-count-parity.test.sh` pass.
- [ ] AC11 The runbook carries: no bastion dispatch before D1, the Better Stack API dependency, the arm section, "a replace of an armed bastion pages after 21 minutes", the egress list, and the AC13 ordering note. `rg -n 'no heartbeat until #13113'` over `scripts knowledge-base/engineering/operations/runbooks` prints nothing.
- [ ] AC12 The marker issue exists, is cited by number in `km_census` and the cadence header, and names #12867 as its gate.
- [ ] AC13 PR body: `Ref #13113`, the D1-D5 table, and the Merge Hold reads. No `Closes`. Auto-merge is off while H1 or H2 prints nothing.

## Domain Review

**Domains relevant:** Engineering, Finance (note only)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings Q1-Q13 (2026-11-29), recorded in `decision-challenges.md`. Main corrections to the draft: role row without marker, uptime-based stamp, mandatory DNS row, own boot stage, `arming_pending.expires`, and the AC13/apply ordering.

### Finance

**Status:** reviewed (ledger read)
**Assessment:** 17 to 18 active heartbeats inside the billed pack of 10 extra; no new charge.

No UI surface, so no Product/UX gate.

## Test Scenarios

- unit: each Guard 1 row through `checkHeartbeatParity` with synthesized workflows.
- unit: `bastion-heartbeat.sh` against a fake `curl`, all stamp classes and both boundaries.
- unit: both gates over synthesized plans (Guard 2).
- integration: the rendered template through `terraform console` (EGRESS, EMITTER, BUDGET).
- integration: real cloud-init boot with the stub endpoint (AC5).
- Regression: a paused dedicated-host-boot row with no route still fails.

## Dependencies & Risks

- **Merge freeze** (#12931): handled by the Merge Hold. Expect a re-sync and fresh CI after the reopen.
- **Rehearsal flake**: the suite installs from the live archive; a SKIP is not a PASS.
- **Vendor DNS at boot**: accepted (CTO Q5).
- **Beat interval vs egress swap**: the ruleset loads in one transaction and keeps established flows.
- **Window between merge and D3**: the live host has no timer, the monitor is paused, nothing pages.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Do not write the kernel marker's names into `bastion-cloud-init.yml`, even in a comment.
- Do not add a test file with a new name under `infra/`: it needs shard, duration and vacuity registrations. Use `bastion.test.sh`.
- The mutation rows of the rehearsal edit exact template lines; keep the `curl linux-image-generic nftables systemd-timesyncd;` line untouched.
