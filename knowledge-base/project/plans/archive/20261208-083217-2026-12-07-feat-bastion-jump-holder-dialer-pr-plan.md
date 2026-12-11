---
title: "feat(infra): jump PR — move the ssh. jump role from web-1 to the bastion (dialer PR 2 of 3)"
date: 2026-12-07
slug: feat-bastion-jump-holder-dialer-pr
branch: feat-feat-12867-jump-pr
issue: 12867
refs: [12867, 13598, 9421, 13116, 12880]
closes: []
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Jump PR: the ssh. jump role moves from web-1 to the bastion

Ref #12867 (never Closes; #12867 stays open until the connector and registry PR lands). Ref #13598, Ref #9421.
Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Second dialer PR of step 3 of the web-1 retirement (#12867, epic #9421, ADR-327). It lands the role-map
commit that names a jump holder, every `cf-tunnel-ssh-bridge` caller reaching web-1, web-2 and git-data
through whichever host holds the jump with each hop pinned, and the flip of the holder to the bastion.
Ruled by CTO agent, 2026-12-07: the "jump PR" ships as four PRs (see `## Rulings this plan follows`):

| PR | What | Moves a caller | Needs a bastion replace | Re-read at merge |
| --- | --- | --- | --- | --- |
| **J-log** (this branch) | the bastion's off-host `soleur-jump` login log, and the #13598 breach-runbook trigger | no | yes, ideally B's first real replace | no |
| **J-a** | `var.jump_holder` (value stays `"web-1"`), one ssh_config generator in the bridge for either holder, the pin file, the replace refusal, the read-only jump probe | no | no | no |
| **J-b** | the flip: `jump_holder = "bastion"` | yes | no | yes |
| **J-c** | the drain: `jump_holder = "web-1"`, stacked on J-b, open and green before J-b merges | yes (back) | no | yes |

This session drafts J-log, then J-a if time allows. Neither merges here. Each merge needs the owner's typed go.

## Research Insights

### Premise Validation (Phase 0.6, read 2026-12-07)

- #12867 open; #13598, #13116, #12880, #13532, #12871 open; #13428 (B) merged 2026-12-06 as 932040c726.
  Held.
- B's real bastion replace has not run (plan-only rehearsal 47690233354 passed; #12867 comment
  7474730061). The bastion still boots the bytes from before B, so its sshd is masked today and nothing
  can dial it. The jump PR's flip cannot be exercised live before that replace.
- Collision pre-check: open PR #13653 (a parallel session, `adr-327-rerule-14-day-span`) amends only
  ADR-327's "Re-read" bullet. It adds, for the jump PR: a coverage condition in place of the 14-day span,
  and "its drain PR is open with green checks" before merge. Unmerged; this plan takes both rule sets
  (see `## Measurement`). No shared branch or file with this PR except ADR-327, which this PR amends in
  a separate addendum, rebased after #13653 if it merges first.
- Two terms in the obligation comment do not match code: `jump_holder` is not an identifier (the role
  is the bool `jump` field in `var.web_hosts`), and `terraform-apply-web-platform-host` and `web-1-swap`
  are concurrency group names, not workflow files.

### Property List (Phase 0.6b)

1. P1: every `cf-tunnel-ssh-bridge` caller reaches web-1:22, web-2:22 and git-data:22 whichever host
   holds the jump, and each hop verifies a pinned host key (no trust on first use).
2. P2: one value names the jump holder; the `ssh.` ingress, the callers, the ingress verifier and the
   replace refusal all derive from it.
3. P3: setting the holder back to web-1 restores today's paths (the drain), with no other edit.
4. P4: web-1 keeps its sshd, CI key, host key, private address and git-data access until step 7.
5. P5: no replace (not recovery) of the bastion runs while it holds the jump.
6. P6: the flip is checked from the user's side before, during and after, with stop and reverse rules,
   and one read-only CI dial crosses the jump.
7. P7: the recorded architecture (ADR-220, ADR-114, ADR-327, ledger, C4, breach runbook) matches the
   code at merge.
8. P8 (J-log): every `soleur-jump` login, failed login and new connection on the bastion is recorded in
   Better Stack source 2868384 within about a minute, and an investigator can tell "no jump use" from
   "the log was not flowing" (the breach runbook's three outcomes).

### Cut List (Phase 0.6b)

- A second bastion for blue-green: refused by ADR-327 2026-12-01 ("drain-then-replace, with no second
  bastion").
- A new tunnel hostname for the bastion: ADR-114 I2 and ADR-327 keep one `ssh.` route whose origin moves.
- A repo-wide ProxyJump rewrite of callers that do not use the bridge: no such caller (grep found no
  `ProxyJump`/`-J` and no non-bridge SSH caller).

### Relevant files (base `daa0f47305`)

- Role map: `apps/web-platform/infra/variables.tf:110-111,201-202,231-236`; ingress
  `apps/web-platform/infra/tunnel.tf:75-77`.
- Bastion: `apps/web-platform/infra/bastion.tf:22-24` (host key), `:47-85` (jump targets, PermitOpen,
  `jump_authorized_key = local.ci_ssh_pubkey`), `:199-202` (fingerprint output only);
  `bastion-cloud-init.yml:43-91` (soleur-jump, `from=` connector, `restrict,port-forwarding`),
  `bastion-hostkey-proof.sh`.
- Bridge: `.github/actions/cf-tunnel-ssh-bridge/action.yml` (`server-ip` bash path `:228-233`,
  Terraform NAT path `:276-314`), `write-known-hosts.sh`.
- Callers: `apply-web-platform-infra.yml:1069` (push-apply SSH stage), `:6680` (vector_redeliver),
  `:1113-1160` (pins, web-2 via `-L` through web-1); `apply-deploy-pipeline-fix.yml:325,382-426`;
  `git-data-cutover.yml:127,491,596,1311,1413`; `workspaces-luks-cutover.yml:98,179,389,400`;
  `workspaces-luks-verify.yml:163,212,221`.
- Terraform SSH: `apps/web-platform/infra/server.tf:757` (`local.web_1_ssh_host_key`), `:788-794`,
  `:815-821`.
- Verifier: `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh:53-62,134`; tests
  `verify-tunnel-ingress-origin-infradir.test.sh`, `tunnel-origin-relative-ingress.test.sh:47,178-190`.
- Replace arm: `.github/workflows/bastion-host-replace.yml:251-253`;
  `tests/scripts/lib/bastion-host-replace-gate.sh`; `tests/scripts/test-bastion-host-replace-workflow.sh`.
- In-flight pattern: `git-data-cutover.yml:376-381`.
- Check (d): `apps/web-platform/infra/git-data-cutover.sh:448+` (`access_gate`), only reachable via
  host-touching proof mode; `scripts/followthroughs/git-data-replication-signal.sh` (verdicts `:145`).
- Ledger `scripts/encryption-posture-ledger.json:452,582,592,602,632,642`; C4
  `knowledge-base/engineering/architecture/diagrams/model.c4:475-477,863,893,1030,1130-1133`.
- ADRs: ADR-220 D1a `:96-107`, D4 `:179-199`; ADR-114 I2 `:165-169`, 2026-09-29 reading `:502-517`;
  ADR-237 `:57`.
- Breach runbook `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md:26-31,103-107`.
- Suites: `run-registered-suites.sh` (globs `*.test.sh`, run by `infra-validation.yml:887`),
  `bastion.test.sh` JUMP `:236-244`, `web-hosts-generic.test.sh`, `web-hosts-fanout-parity.test.sh`,
  `git-data-cutover-access.test.sh`, `plugins/soleur/test/terraform-target-parity.test.ts`.

### Institutional learnings applied

- `knowledge-base/project/learnings/security-issues/2026-09-21-pinning-ssh-host-keys-the-guards-pinned-presence-not-the-resolved-value.md`:
  assert the value ssh resolves (`ssh -G` over the generated config), `-F` with a generated file only,
  empty pin = refuse.
- `knowledge-base/project/learnings/2026-12-06-my-review-fix-turned-a-loud-failure-into-a-silent-retry.md`: exact-compare,
  allowlists, no silent retry.
- `knowledge-base/project/learnings/2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`:
  list the census suites a new script or workflow trips.
- `knowledge-base/project/learnings/2026-07-18-cutover-bridge-dryrun-guard-and-workflow-step-vs-in-script-ssh.md`:
  decide per caller where SSH lives before copying a guard; a dry run still needs the bridge.
- `knowledge-base/project/learnings/2026-09-28-the-pinned-path-i-made-the-only-path-had-never-run-because-the-image-had-no-ssh.md`:
  prove the transport runs in the image each caller uses.
- `knowledge-base/project/learnings/2026-07-03-for-each-over-target-excluded-map-forces-premature-provisioning.md`: nothing in the
  per-merge `-target` set may reference a bastion resource (ADR-327 "Roles").
- `knowledge-base/project/learnings/2026-11-07-a-verified-drain-is-a-snapshot-fix-round-edits-reopen-it.md`: re-read gates on the
  post-fix tree at merge.

## Rulings this plan follows

All Ruled by CTO agent, 2026-12-07, in this session.

- **Split.** J-log, J-a, J-b, J-c as in the Overview. Squash merges make a two-commit PR one apply, so the
  no-op role step is its own PR (J-a). J-c is stacked on J-b's branch: a drain opened against main before
  the flip is an empty diff, and ADR-327 reopen criterion 3 needs the fallback ready before J-b merges.
- **J-log first.** It is the only one of the four that changes the bastion template. Merged before B's
  first real replace, one replace boots B, #13414 and the log. If it misses that replace, J-b needs a
  second replace (an owner act).
- **F1 role shape (J-a).** `variable "jump_holder"` (string, default `"web-1"`), validated as a
  `var.web_hosts` key or `"bastion"`; a `web_hosts` validation forbids a key named `bastion`; one map
  `merge({for k, h in var.web_hosts : k => h.private_ip}, {bastion = local.bastion_private_ip})` read by
  `tunnel.tf`; the bool `jump` field and its validation are removed in the same change. The map holds a
  literal, so the per-merge `-target` set references no bastion resource (ADR-327 "Roles").
- **F3 Terraform provisioners (J-a).** No `connection` block changes (33 blocks: web-1 26, web-2 7).
  The bridge opens local forwards through the holder to 10.0.1.10:22 and 10.0.1.11:22 and NAT-redirects
  each public IP to its forward; the cloudflared listener moves to a jump-only port.
- **F4 bash callers (J-a).** One ssh_config generator in the bridge action (hosts jump, web-1, web-2,
  git-data; `User root` or `soleur-jump` by holder), keeping the `WEB_HOST_SSH` contract. A sweep test
  reds on any `-W … 10.0.1.10`, `HostKeyAlias=web-1` or origin `-l root` outside the generator.
- **F5 pin (J-a).** `apps/web-platform/infra/bastion-ssh-host-key.pub`, bytes from
  `tls_private_key.bastion_host_ssh.public_key_openssh` (not sensitive; unchanged since 2026-11-19; the
  replace never `-replace`s the key, `bastion-host-replace.yml:254-258`). A `precondition` on
  `hcloud_server.bastion` asserts file == key on every replace or recovery plan, before any destroy.
- **F6 check (d) (J-a).** New dispatch-only, main-only `jump-dial-probe.yml`: no Terraform, no store
  flag; per target the D1a banner and host key, no target authentication; verdict line names the holder;
  a `via-web-2` rehearsal arm for the bastion holder before the flip.
- **F7 merge exclusion (J-b, J-c).** One `Gate: no-inflight-run <file>` per workflow in `## Operator Holds`.
- **F8 #13116 (J-a).** The refusal is a shared gate function; a sweep test requires every workflow that
  replaces `hcloud_server.bastion` or `tls_private_key.bastion_host_ssh` to call it, so #13116 reds until
  it does. A comment on #13116 says so.
- **F9 ADR (J-log and J-a).** ADR-327 addendum "2026-12-07 (#12867 jump PR)", status adopting until J-b
  merges, appended after the 2026-12-05 addendum so it does not overlap #13653's lines.
- **J-log design.** A separate timer-driven emitter (not a change to `bastion-kernel-marker.sh`) reads
  sshd's `Accepted publickey for soleur-jump` and session-close lines and the kernel's per-connection log
  of the `soleur-jump` output row, and posts `SOLEUR_BASTION_JUMP v=1 event=<start|accept|open|denied|close> …`
  lines to the bastion's own Logs source with the kernel marker's posting method (token to curl only on
  stdin via `-K -`; anchored grammar; exit 65 on any other line). The row gets a rate-limited `log prefix`.
  No heartbeat and no new monitor. The source goes from one writer to two (ADR-327 2026-12-02 sentence
  amended).
- **Plan-review arbitration (T1-T7).** Events `start`, `accept`, `failed`, `open`, `denied`, `refused`,
  `gap`; `close` dropped; every line carries `boot_id` and `ts`. `open` stays because git-data ships no
  sshd log off-host (`cloud-init-git-data.yml:652`), so the bastion's `open dst=` line is the only
  off-host record of a jump to git-data:22 (web hosts already ship sshd lines, `vector.toml:577-597`).
  `denied dst` is an enum (a jump-set member or `other`), never client text (amended, D2 below). Liveness: `start` once per
  boot plus a warn-only first run in runcmd; J-b and DR-2 hard-gate on `start` for the live boot. No
  hourly line (that is the ruled-out heartbeat); residual: a timer that stalls after `start` is not
  detected (amended, D1 below: `alive` is a pull-side coverage line, and the reader detects a stall). Posting code copied from the kernel marker with a parity test (the repo's pattern), not a
  shared library. J-c stays (RC3, #13653). The J-log ADR addendum is the two-writer amendment only. One
  POST per line. Dissent: seven event kinds is more than the simplicity review wanted.

### Amendments from the review of #13671

Ruled by CTO agent, 2026-12-07, on the design-validity pass of PR #13671 (both seats' reports; the rulings above
stand except where amended here).

- **D1, `alive` (amends "No hourly line").** `event=alive` stays: an idle-only line at most hourly, posted only
  after a complete journal read. It is a pull-side coverage line, not a monitor: no Better Stack heartbeat resource
  and no alert. Without it an idle window and a stalled timer produce the same log, and the reader cannot meet P8.
  The reader's hole limit (2 h) is held at twice the emitter's 3600 s by a test.
- **D2, the jump set leaves the emitter (amends "`denied dst` is an enum").** `open dst=<ipv4>:22` (the log row
  matches jump-set members only) and `denied src=<ip|unparsed>` with no dst, so client text cannot reach a line by
  construction. The emitter no longer parses the nft baseline (one exit-78 dependency fewer, about 1 kB raw).
- **D3, the reader places lines by `ts`.** Use, refused and gap lines by their own `ts`; a gap counts when
  `[since, ts]` overlaps the window (`since=unknown`: `ts - 2 h`); coverage needs a line other than start/gap with
  `ts >= --until` (else `tail-unproven`); a `start cursor=fresh` between `--since` and that line breaks coverage; no
  upper fetch bound; the 2 h hole check stays as a backstop. `--until` defaults to the newest tail-proof line.
- **D4, cursor lookup failure.** A lookup that fails or times out with nothing returned exits 75 and keeps the
  cursor; `gap` only when the lookup succeeds and returns a different cursor or none. A real gap still clears the
  cursor and reads from the journal head.
- **D5, bastion-compromise trigger.** Under it, the log proves nothing after the earliest possible compromise time:
  INCONCLUSIVE, with lines posted before that time still standing. Legal reading stays with the CLO.
- **D6, the optional Logs row.** ADR-327 addendum bullet: the single optional Logs egress row now carries J-log too;
  a skipped lookup delays J-log without losing it (cursor held, exit 75) and the reader reads the delay as
  not-flowing. J-log's dependency on `bastion-kernel-marker.env` is named.
- **D7, journald rate limiting.** journald's `Suppressed N messages from <ssh.service|session-N.scope>` notice
  (`MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e`, `SD_MESSAGE_JOURNAL_DROPPED`; the first cut used `fe6faa94…`,
  which is the OOM-killer message) and the `Missed N kernel messages` notice (`e9bf28e6e834481bb6f48f548ad13606`)
  are selected and posted as `gap since=unknown`. Which `_TRANSPORT` journald stamps on them is unverified;
  measured on the J-log boot rehearsal.

### Amendments from the second review round of #13671

- **Exit codes and verdict line.** The reader always prints `SOLEUR_JUMP_LOG_VERDICT`. Exit 0 no-jump-use
  (covered), 4 jump-use (covered), 2 any uncovered window (jump-use with a reason other than `none` included),
  3 no verdict (`reason=query-failed|row-cap|grammar|decode`).
- **Stale default.** With `--until` omitted, a newest tail proof more than 2 h old reads `reason=stale`. With
  `--until`, the fetch is bounded at `--until` plus one day.
- **Every `start` in the window breaks coverage.** `cursor=resumed` is an in-place reboot, whose unsynced
  journal tail may be lost (`reason=start`).
- **Exact copies count once.** A line re-posted after an interruption between its 2xx and the cursor write is
  the same event.
- **Grammar per event.** The reader admits each event's own fields only (the emitter's `GRAMMAR_*` lines; a
  suite test holds the two event lists equal), and refuses a message with a newline.
- **sshd by `_EXE`.** After login, logind moves sshd into `session-N.scope`, so `_SYSTEMD_UNIT=ssh.service`
  misses the `denied` line. The read selects `_EXE=/usr/sbin/sshd _EXE=/usr/lib/openssh/sshd-session`, a
  trusted field no sender can set.
- **SIGPIPE.** Services start with SIGPIPE ignored, so a journalctl cut by the byte cap exited 0 and the cut
  read could read as complete. Both journalctl calls run under `env --default-signal=PIPE`.
- **`alive` is stamped before the read**, so it never claims an entry journalled during the walk.
- **`dst` is a lower bound.** The nft log row's 30/min bucket is shared across destinations, so in a flood the
  `open` lines undercount; the runbook says so.

## Measurement

**J-log: no re-read of its own.** Its bytes reach the bastion only at a replace, so the gate that binds
it is the replace's: B's first real `bastion-host-replace` under ADR-327 as on main (14 days and 50
executions, not before 2026-12-16T01:41:49Z), or #13653's "Replace" bullet if it merges. Before J-log is
ready, the `bastion-boot-rehearsal` job boots J-log's own render (the 387-execution read ran on the
template before J-log).

**J-a: no re-read.** Ruled: it moves no caller and creates no dependency on the bastion. Dissent
recorded: a reviewer reading #13653's "a change to what CI dials is a caller move" as covering J-a
holds J-a to J-b's conditions.

**J-b and J-c: the re-read under whatever rule is on main at that merge.** Window from
2026-12-02T01:41:49Z, verdict lines, jobs deduplicated on `(run_id, started_at)`, FAIL or SKIP = gate-red,
query as in B's archived plan `## Measurement`.

| Rule | Conditions at J-b's merge |
| --- | --- |
| ADR-327 as on main today | at least 14 days and 50 executions (not before 2026-12-16T01:41:49Z), under 10% gate-red, no episode over 4 h |
| If #13653 merges | at least 50 executions, under 10% gate-red, no episode over 4 h and none open, executions on 7 distinct UTC days covering all seven weekdays, an archive-outage episode that cleared within 4 h; J-c open and green |

Last read (#13653's ruling, 2026-12-07 ~08Z): 387 executions, 8 gate-red (2.1%), longest episode 3 h 23 min.
Reopen criteria 1-4 (ADR-327 2026-12-01) are read again at J-b's merge.

## Review-input lines (#12867 comment 7314752658)

Every line is TAKEN, REFUSED or N/A by name. All rulings: Ruled by CTO agent, 2026-12-07.

| Label | Line (short) | PR | Disposition | Ruling |
| --- | --- | --- | --- | --- |
| J-1 | the no-op role commit, then the flip | J-a, J-b | TAKE-adapted | separate PRs, since squash makes two commits one apply |
| J-2 | every bridge caller reaches web-1:22, web-2:22, git-data:22 via the holder, both holders rehearsed | J-a | TAKE | all five bridge workflows (with `vector_redeliver`) go through the generator; web-1 rehearsed by J-a's push-apply and the probe; bastion rehearsed through runner → ssh.(web-1) → web-2 → bastion (web-2 is the only source the bastion admits) |
| J-3 | every hop pinned, no TOFU | J-a | TAKE | own HostKeyAlias and HostKeyAlgorithms per hop (web-1 ECDSA P-256, bastion ED25519); git-data from `GIT_DATA_SSH_HOST_KEY` at dial time; bastion from `bastion-ssh-host-key.pub` |
| J-4 | web-1 keeps sshd, CI key, host key, private address, git-data access | J-a..J-c | TAKE | a test asserts no diff to web-1's `01-hardening.conf` or `root_authorized_keys` |
| J-5 | amend ADR-220 D1a and D4 | J-b | TAKE | the hop goes through the holder (git-data sees 10.0.1.70); exempt 10.0.1.10 and 10.0.1.70 at OpenSSH 9.8, not set now |
| J-6 | amend ADR-114 I2's 2026-09-29 reading | J-b | TAKE | "terminates on web-1 alone" becomes "terminates on the jump holder" |
| J-7 | merge exclusion against in-flight runs | J-b, J-c | TAKE | ten workflow files plus the probe (F7 list in `## Operator Holds`) |
| RUN-NOTE | a run can start between merge and apply | J-b, J-c | TAKE-adapted | a run across the apply fails closed on a pin mismatch; after the apply, the runs of the listed files created between the merge and the tunnel write are listed, and a failed one is re-run by its owner, not a reason to reverse |
| J-8 | `verify-tunnel-ingress-origin.sh` expects `ssh.` at the holder | J-a | TAKE | reads the address the map resolves for `jump_holder` |
| DR-1 | replace arm and #13116's route refuse while the bastion holds the jump | J-a | TAKE | shared function in `bastion-host-replace-gate.sh`; refuses if the committed value or the live ingress names the bastion, or the live ingress is unreadable; recovery exempt |
| DR-2 | a move back to the bastion needs ready boot-verify and `paused=false status=up` | J-b | TAKE | read at J-b's merge and any later move: boot-verify ready with no replace since, monitor up |
| EP-J | ledger rows and C4 edges | J-log, J-a, J-b | TAKE-adapted | each in the PR that makes the text false: J-log the bastion→Better Stack edge and the log row; J-a transport wording; J-b `:582/:592/:602`, `:863/:893/:1030`, bastion `:475-477`, `:1130-1133`; J-c reverses J-b |
| UF-a | `soleur-git-data-prd` and `soleur-git-data-host-prd` up | J-b | TAKE | before, during, after |
| UF-b | per-host save check | J-b | TAKE-adapted | a host at live LB weight 0 (web-2 today), or every host when the store flag is off, is N/A for (b) and covered by (c) alone |
| UF-c | zero git-data replication fault rows, with the control read | J-b | TAKE | before, during, after |
| UF-d | one post-flip CI jump dial, read-only, flag-independent, names the holder | J-a builds, J-b uses | TAKE | `jump-dial-probe.yml`, dispatched by the owner |
| R | the push-apply SSH stage | J-a | TAKE | moves onto the generator; at J-b's merge it is the "during" read, red means reverse; the bridge retries until the ingress answers with the holder's pin, bounded |
| B-pre-1 | main's deploy and push-apply green with the SSH stage | J-log, J-a, J-b, J-c | TAKE | read at each merge |
| B-pre-4a | #13154 → #13116's PR → #13117 | J-b | TAKE-adapted | does not block J-a; at J-b's merge #13116 is unmerged or calls the DR-1 function |
| B-pre-4c | `paused=false status=up` at each dialer merge | J-a, J-b | TAKE | read at merge |
| AB-1 | root egress is Cloudflare-wide: an assumption, not a permission | J-log | TAKE | J-log adds no egress row; the emitter posts only through the existing root→Logs-ingest row |
| AB-2 | user_data against the 32,768 B cap, headroom in the PR body | J-log | TAKE | J-log re-measures stored bytes (last: 26,132 B with B) |
| RR | the rehearsal re-read | J-b, J-c | TAKE | `## Measurement` |
| RC3 | the fallback exists before the merge | J-b | TAKE | J-c open and green, stacked on J-b |
| BR | #13598 breach-runbook trigger | J-log | TAKE | with the log it reads |
| OWN | owner-only acts | all | TAKE | `## Operator Holds` |
| Host-key pin | B lands the on-host proof before the jump PR pins the key | J-a, J-b | TAKE | the file lands in J-a now; before J-a is ready, `ssh-keygen -lf` of the file equals `bastion_ssh_host_key_fingerprint`; before J-b is ready, B's replace boot-verify shows the `ssh_hostkey`/`ssh_listen` stages and the web-2-chain rehearsal checks the served key against the file |
| C2 | CI key rotation while the bastion holds the jump | J-a | TAKE | fail-closed guard: drain → rotate → replace → flip back |
| C4-#12880 | if the git-data allowlist lands before J-b it must hold 10.0.1.70 | J-b | TAKE | read at J-b's merge |
| C6 | a bastion `ssh.service` restart kills `soleur-jump` sessions | J-a | TAKE | generator sets keepalives; callers retry a dropped forward |

## Hypotheses

The plan matches the network-outage trigger (`SSH`). J-log changes no network path; these are the three
facts its egress and log rows depend on (Ruled by CTO agent, 2026-12-07, T7), L3 first.

1. **L3 egress.** The emitter is a second user of the existing root-only `soleur_egress_logs` row
   (`bastion-egress.sh:45,115`); it adds no destination. [verified by reading; asserted by
   `bastion-lint.py egress` after the two-consumer edit]
2. **L3 nft.** The new row only logs (no verdict) and sits before the unchanged jump accept row; the
   output policy stays `drop`. [verified at build by `nft -c -f` on the render and the rehearsal boot]
3. **L7 ingest.** The Logs lookup is `optional`; an empty set is the realistic failure. Then no POST
   returns 2xx, the cursor holds, lines queue until the journal rotates, and the rotation shows as a
   `gap` line. [UNKNOWN until a replace boots J-log; the rehearsal stubs the ingest]

J-b's own layers (bastion firewall, private route, sshd) are UNKNOWN until B's replace: rehearsal
47690233354 was plan-only.

## Technical Approach (J-log)

### Event lines

Every line: `SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=<hex32> ts=<uint µs> event=<kind> …`, one
anchored grammar per kind, token classes that admit no `"`, `\` or control character.

| Event | Journal source | Extra fields |
| --- | --- | --- |
| start | first run per `_BOOT_ID` (recorded in the state dir after its 2xx) | `cursor=<fresh\|resumed>` |
| accept | sshd (`_EXE`, second review round): `Accepted publickey for soleur-jump from <ip> port <n> ssh2: ED25519 SHA256:<fp>` | `src=<ipv4> key_fp=SHA256:<b64> pid=<uint>` |
| failed | sshd: `Failed publickey for …`, `Invalid user … from …`, `Connection closed by … [preauth]` | `reason=<publickey\|invalid_user\|preauth> src=<ipv4\|unparsed>` |
| open | kernel (`_TRANSPORT=kernel`), prefix `soleur-jump-open ` on the new log-only row (it matches jump-set members only) | `dst=<ipv4>:22` (amended, review D2) |
| denied | sshd's refusal of a forward outside PermitOpen | `src=<ipv4\|unparsed>`, no dst (amended, review D2) |
| refused | a selected jump line the grammar cannot admit; its text never leaves the host | `unit=<ssh\|kernel>` |
| gap | the stored cursor no longer exists in the journal (rotated away), or journald's `Suppressed N messages from …` / `Missed N kernel messages` notice (review D7) | `since=<ts of the stored cursor\|unknown>` |
| alive | no post for an hour, after a complete read (review D1) | none |

Every sshd string is captured from a real `ubuntu:24.04` openssh-server (accept, each failure, the
forward refusal), kept as shape fixtures with synthesized values; the advisor's recollection that a
PermitOpen refusal reads `Received request from … but the request was denied` is checked there.
Non-jump lines from the two sources are skipped and the cursor advances past them.

### Emitter (`bastion-jump-log.sh`)

- Root, `bastion-jump-log.timer` (`OnBootSec=1min`, `OnUnitActiveSec=60`, `AccuracySec=10s`).
- Read: `journalctl _EXE=<sshd> + _TRANSPORT=kernel + MESSAGE_ID=<journald suppressed|kernel missed> --after-cursor="$(cat cursor)" -o export`
  (no `-n`), the loop stopping at 50 posted lines or 30 s elapsed. The script writes each delivered
  entry's `__CURSOR` with tmp+`mv` after its 2xx; a non-2xx stops the run (exit 75) with the cursor at the
  last delivered line. A missing stored cursor posts `gap` once and restarts from the journal head; a cursor
  lookup that fails or times out with nothing returned exits 75 and keeps the cursor (review D4).
- Post: the kernel marker's block copied verbatim (one `{"message":…}` POST per line, `curl --disable
  --noproxy '*' --proto =https --tlsv1.2 -sS --max-time 20 -K -`, token on stdin), held equal by a parity
  test. Credential: the kernel marker's env file (no new secret). Refusals: xtrace 78, bad token or URL
  78, usage 64; a refused selected line posts `refused` and advances, and the run exits 65.
- Unit: the kernel marker's hardening plus `StateDirectory=bastion-jump-log` (cursor and last boot id),
  `TimeoutStartSec=55`, `SyslogIdentifier=bastion-jump-log`. Root reads the journal as file owner; no
  capability is added.
- Test seam `BJL_TEST=1` only: `BJL_STUB_BIN_DIR` (stub `journalctl` and `curl` on PATH),
  `BJL_ENV_FILE`, `BJL_STATE_DIR`; inert otherwise.

### Template, Terraform, lint, rehearsal

- `bastion-cloud-init.yml`: write_files for the script (raw `file()` text), service and timer; a new
  log-only row before the jump accept row, `add rule inet soleur_bastion output meta skuid soleur-jump ip
  daddr { ${bastion_jump_set} } tcp dport 22 ct state new limit rate 30/minute burst 10 packets log prefix
  "soleur-jump-open " level info`; the accept row byte-identical; runcmd stage `jump_log_timer` (fatal on
  enable failure, after `kernel_marker_timer`, before `ssh_listen`) and a warn-only first run
  (`jump_log_first_post` breadcrumb).
- `bastion.tf`: the script in the templatefile inputs and the raw-script precondition map.
- `lib/bastion-lint.py`: the one log row pinned exactly, any other non-accept `log` row refused;
  `STAGE_ORDER` gains the stage; the `egresswhy` exemption beside the kernel marker's; the Logs row's
  consumer set is the two services.
- `bastion-runcmd-rehearsal.test.sh`: `kmpost` split by writer prefix (one grammar per writer), at least
  one `event=start` post required, render map, `scripts_raw`, the B1 sha256 fact, the units count 5 → 7.
- Reader: `scripts/bastion-jump-log-read.sh --since <ts> [--until <ts>]` over `BS_BASTION_TABLE`/`_S3`
  (`scripts/lib/betterstack-sources.sh:68-69`), selecting
  `startsWith(JSONExtractString(raw,'message'),'SOLEUR_BASTION_JUMP v=1 role=bastion ')` and printing
  the three-outcome verdict. The breach runbook, the post-replace check and J-a's probe call it.

## Implementation Phases

### J-log (this branch, this session)

1. Measure first: capture the sshd strings from an `ubuntu:24.04` openssh-server container; run the
   journalctl read and cursor shape on the same image; `nft -c -f` the planned rows. Record in
   `knowledge-base/project/specs/feat-feat-12867-jump-pr/jlog-evidence.md`.
2. RED: `bastion-jump-log.test.sh` (grammar per event, cursor only after 2xx, `refused` advances, `gap`,
   429/stall/reset, time cap, seam inert, parity with the kernel marker's post block),
   `bastion.test.sh` rows (allowlist, exact chain with both rows, stage, BUDGET), lint rows,
   rehearsal facts.
3. GREEN: script, units, template, Terraform input, lint, reader.
4. Census suites (learning 2026-12-03): `run-registered-suites.sh` in full, detached, exit-code file read.
5. Docs: ADR-327 two-writer amendment (`:389`, `:477-479`), breach runbook trigger and three-outcome
   verdict (#13598), the existing bastion Logs ledger row and C4 edge text, `betterstack-log-query.md:755`,
   `host-state.sh` comment and its test fixture.
6. Draft PR. First body line: "Merging fires apply-web-platform-infra.yml (push-apply; the bastion is
   outside `-target` and its user_data is ignored, so the host is unchanged) and web-platform-release.yml.
   No bastion mutation." Evidence lives in `jlog-evidence.md`.

### J-a (next, own branch and plan revision)

Role map (F1), generator and NAT forwards (F3, F4), pin file and precondition (F5), verifier (J-8), DR-1
function and sweep (F8), CI-key rotation guard (C2), `jump-dial-probe.yml` (F6), ledger and C4 transport
wording, ADR-220/ADR-114 drafts marked to take effect with J-b, tests. Its own `## Files to Edit` is
written on its branch.

### J-b and J-c (after J-a merges)

J-b: one line, ADR-220 D1a/D4 and ADR-114 I2 text, ledger and C4 rows. J-c: the reverse, stacked on J-b.

## Files to Create (J-log)

- `apps/web-platform/infra/bastion-jump-log.sh`
- `apps/web-platform/infra/bastion-jump-log.test.sh`
- `scripts/bastion-jump-log-read.sh`
- `knowledge-base/project/specs/feat-feat-12867-jump-pr/jlog-evidence.md`

## Files to Edit (J-log)

- `apps/web-platform/infra/bastion-cloud-init.yml` (write_files, log row, runcmd stages)
- `apps/web-platform/infra/bastion.tf` (templatefile input, raw-script precondition map)
- `apps/web-platform/infra/bastion.test.sh` (allowlist, exact chain, stage, BUDGET)
- `apps/web-platform/infra/lib/bastion-lint.py` (log row pin, STAGE_ORDER, egresswhy, Logs consumers)
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` (kmpost per writer, render map, scripts_raw, B1 sha, units count)
- `apps/web-platform/infra/bastion-egress.sh` (Logs row comment names both consumers)
- `plugins/soleur/test/terraform-target-parity.test.ts` (the new file)
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh` and its test (a jump row in the bastion source is ignored)
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md`
- `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`
- `scripts/encryption-posture-ledger.json` (existing bastion Logs row text)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (existing bastion → Better Stack edge text)

## Open Code-Review Overlap

None (checked 2026-12-07 against open `code-review` issues for every J-log file in `## Files to Edit`).

## User-Brand Impact

**If this lands broken, the user experiences:** J-log: nothing directly; a broken emitter means a
bastion jump login leaves no off-host record, so a breach investigation (#13598) cannot rule the jump
path in or out. A broken template means B's replace boots not-ready and the callers stay on web-1 (the
plan's revert hold). J-a..J-c: CI deploys and operator tooling cannot reach web-1, web-2 or git-data
until the drain.

**If this leaks, the user's data is exposed via:** the jump path reaches git-data:22, the store holding
every user's repositories. The log is the detection control for that path; it carries private addresses
and key fingerprints, no user data.

**Brand-survival threshold:** single-user incident.

CPO sign-off: carried from #12867's B plan (same threshold, same path); `user-impact-reviewer` runs at
review.

## Observability

```yaml
liveness_signal:
  what: SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=<live boot> event=start in Better Stack source 2868384
  cadence: once per boot; accept/failed/open/denied per jump use
  alert_target: none new (CTO ruling: no heartbeat, no monitor); J-b and DR-2 gate on it; the breach runbook reads it
  configured_in: apps/web-platform/infra/bastion-cloud-init.yml (bastion-jump-log.timer, jump_log_first_post)
error_reporting:
  destination: off-host lines event=refused and event=gap; the unit's journal stays on-host only
  fail_loud: exit 65/75/78 fail the unit; 75 holds the cursor so lines are retried, not dropped
failure_modes:
  - mode: ingest unreachable or the optional Logs lookup empty
    detection: the reader's not-flowing (tail-unproven or hole) for any window past the last delivered line; event=gap after recovery if the journal rotated
    alert_route: J-b's merge gate and the post-replace read recorded on #12867
  - mode: a jump line the grammar refuses
    detection: event=refused line via scripts/bastion-jump-log-read.sh
    alert_route: the breach runbook's "undetermined" outcome
  - mode: timer not enabled
    detection: runcmd stage jump_log_timer fails boot-verify (not ready)
    alert_route: the replace run's boot-verify verdict
  - mode: timer stalls after start
    detection: no alive line for over an hour, so the reader returns not-flowing (hole or tail-unproven); pull-side only (D1)
    alert_route: none pushed; the breach runbook's INCONCLUSIVE outcome
logs:
  where: Better Stack Logs source soleur-bastion-logs-prd (2868384)
  retention: 90 days
discoverability_test:
  command: bash apps/web-platform/infra/bastion-jump-log.test.sh
  expected_output: "PASS"
```

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/bastion.tf` and `bastion-cloud-init.yml` only; no provider or variable change; no
new secret (the kernel marker's env file is reused).

### Apply path

(b) replace: the template reaches the host only at a bastion replace, B's first real replace if J-log
merges before it, with a `plan_only` replace dispatch after J-log's merge and before the real one (owner
go). Merging fires apply-web-platform-infra.yml (push-apply; the bastion is outside `-target` and its
user_data is ignored, so it is unchanged) and web-platform-release.yml. Downtime: none for callers
(nothing dials the bastion until J-b).

### Host fan-out

None: the bastion is not in `var.web_hosts` and has no `terraform_data` SSH provisioner.

### Distinctness / drift safeguards

`ignore_changes = [user_data]` on the bastion means a merge does not change the running host; the
user_data size precondition fails the plan before any destroy.

### Vendor-tier reality check

The Logs source is on the existing plan; a few lines per jump session and one per boot.

## Encryption Posture

```yaml
at_rest:
  - store: Better Stack Logs source soleur-bastion-logs-prd (existing)
    mechanism: vendor-managed storage, unchanged by this PR
    evidence: scripts/encryption-posture-ledger.json existing bastion Logs row
    defends_against: nothing new; the lines hold private addresses and key fingerprints only
    does_not_defend: a vendor-side reader sees which hosts the jump reached and when
    disclosed_as: ledger row text
    live_verification: a Better Stack query for SOLEUR_BASTION_JUMP after the replace
in_transit:
  - connection: bastion emitter -> Better Stack ingest (https)
    tls: TLS 1.2+ (curl --proto =https --tlsv1.2)
    cert_verification: on
    does_not_defend: a compromised bastion root can forge or suppress lines
    disclosed_as: ledger row and the breach runbook trigger's caveat
```

## Task Design

Detection fires for J-log: it creates a host timer (`bastion-jump-log.timer`).

```yaml
tasks:
  - task: bastion-jump-log
    trigger: systemd timer, OnBootSec=1min then every 60 s
    services: reads the bastion journal (sshd and kernel lines); writes Better Stack source 2868384
    next: nothing
    human_reentry: a bastion replace (owner's typed go) or removing the unit in a template PR; reading is the breach runbook
    dedupe: the journald cursor file advances only past delivered lines, so a line is posted once per delivery
    source_dedupe: not a ticket source
```

J-a's `jump-dial-probe.yml` carries its own `## Task Design` item in J-a's plan revision.

## Guard Contract

### Guard 1 — the emitter's line grammar (`bastion-jump-log.sh`)

**Property.** No line reaches the ingest unless it matches one of the anchored `SOLEUR_BASTION_JUMP v=1`
grammars; a selected line that matches none is replaced by `event=refused`; the stored cursor never
passes an undelivered line.

**Assembly.** The single print-and-post function in `bastion-jump-log.sh` (every mapper returns into it)
and the single cursor-write function. The test greps that `curl` and the cursor `mv` each occur once.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | widen a token class to admit `"` | the `"`-injection fixture is posted |
| 2 | a second `curl` call outside the function | the single-call grep |
| 3 | write the cursor before the POST answers | the 503 fixture shows the cursor moved |
| 4 | a compliant first line, then an inadmissible second line in one run | the second posts `refused`, not its text, and the cursor passes it |
| 5 | the dispatch: the accept mapper returns nothing | the "0 lines mapped from N fixtures" check |
| 6 | reorder: write the cursor once at the end of the run instead of per line | a 503 on line 3 of 5 shows lines 1-2 re-posted next run |

**Harness rows.** Remove the stub curl from PATH: the suite must fail, not pass with zero posts. A
must-PASS fixture: an `accept` from a different private source and key.

**Anchor.** The parity test holds the post block equal to `bastion-kernel-marker.sh`'s; a diff that edits
both moves the kernel marker's own suite too.

### Guard 2 — the template rows (`bastion.test.sh`)

**Property.** The rendered user_data carries exactly the declared jump-log write_files, one log-only row
followed by the byte-identical jump accept row, and the runcmd stage, within the stored-bytes cap.

**Assembly.** `render()` and `render_stored()` in `bastion.test.sh` and `lib/bastion-lint.py egress`
over bastion.tf's templatefile inputs.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | merge the log statement into the accept row | exact-chain compare and the lint's jump-row pin |
| 2 | add a second log row (any match) | the lint's non-accept `log` refusal |
| 3 | move the log row after the accept row | exact-chain compare (order) |
| 4 | add the unit file twice | write_files allowlist count |
| 5 | remove the runcmd enable | stage row and `STAGE_ORDER` |

**Harness rows.** With terraform absent the suite prints `[skip]`, which CI treats as not run (existing).

## Architecture Decision (ADR/C4)

### ADR

J-log: ADR-327 two-writer amendment only (Ruled by CTO agent, T5): the 2026-12-02 "one writer" sentence
(`:389`) and the "not logged off the host" sentence (`:477-479`); the line prefix now names the writer;
both writers share the root Logs row, its `optional` skip and the token, so they fail together. The
four-PR split stays in this plan and J-a's addendum. ADR-220 and ADR-114 amendments land with J-b.

### C4 views

Container view, `model.c4`: the existing bastion → Better Stack Logs edge text gains "and jump login
events"; no new element (Better Stack and the bastion are modeled, `:475-477`, `:1130-1133`). Checked:
actors (none new), systems (Better Stack, existing), containers (bastion, existing). `c4-count-parity`
re-run.

### Sequencing

J-b's ADR text describes the target; it takes effect at J-b's merge.

## Domain Review

**Domains relevant:** engineering, legal

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings above (this session).

### Legal

**Status:** carried forward (no new CLO spawn: the CLO answer #13598 cites is the source)
**Assessment:** #13598 asks when the GDPR Art. 33 72-hour clock starts for a jump-path or CI-key
compromise; the runbook text follows the CLO answer cited on #13598 (on #13428's branch,
`c4-clo-answer.md`), read during J-log's Phase 4. No new processing of personal data.

## Operator Holds

- Hold: J-log merges only after main's latest push-apply and web-platform deploy are green with the SSH stage
- Hold: no bastion create, replace or recovery run and no infra apply is queued, waiting or in progress when J-log merges
  Gate: no-inflight-run apply-web-platform-infra.yml
- Hold: Operator-authorizes: the merge of J-log (one typed go naming `gh pr merge <J-log PR> --squash`)
- Hold: J-log is ready only after the bastion-boot-rehearsal job boots J-log's own render with stage jump_log_timer passing
- Hold: Operator-authorizes: after J-log merges, a `plan_only` bastion replace from the new main before the real one (one typed go naming that exact command)
- Hold: Operator-authorizes: the real bastion replace that boots J-log, ideally B's first real replace (#13532), as the command in #12867's handoff (one typed go naming that exact command)
- Hold: Operator-authorizes: the merges of J-a, J-b and J-c, each its own typed go; J-b's with every Gate in J-b's plan revision (F7's eleven `no-inflight-run` gates, DR-2, RC3, RR)

## Class R Checks

- Unverified: the stored user_data bytes after J-log - measured in Phase 1-2.
- Unverified: OpenSSH 9.6's exact accept, failure and forward-refusal strings - captured from an ubuntu:24.04 container in Phase 1.
- Unverified: the Logs quota against per-run volume - printed by the rehearsal.
- Unverified: `bastion-jump-log-read.sh` against the live source - run once read-only in Phase 3 (expect 0 jump rows).
- Unverified: the git-data store flag state (UF-b) - read before J-b.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
| --- | --- | --- | --- |
| 1 | "start on the PRs pending the bastion replace" [brief] | J-log, J-a | mapped |
| 2 | "Then continue #12867 with the next dialer PR (the jump PR, then the connector PR), each with its own plan, CTO ruling on every input line" [brief] | `## Review-input lines`, the split | mapped |
| 3 | "plan + code + tests + DRAFT PR only" [session scope] | Implementation Phases J-log 1-5 | mapped |
| 4 | "the connector PR" [brief] | — | descoped — justification: after the jump PR by ADR-327 order; its plan depends on J-b's fallback |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
| --- | --- | --- |
| J-log emitter, units, template | asks 1-2 | asked (CTO ruling C1: the jump PR owes the log) |
| #13598 runbook trigger | "the jump PR ships the log, with its runbook trigger, #13598" (ADR-327) | asked |
| ADR-327 addendum | — | inferred — justification: wg-architecture-decision-is-a-plan-deliverable |
| ledger and C4 rows | asks 1-2 via "Every PR updates in its own diff" (obligations) | asked |

### Split Assessment

- Subsystems touched (J-log): 4 — apps/web-platform, plugins/soleur, scripts, knowledge-base
- Planned files: 17 | Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The fourth root is two coupled census edits (`terraform-target-parity`,
  `host-state.sh`) that must move with the new file; the series is already split four ways.

## Acceptance Criteria

### J-log draft (this session)

- [ ] `bash apps/web-platform/infra/bastion-jump-log.test.sh` prints PASS; each Guard 1 row seen red once (in `jlog-evidence.md`).
- [ ] `bastion.test.sh` passes with the new rows; BUDGET's stored bytes under 32,768 B, headroom in `jlog-evidence.md`.
- [ ] `python3 apps/web-platform/infra/lib/bastion-lint.py egress` passes on the render; each Guard 2 row seen red once.
- [ ] `run-registered-suites.sh` exit 0, run detached, exit-code file read.
- [ ] ADR-327 amendment, breach runbook (three outcomes), ledger and C4 text, `betterstack-log-query.md`, `host-state.sh` in the diff; C4 tests and `c4-count-parity` pass.
- [ ] Draft PR open, `Ref #12867`, `Ref #13598`, not ready, no auto-merge.

### Before J-log is ready

- [ ] The bastion-boot-rehearsal job boots J-log's render: stage `jump_log_timer` passes and the stub ingest receives one `event=start`.
- [ ] B-pre-1 read green.

### After the replace that boots J-log (owner-gated)

- [ ] `bash scripts/bastion-jump-log-read.sh --since <the replace run's start>` prints a `WARN … event=start cursor=fresh`
  line (the new host's first run, before ready); about an hour later, the read from that line's time plus one second
  returns `outcome=no-jump-use reason=none` (an `alive` line proves the tail). No off-host source carries the live
  boot id, so the check is the start line's time, not its `boot_id`.

## Test Scenarios

- An `accept` fixture maps to one line and is posted once; a second run posts nothing.
- A 503 on line 3 of 5: lines 1-2 delivered, cursor after line 2, the next run starts at line 3.
- A 429 with `Retry-After`, a stalled server and a reset connection each exit 75 inside the time cap.
- A line with `"` in a selected sshd message posts `event=refused unit=ssh` and advances.
- A stored cursor absent from the journal posts one `event=gap`.
- A new `_BOOT_ID` posts `event=start cursor=resumed`; a missing state dir posts `cursor=fresh`.
- With `BJL_TEST` unset, the seam variables are ignored.
- The rendered nft chain equals the expected text exactly, log row before the accept row.

