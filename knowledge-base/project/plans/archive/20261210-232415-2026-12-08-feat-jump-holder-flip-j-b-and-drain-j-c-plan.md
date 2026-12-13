---
title: "J-b and J-c: flip the ssh jump holder to the bastion, with a stacked drain back to web-1"
date: 2026-12-08
slug: feat-jump-holder-flip-j-b-and-drain-j-c
branch: feat-12867-jump-b-flip
issue: 12867
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# J-b and J-c: flip the ssh jump holder to the bastion, with a stacked drain back to web-1

Ref #12867 (never Closes; #12867 stays open until the connector and registry PR lands). Ref #9421.

## Overview

These are the last PRs in the jump move of the web-1 retirement (#12867, epic #9421, ADR-327). They move the CI SSH
jump from web-1 to the dedicated bastion, and they keep a one-merge way back.

- **J-a** (PR #13684, merged 2026-12-09 as `5071817a34`) built the parts these PRs rely on, with the holder value
  still `"web-1"`: `local.jump_holder` in `tunnel.tf`, the generator's `--holder bastion` mode, the bastion host-key pin, the
  DR-1/R10/C2 gates and `jump-dial-probe.yml`.
- **J-log** (#13671, merged as 350ec081bb) is booted on bastion 179612616.

There are three PRs plus J-b1's revert (Ruled by CTO agent, 2026-12-08, Q1, re-affirmed at plan review as R1/R2):

| PR | What | Does its merge alone change production? | Fallback |
| --- | --- | --- | --- |
| **J-b1** (this branch) | The probe's `via-web-2` rehearsal arm, J-a's `--holder bastion` config with only the `jump` block routed through web-1 then web-2, its own `SOLEUR_JUMP_REHEARSAL` verdict line, and the read-only `jump-flip-preflight.sh` | No. Its merge runs the push-apply and the web-platform release (it edits `apps/web-platform/infra/scripts/jump-dial-probe.*`), but the bridge's config is byte-identical; only the probe writes a second config with `--rehearsal-via web-2`. A post-merge read proves it. | Its own revert PR, green before the arm is dispatched |
| **J-b2** | The flip: `tunnel.tf` `jump_holder = "bastion"`, one tftest run, the holder row and `KEY_CEIL`, the Guard 2 assertions, the R11 freeze row, and the ADR/ledger/C4/runbook wording against `local.jump_holder` | Yes: the push-apply rewrites the tunnel's `ssh.` ingress to `ssh://10.0.1.70:22` | J-c |
| **J-c** | The drain: `jump_holder = "web-1"`, the tftest run, holder row and `KEY_CEIL` back, one ADR-327 sentence. Stacked on J-b2, open and green before J-b2 merges, kept current while J-b2 is live | Yes: `ssh.` back to `ssh://10.0.1.10:22` | Not applicable |

The docs are worded against `local.jump_holder` and name both admissible values, so J-c edits no ADR body, ledger or C4
file (CTO R3). That keeps J-c small enough to stay current with `gh pr update-branch`.

**What this session writes (CTO Q5).** This revision fixes the shape, the gates, the measurement and the ADR text.
J-a's code is still being edited, so every item that depends on it is marked **[at J-a merge]**: probe inputs,
generator internals, gate-library names, tftest run names, verdict reason words and the F7 file set. Phase 0 resolves
them from J-a's merged commit in a dated update before any J-b1 code is written. Done: `## Plan update 2026-12-10`.

## Plan update 2026-12-10 (Phase 0: J-a merged)

J-a (#13684) merged 2026-12-09 as `5071817a34`. Its post-merge apply (run 48424642320) succeeded, and the probe (run
48425384220) printed `SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3`. The measurements, with the
commands that produced them, are in `knowledge-base/project/specs/archive/20261210-232415-feat-12867-jump-b-flip/phase0-evidence.md`. J-a's
shape moved four premises; the CTO agent ruled on them (Ruled by CTO agent, 2026-12-10). This section overrides any
older text below that disagrees with it; the sections J-b1 executes were edited to match.

- **U1, the holder is a local (Q1).** No `variable "jump_holder"` exists; the holder is `tunnel.tf`'s
  `  jump_holder            = "web-1"` in a `locals` block, read by `scripts/lib/jump-holder.sh`
  `jump_holder_committed`. J-b2 changes that one line to `"bastion"`; J-c puts it back. Docs say `local.jump_holder`.
  In `tests/jump-holder-role.tftest.hcl` J-b2 turns `default_holder_is_web_1` into `holder_is_bastion` (holder
  `bastion`, `local.jump_holder_private_ip == local.bastion_private_ip`, ingress `ssh://${local.bastion_private_ip}:22`,
  role map unchanged); J-c restores it. Both also flip `web-hosts-generic.test.sh`'s holder row and lower or restore
  its `KEY_CEIL` by the measured count of `"web-1"` literals removed (expected 2). The `reject_an_override_*` runs
  cannot exist against a local. The IaC line "R12 refuses `TF_VAR_jump_holder` overrides" is moot (J-a's D2 closed
  that channel); the architecture-review R12 (J-c needs the whole root to apply) and its follow-up issue stand.
  J-b2 no longer edits `variables.tf`, so it no longer wakes `registry-host-replace-dispatch.yml`.
- **U2, the rehearsal is a generator flag, not a bridge input (Q2).** `write-ssh-config.sh` gains
  `--rehearsal-via web-2`, accepted only with `--holder bastion`. Only `jump-dial-probe.yml` passes it, in a step after
  the bridge, writing a second file `$BRIDGE_SSH_CONFIG.rehearsal`; `teardown.sh` removes its `.known_hosts` and
  `.dial.log` siblings. `action.yml` and the bridge's up-check are unchanged; without the flag the output is
  byte-identical to the golden. Block order: `Host jump bastion 10.0.1.70` (HostName 10.0.1.70, Port 22, User
  `soleur-jump`, HostKeyAlias `bastion`, ed25519 only, strict, `ProxyJump via-web-2`); `Host via-entry` (today's web-1
  jump block: 127.0.0.1:2222, web-1's user, alias and pin); `Host via-web-2` (HostName 10.0.1.11, root,
  `HostKeyAlias web-2`, `ProxyJump via-entry`); J-a's three target blocks unchanged; `Host *`. The rehearsal parser:
  first Host `jump`; `via-*` are hops and must be exactly `via-entry` and `via-web-2`; the rest exactly
  {web-1, web-2, git-data}, else `config_refused`. Dial order stops at the first failure: via-entry, via-web-2, jump,
  then each target; on a failure the earlier stages are re-checked once and the reason moves to the first that now
  fails. Verdict line: `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=<PASS|FAIL> reason=<word> hops=3 targets=3
  ok=<n>`, no `holder=` field. Reason words, a closed set: `ok`, `holder_not_web_1` (nothing dialled),
  `config_refused`, `hop_hostkey_mismatch`, `hop_failed`, `bastion_hostkey_mismatch`, `bastion_refused`,
  `target_hostkey_mismatch`, `target_unreachable`. The removal issue also removes the flag and the teardown line.
- **U3, the preflight lives in `scripts/` (Q3).** `scripts/jump-flip-preflight.sh` and
  `scripts/jump-flip-preflight.test.sh`, registered by `run_suite` in `scripts/test-all.sh` (precedent
  `scripts/bastion-jump-log-read.sh`), so a fix to it is not a production push-apply. J-b1 still fires the push-apply
  because it edits `apps/web-platform/infra/scripts/jump-dial-probe.{sh,test.sh}`, so the post-merge read
  `jump_up ... reason=ok holder=web-1` stands. If a merge-trigger table ever shows no push-apply fired, the read is the
  first bridge run on a sha at or after the squash (the arm dispatch's own bridge step, before any rehearsal dial).
- **U4, F7 is 12 workflows (Q4).** A member is top-level triggerable (a `workflow_call`-only file counts as its caller)
  and calls `cf-tunnel-ssh-bridge`, or runs terraform plan or apply against `apps/web-platform/infra` with the real
  backend, or holds a workflow- or job-level concurrency group `terraform-apply-web-platform-host` or `web-1-swap`
  (carried Ruling O), or is `jump-dial-probe.yml`. Members: apply-deploy-pipeline-fix, apply-web-platform-infra,
  git-data-cutover, workspaces-luks-cutover, workspaces-luks-verify, jump-dial-probe, cf-lb-overlay,
  scheduled-terraform-drift, key-rotate, inngest-key-rotate, inngest-provision-rehearsal, web-platform-release.
  `infra-validation.yml` is out (backend off on push; its PR plan holds no lock and runs on J-c's own checks). J-b2
  carries one `Gate: no-inflight-run <file>` line per member; the preflight test derives the set and pins 12.
- **U5, the UF reads (Q5).** "After" is the first read at or after the later of UF-d PASS and "during" PASS + 60 min,
  and no later than "during" PASS + 4 h; a read not taken by then is `unverified` and holds. Windows: "before" UF-c
  `--since 24h`, UF-b `--since` the owner-attested session's start; "during" and "after" `--since` J-b2's squash
  `committed_at`. Commands:
  - UF-a, per `soleur-git-data-prd` and `soleur-git-data-host-prd`: `doppler run --no-fallback --only-secrets
    BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash
    --noprofile --norc -c 'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash
    apps/web-platform/infra/arm-heartbeats.sh --status <name>'`; pass only on `paused=false status=up`.
  - UF-b: `doppler run -p soleur -c prd_terraform --only-secrets
    BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD --no-exit-on-missing-only-secrets --
    scripts/followthroughs/git-data-replication-signal.sh --since <stamp>`; pass `host_verdict=MARKERS_PRESENT` per
    host in scope; N/A (LB weight 0, or store flag off) needs its proving read printed, else `unverified`;
    `ZERO_MARKERS_WITH_SESSIONS` fails; `NO_SESSIONS`, `PENDING`, `READ_UNCLEAN` hold.
  - UF-c: control read `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since <w> --grep
    'agent_sessions_live='` (each host's newest row under 2 min old), then the same command once per phrase:
    `git-data replication push failed`, `git-data replication shed`, `git-data replication push pin fault`,
    `git-data replication refused`, `ensure-workspace-repo silent fallback` (counted only with `op=git-data-overlay`);
    each zero rows.
  - UF-d: `gh workflow run jump-dial-probe.yml --ref main -f arm=holder`, then `gh run watch <id> --exit-status`; pass
    `SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4` (web-1 becomes a target).
- **U6, Guard 2 (Q6).** Against the existing tests M1-M3 are RED and M4 (an `if:` on the tunnel write reading the
  bridge's outcome) survives; J-b2's step-order and no-`if:` assertion closes it. J-b2 re-runs the battery: M4 must
  turn RED, and a new M5 (the tunnel write moved after "CF Tunnel SSH bridge (gated)") must too.
- **U7, R11 (Q7).** C2 (`tests/scripts/lib/jump-holder-gate.sh` `ci_key_rotation_gate`, wired into the per-merge plan
  step and the other infra applies) discharges only R11's apply-time clause, and "the C2 rotation refusal cited (R11)"
  is met by it. J-b2 still adds the `bastion.test.sh` JUMP freeze row: while `jump_holder_committed` is `bastion`, the
  lock file's sha256 equals the value pinned in J-b2 and the `tls_private_key.ci_ssh` block in `ci-ssh-key.tf` equals
  its pinned hash; inert while the holder is web-1, so J-c does not touch it.
- **U8, merge triggers.** J-b1's files fire apply-web-platform-infra, infra-validation and web-platform-release (via
  `apps/web-platform/infra/scripts/`); J-b2's fire those three plus validate-vector-config (`bastion.test.sh`) and
  version-bump-and-release (`terraform-target-parity.test.ts`); J-c's fire the first three. validate-vector-config is
  a path trigger only: it never runs `bastion.test.sh`, which runs in infra-validation's `deploy-script-tests` legs, so
  `r11_lock_row` reads the R11 row's result there (ruled by CTO agent, 2026-12-10, review D8).
- **U9, the post-flip acts (ruled by CTO agent, 2026-12-10).** One post-flip act could never print GO before UF-d,
  since "after" opens only after UF-d PASS. Split: `--act post-flip` is `during_read`, `jc_green`, `uf_a_during`,
  `uf_c_during`; its GO allows the UF-d dispatch. `--act post-flip-after` is `uf_d`, `uf_b_during`, `uf_a_after`,
  `uf_b_after`, `uf_c_after`, run in the U5 window; it decides triggers 4 (no UF-d PASS by "during" PASS + 1 h) and 5
  (a bad UF-a/UF-c "after" the control read ties to the flip). UF-b decides no trigger: it holds the checklist item,
  not the flip. In `jb2-merge`, `staleness_tuple` and `dr2` read one `JB_ARM_RUN` machine line per arm dispatch in
  `jump-flip-evidence.md` (grammar in the script header); missing or malformed is `unverified`. `connector_census` stays
  `unverified` until #13859 adds a read-only tunnel-connections read, so `jb2-merge` holds STOP until then.
  `revert_branch_green` and `revert_on_main_green` add the patch-id check (line "J-b1's revert" below). UF-b
  `NO_SESSIONS` stays `unverified`.

## Research Insights

### Premise Validation (Phase 0.6, read 2026-12-08 19:30-20:45Z)

- **The brief's premise is partly stale.** It asked to plan J-a, J-b and J-c, but J-a is already PR #13684
  (`feat-one-shot-12867-jump-a`, pushed head 1ec57879c9), held by a live session. This plan covers only J-b and J-c.
- **J-log:** #13671 merged as 350ec081bb. Replace run 48140425384 concluded success at 19:26:46Z on server 179612616
  (10.0.1.70). Host-key fingerprint unchanged: `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU`. The reader at
  19:33Z returned `not-flowing reason=tail-unproven rows=1`, expected until the first hourly `alive` line.
- **#13653 (ADR-327 2026-12-07 amendment): merged.** Its "Jump PR", "Fallback PR", "CI dial change" and "No re-read"
  bullets govern here (quoted in `## Measurement`).
- **Issue states:** #13154 merged. #13116, #13117 and #12880 open with no PR.
- **The J-a pin is not captured yet.** At 1ec57879c9, `bastion-ssh-host-key.pub` reads "captured: not yet" and
  `--holder bastion` refuses on a header-only pin. Phase 0 stops unless main's pin carries the key line.
- **Bastion sshd is live** for `soleur-jump` (#12867 comment of 2026-12-07T15:01Z, step 5). The ledger
  `connections/13` text "until then the live host keeps sshd masked" is stale; J-b1 corrects it.
- **Source filters on the targets, measured (reviewers, 2026-12-08):** no `from=` on the root keys, no inbound nft chain
  on web or git-data hosts, `fail2ban-sshd.local` `ignoreip` covers `10.0.1.0/24`, git-data's `MaxStartups` is global.
  So a source move to 10.0.1.70 breaks no target filter today; #12880 is the only planned one.
- **Exec on the bastion** is refused by `Match User soleur-jump` → `PermitTTY no` and `ForceCommand /usr/sbin/nologin`
  (`bastion-cloud-init.yml`), not by the key's `restrict`.
- **Collision pre-check:** `collision-precheck.sh 12867` exit 10: #13763 (this branch) and #13684 (J-a, a dependency).
- **Sibling plan:** `origin/feat-12867-connector-registry-pr` plans the bastion as a second cloudflared connector and
  says "If J-b is live, J-c merges first". Ordering ruled in `## Rulings` (R10).

### Property List (Phase 0.6b)

1. **P1:** Before any merge moves `ssh.` to the bastion, CI on main has authenticated to the bastion as `soleur-jump`
   over the path J-b2 will use (source 10.0.1.11), with the bastion's key equal to the pin, and reached each jump
   target (web-1, web-2, git-data) with its pinned key.
2. **P2:** J-b2's merge rewrites only the tunnel's `ssh.` ingress through the per-merge push-apply. A zero-pending-drift
   read before the merge checks that nothing else ships with it.
3. **P3:** Once J-b2 is live, one merge (J-c) restores the web-1 jump. Its tunnel write runs before, and is not gated
   on, the bridge; its apply pulls no bastion resource into its dependency closure, so lost bastion state cannot block it.
   (Its SSH stage does dial `ssh.`, after the write.)
4. **P4:** A run of any SSH-using workflow cannot straddle the merge-to-apply window unnoticed: no-inflight gates at
   the merge, and RUN-NOTE lists the runs created between merge and tunnel write.
5. **P5:** After the flip, one read-only CI dial crosses the jump and names the holder `bastion` (UF-d), and git-data
   stays up with zero replication fault rows (UF-a, UF-c).
6. **P6:** The recorded architecture is true at every point: the docs name the variable and both admissible values,
   and J-c records the reversal in one ADR-327 sentence that keeps the window for the breach runbook.

### Cut List (Phase 0.6b and plan review)

- **A fresh bastion replace before J-b2:** cut. J-b1's rehearsal plus the staleness tuple cover "served key equals the
  pin" (CTO Q3, R6).
- **Dispatching the probe from a branch, or loosening its `if:`:** cut (CTO Q1).
- **Per-target rehearsal aliases and a `served_key` field:** cut. J-a's `--holder bastion` target rows are reused;
  strict checking against the pin makes the connection itself the proof (CTO R4).
- **An `arm=` field on `SOLEUR_JUMP_DIAL` lines and its consumer sweep:** cut. The arm prints its own prefix (CTO C).
- **A new J-c-state suite with a mocked-state plan:** cut. Two existing tests plus one closure and one ordering
  assertion carry the property (CTO R5).
- **Per-ADR "reversed by J-c" addenda and a J-c that edits the ledger and C4:** cut (CTO R3).
- **A keeper workflow that force-pushes J-c with an App token:** cut; `gh pr update-branch` after the first sync (R3).
- **A mechanical merge freeze after J-b2 (ruleset or required check):** cut; listed tolerances under RUN-NOTE (R8).
- **`no-inflight-run` gates on J-b1 and on `workflow_call`-only workflows:** cut (CTO Q2, R7).
- **A J-b1 C4 `github -> bastion` edge and a J-b1 ADR addendum with a status:** cut. J-b1 adds a ledger row, a
  `hetzner -> bastion` rehearsal edge and one dated ADR-327 line.

### Relevant files (anchors, not line numbers)

On J-a's branch `origin/feat-one-shot-12867-jump-a`, pushed head 1ec57879c9:

> **Superseded 2026-12-10:** J-a merged a different shape (no `variable "jump_holder"`, no `reject_an_override_*`
> runs); see `## Plan update 2026-12-10` U1 and `phase0-evidence.md`.

- `apps/web-platform/infra/variables.tf`, `variable "jump_holder"`: anchor `default     = "web-1"`.
- `apps/web-platform/infra/tunnel.tf`: `jump_holder_committed`, `jump_role_private_ips`, `jump_holder_private_ip`,
  the R12 precondition, ingress `service = "ssh://${local.jump_holder_private_ip}:22"`.
- `apps/web-platform/infra/bastion.tf`: `local.bastion_private_ip` (a literal), `bastion_ssh_source_ip`,
  `bastion_jump_targets`, `jump_authorized_key`.
- `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`: `default_holder_is_web_1`,
  `reject_an_override_to_bastion`, `reject_an_override_to_web_2`, `reject_an_unknown_holder`.
- `apps/web-platform/infra/tests/web-hosts-generic.test.sh`: pins `bastion_private_ip` as a literal.
- `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`: `HOLDERS` row
  `bastion|soleur-jump|bastion|ssh-ed25519|…|10.0.1.70`; `TARGETS` each `ProxyJump jump`.
- `.github/workflows/jump-dial-probe.yml`, `apps/web-platform/infra/scripts/jump-dial-probe.sh`: job
  `if: github.ref == 'refs/heads/main'`; lines `SOLEUR_JUMP_DIAL v=1 ...` (C7 pins the prefix).

On main (350ec081bb):

- ADR-327 `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`,
  the 2026-12-07 amendment.
- ADR-220 `...ADR-220-git-data-root-access-via-web-1-jump-and-a-dedicated-terraform-minted-key.md`: D1a anchor "The
  runner reaches web-1 over the existing tunnel and NAT rule", D4 anchor "`PerSourcePenaltyExemptList 10.0.1.10`", and
  every other `10.0.1.10` site (the `-W 10.0.1.20:22 10.0.1.10` proof command, two `ProxyCommand ... 10.0.1.10` lines,
  the "after each unauthenticated banner probe" sentence).
- ADR-114 `...ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md`, 2026-09-29 amendment: anchor
  line "ingress still terminates on web-1 alone — no new ingress rule" (the claim spans a line break) and its stale
  "no cloudflared on web-2".
- `scripts/encryption-posture-ledger.json` `connections/8`, `/9`, `/10`, `/13`.
- `knowledge-base/engineering/architecture/diagrams/model.c4`: the tunnel element description
  (`ssh. → ssh://10.0.1.10:22`), edges `tunnel -> hetzner`, `github -> tunnel`, `github -> gitDataStore`, the bastion
  container ("It has no role yet: nothing dials"; a sibling of `hetzner`, not inside it). `views.c4` includes
  `platform.infra.bastion` already.
- `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md`: "While the jump is still held
  by web-1 (until #12867's flip)…".
- `apps/web-platform/infra/bastion-cloud-init.yml`: `soleur-jump`, `PermitOpen`, `from="${ssh_source_ip}",restrict,port-forwarding`,
  nft `ip saddr ${ssh_source_ip} ... tcp dport 22 accept`, `ForceCommand /usr/sbin/nologin`.
- `.github/workflows/apply-web-platform-infra.yml` steps, in order: "Terraform plan (allow-list, non-SSH resources
  only)", "Terraform apply", "Verify tunnel ingress origins are live and origin-relative", "CF Tunnel SSH bridge
  (gated)", "Terraform apply (SSH-provisioned resources, over the bridge)", and the job "Email ops on a non-green apply
  run". Concurrency group `terraform-apply-web-platform-host`, shared with `apply-deploy-pipeline-fix.yml`.
- `plugins/soleur/test/terraform-target-parity.test.ts`: "no main-root workflow -targets a bastion address outside the
  stripped dispatch jobs"; `OPERATOR_APPLIED_EXCLUSIONS` lists `hcloud_server.bastion` and
  `tls_private_key.bastion_host_ssh`; the heartbeat's `refClosure` pattern.

### Institutional learnings applied

- `2026-12-04-a-stacked-branch-after-its-base-squash-merges-needs-the-replay-tree-not-a-merge.md`: J-c's first sync
  after J-b2's squash is `git rebase --onto origin/main <J-b2 head> <J-c>` with a patch-id check, never a merge (a
  merge silently empties J-c's diff, CTO R3).
- `2026-10-09-a-rollback-recipe-nobody-had-run...` and `...revert-recipe-dry-run-must-run-every-gate...`: J-b1's
  revert and J-c's rebuild are rehearsed in a scratch worktree against every gate.
- `security-issues/2026-09-21-pinning-ssh-host-keys-the-guards-pinned-presence-not-the-resolved-value.md`: Guard 1
  asserts `ssh -G` resolved values.
- `2026-03-20-premature-ssh-user-migration-breaks-ci-deploys.md`: the holder change merges only after the server side
  is proven live (P1).
- `2026-10-19-a-precondition-gating-an-irreversible-flip-had-never-run-against-the-live-api.md`: run J-b1's arm on main
  before J-b2 leans on it.
- `2026-12-06-my-review-fix-turned-a-loud-failure-into-a-silent-retry.md`: the arm's terminal states each reach a
  verdict line, and the existing `SOLEUR_JUMP_DIAL` lines stay byte-unchanged.

## Rulings this plan follows

> **Amended 2026-12-10:** U1-U7 of `## Plan update 2026-12-10` supersede R3's variable and `variables.tf`
> wording, Ruling B's path, the IaC R12 line and R11's scope; the rulings below are kept as given.

**Carried, not re-litigated:** the archived governing plan's rulings, the J-a plan's R1-R12 and T1-T9, and the
review-input table of #12867 comment 7314752658.

**Ruled by CTO agent, 2026-12-08 (planning):**

- **Q1 shape:** J-b1 is the rehearsal with the holder still web-1, dispatched on main before J-b2 is ready; J-b2 is the
  flip; J-c is stacked on J-b2. Rejected: one J-b PR; branch dispatch.
- **Q2 conditions:** J-b1 is a "CI dial change" and carries the jump-PR conditions plus its own revert PR. F7 and
  DR-2 do not bind J-b1. J-b2 takes the conditions re-read fresh plus RC3, F7, DR-2, UF-a..UF-d, B-pre-4a and
  C4-#12880.
- **Q3 replace:** no new replace. A change to the staleness tuple (R6) after J-b1's dispatch means re-dispatch.
- **Q5 timing:** plan now, write no J-b1 code until J-a merges.
- **#13116:** does not gate J-b2 beyond B-pre-4a. An emergency key rotation while the bastion holds the jump starts by
  merging J-c.
- **#13117:** does not gate J-b2, given the Guard 2 tests. #13116 and #13117 both gate any "Sole path" act, including
  step 7 (#12871); recorded on #13117 (comment 7528972695) and #12871 (comment 7528973764).

**Ruled by CTO agent, 2026-12-08 (plan review):**

- **R1/R2:** J-b1 stays, and it is a CI dial change. `jump_up reason=ok` proves only the host key (J-a's B6 row shows
  it beside `Permission denied (publickey)`), so only J-b1's authenticated hop proves login and PermitOpen first.
- **R3:** docs worded against `local.jump_holder` naming both values; enforced-address sites (ADR-220 D4, ledger `/10`
  `enforced_at`, the #12880 allowlist) list both 10.0.1.10 and 10.0.1.70. J-c is `variables.tf`, two tftest rows and
  one dated ADR-327 sentence. Q4's per-ADR addenda and Ruling A's keeper are withdrawn. First sync after J-b2's squash
  is a `rebase --onto` with a patch-id check; later syncs `gh pr update-branch`; every gate reads that J-c's diff
  against main is non-empty and sets `default = "web-1"`.
- **R4:** the rehearsal is `--holder bastion` with only the `jump` block overridden (HostName 10.0.1.70, ProxyJump
  through a web-2 hop that reaches web-2 through the web-1 entry at 127.0.0.1:2222). No per-target rehearsal aliases,
  no `served_key`.
- **Ruling B:** `apps/web-platform/infra/scripts/jump-flip-preflight.sh --act <a>`, read-only, prints
  `SOLEUR_JUMP_PREFLIGHT v=1 act=<a> item=<id> result=<ok|bad|unverified> evidence=<…>` per condition and one verdict.
  The agent runs it before asking for a go and again immediately before running the command.
- **Ruling C:** the arm prints `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 …`; `SOLEUR_JUMP_DIAL v=1` lines stay
  byte-unchanged, so no reader can mistake a rehearsal PASS for UF-d's post-flip PASS.
- **R5:** Guard 2 cites `terraform-target-parity.test.ts` and J-a's `web-hosts-generic.test.sh`, adds one `refClosure`
  assertion over the tunnel config, and its mutations run against them at Phase 0.
- **R6:** at J-b1's dispatch record the staleness tuple: bastion server id and boot_id, `bastion-jump-inputs.lock`
  sha256, `ci_ssh` pubkey fingerprint, web-2 and git-data pin files. J-b2 requires equality and an arm PASS at most
  7 days old; any mismatch means re-dispatch.
- **R7:** `bastion-host-replace.yml` and `bastion-host-create.yml` are `workflow_call`-only; no gate on them. A replace
  is an `apply-web-platform-infra` run whose `bastion_host_replace` job ran with `plan_only` not true.
- **R8:** no mechanical freeze; RUN-NOTE tolerances; the agent arms no auto-merge from J-b2's merge until the "during"
  read. The apply concurrency semantics are `unverified`, and the ruling holds either way.
- **R9:** J-c stays open until the "Sole path" PR (step 7, #12871) merges and supersedes it. UF-d not PASS within 1 h
  of the "during" PASS is a stop condition. "Monitor down" alerts through the `soleur-bastion-prd` heartbeat; "J-log
  stale" is a pull read at every later merge or dispatch.
- **R10-R13:** see `### Architecture-review rulings` below.

### Architecture-review rulings

Ruled by CTO agent, 2026-12-08:

- **R10 order against the connector/registry PR:** the re-flip is a standing procedure, not a one-off. The sequence
  is J-c, then C-b's activation replace, then **J-d** (J-b2's one line again, with DR-2, R6 and the full re-read) with
  its own stacked drain **J-e** (J-c's diff). The same drain-replace-reflip sequence applies to any bastion replace
  while the bastion holds the jump (ADR-327 drain-then-replace). Recorded on both plans. Rejected: C-b's activation
  before J-b2, which inverts ADR-327's order without an amendment.
- **R11 the bastion's birth inputs:** any PR that changes `tunnel_connector`, the `web_hosts` keys or `ci_ssh` merges
  J-c first. A CI row in `bastion.test.sh` (JUMP) goes red when the committed holder is `bastion` and
  `bastion-jump-inputs.lock` differs from the derived values. The CI-key rotation route must refuse while the
  committed holder is `bastion` (J-a's C2 is said to; `unverified` until cited at Phase 0, else J-b2 adds the refusal).
- **R12 J-c depends on the whole root applying:** every while-bastion read includes "the latest main push-apply green
  through the tunnel write". A narrow J-c dispatch route is not built now; a follow-up issue makes it required on a
  push-apply red episode over 4 h while the holder is the bastion, or any blocked drain.
- **R13 automation merges and crons:** J-b2 ships a push-to-main keeper workflow. While the committed holder is
  `bastion` and after the R3 rebuild, on each push it checks that J-c's base is main and its diff sets `web-1`, then
  runs `gh pr update-branch` on J-c with the App token so J-c's checks fire. A conflict, an empty diff or red checks
  fail loudly through one deduplicated `action-required` issue. Crons and dispatches do not move main, so the last
  keeper run covers them (stated next to the amendment quote in J-b2's ADR-327 addendum).
- **On the mechanical list:** the connector census read is scoped "until C-b's activation"; C4 edges and the breach
  runbook scope are worded by the variable so J-c touches neither; the bastion's PerSourcePenalties exemption for
  10.0.1.11 is ADR text only, "not set now" (setting it is a user_data change and a replace).

## Measurement

The rule on main is the ADR-327 2026-12-07 amendment, quoted:

- **Base check:** "at least 50 executions, a point estimate under 10% gate-red, no episode over 4 h, and no open episode
  (the latest execution is green)."
- **Jump PR:** "executions on at least 7 distinct UTC days covering all seven weekdays, and one archive-outage episode
  in the window that ended within 4 h."
- **Fallback PR:** "Before the jump PR merges, its drain PR (`jump_holder` back to web-1) is open, stacked on the jump
  PR's head, with green checks ... At every later merge or dispatch while `jump_holder` is the bastion, the drain PR
  is rebased on `main` with green checks."
- **CI dial change:** "A change to what CI dials takes the jump PR's conditions. In place of the jump drain, its own
  revert PR is open with green checks."

`assumed:` "the window", left undefined by the amendment, is the archived plan's query B: from 2026-12-02T01:41:49Z to
the act, `bastion-boot-rehearsal` verdict lines, jobs deduplicated on `(run_id, started_at)`, FAIL or SKIP as gate-red,
weekdays as distinct UTC dates mapped to `date -u +%u`. `jump-flip-preflight.sh` encodes it, so a different reading
changes one function.

`assumed:` (ruled by CTO agent, 2026-12-10, review D10) the rate, open-episode and weekday reads count main's own runs
(event push, schedule or workflow_dispatch on `main`, same repo); pull_request runs carry the PR's own copy of the
test, so one author's pushes could steer them. The archive-outage episode reads every same-repo run and counts only
when its reds come from at least two branches: a real archive outage reaches every branch running then. Re-measured
main-only on 2026-12-10: 73 executions, 0 gate-red, weekdays 1234567. ADR-327's 387 stays as the ruling's record.
A day at the API's 1,000-result cap reads `unverified` (D9).

- **F7 at jb1-dispatch:** the act reads all 12 derived F7 files, stricter than Q2's bridge-caller wording; a false STOP
  costs one re-run after the unrelated run ends (ruled by CTO agent, 2026-12-10, review D4).

Last recorded figures (the amendment, to 2026-12-07T07:01:27Z): 387 executions, 8 gate-red, 2.1%, 6 UTC days
(Wednesday to Monday). The seventh weekday, Tuesday, is first possible on 2026-12-08; it is measured, not assumed, at
each act.

| Act | `jump-flip-preflight.sh --act` | Conditions |
| --- | --- | --- |
| J-b1 merge | `jb1-merge` | base check; 7 weekdays; the outage episode; B-pre-1; B-pre-4c; J-b1's inverse-diff revert branch green |
| J-b1 arm dispatch | `jb1-dispatch` | J-b1 merged; its post-merge push-apply printed `jump_up ... reason=ok holder=web-1`; the revert PR rebuilt on main and green; the monitor `paused=false status=up`; no bridge-caller run in flight |
| J-b2 merge | `jb2-merge` | everything at J-b1's merge, fresh; RC3; F7; DR-2; UF-a/UF-b/UF-c "before"; B-pre-4a; C4-#12880; the arm PASS, ≤7 days old, staleness tuple equal; Guard 2 green on J-b2's head; zero pending drift; connector census one connector, web-2 (until C-b's activation); the C2 rotation refusal cited (R11); the latest main push-apply green through the tunnel write (R12) |
| post-flip | `post-flip` | "during" read; J-c rebuilt and green; UF-a/UF-c "during" (U9) |
| post-flip, after | `post-flip-after` | UF-d; UF-b "during"; UF-a/UF-b/UF-c "after", in the U5 window (U9) |
| any later merge or dispatch while the holder is the bastion | `later-act` | J-c diff non-empty, sets `web-1`, green; J-log flowing; monitor up; latest main push-apply green through the tunnel write (R12); the keeper's latest run green (R13); the R11 lock row green |
| J-c merge (stop rule) | none | the owner's typed go (`Operator-authorizes:` in J-b2's holds); J-c green |

## Hypotheses

The network-outage checklist applies: SSH and the tunnel, L3 to L7.

- **L3 firewall (bastion).** `hcloud_firewall.bastion` has no inbound rules. nft admits tcp/22 only from
  `ssh_source_ip` 10.0.1.11 (web-2, the `tunnel_connector` holder). After J-b2, cloudflared on web-2 opens the `ssh.`
  origin connection from 10.0.1.11, so it is admitted. J-b1's arm dials from web-2 too, the same nft path.
  - This holds only while web-2 is the only connector. `model.c4` notes one connector is not an invariant. A
    while-bastion read checks the connector census.
  - The bastion bakes its source, jump set and authorized key at birth; a change to any of them while it holds the
    jump strands it (R11).
- **L3 egress (bastion).** nft `meta skuid soleur-jump ip daddr { bastion_jump_set } tcp dport 22` covers 10.0.1.10,
  10.0.1.11, 10.0.1.20. The arm's per-target `-W` tests it.
- **L4/DNS.** Only the ingress `service` changes; no DNS edit. ADR-114's origin-relative property holds because web-2
  has a private NIC.
- **L7 sshd (bastion).** `AllowUsers soleur-jump`, `PermitOpen`, the key `from="10.0.1.11",restrict,port-forwarding`;
  `ForceCommand /usr/sbin/nologin` and `PermitTTY no` refuse exec. The arm authenticates and opens `-W` channels only.
  The bastion sees every CI session from 10.0.1.11; at OpenSSH ≥9.8 PerSourcePenalties would bite (Ubuntu 24.04 ships
  9.6, so latent). J-b2's ADR text records the exemption the bastion would need.
- **L7 targets.** Measured: no source filter on web-1, web-2 or git-data (Premise Validation). #12880 must admit both
  10.0.1.10 and 10.0.1.70 (R3).
- **Pin.** CI pins the bastion's ED25519 key from `bastion-ssh-host-key.pub`. J-b1's arm proves it on main.

## Technical Approach

### J-b1: the rehearsal arm (holder still web-1)

- **Generator (U2).** `write-ssh-config.sh` gains `--rehearsal-via web-2`, refused unless `--holder bastion`. With
  it, the output is J-a's `--holder bastion` config with only the `jump` block changed and two hop aliases added
  after it, in this order:
  - `Host jump bastion 10.0.1.70`: HostName 10.0.1.70, Port 22, `User soleur-jump`, `HostKeyAlias bastion`,
    `HostKeyAlgorithms ssh-ed25519`, strict checking against the pin, `ProxyJump via-web-2`
  - `Host via-entry`: today's web-1 `jump` block (127.0.0.1:2222, web-1's user, alias and pin)
  - `Host via-web-2`: HostName 10.0.1.11, root, `HostKeyAlias web-2`, web-2's pin, `ProxyJump via-entry`
  - J-a's target rows unchanged (each `ProxyJump jump`), so the rehearsal runs the exact rows J-b2 will run; then
    `Host *`.
  - Each hop alias has one name and no IP, so it never matches a target pattern.
  - Without the flag the output is byte-identical to J-a's golden. Only `jump-dial-probe.yml` passes it, in a step
    after the bridge, to a second file `$BRIDGE_SSH_CONFIG.rehearsal`; `teardown.sh` removes its `.known_hosts` and
    `.dial.log` siblings. `action.yml` is not edited.
- **Probe arm (U2).** `jump-dial-probe.yml` gains a `workflow_dispatch` input `arm`: `holder` (default, today's
  behaviour, `SOLEUR_JUMP_DIAL v=1` lines unchanged) or `via-web-2`.
  - `via-web-2` refuses with `reason=holder_not_web_1` and dials nothing unless `jump_holder_committed` reads `web-1`.
    After J-b2 the arm is inert.
  - The rehearsal parser takes `jump` first, `via-entry` and `via-web-2` as hops, and exactly web-1, web-2, git-data as
    targets; anything else is `config_refused`.
  - It dials via-entry, via-web-2, jump, then each target with the existing banner and host-key check, stopping at the
    first failure; the earlier stages are re-checked once and the reason moves to the first that now fails.
  - Lines: `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 stage=<s> ...` per stage and one verdict line
    `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=<PASS|FAIL> reason=<word> hops=3 targets=3 ok=<n>`.
  - The probe header's "authenticates to the jump holder only" is restated: true for the holder arm; the rehearsal arm
    logs in to web-1 and web-2 as root with the CI key (used only to forward the next hop) and to the bastion as
    `soleur-jump`.
- **`scripts/jump-flip-preflight.sh` (Ruling B, U3).** Read-only. Acts `jb1-merge`, `jb1-dispatch`, `jb2-merge`,
  `post-flip`, `post-flip-after` (U9), `later-act`. Every item in `## Measurement` is one `item=` line. Unreadable is `result=unverified`,
  never `ok`.
- **Arm FAIL handling.** J-b1 stays merged on FAIL: it is dispatch-only and no other caller emits the rehearsal
  config. At most three re-dispatches, each its own typed go and recorded window.

  | Verdict reason (U2) | Meaning | Next act |
  | --- | --- | --- |
  | `bastion_hostkey_mismatch` | the bastion's served key differs from the pin | breach runbook (`breach-access-log-investigation.md`); no retry |
  | `bastion_refused` | nft source, key `from=`, PermitOpen or the key (also a target's `jump_refused`) | owner diagnosis from J-log and the monitor; a fix is a replace, then re-dispatch |
  | `hop_failed` | the entry or web-2 hop failed: not a bastion fault | fix the hop, re-dispatch |
  | `hop_hostkey_mismatch` | a hop's served key differs from its pin | breach runbook; no retry |
  | `target_hostkey_mismatch` | a target's key mismatch from the bastion | per-target triage; breach runbook if the pin did not change |
  | `target_unreachable` | bastion egress or nft to a target | per-target triage |
  | `config_refused` | the rehearsal config is not the expected shape | fix the generator |
  | `holder_not_web_1` | J-b2 is live, or the holder is unreadable | none; the arm is inert by design |

- **J-log interplay.** The arm's login is a real jump use: the reader returns `outcome=jump-use` with `accept`/`open`
  events inside the arm's run window. `jump-flip-evidence.md` records each run's `[started_at, completed_at]`; the breach
  runbook gets one sentence on attributing rehearsal windows. The first live proof that J-log records a real jump.
- **Docs.** A ledger row for runner → web-1 → web-2 → bastion sshd (`soleur-jump`); the stale `connections/13` text
  corrected; a C4 `hetzner -> bastion` edge "rehearsal dial from web-2 (jump-dial-probe via-web-2)"; one dated
  ADR-327 line, no status.
- **Revert PR.** Before the merge: a draft inverse-diff branch on J-b1's head, rehearsed against every gate and green.
  After the squash: rebuilt as `git revert <squash>` on main with a patch-id check against the inverse diff, green
  before the arm dispatch. Its apply needs no bastion path: J-b1 touches no `.tf`, the census shows only the probe
  passes `--rehearsal-via`, and the rehearsal-off golden is byte-identical. Merged only if J-b1 misbehaves (its
  post-merge push-apply read is red, or a non-probe caller emits the rehearsal config). Closed unmerged when J-b2
  merges.
- **Removal issue.** Filed at J-b1's ship: remove the `via-web-2` arm, the `--rehearsal-via` flag and its teardown line, triggered by #12871.

### J-b2: the flip

- `apps/web-platform/infra/tunnel.tf`: `jump_holder = "web-1"` → `"bastion"` (U1). `jump_holder_committed` reads it.
  `web-hosts-generic.test.sh`'s holder row expects `"bastion"`; `KEY_CEIL` drops by the measured count.
- `tests/jump-holder-role.tftest.hcl`: `default_holder_is_web_1` → `holder_is_bastion` (ingress
  `ssh://${local.bastion_private_ip}:22`, `local.jump_holder_private_ip == local.bastion_private_ip`, role map
  unchanged); every other run kept (U1).
- **Guard 2 assertions** in `terraform-target-parity.test.ts`: the `refClosure` of
  `cloudflare_zero_trust_tunnel_cloudflared_config.web` holds no `hcloud_*`/`tls_*` bastion address; the step that
  applies the non-SSH allow-list (tunnel write) precedes "CF Tunnel SSH bridge (gated)" and has no `if:` on the
  bridge's outcome.
- **Docs, worded against the variable (R3):**
  - ADR-220: D1a "the runner reaches the jump holder (`local.jump_holder`: web-1 10.0.1.10, or bastion 10.0.1.70)"; D4
    lists both addresses, not set now; every other `10.0.1.10` site gets a dated note.
  - ADR-114 I2: "ingress terminates on the jump holder (`local.jump_holder`)"; correct "no cloudflared on web-2".
  - ADR-327: a "2026-12-08 (#12867 J-b2)" addendum; J-a's addendum to accepted; the bastion's PerSourcePenalties
    exemption for 10.0.1.11 recorded as needed at ≥9.8.
  - Ledger `connections/8`, `/9`, `/10`: "the jump holder (`local.jump_holder`: web-1 or bastion)"; `/10`'s
    `enforced_at` lists both hosts.
  - C4: keep `deploy.` on `tunnel -> hetzner` with `ssh.` worded "while `local.jump_holder` = web-1"; add
    `tunnel -> bastion` "`ssh.` while `local.jump_holder` = bastion"; add forwards `bastion -> hetzner` and
    `bastion -> gitDataStore`; the tunnel element description and the bastion container's "no role yet" reworded the
    same way; regenerate `model.likec4.json`.
  - `breach-access-log-investigation.md`: the scope paragraph names the variable, not "until #12867's flip".
  - Legal sweep of `knowledge-base/legal/`: Art. 30 PA-36's TOMs cell has a past-tense "reached through web-1"
    measurement; record the sweep result (expected: no edit).
- **Keeper workflow (R13):** `.github/workflows/jump-drain-keeper.yml` [name at Phase 6], push to main, App token,
  inert unless the committed holder is `bastion`; with its own test of the inert branch and the three failure paths.
- **R11 lock row:** `bastion.test.sh` JUMP, red when the holder is `bastion` and the lock drifts.
- **R12 follow-up issue:** the narrow J-c dispatch route, with its two triggers.
- **Not touched:** `bastion-cloud-init.yml`, `bastion-jump-inputs.lock`, `tunnel_connector`. Source stays 10.0.1.11,
  PermitOpen unchanged, no replace (CTO Q3).

### J-c: the drain

- Branch from J-b2's head: `jump_holder = "web-1"`, the tftest run, holder row and `KEY_CEIL` back, one ADR-327 sentence: "J-c (#12867) returns
  the jump to web-1; the merge commit dates it."
- Open as a draft before J-b2 is ready, green.
- Right after J-b2's squash: `git rebase --onto origin/main <J-b2 head> <J-c>`, patch-id equal to the pre-squash
  delta, push, green, before the UF-d dispatch. Later: `gh pr update-branch`. Each gate reads that J-c's diff against
  main is non-empty and sets `web-1`.
- J-c red while the holder is the bastion: no #12867 merge and no F7 dispatch until it is green again; fixing J-c
  comes first.
- Closed unmerged when the "Sole path" PR (#12871) merges and supersedes it (R9).

### The stop and reverse rule (merge J-c)

Recovery is the owner's typed go to merge J-c, then one push-apply (job budget 59 min on the push path). The tunnel
write precedes the SSH stage, so J-c's revert lands with every SSH dial failing. Do not debug forward while main is
frozen. Triggers:

1. **"During" read red.** The first push-apply on a main sha containing J-b2: "Terraform apply (SSH-provisioned
   resources, over the bridge)" ran, was not skipped, concluded success, and printed `jump_up ... reason=ok
   holder=bastion`. Anything else is red, except the classified cases below.
2. **"Verify tunnel ingress origins are live and origin-relative" red.** The tunnel config also carries `deploy.` and
   `registry.`.
3. **`jump_hostkey_mismatch` after J-b2.** Merge J-c and open a breach triage under
   `breach-access-log-investigation.md` with a J-log read: the rehearsal showed the key matching.
4. **UF-d not `SOLEUR_JUMP_DIAL v=1 holder=bastion ... verdict=PASS` within 1 h of the "during" PASS.**
5. **UF-a or UF-c red after the flip,** after the control read attributes it to the flip.
6. **Steady state:** the `soleur-bastion-prd` heartbeat down, J-log not flowing at a later act, the bastion lost
   (DR-1 refuses a replace while the holder is the bastion), a change R11 names, the keeper red (R13), or C-b's
   activation or any bastion replace about to start (R10: J-c, replace, then J-d/J-e).

Classified push-apply outcomes:

- **Failed before "Terraform apply" (tunnel write):** main says `bastion`, the live tunnel says web-1, so every bridge
  caller fails `hostkey_mismatch`. One `manual-rerun` dispatch on a typed go; red again means J-c.
- **Tunnel written, SSH stage skipped** (`ssh_apply_skip`, or a red tunnel verify): trigger 2 if the verify is red,
  else one `manual-rerun` on a typed go.
- **Evicted** (a later push replaced the pending run): read the run on the main sha that applied J-b2.
- **J-b2's run hung in the SSH stage:** J-c's run queues behind it in the group. Cancelling J-b2's run is an owner act,
  safe only after its "Terraform apply" step completed.

## Implementation Phases

0. **Plan update (done 2026-12-10, `## Plan update 2026-12-10`).** From J-a's merged commit:
   - confirm `bastion-ssh-host-key.pub` on main carries the key line; stop if not
   - resolve every **[at J-a merge]** item (input, alias, function, tftest and reason names)
   - derive the F7 set: every top-level-triggerable workflow that calls `cf-tunnel-ssh-bridge`, or runs
     `terraform` against `apps/web-platform/infra` (via `INFRA_DIR` or `working-directory`), unioned with
     `jump-dial-probe.yml`; a `workflow_call`-only file maps to its caller; pin the count in a test
   - measure the per-PR merge-trigger table (`on.push.paths` of each push workflow against each PR's files)
   - copy UF-a/UF-b/UF-c commands and the "after" delay from the archived plan's UF table
   - run Guard 2's mutations against the existing tests
   - stop if J-a's shape moved a Rulings premise; that goes back to the CTO
1. **J-b1 RED.** Guard 1 rows, the census row, probe rows (each rehearsal terminal state, the holder-not-web-1
   refusal, `hops=3 targets=3` in a rehearsal config, `SOLEUR_JUMP_DIAL` lines byte-unchanged), preflight rows over fixtures.
2. **J-b1 GREEN,** then the docs and the full battery.
3. **J-b1 revert:** the inverse-diff branch, rehearsed in a scratch worktree, opened as a draft.
4. **J-b1 ship to draft;** ready when the Class R reads pass. The PR body's first line answers "does merging this
   alone change production?".
5. **J-b1 merge and dispatch** on one typed go naming both commands. Between them: the post-merge push-apply read,
   the revert rebuilt on main and green, `jump-flip-preflight.sh --act jb1-dispatch`. Record in `jump-flip-evidence.md`: the
   staleness tuple, the verdict, the run window, and the J-log read taken at least one `alive` interval later.
6. **J-b2 and J-c.** J-b2 from main after J-b1 merges: tftest RED then GREEN, Guard 2 assertions, docs. J-c from
   J-b2's head; rehearse the `rebase --onto` rebuild in a scratch worktree and record its CI wall-clock. Copy
   `## Holds carried to J-b2 and J-c` into J-b2's plan.
7. **J-b2 merge and UF-d** on one typed go naming both commands. Between them: the "during" read, J-c rebuilt and
   green, `--act post-flip`; after UF-d, `--act post-flip-after` in the U5 window (U9). The stop rule decides
   whether J-c merges.

**F7 read of 2026-12-08 (input to Phase 0, not authoritative; superseded by U4, 12 members).** Bridge callers: `apply-deploy-pipeline-fix.yml`,
`apply-web-platform-infra.yml`, `git-data-cutover.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`
(daily cron). `bastion-host-create.yml` and `bastion-host-replace.yml` are `workflow_call`-only and map to
`apply-web-platform-infra.yml`. The other `INFRA_DIR`/`infra-credentials` users must be classified by Phase 0.

## Files to Create

- `knowledge-base/project/specs/archive/20261210-232415-feat-12867-jump-b-flip/tasks.md` (this session)
- `knowledge-base/engineering/operations/jump-flip-evidence.md` (J-b1 creates the header; J-b2 appends the `--record-arm` lines; ruled by CTO agent, 2026-12-10, review D1)
- `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (J-b1, U3), registered in `scripts/test-all.sh`

## Files to Edit

This session: `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` +1, with the
PLACEMENT/TRUTH/NO SUBSTITUTE comment; this plan declares `credentials_required`).

J-b1, after J-a merges; exact paths resolved 2026-12-10 (U2, U3):

- `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`, `teardown.sh` (the rehearsal file's siblings),
  `write-ssh-config.test.sh`; not `action.yml`
- `.github/workflows/jump-dial-probe.yml`, `apps/web-platform/infra/scripts/jump-dial-probe.sh`, `jump-dial-probe.test.sh`
- `tests/scripts/test-no-tofu-ssh.sh` (census: only the probe passes `--rehearsal-via`)
- `scripts/encryption-posture-ledger.json` (the rehearsal row; `/13` stale text)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (the `hetzner -> bastion` rehearsal edge; regenerate `model.likec4.json`)
- `knowledge-base/engineering/architecture/decisions/ADR-327-...md` (one dated line)
- `knowledge-base/engineering/operations/runbooks/bastion-host.md` and `breach-access-log-investigation.md` (rehearsal
  window attribution; "holder is the bastion and CI SSH fails → merge J-c" with the command)

J-b2 and J-c: as listed in `## Technical Approach`.

## Open Code-Review Overlap

- **#13196** (`bastion-host-replace-gate.sh` recovery text): acknowledged, not folded in. J-a's DR-1 edits that file;
  #13196 lands after J-a.
- **#12943, #12944, #12882, #13607:** no overlap with J-b1's files.

## User-Brand Impact

- **If this lands broken, the user experiences:** delayed fixes, not a broken app. The SSH bridge callers fail closed:
  SSH-provisioned infra changes, the deploy-pipeline fix, git-data cutovers and LUKS cutovers/verifies. App releases go
  through the `deploy.` webhook and the founder request path does not use `ssh.`, so both keep working. The tunnel
  config resource also carries `deploy.` and `registry.`, so a bad tunnel write would stall releases; that is stop
  trigger 2. Recovery: merge J-c, one push-apply, no SSH needed.
- **If this leaks, the user's workflow and data are exposed via:** a wrongly pinned bastion hop that lets another host
  man-in-the-middle CI root sessions, which reach:
  - git-data: founder workspace repositories
  - web hosts: live founder sessions and the runtime secrets in their environment
  - LUKS cutover/verify: the workspace volumes. Key material does cross the session: `workspaces-luks-cutover.yml`
    sends `WORKSPACES_LUKS_BOOT_TOKEN` (the `prd_workspaces_luks` token that reads `WORKSPACES_LUKS_KEY`) to web-1 in
    a 0600 `.env` over stdin. After J-b2 that session runs through the bastion, but the SSH session is end to end to
    web-1 under web-1's own pin (`HostKeyAlias web-1`, `StrictHostKeyChecking yes`), so a wrong bastion pin alone
    cannot read it; a forged web-1 key would also be needed. (Resolved 2026-12-10, user-impact review.)
  - J-b1 adds one: the rehearsal logs in to web-2 as root with the CI key, used only to forward the next hop, through
    its own pinned alias. The CI key already has root on web-2 through the holder path, so this adds no capability.
  - Mitigations: J-a's pin and Guard 1's resolved-value rows; the census (only the probe passes `--rehearsal-via`);
    `ForceCommand nologin`, `PermitTTY no`, `restrict,port-forwarding` and `PermitOpen` on the bastion; J-log as the
    off-host record of every jump use.
- **J-b1's merge deploys an unchanged app.** Its paths (`apps/web-platform/**`, `plugins/soleur/**`) trigger
  `web-platform-release.yml`, so the merge runs the normal release and container swap on both web hosts with no app
  change, the same path every app release takes; J-b1 adds no deploy behaviour of its own.
- **One runtime-visible change.** `plugins/soleur/skills/ship/references/operator-holds.md` gains a rule that ships
  with the plugin to founders' Concierge: a hold whose act can only run after the PR merges is named in the same
  `Operator-authorizes:` go or carried to the next PR's holds. It moves such a hold, never deletes one.
- **Single point of failure.** After J-b2 every CI SSH path depends on the bastion. `git-data-cutover.yml` and
  `workspaces-luks-cutover.yml` are not dispatched while the holder is the bastion until UF-d has passed.
- **Founder communications:** none needed. The app path and webhook releases are untouched; the worst founder-visible
  effect is delayed fixes, bounded by the stop rule.
- **Brand-survival threshold:** single-user incident. CPO sign-off at plan time: yes-with-changes, applied
  (2026-12-08). `soleur:engineering:review:user-impact-reviewer` runs at review for J-b1, J-b2 and J-c.

## Observability

```yaml
liveness_signal:
  what: SOLEUR_JUMP_REHEARSAL v=1 verdict line (J-b1 arm); SOLEUR_JUMP_DIAL v=1 holder=bastion verdict line (UF-d); push-apply jump_up ... reason=ok holder=<h>; SOLEUR_JUMP_PREFLIGHT verdict per act
  cadence: per probe dispatch; per merge (push-apply); per gated act (preflight)
  alert_target: GitHub Actions run conclusion on jump-dial-probe.yml and apply-web-platform-infra.yml; the apply workflow's "Email ops on a non-green apply run" job; Better Stack heartbeat soleur-bastion-prd (betteruptime_heartbeat.bastion in uptime-alerts.tf)
  configured_in: .github/workflows/jump-dial-probe.yml; .github/workflows/apply-web-platform-infra.yml; apps/web-platform/infra/uptime-alerts.tf
error_reporting:
  destination: workflow run log + $GITHUB_STEP_SUMMARY; Better Stack source 2868384 (J-log SOLEUR_BASTION_JUMP lines)
  fail_loud: verdict=FAIL exits 1; targets=0 is FAIL; preflight result=bad or unverified blocks the act; a red push-apply emails ops
failure_modes:
  - mode: bastion hop host key differs from the pin
    detection: rehearsal verdict reason host-key mismatch (J-b1); jump_hostkey_mismatch in push-apply after J-b2
    alert_route: run failure; stop trigger 3 (merge J-c plus breach triage)
  - mode: bastion nft or sshd refuses the jump (source, from=, PermitOpen, key)
    detection: rehearsal verdict refused/auth reason; J-log denied/failed events
    alert_route: run failure; bastion-jump-log-read.sh verdict
  - mode: J-log stops flowing while the bastion holds the jump
    detection: bastion-jump-log-read.sh reason=stale, gap, hole or tail-unproven
    alert_route: preflight --act later-act at every later merge or dispatch
  - mode: bastion host down
    detection: Better Stack heartbeat soleur-bastion-prd
    alert_route: Better Stack alert; stop trigger 6
  - mode: git-data unreachable or replication faults after the flip
    detection: UF-a monitors soleur-git-data-prd and soleur-git-data-host-prd; UF-c fault rows with the control read
    alert_route: Better Stack monitors; stop trigger 5
logs:
  where: GitHub Actions logs; Better Stack bastion source 2868384 (J-log)
  retention: GitHub default 90 days; Better Stack per source plan
discoverability_test:
  command: bash scripts/bastion-jump-log-read.sh --since '2026-12-08 19:26:11'
  expected_output: "SOLEUR_JUMP_LOG_VERDICT"
  credentials_required: "Better Stack read via Doppler prd_terraform — the jump log lives only in the bastion's Better Stack source; no unauthenticated read reaches it"
```

## Infrastructure (IaC)

### Terraform changes

- J-b1: none (`.tf` untouched).
- J-b2: `tunnel.tf` `jump_holder` local only (U1). J-c: the same line back.
- No new resource, provider or sensitive variable.

### Apply path

- The per-merge push-apply rewrites the tunnel config (`-target=cloudflare_zero_trust_tunnel_cloudflared_config.web`)
  before the SSH stage. Expected disruption is the window between that write and the next CI SSH dial; RUN-NOTE covers
  runs that straddle it. The bridge's `jump_up` retries six times, 10 s apart, covering config propagation.
- No host replace.

### Host fan-out

No `terraform_data` SSH provisioner changes. The 33 connection blocks follow the generator's NAT forwards (J-a).

### Distinctness / drift safeguards

- The holder is a local, so no `TF_VAR` can override it (J-a D2; `jump-holder.test.sh` and `test-jump-holder-gate.sh`
  assert no `variable "jump_holder"`).
- Guard 2 keeps the tunnel write's closure free of bastion state and ahead of the bridge.
- A zero-pending-drift read before J-b2 (P2).

### Vendor-tier reality check

Not applicable: no new vendor resource.

## Encryption Posture

```yaml
at_rest:
  - store: none new
    mechanism: not-applicable — no persistent store is added or changed by J-b1, J-b2 or J-c
    evidence: Files to Edit contains no store resource
    defends_against: n/a for stores
    does_not_defend: any at-rest property of existing stores, unchanged here
    disclosed_as: ledger stores unchanged
    live_verification: git diff of scripts/encryption-posture-ledger.json stores[] is empty
in_transit:
  - connection: GitHub Actions runner -> bastion sshd (soleur-jump), via ssh. (web-1) and web-2 for J-b1; via ssh. directly after J-b2
    tls: SSH-2 inside Cloudflare-verified TLS to the tunnel edge; SSH-2 end to end to the bastion
    cert_verification: on — bastion ED25519 host key pinned from bastion-ssh-host-key.pub, HostKeyAlias bastion, StrictHostKeyChecking yes, resolved value asserted with ssh -G
    does_not_defend: a compromised bastion host itself, or a compromised CI key (bounded by from=10.0.1.11, restrict,port-forwarding, PermitOpen, ForceCommand nologin)
    disclosed_as: scripts/encryption-posture-ledger.json connections (rehearsal row in J-b1; holder rows in J-b2)
```

## Architecture Decision (ADR/C4)

### ADR

- J-b1: one dated ADR-327 line for the rehearsal arm.
- J-b2: ADR-220 (D1a, D4, every `10.0.1.10` site) and ADR-114 I2 worded against the variable; an ADR-327 J-b2
  addendum.
- J-c: one ADR-327 sentence.
- No new ADR.

### C4 views

All three model files were read: `model.c4`, `views.c4`, `spec.c4`.

- **Actors:** GitHub Actions (`github`), already modeled.
- **Systems/containers:** `tunnel`, `hetzner`, `bastion` (a sibling of `hetzner`), `gitDataStore`, all modeled.
- **Relationships:** J-b1 adds `hetzner -> bastion` (rehearsal dial from web-2). J-b2 adds `tunnel -> bastion`
  (`ssh.` while the holder is the bastion), `bastion -> hetzner` and `bastion -> gitDataStore` (forwards), and words
  `tunnel -> hetzner`, `github -> tunnel`, `github -> gitDataStore`, the tunnel description and the bastion container
  against the variable. J-c edits none.
- `views.c4` includes `platform.infra.bastion` (verified on main).
- `plugins/soleur/test/c4-count-parity.test.sh` runs in each PR.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off)

### Engineering

**Status:** reviewed. The CTO ruled Q1-Q5, #13116/#13117, R1-R9, Rulings B and C, and R10-R13. CI-to-production SSH
topology; no UI, so the Product/UX Gate tier is NONE.

### Product

**Status:** reviewed. CPO sign-off yes-with-changes (2026-12-08): failure-mode wording, the tunnel-config blast
radius, recovery time, per-target exposure, the bastion as single point of failure, and the no-founder-comms decision.
All applied in `## User-Brand Impact`.

## Operator Holds

These bind **J-b1**, this branch's PR. Read-only conditions are not holds; they are `## Class R Checks` run by
`jump-flip-preflight.sh`. J-b2's holds are under `## Holds carried to J-b2 and J-c`.

- Hold: J-b1 code starts only after J-a (#13684) merges
  Gate: pr-merged 13684
- Hold: Operator-authorizes: `gh pr ready <revert PR>` before `--act jb1-merge`: the revert opens as a draft, and a
  draft runs only the draft-light checks, so `revert_branch_green` reads it `unverified` until it is ready (ruled by
  CTO agent, 2026-12-10, review D3)
- Hold: Operator-authorizes: the merge of J-b1 and, after it, the rehearsal dispatch, in one typed go naming both commands: `gh pr merge <J-b1 PR> --squash` and `gh workflow run jump-dial-probe.yml --ref main -f arm=via-web-2` (then `gh run watch <id> --exit-status`). Between them the agent runs the post-merge push-apply read, rebuilds the revert on main, and runs `jump-flip-preflight.sh --act jb1-dispatch`; any bad line stops before the dispatch

## Holds carried to J-b2 and J-c

Written into J-b2's plan at Phase 6; not evaluated on this branch.

**Text items J-b2 takes (CTO triage on #13764, 2026-12-10):** the "bridge NATs the holder's public IP" wording in
C4, the ADR-327 J-a addendum and the ledger; and a re-read of "every web-2 resource is reached through the -L
forward". The #13786 code PR (bridge reads Tier B, `infra-privileged` on every bridge caller) also waits for J-b1:
it shares `jump-dial-probe.yml`, `teardown.sh` and `write-ssh-config.sh`.

**Gate lines:**

- `Gate: pr-merged <J-b1 PR>`
- `Gate: pr-merged <the #13764 P3 sweep PR>` (CTO triage on #13764, 2026-12-10: opened off main after J-b1 merges,
  merged before J-b2's flip; it fixes `ssh -G | awk exit` under pipefail, J-b1's copy in `jump-dial-probe.sh`
  included, and the runbook probe fence's `--created`/head-SHA filter. J-b1 does not fix them.)
- One `Gate: no-inflight-run <file>` per derived F7 file (top-level triggerable only).
- `Operator-authorizes:` `gh pr ready <J-c PR>` before `--act jb2-merge` (J-c opens as a draft; `rc3` and `jc_green`
  read a draft `unverified`; review D3).
- `Operator-authorizes:` the merge of J-b2 and, after it, the UF-d dispatch, in one typed go naming both:
  `gh pr merge <J-b2 PR> --squash` and `gh workflow run jump-dial-probe.yml --ref main -f arm=holder`. Between them:
  the "during" read, J-c rebuilt and green, `--act post-flip`; after UF-d, `--act post-flip-after` in the U5 window
  (U9).
- `Operator-authorizes:` the merge of J-c (`gh pr merge <J-c PR> --squash`) when a stop trigger fires. **Given in
  advance by the owner on 2026-12-08** ("I approve J-c's merge", in answer to "approve J-c's merge in advance, in case
  the stop rule fires"). Scope: only when a trigger of `### The stop and reverse rule` fires, J-c is green, and its
  diff against main sets `web-1`. The agent then merges without a new go and reports the trigger and the run. Any other
  reason to merge J-c still needs a typed go.
- `Operator-authorizes:` any `manual-rerun` dispatch or cancellation of J-b2's apply run under the classified outcomes.

**Class R reads at J-b2's merge (`--act jb2-merge`):** the ADR-327 conditions fresh; B-pre-1; B-pre-4c; B-pre-4a (no
PR for #13116 has merged, or the merged route calls DR-1); C4-#12880 (#12880 unmerged, or it admits 10.0.1.10 and
10.0.1.70); UF-a/UF-b/UF-c "before"; the arm PASS ≤7 days old with the staleness tuple equal; DR-2 (below); RC3 (J-c
open, stacked on J-b2, green, diff sets `web-1`); Guard 2 green on J-b2's head; zero pending drift; connector census
one connector, web-2, until C-b's activation; the latest main push-apply green through the tunnel write (R12); the C2
rotation refusal cited (R11).

**DR-2:** the latest `apply-web-platform-infra` run whose `bastion_host_replace` job ran with `plan_only` not true
reported READY, and its server id and boot_id match the tuple; `bastion-jump-log-read.sh --since <before boot>` shows
`start` for that boot_id; a second read `--since <before the first arm run>`, taken at least one `alive` interval
after the last arm run, returns `outcome=jump-use reason=none` with every event inside a recorded arm window (an event
outside blocks J-b2 and goes to the breach runbook); the monitor reads `paused=false status=up`.

**After the merge:** no auto-merge armed until the "during" read. RUN-NOTE lists runs of F7 files created between
merge and tunnel write; tolerated, re-run by their owner, not a reason to reverse: auto-merged PRs' push-applies, the
follower's `redrive` of `apply-deploy-pipeline-fix.yml`, the `workspaces-luks-verify.yml` cron. `git-data-cutover.yml`
and `workspaces-luks-cutover.yml` wait for UF-d PASS. UF-a/UF-b/UF-c via `--act post-flip-after` (U9). Close J-b1's revert PR.

**While the holder is the bastion:** `--act later-act` before every #12867 merge or F7 dispatch; J-c red freezes them;
an emergency host-key rotation starts by merging J-c (CTO #13116); any change R11 names merges J-c first; C-b's
activation and any bastion replace follow J-c, then re-flip by J-d with its stacked drain J-e (R10); the keeper
(R13) keeps J-c current; J-c closes when the "Sole path" PR supersedes it.

## Class R Checks

- Unverified: `jump-flip-preflight.sh --act jb1-merge` all `ok` immediately before J-b1's merge: base check, seven
  weekdays, outage episode, B-pre-1 (main's latest push-apply and web-platform deploy green with the SSH stage run),
  B-pre-4c (monitor `paused=false status=up`), J-b1's inverse-diff revert branch green.
- Unverified: J-b1's post-merge push-apply prints `jump_up ... reason=ok holder=web-1`; red means merge the revert.
- Unverified: `bastion-ssh-host-key.pub` on main carries the key line (J-a's T2 capture). Phase 0.
- Unverified: the derived F7 set. Phase 0.
- Unverified: J-log records the arm's session as `accept` and `open`. First measured at Phase 5.
- Unverified: the apply concurrency group's queue semantics (R8 holds either way).
- technical: checked generator @1ec57879c9: the web-2 hop is an authenticated forward-only login (target blocks set
  `User` and `ProxyJump jump`), ok, 2026-12-08. Confirm the `User` value at Phase 0.
- technical: checked origin/main @350ec081bb: no source filter on web-1, web-2 or git-data; fail2ban `ignoreip` covers
  10.0.1.0/24, ok, 2026-12-08.
- technical: checked origin/main: `bastion-host-replace.yml` and `bastion-host-create.yml` are `workflow_call`-only,
  ok, 2026-12-08.

## Scope Check

### Ask Mapping

| Ask | Plan item |
| --- | --- |
| "plan the jump drain PR (J-a/J-b/J-c) from the archived plan" | J-a is already in review (#13684), recorded in Premise Validation. J-b1, J-b2 and J-c are planned here. |
| "under #13653's gates (seven weekdays are now covered)" | `## Measurement`, quoted from the merged amendment, measured at each act by `jump-flip-preflight.sh` |
| "the binding constraints from the prior session still apply" | plan only; every merge and dispatch is `Operator-authorizes:` with a typed go naming the exact command; Ref, never Closes; no SSH; technical forks went to the CTO |

### Plan-Item Provenance

- **From the archived plan:** J-b1 arm, J-b2 flip, J-c, the F7/DR-2/RC3/UF/B-pre/C4-#12880/RUN-NOTE rows.
- **From the J-a plan (R2, T6):** the generator's bastion mode and the ADR amendments.
- **Ruled 2026-12-08:** the split, the preflight script, the rehearsal prefix, the staleness tuple, the J-c shape.
- **From plan review (CTO R10-R13):** the J-d/J-e re-flip procedure, the lock row, the keeper workflow.
- **From plan review:** the stop-rule triggers and classified outcomes, the FAIL table, the revert lifecycle, the
  connector census and R11 rule, the ADR-220 sweep, the C4 shape, the breach-runbook flip.

### Split Assessment

Three PRs plus J-b1's revert are the minimum the amendment allows (CTO Q1, Q2, R1, R2). No further split.

## Acceptance Criteria

### This revision (plan only)

- [ ] The plan records the shape, the rulings (Q1-Q5, #13116/#13117, R1-R13, B, C), the quoted measurement rule,
  J-b1's holds and J-b2's carried holds.
- [ ] Every J-a-dependent item is marked **[at J-a merge]**, and Phase 0 is the first work step.
- [ ] `BASELINE_DECLARED_PROBES` is bumped in this PR.
- [ ] `tasks.md` is derived from this plan. The plan, tasks and draft PR #13763 say Ref #12867, never Closes.

### J-b1 — Pre-merge (PR)

- [ ] Guard 1 rows green; its mutation rows RED under mutation.
- [ ] Without `--rehearsal-via`, the generated config is byte-identical to J-a's golden.
- [ ] The census row: only `jump-dial-probe.yml` passes `--rehearsal-via`.
- [ ] Probe rows: each rehearsal terminal state prints its `SOLEUR_JUMP_REHEARSAL` verdict and FAIL exits 1; the arm
  refuses when the committed holder is not `web-1`; a rehearsal config yields `hops=3 targets=3`; `SOLEUR_JUMP_DIAL` lines
  are byte-unchanged.
- [ ] `jump-flip-preflight.sh` rows: each act's items over fixtures; an unreadable source is `unverified`, never `ok`.
- [ ] The inverse-diff revert branch is green and its gate rehearsal is recorded.

### J-b1 — Post-merge (operator)

- [ ] The post-merge push-apply prints `jump_up ... reason=ok holder=web-1`.
- [ ] On the typed go: `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3`.
- [ ] `jump-flip-evidence.md` records the staleness tuple, the run window and a J-log read taken at least one `alive`
  interval later: `outcome=jump-use reason=none`, every event inside the window.

### J-b2 and J-c — Pre-merge (PR)

- [ ] The tftest rows are rewritten and green; Guard 2 rows green, its mutations RED.
- [ ] J-c is open, stacked, green, and its diff sets `web-1`, before J-b2 is ready.

### J-b2 — Post-merge (operator)

- [ ] The "during" read passes (trigger 1's definition).
- [ ] J-c is rebuilt on the squash and green before UF-d.
- [ ] UF-d prints `SOLEUR_JUMP_DIAL v=1 holder=bastion ... verdict=PASS` within 1 h, and `--act post-flip-after`
  prints GO (U9), or J-c merges under the stop rule.

## Test Scenarios

- **Generator, rehearsal on:** `ssh -G -F cfg -o StrictHostKeyChecking=no <target>` still resolves `proxyjump jump`
  with no `proxycommand`; `ssh -G -F cfg jump` with no caller options resolves `stricthostkeychecking true`.
- **Probe, the bastion serves a key different from the pin:** verdict FAIL with the host-key reason, exit 1, no
  target tried.
- **Probe, the bastion refuses `soleur-jump`** (nft or `from=`): verdict FAIL with the refused reason.
- **Probe, committed holder `bastion`:** the `via-web-2` arm refuses with its named state.
- **Guard 2, a mutation makes `tunnel.tf` read `hcloud_server.bastion`:** RED.
- **J-c rebuild after the J-b2 squash:** patch-id equal; a merge-based sync instead leaves J-c's diff empty and the
  gate read goes red.

## Guard Contract

### Guard 1 — the rehearsal hop's resolved pin (`write-ssh-config.test.sh`)

**Property.** With `--rehearsal-via web-2`, ssh resolves `jump` to 10.0.1.70, user `soleur-jump`, host-key alias
`bastion`, ED25519 only and strict checking, through `via-web-2` and `via-entry`, each with its own pin and
strict checking; no caller-supplied option reaches a hop. Without the flag, the output equals J-a's golden.

**Assembly.** The single chokepoint is `write-ssh-config.sh`'s emission. Every caller reaches a hop only through the
aliases it writes, and the test reads `ssh -G <alias>` over the written file, never the generator's source.

**Mutation matrix.**

| Mutation | Expected |
| --- | --- |
| Drop `HostKeyAlgorithms ssh-ed25519` from `jump` | RED |
| Write a `Host *` block with `StrictHostKeyChecking no` above the hop aliases | RED |
| Omit `HostKeyAlias` from `via-web-2` | RED |
| Emit the override without the flag | RED (golden) |
| Make the test's alias loop iterate zero aliases | RED (anti-vacuity) |

**Harness rows.** One edit to the suite (its `ssh -G` stub returns the canonical line regardless of input) must turn
it RED. One must-PASS input without the flag shows the existing aliases unchanged.

**Anchor.** The expected pin is read from `bastion-ssh-host-key.pub`, which J-a's capture test guards against the live
fingerprint, so it moves only with a capture.

### Guard 2 — J-c's tunnel write needs no bastion state and no bridge

**Property.** The per-merge push-apply step that writes the tunnel config pulls no bastion resource into its
dependency closure, and runs before, and ungated by, "CF Tunnel SSH bridge (gated)".

**Assembly.** Three tests carry it: `terraform-target-parity.test.ts`'s existing bastion `-target` case,
J-a's `web-hosts-generic.test.sh` (`bastion_private_ip` a literal), and two new assertions in
`terraform-target-parity.test.ts` (the `refClosure` of the tunnel config; step order and `if:`).

**Mutation matrix.**

| Mutation | Expected |
| --- | --- |
| Add `-target=hcloud_server.bastion` to the per-merge plan step | RED |
| Make `tunnel.tf`'s tunnel config read `hcloud_server.bastion.ipv4_address` | RED |
| Make `local.bastion_private_ip` reference `hcloud_server.bastion` | RED |
| Gate the tunnel write on the bridge's outcome (M4; survives today's tests, U6) | RED |
| Move the tunnel write after "CF Tunnel SSH bridge (gated)" (M5) | RED |
| The `refClosure` walker returns an empty set | RED (anti-vacuity) |

**Harness rows.** One suite edit (the step-list extractor returns an empty list) must turn it RED. One must-PASS
input adds an unrelated `-target=cloudflare_zero_trust_access_application.ssh`.

## Sharp Edges

- **Do not start J-b1 code on J-a's branch or on its unpushed head** (CTO Q5).
- **The rehearsal is a real `soleur-jump` login.** A J-log read over its window is `jump-use`, not a breach, only if
  `jump-flip-evidence.md` holds the window.
- **A J-log read taken right after a dispatch cannot return `reason=none`**: the tail needs an `alive` line after the
  window.
- **A merge-based sync of J-c after J-b2's squash empties J-c's diff silently** (R3). Use `rebase --onto`.
- **`bastion-host-replace.yml` never has runs of its own.** Read replaces from `apply-web-platform-infra` runs (R7).
- **`BASELINE_DECLARED_PROBES` is a repo-global ratchet.** If J-a's plan also declares a probe and merges first, the
  rebase recomputes the count.
- **ADR-114's anchor spans a line break.** Edit by the line "ingress still terminates on web-1 alone — no new ingress
  rule".
- **The archived plan's EP-J line numbers no longer resolve.** Edit by anchor only.
