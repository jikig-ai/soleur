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

## Enhancement Summary

**Deepened on:** 2026-12-30, with a small panel: CTO (rulings R1 to R12), CPO, simplicity, architecture, Terraform, observability, test design, and two checking passes (sharp edges, claims against the repository).

What changed:

1. The memory probe runs in a subshell. `|| true` alone could have skipped the swap and still exited 0.
2. An exact SSH census in `web1-hostkey-gate.sh` would have gone red. It is now in scope.
3. Recovery and undo steps now follow the red-run runbook and never start with a revert.
4. The dump count covers three folders, not one.
5. The read-back command cannot pass on an old row or a missing host.

## Overview

This is the second preparation pull request for the credential broker in Jikigai's own workspace. The broker stays off everywhere. No feature flag, Flagsmith or Doppler value changes.

It does five things:

1. **Crash dumps (Gate B-3).** Both web hosts hand crash dumps to a program, so the kernel ignores the zero core limit the broker's hook and injector run under. One small script points `kernel.core_pattern` at a path that does not exist, on both running hosts and on every fresh host.
2. **Memory line.** Each deploy logs one line with the app container's memory and the host's free memory, judged against 3,072 MiB used and 1,024 MiB free. It never fails a deploy.
3. **FR-S2 leftovers.** Two `-target` lines and two census entries go away.
4. **#14393.** TS-E1, FR1-3 and FR1-5 are done here. TS-7 and TS-8 are already done on main, so the issue closes.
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
- **P2** P1 holds again at every boot. An apport upgrade does not restore the pipe, because the mask holds. Installing or upgrading systemd-coredump does, at once: on 24.04 until the next boot or script run, on 26.04 a package trigger should reapply our value. The deploy probe shows it.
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

- **L3 firewall:** verified. The SSH stage goes through the Cloudflare Tunnel bridge, not a public port. Apply run 52673602838 (2026-12-30) passed "CF Tunnel SSH bridge". Its SSH apply step had no changes ("0 added, 0 changed, 0 destroyed"), so no provisioner ran and that step is not evidence.
- **L3 DNS and routing:** verified by the same run's bridge log at 03:51Z: `forward_up target=web-2 port=2232`.
- **L7 TLS or proxy:** not applicable. The path is SSH over the tunnel.
- **L7 service:** verified by the same log: `target_login_ok target=jump` (web-1) and `target_login_ok target=web-2`. If the stage fails after the merge, start at the bridge step, not at sshd.

## Implementation Phases

### Phase 1: the script and its tests (P1, P2)

New file `apps/web-platform/infra/core-pattern-harden.sh`, root, mode 0755, about 50 lines. Tests come first, in `ci-deploy-broker-probes.test.sh`. Steps, in this order, with the `reason` word each failure prints:

| Step | On failure |
|---|---|
| 1. Refuse if `/nonexistent` exists, as a file, folder or link. Nothing is written | `dead_path_exists` |
| 2. Write `/etc/sysctl.d/99-soleur-core-pattern.conf` holding `kernel.core_pattern=/nonexistent/core`, by a temporary file and a rename. The temporary name does not end in `.conf`, so systemd never reads a leftover | `dropin_write` |
| 3. Read `LoadState` of `apport.service` with `systemctl show`. Skip the stop for `not-found` and `masked`, because stopping an absent unit exits 5. Otherwise stop it. Then always mask it | `unit_query`, `apport_stop`, `apport_mask` |
| 4. Apply with `/usr/lib/systemd/systemd-sysctl --prefix=kernel.core_pattern`. It reads every drop-in in boot order, so it proves the value the next boot will use. `sysctl -w` would not | `sysctl_apply` |
| 5. Read `/proc/sys/kernel/core_pattern` back and require an exact match | `readback_unreadable`, `readback_mismatch` |

The stop comes before the apply because apport's stop writes `core`. It prints one line and exits 0 or 1. An EXIT trap prints the line with `reason=unexpected` if the script dies anywhere else. Output of other commands goes to stderr.

```text
core_pattern_harden status=ok|fail reason=none|<word above> core_pattern_piped=true|false|unknown crash_files=N|unknown crash_kib=N|unknown
```

`crash_files` and `crash_kib` are the count and total size over the three places a dump program can store them: `/var/crash`, `/var/lib/systemd/coredump` and `/var/lib/apport/coredump`. An absent folder counts as 0. The script never prints file names or the raw pattern, and never deletes anything.

Tests redirect every fixed path through variables whose defaults are the real paths. `core_pattern` belongs to the whole kernel, so a careless test run would change the developer's or runner's own machine: the test helper refuses to run the script unless every override is set and `systemctl` is a stub.

### Phase 2: delivery (P1, P3)

- **Running hosts:** `terraform_data.core_pattern_harden` (web-1) and `terraform_data.core_pattern_harden_web2`, shaped like `nonlocal_bind_sysctl` and its twin. The trigger is the script's hash plus the server id. The remote commands only set owner and mode and run the script under `timeout -k 10 120` (CTO R17). The web-2 twin has `%RAND%` in `script_path`, a 10 minute timeout, web-2's pinned host key and no credential.
- **Both addresses** join the SSH stage's target list in `apply-web-platform-infra.yml`.
- **Fresh hosts:** add the script to `host_script_files`, the Dockerfile copy list and `.dockerignore`, and to the 0755 install loop in `soleur-host-bootstrap.sh`. No `cloud-init.yml` bytes change.
- **Fresh-host call:** right after the bwrap sysctl install, inside `if ! ...; then`, so a failure cannot stop the boot. Keep only the script's last line and only the characters `a-zA-Z0-9_= `, because any other output would break the JSON and the event would vanish silently. Send `no_output` if there is none. Success sends `core_pattern_harden ok` at level `info`; failure sends `core_pattern_harden failed` at `warning`. The two messages differ so Sentry does not group them. Both carry the tags `stage=core_pattern_harden`, `action` (`ok` or `failed`), `detail` (the line), `host_name` and `host_id`. The call runs under `timeout -k 10 30` (CTO R23).
- Update the running-web-2 delivery census comment and the parity floors and lists.
- Update the exact census in `tests/scripts/lib/web1-hostkey-gate.sh`, which pins 28 web-1 and 10 web-2 SSH resources. It becomes 29 and 11, in its test fixtures and labels too. Without this CI goes red and the live host-key capture stops.
- Do **not** add the pair to the plan listing in `cloudflare-account-migration.md`. That list says which resources a later dispatch must find pending, and these two will already be applied.

### Phase 3: the deploy log (P1 read-back, P4)

- **`core_dump_posture_probe`:** a leading `@` now also gives `core_pattern_piped=true`. `status=ok` needs both limits at 0 and exactly `/nonexistent/core` (CTO R14).
- **New `container_memory_probe`** in `ci-deploy.sh`. One reading of the outgoing production container, straight after the canary is removed and before `prepare_worktrees_gen_dir prod`:

```text
container_memory_probe status=ok|warn read=<word> working_set_mib=N peak_mib=N limit_mib=N oom_kills=N restarts=N host_available_mib=N uptime_s=N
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

  `read` says why a field is missing. The first match wins:

| `read` | Meaning |
|---|---|
| `no_container` | Docker answered and the container does not exist. The exec is skipped |
| `inspect_failed` | Docker errored or timed out. The exec is skipped |
| `exec_failed` | The exec timed out, exited 125 or higher, or returned no valid field |
| `partial` | Any field is still `unknown` |
| `ok` | Every field is numeric |

  Every other value is digits or `unknown`, and a field that was read is always printed. `status=ok` only if `read=ok`, the working set is at most 3,072, the host has at least 1,024 available, and `oom_kills` and `restarts` are 0.

  Reading rules:

  - One `timeout 8 docker inspect`, then one `timeout 8 docker exec ... grep -HE` over the five cgroup files, with no shell inside the container. Together they add at most 16 seconds.
  - Keep the exec's output when grep exits non-zero: one absent file makes grep exit 2 but must blank only its own field.
  - A counter must match `^(0|[1-9][0-9]{0,17})$`; anything else, such as `08`, reads as `unknown`.
  - `StartedAt` must match a 20xx UTC timestamp. Drop the fraction before `date -u -d`, because web-2 may not have GNU date, and take "now" from `EPOCHSECONDS`. An empty or year-0001 value reads as `unknown`.
  - Capture the output of both docker calls and hide their stderr. The deploy test mock prints `DOCKER_TRACE:` text, and rows in `ci-deploy-test-02`, `-04`, `-06` and `-07` compare that trace or grep the swap block's source. Those files are not edited, so: no uncaptured docker call; no `.Image`, `.State.Running`, `.State.Status`, `.Config.Env` or `.HostConfig` in the inspect format; no `pgrep`; and the comment at the call site must not quote the stop, drain or lease commands.

  **The call is `( container_memory_probe ) || true`, in a subshell.** `|| true` alone is not enough under `set -euo pipefail`: a number such as `08` inside `$(( ))` abandons the whole `case` arm, and an unset variable exits the script. At this point the canary is gone and the swap has not started, so the first would skip the swap and still exit 0. Arithmetic also uses `10#`. `core_dump_posture_probe` does no arithmetic and keeps its call as it is; a comment says why the two differ.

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

```bash
# apply-web-platform-infra.yml; for apply-deploy-pipeline-fix.yml the step is named "Terraform apply"
gh run view <run id> --json jobs --jq '.jobs[].steps[]|select(.name=="Terraform apply (SSH-provisioned resources, over the bridge)")|.conclusion'
gh run view <run id> --log | grep 'core_pattern_harden status='   # two rows, one per host; fewer means not measured
```

   Also record P for that run on #13946: (ARM step start - job start) - bridge step - 80 s of fixed waits in "Verify tunnel ingress origins" (only if that wait ran). Pin it again if P is above 180 s; the job's time budget holds up to 205 s (CTO R19).
2. Take the first release deploy that **starts after both applies finished**. The merge's own deploy may run first and still print the old value. If none follows, wait for the next release; do not start one for this.
3. Read both lines, one row per host, dated after step 2's deploy started:

```bash
set -o pipefail
S='<startedAt of the step 2 deploy job, YYYY-MM-DDTHH:MM:SSZ>'
for p in core_dump_posture_probe container_memory_probe; do
  rows=$(doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since "$S" --grep "$p status=" --limit 50 |
    jq -r --arg p "$p status=" 'select(.raw)|.dt as $d|.raw|fromjson|select(.SYSLOG_IDENTIFIER=="ci-deploy" and (.message|startswith($p)))|"\(.host_name) \($d) \(.message)"' | sort -u) || { echo "QUERY FAILED $p"; continue; }
  for h in soleur-web-platform soleur-web-2; do grep "^$h " <<<"$rows" | tail -1 || echo "MISSING $h $p"; done
done
```

   Any `QUERY FAILED` or `MISSING` line means the check has not passed. The core-dump line must read `status=ok` with `core_pattern_piped=false` on both hosts. The memory line must appear on both. A field reading `unknown` fails AC15; a `warn` from a breached bound is a finding to report, not a failure.
4. Comment on #13946: the read-back; each host's `crash_files` and `crash_kib` from the apply log; the baseline memory numbers; R16(b) still open; and the rule that from the moment the flag first reads 1, a host without a current `core_dump_posture_probe status=ok` must not run brokered sessions; the query of step 3, because the plan gets archived; and that an alert on the fresh-host event must match `stage` and `action=failed` together. Tick its "Later PR" and "PR 3" lines. Tell the owner the crash count of each host in every case, 0 and `unknown` included. Nothing deletes those dumps for certain (CTO R22), and deleting them is a separate act that needs its own go.
5. Send the four legal files named in Phase 5 to the CLO agent, and mark the ADR-325 amendment as in force.

No follow-through is enrolled: the sweeper closes its issue on success, and #13946 must stay open.

**If something goes wrong:**

| What happened | What to do |
|---|---|
| Either apply run failed or was cut short | First tell the owner which web server has the setting. A server counts as changed only on its own `core_pattern_harden status=ok` line in the apply log, or on a `core_dump_posture_probe status=ok` line from a deploy that started after `apply-deploy-pipeline-fix.yml` succeeded; otherwise say "not known". A killed script prints no crash count: say so |
| The `apply-deploy-pipeline-fix.yml` run was superseded | Dispatch it again; the owner's go names this command |
| The `apply-web-platform-infra.yml` run is red, superseded or skipped its SSH stage | Follow "Re-running" in `apply-web-platform-infra-red-run.md`. It forbids a routine `manual-rerun` and needs a new typed go |
| The script failed on one host | The other host keeps its new setting. Read `reason=` in the log, record on #13946 which host passed, and fix it in one pull request. Every infra run stays red until then |
| The setting must be undone | See Rollback |

**Rollback.** Do not revert first: a revert leaves the drop-in and the mask on the hosts and removes the resources that could undo them. Ship a forward change to the script instead: remove the drop-in, run `/usr/lib/systemd/systemd-sysctl --prefix=kernel.core_pattern`, write a named default if the value is still `/nonexistent/core`, unmask apport, start it where it is installed, and read the value back. It is undone when the value is that default or the pipe apport sets. Cases C15 to C18 and section 22 of `fresh-boot-parity.test.sh` pin the current behaviour and change in the same pull request, and `core_dump_posture_probe status=warn` is then expected. The changed script hash makes both twins run it. Remove the resources in a later pull request, after both hosts read back. The probe changes can be reverted normally. The undo reopens Gate B-3, so the broker must be off first.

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

Tests (`terraform-target-parity.test.ts` finds the pair by itself; it changed only for the time budget and the SSH floor, CTO R19):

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
- `scripts/test-all.sh` (one comment that names the 28/10 count)
- `knowledge-base/project/specs/feat-one-shot-broker-host-prep-11637/session-state.md` (append the two environment reads)
- `knowledge-base/project/plans/archive/20261229-185537-2026-12-29-feat-broker-flag-on-prep-11637-plan.md`

## Open Code-Review Overlap

106 open code-review issues checked. Five name a file this plan edits, none names the lines it changes:

- **#3216** (`server.tf`, a review record about resource-block boundaries): acknowledge. Its findings were resolved inline.
- **#14367** (`ci-deploy.sh`, pinned-CA curl calls): acknowledge. Different calls; no curl is added there.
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

The plugin test and skill edits also match `version-bump-and-release.yml` (a plugin release) and `codex-marketplace.yml`, and the infra edits match `infra-validation.yml`. None of those three touches the web hosts.

The two apply workflows share one concurrency group with five other workflows, and GitHub keeps only one waiting run per group. The release does not wait for them.

### Host fan-out

`core_pattern_harden`: web-2 is `twin`.

### Distinctness / drift safeguards

`ignore_changes = [user_data, ...]` keeps the changed content hash from replacing a running host. No secret enters state. Drift shows on every deploy.

### Vendor-tier reality check

None involved.

## Observability

```yaml
liveness_signal:
  what: "core_dump_posture_probe and container_memory_probe lines in the deploy log of each host"
  cadence: "per deploy that passes its canary (memory) or completes its swap (core dump), several a day; no memory line means the deploy stopped earlier or the probe died: if the same deploy printed core_dump_posture_probe, it was the probe or log delivery"
  alert_target: "none while the broker is off; read on demand and recorded on #13946"
  configured_in: "apps/web-platform/infra/ci-deploy.sh"

error_reporting:
  destination: "GitHub Actions for the apply; Sentry through _sentry_emit (SOLEUR_SENTRY_DSN) for a fresh host"
  fail_loud: "the apply job goes red with core_pattern_harden status=fail reason=<word>"

failure_modes:
  - mode: "a running host keeps or regains a pipe or socket pattern"
    detection: "core_dump_posture_probe status=warn from that host's own deploy; core_pattern_piped=true is a pipe or socket, and false with both limits 0 is a plain path that is not ours"
    alert_route: "none automatic; the read-back after the merge and the check before the flag first reads 1"
  - mode: "the script fails on a running host"
    detection: "non-zero exit in the SSH stage; reason names the failing step"
    alert_route: "failed workflow run on main"
  - mode: "the script fails on a fresh host"
    detection: "Sentry warning emitted from the host during bootstrap, with the reason word; a run cut by the time limit (exit 124 or 137) gives reason=unexpected or no_output"
    alert_route: "Sentry issue core_pattern_harden failed, no paging rule; read before the flag first reads 1 with: doppler run -p soleur -c prd -- scripts/sentry-issue.sh --host-events <host_name> --stage core_pattern_harden --start <server created, UTC> --end <now> (no row newer than the server = not measured)"
  - mode: "the memory reading is missing or partial"
    detection: "status=warn, and read= separates a missing container, a docker error, a dead exec and one absent file from a real breach (read=ok)"
    alert_route: "none automatic; read after each deploy that matters"

logs:
  where: "journald tag ci-deploy on each host, shipped to Better Stack by Vector"
  retention: "the Better Stack source's retention"

discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 24h --grep 'container_memory_probe status=' --limit 4"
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

No new store and no new kind of connection. The two new resources add two more dials over the existing pinned SSH path, so its posture is restated here from `scripts/encryption-posture-ledger.json`, which needs no new row.

```yaml
at_rest: []   # no store is added; the crash dumps this change stops were themselves plaintext on the host disk
in_transit:
  - connection: "GitHub Actions runner -> web-1 and web-2 sshd, Terraform connection blocks through the existing tunnel bridge and jump holder"
    enforced_at: "apps/web-platform/infra/server.tf, host_key = local.web_1_ssh_host_key and local.web_2_ssh_host_key in the two new connection blocks"
    tls: "SSH-2 (Terraform's Go crypto/ssh client), each host authenticated by its committed host key"
    min_tls_version: "ssh-2"
    cert_verification: on
    pqc_kex: vendor-blocked
    pqc_evidence: "Terraform's Go crypto/ssh client does not yet negotiate mlkem768x25519-sha256; classical fallback kept per #13771 (closed), as the ledger row for this connection records"
    does_not_defend: "a compromised target host, or a stolen CI SSH key together with a Cloudflare Access service token"
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — the script proves the value it set

**Property.** `core-pattern-harden.sh` exits 0 only if the kernel holds exactly `/nonexistent/core`, applied from the drop-ins the next boot will read.

**Assembly.** One script with one exit-0 site, reached from three callers: the two `terraform_data` resources and the bootstrap. Writers of `core_pattern` are the sysctl drop-ins, `apport.service` and PID 1. All of them end in one place, `/proc/sys/kernel/core_pattern`, which is what the read-back checks.

**Threat model.** Accidental drift. Accepted residual: a root process that writes the value after the script ends; the next deploy's probe shows it, because `status=ok` needs exactly our value (CTO R14).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the read-back comparison, while a later `zz-` drop-in sets a pipe | RED: must exit 1 with `readback_mismatch` |
| 2 | Move the apply step before the apport stop | RED: the stub apport writes `core` on stop |
| 3 | Apply with `sysctl -w`, or write the value directly | RED: the `sysctl` stub refuses, and the apply stub must have been called |
| 4 | Drop the mask, or stop an absent unit | RED: the whole `systemctl` log is compared, and the stub exits 5 for an absent unit |
| 5 | Remove the `/nonexistent` check | RED |
| 6 | Print the raw pattern in the failure line | RED |
| 7 | Change one default path | RED: each default is compared with its literal real path |
| 8 | Harness: skip the script's cases, or rows inside them | RED: `MIN_CASES`, the count check and the row counts |
| 9 | Harness, must pass: apport not installed and all three dump folders absent | GREEN |

The `systemd-sysctl` stub accepts only `--prefix=kernel.core_pattern` and applies the last value it finds in the redirected drop-in folder in name order. A stub that wrote the right constant would prove nothing.

### Guard 2 — both probes stay wired, bounded and harmless

**Property.** Each deploy calls each probe exactly once, at its ruled position, with bounded docker calls and no way to fail the deploy.

**Assembly.** `check_call_sites` in `ci-deploy-broker-probes.test.sh`, over the `web-platform)` arm of `ci-deploy.sh`. It reads comment-stripped text and checks each probe's own body, so one probe cannot turn red on the other's behalf. Every `docker` command in the memory body must match `timeout 8 docker `, both `exec` and `inspect`.

**Threat model.** Accidental drift. Accepted: a probe called through a variable.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Two mutants: `( probe )` alone, and `probe || true` | RED |
| 2 | Move the memory call one line up, or one line down | RED: the canary `docker rm`, the call and `if ! prepare_worktrees_gen_dir prod` must be consecutive lines |
| 3 | Add a second memory call | RED |
| 4 | Remove `timeout` from one docker call in the memory body; one mutant per call | RED |
| 5 | Lower `MIN_CASES`, or skip the new cases | RED: the floor or the count check |
| 6 | Restore the `\|*`-only test in the core probe | RED: the `@` and `@@` cases |
| 7 | Containment, below | RED if `NEXT` is missing |
| 8 | Must pass: working set exactly 3,072 with exactly 1,024 free, and a peak above 3,072 | GREEN |

**Row 7, how to test containment.** A plain harness cannot see it, because only a call inside a compound command loses the next step. Take the call line from `ci-deploy.sh` by a grep that must match exactly once. Run it under `set -euo pipefail` as `case x in x) <line>`, then `echo NEXT ;; esac`. Use two stand-in bodies, `local n=$((08))` and `: "$unset_name"`; both must print `NEXT`. As a control, the same harness with `container_memory_probe || true` must **not** print `NEXT`. Then run the real function there twice: with `LOG_TAG` unset, and with `08` as the restart count, which must print `restarts=unknown`.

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
| 4 | Append `|| true` to the script call in either twin | RED |
| 5 | In the bootstrap: drop `if !`, drop either emit, swap the levels, or use one message for both arms | RED |
| 6 | Lower a resource floor along with the resource | RED: the named web-2 set still differs |

**Row 5, run it, do not match text.** In `fresh-boot-parity.test.sh`, extract the bootstrap block, point its one script path at the repository's script with Guard 1's stubs, and replace `_sentry_emit` with a recorder. Success gives one `info` event that `jq` can parse. Failure gives one `warning` event with the exact reason and no raw pattern, and the next command still runs.

### Guard 4 — quoted text is not routing

**Property.** Only a real top-level attribute counts as a route or an unrouted entry.

**Assembly.** `attributeValue` reads both attributes, fed by the shared `stripHclComments`.

**Threat model.** Accidental drift. Heredoc bodies are accepted: neither file uses them for these attributes.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the line-start anchor in `attributeValue` | RED |
| 2 | Stop a newline from ending a string in the shared function | RED: `stripHclComments('a = "x\n# gone\n')` must not contain `gone`, and a block comment holding a `monitor_ids` line after an unbalanced quote must not route |
| 3 | Harness: remove the decoy text from the quoted-value row | RED: the row first asserts the text is present |
| 4 | Must pass: `#` inside a quoted value survives | GREEN: the existing `"https://a#b"` row in the keyward test |

The route decoy and the unrouted-map decoy use two different undeclared labels, so one cannot hide the other.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing in the likely cases. The worst case leaves the old version serving: a probe that escapes its containment and skips the swap. Later fixes then wait until it is repaired.

**If this leaks, the user's data is exposed via:** a crash dump of a process that held a live credential or conversation text, written to the host's disk by the dump program. This change stops new dumps on the web hosts only; the other hosts are tracked in #15007. The script deletes nothing. Existing dumps stay on disk. Upstream apport removes files in `/var/crash` after about 7 days and in its coredump folder after 3; that was not verified on our hosts, so do not rely on it. The count is a snapshot at apply time. The new lines carry only fixed words and numbers.

**Brand-survival threshold:** single-user incident

The cost: all host crash dumps are lost, not only the broker's, so a crash that affects users is harder to diagnose.

Other ways this can go wrong, none of which users should notice:

- One host gets the setting and the other does not. The failed one keeps piping dumps or, if the script stopped after it had stopped apport, can write plain dump files that the count misses. Every infra run stays red until it is fixed.
- A fresh host fails the script and boots anyway. It keeps piping dumps, or can write plain dump files that the count misses, and sends one Sentry warning.
- A web host created between the merge and the new image refuses to start the app, because its scripts do not match the image yet. This was so for every new baked script before. Do not create or replace a web host in that window.
- The memory probe stalls the swap. Its two docker calls are told to stop after 8 seconds each, and the old version serves meanwhile.
- A pattern that drifts between deploys goes unseen until the next one.

## Operator Holds

- Hold: Operator-authorizes: the apply on the web hosts. The owner must be asked before anything applies to the web hosts. Merging PR #14987 is that act, because the merge applies to both web hosts by itself.

**What to tell the owner:**

> Merging changes both live web servers within minutes, without another question. They stop saving new crash dumps, which can contain credentials or conversation text. Dumps already on the servers are not deleted; I will tell you how many there are, or that I could not count them. Our other servers are not covered yet; that is tracked in #15007. The merge also releases the app and a new plugin version as usual. Users should notice nothing, and the broker stays off. The cost is less evidence after a crash. Reverting the merge does not undo the server setting; that needs a small follow-up change. If the run that changes the servers fails or is cut short, one or both may be unchanged or half changed; I will tell you and come back for a second go. If you say no, nothing changes and dumps continue as today.

**The exact action to ask for:**

1. Check that every workflow in the shared group has no running or waiting run: `git grep -lE 'group: *"?terraform-apply-web-platform-host' origin/main -- .github/workflows` (seven files today), then `gh run list --workflow <file>` for each.
2. The pull request is a draft, and drafts get a light CI run. `gh pr ready 14987` starts the full run and applies nothing. If the hold blocks that command too, ask for it first.
3. When the full run is green on the reviewed head, ask for a typed go that names these commands:

```bash
gh pr merge 14987 --squash --match-head-commit <reviewed head sha>
# only if this run was superseded by a newer one in its group:
gh workflow run apply-deploy-pipeline-fix.yml -f reason='superseded run for #14987'
```

The go covers what the merge starts by itself: both applies, the app release and its deploy to both hosts, and a plugin release. It does not cover a re-run of `apply-web-platform-infra.yml`, which has its own procedure (`apply-web-platform-infra-red-run.md`) and is the run that delivers the crash-dump setting. Do not use `--auto` before the go. The skip lines `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` are not a way around the hold: they would leave the change merged and unapplied.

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
| Dump count (three folders) | none | inferred — justification: CTO missed-risk note and CPO sign-off; it sizes the exposure the old setting left behind |
| `uptime_s` field | none | inferred — justification: CTO ruling R5; without it nobody can tell how long the peak covers |
| `restarts` and `read` fields, and the subshell call | none | inferred — justification: CTO rulings R9, R10 and R12; without them an OOM restart reads as clean, a bad number could skip the swap, and causes look alike |
| Discoverability baseline test | none | inferred — justification: the baseline counts plans, and this plan adds one |
| Socket patterns count as piped | none | inferred — justification: CTO ruling R4; without it the read-back can print a false `ok` |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `tests`, `knowledge-base`
- Planned files: 28 | Estimated changed lines: 700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — Phases 4 and 5 could ship apart from Phases 1 to 3. Not taken: the owner's brief defines one pull request, and a split would not reduce the held act, since the leftovers also touch `apps/web-platform/**` and the apply workflow and would still trigger `apply-web-platform-infra.yml` and the app release.

## Acceptance Criteria

### Before the merge

- [x] **AC1** `core-pattern-harden.sh` passes its cases, each comparing the whole line: apport present; apport absent; a later pipe drop-in (exit 1); an existing `/nonexistent` (exit 1, nothing written); a death between steps (one `reason=unexpected` line); two dump files in different folders with a size; all folders absent; and an unreadable one. No output holds a raw pattern or a file name.
- [x] **AC2** `terraform_data.core_pattern_harden` and `core_pattern_harden_web2` exist, trigger on the script's hash and the server id, and are both in the SSH stage's target list. `terraform validate` passes.
- [x] **AC3** The baked set is 77 files, the fresh-host call cannot stop the boot, and it emits on success and on failure. `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init.yml` exits 0.
- [x] **AC4** `core_dump_posture_probe` prints `core_pattern_piped=true` for patterns starting with `|`, `@` and `@@`, and `false` for `/nonexistent/core`; `status=ok` only for exactly that value with both limits at 0.
- [x] **AC5** `container_memory_probe` prints the ruled line. Four table-driven cases compare whole lines, with a docker stub that runs the received `grep` on a fixture folder: (A) all good, at both bounds, with decoys beside `oom_kill` and `inactive_file`; (B) one change each from A, being one byte over, one kB under, 2 OOM kills and 1 restart; (C) one source lost each, covering every `read` word and showing that one absent file blanks only its own field; (D) trace text, a 19-digit value, odd `StartedAt` values and a failing `logger`. Guard 2 row 7 passes.
- [ ] **AC6** Every RED row of Guards 1 to 4 was run once by hand and seen red, or is a mutation case in its suite. Left open (2026-12-30): skipped cases go red, but lowering `MIN_CASES` alone stays green, since no suite can catch a change to its own floor. Of the rows run by hand, only one has a written record (`tasks.md` 4.4).
- [x] **AC7** `git grep fr_s2_probe` finds nothing outside `knowledge-base/project`, and `session-state.md` and the pull request body hold both environment reads from the day of the commit.
- [x] **AC8** The routing-parity and keyward tests import `stripHclComments` and define no stripper of their own, a newline ends a string in it, and the TS-E1 row is red when the anchor is dropped.
- [x] **AC9** The archived plan has AC8, AC17 and AC18 ticked with dated notes. The AC17 note says `verify-migrations` was skipped, not passed. AC19 is unticked.
- [x] **AC10** ADR-325 carries the amendment and both markers. The C4 edge points at `FLOOR_RESOURCES`, holds no count of its own, and the model is regenerated.
- [x] **AC11** The diff changes no value of `FLAG_CREDENTIAL_BROKER`, no Flagsmith or Doppler setting, and none of these: `run-registered-suites.sh` and `suite-bounds-baseline.tsv`, or `suite-durations.tsv` and `suite-shard-legs.tsv` in either `apps/web-platform/infra/` or `scripts/`. Checked with `git diff --name-only origin/main...HEAD`.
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
- Given no production container exists, when a deploy runs, then the memory line reads `status=warn read=no_container` and the deploy continues.
- Given the merge's own deploy runs before the apply, when it prints `piped=true`, then that line is not used as evidence.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled R1 to R12 on 2026-12-30: the pattern value, script plus twins with no unit, report-only on a fresh host until the flag first reads 1, sockets count as piped, the memory line's grammar and position, baseline only for R16(b), the notes for AC8 and AC17, the ADR-325 amendment, the restart count, the subshell call, the forward undo and the `read` field. Rows are in `decision-challenges.md`.

### Product

**Status:** reviewed
**Assessment:** Signed off with changes on 2026-12-30. All six are in this plan: the impact wording, the lost crash evidence, the build failure (an existing `.dockerignore` test covers it, so it left User-Brand Impact), the crash count on #13946, its provenance row, and the plain text for the owner. No user-facing surface, so no UX gate. This is not the owner's go for the merge.

## Risks and Sharp Edges

**Precedent check.** The closest existing pattern is `terraform_data.nonlocal_bind_sysctl` and its web-2 twin in `server.tf`.

| | `nonlocal_bind_sysctl` | This plan | Why it differs |
|---|---|---|---|
| Triggers, connection, twin | file hash and `server_id`; pinned host key; one resource per host | the same | |
| What is delivered | a `.conf` file and inline commands | one script that writes the file | fresh hosts must run the same steps, and apport must be stopped first |
| Apply | `sysctl -w` of one value | `systemd-sysctl --prefix=kernel.core_pattern` | other drop-ins can set this key, so the boot-time winner must be tested |
| Read-back | exact match, else exit 1 | the same | |

The subshell call `( probe ) || true` has no precedent in `ci-deploy.sh`. The pattern is novel there, so review it closely; Guard 2 row 7 tests it.


- `.dockerignore` excludes `infra/` as a whole, so the baked script needs its `!` line. `cloud-init-user-data-size.test.ts` catches a missing one.
- `99-soleur-core-pattern.conf` sorts before 24.04's `99-sysctl.conf`, so a value someone puts in `/etc/sysctl.conf` would win. The read-back catches it.
- `ci-deploy-test-*.sh` belong to the suite another branch is splitting. Do not edit them; if the new probe turns one red, fix the probe.
- Another branch edits `suite-*.tsv`. This plan adds no suite, so it needs none of them.
- `memory.peak` is reset only with the container, so `peak_mib` covers the container's whole life, including old page cache.
- On web-2 a `warn` is likely if the container ever nears its limit, because the host is small. Report it; do not change the numbers.
