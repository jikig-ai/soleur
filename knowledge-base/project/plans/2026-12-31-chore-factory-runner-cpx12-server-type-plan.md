---
title: "chore(infra): factory runner server type cx23 to cpx12, with limits that fit 2 GB"
type: chore
date: 2026-12-31
slug: chore-factory-runner-cpx12-server-type
branch: feat-one-shot-14503-runner-cpx12
issue: 14503
lane: cross-domain
brand_survival_threshold: none
---

# Factory runner server type: cx23 to cpx12

## Overview

`runner-apply.sh --preflight none` failed on 2026-12-31 with `cx23 at hel1 available=false`. The cutover runbook
(section 2.2 item 2) and the validated variable already name cpx12 as the alternative. This PR commits that type.
The location (`hel1`), `runner_stage = "none"`, `runner_enabled = false` and every other value stay as they are.

cpx12 has half the memory and half the vCPUs of cx23, and the runner's memory limits were written for 4 GB. The CTO
agent ruled that the swap is right but needs a small companion change in this PR. No host exists and
`runner_commit_sha` is `null`, so the companion costs nothing now; after stage A2 it would cost a pin bump and a host
replace.

The PR body says `Ref #14503`, never `Closes`. The A1 stage change stays in draft PR #15061, rebased after this merges.

## Enhancement Summary

**Deepened on:** 2026-12-31. **Agents used:** CTO and CLO (rulings), code-simplicity-reviewer, architecture-strategist. The full
panel and the skill-matching fan-out were left out on purpose: this is a small change and the machine is shared.

1. The type change alone is unsafe on 2 GB: the 3g cap cannot bind. A small companion fixes it while it is still free.
2. `bootstrap.sh` unpacks in RAM; a cpx12 leaves almost no room for that.
3. What breaks was measured: one Terraform run and one mutation row.
4. Review found two more places that state this host's size or price (the Article 30 register and `cost-model.md`), and
   that nothing made the A2 commit pin include this fix. All three are now covered.

## Research Insights

**Server types** (Hetzner public pages, read 2026-12-31:
[regular performance](https://www.hetzner.com/cloud/regular-performance),
[cost optimized](https://www.hetzner.com/cloud/cost-optimized)):

| | vCPU | RAM | Disk | HEL1 price per month, excl. VAT, incl. IPv4 |
|---|---|---|---|---|
| cx23 | 2 (Intel/AMD) | 4 GB | 40 GB | EUR 5.99, shown "not available" |
| cpx12 | 1 (AMD) | 2 GB | 40 GB | EUR 9.99 |

EUR 9.99 is EUR 9.49 for the server plus EUR 0.50 for the IPv4, which has its own ledger row. The ledger's snapshot of
2026-12-27 already records EUR 9.49 from Hetzner's pricing API.

**What assumes 2 vCPU or 4 GB:**

| Place | Finding | Action |
|---|---|---|
| `apps/factory-runner/host/factory-runner.service` | `--memory 3g --memory-swap 3g` and a 2 GiB `/workspaces` tmpfs, no swap. On 2 GB neither limit can bind. Docker accepts such a cap (checked: a 1000g cap starts on a 30 GB machine), so nothing would report it: a runaway becomes a host-wide out-of-memory instead of one container restart | 1g / 1g / 512m |
| `apps/factory-runner/host/bootstrap.sh` | Unpacks Vector and cloudflared under `/run`, a RAM filesystem of about 10% of RAM. It needs about 180 MiB at once; `/run` on 2 GB is about 186 to 195 MiB (upstream default, unverified on a Hetzner image) | use `/var/cache` (ruling R6) |
| `contract/runner-wire.ts` `ADMISSION_CAP = 4` | Stages share one Node event loop, so the vCPU count never justified the 4. A synthetic stage writes a few KB | keep 4, correct the comment |
| LUKS (`luks-open.sh`) | cryptsetup 2.7.0 `pbkdf_adjusted_phys_memory_kb` caps the key derivation at half of physical RAM, and without swap at half of free RAM. The volume does not exist yet | none |
| CPU limits, systemd memory limits, image build | none exist on this path; the image is a pulled, digest-pinned node base. Same x86 architecture and disk size | none |
| Timeouts | runner start 600 s, LUKS 420 s, boot poll 20 min; the bastion already runs on cpx12 | none |

**What the type change breaks** (measured in a scratch copy with only the tfvars line changed):

- `infra/main.test.sh`: 347 passed, 2 failed. The two are `run "stage_host"` in `runner-stages.tftest.hcl` (13 of 14
  runs pass) and `R1m21_tfvars_secret_value` in `runner-closed-sets.sh`, whose `replace()` no longer matches.
- `infra/scripts/runner-scripts.test.sh`: 535 passed, 0 failed. Its cx23 fixture is self-contained and stays.
- With the new limits, `host.test.sh` fails only on its pinned `size=2g`.

**Contract cost.** `runner-apply.sh` compares `contract/` with `runner_commit_sha` only when a commit is pinned and the
set is not `none`. The pin is `null`, so the comment edit is free now. `worker/dist` contains neither the constant nor
the comment, so the Worker bundles do not change and no Worker redeploy enters Apply 0 or A1.

**Premise validation.** #14503 is open. This branch's draft PR is #15077. #15061 is an open draft and this project's own A1 PR. #15026 also names #14503
and touches `model.c4` and its generated JSON, not the runner files. Comment 8251825248 rule 1 matches this PR's scope.
Open code-review issues that name these files: none.

**Property List.** (1) The committed type is one the location can supply. (2) The container memory cap can bind on every
allowed type. (3) First boot does not depend on RAM left over in `/run`. (4) No committed statement about the host's
size or price is false at the attended apply.

**Cut List.** Deriving the cap from the server type (one fixed value fits both types); a memory alert (synthetic traffic
only); cpx22 (outside the validated set, and its cost is the owner's decision); decoupling the tests from the committed
values (belongs to the token-rehearsal PR).

## Files to Edit

1. `apps/factory-orchestrator/infra/runner.auto.tfvars`: `runner_server_type = "cpx12"`.
2. `apps/factory-orchestrator/infra/tests/runner-stages.tftest.hcl`: `"cx23"` to `"cpx12"` in the `stage_host`
   condition and its error message.
3. `apps/factory-orchestrator/infra/tests/runner-closed-sets.sh`: row `R1m21`, the `cx23` anchor to `cpx12`.
4. `apps/factory-runner/host/factory-runner.service`: `--memory 1g`, `--memory-swap 1g`, `/workspaces` `size=512m`;
   `/tmp` stays `size=64m`. One header-comment line: sized for the smallest type `runner_server_type` allows (2 GB);
   revisit triggers are in ADR-352.
5. `apps/factory-runner/host/bootstrap.sh`: `WORK="$(mktemp -d /var/cache/factory-runner-boot.XXXXXX)" || die workdir`.
6. `apps/factory-runner/host/host.test.sh`: `size=2g` to `size=512m`; two new rows (see Guard Contract); floor
   `347` to `349` and its count comment (`NET 46` to `NET 48`).
7. `apps/factory-orchestrator/contract/runner-wire.ts`: the `ADMISSION_CAP` comment only. New text: "Maximum concurrent
   stages admitted (`429 runner_busy` beyond it). Stages share one Node event loop, so the bound is memory (the
   workspace tmpfs), not vCPUs." No size in it: a copied number would cost a pin bump to correct after A2.
8. `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`:
   one short addendum plus bracketed pointers (see Architecture Decision).
9. `knowledge-base/engineering/architecture/diagrams/model.c4`: `cx23` to `cpx12` in `factoryRunner`; "2 GiB noexec
   tmpfs" to "512 MiB noexec tmpfs" in `factoryRunnerStateStore`.
10. `knowledge-base/engineering/architecture/diagrams/model.likec4.json`: regenerated with
    `bash scripts/regenerate-c4-model.sh`, never edited by hand.
11. `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`: section 2.2 item 2, only
    the sentence "The type is `cx23` by default, with `cpx12` as the validated alternative". Say that the committed type
    is `cpx12` since 2026-12-31 and `cx23` is the other allowed value. Leave the "On a FAIL before A1" lines and the
    section 3.2 sentence alone: #15061 rewrites both. Section 3.3, one added sentence: `runner_commit_sha` must contain
    PR #15077, at A2 and at every later pin change including a rollback. Check:
    (reworked in review, see ruling R4) `git grep -c -e '--memory 1g ' <pin> -- apps/factory-runner/host/factory-runner.service` prints a count of 1; no
    output means the pin is too old. Without this, an older ancestor of main would put the 3g unit on a 2 GB host.
12. `knowledge-base/operations/expenses.md`: the factory-runner row, which prices this host and asks for this update.
    Name `Hetzner CPX12 (factory-runner)`, amount `10.25`, 1 vCPU AMD x86, 2 GB RAM, 40 GB, EUR 9.49/mo at 1.08 FX,
    source link to the Hetzner page. Remove the `**Fallback:**` sentence and the EUR 5.49 / USD 5.93 text, so the row states
    one price, and say "committed type" because the variable default is still cx23. Keep `approved-not-billing` and the `verify_by` marker.

13. `knowledge-base/finance/cost-model.md`: in the "Not counted" list, `factory-runner` from `$7.09` to `$11.41`
    (10.25 + 0.62 + 0.54). No total changes.
14. `knowledge-base/legal/article-30-register.md`: PA-42 row (f) says "2 GiB". Append the CLO agent's marker right after
    `at most **23 h 30 min**` in "stage workspaces on a 2 GiB RAM-backed tmpfs", on the same line (it is a table cell).
    Keep the existing words and `last_reviewed`. Exact text:

    ```text
     [**Superseded 2026-12-31 (Ref #14503; fires on the merge of the pull request that carries it, void if unmerged), as to "2 GiB":** the tmpfs is smaller, because the committed server type changes to one with less memory. The size is not a retention period and is no longer stated here; the `/workspaces` mount in `apps/factory-runner/host/factory-runner.service` sets it. The 23 h 30 min limit, the RAM-backed storage, the data categories, the recipients and the location do not change, and no runner host is provisioned on this date.]
    ```

**Not edited:** `runner-variables.tf` (default, description and allowed list stay valid), `runner-scripts.test.sh` (its
cx23 fixture is self-contained), every other legal document (the CLO agent found no other one with a size or type).

## Files to Create

None.

## Implementation Phases

1. **Red first.** In `host.test.sh`, add the two rows and the new floor, and change the `size=` literal. Run it: the
   memory row, the bootstrap row and the `size=512m` row must fail. In the infra tests, change the two cx23 literals.
   Run the filtered stage test: `stage_host` must fail.
2. **Green.** Edit the unit, `bootstrap.sh` and the tfvars. Re-run both.
3. **Statements.** Contract comment, ADR addendum, `model.c4` and regenerated JSON, runbook sentences, ledger row, cost
   model, Article 30 marker.
4. **Verify** with the Acceptance Criteria, then the affected gate. CI's required `test` check runs the full battery.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing today; no runner host exists and no customer traffic reaches
  it. The owner would see a failed or unstable staging host at the later attended A2 apply.
- **If this leaks, the user's data is exposed via:** no new path; no secret, route or data flow changes, and the runner
  admits only synthetic `tenant-staging-*` tenants.
- **Brand-survival threshold:** none
- threshold: none, reason: the touched infra configures a staging host that is not provisioned and can only process synthetic tenants.
- **Threshold decision (challengeable):** `none` and not `aggregate pattern`, because no customer can reach this host.

## Guard Contract

Both rows were prototyped in a scratch copy on 2026-12-31. Every RED and PASS below was observed, except Guard 2 row 3,
which follows from the same count floor as Guard 1 row 4.

### Guard 1 — the container memory cap can bind

**Property.** In the first `ExecStart` of the committed `factory-runner.service`, the space-form `--memory` is at most
1 GiB (half of the RAM of cpx12, the smallest type allowed today), every space-form `--tmpfs` has exactly one non-zero
`size=` in k, m or g, and no other listed spelling sets memory, tmpfs, mount or shm size.

**Assembly.** The tokens of that first `ExecStart`. Refused spellings: `-m*`, `--memory=*`, `--memory-swap=*`,
`--tmpfs=*`, `--mount=*`, `--shm-size*`. The existing row that requires `--memory` to equal `--memory-swap` covers swap.

**Residuals, accepted under accidental drift (CTO ruling R1).** A reset and second `ExecStart`, drop-ins, `docker
update`, another container or unit, an unbraced variable, `nr_blocks=`, `docker-daemon.json`, edits to the installed
unit. Memory of other host units is outside this Property. A `--memory` unit the suite cannot read (`1gb`, `1.5g`) fails
only through the count floor, so raise the floor with every added row.

**Threat model.** accidental drift. The ceiling is a literal and does not follow the Terraform list; allowing a type
under 2 GB is an ADR-352 revisit trigger (CTO ruling Q2 and Q5).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `--memory` and `--memory-swap` back to `3g` | RED |
| 2 | keep `--memory 1g` and add a second flag, `--memory 3g` | RED |
| 3 | both values to `1025m` (just above the ceiling, another unit) | RED |
| 4 | suite: delete the new row | RED through the count floor |
| 5 | both values to `1024m` (permitted, not the canonical text) | PASS |
| 6 | `/tmp` without `size=`; `size=512m,size=2g`; `size=50%`; `size=0m` | RED, each |
| 7 | added `--memory=3g --memory-swap=3g`; `-m 3g`; `--tmpfs=/x:rw,size=2g`; `--mount=type=tmpfs,dst=/x`; `--shm-size 900m` | RED, each |

### Guard 2 — bootstrap does not unpack in RAM

**Property.** `bootstrap.sh` has exactly one non-comment line that contains `mktemp -d`, the pinned `WORK` line, whose
template is the literal `/var/cache/factory-runner-boot.XXXXXX` on the root disk.

**Assembly.** Every non-comment line of `bootstrap.sh`; the single `WORK` assignment is the chokepoint for all downloads.

**Residuals, accepted under accidental drift (CTO rulings R1, R6).** Other `mktemp` spellings, a later `WORK=`, writes
that do not use `$WORK`, a tmpfs mounted over `/var/cache`, scripts other than `bootstrap.sh`.

**Threat model.** accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | template back to `/run/factory-runner-boot.XXXXXX` | RED |
| 2 | keep the good line and add a second `mktemp -d /run/...` | RED |
| 3 | suite: delete the new row | RED through the count floor |
| 4 | a comment that mentions `mktemp -d /run/old` | PASS |
| 5 | template back to `${TMPDIR:-/var/tmp}/factory-runner-boot.XXXXXX` | RED |

Row text of the first two rows (the review added two more, and ruling R6 moved the directory to `/var/cache`):

```bash
ok "$(( $(to_bytes "$MEM") > 1073741824 ))" "NET --memory ($MEM) is at most 1 GiB, half of the smallest allowed type"

ok "$( [ "$(grep -vE '^[[:space:]]*#' "$B" | grep -F 'mktemp -d')" = 'WORK="$(mktemp -d /var/cache/factory-runner-boot.XXXXXX)" || die workdir' ]; echo $? )" "NET bootstrap unpacks its downloads on disk (/var/cache), not in /run"
```

The first goes after the "exceeds the summed tmpfs sizes" row, the second before "NET bootstrap refuses a non-sha256
digest" (after `B=` is set).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352; no new ADR. Add one addendum dated 2026-12-31 (#14503) before `## References`:

- the committed type is cpx12 (1 vCPU, 2 GB), because on 2026-12-31 the preflight reported cx23 unavailable at `hel1` and a
  read-only API check reported it unavailable in all three EU locations;
- limits are 1g memory, no swap, 512 MiB workspace tmpfs, valid on both allowed types; the cap stays at 4;
- downloads unpack in `/var/cache` (ruling R6);
- the commit pin must contain PR #15077, with the runbook's check;
- **revisit when** an engine is not synthetic or starts child processes, `ADMISSION_CAP` rises, a type under 2 GB is
  allowed, or the runner container exits 137. This extends the existing Consequences line on the real-engine gate.

Add the bracketed pointer `[**Amended 2026-12-31 (#14503):** see the addendum of that date.]`, with no values, at the D8 tmpfs bullet, the first Consequences bullet ("D8's 2 GiB tmpfs"), the A8 bullet, and A14's
`runner_server_type` and `--memory 3g` text. Do not rewrite the original sentences.

### C4 views

No element, actor, external system or relationship is added or removed: `factoryRunner`, `factoryRunnerStateStore`,
Hetzner, the tunnel and the Worker are already modeled. Two descriptions become false and are corrected (Files to Edit
9 and 10). No derived count changes.

## Infrastructure (IaC)

No new resource, provider, variable or secret. **Apply path:** none in this PR; the host is first created by the
attended A2 apply, so there is no downtime and no replace. Holds that stay in force: no `terraform apply`, no plan
against real state, no Hetzner resource and no Doppler secret read without the owner's go for the exact command. After
the merge the agent asks for that go for `runner-apply.sh --preflight none`, which reads secrets.

**Encryption posture:** no store, connection or cryptographic setting is added or changed, so no posture section applies.

## Downtime & Cutover

No serving surface goes offline. The type is a replace-class attribute of `hcloud_server.factory_runner`, but its count
is 0 at `runner_stage = "none"` and no such server exists in Hetzner. The merge itself applies nothing: this root has
no apply on push. Rollback before A2 is a revert of this PR.

## Observability

```yaml
liveness_signal:
  what: "the committed server type and memory cap (no host exists yet); at A2 the existing soleur-factory-runner-stg heartbeat"
  cadence: "per commit; 60 s once the host runs"
  alert_target: "operator email through Better Stack"
  configured_in: "apps/web-platform/infra/factory-runner-heartbeat.tf"
error_reporting:
  destination: "Better Stack source soleur-factory-runner-stg, shipped by the host's Vector"
  fail_loud: "runner-apply.sh prints `preflight FAIL: <type> at <location> available=<value>` and stops before any write"
failure_modes:
  - mode: "the container exceeds its memory cap"
    detection: "systemd row `Main process exited` (status 137) shipped by Vector; the cap now ends the container only, so Vector survives to ship it"
    alert_route: "heartbeat miss if it does not recover, then operator email"
  - mode: "bootstrap cannot unpack a download"
    detection: "runner-apply.sh finds no boot marker within 20 minutes and prints the last marker and the remaining causes"
    alert_route: "the attended apply itself"
logs:
  where: "journald, shipped to Better Stack"
  retention: "the source's configured retention, unchanged"
discoverability_test:
  command: grep -h -e '^runner_server_type' -e '^  --memory ' apps/factory-orchestrator/infra/runner.auto.tfvars apps/factory-runner/host/factory-runner.service
  expected_output: "cpx12"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Switch the factory runner's committed Hetzner server type from cx23 to cpx12, location unchanged (hel1)" | File 1 | mapped |
| 2 | "Update only the literals this breaks" | Files 2, 3 | mapped |
| 3 | "whatever infra/scripts/runner-scripts.test.sh really needs (it has its own cx23 fixture, which may stay; measure first)" | Research Insights: measured, no edit | mapped |
| 4 | "Check whether knowledge-base/operations/expenses.md or another cost note states a price for this runner host, and correct it only if it does and only from a citable Hetzner price" | File 12 | mapped |
| 5 | "Establish cpx12's real vCPU, RAM and disk from Hetzner's public documentation (cite it), then check what in the runner assumes 2 vCPU or 4 GB" | Research Insights tables | mapped |
| 6 | "get a binding CTO ruling on whether the swap is still safe as is, needs a small companion change in this PR, or should not be made" | Files 4 to 11 and 14, decision-challenges.md | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files 1, 2, 3, 12, 13 | asks 1, 2, 4 | asked |
| Files 4, 5, 6 | "needs a small companion change in this PR" | asked |
| File 7 | "contract/runner-wire.ts (near \"Maximum concurrent stages admitted\") justifies its limit with \"A cx23 has 2 vCPU\"" | asked |
| Files 8, 9, 10, 11 | — | inferred — justification: CTO ruling Q4; each file states the old type or limits as current, and the runbook and ADR are read during the attended apply |
| File 14 | — | inferred — justification: CLO ruling; the processing record would state a false size once the unit changes |

### Split Assessment

- Subsystems touched: 3 — `apps/factory-orchestrator`, `apps/factory-runner`, `knowledge-base`
- Planned files: 14 | Estimated changed lines: 95 (plus the generated JSON)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `git diff origin/main -- apps/factory-orchestrator/infra/runner.auto.tfvars` changes one line, to
      `runner_server_type             = "cpx12"`.
- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` with Terraform 1.10.5 first on `PATH`: 0 failed. It includes
      the `stage_host` run and row `R1m21`.
- [ ] `bash apps/factory-runner/host/host.test.sh`: 0 failed; both new rows were seen failing before the unit and
      `bootstrap.sh` were changed.
- [ ] `git diff origin/main -- apps/factory-orchestrator/contract` touches only the comment above `ADMISSION_CAP`, and
      `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` passes with `worker/dist` unchanged.
- [ ] `git grep -n cx23 -- apps/factory-orchestrator apps/factory-runner` hits exactly 7 lines: 4 in
      `runner-variables.tf` and 3 in `scripts/runner-scripts.test.sh`.
- [ ] `git grep -nE 'size=2g|--memory(-swap)? 3g|2 GiB' -- apps/factory-orchestrator apps/factory-runner` prints nothing.
- [ ] `git diff origin/main -- knowledge-base/legal` is one line, with the original words of row (f) intact.
- [ ] `bash scripts/regenerate-c4-model.sh` leaves no further diff after the commit.
- [ ] CI's required `test` check is green on the pushed head.
- [ ] The PR body says `Ref #14503`, closes nothing, and tells #15061 to correct its new text "Try `cpx12` at `hel1`
      first" at its rebase.

## Domain Review

**Domains relevant:** Engineering, Operations, Legal

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent gave binding rulings on sizing, the cap, documentation and revisit triggers. They are in
`knowledge-base/project/specs/feat-one-shot-14503-runner-cpx12/decision-challenges.md`.

### Operations

**Status:** reviewed
**Assessment:** the ledger row already named this fallback, its price and the edit to make, so no leader was spawned.
The difference is EUR 4.00 a month, and only once the A2 apply creates the host.

### Legal

**Status:** reviewed
**Assessment:** the CLO agent ruled: one marker in the Article 30 register, no other legal file, nothing further for the
type change, because vendor, DPA, location, retention and security measures stay the same.

## Open Code-Review Overlap

None.

## Risks

- **#15061 conflicts at rebase** in the tfvars and the stage test. Expected: it is rebased after this merges and changes
  other lines. The runbook sentence it rewrites is not touched here.
- **#15026 also regenerates `model.likec4.json`.** Whichever merges second re-runs the generator.
- **A red suite on main is not ours:** `git-data-runcmd-rehearsal.test.sh` (#15045, fixed in open PR #15037).
- **cpx12 stock is a point-in-time reading.** The preflight re-checks it before every write.
- **Not yet measured:** the runner's real memory use and the `/run` size on a cpx12. No host exists; neither is
  reported by the host. The signal is a runner container exit 137, which Vector ships. The new limits do not depend on either estimate being exact.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only filler text, or omits the threshold fails
  `deepen-plan` Phase 4.6.
- `R1m21` is a `replace()` with no anchor count: a wrong anchor changes nothing and the row fails for a confusing reason.
  Keep the exact column spacing.
