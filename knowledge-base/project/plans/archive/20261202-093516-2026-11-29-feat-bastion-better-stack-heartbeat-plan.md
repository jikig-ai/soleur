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

## Enhancement Summary

**Deepened on:** 2026-11-29
**Sections enhanced:** Solutions 2-4, 6, 8, Merge Hold, Delivery, Phases 0, 2-4, Guards 1-5 (5 is new), Observability, Downtime & Cutover (new), IaC, Scope Check, ACs
**Agents used:** security-sentinel, architecture-strategist (with the verify-the-negative sweep), observability-coverage-reviewer,
test-design-reviewer; before that, plan review by DHH, Kieran, code-simplicity, CTO (devex and re-rulings), spec-flow-analyzer, a scoped advisor
consult and the full sharp-edges pass. The remaining catalogue seats were not run (seats were limited to small batches; no Rails, UI, data or legal surface).

### Key Improvements

1. The stamp path never existed on the host; every beat would have been `/fail`. It is now `/run/bastion-egress.ok`.
2. The URL travels base64 and its shape is fully specified; a raw newline would have been root cloud-config.
3. The rehearsal gets its own heartbeat stub and a second-beat wait, so it proves the egress row and the timer.
4. Cause-coded exits and one non-fatal first beat make a failed arm diagnosable with no shipper and no inbound path.
5. The Merge Hold reads can no longer lift falsely, and D1-D5 carry runnable commands and every outcome.

### New Considerations Discovered

- Egress at the vendor's addresses is effectively Cloudflare-wide by SNI (added by this PR's row, root only after review ruling F1; the archive's addresses are Canonical's own; for #12867).
- A frozen set that loses the vendor's address, or lost DNS, looks like host death.
- The plan itself raises `BASELINE_DECLARED_PROBES`, so that suite is red on this branch until work edits it.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

The dedicated bastion (`soleur-bastion`, born 2026-11-28) has no liveness signal. This plan gives it a
Better Stack heartbeat it pings itself every 60 s from a cloud-init systemd timer. When the egress
allowlist refresh is stale it sends `<url>/fail` with a reason instead of the beat. The heartbeat is
created paused by the per-merge apply, before any bastion replace. The host change is delivered later by an
owner-authorized `bastion-host-replace`, and the monitor is armed by unpause, poll, and rollback unless `up` (a beat is not observable while paused, ADR-117).

The PR says `Ref #13113`, not a closing keyword: Done-when needs a visible ping, and that needs two owner
acts after merge. The PR is built, reviewed and left unqueued while the #12931 merge freeze holds (Merge Hold).

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| A cloud-init edit plans a bastion replace | True: `hcloud_server.bastion` has `ignore_changes = [ssh_keys]` only | Delivered only by `bastion-host-replace` |
| The per-merge apply might replace or HALT on it | It cannot: the apply plans an explicit `-target` list, no listed address depends on a bastion address (grep of `*.tf`), and `-target` pulls upstream only. `host_creates` stays 0 | The heartbeat joins that list; nothing else of the bastion's does |
| `bastion-resources.txt` and both gates must be widened if the address can appear in a bastion plan | It can appear: `user_data` references its `.url`, so `-target=hcloud_server.bastion` includes it. It appears as `no-op`, because the per-merge apply created it first. `out_of_scope` in both gates already refuses any other action and prints the address. A list member may not be per-merge targeted, so listing it would forbid that order | No list change and no gate logic change; fixtures pin both directions (CTO Q2, R1) |
| #13149 may block delivery | It does not block creation: the failing check runs after the main `Terraform apply` step. PR #13155 (another session) is intended to fix it (its file list was still empty on 2026-11-29), and the #12931 reopen must be green end to end, so the hold also clears it | Nothing here touches either |
| The kernel marker ships here and both census exemptions go | No transport can be adopted inside this PR. The shared ingest token fails ADR-198 leg 3. `logtail_source` exists in the locked provider (11.2.0) but its `token` is not Sensitive: the drift cron's redaction masks only the first quoted value and the repo is public (ADR-218, #8124). git-data's out-of-band mint is compliant, but needs an owner go and a Doppler value before merge (a no-default variable fails every root plan) | Role row ships; its exemption goes. The marker and its exemption move to a tracked issue (CTO Q6). This narrows the brief, so it is also a scope row in `decision-challenges.md` |
| `host-kernel-cadence-12008.sh` not mentioned | Any ROLE_TABLE role in neither `REQUIRED_ROLES` nor `IGNORED_ROLES` is a problem row, and its suite compares the sets | `IGNORED_ROLES` gains `bastion`, tied to the ratchet by a test (CTO Q12) |
| Cost | 17 active heartbeats of 20 billed (expenses.md, 2026-11-14 invoice). Paused ones are unbilled; arming makes 18 | EUR/USD 0 incremental; a note in expenses.md and cost-model.md |

## Research Insights

**Premise validation (2026-11-29).** #13113, #12879, #12866, #12867, #13127, #13149, #9421, #12931, #12385, #8124
read OPEN. The route merged as 73904a4b4d. Collision pre-check: only this branch's own draft PR #13154. The
mechanism matches ADR-103 and ADR-117 (executable arming) and no ADR rejects it.

**Property list.** P1 a dead or cut-off bastion is seen. P2 a stale egress refresh is seen, and told apart from
P1 while the last good set still covers the vendor's current address and its name resolves. P3 merging changes nothing on the host and pages nobody. P4 the parity guard passes on the bastion row for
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

**Vendor facts.** `/fail` and an output body sent with `curl -d` are documented (https://betterstack.com/docs/uptime/cron-and-heartbeat-monitor/,
read 2026-11-29). The page does not say how an incident resolves after a later beat, and its examples use
`incidents.betterstack.com`; this account's URLs are `uptime.betterstack.com` (`git-data-liveness.sh` accepts only that shape
and its monitor is armed and up). If the provider ever returns another host, the script refuses it and the first beat
reports. D4 records what an incident shows; nothing depends on the body being displayed.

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

`bastion.tf`'s `templatefile` map gains `bastion_heartbeat_env_b64 = base64encode("HEARTBEAT_URL=${betteruptime_heartbeat.bastion.url}\n")` and
`bastion_heartbeat_b64 = base64encode(file("${path.module}/bastion-heartbeat.sh"))`. The render writes
`/etc/soleur/bastion-heartbeat.env` (`HEARTBEAT_URL=...`, root, `0600`, `encoding: b64`). Base64, never raw: a newline in a
vendor-returned value would otherwise become root cloud-config (the DSN precondition in `bastion.tf` exists for that). The script refuses a URL of the wrong shape
(§4); there is no Terraform precondition, as on every other heartbeat in this root (CTO R2).

### 3. The egress stamp and row (`bastion-egress.sh`)

- New ALLOW row, appended last (egress 13 pins three consecutive addresses): `uptime.betterstack.com
  soleur-egress: bastion-heartbeat.service`. It is mandatory like the others: on a refresh a soft-failed lookup would
  swap out the last good address (the header's rule 2). A vendor HTTP failure never wastes a replace; losing
  that name's DNS at FIRST boot would (stage `egress_load`), as losing Sentry's already does. A failed lookup on a later
  reboot is retried by the refresh timer at 2 minutes and kills nothing (CTO (i)).
- After the successful `nft -f`, write the integer seconds of `/proc/uptime` to
  `${BASTION_EGRESS_STAMP:-/run/bastion-egress.ok}`, via `mktemp` beside it (the boot and refresh units can overlap)
  and `mv`, guarded (`|| log`) because the script is `set -euo pipefail`. The path is directly under `/run`: nothing on the
  bastion creates `/run/soleur`, and `RuntimeDirectory=` would delete the stamp after each oneshot refresh (CTO R8).

### 4. The beat (`bastion-heartbeat.sh`, `.service`, `.timer`)

`apps/web-platform/infra/bastion-heartbeat.sh`, installed at `/usr/local/sbin/bastion-heartbeat.sh` (0755, base64):

- `set -uo pipefail`; refuse xtrace (exit 78); `umask 077`; test seams by env (`BASTION_HEARTBEAT_ENV`,
  `BASTION_EGRESS_STAMP`, `BASTION_HEARTBEAT_UPTIME`).
- Read `HEARTBEAT_URL` with `sed`, never `source`. Under `LC_ALL=C`, exactly one `HEARTBEAT_URL=` line and a whole-string
  match of `^https://uptime\.betterstack\.com/api/v1/heartbeat/[A-Za-z0-9_-]+$`, judged before any curl; otherwise one
  journal line, exit 102 (env file unreadable: 101), no request. A `?` would push `/fail` into the query and turn a fail into a success.
- Read the stamp and the uptime; only `^(0|[1-9][0-9]{0,9})$` counts.
- Fresh (`0 <= now - stamp <= 2700`): a plain request to the URL.
- Missing stamp while uptime is at most 2700 s: no request, one journal line, exit 106. `After=` covers a normal reboot
  only; after a failed boot lookup a beat could otherwise send a false `/fail` the moment the refresh loads the set.
- Otherwise: `POST <url>/fail` with body `reason=egress_refresh_stale age_s=<n|unknown>` (`unknown` for a malformed or
  future stamp, at once, and for a missing one past 2700 s). One reason (CTO R3).
- `curl --disable --noproxy '*' --proto =https --tlsv1.2 -g -sS --connect-timeout 5 -m 10 -o /dev/null 2>/dev/null -w '%{http_code}'
  --config - < <(printf ...)` (the `web-bash-synthetic.sh` form), so the URL is never in argv. `-f` does not fail a 3xx: any
  code not matching `^2[0-9][0-9]$` is a failed beat (so `-f` is dropped and the code decides). A failed request prints one line without the URL and exits with curl's rc,
  or 103/104/105 for a 3xx/4xx/5xx answer and 107 for any other answer with rc 0 (CTO, work phase), all outside the codes this curl call
  can return so one number names one cause. xtrace stays 78.

2700 s is "45 minutes", not "three misses": refresh runs every 15 minutes with systemd's default 1-minute accuracy, so
it can trip after two failed runs. Uptime seconds, not wall clock, so a clock step cannot fake staleness; `/run` and
uptime both reset on reboot. If egress never loaded, tcp/443 is closed and absence pages.
`/fail` travels the path it reports on: if the frozen set loses the vendor's address, or DNS is gone, the beat stops and absence
pages at 21 minutes, indistinguishable from host death. A missing stamp after a reboot likewise pages by absence first;
its `/fail` at 45 minutes only adds the reason.

`bastion-heartbeat.service`: oneshot, `After=bastion-egress.service network-online.target`, `TimeoutStartSec=30`,
`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, empty `CapabilityBoundingSet=`,
`PrivateDevices`, `ProtectKernelTunables`, `ProtectKernelModules`, `ProtectControlGroups`, `RestrictNamespaces`,
`RestrictSUIDSGID`, `LockPersonality`, `SystemCallFilter=@system-service`, `RestrictAddressFamilies=AF_INET AF_UNIX
AF_NETLINK`, `InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init`. Never `ProcSubset=pid` (it hides
`/proc/uptime`). B1 proves the beat under these; a directive B1 shows breaks it is dropped with a one-line reason. It runs as root: the nft
accept for this address admits only root (review ruling F1). `bastion-heartbeat.timer`: `OnBootSec=60`, `OnUnitActiveSec=60`,
`AccuracySec=1s`, `WantedBy=timers.target`.

In the post-settle runcmd item, after the `ssh_masked` check and before `cloud_init_complete`:

```sh
STAGE=heartbeat_timer; D=/run/soleur-stage-detail
systemctl enable --now bastion-heartbeat.timer || {
  timeout 10 systemctl show -p LoadState -p Result bastion-heartbeat.timer 2>&1 | tr '\n' ' ' > "$D" || true; exit 1; }
# One non-fatal first beat: without it a failed arm (D4) cannot be diagnosed off-host.
timeout 45 systemctl start bastion-heartbeat.service || {
  timeout 10 systemctl show -p Result -p ExecMainStatus bastion-heartbeat.service 2>&1 | tr '\n' ' ' > "$D" || true
  _emit "soleur-cloud-init boot stage" heartbeat_first_beat warning
  rm -f "$D"
}
```

Enabling is under `set -e`: it fails on a template or systemd fault, not a vendor one, the same class as the already
fatal `bastion-egress.timer` enable (CTO (ii)); the boot dies named `fresh_boot_not_ready_heartbeat_timer`. The first beat is
warning level, sets no `STAGE=`, and emits only on failure, so `HEALTHY_TRAIL` and boot-verify are unchanged (CTO R6).
`journalctl` is refused by the lint outside `_egress_why`, so the detail is `Result` and `ExecMainStatus` (newlines become spaces, as `_emit` deletes them). The
literal `systemctl enable --now bastion-heartbeat.timer` must stay intact: it is the manifest's evidence. Neither
`host-kernel-marker` nor `SOLEUR_HOST_KERNEL` may appear in the template, comments included: the ratchet reads the file.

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

Keep `hasReplaceLine(text, server)` as the text primitive. Its existing "row 4" maps every dedicated-host server through it
on the apply workflow and would red on the bastion (its `-replace` is only in the callee): move row 4 to the new resolver,
keeping its non-vacuity check. Add
`hasReplaceRoute(workflow, choice, server, readLocal)`, used by `checkHeartbeatParity`:

1. Parse the workflow YAML (`yaml`, as `terraform-target-parity.test.ts` does). An unparseable text is `false`.
2. The candidate jobs are those whose whole `if`, whitespace-normalised and anchored, is one of the two forms all four
   rows use: `github.event_name == 'workflow_dispatch' && <eq>` or `... && (<eq> || <eq>...)` (git-data). `<eq>` is
   `inputs.apply_target == '<choice>'`. A bare `<eq>`, `!(...)`, `!=`, `&& false` or an extra conjunct never matches. Zero
   candidates is `false` (CTO R7).
3. `readLocal` refuses symlinks, and the callee must declare `on.workflow_call`. A candidate with `uses:`: only `^\./\.github/workflows/[\w.-]+\.yml$` is followed, read through
   `readLocal` (default: the repo tree). Remote, unreadable, or unparseable is `false`. Check the `run:` strings of
   that callee's steps. One hop only: a callee job that itself `uses:` is not followed.
4. An inline candidate: check that job's own `run:` strings.
5. `hasReplaceLine` runs over the joined `run:` strings, so YAML comments, `name:` and `description:` text never count,
   and shell comments are stripped. Any candidate satisfying it passes.

This tightens the inline rows (registry, inngest, git-data) from "anywhere in the file" to "in the choice's own job".
Residuals, recorded in the header: an `echo` of the literal in a `run:` string still counts, and a step or callee `if:`
is not inspected. This is a parity check, not a supply-chain control.

### 7. Gates

`bastion-resources.txt` is unchanged except one comment naming `betteruptime_heartbeat.bastion` as a referenced upstream
address that must plan `no-op`. No gate logic changes (one stale header comment): both ABORTs already print the offending address (CTO R1). The
runbook carries the remedy: "run the per-merge apply until this address plans no-op, then re-dispatch". `policy_id` also
pulls `betteruptime_policy.inngest` upstream when `betterstack_paid_tier` is true, so a pending change there refuses bastion
plans too; the runbook says so.

### 8. Exposure reader

`ROLE_TABLE` gains `bastion|-` before `grok-dogfood|...` (the test's awk stops there). No decode branch: `roleof` skips a
`-` host and no marker rule returns `bastion`, so it reads `unknown` / `none`, and a forged row stays `unmapped` (CTO R5).
The role-row exemption in `host-state.test.sh` is removed and `bastion:bastion` joins its block-to-role loop. The
`km_census` arm stays, re-worded as a tracked exemption citing the new issue, with the `STALE-BASTION-EXEMPTION` ratchet kept;
`cen_fresh` copies `bastion-cloud-init.yml`, and a mutation row proves the ratchet plus a `NO-BASTION-CLOUD-INIT` arm.
Pinned literals that move: "role table lists the six roles", `hosts=6`/`hosts=7`, `unknown=` counts, `"6/0"`.

### 9. New issue (filed in Phase 0)

"feat(infra): SOLEUR_HOST_KERNEL marker for the bastion (its own Logs source)". Blocked on #8124 or an owner-authorized
source like git-data's; tied to #12385 (second-source reader). A bastion-own emitter with the shared grammar pinned by a
parity test (CTO Q7). The body carries `Mandated-By: wg-when-deferring-a-capability-create-a` (the filing hook requires an exit). Phase 0 also
comments on #8124 that its "third source" trigger fired and lists the marker on #12867; it should ride #12867's replace if that
edits the template. It must land before #12867 gives the bastion a consumer; it then flips the `km_census` exemption
and moves `bastion` from `IGNORED_ROLES` to `REQUIRED_ROLES` with an owner-set cadence.

## Merge Hold (#12931, CTO ruling D5)

`cloudflare-account-migration.md` "Merge freeze": no change under `apps/web-platform/infra/**` merges until the Phase 3
step 6 reopen, unless it belongs to #12931 or an exception is recorded there. `.github/workflows/apply-web-platform-infra.yml`
also wakes the push apply, so dropping the infra files would not avoid the hold. The PR is finished, reviewed and
**left unqueued**: no merge queue, no auto-merge. The hold is read, not asked:

```bash
# H1: a green manual-rerun whose `apply` job succeeded AND whose reason is the runbook's reopen. Prints run ids.
gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --branch main \
  --created '>=2026-11-29' -L 1000 --json databaseId,conclusion -q '.[]|select(.conclusion=="success")|.databaseId' |
while read -r id; do
  [ "$(gh run view "$id" --json jobs -q '[.jobs[]|select(.name=="apply")|.conclusion]|join(",")')" = success ] || continue
  gh run view "$id" --log | grep -q 'REASON: #12931 reopen' && echo "$id"
done
# H2: #12931 carries a report naming that run. An id that is not all digits is a hold (an empty one matches everything).
ID=<H1 id>; printf '%s' "$ID" | grep -Eqx '[0-9]+' && gh api repos/jikig-ai/soleur/issues/12931/comments --paginate \
  --jq ".[]|select((.body|contains(\"$ID\")) and (.body|test(\"reopen\";\"i\")))|.html_url"
```

H1 printed nothing on 2026-11-29, so the hold was on; on 2026-12-02 H1 and H2 both printed and the hold is lifted (see Operator Holds). Lifted only when H1 and H2 both print AND the comment H2 prints reports
the run green (read it: a comment may say the run was not the reopen). The owner's review comment that Phase 3 step 6
asks for must precede it. A read that errors is a hold. H1 demands a fully green run, so a reopen that is red only from
#13149 reads as held; that is the safe direction. **Fallback if the reopen is altered or skipped** (#13149's run 46215948868
already created the ruleset the reopen plan expects): the owner's own typed lift or exception on #12931 naming #13154.
Agents post under the same login, so a comment alone is not that. Keep #13154 **draft** until lifted, because the
ready-PR rule arms auto-merge. Pre-queue: merge main, re-run CI, confirm no bastion plan is in flight, and re-date
`arming_pending.expires` if the merge has slipped past early February 2027.

## Operator Holds

Discharged 2026-12-02 (evaluated by hand with H1 and H2 of "Merge Hold" above): H1 printed run 46495755226 (`apply`
success, `REASON: #12931 reopen`); H2 printed #12931 comment 7289711259, which reports that run green and the merge freeze
ended at 2026-11-30T19:37:21Z. The former hold, kept for the record: no change under `apps/web-platform/infra/**` merges
until the #12931 Phase 3 step 6 reopen, or the owner's typed lift naming #13154.

## Delivery after merge (not part of this PR)

| # | Act | Class |
|---|---|---|
| D1 | Judge by live state, not run colour (a red run may have applied; a green one may have skipped `apply`): the status form below prints exactly one match with `paused=true`. The literal `no heartbeat is named 'soleur-bastion-prd'`: no bastion dispatch; go to D1a. Any other failed read is no reading. Two (a cancelled apply that created before the state write): stop; deleting the one not in state is an owner act | agent, read-only |
| D1a | Only if D1 printed that literal: `gh workflow run apply-web-platform-infra.yml -f apply_target=manual-rerun -f reason='create soleur-bastion-prd (#13113)'`, then D1 again | owner's typed go naming the command |
| D2 | `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<live id> -f plan_only=true -f reason='bastion heartbeat rehearsal (#13113)'` | owner's typed go naming the command, plus the environment approval; it holds the shared apply group meanwhile |
| D1b | Boot evidence: the `bastion-boot-rehearsal` job of main's `infra-validation.yml` run at D2's commit is `success` and its log has `bastion-runcmd-rehearsal: PASS (`. If main moves before D3, redo D1b and D2 | agent, read-only |
| D3 | The same with `-f plan_only=false`, same commit as D2, quoting D2's run id. Not READY: no D4; follow the runbook's "Recovering a failed replace" (the heartbeat must still plan `no-op` on the recovery arm) | as D2 |
| D4 | Only after a READY verdict: the status form again (the id), then the arm form. `outcome=armed` and a following `status=up` are the ping proof. The owner is warned first: a `/fail` during the 150 s poll emails before the rollback | owner's typed go naming the command |
| D5 | Record PR: drop `arming_pending`, runbook state line, the C4 TARGET wording and ADR-327 "adopting", 18 active heartbeats in expenses.md and cost-model.md; closes #13113 | agent |

```bash
# Run from a clean detached worktree (the merge commit for D1, D2's commit for D4). Status (read scope). Arm (write scope; run with a 300 s tool timeout). Clean shell, no apply in flight.
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd'
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'ARMED_UNCONFIRMED="$HOME/.arm-one-books" BS_TOKEN="$BETTERSTACK_API_TOKEN" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-bastion-prd --id <id from status>'
```

D4 outcomes other than `armed`: `rolled-back` (no beat; monitor is paused, nothing pages). Read the cause with `doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --
scripts/sentry-issue.sh --host-events soleur-bastion --stage heartbeat_first_beat --start <D3 start> --end <now>` (UTC,
`YYYY-MM-DDTHH:MM:SS`); zero rows means passed, or not delivered (the emit is fail-open), or failed after boot, `live-not-up`, `unpause-unknown` and `rollback-failed` (the monitor may be live: follow the
recovery text in `git-data-luks-cutover-5274.md`, status first). A replace of an armed bastion emails the owner after 21
minutes; a persisting incident means boot-verify powered the host off.

#12879's AC13 rehearsal belongs to another session. It is safe before this merge or after D1. In between, an untargeted or bastion plan replaces the server (its user_data changed) and
shows the heartbeat as a create and the gate refuses it harmlessly. This is written to the runbook, not acted on.

## Implementation Phases

**Phase 0 — setup.** File the §9 issue (label `domain/engineering`, milestone `Post-MVP / Later`, the `Mandated-By:` line in
the body), then `gh issue edit <N> --add-blocked-by 8124`; post the #8124 and #12867 comments of §9. Re-check `gh pr view 13155` so line anchors near the apply job are current.

**Phase 1 — Guard 1, test first.** Write the `hasReplaceRoute` fixtures (RED), then the resolver. All existing
dedicated-host rows stay green; row 4 moves to the resolver.

**Phase 2 — the script, test first.** `bastion.test.sh` section HEARTBEAT (fake `curl` on PATH recording argv and stdin):
fresh beat, boundary 2700/2701, unreadable env (101), each answer class (103/104/105), missing at uptime 2700 (exit 106, no request) and 2701 (`/fail`), malformed, future stamp, bad URL (`?`, `#`, `/`, quote, newline, userinfo, foreign host, two lines), xtrace, curl failure, URL never in argv or output.
Then `bastion-heartbeat.sh`. The fake accepts exactly the two modelled argvs and exits 64
otherwise, with its refusal log asserted empty. Add real-curl rows through a PATH wrapper, `real-curl "$@" --connect-to
uptime.betterstack.com:443:127.0.0.1:$PORT --cacert CA` (flags appended: `--disable` must stay first), against a local TLS
server that sends `Content-Length`: 200, 302, 404, 429, stall (about 10 s: re-price the suite's floor row). The HTTP code decides
when it is 3xx-5xx, else curl's rc. Use a nonexistent env file or parent, never `chmod` (root). A static row asserts the
writer's and reader's default stamp paths are equal. The stdin-config form avoids
a new `| verb` producer, but re-read `PJ_TRIPLES` in `.claude/hooks/grep-q-pipe-guard.test.sh` and run that suite from a clean
tree. Extend the egress fixture resolver with `uptime.betterstack.com` and assert the stamp:
written on success, absent on a failed lookup, unchanged on a failed `nft`, and the refresh still succeeds with an unwritable
parent. `run_egress` uses `env -i`, so it must pass `BASTION_EGRESS_STAMP`. `MIN_CASES` (105) rises by the rows added.

**Phase 3 — render.** `bastion.tf`, `bastion-cloud-init.yml`, `bastion-egress.sh`, `uptime-alerts.tf`, the `-target` line,
the manifest row. `bastion.test.sh` `render()` gains the new map keys; EGRESS row for the new citation; BUDGET re-measured.
The rehearsal suite (read it before editing; it rejects unknown traffic by design):

- `render()` gains the new map keys. The heartbeat gets its OWN stub at `$PFX.22` with its own capture (GET beat 200, unknown
  path rejected by self-test), for B1, B2, B1-C and the 404 row; the other rows need only the `--add-host`. Sharing the Sentry
  stub's IP would prove nothing: its ALLOW row already opens that address. B1-E asserts `.22` is in the set. `events()` then
  needs no beat partitioning.
- `--add-host uptime.betterstack.com:$PFX.22` joins `ah` for EVERY row. The CA's `nameConstraints`
  (`permitted;DNS:$INGEST,permitted;DNS:decoy.example`) must also permit the name, and `.22` gets its own leaf. A SAN outside
  the constraint fails the chain (`error 47`), the Sentry name included.
- B1 waits at most 110 s (75 s planned; the `OnBootSec=60` elapse can land under 45 s after the explicit beat, so the pair can need the next one) for a second beat at least 45 s after the first (the explicit `systemctl start` makes the first, so only
  the second proves the timer), requires the exact GET path and zero `/fail`.
- A 404 row: the render differs only in the env line (a distinct URL path the stub answers 404). It asserts exactly one
  `heartbeat_first_beat` warning naming 104, still followed by `fresh_boot_ready`; `pred.py` allows `warning` for that stage only
  (its must-RED fixture for any other warning stays). It joins wave 3 (`FA B1-C`), so the deadline stays 780 s; a fourth wave
  would break the 18-minute derivation. Update `ROWS`, `WAVES`, `ROW_BOOTS`, `ROW_MODE`, `ROW_IMG`, `ROW_CASES` (B1-C too, if
  `healthy_rk` widens), `STATIC_CASES`, the literal `MIN_CASES=136` and the header.
- No forced-stale case: containers share the host's uptime (CTO R9).

**Phase 4 — parity and gates.** Generate the heartbeat's `no-op` entry from the LOCKED provider against a fake local API (replace,
failed-midway and recovery shapes, plus a live-unpaused monitor with `paused` ignored), not by hand; a schema is not a plan. Not
verified: that the locked provider accepts a fake API URL. If it does not, derive the entry from the schema and say so in the PR. `terraform-target-parity.test.ts` rows (Guard 3) and `TEST_FLOOR`; both gate suites (Guard 2).

**Phase 5 — exposure reader and cadence probe** (Guard 4).

**Phase 6 — docs.** ADR-327 addendum, `model.c4` (+ `scripts/regenerate-c4-model.sh`), runbook `bastion-host.md`,
encryption ledger, `component-map.md`, stale "no heartbeat" comments. (expenses.md and cost-model.md move in D5: the billed count changes on arming.)

**Phase 7 — verify.** The suites named in the ACs, `terraform fmt -check`, `terraform validate`, full registered infra suites in CI.

## Files to Edit

- `apps/web-platform/infra/uptime-alerts.tf`
- `apps/web-platform/infra/bastion.tf`
- `apps/web-platform/infra/bastion-cloud-init.yml`
- `apps/web-platform/infra/bastion-egress.sh`
- `apps/web-platform/infra/bastion.test.sh`
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `apps/web-platform/infra/lib/bastion-lint.py` (`BASTION_FILES` gains `bastion-heartbeat.sh`)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` 102 to 103, with its PLACEMENT/TRUTH/NO SUBSTITUTE comment: this plan's declared probe; already red on this branch)
- `.github/workflows/bastion-host-create.yml`, `.github/workflows/bastion-host-replace.yml` (stale "no heartbeat until #13113" text, including both summaries; write the state-independent wording of CTO ruling F7)
- `.claude/hooks/grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`, only if the derive count moves)
- `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` (stale comment "running with no heartbeat (#12879)")
- `.github/workflows/apply-web-platform-infra.yml` (one `-target` line)
- `plugins/soleur/lib/heartbeat-manifest.ts`
- `plugins/soleur/test/heartbeat-reprovision-parity.test.ts`
- `plugins/soleur/test/terraform-target-parity.test.ts`
- `tests/scripts/lib/bastion-resources.txt` (comment only)
- `tests/scripts/test-bastion-host-birth-gate.sh`, `tests/scripts/test-bastion-host-replace-gate.sh`
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`, `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
- `plugins/soleur/skills/cve-exposure/references/component-map.md`
- `scripts/followthroughs/host-kernel-cadence-12008.sh`, `scripts/followthroughs/host-kernel-cadence-12008.test.sh`
- `scripts/encryption-posture-ledger.json`
- `scripts/lib/bastion-boot-verify.sh` (header sentence "The bastion has no heartbeat until #13113")
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/architecture/decisions/ADR-103-dedicated-host-boot-heartbeats-require-guarded-reprovision-path.md` (short addendum)
- `tests/scripts/lib/bastion-host-replace-gate.sh` (stale header comment "an address step 3 or #13113 adds"; no logic change)
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated)
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`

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
- threshold: none, reason: the change touches only the consumer-less bastion and one paused monitor; no serving-path code changes, though the merge redeploys the container as any `apps/web-platform/**` merge does.
- **Threshold decision (challengeable):** `none` and not `single-user incident`, because step 3 (#12867), the first
  consumer, is gated on this work and carries its own threshold.

## Infrastructure (IaC)

### Terraform changes

Root `apps/web-platform/infra` (existing R2 backend). New: `betteruptime_heartbeat.bastion`. Changed: `hcloud_server.bastion`
`user_data`. No new provider, variable or secret. `provider "betteruptime"` reads
the existing Better Stack API variable (`variables.tf`; no GitHub credential is involved) through the `doppler run --name-transformer tf-var` both bastion jobs already use.

### Apply path

(b) replace, for the host: `bastion-host-replace` (D2, D3), destroy then create, about 10-20 minutes with no bastion, no
consumer affected. The monitor rides the per-merge apply. A bastion plan now needs the Better Stack API at refresh time.

### What the merge triggers

Derived from `on.push.paths`: `apply-web-platform-infra.yml` (creates the paused heartbeat), `version-bump-and-release.yml`
(`plugins/soleur/**`: a plugin release), `validate-vector-config.yml` (infra `.sh`), path-less main workflows (`ci.yml`), `web-platform-release.yml`
(`apps/web-platform/**` and `plugins/soleur/**`: the routine release deploy), `deploy-docs.yml` (`plugins/soleur/skills/**`),
`infra-validation.yml`. None touches the bastion.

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
  - mode: "egress allowlist refresh failing for 45 minutes while the last good set still covers the vendor"
    detection: "in-surface: bastion-heartbeat.sh reads bastion-egress.sh's stamp and posts /fail reason=egress_refresh_stale age_s=N"
    alert_route: "Better Stack email"
  - mode: "the frozen egress set no longer covers the vendor, or DNS is gone"
    detection: "absence only (indistinguishable from host death); triage by AC11's no-SSH steps"
    alert_route: "Better Stack email at ~21 minutes"
  - mode: "timer stops, unit fails, or non-2xx answers after boot"
    detection: "absence only; the first beat alone has an in-surface cause code"
    alert_route: "Better Stack email at ~21 minutes"
  - mode: "stamp malformed or from the future, or missing past 2700 s of uptime"
    detection: "in-surface: /fail reason=egress_refresh_stale age_s=unknown"
    alert_route: "Better Stack email"
  - mode: "the heartbeat timer cannot be enabled at boot"
    detection: "in-surface: fresh_boot_not_ready_heartbeat_timer in Sentry; boot-verify powers the host off"
    alert_route: "Sentry, the replace run, and its comment on #9421"
  - mode: "first beat fails at boot"
    detection: "in-surface: Sentry warning heartbeat_first_beat with Result and ExecMainStatus (curl rc; 101 env, 102 shape, 103-105 HTTP class, 106 skipped, 107 any other answer)"
    alert_route: "Sentry; read at D4"
  - mode: "per-merge apply cancelled, so the monitor was never created"
    detection: "heartbeat-live-reconcile absent-live (arming_pending does not exempt it), and D1"
    alert_route: "the nightly reconcile"
  - mode: "monitor left paused after delivery"
    detection: "heartbeat-live-reconcile fed-but-paused once arming_pending expires on 2027-02-15; check D3 ran before unpausing on it"
    alert_route: "the nightly reconcile"
logs:
  where: "journald on the host (bastion-heartbeat.service, bastion-egress*.service); no shipper"
  retention: "the host's journald; not read off-box; alertable states surface as a beat, a /fail, a Sentry boot event, or absence"
discoverability_test:
  command: "bash -c 'BS_TOKEN=$BETTERSTACK_API_TOKEN_READONLY exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd'"
  expected_output: "name=soleur-bastion-prd"
  credentials_required: "BETTERSTACK_API_TOKEN_READONLY (Doppler soleur/prd_terraform, via the doppler run form under Delivery) - a heartbeat's live state has no unauthenticated read"
```

Layers (`hr-observability-layer-citation`): layers 1-5 do not reach this host (no Sentry SDK, no Vector; CTO Q6/Q7). Beat, `/fail` and
absence are the Better Stack dead-man class (`inngest-heartbeat`); boot-verify and the reconcile are layer 6 (workflow run log);
the baked-DSN boot event (`heartbeat_first_beat`) sits outside 1-5 and is also printed in the replace run's trail (layer 6). The discoverability probe proves existence until D5, which changes its
expected output to `paused=false status=up`.

No soak criterion: closure is event-gated (D4), so no follow-through probe is enrolled. `arming_pending.expires` is the backstop.

## Downtime & Cutover

- **Offline-inducing operation:** D3, `-replace='hcloud_server.bastion'` (destroy then create). The merge itself replaces nothing.
- **Surface affected:** the bastion only. It has no consumer until #12867: no user path, deploy path or web host dials it.
- **Zero-downtime path evaluated:** blue-green (a second bastion, cut over, retire the first) is rejected. The private IP, host key
  and firewall attachment are singletons pinned by both gates, and there is no traffic to drain. Delivering the files to the
  running host without a replace is refused (`hr-prod-host-config-change-immutable-redeploy`, and sshd is masked).
- **Residual downtime:** about 10-20 minutes with no bastion, if READY; otherwise open-ended, because NOT READY powers the host off until an owner-dispatched recovery. It is accepted because nothing depends on the host,
  and it needs the owner's typed go (D3). **After #12867 this argument expires**; that plan must re-evaluate blue-green or a bounded drain-then-replace (ADR-327 step 3).
- **Other path:** a full-root apply before D3 would also replace the bastion; the runbook forbids it and its HALT text has an abort clause.
- **Verification and rollback per stage:** D1 (monitor exists, paused), D1b (boot rehearsal green), D2 (plan_only), D3 (READY or
  the runbook's "Recovering a failed replace"; boot-verify powers off an unready host), D4 (arm rolls back to paused). Reverting
  the template needs a second replace. Before D4 a paused monitor pages nobody; after it, a replace pages at about 21 minutes.

## Encryption Posture

```yaml
at_rest:
  - store: "bastion.baked_credentials_on_host (existing ledger row, amended in place)"
    mechanism: "plaintext-exception"
    evidence: "apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/soleur/bastion-heartbeat.env 0600 root, plus cloud-init's user-data copies (/var/lib/cloud, /run/cloud-init), hcloud user_data and Terraform state"
    defends_against: "nothing at rest; the disk holds no user data"
    does_not_defend: "any root on the host or a state reader obtains the heartbeat URL and can spoof or fail this one monitor's beat; a plan that destroys or replaces the monitor may print its url in public logs (tf_redact_random_ids covers only random_*)"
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
    services: "reads /run/bastion-egress.ok and /proc/uptime; sends one request to the Better Stack heartbeat"
    next: "nothing; Better Stack opens or resolves an incident"
    human_reentry: "pause the monitor in Better Stack, or ship a template change through bastion-host-replace"
    dedupe: "each beat is an idempotent state report on one monitor; Better Stack keeps one open incident per heartbeat"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with an addendum dated at implementation: monitor home and apply order; why the list is not widened; the
`/fail` semantics and numbers; the mandatory DNS row; that the egress set is not an exfiltration boundary (the vendor's
addresses are shared Cloudflare edges that answer for arbitrary sites by SNI, measured 2026-11-29; #12867 must treat egress
as Cloudflare-wide; same note in the `bastion-egress.sh` header); no log shipper and no kernel marker on the bastion, with the
ADR-198 leg 3 and ADR-218 reasons; step 3 must revisit grace and needs the marker issue first. No new ordinal. ADR-103 gains a short addendum: its `-replace` line may live in a local callee,
and is recognised only in the choice's own job.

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
| 4 | remote `uses: org/repo/.github/workflows/x.yml@sha`; the injected `readLocal` returns literal-bearing text and is asserted never called | RED |
| 5 | literal only in a different choice's callee | RED |
| 6 | literal only in a different choice's inline job of the same file | RED |
| 7 | the only job's `if` is `!=`, `!(<eq>)`, a bare `<eq>`, `... && false`, or has an extra conjunct (each fixture holds a live literal and differs from a PASS twin only in `if`) | RED each |
| 8 | second manifest row with no route after a compliant first | RED naming the second |
| 9 | dispatch: `checkHeartbeatParity` ignores the resolver (always true) | the RED fixtures 2-7 driven through it fail |
| 10 | callee unreadable, unparseable, a symlink, without `on.workflow_call`, two hops away, or the literal only in `name:`/`description:` | RED each |
| 11 | the literal names a server that only prefixes the row's (`hcloud_server.bastion2`) | RED |

**Harness rows.** Must-PASS, not canonical: a two-disjunct `if` (git-data's shape), with the choice first and with it second. Suite edit that must red: replacing `readLocal` with one that returns the caller's text.

**Anchor.** The real tree test resolves all declared rows; the choice option check stays independent.

### Guard 2 — both bastion gates on the heartbeat address

**Property.** A bastion plan passes either gate only if `betteruptime_heartbeat.bastion`, when present, is exactly `no-op`.

**Assembly.** Every `resource_changes` entry flows through each gate's `out_of_scope` counter; the allow-set is the list file beside it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | heartbeat `no-op` beside the canonical birth, replace and recovery plans | PASS |
| 2 | `["create"]` in each gate | RED naming the address |
| 3 | `["update"]` in each gate | RED naming the address |
| 4 | heartbeat `no-op` first, then a second foreign address `update` | RED naming the second (existing replace row 18; add the birth twin) |
| 5 | the address added to `bastion-resources.txt` | RED (list-absence row) |
| 6 | dispatch: the `out_of_scope` arm deleted from the gate | rows 2-3 fail (existing replace M13; add a birth mutant if the suite has none; a birth `delete` stays RED via the earlier `destroys` arm) |

**Harness rows.** Must-PASS, not canonical: the heartbeat absent from the plan (the pre-merge shape) still passes; its presence is pinned statically (Guard 3). `delete`/`forget`/replace shapes rest on the suites' existing address-agnostic rows (CTO R4).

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
| 8 | the `.url` reference only inside `/* */`, a string or a heredoc | RED each |

Rows 2, 6 and 7 may rest on existing tests, but only after a scratch mutation shows one of them going RED (CTO R4).

**Harness rows.** Must-PASS, not canonical: a heartbeat block with a trailing comment passes. `TEST_FLOOR` becomes the final declared count.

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
| 6 | `bastion` in neither set, or in both | RED each |
| 7 | exemption removed while `bastion` stays in `IGNORED_ROLES` | RED |

**Harness rows.** An untouched tree copy is clean; a reordered `IGNORED_ROLES` passes.

### Guard 5 — the beat reports what it measured

**Property.** A plain beat is sent only when the egress stamp is at most 2700 s old, and every other state is a `/fail`, a coded non-zero exit, or silence as §4 states.

**Assembly.** The one request site in `bastion-heartbeat.sh`, the one stamp write in `bastion-egress.sh` (after `nft -f`), and the ALLOW row; driven through the fake-`curl` and fixture-resolver harnesses of `bastion.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | 2700 moved by one either way | RED (2700/2701 rows) |
| 2 | beat and `/fail` targets swapped | RED |
| 3 | URL or integer regex anchors dropped | RED |
| 4 | stamp written before `nft -f` | RED (failed-`nft` row) |
| 5 | the stamp write's failure guard removed | RED (missing-parent row) |
| 6 | the second mandatory row (`uptime.betterstack.com`) removed from ALLOW | RED |
| 7 | `--proto`, `--noproxy`, `-g`, `--tlsv1.2` or `--disable` dropped | RED (fake exits 64) |
| 8 | dispatch: the script exits 0 before its request | RED (a beat is required) |

**Harness rows.** Must-PASS, not canonical: a stamp exactly equal to now. The fake's refusal log must be empty, and emptying the fake's argv model must red the suite.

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
| 8 | "Widen `tests/scripts/lib/bastion-resources.txt` and both bastion gates (birth and replace), with fixtures, if the heartbeat's address can appear in a bastion plan." [issue] | Solution 7, Guard 2 | mapped: fixtures; the list is deliberately not widened (CTO Q2) |
| 9 | "The heartbeat carries the bastion's egress-refresh health (for example the time of the last OK `bastion-egress.sh` run)." [comment] | Solutions 3, 4 | mapped |
| 10 | "Add the bastion's role row (and its kernel marker) to `plugins/soleur/skills/cve-exposure/scripts/host-state.sh` ROLE_TABLE." [comment] | Solution 8 | mapped for the row; marker descoped — justification: no transport adoptable inside this PR (ADR-198 leg 3, ADR-218/#8124; the compliant out-of-band mint needs an owner go first); Solution 9 tracks it |
| 11 | "Both ratcheted census exemptions ... must then be removed." [comment] | Solution 8 | one removed; the second descoped — justification: it can go only when the marker exists (ask 10) |
| 12 | "It must land before step 3 (#12867) gives the bastion its first consumer." [issue] | ADR addendum, D1-D5 | mapped |
| 13 | "must not leave a heartbeat paging for a host that does not ping yet" [brief] | Solution 1 | mapped |
| 14 | "the per-merge apply must not replace the bastion (nor HALT or go red on it ...)" [brief] | Reconciliation, Guard 3 | mapped |
| 15 | "Add it as a merge hold with a machine-checkable read (not an operator question)" [coordinator] | Merge Hold | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Solutions 1-8, Guards 1-5, Merge Hold | asks 1-15 | asked |
| `host-kernel-cadence-12008.sh` and its test | — | inferred — justification: its suite compares role sets and reds on a new ROLE_TABLE role |
| encryption ledger, ADR-327, C4, runbook | — | inferred — justification: plan phases 2.10/2.11 and the ledger's own `reevaluate_when` |
| Solution 4 first-beat probe, `bastion-lint.py` | — | inferred — justification: a failed arm is otherwise undiagnosable (CTO R6); the lint's file list must know the new script |
| ADR-103 addendum | — | inferred — justification: the resolver changes where its Decision says the `-replace` line lives |
| stale-text edits (`bastion-boot-verify.sh`, observability test, both bastion workflows), probe baseline | — | inferred — justification: both say the bastion has no heartbeat |
| Solution 9 issue | — | inferred — justification: wg-when-deferring-a-capability-create-a |

### Split Assessment

- Subsystems touched: 6 (`.claude` conditionally makes 7) — `apps/web-platform`, `plugins/soleur`, `.github`, `tests`, `scripts`, `knowledge-base`
- Planned files: 33 (derived from the two file lists) | Estimated changed lines: about 850
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR, over threshold by design. The manifest row reds without the resolver, its evidence needs the cloud-init line, and the role row reds without the probe edit (CTO Q10). Most files are tests and records.

## Acceptance Criteria

- [x] AC1 `bun test plugins/soleur/test/heartbeat-reprovision-parity.test.ts` passes with the `bastion` row and every Guard 1 row.
- [x] AC2 `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes with Guard 3; `TEST_FLOOR` equals `grep -cE '^\s*test\(' plugins/soleur/test/terraform-target-parity.test.ts` (416 against a floor of 414 before this PR; the slack is absorbed; new rows use plain `test(`, which the grep counts).
- [x] AC3 `bash tests/scripts/test-bastion-host-birth-gate.sh` and `bash tests/scripts/test-bastion-host-replace-gate.sh` pass with Guard 2; `bastion-resources.txt` still lists exactly five addresses.
- [x] AC4 `bash apps/web-platform/infra/bastion.test.sh` prints `bastion: PASS (` (a `SKIP-PARTIAL` exit 0 is not a pass; terraform on PATH): HEARTBEAT section, EGRESS with the new row, stamp rows, BUDGET under 32,768 bytes (measured number recorded in the PR).
- [x] AC5 CI's `bastion-boot-rehearsal` concludes `success` with `bastion-runcmd-rehearsal: PASS (`: two beats at least 45 s apart reached the heartbeat stub, the 404 row warned once, the healthy trail is unchanged.
- [x] AC6 `bash plugins/soleur/skills/cve-exposure/test/host-state.test.sh` and `bash scripts/followthroughs/host-kernel-cadence-12008.test.sh` pass with Guard 4.
- [x] AC7 `terraform validate`, `terraform fmt -check` and `tests/web-hosts-eu-pin.tftest.hcl` pass; regression-only: in the `hcloud_server.bastion` block (awk to its closing `^}`), `grep -c 'ignore_changes = \[ssh_keys\]'` is 1 and `grep -c ignore_changes` on non-comment lines is 1.
- [x] AC8 The URL is never in argv, logs or the world-readable script (HEARTBEAT rows; the render's base64 decodes to one `HEARTBEAT_URL=` line in a 0600 file).
- [x] AC9 `git diff --numstat origin/main...HEAD -- .github/workflows/apply-web-platform-infra.yml` has first field 1 and second field 0, and `plugins/soleur/test/workflow-file-size.test.ts` passes after merging main.
- [x] AC10 `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`, `bash tests/scripts/test-argv-bearer-sweep.sh`, `bash tests/scripts/test-bastion-host-replace-workflow.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, the C4 suites and `c4-count-parity.test.sh` pass.
- [x] AC11 The runbook carries: no-SSH triage for an absence page (Hetzner `GET /v1/servers?name=soleur-bastion` status and network metrics, Sentry boot events, the upstream checks of CTO ruling F9, and only then replace), no bastion dispatch before D1, the Better Stack API dependency, the arm section, "a replace of an armed bastion pages after 21 minutes", the D1-D4 command forms and outcomes, the leaked-URL escalation and its constraints (#13116), the no-op remedy sentence, the egress list, and the AC13 ordering note. `git grep -nE 'no heartbeat until #13113|no heartbeat \(#(13113|12879)\)' -- .github scripts apps/web-platform/infra plugins/soleur/skills/cve-exposure knowledge-base/engineering/operations/runbooks` prints nothing, `git grep -n 'not armed until D4' -- .github scripts apps/web-platform/infra` prints nothing and `git grep -c 'arm-heartbeats.sh --status soleur-bastion-prd' -- .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml` is non-zero for both (amended by CTO ruling F7, 2026-11-29: the wording is state-independent), and `host-state.test.sh`'s bastion exemption comment no longer cites #13113.
- [x] AC12 The marker issue exists, is cited by number in `km_census` and the cadence header, and names #12867 as its gate.
- [x] AC13 PR body: first line says merging creates one paused Better Stack heartbeat and triggers the routine release deploy and plugin release; then `Ref #13113`, the D1-D5 table, and the Merge Hold reads. No `Closes`. The PR is draft while the Merge Hold reads held.

## Domain Review

**Domains relevant:** Engineering, Finance (note only)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings Q1-Q13 (2026-11-29), recorded in `decision-challenges.md`. Main corrections: role row without marker, uptime-based stamp, mandatory DNS row, own boot stage, `arming_pending.expires`, the AC13/apply ordering, and the plan-review re-rulings R1-R9.

### Finance

**Status:** reviewed (ledger read)
**Assessment:** 17 to 18 active heartbeats inside the billed pack of 10 extra; no new charge. Ledger edits land in D5.

No UI surface, so no Product/UX gate.

## Test Scenarios

- unit: each Guard 1 row through `checkHeartbeatParity` with synthesized workflows.
- unit: `bastion-heartbeat.sh` against a fake `curl`, all stamp classes and both boundaries.
- unit: both gates over synthesized plans (Guard 2).
- unit: Guard 5 mutations.
- integration: the rendered template through `terraform console` (EGRESS, EMITTER, BUDGET).
- integration: real cloud-init boot with the stub endpoint (AC5).
- Regression: a paused dedicated-host-boot row with no route still fails.

## Dependencies & Risks

- **Merge freeze** (#12931): handled by the Merge Hold. Expect a re-sync and fresh CI after the reopen.
- **Rehearsal flake**: the suite installs from the live archive; a SKIP is not a PASS.
- **Vendor DNS at boot**: accepted (CTO Q5, (i)).
- **Main is red in `infra-validation`** at 0263cb8aa (`deploy-script-tests` shards 2/4 and 3/4), not from this branch; the rehearsal job there is green. Re-read before blaming this PR's CI.
- **Beat interval vs egress swap**: the ruleset loads in one transaction and keeps established flows.
- **Window between merge and D3**: the live host has no timer, the monitor is paused, nothing pages.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Do not write the kernel marker's names into `bastion-cloud-init.yml`, even in a comment.
- Do not add a test file with a new name under `infra/`: it needs shard, duration and vacuity registrations. Use `bastion.test.sh`.
- The mutation rows of the rehearsal edit exact template lines; keep the `curl linux-image-generic nftables systemd-timesyncd;` line untouched.
