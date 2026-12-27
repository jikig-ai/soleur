---
title: "feat(infra): bastion host-edit PR B — sshd behind the closed ruleset, on-host host-key proof (moves no caller)"
date: 2026-12-02
slug: feat-bastion-host-edit-pr-b-hostkey-proof
branch: feat-one-shot-12867-host-edit-pr-b
issue: 12867
refs: [12867, 12880, 9421]
closes: []
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
draft_pr: 13428
---

# feat(infra): bastion host-edit PR B — sshd behind the closed ruleset, on-host host-key proof

Ref #12867 (never Closes; #12867 stays open for the jump PR and the connector PR). Ref #12880, Ref #9421.
Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Host-edit PR B is the first of step 3's three dialer PRs on epic #9421 (#12867, ADR-327). It moves no
caller. It changes the bastion template so that:

1. sshd can listen, but never while the closed nftables input chain is not loaded: not on the first
   boot, not after a reboot, and not after `on_err`. It comes back by itself after a plain reboot.
2. The only login is an unprivileged account, `soleur-jump`, that holds the CI public key and can
   open tcp/22 to three private addresses only (web hosts from `var.web_hosts`, git-data from
   `local.git_data_private_ip`), enforced twice: sshd `PermitOpen` and nft output rows bound to the
   account's uid and those destinations.
3. Inbound tcp/22 is admitted only from the connector holder's private address, to the bastion's
   private address.
4. Every boot proves, before sshd starts, that sshd serves exactly one host key and that its
   fingerprint equals the Terraform-minted key (`bastion_hostkey_proof`, a name-only copy of
   git-data's `git_data_hostkey_proof`, #12880 comment 6991610861). A mismatch, a second key or an
   empty value is a not-ready boot.
5. The boot's ready verdict is positive (`ssh_listen`: sshd active and listening, behind the gate)
   instead of today's `ssh_masked`.

The technical design is already ruled (CTO agent, 2026-12-02; see `## Rulings this plan follows`).
This session delivers the plan and draft PR #13428. Implementation is split:

- **Phase 0 (now):** only files outside template PR A's diff (#13376): the standalone proof script and
  two offline suites (mutation rows and a parity check against git-data's proof).
- **Phases 1-6 (after PR A merges, #13414 merges and B rebases onto main):** the template, Terraform
  inputs, lint, unit suite, rehearsal, heartbeat, ledger, C4, ADR addendum and runbook.

B's merge and B's replace are each the owner's typed go naming the exact command. The earliest
real replace is **2026-12-16T01:41:49Z** (the rehearsal re-read's 14-day window, `## Measurement`); the merge
needs only the re-read thresholds (ADR-327 Re-read, amended 2026-12-06: Ruled by CTO agent).

## Enhancement Summary

**Deepened on:** 2026-12-03 (after a five-agent plan review the same day).
**Sections enhanced:** Technical Approach, Phases 0-6, Hypotheses, User-Brand Impact, Observability,
Infrastructure (drift), Downtime & Cutover (new), Guard Contract, Acceptance Criteria, Risks.
**Agents used:** plan review: dhh-rails-reviewer, kieran-rails-reviewer, code-simplicity-reviewer,
architecture-strategist, spec-flow-analyzer; deepen: network-outage deep-dive, verify-the-negative
pass, security-sentinel, observability-coverage-reviewer, user-impact-reviewer,
test-design-reviewer; plus the Phase 4.5 advisor consult, CPO sign-off, gdpr-gate and a sharp-edges
pass. No technical ruling was re-opened.

### Key Improvements

1. The gate checks the exact input-chain header and connector row line-by-line (F4 as ruled), not
   the whole chain; production paths and `PATH` are fixed because `EnvironmentFile=-/etc/default/ssh`
   reaches ExecStartPre; the gate also runs on reload, and established `soleur-jump` forwards are
   killed when sshd stops or `on_err` fires.
2. cloud-init order corrected (write_files before users): the jump key lives at
   `/etc/ssh/authorized_keys.d/soleur-jump`, `root:root 0644`, with `from=<source>`.
3. The heartbeat cannot send `ssh_down_<Result>` when nftables fails at a reboot (no egress stamp); rows and
   failure modes now expect missed beats then `egress_refresh_stale`, and `ssh_down_<Result>` tells
   causes apart.
4. Rendered-input drift gets an owner and a detector (`bastion-jump-inputs.lock` + a locals tftest);
   the D5 hold is met (#13417 merged, #13113 closed); two `no-inflight-run` gates on reusable
   workflows were removed (they could never fail).
5. Rehearsal rows gained positive preconditions (no absence-only asserts), a reload row, and JF's
   forwarding-bypass refusals; tests that could not fail were cut.

### New Considerations Discovered

- B bumps `BASELINE_DECLARED_PROBES` 104 → 105 in Phase 0, committed with this plan as PR A does with
  its own, so G1 stays green on this branch; PR A bumps the same line, so the rebase in Phase 1
  recomputes it (one over main's value after PR A).
- The `git-data-cutover.yml` recovery levers use the jump: after the jump PR a down bastion blocks
  clearing a held freeze (User-Brand Impact).
- First-boot window before write_files depends on the image not enabling `ssh.socket`; recorded by
  the ready event and as a residual.

## Rulings this plan follows

All rows are in `knowledge-base/project/specs/feat-one-shot-12867-host-edit-pr-b/decision-challenges.md`.
None is re-opened here.

| Source | What it rules |
| --- | --- |
| #12880 comment 7338248949 | #12880 decided (ship the allowlist .10-.19 plus the bastion); comment 6991610861 stays an obligation of B |
| #12880 comment 7360545736 | the host-key proof design for B; #12880 counts as decided for B; "confirmed at B's sign-off" = three reads |
| #12880 comment 7360579857 | no B0; #13414 lands after PR A and before B; B's template, lint and rehearsal edits start only after PR A merges |
| #12867 comment 7314752658 | review input: B's plan takes or refuses every line by name (`## Review-input lines`) |
| #12867 comment 7360546343 | stage-3 state, the re-read, B's merge preconditions |
| #12867 comment 7332076140 | the counting method and the window start 2026-12-02T01:41:49Z |
| ADR-327 addendum 2026-12-01 | four reopen criteria, the re-read rule, owner-only acts |
| decision-challenges rows F1-F4 (this session's one CTO spawn) | F1 later-boot failure reaches Better Stack through the heartbeat's `/fail`; F2 no ListenAddress, exact input row; F3 the gate refuses without the armed marker; F4 `Requires=nftables.service`, `Wants=bastion-egress.service`, the gate reads the chain's content |

## Research Insights

### Premise Validation (Phase 0.6, read 2026-12-02)

- **#12867** OPEN (this plan's issue; Ref only). **#12880** OPEN, decided by ruling 7338248949.
  **#9421** OPEN.
- **#13154** MERGED 2026-12-02T13:10:19Z (the heartbeat). **#13417** (D5 record PR) MERGED
  2026-12-02T23:14:31Z; **#13113** CLOSED (both read 2026-12-03). B-pre-2's D5 and #13113 conditions
  are met; `paused=false status=up` is still re-read at ready and at merge.
- **#13376** (template PR A, #13157) OPEN, draft. **#13414** OPEN issue, no PR yet. The grace PR has
  no number yet. **#13116**, **#13117** OPEN (they gate the jump PR, not B).
- **#13428** (this branch's draft PR) OPEN, draft. Collision pre-check: `#12867` is named by open
  PRs #13417 (session A's D5 record, owned by session A, open at the 2026-12-02 check and merged
  since) and #13428 (this PR);
  `#12880`: none. No foreign gate process.
- **Cited code** confirmed on this branch's base (`b8e43febc0`): `git_data_hostkey_proof`
  (`apps/web-platform/infra/cloud-init-git-data.yml`, the `# (#7226/#5914, ADR-237) THE HOST-KEY BOOT
  PROOF` item), its G6 rows (`apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh`, `# ── G6`),
  the bastion's `STAGE=ssh_masked` and bootcmd mask (`bastion-cloud-init.yml`), the lint's
  `ssh.service is not masked in bootcmd` check (`lib/bastion-lint.py`, `egress()`), the
  `bastion.baked_credentials_on_host` ledger row (`scripts/encryption-posture-ledger.json`).
- **ADR corpus vs mechanism:** ADR-237 (host keys pinned, no trust on first use) and ADR-220 (git-data
  root via a jump with a dedicated key) are consistent with B. ADR-327's 2026-11-18 line "Egress rows
  land with the consumer they serve" is amended by B (B-9), not contradicted silently.
- **Network-outage gate (Phase 1.4) fired** on the words SSH and firewall; `## Hypotheses` carries the
  L3-to-L7 entries. No outage is being diagnosed; B dials nothing.

### Property List (Phase 0.6b)

| # | Property | Where it is bought |
| --- | --- | --- |
| P1 | sshd never accepts a connection while the closed input chain (policy drop) is not loaded | bootcmd mask + armed marker + ExecStartPre gate reading the chain + `Requires=nftables.service` + `on_err` masking first |
| P2 | sshd returns after a plain reboot without a replace | persistent armed marker; ssh.service enabled; gate passes on a good boot |
| P3 | sshd serves exactly the Terraform-minted host key, proved before it serves anything | `bastion_hostkey_proof` at `ssh_hostkey` and in the gate |
| P4 | the only login reaches only .10/.11/.20 tcp/22 | `soleur-jump` + `PermitOpen` + uid/destination-bound nft output rows |
| P5 | inbound tcp/22 only from the connector holder's private address | the exact nft input row |
| P6 | a bad boot is a not-ready verdict the replace reads; a bad later boot pages | Sentry `fresh_boot_not_ready_<stage>` (first boot); heartbeat `/fail reason=ssh_gate_<verdict>` or `ssh_down_<Result>` (later boots) |
| P7 | the stored user_data stays under 32,768 B, with the headroom stated | PR A's precondition and BUDGET row, read again in B's PR body |

### Cut List (Phase 0.6b)

- Standalone Sentry emitter for later boots → P6 → already covered by the heartbeat's `/fail` (F1).
- `ListenAddress <private_ip>` → P5 → covered by the input row; it would break P2 (F2).
- A shared proof file extracted from git-data's template → P3 → a name-only copy plus a parity row
  buys the same property without moving git-data's template hash (ruling 7360545736).
- A client-side pin of the bastion host key → not a B property (the jump PR owns it).
- A new Hetzner firewall rule for tcp/22 → P5 → the nft input row covers it; the private network is
  not filtered by Hetzner firewalls at all (ADR-327 addendum 2026-11-18).

### Value-proposition measurement (Phase 0.6c)

Not triggered: B's justification is a security property, not a cost saving.

### Relevant files (base `b8e43febc0`; PR A rewrites the files marked †)

- `apps/web-platform/infra/bastion-cloud-init.yml`† (bootcmd mask, 01-hardening.conf, baseline
  `bastion-nftables.conf`, runcmd stages, `_emit`/`on_err` in runcmd item 1).
- `apps/web-platform/infra/bastion.tf`† (templatefile inputs; PR A moves them into
  `local.bastion_user_data_plain` and stores `base64gzip`).
- `apps/web-platform/infra/lib/bastion-lint.py`† (`egress()`: `INPUT_OPEN`, `PRIVATE`, `WIDENERS`,
  `USER_ONLY`, the bootcmd-mask check; `emitter()`; `hostkey()`; `shape()` with `bastion_files()`
  over every tracked `*bastion*` code file).
- `apps/web-platform/infra/bastion.test.sh`† (row 12 `ssh.service is not masked`; `em2` anchored on
  `STAGE=ssh_masked`; BUDGET at "the real render fits the cap").
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`† (systemd PID 1 in privileged
  `ubuntu:24.04`; `healthy_rk` asserts "ssh.service and ssh.socket masked" for B1 and B1-C; B2 is a
  second `docker start` of the same container after the reboot shim powers it off; ANCHORS block;
  stage literals `ST_READY`, `HEALTHY_TRAIL`, `REBOOT_TRAIL`).
- `apps/web-platform/infra/bastion-heartbeat.sh`† (the `/fail reason=egress_refresh_stale` arm).
- `apps/web-platform/infra/cloud-init-git-data.yml` (not in PR A: the proof B copies; its #7025 note
  that `/run/sshd` does not exist before ssh.service first starts; its #8043 note that the unit is
  `ssh`, not `sshd`, because `Alias=sshd.service` exists only when ssh.service is enabled).
- `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` (not in PR A: G6 rows B copies).
- `scripts/lib/bastion-boot-verify.sh` (ready = `fresh_boot_ready` only; no stage allowlist), and
  `scripts/lib/bastion-birth-readiness.sh` (requires the literals `fresh_boot_ready`,
  `fresh_boot_not_ready_`, `cloud_init_complete`).
- `tests/scripts/lib/bastion-resources.txt` (not in PR A: the bastion's address list; its
  "NOT listed" note for referenced upstream addresses).
- `apps/web-platform/infra/ci-ssh-key.tf` (`local.ci_ssh_pubkey`, the CI key B's account holds).
- `apps/web-platform/infra/variables.tf` (`var.web_hosts`; `tunnel_connector` exactly one host,
  web-2 at 10.0.1.11 today), `git-data.tf` (`local.git_data_private_ip = "10.0.1.20"`).
- `apps/web-platform/infra/run-registered-suites.sh` (infra suites register by presence,
  `find -name '*.test.sh'`), `scripts/test-all-corpus-weight-budget.test.sh` (a registered suite
  without a weight row reds), `scripts/lint-orphan-test-suites.sh` (`git ls-files '*.test.sh'`).
- `scripts/encryption-posture-ledger.json`† (`bastion.baked_credentials_on_host`),
  `knowledge-base/engineering/architecture/diagrams/model.c4`† (the bastion element and its
  `bastion -> sentry` and `bastion -> betterstack` edges), `model.likec4.json`† (generated),
  `knowledge-base/engineering/operations/runbooks/bastion-host.md`†, ADR-327†.

### PR A's shape that B is written against (`gh pr diff 13376`)

- Stored user_data: `local.bastion_user_data = base64gzip(local.bastion_user_data_plain)`, with a
  plan-time precondition `length(local.bastion_user_data) <= 32768` and the `#cloud-config` header.
  Measured in PR A's review: 24,916 of 32,768 B stored (7,852 B left); the raw render 45,862 B.
- Stage list after PR A: `egress_load`, `apt_path`, `private_ip`, `ssh_masked`, `heartbeat_timer`,
  `kernel_marker_timer`, then `cloud_init_complete`, `fresh_boot_ready`. B replaces `ssh_masked` and
  adds two stages: `egress_load` → `apt_path` → `private_ip` → **`ssh_hostkey`** → `heartbeat_timer` →
  `kernel_marker_timer` → **`ssh_listen`** → `cloud_init_complete` → `fresh_boot_ready`.
- PR A adds the egress refresh every 5 min, one `optional` ALLOW row (the Logs ingest), a kernel
  marker unit and timer, and edits the lint's `egress()` and `egresswhy()`. B's lint edits land on
  that version.
- #13414 (after PR A, before B) stores the three repo scripts as raw `content: |` text. B's proof
  script uses that mechanism from the start (ruling 7360579857).

### Institutional learnings applied

- `2026-08-04-my-guard-certified-a-string-in-a-file-not-the-render-that-boots.md` and
  `2026-07-27-my-assertion-pinned-the-text-not-the-shell-that-runs-it.md`: the lint reads the
  RENDER, and the rehearsal boots it; a text check alone is never the evidence for P1-P3.
- `security-issues/2026-09-21-pinning-ssh-host-keys-the-guards-pinned-presence-not-the-resolved-value.md`:
  the proof reads `sshd -T` (resolved config), never the drop-in text.
- `2026-03-19-openssh-first-match-wins-drop-in-precedence.md`: `01-hardening.conf` stays first;
  B's `02-jump.conf` adds only directives 01 does not set, plus one `Match User` block at its end.
- `2026-09-19-every-systemd-claim-i-reasoned-was-inverted-by-a-thirty-second-measurement.md`: every
  systemd ordering claim here (bootcmd vs ssh.service, ExecStartPre order, `Requires=` stop
  propagation, the heartbeat's `systemctl is-active` under its sandbox) is a rehearsal row, not prose.
- `2026-07-26-an-existence-assertion-that-ran-before-the-file-existed-bricked-every-boot.md`: the
  `ssh_hostkey` stage creates `/run/sshd` and reads the pin file written by `write_files`; the
  rehearsal runs the boot top to bottom.
- `2026-12-01-my-guards-checked-the-rule-text-and-every-self-test-case-shared-the-failing-input.md`:
  each guard gets a must-PASS input that differs from the canonical one, and effect rows (a booted
  container refusing), not only text rows.
- `2026-10-04-a-new-suite-is-invisible-to-repo-ratchets-until-tracked-and-my-fix-moved-the-event-behind-a-hang.md`: Phase 1 stages the
  renamed suites before running `lint-orphan-test-suites.sh` and `guard-vacuity-floor`.
- `2026-07-11-col0-templatefile-directive-breaks-raw-yaml-parsers-sweep-all.md`: no `%{ }`
  directive in the template; lists are joined in `bastion.tf` and interpolated as one value.
- `2026-07-03-cloud-init-32kb-cap-bake-and-extract-not-compress.md`: stored bytes are measured, never estimated, before ready.
- Pattern `early-exit-reader-under-pipefail.md`: the gate captures `nft list` output into a variable
  before matching; no `producer | grep -q`.
- `2026-11-17-a-split-pr-cannot-ship-a-boot-armed-heartbeat-before-its-replace-route.md`: B's replace
  is read in strict mode bound to the created server, as today.

### Related issues and PRs

#13376 (PR A), #13414, #13417/#13113 (D5), the grace PR #13540 (merged 2026-12-05, 5caba973cf), #13116/#13117 (jump PR gates),
#12880 (allowlist), #12931 (list (a) git-data replace), #12871 (web-1 retirement, step 7), #13401
(kernel-marker dead-man).

### Functional overlap (Phase 1.5b)

No community skill or agent covers sshd gating, boot host-key proofs or PermitOpen jump accounts.

## Research Reconciliation — Spec vs. Codebase

| Claim (ruling or review input) | Reality on base `b8e43febc0` / PR A | Plan response |
| --- | --- | --- |
| "Later-boot gate failure must reach Sentry/Better Stack" (Unverified: can the emitter run outside runcmd) | `_emit` is a function inside runcmd item 1 with the DSN interpolated; no on-host emitter exists | F1: the heartbeat's existing Better Stack `/fail` carries `ssh_gate_<verdict>` / `ssh_down_<Result>` |
| "ssh.service Requires/After nftables + bastion-egress" (ruling 7360545736) | a DNS blip fails bastion-egress.service; nothing retries ssh.service | F4: `Wants=` for bastion-egress.service; the gate reads the closed input chain itself |
| "Unverified: ssh.service ordered after bootcmd on 24.04" | `Alias=sshd.service` exists only when ssh.service is enabled (`cloud-init-git-data.yml` #8043 note) | F3: the gate refuses without the marker, so safety does not depend on it; rehearsal row ORD records the ordering |
| "suite-durations.tsv and suite-shard-legs.tsv are in PR A's diff" | a registered infra suite needs both (corpus weight budget) | Phase 0 suites carry `.suite.sh` names; Phase 1 renames and registers |
| "about 1.9 KB left once #13154 lands" (review input AB-1/AB-2) | PR A stores base64gzip: 24,916 of 32,768 B | AB-2 measures B's stored bytes on top of PR A and #13414 |
| Review input "opens only 10.0.1.10, 10.0.1.11 and 10.0.1.20" | the ratchet in `web-hosts-generic.test.sh` bans new web-1 literals | values come from `var.web_hosts` and `local.git_data_private_ip`; tests use web-3 / 10.0.1.12 when a peer is needed |

## Measurement

**Rehearsal re-read (ADR-327 addendum 2026-12-01, "Re-read").** Window: from 2026-12-02T01:41:49Z
(merge of #13290, the M2 fixture fix, comment 7332076140). Scope: `bastion-boot-rehearsal` jobs in
`infra-validation.yml` and the dispatch runs of `apply-web-platform-infra.yml`.

| Reading (2026-12-02, preliminary) | Value |
| --- | --- |
| By job conclusion | 91 success, 0 failure, 21 cancelled, over about 0.8 day |
| Executions (≥ 50 needed) | reached |
| Span (≥ 14 days needed) | not reached; **earliest real replace 2026-12-16T01:41:49Z** (the merge no longer waits for it: ADR-327 amended 2026-12-06) |
| Not yet done | the verdict-line SKIP read and the re-run-copy dedupe |

**At merge** the re-read is redone by verdict line, not job conclusion: jobs per attempt, re-run
copies removed on `(run_id, started_at)`, FAIL or SKIP = gate-red, image-build reds counted apart
from M2 reds, the query split by date so each slice stays under 1,000 runs. It is refreshed if more
than 7 days old at merge. Query (read-only, as in the 2026-12-01 ruling plan's Measurement):

```bash
gh api --paginate "repos/jikig-ai/soleur/actions/workflows/infra-validation.yml/runs?per_page=100&created=2026-12-02T01:41:49Z..$(date -u +%Y-%m-%dT%H:%M:%SZ)" --jq '.workflow_runs[].id' |
  while read -r id; do
    gh api --paginate "repos/jikig-ai/soleur/actions/runs/$id/jobs?filter=all&per_page=100" \
      --jq '.jobs[] | select(.name | test("bastion-boot-rehearsal")) | [.run_id,.id,.run_attempt,.conclusion,.started_at,.completed_at,.head_sha] | @tsv'
  done
# plus the same over apply-web-platform-infra.yml dispatch runs; then each job's last
# `bastion-runcmd-rehearsal: (PASS|FAIL|SKIP)` line via:
gh api "repos/jikig-ai/soleur/actions/jobs/<job_id>/logs"
```

**Reopen criteria (ADR-327 addendum 2026-12-01), read 2026-12-02:**

1. A rehearsal blocking a real recovery or replace for more than 4 h: **not triggered** (D2 run
   46894373066: its bastion-boot-rehearsal job passed; the same run's bastion_host_replace job failed,
   so read that job before relying on the run as a whole).
2. The re-read ≥ 10% gate-red (point estimate) or an episode > 4 h: **not evaluable** until the
   window is valid (2026-12-16T01:41:49Z); clean on the current evidence. Read again at merge.
3. A dialer PR merging without its fallback: **not applicable** to B (B has none; it moves no caller).
4. Step 7 starting with web-1 as the jump fallback: **not applicable** to B.

## Review-input lines (#12867 comment 7314752658)

Every line is TAKEN, REFUSED or N/A by name. All rulings: Ruled by CTO agent, 2026-12-02.

| Label | Line (short) | Disposition | Ruling text |
| --- | --- | --- | --- |
| B-pre-1 | main's web-platform deploy and latest push-apply green, SSH stage included | TAKE | read when B goes ready and again at merge |
| B-pre-2 | #13154 D1..D5; `paused=false status=up`, `arming_pending` gone, #13113 closed | TAKE | a merge precondition; D5 and #13113 met 2026-12-03 (#13417 merged); the monitor status is re-read at ready and at merge |
| B-pre-3 | AC13 of #12879's plan before #13154's merge or after D1 | N/A | session A's #13154 chain |
| B-pre-4a | #13154 → #13116's PR → #13117; rotation after D5 | N/A to B's merge | gates the jump PR |
| B-pre-4b | the grace PR merged | TAKE | merged and 480 s read back live |
| B-pre-4c | `paused=false status=up` re-read when B opens and at each dialer merge | TAKE | read at ready and at merge |
| B-pre-5 | #12880 decided | TAKE | met (ruling 7338248949) |
| B-pre-6 | the re-read with the four reopen conditions | TAKE | at merge: >=50 executions, <10% gate-red, no episode >4 h; the 14-day span gates the real replace, not the merge (ADR-327 amended 2026-12-06) |
| Draft before preconditions | — | consistent | no auto-merge; the PR body lists open preconditions; draft → ready counts as "opens" |
| B-1 | sshd never listens without the closed ruleset (first boot, any reboot, `on_err`) | TAKE | bootcmd mask, armed marker (F3), gate, `Requires=nftables.service`, `on_err` masks first |
| B-2 | sshd returns after a plain reboot | TAKE | ssh.socket masked every boot, persistent armed marker |
| B-3 | unprivileged account; `PermitOpen` + nft output rows bound to destination and uid for .10/.11/.20 tcp/22 | TAKE | addresses from `var.web_hosts` and `local.git_data_private_ip`, never literals (literal ratchet) |
| B-4 | inbound tcp/22 only from the connector's private address | TAKE | from the connector-holder value; no new Hetzner rule (F2 row shape) |
| B-5 | narrow the lint's private-destination refusal to exactly those rows | TAKE | `PRIVATE` admits only the jump rows' exact shape and set |
| B-6 | replace the masked ready check with a positive one | TAKE | stage `ssh_listen` |
| B-7 | keep `PermitRootLogin no` | TAKE | `01-hardening.conf` unchanged; asserted in `sshd -T` at `ssh_listen` |
| B-8 | the host-key proof (comment 6991610861) | TAKE | design of ruling 7360545736 + F1-F4 |
| B-9 | amend "Egress rows land with the consumer they serve" | TAKE | ADR-327 addendum in Phase 6 |
| B-10 | replace and boot-verify ready before the jump PR | TAKE | `## Operator Holds`, post-merge order |
| B-11 | User-Brand Impact names private-network reach to git-data:22 | TAKE | `## User-Brand Impact` |
| B-12 | #12880 confirmed at sign-off | TAKE | three reads: no later deferral on #12880; the allowlist value still holds the bastion; no #12931 list (a) git-data replace ran without it |
| AB-1 | exfiltration assumption: root can send data anywhere behind Cloudflare | TAKE | stated in `## User-Brand Impact` and the ADR addendum; permits no wider row |
| AB-2 | rendered user_data against the 32,768 B cap, headroom in the PR body | TAKE | stored base64gzip bytes on top of PR A and #13414 |
| EP-B | ledger row `bastion.baked_credentials_on_host` + its "sshd masked" `live_verification` text, C4 bastion | TAKE | Phase 5 |
| OWN-1 | every bastion create/replace/recover/rotate, `plan_only` included, is an owner typed go | TAKE | `## Operator Holds` |
| OWN-2 | merge of B is an owner typed go | TAKE | `## Operator Holds` |
| OWN-3 | heartbeat re-arm or monitor delete is an owner typed go | TAKE | B plans neither |
| OWN-4 | #13154's D1a..D4, #13116's rotation | N/A to B | session A / the jump PR |
| RUN-NOTE | a run can start between merge and apply | TAKE (adapted) | any recovery or replace after B's merge boots B's template; B's replace follows its merge promptly and no bastion run may be in flight at merge |

**Out of B (by ruling):** the role map (`jump_holder`, `tunnel_connector_holders`); any client pin of
the bastion host key; `verify-tunnel-ingress-origin.sh` (all the jump PR); the connector's own output
rows (the connector PR).

## Technical Approach

### Boot and reboot sequence after B

cloud-init's real module order is bootcmd, then write_files, then users_groups, then runcmd; nothing
written by write_files is owned by `soleur-jump`, so the order costs nothing.

```text
first boot (empty disk, no marker)
  bootcmd        record ssh.socket's is-active state to /run/soleur/ssh-socket-at-bootcmd;
                 mask --now ssh.socket; marker absent -> mask --now ssh.service
  write_files    02-jump.conf; ssh.service.d/10-soleur-gate.conf; bastion-hostkey-proof.sh (0700);
                 /etc/soleur/bastion-ssh-pin (0600); /etc/soleur/bastion-ssh-gate.env (0600);
                 /etc/ssh/authorized_keys.d/soleur-jump (root:root 0644, CI public key,
                 from="<source>",restrict,port-forwarding)
  users          soleur-jump (system, no home, nologin, locked)
  runcmd         ... egress_load (baseline with the input row + jump output row) -> apt_path
                 -> private_ip -> ssh_hostkey (proof mode) -> heartbeat_timer -> kernel_marker_timer
                 -> ssh_listen: write marker, unmask and enable the ssh unit, bring it up (gate runs),
                    positive check -> cloud_init_complete -> fresh_boot_ready
  kernel-settle reboot (before ssh_listen): marker absent -> ssh stays masked; on the next boot
                 runcmd resumes and both ssh_hostkey and ssh_listen are in the final trail
plain reboot (marker on disk)
  nftables.service loads /etc/nftables.conf (closed baseline) before network-pre.target
  bootcmd        mask ssh.socket; marker present -> ssh.service left as is
  ssh.service    Requires/After nftables.service, Wants/After bastion-egress.service
                 ExecStartPre sshd -t (unit's own), then bastion-hostkey-proof.sh gate:
                 marker? chain loaded, policy drop, exact connector row? proof ok? -> start | refuse
  ssh reload     ExecReload reset in the drop-in: the gate, then kill -HUP (a reload re-reads HostKey)
on_err (any fatal stage, before or after ssh_listen)
  rm marker || :; mask --now ssh.service ssh.socket || :; pkill -KILL -u soleur-jump || :;
  then (egress_load only) nft flush ruleset;
  emit fresh_boot_not_ready_<stage>
```

### The proof script (`bastion-hostkey-proof.sh`)

One root-only file, written by `write_files` as raw `content: |` (the #13414 mechanism) to
`/usr/local/sbin/bastion-hostkey-proof.sh`, mode 0700, `root:root`. POSIX `sh` (dash), no `set -e`.
The file defines functions and dispatches on `$1` only when `$1` is `proof` or `gate`; sourced with
no argument it runs nothing, which is how the suites load it. Any other argument exits 64, so a typo
in the unit's `ExecStartPre` fails closed (added at Phase 0 implementation, 2026-12-03).

- `bastion_hostkey_proof()`: the body of `git_data_hostkey_proof` with only the name changed, at
  column 0 (so the G6 extraction `awk` works unchanged). Prints one word and returns `0 ok`,
  `1 hostkey_count` / `1 hostkey_mismatch`, or `2 ssh_keygen_absent`.
- `bastion_proof <sshd> <pin>` (runcmd `ssh_hostkey`): `install -d -m 0755 /run/sshd`; `<sshd> -T`
  into a variable (rc ≠ 0 → prints `sshd_t_failed`, returns 2); reads the pin (unreadable → empty
  `want` → `hostkey_mismatch`, as the ruling says); calls the function. At `ssh_hostkey` every
  non-zero return is fatal: rc 1 with the verdict word as the detail, rc 2 with
  `why=ssh_keygen_absent` or `why=sshd_t_failed`.
- `bastion_gate <nft> <sshd> <armed> <pin> <gate_env> <verdict>` (ExecStartPre). `install -d -m 0755
  /run/soleur` first (tmpfs, empty after every reboot; not `RuntimeDirectory=`, which systemd
  deletes when the unit stops, erasing the verdict exactly when ssh failed). Then, in this order,
  each refusal writing its verdict word to the verdict file and exiting 1:
  1. marker absent → `not_armed` (F3).
  (The same gate runs as `ExecReload`: a refused reload leaves the running sshd serving and the
  verdict file paging; a later passing reload or start clears it.)
  2. `<nft> list chain inet soleur_bastion input` fails → `chain_absent`; captured output lacks
     `policy drop` → `chain_not_drop`; lacks the exact connector row built from the gate env file
     (`SSH_SOURCE_IP`, `BASTION_PRIVATE_IP`) → `connector_row_absent` (F4 as ruled); a gate env file
     missing, empty or without either address → `gate_env_invalid`. The chain check requires the
     exact header line nft prints for a base input chain with policy drop
     (`type filter hook input priority filter; policy drop;`, the printed form confirmed by the
     spike), so a regular chain with no hook → `chain_not_drop`. Header and connector checks compare
     whole trimmed LINES of the captured output, never substrings, so a rule comment containing
     `policy drop` or a source `10.0.1.110` cannot satisfy them. The gate does
     not compare the whole chain: a wider input row can only come from the template, where the
     lint's `INPUT_OPEN` refuses it, or from root (AB-1), who can also rewrite the gate.
  3. the proof path → its word (`hostkey_count`, `hostkey_mismatch`, `ssh_keygen_absent`,
     `sshd_t_failed`).
  On success it removes the verdict file and exits 0.
- The script sets `PATH=/usr/sbin:/usr/bin:/sbin:/bin` at its top, outside the parity-checked
  function, because `EnvironmentFile=-/etc/default/ssh` reaches ExecStartPre and could set `PATH`
  (the `ssh_keygen_absent` suite row changes `PATH` after sourcing).
- Production calls use fixed absolute paths only (`/usr/sbin/nft`, `/usr/sbin/sshd`,
  `/var/lib/soleur/ssh-armed`, `/etc/soleur/bastion-ssh-pin`, `/etc/soleur/bastion-ssh-gate.env`,
  `/run/soleur/ssh-gate.verdict`): no environment variable selects a path or a binary, because
  Ubuntu's ssh.service carries `EnvironmentFile=-/etc/default/ssh` and that environment reaches
  ExecStartPre. The suites call the functions with their own arguments.
- The verdict file's owner and mode are set so the heartbeat (root, no capabilities) can read it (the
  Phase 0 spike measures which; root-only 0600 is not assumed). Phase 0 writes it root:root 0644 (one
  non-secret word, under `umask 022`); the sandboxed read itself is measured at Phase 4.
- No `producer | grep -q` anywhere (pipefail early-exit pattern): outputs are captured first.

### Template, Terraform and lint (Phases 2-3)

- `bastion.tf` locals: `bastion_jump_targets = sort(concat([for h in values(var.web_hosts) :
  h.private_ip], [local.git_data_private_ip]))`; `bastion_ssh_source_ip = one([for h in
  values(var.web_hosts) : h.private_ip if h.tunnel_connector])`. New template inputs (joined in
  HCL, no `%{ }` directive): `bastion_permitopen` (`"<ip>:22 ..."`), `bastion_jump_set`
  (`"<ip>, <ip>, <ip>"`), `ssh_source_ip`, `jump_authorized_key` (`local.ci_ssh_pubkey`),
  `bastion_hostkey_proof_sh` (`file()`, raw). A precondition: every target inside the private
  subnet, none equal to the bastion's own address, the source one of the web hosts. The single
  source address is today's role shape; the connector PR, which turns `tunnel_connector` into a set
  of one or two holders (ADR-327 addendum 2026-12-01, Role shape), owns rewriting `one()`, the
  precondition and the input row into a set (recorded in B's ADR addendum).
- `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl`, beside
  `tests/web-hosts-eu-pin.tftest.hcl`, pins the derived locals: a fixture `web_hosts` with web-3 /
  10.0.1.12 yields the expected jump set, PermitOpen string and source; zero connector hosts (`one()`
  returns null), two connector hosts, and a target equal to the bastion's own address each fail the
  plan.
- `apps/web-platform/infra/bastion-jump-inputs.lock`: the derived jump set and source address,
  committed; `bastion.test.sh` compares it with the values derived from `variables.tf` and
  `git-data.tf`. A later PR that edits `var.web_hosts` or moves the connector reds until it updates
  the lock, and that PR then owns a "bastion replace follows" hold (the drift residual gets an owner
  and a detector; see `### Distinctness / drift safeguards`). A CI key rotation is a `-replace` of
  `tls_private_key.ci_ssh` with no repo edit, so no lock can see it; it is covered by the
  `ci-ssh-key.tf` rotation note and the replace gate refusing a planned change to that address.
- Template: the users block (`default` kept first, then `soleur-jump`: `system: true`,
  `no_create_home: true`, `lock_passwd: true`, shell `/usr/sbin/nologin`). The nft output row names
  the account (`meta skuid soleur-jump`), as the baseline's `systemd-network` and
  `systemd-timesync` rows already do; at a reboot the name resolves from `/etc/passwd`.
  `02-jump.conf` (`AllowUsers soleur-jump`, global `AllowTcpForwarding no`, then
  `Match User soleur-jump` with `AuthorizedKeysFile /etc/ssh/authorized_keys.d/soleur-jump`,
  `AllowTcpForwarding local`, `PermitOpen ${bastion_permitopen}`, `PermitTTY no`,
  `ForceCommand /usr/sbin/nologin`); the baseline gains
  `add rule inet soleur_bastion input ip saddr ${ssh_source_ip} ip daddr ${private_ip} tcp dport 22
  accept comment "soleur-egress: ssh.service"` and `add rule inet soleur_bastion output meta skuid
  soleur-jump ip daddr { ${bastion_jump_set} } tcp dport 22 accept comment "soleur-egress:
  ssh.service"`, both below the metadata drop; the ssh unit's drop-in `ssh.service.d/10-soleur-gate.conf`
  in the system unit directory (`Requires=nftables.service`, `After=nftables.service
  bastion-egress.service`, `Wants=bastion-egress.service`,
  `ExecStartPre=/usr/local/sbin/bastion-hostkey-proof.sh gate`,
  `ExecStopPost=-/usr/bin/pkill -KILL -u soleur-jump` (Ubuntu's ssh.service is `KillMode=process`
  and each login sits in its own session scope, so stopping the listener alone leaves established
  forwards running, and a stopped nftables also flushes the uid-bound output row), an empty
  `ExecReload=` then
  `ExecReload=/usr/local/sbin/bastion-hostkey-proof.sh gate` and `ExecReload=/bin/kill -HUP $MAINPID`);
  the stages above; `on_err` masks ssh and removes the marker before anything else, each new
  command ending `|| :` (`set -e` from the apt item is still on inside the trap).
- `tests/scripts/lib/bastion-resources.txt`: the "NOT listed" note gains `tls_private_key.ci_ssh` as
  a referenced upstream address (the replace gate refuses a planned change to it, as it does for
  `betteruptime_heartbeat.bastion`). `ci-ssh-key.tf`'s rotation note gains the bastion (a rotation
  also needs a bastion replace once the jump PR lands).
- `bastion-lint.py`: the bootcmd-mask check is inverted into: ssh.socket masked in bootcmd every boot;
  ssh.service masked in bootcmd only when the marker is absent; the drop-in present with exactly
  those unit lines; the proof script present (0700, raw, not base64) and called by the `ssh_hostkey`
  stage and by the drop-in; the authorized-keys file `root:root 0644` with `from=` equal to the
  source; the pin file's content equal to the Terraform public key (`hostkey` mode); every new
  `on_err` command ends `|| :`. `INPUT_OPEN` gains exactly the rendered connector row (F2), WIDENERS
  applied, and refuses any second tcp/22 input row. `PRIVATE` admits exactly the one jump output row:
  `meta skuid soleur-jump`, `tcp dport 22`, its `ip daddr` set equal to the set the lint derives from
  `variables.tf` and `git-data.tf`, and equal to the `PermitOpen` list; the skuid user check admits
  `soleur-jump` only because the render's `users:` block creates it. The connector row in the
  baseline and the addresses in the gate env file come from the same two template inputs, and a lint
  row checks they agree. `emitter()`: ready after `ssh_listen`; stage order as above;
  `PermitRootLogin no` present.
- `scripts/lib/test-affected-paths.sh` (Phase 1, after PR A, which edits it): an explicit edge from
  `apps/web-platform/infra/cloud-init-git-data.yml` to the parity suite, so a git-data proof edit
  runs it; the parity suite's failure message says the bastion copy must change too and a bastion
  replace follows.

### Heartbeat (Phase 4, F1)

`bastion-heartbeat.sh` (PR A's version). The existing order stays (F1: `egress_refresh_stale` keeps
precedence; with no egress stamp the script beats nothing). After it, if `/var/lib/soleur/ssh-armed`
exists: a verdict file (a regular file, not a symlink; only its first line, at most 33 bytes, is
read) holding a word matching `^[a-z_]{1,32}$` → `/fail reason=ssh_gate_<word>`; any other content
→ `/fail reason=ssh_gate_invalid`;
else `systemctl is-active ssh.service` → `active` beats, `activating` reports nothing this beat (sshd
starting at `ssh_listen` or a reboot), anything else → `/fail reason=ssh_down_<Result>`, with the
unit's `Result` property (`exit-code`, `signal`, `start-limit-hit`, `timeout`, ...) validated by the
same `^[a-z_-]{1,32}$` pattern, so a crash, sshd's own config check failing and a start-limit stop are
told apart without the journal. After a gate refusal the verdict file outranks `Result`, so a unit
stopped at its start limit still pages `ssh_gate_<word>`. Before the marker
exists (first boot before `ssh_listen`, a not-ready boot) it reports nothing about ssh.

Consequence, stated so no row expects otherwise: when nftables.service fails at a reboot,
bastion-egress.service cannot run either, the stamp under `/run` is gone, and the page is missed
beats then `egress_refresh_stale`, never `ssh_down_<Result>`.

## Implementation Phases

### Phase 0 — now, outside PR A's files (this draft PR)

Files: `apps/web-platform/infra/bastion-hostkey-proof.sh`,
`apps/web-platform/infra/bastion-hostkey-proof.suite.sh`,
`apps/web-platform/infra/bastion-hostkey-proof-parity.suite.sh`, and one committed fixture
(`apps/web-platform/infra/fixtures/bastion-hostkey-proof/nft-input-chain.txt`). None is in #13376's
diff, and no registry file is touched. The discoverability ratchet
(`plugins/soleur/test/preflight-discoverability-test.test.ts` `BASELINE_DECLARED_PROBES`) IS
bumped in Phase 0 (104 → 105, +1 for this plan's `credentials_required`), committed with the plan as
PR A does with its own, so G1 stays green. PR A bumps the same line; the Phase 1 rebase resolves
that one-line conflict to one over main's value after PR A.

0. **Measurement spike (throwaway; findings go in the PR body).** In a local privileged
   `ubuntu:24.04` container with systemd as PID 1 (the rehearsal's own harness pattern, no PR A file
   touched), load a ruleset shaped like the baseline and record: the printed form of the connector
   row in `nft list chain inet soleur_bastion input` (the one string the gate matches);
   `systemctl is-active ssh.service` and a read of the verdict file from a `systemd-run` transient
   unit carrying the heartbeat's sandbox properties and `User=`; which unit runs cloud-init's
   bootcmd on the pinned image (`cloud-init-network.service` on cloud-init 24.3+, or
   `cloud-init.service`), which anchors row ORD. If a sandboxed read fails, the plan is amended
   before Phase 4, not pre-designed now.
   **Findings (2026-12-03):** measured in `ubuntu:24.04` with `--cap-add NET_ADMIN` (no systemd as
   PID 1), nftables v1.0.9: the header prints as `type filter hook input priority filter; policy drop;`
   (the template's `priority 0` is printed as `filter`) and the connector row prints byte-for-byte as
   written. That capture is the committed fixture. NOT measured in Phase 0: the sandboxed
   `systemd-run` read and the bootcmd unit for ORD; both need systemd as PID 1 and move to Phase 4
   and the rehearsal's ORD fact line respectively.
1. **RED first** (cq-write-failing-tests-before): write both suites against an absent script; run them
   detached and read the exit-code file (`bash <suite> > "$S/p0-<name>.log" 2>&1; echo $? > "$S/p0-<name>.rc"`
   in the background, `$S` the session scratchpad). Both must exit non-zero with the extraction
   guard's message, not a crash.
2. Write `bastion-hostkey-proof.sh` (function, `bastion_proof`, `bastion_gate`, the `$1` dispatch).
3. **Mutation suite** (`bastion-hostkey-proof.suite.sh`), G6 rows copied from
   `git-data-runcmd-rehearsal.test.sh` and driven under `dash` with throwaway keys minted in a
   `mktemp -d` work dir:
   - extraction guard: the function is lifted from the script (`awk '/^bastion_hostkey_proof\(\) \{$/…'`);
     empty, renamed or unclosed → red, never a vacuous pass;
   - must-PASS: one hostkey, matching fingerprint; the same with `sshd -T` lines reordered;
   - two hostkeys, zero hostkeys → `1 hostkey_count`;
   - wrong key; unreadable pin (`/dev/null`); missing hostkey path with an empty pin → `1 hostkey_mismatch`;
   - the `[ -z "$_hk_want" ] ||` arm removed from a copy → the matrix-row-4 input (git-data's G6 row
     2c: empty pin and empty hostkey) reads `0 ok` (the arm is load-bearing), with a `cmp` proving
     the mutation landed;
   - ssh-keygen absent from PATH → `2 ssh_keygen_absent`; a stub `sshd` exiting 1 → `sshd_t_failed`;
   - a neutered copy (`return 0`) lets the count and mismatch rows through (the harness drives the
     function it claims to);
   - gate rows with stub `nft`/`sshd` scripts passed as arguments, the stub chain built from the
     spike's printed connector row: marker absent → `not_armed`; `nft` rc 1 → `chain_absent`; policy
     accept → `chain_not_drop`; connector row missing, or present with another source address →
     `connector_row_absent`; all good + proof ok → rc 0 and no verdict file; proof mismatch →
     verdict file holds `hostkey_mismatch`; the right row second after another input row still
     passes; a refusal with `/run/soleur` absent still writes its verdict (the directory is created);
     must-FAIL non-canonical inputs: a `policy accept` chain whose rule comment contains
     `policy drop` → `chain_not_drop`; a printed source that the expected address is a prefix of
     (`10.0.1.1` vs `10.0.1.12`) → `connector_row_absent`; an empty gate env file and one without
     `SSH_SOURCE_IP` → `gate_env_invalid`. The good-path chain is one committed real `nft list`
     capture from the spike (`apps/web-platform/infra/fixtures/bastion-hostkey-proof/nft-input-chain.txt`,
     synthesized addresses web-3 / 10.0.1.12), not a string assembled from the matcher's own input.
4. **Parity suite** (`bastion-hostkey-proof-parity.suite.sh`): extract `git_data_hostkey_proof() {…}`
   from `cloud-init-git-data.yml` (strip its 4-space indent) and `bastion_hostkey_proof() {…}` from
   the script; rename the former; `diff` must be empty. Guards: both extractions non-empty and
   closed; exactly one definition per side (a later definition overrides an earlier one in sh); the
   git-data body carries no `${` or `$${` (so template text equals render); a one-character edit to
   either copy reds; a copy with the rename skipped reds. Every mutation edits COPIES in a
   `mktemp -d` work dir (or a `scripts/soleur-sandbox.sh` sandbox), never the tracked files.
5. **GREEN**: both suites exit 0; shellcheck clean (`shellcheck -s sh` on the script, `-s bash` on
   the suites). `bastion.test.sh` SHAPE (it reads every tracked `*bastion*` file) stays green with the
   new files tracked, on this branch AND read-only against PR A's head at a recorded SHA
   (`gh pr view 13376 --json headRefOid`, quoted in the PR body; its `bastion-lint.py` and
   `bastion.test.sh` from `gh pr diff 13376`/`git show` into the scratchpad, run there against B's
   tree); `web-hosts-generic.test.sh` literal ratchet stays green (no new web-1 literal).
6. Commit; push only with the parent's go (this session commits plan artifacts only).

**How the Phase 0 suites run until Phase 1:** they are not `*.test.sh`, so no runner, CI leg or
orphan lint sees them (registration would need `apps/web-platform/infra/suite-durations.tsv` and
`suite-shard-legs.tsv`, both in PR A's diff). They are run detached by the session that edits them,
and the exit-code file is quoted in the PR body. They gate nothing until Phase 1, which the PR body
states.

### Phase 1 — after PR A merges: rebase and register

Preconditions: #13376 merged; #13414 merged. `git fetch origin && git rebase origin/main` (B's
branch carries only plan, spec and Phase 0 files, so no conflict is expected). `git mv` the suites to
`bastion-hostkey-proof.test.sh` and `bastion-hostkey-proof-parity.test.sh`; `git add`; then
`python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (weight row and
leg in one pass); add the `test-affected-paths.sh` edge. Run detached:
`scripts/test-all-corpus-weight-budget.test.sh`, `scripts/lint-orphan-test-suites.sh`,
`apps/web-platform/infra/run-registered-suites.sh --list`.

### Phase 2 — template and Terraform inputs (RED rows first in Phase 3's suites)

`bastion-cloud-init.yml`, `bastion.tf`, the tftest, `bastion-jump-inputs.lock`,
`tests/scripts/lib/bastion-resources.txt`, `ci-ssh-key.tf` (comment) as in
`### Template, Terraform and lint`. Measure: `bastion.test.sh` BUDGET prints the stored bytes; record
raw and stored bytes and headroom (AB-2).

### Phase 3 — lint, unit suite and rehearsal

- `lib/bastion-lint.py` arms as above; `bastion.test.sh`: row 12 inverted, `em2` re-anchored on
  `STAGE=ssh_listen`, one mutation row per new lint arm (see `## Guard Contract`), the lock row.
- `bastion-runcmd-rehearsal.test.sh` (stage literals, `HEALTHY_TRAIL`, `REBOOT_TRAIL`, `healthy_rk`).
  The reboot rows run as successive restarts of ONE booted container (RL → RB → RB-G → RB-M), a
  requirement, not "where possible"; each row first re-asserts the state it starts from (pin
  restored, egress script restored, baseline loadable) so one failure cannot be blamed on the next
  row. No row asserts an absence without a positive precondition: "nothing listens on :22" is read
  only after `systemctl show -p ActiveState,Result ssh.service` reaches a final state and the journal
  shows the gate ran (bounded polling, never a sleep); "no beat" is read only after
  `bastion-heartbeat.service` is started directly and its run count went up; B2's settle-boot state
  is read from `journalctl -b -1`.
  - **B1/B1-C healthy:** trail has `ssh_hostkey` and `ssh_listen`; ssh.socket masked; ssh.service
    enabled and active; a listener on :22; the marker present; the journal shows the gate's
    ExecStartPre before sshd's "Server listening"; `sshd -T` shows `permitrootlogin no` and one
    `hostkey`; `sshd -T -C user=soleur-jump,host=x,addr=<source>` shows `allowtcpforwarding local`,
    the `permitopen` list, `permittty no`, the `forcecommand` and the `authorizedkeysfile`, and
    `-C user=root,...` shows `allowtcpforwarding no`; the `soleur-jump` read also shows
    `allowagentforwarding no`, `allowstreamlocalforwarding no`, `x11forwarding no`,
    `permittunnel no` and `gatewayports no` (from `01-hardening.conf`, so a later drop-in or
    `Match` edit that re-enables one reds); `getent passwd soleur-jump` is a system account
    with `/usr/sbin/nologin`.
  - **ORD (records the Unverified):** prints `BRH_FACT ssh_after_bootcmd=<yes|no>` from
    `systemctl show -p After ssh.service` and the bootcmd unit the spike named, and prints that
    unit's name; an empty read prints `unknown`, never `no`. A fact line, not a verdict: F3 makes
    safety independent of it.
  - **HK (wrong key):** the pin file rendered with a throwaway key → `fresh_boot_not_ready_ssh_hostkey`
    with detail `hostkey_mismatch`; nothing listens on :22; ssh.service masked; marker absent. It
    runs in the rehearsal's existing failing-boot wave (beside M1/M2) and is kept as a boot because it
    is the only proof of the FIRST-boot wiring (runcmd `ssh_hostkey` → `on_err` → Sentry stage).
  - **RB (plain reboot of a ready B1, with bastion-egress.service failing, F4):** the egress script
    made to fail, then stop and start the container → sshd listening again (the closed chain is
    loaded); the gate ran before it this boot; the marker persisted; bootcmd did not mask
    ssh.service; the heartbeat stub records no beat (no egress stamp), with uptime pinned below
    PR A's `MAX_AGE_S` through the heartbeat's `BASTION_HEARTBEAT_UPTIME` seam (a container's
    `/proc/uptime` is the host's).
  - **RB-G (reboot with a gate refusal):** the pin file replaced, then a restart → nothing listens;
    the verdict file reads `hostkey_mismatch`; after the unit's retries run out (`start-limit-hit`)
    the stub still records `/fail` with `reason=ssh_gate_hostkey_mismatch`, not `ssh_down_*`, once an
    egress stamp exists (the row restores egress first).
  - **RL (reload, on the ready B1 before RB):** the pin replaced, `reload` → sshd still active and
    listening, verdict file `hostkey_mismatch`, stub records `reason=ssh_gate_hostkey_mismatch`; the
    pin restored and reloaded → verdict file gone, next beat clean.
  - **RB-M (reboot with the closed chain unavailable):** the baseline file made unloadable (the row
    first asserts nftables.service failed) → nothing listens on :22, ssh.service not active
    (`Requires=`), no `soleur-jump` process remains; the stub records no beat, and, with the stale-stamp window shortened by the
    rehearsal's existing seam, `/fail reason=egress_refresh_stale`.
  - **F1 (existing egress_load fatal):** additionally asserts ssh.service masked and nothing
    listening after the fatal.
  - **SL (fatal after the listener exists):** a mutation failing the stage right after `ssh_listen`
    (the positive check) with the marker written and sshd up → `fresh_boot_not_ready_ssh_listen`
    whose detail carries the unit's Result (and, in a variant where the gate refuses at
    `ssh_listen`, the verdict word);
    after `on_err`: marker gone, ssh.service masked and stopped, nothing listening, and no
    `soleur-jump` process remains (a forward opened before the fatal is killed).
  - **B2 (kernel-settle reboot):** during the settle boot the marker is absent and nothing listens
    on :22; after it, the final trail carries both `ssh_hostkey` and `ssh_listen`.
  - **JF (jump forward, end to end):** inside the booted container a stub target listens on one
    permitted destination (an added dummy-interface address from the rendered jump set) at :22; a
    client holding a throwaway key rendered as the jump key, connecting from the rendered source
    address, runs `ssh -W <target>:22 soleur-jump@<bastion>` and reaches the stub. Refused: `-W` to a
    non-permitted private address; `-W` to a permitted address on another port; a shell or exec
    request; `-R` (remote forward); `-w` (tunnel); `-W` to a unix-socket path; the key offered for
    user `ubuntu` (`AllowUsers`). The `from=` option is held by a lint row (Guard 4 row 7), since the
    input row already drops any other source before sshd sees it. This is the only row that exercises `restrict,port-forwarding`, `PermitOpen`,
    `ForceCommand` and the uid-bound output row together before the jump PR depends on them
    (advisor consult, Phase 4.5).
  Row counts, the boot budget (waves), the rehearsal's wall time and its red rate are re-measured
  and stated in the PR body; the 14-day re-read measures the rehearsal before B's rows, which the
  PR body says. The job's timeout and `_SUITE_BOUNDS` are raised only if the measurement needs it.

### Phase 4 — heartbeat

`bastion-heartbeat.sh` ssh arms (F1) and their rows in `bastion.test.sh` HEARTBEAT: stale stamp
first; no stamp → no beat; marker absent → no ssh report; verdict word validated; `activating` →
no report; not active → `ssh_down_<Result>`.

### Phase 5 — budget, ledger, C4

- AB-2: stored base64gzip bytes, raw bytes and headroom, measured, in the PR body.
- `scripts/encryption-posture-ledger.json` `bastion.baked_credentials_on_host`: evidence gains the pin
  file (public key, 0600), the proof script, the jump account's authorized key (the CI public key,
  not a secret); `live_verification` replaces "sshd masked" with the boot-verified proof stages;
  `reevaluate_when` unchanged.
- `model.c4`: the bastion element (sshd behind the gate, `soleur-jump` reaching three private
  addresses, unused until the jump PR); the `bastion -> sentry` edge (stages `ssh_hostkey`,
  `ssh_listen`); the `bastion -> betterstack` edge (`ssh_gate_<verdict>`, `ssh_down_<Result>`). Regenerate
  `model.likec4.json`; run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and
  `plugins/soleur/test/c4-count-parity.test.sh`.

### Phase 6 — ADR addendum and runbook

- ADR-327 addendum (B): the invariants P1-P6, F1-F4, the amendment of "Egress rows land with the
  consumer they serve" (the jump rows land with the account that will carry the jump PR's callers,
  before those callers, because the replace that delivers them must be ready before the jump PR),
  AB-1, the residuals below.
- `bastion-host.md`: sshd state lines; the new not-ready stages and their recovery; the heartbeat's
  ssh reasons and their recovery (`ssh_down_<Result>` or `ssh_gate_<word>` on a ready host is recovered by a
  replace on the owner's typed go; a gate refusal makes ssh.service hit its start limit, which is
  expected and clears on the replace); the pages expected while a not-ready replace and its revert
  are in progress (missed beats until the next ready boot).
- ADR-327 addendum also records: the parity coupling (a git-data proof fix now edits the bastion
  copy and is followed by a bastion replace); the connector PR's obligation to turn the single
  source into a set; the owner of the rendered-input drift (the PR that edits the input, detected by
  the lock row); the CI key now also reaching the jump account (rotation needs a bastion replace).

### Post-merge (each act needs the owner's typed go naming its exact command)

No bastion-host-* or recovery run queued, waiting or in progress → merge → the push apply plans 0
bastion actions (the bastion is in `OPERATOR_APPLIED_EXCLUSIONS`), and the release and production
deploy triggered by `apps/web-platform/**` are green → the replace from main at or after B's merge
commit: rehearsal gate → replace → boot-verify ready (`ssh_hostkey` ok, `ssh_listen` positive) within
30 min → `paused=false status=up`, read at least 480 s after ready, bound to the new server id,
twice in a row → only then may the jump PR open for merge. Not ready → a revert
PR of B, then a replace on the owner's go.

## Files to Create

| File | Phase |
| --- | --- |
| `apps/web-platform/infra/bastion-hostkey-proof.sh` | 0 |
| `apps/web-platform/infra/bastion-hostkey-proof.suite.sh` (renamed `bastion-hostkey-proof.test.sh` in Phase 1) | 0 |
| `apps/web-platform/infra/bastion-hostkey-proof-parity.suite.sh` (renamed `bastion-hostkey-proof-parity.test.sh` in Phase 1) | 0 |
| `apps/web-platform/infra/bastion-jump-inputs.lock` | 2 |
| `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl` | 2 |
| `apps/web-platform/infra/fixtures/bastion-hostkey-proof/nft-input-chain.txt` | 0 |

## Files to Edit

| File | Phase |
| --- | --- |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` +1 in Phase 0, recomputed at the rebase onto PR A) | 1 |
| `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` (regenerated) | 1 |
| `scripts/lib/test-affected-paths.sh` (git-data template → parity suite edge) | 1 |
| `apps/web-platform/infra/bastion-cloud-init.yml` | 2 |
| `apps/web-platform/infra/bastion.tf` | 2 |
| `tests/scripts/lib/bastion-resources.txt` (comment only) | 2 |
| `apps/web-platform/infra/ci-ssh-key.tf` (rotation note only) | 2 |
| `apps/web-platform/infra/lib/bastion-lint.py` | 3 |
| `apps/web-platform/infra/bastion.test.sh` | 3, 4 |
| `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` | 3 |
| `apps/web-platform/infra/bastion-heartbeat.sh` | 4 |
| `scripts/encryption-posture-ledger.json` | 5 |
| `knowledge-base/engineering/architecture/diagrams/model.c4`, `model.likec4.json` (generated) | 5 |
| `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` | 6 |
| `knowledge-base/engineering/operations/runbooks/bastion-host.md` | 6 |

`.github/workflows/*` and `scripts/lib/bastion-boot-verify.sh` are not edited: readiness reads only
`fresh_boot_ready`, and the stage names are free text in the trail.

## Open Code-Review Overlap

None (98 open `code-review` issues checked against every path above on 2026-12-02; no match).

## Hypotheses

No outage is being diagnosed and B dials nothing. These are the diagnosis order for B's own failure
modes after its replace, L3 to L7, so a later reader does not start at sshd.

1. **L3 firewall.** The Hetzner firewall `soleur-bastion` has zero inbound rules and filters only the
   public interface; the private network is unfiltered by Hetzner (ADR-327, bullet "Hetzner firewalls
   filter only the public interface."). B adds
   no Hetzner rule. Verification at B's replace: the replace gate's read of the firewall
   (`fw_rules=0`) in the run log. [verified at plan time by reading `bastion.tf`: no rule block]
2. **L3 host filter.** The nft input chain is policy drop with one tcp/22 row from the connector's
   private address to the bastion's. The connector's address is derived from `var.web_hosts`
   (`tunnel_connector`) and pinned by `bastion-jump-inputs.lock`; a wrong address is a drop at L3
   (the client times out) that no on-host signal reports, since the gate checks the row it rendered.
   Verification: the rehearsal's B1 row reads the loaded chain and JF connects from the rendered
   source; on the real host, the gate refuses (`chain_absent`/`connector_row_absent`) and the
   heartbeat pages. [deferred: post-replace, not verified at plan time]
3. **L3 routing.** The private NIC is hot-attached; `private_ip` waits for 10.0.1.70 before
   `ssh_hostkey`. Verification: `private_ip` stage in the boot trail. [deferred: post-replace]
   L3 DNS: opt-out, every address here is a private IP literal from Terraform; no name is resolved
   on the jump path. Reachability from the connector is proven only by the rehearsal (JF) and, after
   the jump PR, by its own probe; B adds no live probe because no caller exists.
   L7 TLS: opt-out, sshd is not HTTPS; the Better Stack `/fail` path is PR A's, unchanged.
4. **L7 sshd.** Only after 1-3: the gate's verdict word (Better Stack `/fail` reason) and the boot
   trail's `ssh_hostkey`/`ssh_listen` detail. [deferred: post-replace]

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at first, because no caller dials the
  bastion until the jump PR. A broken template makes B's replace not ready: boot-verify powers the new
  server off and callers stay on web-1. The user-facing artifact at risk is later: the jump PR moves
  CI's deploy and git-data jump onto this host, so a host that serves the wrong key or loses sshd
  after a reboot would stop deploys and the git-data jump. Steady-state saves and Art. 17 erasures,
  including `cron-git-data-erasure-redrive`, dial git-data directly from the web hosts
  (`server/git-data-replication.ts`, `server/account-delete.ts`) and are not affected; the recovery
  levers in `git-data-cutover.yml` (unfreeze, rollback, redeploy, the erasure probe) use the jump, so
  after the jump PR a held freeze could not be cleared while the bastion is down, and a stopped
  deploy path blocks the rollback or hotfix of a broken or leaking release until the bastion is ready
  again (paged by Better Stack `/fail reason=ssh_down_<Result>` or `ssh_gate_<word>`). B's proof and
  positive ready check exist so that the jump PR never builds on such a host.
- **If this leaks, the user's data is exposed via:** the private network. After B, `soleur-jump` on
  the bastion can open tcp/22 to both web hosts and to git-data, where users' repositories live. Any
  member of the private network can already open a connection to git-data port 22 (ADR-327 residual;
  #12880's allowlist narrows git-data to .10-.19 plus the bastion, so the bastion stays inside it). A
  process on the connector host (web-2, 10.0.1.11) holding the CI private key can, from B's replace
  (no Access token needed: the source is the connector's private address), reach git-data's sshd
  through the bastion; git-data still requires its own key and forced commands. The
  same holder reaches the web hosts' sshd through the bastion, where the CI key is root, which exposes
  every user's workspace and the keys that decrypt stored BYOK keys; that holder already has this
  today through web-1, and B adds no separation for it (`## Encryption Posture` `does_not_defend`).
  Scope-out: the bastion host private key rows are unchanged by B; impersonating the bastion to CI
  needs a Hetzner-side user_data or Terraform-state read, which the jump PR's client pin owns. Root on
  the bastion can send data anywhere behind Cloudflare (AB-1); this is an exfiltration assumption, and
  B permits no wider row because of it.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** B creates the first login on the private network whose
  forwarding reaches git-data:22, the shared store of every user's repositories, so one breach
  through it can expose one or more users' repositories; the step-3 ruling plan declared the same
  tier for the cutover. `soleur:engineering:review:user-impact-reviewer` runs at review.
- **CPO sign-off, 2026-12-03: SIGN-OFF WITH CONDITIONS.** C1 (blast-radius wording covers all users)
  applied above. C2: the claim "saves and Art. 17 erasures run on the web hosts directly" is checked
  against the code at review (an AC below). C3: user-impact-reviewer findings resolved before draft
  becomes ready (an AC below). C4: `soleur:legal:clo` confirms at review whether a breach through
  this path triggers breach-notification duties (an AC below).
- **gdpr-gate (plan audit, advisory), 2026-12-03:** no Critical/High/Medium. Low 1 (Art. 32): sshd
  auth and forward events of `soleur-jump` are not shipped off the host by B. **Amended 2026-12-06
  (review, user-impact P3; CTO ruling D7):** this is a blind window, not a no-caller window: from
  B's replace until the jump PR, a `soleur-jump` login from the connector host is not logged off the
  host. Accepted because that host already reaches git-data:22 and the web hosts directly over the
  private network with the same CI key as root, equally unlogged off-host, so the bastion adds no
  unlogged reach; the jump PR's plan (tracked on #12867, which stays open) ships the log to Better
  Stack, with #13598's runbook trigger. Low 2 (Art. 30): the bastion's path to the repository store is recorded by B's C4
  and ADR edits.

## Observability

```yaml
liveness_signal:
  what: the soleur-bastion-prd heartbeat (Better Stack), which after B also reports ssh state - a beat only when egress is fresh and, once the armed marker exists, ssh.service is active and the gate passed
  cadence: every 60 s (bastion-heartbeat.timer)
  alert_target: Better Stack monitor soleur-bastion-prd (armed, paused=false status=up), paging on /fail or on missed beats
  configured_in: apps/web-platform/infra/bastion-cloud-init.yml (bastion-heartbeat.timer, ssh.service.d/10-soleur-gate.conf), apps/web-platform/infra/bastion-heartbeat.sh
error_reporting:
  destination: "first boot: Sentry boot-stage events from the runcmd _emit (fresh_boot_not_ready_ssh_hostkey, fresh_boot_not_ready_ssh_listen), read by bastion-boot-verify into the replace run's summary; later boots: Better Stack /fail reasons ssh_gate_<verdict> and ssh_down_<Result> (F1)"
  fail_loud: "fatal Sentry event naming the stage, detail = the verdict word (hostkey_count, hostkey_mismatch) or why=ssh_keygen_absent / why=sshd_t_failed; on a later boot a /fail whose reason names the gate's verdict word, and boot-verify powers a not-ready replace off"
failure_modes:
  - mode: sshd serves another or an extra host key at first boot
    detection: ssh_hostkey stage, proof mode (in-host, before sshd starts)
    alert_route: Sentry fresh_boot_not_ready_ssh_hostkey (fatal), boot-verify not ready (layer 6 workflow run log - bastion-boot-verify ::error:: and step summary), server powered off, action-required issue BASTION_ALERT_TITLE
  - mode: sshd does not come up or does not listen at first boot
    detection: ssh_listen positive check (is-active, listener on :22, permitrootlogin no); the ready event's detail records ssh_socket_at_bootcmd=<state>; the failure detail carries the gate's verdict word if one was written, else the ssh unit's Result
    alert_route: Sentry fresh_boot_not_ready_ssh_listen (fatal) with that detail, read into the replace run (layer 6 workflow run log - bastion-boot-verify ::error:: and step summary)
  - mode: a later boot's gate refuses (marker absent, chain absent or open, connector row absent, proof failed), including after the unit hits its start limit
    detection: ExecStartPre gate writes /run/soleur/ssh-gate.verdict
    alert_route: heartbeat /fail reason=ssh_gate_<verdict> -> Better Stack page (external watcher, outside the seven in-repo layers on purpose - the bastion runs no log shipper)
  - mode: a reload is refused (a package upgrade or a reload with a changed key); sshd keeps serving the old process
    detection: the ExecReload gate writes the verdict file
    alert_route: heartbeat /fail reason=ssh_gate_<verdict> -> Better Stack page (external watcher)
  - mode: sshd down after boot for any other reason (crash, stop, dependency failure) while egress is fresh
    detection: heartbeat reads systemctl is-active ssh.service while the armed marker exists (activating reports nothing)
    alert_route: heartbeat /fail reason=ssh_down_<Result> -> Better Stack page (external watcher)
  - mode: egress fails at a reboot (DNS blip, or nftables.service failed so egress cannot run), sshd up behind the closed chain or down via Requires=
    detection: no fresh egress stamp (the only signal while egress is down)
    alert_route: missed beats, then /fail reason=egress_refresh_stale -> Better Stack page
logs:
  where: Sentry (boot trail, project of var.sentry_dsn, tag host_name=soleur-bastion); Better Stack heartbeat incidents (soleur-bastion-prd); the host journal for ssh.service holds the gate's stderr but is not shipped
  retention: Sentry per project plan; Better Stack incident history
discoverability_test:
  command: bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd
  expected_output: "paused=false status=up"
  credentials_required: "Better Stack API token (BS_TOKEN from Doppler) - the monitor state is only served by the authenticated Better Stack API; no unauthenticated endpoint shows it"
```

Layer citations (hr-observability-layer-citation): first-boot faults → Sentry boot-stage events read
by `scripts/lib/bastion-boot-verify.sh` into layer 6 (workflow run log: `::error::` and the step
summary); later-boot faults → the Better Stack heartbeat monitor `soleur-bastion-prd`, an external
watcher kept outside the seven in-repo layers on purpose (the bastion runs no log shipper). No
signal requires a host login.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/bastion.tf` only (locals and templatefile inputs, one precondition). No new
resource, provider or variable. Sensitive inputs unchanged (`var.sentry_dsn`; PR A's
the Better Stack Logs ingest variable (not a GitHub credential)). New referenced upstream address: `tls_private_key.ci_ssh`
(its public half). Values land in `hcloud_server.bastion.user_data` (stored base64gzip; the provider
keeps a hash in state). All host configuration in this plan is cloud-init content delivered by that
user_data; nothing is configured on a running host.

### Apply path

(b) `terraform apply -replace` through `apply_target=bastion-host-replace` (rehearsal gate, replace
gate, stock gate, `plan_only` first), owner's typed go for each dispatch. The bastion holds no state
worth keeping. Downtime: the bastion carries no caller, so none user-facing; bound 30 min destroy to
verdict (ADR-327 addendum 2026-12-01). The per-merge apply never reaches the bastion
(`OPERATOR_APPLIED_EXCLUSIONS`).

### Host fan-out

Not applicable: no `terraform_data` SSH provisioner is added or changed; the bastion has none.

### Distinctness / drift safeguards

- Any later edit of `var.web_hosts` (a new host, web-1's retirement) or a rotation of
  `tls_private_key.ci_ssh` changes the bastion's rendered user_data; nothing applies it until a
  bastion replace. `scheduled-terraform-drift.yml` plans the whole root, but a bastion user_data
  change there is one line in a whole-root plan with no named marker and no owner. Owner and
  detector instead:
  `bastion-jump-inputs.lock`, pinned by `bastion.test.sh` against the derived values, reds the PR
  that edits the input; that PR updates the lock and carries a "bastion replace follows" hold. The
  ADR addendum names this. On the host, the gate cannot see such drift (the chain and the gate env
  come from the same old render).
- `lifecycle.ignore_changes = [ssh_keys]` unchanged; the host key does not rotate on replace.

### Vendor-tier reality check

No vendor resource is added.

## Downtime & Cutover

- **Offline-inducing operation:** B's post-merge `terraform apply -replace` of `hcloud_server.bastion`
  (destroy, then create from B's template). The surface affected is the bastion only.
- **Zero-downtime evaluation:** no serving surface goes offline. The bastion carries no caller until
  the jump PR (B moves none), so the replace interrupts no request, deploy or user path; web-1 keeps
  carrying CI's deploys and the git-data jump throughout. A blue-green bastion (create the new host
  beside the old, cut over, retire) buys nothing here and is not adopted: there is no traffic to
  drain, and the replace workflow, its gates and boot-verify are built for one bastion.
- **Bounded window and verification:** destroy to verdict is bounded at 30 min (ADR-327 addendum
  2026-12-01); per stage: rehearsal gate → `plan_only` → replace → boot-verify READY (`ssh_hostkey`,
  `ssh_listen`) → `paused=false status=up` read at least 480 s (the grace) after ready, bound to the
  new server id, twice in a row. Expected pages during the window: missed beats on
  `soleur-bastion-prd` until the new host's first beat.
- **Rollback:** not ready → boot-verify powers the new server off; a revert PR of B, then a replace on
  the owner's typed go (`## Operator Holds`). Callers are unaffected either way.
- **Sign-off:** the replace is an owner's typed go naming the exact command (`## Operator Holds`).

## Encryption Posture

```yaml
at_rest:
  - store: bastion.baked_credentials_on_host (amended)
    mechanism: plaintext-exception
    evidence: apps/web-platform/infra/bastion-cloud-init.yml write_files adds /etc/soleur/bastion-ssh-pin (0600 root, the Terraform host PUBLIC key), /etc/soleur/bastion-ssh-gate.env (0600 root, two private addresses), /etc/ssh/authorized_keys.d/soleur-jump (root:root 0644, the CI PUBLIC key with from=<source>,restrict,port-forwarding) and /usr/local/sbin/bastion-hostkey-proof.sh (0700 root); none is a secret; the host private key, DSN, heartbeat URL and Logs token rows are unchanged
    defends_against: a non-root process reading the pin or the gate inputs (0600 root); a pin taken from the on-disk .pub, which root or cloud-init could have replaced (the pin comes from the template)
    does_not_defend: root on the bastion; a Hetzner-side read of user_data; a holder of the CI private key connecting from the connector holder's address (it logs in as soleur-jump once a client exists; the same key is already root on the web hosts, so a separate jump key would add no separation for that holder - unlike ADR-220's git-data root key, which separates a different holder)
    disclosed_as: not-publicly-claimed
    live_verification: "replace boot trail: ssh_hostkey ok and ssh_listen in fresh_boot_ready (replaces the 'sshd masked' text)"
in_transit:
  - connection: client -> bastion sshd (tcp/22 from the connector holder's private address)
    enforced_at: apps/web-platform/infra/bastion-cloud-init.yml (02-jump.conf, the nft input row)
    tls: SSH (OpenSSH, key-only, PermitRootLogin no)
    cert_verification: on
    does_not_defend: B ships no client; host-key verification is done by the jump PR's pin of the Terraform-minted key, which B's proof makes true on the host; a stolen CI key
    disclosed_as: not-publicly-claimed
  - connection: bastion soleur-jump forward -> web hosts and git-data tcp/22
    enforced_at: 02-jump.conf PermitOpen and the uid-bound nft output row
    tls: SSH end to end between the client and the destination; the bastion relays ciphertext
    cert_verification: on
    does_not_defend: a compromised bastion root can drop or delay the relay (not read it); the destination's own key and forced commands decide access
    disclosed_as: not-publicly-claimed
```

The existing exception for `bastion.baked_credentials_on_host` (tracking #12867, expires 2027-02-15)
carries over; B adds no secret to it. No new exception block.

## Task Design

Not triggered: B adds no workflow, function, cron, timer or daemon. The gate is an `ExecStartPre` on
the existing `ssh.service`, and the heartbeat timer already exists.

## Guard Contract

### Guard 1 — host-key proof (`bastion_hostkey_proof` and its two callers)

**Property.** sshd on the bastion never starts unless its effective config names exactly one host key
and that key's fingerprint equals the Terraform-minted public key.

**Assembly.** The chokepoints are every path that can start sshd: (1) runcmd `ssh_listen`, which
brings ssh.service up, and (2) every later start of ssh.service (boot, `Requires=` restart, any other
start), all of which run the drop-in's `ExecStartPre`. Both reach the one function in
`/usr/local/sbin/bastion-hostkey-proof.sh`; runcmd `ssh_hostkey` calls it first. ssh.socket is the
only other entry, and it is masked every boot.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| 1 | sshd -T dump with two `hostkey` lines | `1 hostkey_count` |
| 2 | dump with zero `hostkey` lines | `1 hostkey_count` |
| 3 | pin is another key | `1 hostkey_mismatch` |
| 4 | missing hostkey path + empty pin (both fingerprints empty) | `1 hostkey_mismatch` |
| 5 | the `[ -z "$_hk_want" ] \|\|` arm removed | row 4's input reads `0 ok` (arm load-bearing) |
| 6 | function body replaced by `return 0` (dispatch) | rows 1-3 pass through (the harness drives the real function) |
| 7 | drop-in `ExecStartPre` line removed | lint red; rehearsal RB-G listens on a bad pin |
| 7b | drop-in `ExecReload=` reset removed (a reload re-reads `HostKey` without the gate) | lint red |
| 8 | a second start path with no gate: ssh.socket unmasked in bootcmd | lint red |
| 9 | REORDER: `ssh_hostkey` stage moved after `ssh_listen` | lint stage-order red; HK row: a listener exists before the fatal |

**Harness rows.** Row 6 (the neutered copy) is the vacuity check. Must-PASS non-canonical: dump with
lines reordered, and a pin with a trailing newline.

**Anchor.** The pin is the template variable from `tls_private_key.bastion_host_ssh`; the lint's
`hostkey` mode compares the rendered pin file with the Terraform public key read from the render
inputs, not from the template text, so one diff cannot edit both.

### Guard 2 — parity with `git_data_hostkey_proof`

**Property.** The bastion's proof body equals git-data's proof body except for the function name.

**Assembly.** Two sources only: `cloud-init-git-data.yml`'s sshd_config item and
`bastion-hostkey-proof.sh`. The suite extracts each by its exact header line.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| 1 | one character changed in the bastion copy | red |
| 2 | one character changed in the git-data copy | red |
| 3 | extraction of either side empty or unclosed (dispatch) | red, never "0 compared" |
| 4 | a second definition of the function appended to the script after a compliant first | red (exactly one definition per side) |
| 5 | rename not applied (bastion copy keeps the git-data name) | red |

**Harness rows.** Row 3 is the vacuity check. Must-PASS: the git-data copy indented differently
(4 vs 0 spaces).

**Anchor.** git-data's copy is moved only by a git-data template change, which moves git-data's
template hash and forces its rung-2 rehearsal; a PR cannot weaken both silently.

### Guard 3 — sshd never listens without the closed ruleset (P1, P2)

**Property.** No tcp/22 listener exists on the bastion at any instant when the `soleur_bastion` input
chain is not loaded with policy drop and the exact connector row.

**Assembly.** First boot (bootcmd mask, marker absent), the kernel-settle reboot, `ssh_listen`,
`on_err`, every later boot (nftables.service before network-pre, `Requires=nftables.service`, the gate
reading the chain), and the masked socket.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| 1 | bootcmd ssh.service mask removed | lint red |
| 2 | gate's marker check removed | suite gate row red; lint red |
| 3 | REORDER: `on_err` flushes before masking | lint order row red |
| 3b | a new `on_err` command without `\|\| :` | lint red |
| 4 | `Requires=nftables.service` → `Wants=` | lint red; RB-M listens |
| 4b | SL: fatal after `ssh_listen` with sshd already up | `on_err` leaves no listener and no marker |
| 4c | `pkill -u soleur-jump` removed from `on_err` and the drop-in's `ExecStopPost` | lint red; SL and RB-M find a `soleur-jump` process |
| 5 | connector row source changed to a second web host after a compliant first row | lint red (exact row) and gate `connector_row_absent` |
| 6 | the marker written before `ssh_hostkey` | lint stage-order red |
| 7 | the exact connector row kept and a second, wider `tcp dport 22 accept` added after it | lint red (INPUT_OPEN refuses a second tcp/22 input row) |

**Harness rows.** RB-M's mutation must actually make nft refuse the file (the row asserts
nftables.service failed before reading :22). Must-PASS: RB (plain reboot) listens.

**Anchor.** The chain's expected content comes from `bastion.tf` values read by the lint from
`variables.tf`/`git-data.tf`, not from the render.

### Guard 4 — the jump account's reach (P4, P5)

**Property.** The only accepted private destinations are tcp/22 at exactly the web hosts' and
git-data's addresses, for `soleur-jump` only; inbound tcp/22 only from the connector holder.

**Assembly.** The baseline file's rows, bastion-egress.sh's batch rows, `02-jump.conf` PermitOpen.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| 1 | jump row's skuid removed | red (private destination with no uid) |
| 2 | jump set gains the registry address | red (set ≠ derived set) |
| 3 | PermitOpen gains a port other than 22 | red |
| 4 | a second private-destination row added after the compliant jump row | red |
| 5 | lint's `PRIVATE` check bypassed for all rows (dispatch) | the "private row for another user" fixture still reds |
| 6 | input row with a source set instead of one address | red (WIDENERS; the connector PR owns widening it to a set) |
| 7 | authorized-keys line without `from=` or with another source | red |

**Harness rows.** A fixture whose set lists the same addresses in another order must PASS.

**Anchor.** The expected set is derived by the lint from `variables.tf` and `git-data.tf`, so a diff
that widens the render must also edit those files, which moves every web-host consumer.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with an addendum (Phase 6): B's invariants, rulings F1-F4, the amendment of "Egress
rows land with the consumer they serve" (B-9), AB-1, and the residuals (rendered-input drift after
`var.web_hosts` edits or a CI key rotation; root egress). No new ADR: the decision extends ADR-327.

### C4 views

All three files read (`model.c4`, `views.c4`, `spec.c4`). Checked: actors (none new; CI is the
existing `github` system), external systems (Sentry, Better Stack: existing edges, text changes),
containers (the bastion element exists in the containers view, `views.c4` include list), access
relationships (`soleur-jump` reach). Changes: the bastion element description, the `bastion ->
sentry` and `bastion -> betterstack` edge texts. No new edge: no traffic crosses the jump until the
jump PR, which adds the runner-to-web and runner-to-git-data edges (review input). Backed by a green
`plugins/soleur/test/c4-count-parity.test.sh` run after the edit.

### Sequencing

The addendum lands in B's diff, describing the template B ships; its "ready" sentence is written as
the replace's outcome, recorded by the post-merge record step.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** every technical fork ruled by the CTO agent (seven rows of 2026-12-02 plus F1-F4 in
this session's single spawn). Residuals: rendered-input drift, root egress, ssh.service/bootcmd
ordering recorded by the rehearsal.

### Product/UX Gate

**Tier:** none (no UI surface; no file under a UI-surface glob)
**Decision:** CPO SIGN-OFF WITH CONDITIONS, 2026-12-03 (see `## User-Brand Impact`)
**Agents invoked:** soleur:product:cpo; gdpr-gate (plan audit)
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Operator Holds

- Hold: B merges only after template PR A (#13376) is merged, its bastion replace reads ready and soleur-bastion-prd reads paused=false status=up
  Gate: pr-merged 13376
- Hold: B merges only after the D5 record PR (#13417) is merged and #13113 is closed (met 2026-12-03)
  Gate: pr-merged 13417
- Hold: B merges only after the #13414 raw-scripts PR is merged and B is rebased onto it [Gate to add (added by the plan's author): `pr-merged <#13414's PR>` once that PR exists]
- Hold: B merges only after the grace PR is merged and grace 480 s is read back live [Gate to add (added by the plan's author): `pr-merged <grace PR>` once that PR exists]
- Hold: no bastion create, replace or recovery run and no infra apply is queued, waiting or in progress when B merges (bastion-host-replace.yml and bastion-host-create.yml are reusable workflows whose runs are listed under apply-web-platform-infra.yml)
  Gate: no-inflight-run apply-web-platform-infra.yml
- Hold: Operator-authorizes: the merge of B, `gh pr merge 13428 --squash`, only after the verdict-line re-read at merge shows at least 50 executions, under 10% gate-red and no episode over 4 h, B-pre-1 and B-pre-4c read green, and the three #12880 sign-off reads pass (one typed go naming that command)
- Hold: Operator-authorizes: B's bastion replace from main at or after B's merge commit, first `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<live id> -f plan_only=true -f reason='<why>'`, then the real run with `-f plan_only=false -f confirm=REPLACE-bastion@<sha>`, the real run not before 2026-12-16T01:41:49Z and only once the re-read window holds 14 days and 50 executions (each a separate typed go naming the exact command)
- Hold: Operator-authorizes: if B's replace is not ready, the merge of the revert PR of B and the replace that follows it (each a separate typed go naming the exact command)

## Class R Checks

- Unverified: the verdict-line re-read at merge (>=50 executions, <10% gate-red, no episode >4 h; 2026-12-06 read: 355, 2.3%, 3 h 23 min); the 14-day span before the real replace - not before 2026-12-16T01:41:49Z.
- Unverified: B-pre-1, main's web-platform deploy and latest push-apply green with the SSH stage - read at ready and at merge.
- Unverified: B-pre-4c, `soleur-bastion-prd` `paused=false status=up` - read at ready and at merge.
- Unverified: B-12, the three #12880 reads - at sign-off.
- Unverified: AB-2, stored user_data bytes and headroom - measured in Phase 5.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Plan host-edit PR B of epic #9421 step 3 (#12867, ADR-327)" | whole plan | mapped |
| 2 | "it moves no caller and lands the on-host host-key proof" | Overview; Guard 1; Phase 0-3 | mapped |
| 3 | "Every production dispatch needs the owner's typed go naming the exact command" | Operator Holds | mapped |
| 4 | "Run suites detached and read exit-code files" | Phase 0 step 1, Phase 1 | mapped |
| 5 | "Rulings are recorded in ... decision-challenges.md and on #12880/#12867; follow them" | Rulings this plan follows; Review-input lines | mapped |
| 6 | "do not touch those, do not dispatch anything, no SSH, no git stash" | Phase 0 scope; no dispatch in this session | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 0 files | "Phase 0 (now, outside PR A's files)" | asked |
| Phases 1-6 | "Phases 1+ (after PR A merges)" | asked |
| Measurement | "put in a \"Measurement\" section" | asked |
| Review-input lines | "one row per label with TAKE/REFUSE/N-A" | asked |
| Heartbeat ssh arms (F1) | "Later-boot gate failure must reach Sentry/Better Stack" | asked |
| Rehearsal ORD row | "the plan must name how it is checked (rehearsal row)" | asked |
| `.suite.sh` names | "say how the Phase 0 suite is run meanwhile" | asked |
| Measurement spike (Phase 0 step 0) | none - advisor consult (Phase 4.5); buys P1/P6 (the printed connector row, the sandboxed reads, the bootcmd unit for ORD) | inferred |
| Rehearsal row JF | none - advisor consult; buys P4 end to end before the jump PR depends on it | inferred |
| Lock file + locals tftest | "Out of B ... (the connector PR)" and B-3's "never literals"; buys P4/P5 against later `var.web_hosts` edits (architecture review) | inferred |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra/`, `scripts/`, `knowledge-base/engineering/`
- Planned files: 22 | Estimated changed lines: ~1,400 (rehearsal rows dominate)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Over the line threshold, but the ruled split is already applied (Phase 0
  now, the rest after PR A), and the template, lint and rehearsal must change together or the
  rehearsal boots a template its own lint refuses.

## Acceptance Criteria

### Phase 0 (this draft, before PR A merges)

- [x] `apps/web-platform/infra/bastion-hostkey-proof.sh` exists; `bastion_hostkey_proof()` starts at
      column 0; `shellcheck -s sh` clean.
- [x] `bash apps/web-platform/infra/bastion-hostkey-proof.suite.sh` exits 0, run detached with its
      exit-code file quoted in the PR body; each mutation row of Guard 1 rows 1-6 and the gate rows is
      present and was red before the script existed (RED run's rc file quoted too).
- [x] `bash apps/web-platform/infra/bastion-hostkey-proof-parity.suite.sh` exits 0; Guard 2 rows 1-5
      present.
- [x] At PR A's recorded head SHA: `comm -12 <(git diff --name-only origin/main...HEAD | sort) <(gh pr view 13376 --json files --jq '.files[].path' | sort)`
      prints only `plugins/soleur/test/preflight-discoverability-test.test.ts` (the Phase 0 baseline
      bump, the one-line conflict Phase 1's rebase resolves), and `git diff --name-only origin/main...HEAD | grep -vE '^(apps/web-platform/infra/bastion-hostkey-proof(-parity)?(\.suite)?\.sh|apps/web-platform/infra/fixtures/bastion-hostkey-proof/.*|knowledge-base/project/plans/2026-12-02-feat-bastion-host-edit-pr-b-hostkey-proof-plan\.md|knowledge-base/project/specs/feat-one-shot-12867-host-edit-pr-b/.*|knowledge-base/INDEX\.md|plugins/soleur/test/preflight-discoverability-test\.test\.ts)$'`
      prints nothing. (Amended 2026-12-03: the first draft of this AC predates the Phase 0 baseline
      bump and named no file for it.)
- [x] `bash apps/web-platform/infra/bastion.test.sh` (SHAPE) and
      `bash apps/web-platform/infra/web-hosts-generic.test.sh` exit 0 with the new files tracked.

### Before ready (after Phases 1-6)

- [ ] Branch rebased onto a main that contains #13376's and #13414's merge commits.
- [ ] `plugins/soleur/test/preflight-discoverability-test.test.ts` `BASELINE_DECLARED_PROBES` raised
      by one over the value on main after PR A, with a PLACEMENT/TRUTH/NO-SUBSTITUTE comment naming
      this plan (probe `arm-heartbeats.sh --status soleur-bastion-prd`, Better Stack read-only token,
      no unauthenticated read); the G1 row is green.
- [ ] No `*.suite.sh` file remains; both suites registered as `*.test.sh` with weight rows and legs;
      `scripts/test-all-corpus-weight-budget.test.sh` and `scripts/lint-orphan-test-suites.sh` exit 0.
- [ ] The lint arms of Guards 1, 3, 4 exist and every row of their matrices is a row in
      `bastion.test.sh` that is red under its mutation.
- [ ] `bastion-runcmd-rehearsal.test.sh` PASS in CI on B's head, with rows B1, B1-C, HK, RL, RB,
      RB-G, RB-M, F1 (extended), SL, B2, JF; the ORD fact line is printed (a fact, not a pass row).
- [ ] The rendered stage order is `egress_load, apt_path, private_ip, ssh_hostkey, heartbeat_timer,
      kernel_marker_timer, ssh_listen` and `git grep -n 'ssh_masked' -- . ':!knowledge-base/project/plans' ':!knowledge-base/project/specs' ':!*archive*'`
      prints nothing (today it hits `bastion-cloud-init.yml`, `bastion.test.sh` and the rehearsal).
- [ ] The PR body states stored and raw user_data bytes and the headroom under 32,768 B (AB-2).
- [ ] Ledger row, C4 texts (and regenerated `model.likec4.json`), ADR-327 addendum and runbook updated;
      `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `c4-render.test.ts` and
      `scripts/lint-encryption-posture.py` green.
- [ ] CPO sign-off recorded for the `single-user incident` threshold (done at plan time, with
      conditions C1-C4; C1 applied).
- [ ] C2 (checked at plan time by user-impact-reviewer: steady-state paths dial git-data directly;
      the `git-data-cutover.yml` recovery levers use the jump - wording amended): re-checked at review
      that saves and Art. 17 erasures do not traverse the bastion or
      web-1's jump is checked against the code and the result quoted in the PR body.
- [ ] C3: `soleur:engineering:review:user-impact-reviewer` ran on B's diff and every finding is
      resolved before draft → ready.
- [ ] C4: `soleur:legal:clo` answered whether a breach through the jump path triggers
      breach-notification duties; the answer is quoted in the PR body.
- [ ] Rehearsal row JF (one permitted forward, three refusals) PASS; the Phase 0 spike's findings
      are in the PR body.
- [ ] `bastion-jump-inputs.lock` row in `bastion.test.sh` and the locals tftest are green, and each
      is red under a one-address edit of `var.web_hosts` in a scratch copy.
- [ ] The PR body lists the open merge preconditions; no auto-merge is armed.

### Merge (each read at ready and again at merge)

- [ ] Every `## Operator Holds` precondition true; `## Class R Checks` reads recorded as `Checked:`.
- [ ] The owner's typed go names `gh pr merge 13428 --squash`.

### Post-merge (owner-gated)

- [ ] The push apply planned 0 bastion actions; release and production deploy green.
- [ ] B's replace (owner's go): boot-verify READY with `ssh_hostkey` and `ssh_listen` in the trail,
      within 30 min of the destroy; `soleur-bastion-prd` then reads `paused=false status=up`.
- [ ] A comment on #12867 records the replace run, the server id and the verdict; #12867 stays open.

## Test Scenarios

- Phase 0: the mutation suite and the parity suite (above), offline, no docker.
- Phase 3: `bastion.test.sh` (lint arms, BUDGET, HEARTBEAT ssh arms); `bastion-runcmd-rehearsal.test.sh`
  rows listed in Phase 3; `git-data-runcmd-rehearsal.test.sh` unchanged and green (B edits no
  git-data file).
- Regression: the existing rehearsal rows M1, M2, FA, HB404 and the kernel-marker rows stay green.

## Risks

- **Rehearsal wall time and red rate** grow with B's rows (RB, RB-G, RB-M are restarts of one
  container; SL, HK, JF add work). Measured in Phase 3 and stated in the PR body; the 14-day re-read
  covers the rehearsal before B's rows. The job timeout moves only on measurement.
- **nft's printed rule format** may differ from the rule as written; the gate matches the printed
  form of the one connector row; the Phase 0 spike records it before the matcher is written, and
  RB/RB-G run the real gate against the real nft output.
- **Rendered-input drift**: see `### Distinctness / drift safeguards`.
- **The heartbeat's `systemctl is-active` and verdict-file read under its sandbox**
  (`CapabilityBoundingSet=` empty, `ProtectSystem=strict`, root with no `User=`) are measured once, by the
  Phase 0 spike; a refusal amends the plan before Phase 4.
- **First-boot window before write_files (residual, already present today):** F3's "safety does not
  depend on ordering" holds from write_files on. Before it, only bootcmd's `mask --now` protects the
  host; if the Hetzner image enabled `ssh.socket`, sshd could listen from `sockets.target` with the
  image's config and the image's `/etc/nftables.conf`. The rehearsal's container cannot show this;
  the real boot records `ssh_socket_at_bootcmd=<state>` in the ready event's detail, and the ADR
  addendum lists it.
- **Residuals (root, AB-1):** root can delete the armed marker (the next boot masks ssh and the
  heartbeat says nothing about ssh), rewrite the loaded input chain between egress refreshes (each
  refresh re-loads the whole baseline in one atomic `nft -f` with `flush ruleset`, so the connector
  row is re-applied every 15 min and a non-root change cannot persist), or edit the
  gate. Each needs root on the bastion, which already defeats every on-host check; recorded in the
  ADR addendum.
- **The ruled earliest real replace** (2026-12-16) can slip with any precondition; the merge may come earlier on the re-read thresholds (ADR-327 amended 2026-12-06).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text,
  or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or
  `soleur:work`.
- The unit is `ssh`, never `sshd` (`Alias=sshd.service` exists only when ssh.service is enabled); the
  drop-in directory is `ssh.service.d/` in the system unit directory.
- `/run/sshd` must exist before `sshd -T` in runcmd (24.04 socket activation creates it only on first
  start); inside the gate it already exists (`RuntimeDirectory=sshd`).
- `soleur-jump` must exist before nft loads a rule naming it: `users` runs before runcmd's
  `egress_load`, and on later boots the account is already in `/etc/passwd`. `write_files` runs
  BEFORE `users`, so nothing written there may be owned by `soleur-jump` (the key file is
  `root:root 0644` at an absolute path; sshd refuses a `root:root 0600` key file for another user).
- `sshd -T` without `-C` does not evaluate `Match`; every check of the jump account's settings uses
  `sshd -T -C user=soleur-jump,host=x,addr=<source>`.
- Phase 0 suites are not `*.test.sh` on purpose; renaming them early registers them and reds the
  corpus weight budget until the PR-A-owned tables are regenerated.
- Do not touch #13376 or the grace PR (#13417 is merged); do not dispatch; no host login.
