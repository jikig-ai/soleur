---
title: "feat(infra): stop piping core dumps on the web hosts and log the app container's memory"
date: 2026-12-30
slug: feat-broker-host-prep-core-pattern-memory
branch: feat-one-shot-broker-host-prep-11637
issue: 11637
refs: [11637, 13946]
closes: [14393]
pr: 14987
type: feature
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(infra): stop piping core dumps on the web hosts and log the app container's memory

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

This is the second preparation pull request for the credential broker in Jikigai's own workspace. The broker stays off everywhere. No feature flag, Flagsmith or Doppler value changes.

It does five things:

1. **Crash dumps (Gate B-3).** Both web hosts hand crash dumps to a program, so the kernel ignores the zero core limit the broker's hook and injector run under. One small script points `kernel.core_pattern` at a path that cannot exist, on both running hosts and on every fresh host.
2. **Memory line.** Each deploy logs one line with the app container's memory and the host's free memory, judged against 3,072 MiB used and 1,024 MiB free. It never fails a deploy.
3. **FR-S2 leftovers.** Two `-target` lines and two census entries go away.
4. **#14393.** Its three remaining test-helper tasks are done and the issue closes.
5. **Archived plan.** AC8, AC17 and AC18 of the previous plan are ticked with evidence notes. AC19 stays open.

**Merging this pull request changes both live web hosts, automatically.** The merge is therefore the held act. The pipeline ends at a green, reviewed pull request. See "Operator Holds".

## Research Insights

### Premise validation

| Premise | Read on 2026-12-30 | Result |
|---|---|---|
| #11637, #13946, #14393 are open | `gh issue view` | Held |
| Both hosts pipe core dumps | Better Stack, last 24 h: `soleur-web-platform` 07:45:20Z and `soleur-web-2` 07:47:25Z both logged `core_dump_posture_probe status=warn core_limit_soft=0 core_limit_hard=0 core_pattern_piped=true` | Held |
| `environments/fr-s2-probe` is gone, `environments/infra-privileged` exists | `HTTP/2.0 404 Not Found` and `HTTP/2.0 200 OK` | Held |
| The FR-S2 probe scripts are retired | #14682, `3e57c592c6` | Held |
| `cronFailureRouting` in `sentry-monitor-iac-parity.test.ts` | Not on main | **Stale.** The live code is `attributeValue` in `sentry-cron-monitor-routing-parity.test.ts` |
| Another pull request names #13946 | #14883, the injector re-pin, another session's work | Reported, not a duplicate |

### Properties this plan must buy

- **P1** On each running web host the kernel hands no core dump to a program or a socket, and writes no core file.
- **P2** P1 holds again at every boot, also after an apport or systemd-coredump package upgrade. Between an upgrade and the next boot, the deploy probe is what shows a change.
- **P3** A fresh web host gets the same setting from its image, and reports the value it read back.
- **P4** Every deploy logs the app container's memory and the host's free memory in a closed grammar.
- **P5** The two retired FR-S2 addresses are no longer targeted by the per-merge apply.
- **P6** A route or unrouted-map name inside a quoted value never counts as routing.

### Cut list

- A boot-time unit that re-asserts `core_pattern`: buys P2, which the sysctl drop-in plus a masked apport already buy. The deploy probe shows drift.
- A second baked file for the sysctl drop-in: the script writes it, so one file is the only copy.
- A new test suite: `ci-deploy-broker-probes.test.sh` already owns Gate B-3, and a new suite would touch files another branch is editing.
- An alert on the new line: nothing depends on it while the broker is off.

### Facts the design rests on

- **Piped dumps ignore the limit.** core(5): `RLIMIT_CORE` is not enforced when `core_pattern` is a pipe. Linux also has socket patterns, `@` and `@@`, which do not check the limit either. A plain path does check it.
- **What else writes `core_pattern`.** systemd's PID 1 writes `|/bin/false` early at boot, then `systemd-sysctl` applies `/etc/sysctl.d`. `apport.service` starts later (`multi-user.target`) and writes its own pipe, which would beat any sysctl file. systemd-coredump ships `/usr/lib/sysctl.d/50-coredump.conf`, which a `99-` file beats.
- **The two hosts differ.** web-1 runs Ubuntu 24.04 and web-2 runs 26.04, so the script must not assume apport is installed.
- **`user_data` edits do not reach running hosts.** `hcloud_server.web` has `ignore_changes = [user_data, ...]`, so adding a baked file changes the content hash but replaces nothing.
- **Host memory today.** web-1 has about 6,359 MiB available and web-2 about 2,690 MiB. web-2 has about 3,800 MiB in total, so it cannot show 3,072 used and 1,024 free at the same moment.

### Institutional learnings applied

- `2026-06-14-inline-remote-exec-body-outside-config-hash-is-a-silent-no-op.md`: all logic lives in the script, whose hash is the trigger.
- `build-errors/2026-07-02-dockerfile-copy-of-dockerignored-path-breaks-release-build.md`: the baked file needs a `!infra/...` line in `.dockerignore`.
- `2026-05-11-pre-run-assertion-mock-stdout-trace-pollution.md`: the docker mock prints `DOCKER_TRACE:` text, so the memory probe must read unknown text as `unknown`.
- `2026-11-06-a-single-merge-ack-needs-a-recovery-line-...md`: a newer run can push a pending apply out of the shared concurrency group. Merge when none is running or queued.

### Tooling

`systemd-sysctl --prefix=kernel.core_pattern` is valid on both hosts: v255 and v259 normalize the dotted name (`src/sysctl/sysctl.c`, `ARG_PREFIX`). A local read confirmed that one `grep -HE` returns all five cgroup values labelled by file. Stack skills for the TypeScript edits: `soleur:typescript-node`. Community registries were searched and hold nothing that does this. One audit skill there passes only `|/bin/false`, `core` or an empty value, so it would flag our path; that is a difference in its check, not a defect here.

## Research Reconciliation: Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| TS-E1 is in `sentry-monitor-iac-parity.test.ts` | The function is gone. Its successor already anchors at line start and depth 0 | Add the missing quoted-value row to the successor's suite |
| "At most 3,072 used, with 1,024 free" closes R16 | R16(b) asks for `memory.peak` with chains on. No chain runs today | The line is a baseline. R16(b) stays open on #13946 |
| AC17: `verify-migrations` passes | That job was **skipped** (#9471). Its checks were run by hand in production, all `bad=0` | Tick with a note that says skipped, not passed |
| AC8: 554 rows, 548 killed | The merged commit ran 555 rows, 549 killed. #14940 added one, also killed | Tick with a note citing the real counts |

## Hypotheses

No outage is being diagnosed. This section exists because the delivery uses SSH provisioners.

- **L3 firewall:** verified. The SSH stage goes through the Cloudflare Tunnel bridge, not a public port. Apply run 52673602838 (2026-12-30) passed "CF Tunnel SSH bridge" and "Terraform apply (SSH-provisioned resources, over the bridge)".
- **L3 DNS and routing:** verified by the same run, which reached both hosts.
- **L7 TLS or proxy:** not applicable. The path is SSH over the tunnel.
- **L7 service:** verified by the same run. If the stage fails after the merge, start at the bridge step, not at sshd.

## Implementation Phases

### Phase 1: the script and its tests (P1, P2)

New file `apps/web-platform/infra/core-pattern-harden.sh`, root, mode 0755. Tests come first, in `ci-deploy-broker-probes.test.sh`. Steps, in this order:

1. Refuse if `/nonexistent` exists. Nothing is written in that case.
2. Write `/etc/sysctl.d/99-soleur-core-pattern.conf` holding `kernel.core_pattern=/nonexistent/core`, by a temporary file and a rename.
3. Stop `apport.service` if the unit exists, then mask it. Masking works for an absent unit too. Stop comes before apply because apport's stop writes `core`.
4. Apply with `/usr/lib/systemd/systemd-sysctl --prefix=kernel.core_pattern`. This reads every drop-in in boot order, so it proves the value the next boot will use. `sysctl -w` would not.
5. Read `/proc/sys/kernel/core_pattern` back and require an exact match.

It prints one line and exits 0 or 1:

```text
core_pattern_harden status=ok|fail reason=<closed word> core_pattern_piped=true|false|unknown crash_files=N|unknown crash_kib=N|unknown
```

Tests redirect the script's fixed paths through variables with the real paths as defaults, as `CORE_PATTERN_PATH` already does in the core probe.

`crash_files` and `crash_kib` are the count and total size of `/var/crash`. They size what the old setting left behind. The script never prints file names or the raw pattern, and never deletes anything. Deleting old dumps would be a separate act the owner authorizes.

### Phase 2: delivery (P1, P3)

- **Running hosts:** `terraform_data.core_pattern_harden` (web-1) and `terraform_data.core_pattern_harden_web2`, shaped like `nonlocal_bind_sysctl` and its twin. The trigger is the script's hash plus the server id. The remote commands only set owner and mode and run the script. The web-2 twin has `%RAND%` in `script_path`, a 10 minute timeout, web-2's pinned host key and no credential.
- **Both addresses** join the SSH stage's target list in `apply-web-platform-infra.yml`.
- **Fresh hosts:** add the script to `host_script_files`, the Dockerfile copy list and `.dockerignore`, and to the 0755 install loop in `soleur-host-bootstrap.sh`. No `cloud-init.yml` bytes change.
- **Fresh-host call:** right after the bwrap sysctl install, inside `if ! ...; then`, so a failure cannot stop the boot. Both arms call `_sentry_emit`: `info` with the read-back on success, `warning` with the reason on failure.
- Update the running-web-2 delivery census comment and the parity floors and lists.
- Update the exact census in `tests/scripts/lib/web1-hostkey-gate.sh`, which pins 28 web-1 and 10 web-2 SSH resources. It becomes 29 and 11, in its test fixtures and labels too. Without this CI goes red and the live host-key capture stops.
- Do **not** add the pair to the plan listing in `cloudflare-account-migration.md`. That list says which resources a later dispatch must find pending, and these two will already be applied.

### Phase 3: the deploy log (P1 read-back, P4)

- **`core_dump_posture_probe`:** a leading `@` now also gives `core_pattern_piped=true`. A comment says the field covers sockets.
- **New `container_memory_probe`** in `ci-deploy.sh`. One reading of the outgoing production container, straight after the canary is removed and before `prepare_worktrees_gen_dir prod`:

```text
container_memory_probe status=ok|warn working_set_mib=N peak_mib=N limit_mib=N oom_kills=N restarts=N host_available_mib=N uptime_s=N
```

| Field | Source |
|---|---|
| `working_set_mib` | `memory.current` minus `inactive_file` in `memory.stat`, rounded up |
| `peak_mib` | `memory.peak`, rounded up. Printed, not judged, because it includes page cache |
| `limit_mib` | `memory.max`; the word `max` reads as `unknown` |
| `oom_kills` | `oom_kill` in `memory.events` |
| `restarts` | `RestartCount` from `docker inspect`. A restart gives the container a new cgroup, so without it an OOM restart would read as clean |
| `host_available_mib` | `MemAvailable` in `/proc/meminfo`, rounded down |
| `uptime_s` | now minus `StartedAt`, from the same `docker inspect` call. It says how long the peak covers; a manual restart or a host reboot may not raise `restarts` |

  Every value is digits or `unknown`. `status=ok` only if every field is numeric, the working set is at most 3,072, the host has at least 1,024 available, and `oom_kills` and `restarts` are 0. The container files are read by one `timeout 8 docker exec ... grep -H`, with no shell inside the container, so both docker calls together add at most 16 seconds.

  **The call is `( container_memory_probe ) || true`, in a subshell.** `|| true` alone is not enough under `set -euo pipefail`: a number such as `08` inside `$(( ))` abandons the whole `case` arm, and an unset variable exits the script. At this point the canary is gone and the swap has not started, so the first would skip the swap and still exit 0. The probe also accepts only `^[0-9]{1,18}$` and uses `10#` in arithmetic. `core_dump_posture_probe` does no arithmetic and keeps its call as it is; a comment says why the two differ.

### Phase 4: leftovers (P5, P6)

- Delete the two `fr_s2_probe` target lines and the two census entries with their comment. Read both environments again just before the commit and record both reads with their UTC time under a new heading in the spec folder's `session-state.md` (append only), which is where the pull request body takes them from. If `fr-s2-probe` is not 404, stop and leave all four lines.
- **FR1-3 and FR1-5:** in `terraform-hcl-blocks.ts`, a newline ends a quoted string. Then import that function in `sentry-cron-monitor-routing-parity.test.ts` and `cron-keyward-deploy-watch.test.ts` and delete their private copies. Leave the line-based stripper in `sentry-git-data-pin-fault-alert-op-contract.test.ts`: #14393 does not name it.
- **TS-E1:** add a row where `monitor_ids = [...]` and `cron_monitor_alert_unrouted = {...}` sit inside a quoted value **before** the real attributes, because the reader stops at the first match. Neither may count as routing.
- Do **not** touch `workflow-environment-binders.test.ts` or `scripts/workflow-consumer-census.tsv`: they name the retired environment on purpose.

### Phase 5: records

- Amend ADR-325 and update the C4 model (see "Architecture Decision").
- Do not edit legal records here. The open `core_pattern` condition in `compliance-posture.md`, the DPIA re-screen, the PR-3c counsel review and the French counsel pack stays true until the read-back. After it, the CLO agent gets those four files for append-only wording.
- Tick AC8, AC17 and AC18 in the archived plan, each with a dated note. Leave AC19 unticked: its window closes 2026-12-31 06:15 UTC.

| Item | Evidence |
|---|---|
| AC8 | Merge run 52686918538, three arms green: 202 selected and 200 killed, 161 and 157, 192 and 192. Total 555 rows, 549 killed, none unresolved |
| AC17 | #14924 merged as `13c35752cc`. Release run 52690992520: `migrate`, `deploy`, `verify-peer-deploy` passed, `verify-migrations` was skipped (#9471). The rows of `verify/214` and `verify/198` were read by hand, all `bad=0`. deploy-docs runs 52690637604, 52690829607 and 52690941773 passed |
| AC18 | Comments 8212070834 (#13946), 8212071306 (#13618), 8182711136 and 8212083755 (#13322), 8212072097 (#11637). #14924 closed only #13322 |

### Phase 6: close out before the merge

Green CI, review, then stop. The pull request body carries both environment reads, uses `Ref` for #11637 and #13946 and `Closes #14393`, and names the held act.

### Post-merge (agent-run)

1. Wait for both apply runs. Success means the **step** `Terraform apply (SSH-provisioned resources, over the bridge)` concluded `success`, not only the run: without the SSH token that step is skipped and the run is still green.
2. Take the first release deploy that **starts after both applies finished**. The merge's own deploy may run first and still print the old value. If none follows, wait for the next release; do not start one for this.
3. Read both lines, one row per host, dated after step 2's deploy started:

```bash
for p in core_dump_posture_probe container_memory_probe; do
  doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 3h --grep "$p" --limit 50 |
    jq -r 'select(.raw)|.dt+" "+(.raw|fromjson|select(.SYSLOG_IDENTIFIER=="ci-deploy")|"\(.host_name) \(.message)")' | sort | tail -4
done
```

   The core-dump line must read `status=ok` with `core_pattern_piped=false` on `soleur-web-platform` and on `soleur-web-2`. The memory line must appear on both; `warn` there is a finding to report, not a failure. This command was run on 2026-12-30 for the first probe and returned both hosts.
4. Comment on #13946: the read-back; each host's `crash_files` and `crash_kib` from the apply log; the baseline memory numbers; R16(b) still open; and the rule that from the moment the flag first reads 1, a host without a current `status=ok` must not run brokered sessions. Tick its "Later PR" and "PR 3" lines. If a crash count is not 0, ask the owner whether the old dumps may be deleted.
5. Send the four legal files named in Phase 5 to the CLO agent, and mark the ADR-325 amendment as in force.

No follow-through is enrolled: the sweeper closes its issue on success, and #13946 must stay open.

**If something goes wrong:**

| What happened | What to do |
|---|---|
| The `apply-deploy-pipeline-fix.yml` run was superseded | Dispatch it again; the owner's go names this command |
| The `apply-web-platform-infra.yml` run is red, superseded or skipped its SSH stage | Follow "Re-running" in `apply-web-platform-infra-red-run.md`. It forbids a routine `manual-rerun` and needs a new typed go |
| The script failed on one host | The other host keeps its new setting. Read `reason=` in the log, record on #13946 which host passed, and fix it in one pull request. Every infra run stays red until then |
| The setting must be undone | See Rollback |

**Rollback.** Do not revert first: a revert leaves the drop-in and the mask on the hosts and removes the resources that could undo them. Ship a forward change to the script instead: remove the drop-in, unmask apport, start it where it is installed, and read the value back. The changed script hash makes both twins run it. Remove the resources in a later pull request, after both hosts read back. The probe changes can be reverted normally. The undo reopens Gate B-3, so the broker must be off first.

## Files to Create

- `apps/web-platform/infra/core-pattern-harden.sh`

## Files to Edit

Host and deploy:

- `apps/web-platform/infra/server.tf`
- `apps/web-platform/infra/soleur-host-bootstrap.sh`
- `apps/web-platform/infra/ci-deploy.sh`
- `apps/web-platform/Dockerfile`
- `apps/web-platform/.dockerignore`
- `.github/workflows/apply-web-platform-infra.yml`
- `.github/workflows/web1-hostkey-capture.yml` (the count in one step name and a comment)

Tests (`terraform-target-parity.test.ts` needs no edit: its floor is a minimum and its coverage check finds the pair by itself):

- `apps/web-platform/infra/ci-deploy-broker-probes.test.sh`
- `apps/web-platform/infra/fresh-boot-parity.test.sh`
- `apps/web-platform/infra/web-host-provisioner-parity.test.sh`
- `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`
- `plugins/soleur/test/cloud-init-user-data-size.test.ts` (baked set 76 to 77)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (this plan declares a credentialed probe, so its baseline goes from 133 to 134; read the value again after the last sync with `main`)
- `tests/scripts/lib/web1-hostkey-gate.sh`
- `tests/scripts/test-web1-hostkey-gate.sh`
- `tests/scripts/test-web1-hostkey-workflow.sh` (label)
- `tests/scripts/test-infra-privileged-tier-census.sh`
- `apps/web-platform/test/lib/terraform-hcl-blocks.ts`
- `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`
- `apps/web-platform/test/server/inngest/cron-keyward-deploy-watch.test.ts`

Records:

- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4` and the regenerated `model.likec4.json`
- `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` (the 28/10 count)
- `knowledge-base/project/specs/feat-one-shot-broker-host-prep-11637/session-state.md` (append the two environment reads)
- `knowledge-base/project/plans/archive/20261229-185537-2026-12-29-feat-broker-flag-on-prep-11637-plan.md`

## Open Code-Review Overlap

106 open code-review issues checked. Three name a file this plan edits, none names the lines it changes:

- **#2197** (`server.tf` in passing, billing types): acknowledge. Different concern.
- **#13854** (`apply-web-platform-infra.yml`): acknowledge. It pins graded apply lines; this plan adds two targets and removes two.
- **#7098** (`apply-web-platform-infra.yml`, `set -e` audit): acknowledge. No `run:` body is added.

## Infrastructure (IaC)

### Terraform changes

Two new `terraform_data` resources in the existing root `apps/web-platform/infra`. No new provider, variable or secret.

### Apply path

Running hosts: the SSH stage of the push apply. No replace, no restart, no downtime. Fresh hosts: the image bake and `soleur-host-bootstrap.sh`.

**Merging applies automatically. Evidence:**

| Workflow | Trigger on `main` | What it does to the hosts |
|---|---|---|
| `apply-web-platform-infra.yml` | push, `apps/web-platform/infra/**` and the workflow file | Runs the two new resources on both hosts. Its environment `infra-privileged` has no required reviewer |
| `apply-deploy-pipeline-fix.yml` | push, `ci-deploy.sh` and `server.tf` among its paths | Delivers the new `ci-deploy.sh`. Its header says the merge is the human authorization |
| `web-platform-release.yml` | push, `apps/web-platform/**`, then `workflow_run` after CI | Builds and deploys the app to both hosts |

The plugin test edits also match `version-bump-and-release.yml` (a plugin release) and `codex-marketplace.yml`, and the infra edits match `infra-validation.yml`. None of those three touches the web hosts.

The two apply workflows share one concurrency group with ten other workflows, and GitHub keeps only one waiting run per group. The release does not wait for them.

### Host fan-out

`core_pattern_harden`: web-2 is `twin`.

### Distinctness / drift safeguards

`ignore_changes = [user_data, ...]` keeps the changed content hash from replacing a running host. No secret enters state. Drift shows on every deploy.

### Vendor-tier reality check

None involved.

## Observability

```yaml
liveness_signal:
  what: "core_dump_posture_probe and container_memory_probe lines in the deploy log, one each per host per deploy"
  cadence: "per deploy, several a day"
  alert_target: "none while the broker is off; read on demand and recorded on #13946"
  configured_in: "apps/web-platform/infra/ci-deploy.sh"

error_reporting:
  destination: "GitHub Actions for the apply; Sentry through _sentry_emit (SOLEUR_SENTRY_DSN) for a fresh host"
  fail_loud: "the apply job goes red with core_pattern_harden status=fail reason=<word>"

failure_modes:
  - mode: "a running host keeps or regains a pipe or socket pattern"
    detection: "core_dump_posture_probe status=warn core_pattern_piped=true from that host's own deploy"
    alert_route: "none automatic; the read-back after the merge and the check before the flag first reads 1"
  - mode: "the script fails on a running host"
    detection: "non-zero exit in the SSH stage; reason names the failing step"
    alert_route: "failed workflow run on main"
  - mode: "the script fails on a fresh host"
    detection: "Sentry warning emitted from the host during bootstrap, with the reason word"
    alert_route: "Sentry issue"
  - mode: "the memory reading is missing or partial"
    detection: "status=warn with the unread field printed as unknown, so a dead exec, an absent file and a real breach read differently"
    alert_route: "none automatic; read after each deploy that matters"

logs:
  where: "journald tag ci-deploy on each host, shipped to Better Stack by Vector"
  retention: "the Better Stack source's retention"

discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 24h --grep container_memory_probe --limit 4"
  expected_output: "container_memory_probe status="
  credentials_required: "Better Stack query credentials from Doppler soleur/prd_terraform, read-only: the line exists only in host journals shipped there, and no unauthenticated endpoint carries it"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325 with a dated section. It completes that decision's open condition ("the piped case is tracked on #13946"), so a new ADR would split it. The amendment records:

- the value, the hosts it covers, and that it is host-wide: **all** host crash dumps are lost, not only the broker's;
- why a failure on a fresh host only reports, and that this flips before the flag first reads 1;
- the residual: if `/nonexistent` is ever created on a host or inside a container, dumps from processes with a non-zero limit would be written there.

Rejected alternatives: `core` (writes files for unlimited processes), `|/bin/false` (still a pipe, so the limit stays ignored and the probe stays `warn`), `/dev/null` (the kernel can unlink the target), an empty value (reads as `unknown`), and a re-assert unit (would hide a new writer).

Add a short marker at both older sentences: the `prlimit --core=0` bullet, and Gate B-3 condition 4 in the 2026-12-15 amendment.

### C4 views

All three model files were checked. No new human actor, vendor, data store or access relationship appears: the hosts, the tunnel, Better Stack and Sentry are already modeled. One statement becomes more wrong: the `github -> tunnel` edge counts the SSH provisioners as 29, while `server.tf` has 33 today and 35 after this change. That number has drifted several times, so replace it and the per-resource list with a pointer to `FLOOR_RESOURCES` in `web-host-provisioner-parity.test.sh`, which owns the count. Mark the 2026-12-27 drift note resolved and regenerate `model.likec4.json` with `scripts/regenerate-c4-model.sh`. `views.c4` and `spec.c4` do not change.

### Sequencing

The amendment is true from the read-back on. It says "adopting" until the comment on #13946 records both hosts at `status=ok`.

## Encryption Posture

Not required: no store and no new connection. The two new resources reuse the existing pinned SSH path.

## Guard Contract

### Guard 1 — the script proves the value it set

**Property.** `core-pattern-harden.sh` exits 0 only if the kernel holds exactly `/nonexistent/core`, applied from the drop-ins the next boot will read.

**Assembly.** One script with one exit-0 site, reached from three callers: the two `terraform_data` resources and the bootstrap. Writers of `core_pattern` are the sysctl drop-ins, `apport.service` and PID 1. All of them end in one place, `/proc/sys/kernel/core_pattern`, which is what the read-back checks.

**Threat model.** Accidental drift. Accepted residual: a root process that writes the value after the script ends; the next deploy's probe shows it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the read-back comparison, while the stub apply leaves a pipe value | RED |
| 2 | Move the apply step before the apport stop | RED: the stub apport writes `core` on stop |
| 3 | A second writer after a compliant first: the stub apport writes its pipe again after the apply | RED: the script must exit 1 |
| 4 | Remove the `/nonexistent` check | RED |
| 5 | Print the raw pattern in the failure line | RED |
| 6 | Harness: skip the script's cases | RED: `MIN_CASES` and the count check |
| 7 | Harness, must pass: apport not installed at all | GREEN |

### Guard 2 — both probes stay wired, bounded and harmless

**Property.** Each deploy calls each probe exactly once, at its ruled position, with bounded docker calls and no way to fail the deploy.

**Assembly.** `check_call_sites` in `ci-deploy-broker-probes.test.sh`, over the `web-platform)` arm of `ci-deploy.sh`. Every docker call in a probe body passes through it, both `exec` and `inspect`.

**Threat model.** Accidental drift. Accepted: a probe called through a variable.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `|| true`, or the subshell, from the memory call | RED |
| 2 | Move the memory call after the lease write, or before the canary is removed | RED |
| 3 | Add a second memory call | RED |
| 4 | Remove `timeout` from the memory probe's second docker call only | RED |
| 5 | Lower `MIN_CASES`, or skip the new cases | RED: the floor or the count check |
| 6 | Restore the `\|*`-only test in the core probe | RED: the `@` and `@@` cases |
| 7 | Feed `08`, and read an unset variable, inside the memory probe | The next command of the arm must still run; RED if it does not |
| 8 | Must pass: working set exactly 3,072 with exactly 1,024 free | GREEN |

### Guard 3 — running and fresh hosts get the same script

**Property.** The same script bytes run on web-1, web-2 and every fresh web host.

**Assembly.** Three channels: two `terraform_data` resources, and the bake list (`server.tf`, Dockerfile, `.dockerignore`, bootstrap). Checked by `web-host-provisioner-parity.test.sh`, `web1-hostkey-gate.sh` (exact 29 and 11), `terraform-target-parity.test.ts`, `cloud-init-user-data-size.test.ts` and `fresh-boot-parity.test.sh`.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the web-2 twin | RED |
| 2 | Drop one address from the workflow's target list | RED |
| 3 | Leave the script out of the Dockerfile list only | RED |
| 4 | Call the script in the bootstrap without `if !` | RED |
| 5 | Remove the emit from the success arm | RED |
| 6 | Lower a resource floor along with the resource | RED: the named web-2 set still differs |

### Guard 4 — quoted text is not routing

**Property.** Only a real top-level attribute counts as a route or an unrouted entry.

**Assembly.** `attributeValue` is the one reader of both attributes, fed by the shared `stripHclComments`.

**Threat model.** Accidental drift. Heredoc bodies are accepted: neither file uses them for these attributes.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the line-start anchor in `attributeValue` | RED |
| 2 | Stop a newline from ending a string in the shared function | RED: a fixture with an unbalanced `"` on one line and a commented-out route on a later line |
| 3 | Harness: give the quoted decoy row no decoy text | RED: the row first asserts the text is present |
| 4 | Must pass: `#` inside a quoted value survives | GREEN |

## User-Brand Impact

**If this lands broken, the user experiences:** nothing in the likely cases. The two worst cases leave the old version serving: a probe that escapes its containment and skips the swap, and a release build that fails because the script is missing from `.dockerignore`. Later fixes then wait until it is repaired.

**If this leaks, the user's data is exposed via:** a crash dump of a process that held a live credential or conversation text, written to the host's disk by the dump program. This change stops new dumps. Dumps already in `/var/crash` stay until the owner authorizes deletion. The new lines carry only fixed words and numbers.

**Brand-survival threshold:** single-user incident

The cost: all host crash dumps are lost, not only the broker's, so a crash that affects users is harder to diagnose.

One more residual: a pattern that drifts between deploys goes unseen until the next one.

## Operator Holds

- Hold: Operator-authorizes: the apply on the web hosts. The owner must be asked before anything applies to the web hosts. Merging PR #14987 is that act, because the merge applies to both web hosts by itself.

**What to tell the owner:**

> Merging changes both live servers right away. They stop saving crash dumps, which can contain credentials or conversation text. The merge also releases the app as usual. Users should notice nothing, and the broker stays off. The cost is less evidence after a crash. Reverting the merge does not undo the server setting; that needs a small follow-up change. If you say no, nothing changes and dumps continue as today.

**The exact action to ask for:**

1. Check that every workflow in the shared group has no running or waiting run: `git grep -l terraform-apply-web-platform-host origin/main -- .github/workflows`, then `gh run list --workflow <file>` for each.
2. The pull request is a draft, and drafts get a light CI run. `gh pr ready 14987` starts the full run and applies nothing. If the hold blocks that command too, ask for it first.
3. When the full run is green on the reviewed head, ask for a typed go that names these commands:

```bash
gh pr merge 14987 --squash --match-head-commit <reviewed head sha>
# only if this run was superseded by a newer one in its group:
gh workflow run apply-deploy-pipeline-fix.yml -f reason='superseded run for #14987'
```

The go covers what the merge starts by itself: both applies, the app release and its deploy to both hosts, and a plugin release. It does not cover a re-run of `apply-web-platform-infra.yml`, which has its own procedure. Do not use `--auto` before the go. The skip lines `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` are not a way around the hold: they would leave the change merged and unapplied.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Make the kernel no longer pipe core dumps to a program, on the running hosts and on fresh hosts" | Phases 1 and 2 | mapped |
| 2 | "Read back on both hosts through the existing core_dump_posture_probe line in the deploy log" | Phase 3 and "Post-merge" | mapped |
| 3 | "Memory of the whole app container in the deploy log" | Phase 3 | mapped |
| 4 | "The two fr_s2_probe leftovers" | Phase 4 | mapped |
| 5 | "Verify each of its tasks against main, do what still applies" | Phase 4 | mapped |
| 6 | "tick AC8, AC17 and AC18" | Phase 5 | mapped |
| 7 | "AC19 only after 2026-12-31 06:15 UTC" | Phase 5 leaves it open | mapped |
| 8 | "names the exact action to ask for" | Operator Holds | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1 to 3 and their files | asks 1–3 | asked |
| Phase 4 and its files | asks 4–5 | asked |
| Phase 5, archived plan | asks 6–7 | asked |
| Parity, target, size and floor tests | none | inferred — justification: these existing gates go red when a delivery channel is added |
| ADR-325 amendment and C4 edge | none | inferred — justification: plan rule 2.10 makes both part of the change that alters the decision |
| `/var/crash` count | none | inferred — justification: CTO missed-risk note and CPO sign-off; it sizes the exposure the old setting left behind |
| `restarts` field and the subshell call | none | inferred — justification: CTO rulings R9 and R10; without them an OOM restart reads as clean and a bad number could skip the swap |
| Discoverability baseline test | none | inferred — justification: the baseline counts plans, and this plan adds one |
| Socket patterns count as piped | none | inferred — justification: CTO ruling R4; without it the read-back can print a false `ok` |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `tests`, `knowledge-base`
- Planned files: 27 | Estimated changed lines: 700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — Phases 4 and 5 could ship apart from Phases 1 to 3. Not taken: the owner's brief defines one pull request, and a split would not reduce the held act, since the leftovers also touch `apps/web-platform/**` and the apply workflow and would trigger the same workflows.

## Acceptance Criteria

### Before the merge

- [ ] **AC1** `core-pattern-harden.sh` passes its cases: success with apport, success without apport, a later pipe drop-in (exit 1), an existing `/nonexistent` (exit 1, nothing written), and no raw pattern or crash file name in any output. The crash count has rows for two files with a size, an empty folder and an unreadable one. Each row compares the whole line.
- [ ] **AC2** `terraform_data.core_pattern_harden` and `core_pattern_harden_web2` exist, trigger on the script's hash and the server id, and are both in the SSH stage's target list. `terraform validate` passes.
- [ ] **AC3** The baked set is 77 files, the fresh-host call cannot stop the boot, and it emits on success and on failure. `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init.yml` exits 0.
- [ ] **AC4** `core_dump_posture_probe` prints `core_pattern_piped=true` for patterns starting with `|`, `@` and `@@`, and `false` for `/nonexistent/core`.
- [ ] **AC5** `container_memory_probe` prints the ruled line and only digits or `unknown` as values. The cases cover both limits exactly at and one past the bound, an OOM count of 2 beside different `oom` and `oom_group_kill` values, `inactive_file` beside a different `total_inactive_file`, a restart count of 1, each unreadable source, mock trace text, and a failing `logger`. The function returns 0 in all of them, and with `08` or an unset variable injected the next command of the arm still runs.
- [ ] **AC6** Every RED row of Guards 1 to 4 was run once by hand and seen red, or is a mutation case in its suite.
- [ ] **AC7** `git grep fr_s2_probe` finds nothing outside `knowledge-base/project`, and `session-state.md` and the pull request body hold both environment reads from the day of the commit.
- [ ] **AC8** The routing-parity and keyward tests import `stripHclComments` and define no stripper of their own, a newline ends a string in it, and the TS-E1 row is red when the anchor is dropped.
- [ ] **AC9** The archived plan has AC8, AC17 and AC18 ticked with dated notes. The AC17 note says `verify-migrations` was skipped, not passed. AC19 is unticked.
- [ ] **AC10** ADR-325 carries the amendment and both markers. The C4 edge points at `FLOOR_RESOURCES`, holds no count of its own, and the model is regenerated.
- [ ] **AC11** The diff changes no value of `FLAG_CREDENTIAL_BROKER`, no Flagsmith or Doppler setting, and none of these: `run-registered-suites.sh` and `suite-bounds-baseline.tsv`, or `suite-durations.tsv` and `suite-shard-legs.tsv` in either `apps/web-platform/infra/` or `scripts/`. Checked with `git diff --name-only origin/main...HEAD`.
- [ ] **AC12** The full, non-draft CI run is green on the reviewed head, auto-merge is off, and the owner has been asked for the exact command.

### After the merge

- [ ] **AC13** Both apply runs are green for the merge commit, and the SSH apply step in `apply-web-platform-infra.yml` concluded `success`.
- [ ] **AC14** On a deploy that started after both applies finished, each host logs `core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=false`.
- [ ] **AC15** On the same deploy each host logs one `container_memory_probe` line with no `unknown` field.
- [ ] **AC16** #13946 has the comment from "Post-merge" and stays open; #14393 is closed; #11637 stays open.

## Test Scenarios

Run locally, targeted only. CI runs the rest.

- `bash apps/web-platform/infra/ci-deploy-broker-probes.test.sh`
- `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`
- `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh` (about 4 s) and `fresh-boot-parity.test.sh` (about 16 s)
- `bash tests/scripts/test-infra-privileged-tier-census.sh`, `test-web1-hostkey-gate.sh` and `test-web1-hostkey-workflow.sh`
- `bun test plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/preflight-discoverability-test.test.ts`
- vitest on every file that imports `terraform-hcl-blocks.ts`
- `shellcheck` on the new and edited scripts, and the C4 freshness and count tests

Scenarios:

- Given a host with apport running, when the script runs, then the kernel holds `/nonexistent/core` and apport is masked.
- Given systemd-coredump is installed later, when the host reboots, then the `99-` file still wins.
- Given no production container exists, when a deploy runs, then the memory line reads `status=warn` with `unknown` fields and the deploy continues.
- Given the merge's own deploy runs before the apply, when it prints `piped=true`, then that line is not used as evidence.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled R1 to R11 on 2026-12-30: the pattern value, script plus twins with no unit, report-only on a fresh host until the flag first reads 1, sockets count as piped, the memory line's grammar and position, baseline only for R16(b), the notes for AC8 and AC17, the ADR-325 amendment, the restart count, the subshell call and the forward undo. Rows are in `decision-challenges.md`.

### Product

**Status:** reviewed
**Assessment:** Signed off with changes on 2026-12-30. All six are in this plan: the impact wording, the lost crash evidence, the build failure, the crash count on #13946, its provenance row, and the plain text for the owner. No user-facing surface, so no UX gate. This is not the owner's go for the merge.

## Risks and Sharp Edges

- `.dockerignore` excludes `infra/` as a whole. Without the `!` line the release build fails while every test before the merge passes.
- `ci-deploy-test-*.sh` belong to the suite another branch is splitting. Do not edit them; if the new probe turns one red, fix the probe.
- Another branch edits `suite-*.tsv`. This plan adds no suite, so it needs none of them.
- `memory.peak` is reset only with the container, so `peak_mib` covers the container's whole life, including old page cache.
- On web-2 a `warn` is likely if the container ever nears its limit, because the host is small. Report it; do not change the numbers.
