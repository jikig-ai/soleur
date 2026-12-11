---
title: "feat(infra): J-a — jump_holder role map, one pinned ssh_config generator, bastion key pin, DR-1, CI-key guard, jump dial probe (moves no caller)"
date: 2026-12-07
slug: feat-jump-holder-role-map-and-generator-j-a
branch: feat-one-shot-12867-jump-a
issue: 12867
refs: [12867, 13671, 13653, 13116, 13598, 9421]
closes: []
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
governing_plan: "feat-feat-12867-jump-pr:knowledge-base/project/plans/2026-12-07-feat-bastion-jump-holder-dialer-pr-plan.md"
---

# J-a: the jump holder becomes one value, and every bridge caller dials through one pinned generator

Ref #12867 (never Closes; #12867 stays open until the connector and registry PR lands). Ref #9421.
Draft PR #13684. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-07
**Sections enhanced:** 8 (F1, F3/F4, F5, F6, Hypotheses, Guard 1, Guard 2, Guard 3, Guard 6)
**Research agents used:** terraform-architect (local runs on Terraform 1.10.5, 1.9.0 and 1.11.0), security-sentinel (local OpenSSH 10.6 runs), a verify-the-negative and self-audit pass, an in-session network-outage check. A network-outage subagent stalled and its checks were run inline.

### Key Improvements
1. **R12 regex replaced with a measured form.** The single-brace pattern never matched past the `validation` block, which would have failed every plan. The new three-local form returns `web-1` on a realistic fixture and refuses duplicates and comment-only defaults.
2. **Pin local fixed.** `one([])` returns null, not an error, so the old `try(one(...), "")` would have redded every existing tftest run on the header-only draft. `bastion_pin_path` gets a default that parses and a validation that actually confines it.
3. **Guard 3 made runnable on 1.10.5.** It uses `command = apply`, targeted at `hcloud_server.bastion`, with id mocks and the mismatch run first. `override_during` does not exist before 1.11.0.
4. **Pin overrides closed off.**
   - Guard 2 now also reds on command-line `-o` overrides of the pin (`StrictHostKeyChecking=no`, `UserKnownHostsFile=`, `-J`, and others).
   - `Host *` carries no identity.
   - Every block sets `CheckHostIP no`.
5. **Probe and capture narrowed.**
   - The probe takes only the git-data pin and never fetches the git-data root key; that block sets `PreferredAuthentications none`.
   - The capture reads one `terraform console` expression, not `terraform state show`.
6. **Teardown hardened.**
   - Teardown sets its own PATH.
   - Values are regex-checked before they reach `$GITHUB_ENV`.
   - It kills only `ssh` or `cloudflared` PIDs.
   - Remote stderr is filtered to a safe character set before it is echoed.
7. **Jump listener stays on `127.0.0.1:2222`**, today's port. The earlier move to 2221 was this plan's own choice, not a ruling, and keeping 2222 leaves the tests and comments that pin it true.

### New Considerations Discovered
- The `if: github.ref == 'refs/heads/main'` check is advisory, and none of the eight bridge callers has a protected `environment:`. This cross-workflow gap gets its own issue at ship (Ruled by CTO agent, 2026-12-07): the bridge keys come from the repo-level `DOPPLER_TOKEN`, so the issue moves the bridge credential into a protected environment; an environment on the probe alone would limit nothing.
- #12880 (a git-data nftables SSH source allowlist on the next git-data replace) must admit the jump holder's address: `10.0.1.10` today, and `10.0.1.70` after J-b.
- R6's group is declared at workflow level in `apply-web-platform-infra.yml`, not per job, so the test row asserts that.

## Overview

J-a is the third of the four PRs that the jump move of the web-1 retirement (#12867, step 3, ADR-327) was split into: J-log #13671, J-a, J-b, J-c. It ships the following, with the holder value still `"web-1"`:

1. **F1 role map.** A `variable "jump_holder"` (default `"web-1"`) and one map of role addresses. The `ssh.` ingress reads the map, and the bool `jump` field is removed.
   - A precondition makes the Terraform process refuse any value that differs from the committed default (R12).
2. **F3/F4 generator.** One ssh_config generator inside `cf-tunnel-ssh-bridge`, the bridge's only config writer, for either holder.
   - It emits `Host jump` plus one block per target. Each hop has its own host-key pin and `User`.
   - The holder's own target is an alias of `Host jump`, with no self-hop (R1).
   - Terraform callers get one NAT rule per web host: the holder's rule points at the jump listener, and each other host's rule points at a local forward through the holder.
   - Bash callers get `WEB_HOST_SSH = ssh -F <generated>`.
   - git-data's key and pin are bridge inputs (R8).
   - Every bridge caller moves onto the generator. While the holder is web-1, the hosts each caller reaches and the logins it uses do not change.
3. **F5 pin.**
   - `apps/web-platform/infra/bastion-ssh-host-key.pub`, plus a precondition on `hcloud_server.bastion` that the file equals the Terraform key.
   - The capture script.
   - The replace route refuses any plan that deletes or creates `tls_private_key.bastion_host_ssh` (R10).
4. **J-8 verifier.** `verify-tunnel-ingress-origin.sh` expects `ssh.` at the holder's address.
5. **DR-1.**
   - A bastion replace refuses while the committed or live holder is the bastion, or while the live read fails. Recovery is exempt.
   - A sweep makes #13116's route call it.
6. **C2.** The CI-key rotation gate runs on the saved plan of every apply of this root (R4).
7. **F6 probe.** A dispatch-only, main-only, read-only `jump-dial-probe.yml` for the holder path. The bastion rehearsal arm moved to J-b (R2).

J-a moves no caller onto the bastion, adds no CI SSH destination, and needs no bastion replace. Merging it is an owner hold.

## Research Insights

### Premise Validation (Phase 0.6, read 2026-12-07 ~16:10Z)

- **Issue and PR state:**
  - Open: #12867, #13116, #13598, #12880. Closed: #13532.
  - PR #13671 (J-log): open, draft. PR #13684 (this branch): open, draft.
  - PR #13428 (B): merged 2026-12-06.
  - PR #13653 (the ADR-327 re-read re-rule) merged **2026-12-07T10:28:58Z**. The governing plan was written while it was still open. Its "No re-read" clause now binds J-a; see `## Measurement`.
- **The bastion now runs B's bytes.** Run 47843776211 replaced it at 2026-12-07T14:51Z, READY (#12867 comments 7485856633 and 7486110320):
  - server 179411088, `10.0.1.70`
  - host key fingerprint `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU` (a replace leaves it unchanged)
  - monitor `paused=false status=up`; sshd delivered
  - J-log is not in these bytes.
- **Collision pre-check** (`collision-precheck.sh 12867`, exit 10): open PRs #13684 (this one) and #13671 (J-log), plus a foreign `test-all.sh` process (pid 1401390) in worktree `feat-git-data-nbde-unlock`, which is unrelated. Reported; not a duplicate. **J-log is not disjoint from J-a.** Both edit `bastion.tf`, `model.c4`, `scripts/encryption-posture-ledger.json`, ADR-327 and `plugins/soleur/test/terraform-target-parity.test.ts`. J-log also edits `bastion-cloud-init.yml`. See `### Sequencing`.
- **The governing plan's step anchors were checked against `52b4e70355`:**
  - the bridge's `server-ip` arm and NAT step
  - push-apply's "SSH forward to web-2 through the web-1 bastion"
  - the vector_redeliver bridge
  - `apply-deploy-pipeline-fix.yml`'s "SSH forward to web-2 through the web-1 bastion"
  - `git-data-cutover.yml`'s two "Write git-data ssh_config" steps

  All held.
- **The pin bytes live only in Terraform state and on the host**, which has no public inbound. This pipeline may not read Doppler or SSH, so the pin's key line is captured after this pipeline (T2, `## Operator Holds`).
- **Other workflows a J-a merge wakes.** `registry-host-replace-dispatch.yml` also triggers on pushes that touch `apps/web-platform/infra/variables.tf`, which J-a edits. Its render-delta gate decides; J-a changes no registry render input, and `registry-render-delta.test.sh` proves it.

### Property List (Phase 0.6b, the J-a subset of the governing P1-P7)

1. **PA1** (P1 shape): every `cf-tunnel-ssh-bridge` caller reaches web-1:22, web-2:22 and git-data:22 through the host that `jump_holder` names, and every hop verifies its own pinned key. With the holder at web-1, the destinations and logins are the same as today.
2. **PA2** (P2): one value names the holder.
   - The `ssh.` ingress, the generator, the verifier, DR-1, C2 and the probe all read it.
   - Each of these fails the plan: an unknown value, a `web_hosts` key named `bastion`, or a value that differs from the committed default.
3. **PA3** (P4): web-1 keeps its sshd config, CI key, host key, private address and git-data access.
4. **PA4** (P5): the following refuse while the committed or live holder is the bastion, or while the live read fails:
   - no bastion replace passes its plan step (recovery exempt)
   - no CI-key rotation passes
   - no replace route deletes or creates the bastion host key (no exemptions)
5. **PA5** (F5): no plan of `hcloud_server.bastion` passes unless the committed pin equals the Terraform key.
6. **PA6** (P6 tool, holder half): one read-only CI dial, dispatched by the owner, crosses the jump, names the holder, and checks each target's banner and host key without authenticating to any target. The bastion-rehearsal half is J-b's (R2).
7. **PA7** (P7): at merge, ADR-327, the ledger and C4 describe the generator, the pin and the gates.

### Cut List (Phase 0.6b)

- **Per-caller ssh_configs:** cut. `git-data-cutover.yml` writes its own twice today; the generator replaces both through bridge inputs (R8).
- **Per-caller web-2 forward steps** (push-apply's and deploy-pipeline-fix's "SSH forward to web-2 through the web-1 bastion"): cut; the bridge owns the forwards.
- **A self-hop to the holder's own address:** cut (R1). The holder target is an alias of `Host jump`.
- **A bash-mode NAT rule:** cut (T8). ProxyJump through `Host jump` is the only route.
- **A Cloudflare API read inside the probe:** cut (T4); the live check is the jump hop's pin.
- **A call from the probe to the J-log reader:** cut (T7).
- **The probe's `via-web-2` arm and the generator's bastion-rehearsal hosts:** moved to J-b (R2).
- **ADR-220 and ADR-114 amendments:** moved to J-b (T6).
- **A forward supervisor or respawn:** cut (R5).
- **Per-forward pinned generator entries** (`web-N-fwd`): cut. The Terraform Go client verifies `host_key` itself, and a `/dev/tcp` banner read checks that each forward is up.

### Relevant files (base `52b4e70355`; anchors are names, line numbers are for orientation)

- **Role map:** `apps/web-platform/infra/variables.tf`
  - `variable "web_hosts"`: its `jump` attribute, the default's `jump = true`, and its validation
  - `tunnel.tf`: the `ssh.` ingress in `resource "cloudflare_zero_trust_tunnel_cloudflared_config" "web"`
  - `main.tf`: `required_version = ">= 1.7"`
- **Bastion:** `bastion.tf`
  - `tls_private_key.bastion_host_ssh`
  - `local.bastion_private_ip` (a literal)
  - jump targets from `web_hosts` private IPs and `tunnel_connector`, not from `jump`
  - `jump_authorized_key = local.ci_ssh_pubkey`
  - the `hcloud_server.bastion` preconditions
  - output `bastion_ssh_host_key_fingerprint`

  Also: `bastion-jump-inputs.lock`, and `tests/bastion-jump-locals.tftest.hcl` (four fixtures with `jump = true`).
- **Bridge:** `.github/actions/cf-tunnel-ssh-bridge/action.yml` (decode, cloudflared and NAT, liveness gate last) and `write-known-hosts.sh` (ECDSA and ED25519 arms).
- **Bridge callers (eight jobs):**
  - `apply-web-platform-infra.yml`: "CF Tunnel SSH bridge (gated)" (push-apply SSH stage) and the vector_redeliver bridge
  - `apply-deploy-pipeline-fix.yml`: "CF Tunnel SSH bridge"
  - `git-data-cutover.yml`: two "CF Tunnel SSH bridge" steps
  - `workspaces-luks-cutover.yml`: two jobs
  - `workspaces-luks-verify.yml`: one job

  Teardowns are the steps named "Tear down cloudflared SSH bridge", "Tear down the SSH bridge and scratch (W13)", and the luks workflows' iptables `-D … --to-ports 2222` blocks.
- **Terraform SSH:** 33 `connection` blocks with `host = hcloud_server.web["web-N"].ipv4_address` and `host_key = local.web_N_ssh_host_key`. Unchanged.
- **CI key:** `ci-ssh-key.tf` (`tls_private_key.ci_ssh`). The per-merge plan targets it, and `-target=terraform_data.journald_persistent` pulls it in transitively (recorded in `tests/scripts/lib/vector-redeliver-gate.sh`).
- **Verifier:** `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`
  - console read of web-1's IP; Cloudflare read; rows
  - tests: `verify-tunnel-ingress-origin-infradir.test.sh`, `tunnel-origin-relative-ingress.test.sh` (ssh exemption), `web-hosts-generic.test.sh`
- **Replace route:** `.github/workflows/bastion-host-replace.yml`
  - `on: workflow_call` only, called only by `apply-web-platform-infra.yml`'s `bastion_host_replace` job, which runs under `group: terraform-apply-web-platform-host`
  - its plan, gate, TOCTOU and `record_pin` steps
  - `tests/scripts/lib/bastion-host-replace-gate.sh` (`bastion_host_replace_gate`)
  - `tests/scripts/test-bastion-host-replace-workflow.sh` and `test-bastion-host-replace-gate.sh`
- **Sweeps that read bridge text:**
  - `tests/scripts/test-no-tofu-ssh.sh` (one file universe, exact-count allow-list, zero-hit entry red, CODEOWNERS), `test-no-tofu-ssh-mutation.sh`
  - `test-write-known-hosts.sh`, `test-vector-redeliver-wiring.sh`, `test-registry-d10-workflow-wiring.sh`, `test-infra-privileged-tier-census.sh`, `argv-bearer-sweep/05,06`
  - `apps/web-platform/infra/git-data-cutover-access.test.sh` (bridge export set, WEB_HOST_SSH literal, ssh_config rows)
  - `workspaces-luks-{cutover,verify}-workflow.test.sh`
  - `scripts/check-cloudflare-token-drift.test.sh` (W5: the liveness gate is the last step), `scripts/cf-tunnel-liveness-gate-mutations.test.sh`
  - `scripts/lint-workflow-step-env-refs.test.sh`, `plugins/soleur/test/terraform-target-parity.test.ts`
- **Suite registration:** `scripts/test-all.sh` registers each suite with an explicit `run_suite` line. Its `SUITE_GLOBS` does not reach `.github/actions/**`, `scripts/*.test.sh` or `tests/scripts/` (examples: `run_suite "tests/scripts/no-tofu-ssh"`, `run_suite "scripts/capture-web-2-host-key"`). The orphan census is `scripts/lint-orphan-test-suites.sh`. The infra runner is `apps/web-platform/infra/run-registered-suites.sh`.
- **Capture precedent:** `scripts/capture-web-{1,2}-host-key.sh` and their tests.
- **Docs:**
  - ADR-327 (last addendum 2026-12-05)
  - ledger `scripts/encryption-posture-ledger.json`: bash-caller row, Terraform connection-block row, git-data row
  - C4 `model.c4`: the bastion element, `github -> tunnel`, `github -> gitDataStore`
  - C4 tests: `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` (vitest), `plugins/soleur/test/c4-count-parity.test.sh`

**Guard 2 baseline, measured on `52b4e70355`.**
- Universe: `git ls-files`, minus `knowledge-base/`, `*.md`, `*.test.sh`, `test-*.sh`, `*.test.ts` and `*.tftest.hcl`.
- Pattern: `-W 10.0.1.N:22 | HostKeyAlias=(web-1|web-2|bastion|git-data) | ProxyJump | ProxyCommand | root@127.0.0.1 | --to-ports 22NN`.
- Hits per file:

| File | Hits at base | After J-a |
| --- | --- | --- |
| `.github/actions/cf-tunnel-ssh-bridge/action.yml` | 7 | measured in work phase |
| `.github/workflows/apply-deploy-pipeline-fix.yml` | 7 | 0 expected (forward step removed) |
| `.github/workflows/apply-web-platform-infra.yml` | 8 | comment-only hits, measured |
| `.github/workflows/git-data-cutover.yml` | 8 | 0 expected (ssh_config steps removed) |
| `.github/workflows/workspaces-luks-cutover.yml` | 2 | 0 expected (teardown.sh) |
| `.github/workflows/workspaces-luks-verify.yml` | 3 | comment hits, measured |
| `apps/web-platform/infra/git-data-container-probe.sh` | 1 | 1 (runs on a host, dials git-data directly; allow-listed) |
| `apps/web-platform/infra/git-data-cutover.sh` | 1 | comment, measured |
| `apps/web-platform/infra/server.tf` | 1 | comment, 1 |
| `scripts/encryption-posture-ledger.json` | 2 | measured |

Outside the universe: `plugins/soleur/skills/registry-breakglass-mirror/SKILL.md` (a `.md` file, excluded).

### Institutional learnings applied

- `security-issues/2026-09-21-pinning-ssh-host-keys-the-guards-pinned-presence-not-the-resolved-value.md`: assert what `ssh -G` resolves over the generated file, using `-F` with the generated file only.
- `best-practices/2026-05-20-terraform-go-ssh-client-ignores-ssh-config-multi-agent-catch.md`: the generator serves only the `ssh` binary. Terraform's Go client needs the NAT route.
- `2026-10-15-a-stubbed-step-hid-that-the-pin-writer-and-the-pin-reader-never-met.md`: one row runs the real `write-known-hosts.sh` and real `ssh -G` over its output, never a seeded known_hosts.
- `2026-09-15-my-access-gate-proved-a-different-argv-than-the-steps-it-gated.md`: the bridge's up-check and every caller read the same generated file (one file for git-data too, R8).
- `2026-10-04-a-create-only-workflow-whose-writing-step-my-suite-never-executed.md`: execute the bridge's and the probe's `run:` bodies under `bash --noprofile --norc -e` with argv-logging stubs.
- `2026-07-24-stubbed-uniform-fixture-hides-per-endpoint-response-shape.md`, plus the J-log review lesson: a test cross-checks every constant the generator or a stub repeats against its defining source. These include private IPs, aliases, algorithms, `soleur-jump`, `root`, port numbers and the bastion fingerprint.
- `2026-12-06-my-review-fix-turned-a-loud-failure-into-a-silent-retry.md`: the bridge's bounded retry logs every attempt and its reason; compares are exact.
- `2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`: register every new suite in `scripts/test-all.sh`; run the full battery.
- `2026-09-30-a-guard-that-withholds-an-action-must-also-undo-the-state-a-prior-run-left.md`: teardown.sh is idempotent and runs on every exit.
- `2026-10-19-a-precondition-gating-an-irreversible-flip-had-never-run-against-the-live-api.md`: the DR-1 live read reuses the verifier's proven read (T5), and its first live use is a Class R check.
- J-log review (#13671) gave three lessons:
  - select sshd by `_EXE`
  - systemd services start with SIGPIPE ignored
  - stubs that repeat external constants are cross-checked

  Only the third binds J-a, which reads no journal.

### CLAUDE.md conventions

- `hr-never-git-stash-in-worktrees`
- `hr-no-ssh-fallback-in-runbooks`
- `hr-observability-layer-citation`
- `cq-cite-content-anchor-not-line-number`: edit instructions and code comments cite step `name:` values and symbol names.
- `cq-test-fixtures-synthesized-only`: every key in a test is generated at test time.
- `hr-dispatch-async-must-arm-watch`: every owner dispatch in `## Operator Holds` names `gh run watch <id> --exit-status` and a verdict grep.

## Research Reconciliation — Governing Plan vs. Codebase

| Governing-plan claim | Reality on `52b4e70355` | J-a response |
| --- | --- | --- |
| #13653 unmerged; "this plan takes both rule sets" | merged 10:28Z with a "No re-read" clause naming its conditions | `## Measurement` shows each condition holds; the via-web-2 arm leaves J-a (R2) |
| B's real replace has not run | it ran 14:51Z, READY, sshd live | the bastion pin can be captured from state (T2) |
| "J-a's probe" calls `bastion-jump-log-read.sh` (J-log `## Technical Approach`) | the reader is not on main | superseded (T7); recorded in the PR body |
| J-a phase line: "ADR-220/ADR-114 drafts marked to take effect with J-b" | its own review table puts J-5/J-6 in J-b | J-b (T6) |
| C4: push-apply "opens no web-2 forward because the shared bridge redirects web-1 only" | push-apply's "SSH forward to web-2 through the web-1 bastion" opens one | the J-a C4 edit rewrites the sentence on the existing edge |
| `jump` is read by tunnel.tf and variables.tf | also by `web-hosts-generic.test.sh`, `tunnel-origin-relative-ingress.test.sh` and four tftest fixtures | all edited; the role-field census (R9) reds on any leftover |
| bash callers dial web-1 "via the bridge" | they dial `10.0.1.10:22`, NATed to cloudflared (`server-ip` = 10.0.1.10) | ProxyJump replaces the NAT (T8); `10.0.1.10` resolves to `Host jump` (R1) |
| C2 runs on "the plan of the target set that names the key" | the key also enters plans through dependencies (`journald_persistent`) | gate every apply of this root (R4) |

## Rulings this plan follows

**Carried, not re-litigated.** Ruled by CTO agent, 2026-12-07, in the governing plan's `## Rulings this plan follows`:
- the four-PR split
- F1, F3, F4, F5, F6, F8
- F9 (ADR-327 addendum, status adopting until J-b)
- C2
- "J-a: no re-read", with its dissent
- the review-input lines tabled below

**New this session.** Ruled by CTO agent, 2026-12-07. The full text is in `knowledge-base/project/specs/feat-one-shot-12867-jump-a/decision-challenges.md`.

- **T1 (C2 mechanism):** a shared plan-JSON gate with DR-1's predicate. Not a Terraform precondition, because one would fire after the replace. Its call scope is widened by R4.
- **T2 (pin capture):** `scripts/capture-bastion-host-key.sh`. The draft's pin-shape test is RED until capture, and J-a may not merge before capture.
- **T3:** cross-variable validation on `jump_holder`, with `required_version = ">= 1.9"`.
- **T4:** the jump hop's pinned key is the probe's live-ingress check.
- **T5:** a `scripts/lib` tunnel-config-read helper shared by the verifier and DR-1. The verifier's messages and exit codes stay byte-equivalent.
- **T6:** J-a amends only ADR-327.
- **T7:** the probe does not call the J-log reader.
- **T8:** no NAT rule in bash mode.
- **T9:** a bridge-owned `teardown.sh`, called by every caller's `if: always()` step, with a sweep test.
  - Dissent: hosted runners make leftovers harmless today. It was chosen for persistent runners and to stop eight copies drifting.
- **R1:** the holder's own target is an alias of `Host jump`, so there is no self-hop.
  - In Terraform mode, the holder's public-IP NAT points at the jump listener. Only non-holder targets get `-L` forwards.
  - The up-check is a no-auth host-key check against `jump`.
  - Dissent: J-a never rehearses a non-web-1 holder in production; the container rehearsal and J-b carry that.
- **R2:** the `via-web-2` arm, its generator hosts, the `github -> bastion` C4 edge and the new ledger row are absent from J-a. The arm adds a CI SSH destination, which the "No re-read" clause excludes.
- **R3:** step 4 reads the public IPs with one `terraform console` expression, `jsonencode({for k, s in hcloud_server.web : k => s.ipv4_address})`, under the same doppler wrapper. State JSON is never held.
- **R4:** `ci_key_rotation_gate` runs on the saved-plan JSON before every `terraform apply` of the `apps/web-platform/infra` root, in every workflow. The SSH-stage apply becomes `plan -out` followed by an apply of that plan.
  - Dissent: about 25 apply sites means a large diff.
- **R5:** no forward respawn. A dropped forward fails as a named `forward_down`.
- **R6:** a replace and a push-apply cannot overlap, because the replace is `workflow_call`-only from a job in `group: terraform-apply-web-platform-host`. One test row pins that.
- **R7:** 6 attempts for every reason, each logged with its reason.
  - Dissent: a simplicity reviewer would trade J-b churn for faster red runs.
- **R8:** the bridge gains optional `git-data-key`/`git-data-pin` inputs, so one generated file serves `WEB_HOST_SSH` and `GIT_DATA_SSH`. The "Fetch git-data root key" step moves before the bridge.
- **R9:** Guard 2 is a second pattern arm of `tests/scripts/test-no-tofu-ssh.sh`, plus a registered role-field census.
- **R10:** the replace route refuses any plan that deletes or creates `tls_private_key.bastion_host_ssh`, at the gate and again at TOCTOU, recovery included.
- **R11:** the red PR and drift plans before capture are the T2 hold. No gating variable is added. The precondition message names the capture script.
- **R12:** keep `variable "jump_holder"`. Add a precondition on the tunnel config resource that `var.jump_holder` equals the default read from the committed `variables.tf` (`file()` plus `regex()`). The regex reads the same line as `scripts/lib/jump-holder.sh`'s awk, and a test proves they agree.
  - Dissent: this makes the variable a constant in practice; it is kept for consistency with F1.

## Measurement

**J-a: no re-read** (governing ruling). The merged 2026-12-07 amendment's "No re-read" clause, read against J-a's diff after R1 and R2:

| Condition (ADR-327, 2026-12-07) | J-a | Evidence the work phase records |
| --- | --- | --- |
| `jump_holder` unchanged | the identifier is new; its value `"web-1"` resolves to `10.0.1.10`, today's `ssh.` target | tftest: default resolves `ssh://10.0.1.10:22`; the per-merge plan after merge shows no change on the tunnel config |
| `tunnel_connector_holders` unchanged | not introduced; `tunnel_connector` untouched | diff |
| every CI SSH destination unchanged | web-1 is one root login on the jump connection (alias, R1); web-2 is reached through web-1 by a forward (push-apply, deploy-pipeline-fix) or by ProxyJump (bash callers), as today; git-data is reached through web-1, as today; no bastion dial (R2) | generator `ssh -G` rows for holder web-1; the probe holder arm |
| no bastion user_data input changes | PermitOpen, the jump set, the source, the key's `from=` and `jump_authorized_key` derive from `web_hosts` private IPs, `tunnel_connector` and the CI key, and none of them move; the new precondition is not a template input | `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion-cloud-init.yml apps/web-platform/infra/bastion-jump-inputs.lock` |

Dissent carried: a reviewer who reads "a change to what CI dials" as covering the transport rewrite holds J-a to the CI-dial-change conditions: a base check, seven weekdays, an outage episode and a green revert PR. The cheap half is taken anyway:
- the revert recipe is rehearsed in a scratch worktree (Phase 5)
- the first post-merge push-apply is the "during" read (R)

## Review-input lines (J-a rows of #12867 comment 7314752658)

Every disposition is carried from the governing plan (Ruled by CTO agent, 2026-12-07). The J-a column says where each lands.

| Label | Disposition | In J-a |
| --- | --- | --- |
| J-1 | TAKE-adapted | this PR is the no-op role step |
| J-2 | TAKE | all eight bridge jobs on the generator; the web-1 path is rehearsed by the first post-merge push-apply and the probe; the bastion path by the container rehearsal here and by J-b's own arm (R2) |
| J-3 | TAKE | one HostKeyAlias and HostKeyAlgorithms per hop: web-1/web-2 ECDSA P-256, bastion ED25519, git-data ED25519 from the bridge's `git-data-pin` input |
| J-4 | TAKE | a test asserts no diff to web-1's `01-hardening.conf` block and `terraform_data.root_authorized_keys` |
| J-8 | TAKE | the verifier reads `local.jump_holder_private_ip` |
| DR-1 | TAKE | `bastion_replace_jump_refusal` in `bastion-host-replace-gate.sh`, called before the plan's destroy and at TOCTOU |
| UF-d | TAKE (J-a builds the holder arm) | `jump-dial-probe.yml` |
| R | TAKE | the push-apply SSH stage moves onto the generator, with a bounded, logged retry until the jump answers with the holder's pin |
| B-pre-1, B-pre-4c | TAKE | `## Operator Holds` |
| Host-key pin | TAKE | the file lands here; before ready, its fingerprint equals `SHA256:13Vgres8…` and the Terraform output |
| C2 | TAKE | T1 gate, R4 scope |
| C6 | TAKE | `ServerAliveInterval 15`, `ServerAliveCountMax 4` on every host; callers keep their own retry |
| EP-J | TAKE-adapted | J-a changes transport wording only (generator, forwards, pin); holder wording is J-b's |

## Hypotheses

The network-outage trigger (`SSH`) fires. J-a changes no network path while the holder is web-1. The facts below are what the new transport depends on, L3 first (checklist `plan-network-outage-checklist.md`).

1. **L3 runner side.** cloudflared's listener stays `127.0.0.1:2222`, now named the jump listener. In Terraform mode, web-1's public IPv4 `:22` is NATed to `2222` as today (the jump listener, R1), and web-2's to `127.0.0.1:2232` (the forward). GitHub-hosted runners allow `iptables -t nat` with sudo, which is in use today. [verified by reading; executed in the bridge run-body test with a stub iptables, and in the container rehearsal]
2. **L3 private net, holder web-1.** web-1 reaches `10.0.1.11:22` and `10.0.1.20:22`. Both are in use today, by the web-2 forward and by ADR-220's jump. [verified by today's runs] No self-hop (R1).
3. **L7 sshd.**
   - web-1: `AllowUsers root`, no `PermitOpen`, so `direct-tcpip` to web-2 and git-data is allowed, as today. [verified by reading `cloud-init.yml`'s `01-hardening.conf`]
   - The bastion half (`soleur-jump`, `restrict,port-forwarding`, `PermitOpen`) is exercised only by the container rehearsal in J-a; its live hypothesis is J-b's (R2).
4. **L7 key.** The CI key authenticates root on web-1 and web-2, and `soleur-jump` on the bastion (same public half, `bastion.tf` `jump_authorized_key`). [verified by reading]

### Network-Outage Deep-Dive (deepen-plan Phase 4.5)

| Layer | Status | Artifact | Gap |
| --- | --- | --- | --- |
| L3 firewall (runner side) | verified | `action.yml` cloudflared listener `127.0.0.1:2222` and its NAT step (today's precedent, unchanged port) | none |
| L3 private net, web-1 to web-2:22 and git-data:22 | verified by today's runs | push-apply's "SSH forward to web-2 through the web-1 bastion"; `git-data-cutover.yml` ProxyCommand through 10.0.1.10 | #12880's future git-data allowlist must admit the holder |
| L3 DNS/routing | not applicable | the jump is reached through the CF Access hostname by cloudflared; targets are private IPs | none |
| L7 TLS/proxy | verified (existing) | CF Access service token through cloudflared; the liveness gate (`check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN`) stays last | none |
| L7 sshd, web-1 | verified by reading | `cloud-init.yml` `01-hardening.conf`: `AllowUsers root`, no `PermitOpen`, so direct-tcpip is allowed as today | none |
| L7 sshd, bastion | container rehearsal only (R2) | B's template `bastion-cloud-init.yml` | live check is J-b's |

Tests and steps that pin port 2222 (each changes only if its step is replaced by `teardown.sh`):
- `git-data-cutover-access.test.sh`, the NAT `-D` row
- `workspaces-luks-{cutover,verify}` teardown blocks
- `apply-web-platform-infra.yml` teardown blocks
- `apply-deploy-pipeline-fix.yml` teardown block
- the web-2 forward steps (`root@127.0.0.1 -p 2222`, deleted)

## Technical Approach

### F1 — role map (`variables.tf`, `tunnel.tf`, `main.tf`)

- **The variable.** `variable "jump_holder" { type = string, default = "web-1" }`, with one cross-variable validation (T3): `var.jump_holder == "bastion" || contains(keys(var.web_hosts), var.jump_holder)`.
- **`web_hosts`.** Drop the `jump` attribute, its validation and its doc sentence. Add `!contains(keys(var.web_hosts), "bastion")`.
- **Locals in `tunnel.tf`**, beside their only Terraform reader:
  - `jump_role_private_ips = merge({ for k, h in var.web_hosts : k => h.private_ip }, { bastion = local.bastion_private_ip })`
  - `jump_holder_private_ip = local.jump_role_private_ips[var.jump_holder]`
- **`local.bastion_private_ip` stays a literal**, so the per-merge `-target` set gains no bastion resource (ADR-327 "Roles"). A suite row in `web-hosts-generic.test.sh` asserts that `bastion.tf` assigns it a quoted string literal and that it matches `10.0.1.70`.
- **The `ssh.` ingress.** `service = "ssh://${local.jump_holder_private_ip}:22"`, which renders `ssh://10.0.1.10:22`, byte-identical to today.
- **R12 precondition.** On `cloudflare_zero_trust_tunnel_cloudflared_config.web`:
  - Three locals (measured on Terraform 1.10.5 and 1.9.0 against fixtures with a description, a `# default = "bastion"` line, a `// default` line, a `validation` block, then `default`; a single-brace `[^}]*?` form stops at the validation block's `}` and never matches):

    ```hcl
    jump_holder_var_blocks = regexall("(?ms)^variable \"jump_holder\" \\{$(.*?)^\\}$", file("${path.module}/variables.tf"))
    jump_holder_defaults   = length(local.jump_holder_var_blocks) == 1 ? regexall("(?m)^  default[ \\t]*=[ \\t]*\"(bastion|web-[0-9]+)\"[ \\t]*$", local.jump_holder_var_blocks[0][0]) : []
    jump_holder_committed  = length(local.jump_holder_defaults) == 1 ? local.jump_holder_defaults[0][0] : ""
    ```

    It returns `""` (so the precondition fails) for two `jump_holder` blocks or a commented-only default, and ignores a nested `default`. The two-space indent anchor is the house `terraform fmt` shape; `terraform fmt -check` in CI keeps it.
  - condition `var.jump_holder == local.jump_holder_committed`
  - message: "jump_holder differs from the committed default; a TF_VAR_jump_holder override is refused (R12)". It never prints the value source.
  - A planted `TF_VAR_jump_holder`, from Doppler `prd_terraform` or the environment, fails every plan that includes the tunnel config, which is every per-merge plan.
- **`main.tf`.** `required_version = ">= 1.9"`.
- **New `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`** (mock providers, `command = plan`). Each row and its expected result:

  | Input | Expected |
  | --- | --- |
  | default | `local.jump_holder_private_ip == "10.0.1.10"`, ingress `ssh://10.0.1.10:22`; `local.jump_role_private_ips["bastion"] == "10.0.1.70"` and `["web-2"] == "10.0.1.11"` (the map the J-b flip indexes) |
  | `"web-9"` | `expect_failures = [var.jump_holder]` |
  | a `web_hosts` key `bastion` | `expect_failures = [var.web_hosts]` |
  | `jump_holder = "bastion"` or `"web-2"` with the committed default `web-1` (an override) | `expect_failures = [cloudflare_zero_trust_tunnel_cloudflared_config.web]` |

  No variable points the R12 regex at another file: such a variable would itself be a `TF_VAR_` override hole. The holder-indexing for a non-default value is proven by the map rows above plus J-b's own tftest after it edits the default.
- **The non-Terraform reader.** `scripts/lib/jump-holder.sh` provides `jump_holder_committed <repo-root>`.
  - It parses `default = "<v>"` inside `variable "jump_holder"` and validates `^(bastion|web-[0-9]+)$`.
  - It is a lexer, not a line grep: it skips `#` and `//` comment lines, refuses on two `jump_holder` blocks, and reads only the top-level `default` of that block.
  - A suite row feeds the same fixture files to this function and to the tftest's regex (the test extracts the pattern string from `tunnel.tf` and evaluates `regexall(<pattern>, file("<fixture>"))` with `terraform console` in a scratch module, so no production variable points the regex at another file) and requires the same answer or the same refusal (R12).

### F3/F4 — the generator and the bridge

**Generator** `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`. Its only caller is the bridge's generate step (R8).

```text
write-ssh-config.sh --holder <web-1|bastion> --ci-key <file> --out <file>
                    [--git-data-key <file> --git-data-pin <file>]
write-ssh-config.sh --print-jump-port
```

The jump port is the constant `2222` (today's cloudflared port, kept so the luks/git-data tests and comments that pin it stay true), defined once in the generator and read by the bridge from `write-ssh-config.sh --print-jump-port`.

- **One holder table**, the only place in the repo that maps a holder to its jump login:

| Holder | `Host jump` User | HostKeyAlias | HostKeyAlgorithms | Pin |
| --- | --- | --- | --- | --- |
| web-1 | root | web-1 | ecdsa-sha2-nistp256 | `apps/web-platform/infra/web-1-ssh-host-key.pub` |
| bastion | soleur-jump | bastion | ssh-ed25519 | `apps/web-platform/infra/bastion-ssh-host-key.pub` |

- **One target table.** Its keys must equal the `web_hosts` keys plus `git-data`; a suite row compares them with `variables.tf`'s default.

| Target | Address | User | Alias / algorithm | Pin | Identity |
| --- | --- | --- | --- | --- | --- |
| web-1 | 10.0.1.10 | root | web-1 / ECDSA | web-1 pin | CI key |
| web-2 | 10.0.1.11 | root | web-2 / ECDSA | web-2 pin | CI key |
| git-data | 10.0.1.20 | root | git-data / ED25519 | `--git-data-pin` | `--git-data-key`; with a pin and no key (the probe), the block sets `PreferredAuthentications none` and no `IdentityFile`, so no key is ever offered to git-data |

  A suite row cross-checks:
  - every address against `variables.tf` defaults, `git-data.tf` `local.git_data_private_ip` and `bastion.tf` `local.bastion_private_ip`
  - every alias and algorithm against the pin files' own algorithms
  - `root`/`soleur-jump` against `cloud-init.yml`'s `AllowUsers` and `bastion-cloud-init.yml`'s user
- **Emitted blocks, in this order:**
  1. **`Host jump <holder> <holder-ip>`** (R1 alias): `HostName 127.0.0.1`, `Port 2222`, the holder's `User`, alias, algorithm and pin. With holder web-1, `web-1` and `10.0.1.10` resolve here.
  2. **One `Host <t> <t-ip>` block per non-holder target**: `HostName <ip>`, `Port 22`, `User <user>`, `ProxyJump jump`.
  3. **A final `Host *` block** (so no unknown host falls through to defaults): `ProxyCommand none`, `KnownHostsCommand none`, `RemoteCommand none`, `LocalCommand none`, `StrictHostKeyChecking yes`, `BatchMode yes`. It sets no `IdentityFile`, `CertificateFile` or `HostKeyAlias`: identity files accumulate across matching blocks, so an identity in `Host *` would be offered to every host.

  Every `Host jump` and target block also sets:
  - `IdentityFile`, `IdentitiesOnly yes`, `BatchMode yes`
  - `StrictHostKeyChecking yes`, `UserKnownHostsFile <out>.known_hosts`, `GlobalKnownHostsFile /dev/null`, `UpdateHostKeys no`, `KnownHostsCommand none`
  - `HostKeyAlias`, `HostKeyAlgorithms`
  - `ForwardAgent no`, `PermitLocalCommand no`, `ControlPath none`, `CheckHostIP no`
  - `ServerAliveInterval 15`, `ServerAliveCountMax 4`, `ConnectTimeout 15`

  `ClearAllForwardings yes` goes on target blocks only. On `Host jump` it would also clear the Terraform-mode `-L` forwards (`ssh_config(5)`: "specified in the configuration files or on the command line").
- **Pins go through `write-known-hosts.sh`**, one call per alias into `<out>.known_hosts`. A refusal there fails the generator with nothing written. Paths must match `^/[A-Za-z0-9/_.-]+$`. Output mode is 0600.
- **The bastion pin is read only when the holder is the bastion**, so the draft's missing key line (T2) breaks nothing that runs today.

**Bridge** `action.yml`. New inputs `git-data-key` and `git-data-pin` (optional; both or neither). `server-ip` stays the mode switch: empty means Terraform mode; otherwise bash mode, where it must equal `10.0.1.10` (refused otherwise), names `WEB_HOST`, and resolves to `Host jump`. New step order; the liveness gate stays last (W5):

1. **Install cloudflared.** Unchanged.
2. **Pull the CF Access token.** Unchanged.
3. **Decode the CI key.**
   - Both modes now write the 0600 keyfile and append `CI_SSH_KEYFILE` to `$GITHUB_ENV` immediately.
   - Terraform mode still exports `TF_VAR_ci_ssh_private_key`.
4. **Resolve the holder and addresses.**
   - `jump_holder_committed`.
   - Terraform mode only: one `terraform console` expression, `jsonencode({for k, s in hcloud_server.web : k => s.ipv4_address})`, under the same doppler wrapper (R3).
   - Keys must equal the target table's web keys, and each value is validated as IPv4.
   - stderr is not printed.
   - This replaces `terraform output -raw server_ip` and the callers' web-2 reads.
5. **cloudflared** on `127.0.0.1:2222`. `CLOUDFLARED_PID` is appended to `$GITHUB_ENV` on the line after `&`.
6. **Generate** the config into `$RUNNER_TEMP/jump-ssh-config`, passing the git-data inputs when they are given.
7. **Jump up-check, bounded retry (R, R1, R7).**
   - Each attempt runs `ssh -F <cfg> -v -o PreferredAuthentications=none jump true </dev/null` and classifies it.
   - **`ok`:** exit 255, stderr carries `Host '<holder>' is known and matches the <ALG> host key` and the exact `<user>@127.0.0.1: Permission denied (` line, and no host-key failure text. This is the no-auth host-key check, the same function the probe uses (`scripts/lib/jump-dial.sh`, sourced by both).
   - **`hostkey_mismatch`:** `Host key verification failed` or `REMOTE HOST IDENTIFICATION HAS CHANGED`.
   - **`kex_closed`:** `Connection closed by` or `kex_exchange_identification` before a host key.
   - **`unreachable`:** `Connection refused`, a timeout, or no listener.
   - **Retry:** up to 6 attempts, 10 s apart. Each is logged as `jump_up attempt=<n> reason=<ok|hostkey_mismatch|kex_closed|unreachable> holder=<h>`, plus the last stderr line, reduced to the characters `[A-Za-z0-9 .:@'()=/_+-]` and printed after the fixed prefix `jump_up_stderr=` on the same line, so remote text (a server version string, a holder's login banner) cannot inject a `::` workflow command. The raw `-v` output goes to a 0600 file that teardown shreds and that is never echoed.
   - **On the final failure,** the step runs the liveness gate's check (`scripts/check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN`) before failing, so a dead CF Access token reads `jump_unreachable cause=cf_access_token_<verdict>` instead of a bare `jump_unreachable`.
   - **Named errors:**
     - `jump_hostkey_mismatch`: "ssh. lands on a host other than <holder>".
     - `jump_unreachable`.
     - `jump_kex_closed`.
8. **Terraform mode only:**
   - **Forward.** One `ssh -F <cfg> -N -o ExitOnForwardFailure=yes -L 127.0.0.1:<port>:<ip>:22 … jump`, one `-L` per non-holder web host: web-2 at `2232`; with holder bastion, also web-1 at `2231`.
     - `JUMP_FORWARD_PID` is appended to `$GITHUB_ENV` on the line after `&`.
     - A forward that fails to authenticate exits with `auth_denied`, logged.
   - **Per-forward check.** A bash `/dev/tcp/127.0.0.1/<port>` read must return a first line starting `SSH-2.0-` within 15 s. Otherwise `::error::forward_down target=<t> port=<p>`.
   - **NAT.** The holder's public IP `:22` goes to `2222`, and each non-holder web host's public IP `:22` goes to its forward port.
     - Each rule's `ip:port` is appended to `BRIDGE_NAT_RULES` in `$GITHUB_ENV` **before** its `iptables -A`, so a failure between them still tears it down.

   **Bash mode:** export `WEB_HOST_SSH=ssh -F <cfg>`, and `GIT_DATA_SSH=ssh -F <cfg>` when the git-data inputs are given. No NAT (T8).
9. **Liveness gate.** Unchanged, last.

- **Exports.**
  - Bash mode keeps exactly `{CI_SSH_KEYFILE, WEB_HOST_SSH}` beyond the common set, plus `GIT_DATA_SSH` when the git-data inputs are given (`git-data-cutover-access.test.sh` export-set row updated).
  - Terraform mode adds `CI_SSH_KEYFILE`, `JUMP_FORWARD_PID` and `BRIDGE_NAT_RULES`.
  - The header's OUTPUTS and HOST-KEY PIN CONTRACT sections are rewritten to match (learning 2026-07-18: a documented export the action never writes).
- **`teardown.sh` (T9).**
  - **Inputs.** It reads only `BRIDGE_NAT_RULES`, `JUMP_FORWARD_PID`, `CLOUDFLARED_PID`, `CI_SSH_KEYFILE` and `BRIDGE_SSH_CONFIG` (the bridge appends this one to `$GITHUB_ENV` in step 6), each one `-n` guarded. It sets `PATH=/usr/sbin:/usr/bin:/sbin:/bin` itself.
  - **Value checks.** Every value is checked against a full-string regex before the bridge writes it to `$GITHUB_ENV`, and again in teardown: NAT rules match `^([0-9]{1,3}\.){3}[0-9]{1,3}:22[0-9]{2}$` with each octet <= 255; PIDs match `^[0-9]+$`; paths match `^/[A-Za-z0-9/_.-]+$`. teardown kills a PID only if `/proc/<pid>/comm` is `ssh` or `cloudflared`, never uses sudo for kill, and logs `nat_rule_left=<rule>` on any failed `-D`.
  - **NAT rules.** For each listed rule it runs `iptables -C` and then `-D` only if the rule is present.
  - **Processes.** It kills the forward and logs its exit status (`forward_exit=<rc>`, and `forward_dropped_during_run` if it had already exited), then kills cloudflared.
  - **Files.** It shreds the keyfile, the generated config and the generated known_hosts, and tails `/tmp/cloudflared.log`.
  - **Exit.** Always 0; it is safe to run twice.
  - **Under `env -i`.** The git-data W13 teardown runs it under `env -i`, so that step passes these five variables, `PATH` and `HOME` explicitly. The old known_hosts shred name, `git-data-known-hosts`, is replaced by `${BRIDGE_SSH_CONFIG}.known_hosts`.

**Callers** (anchored on step `name:`):

- **`apply-web-platform-infra.yml`:**
  - delete the step "SSH forward to web-2 through the web-1 bastion"; its work is now step 8
  - "Terraform apply (SSH-provisioned resources, over the bridge)" becomes `terraform plan -out` over its target set, then `ci_key_rotation_gate`, then `terraform apply` of that plan (R4)
  - "Tear down cloudflared SSH bridge" and the vector_redeliver teardown call teardown.sh
- **`apply-deploy-pipeline-fix.yml`:** the same for its "SSH forward to web-2 through the web-1 bastion" and "Tear down cloudflared SSH bridge".
- **`git-data-cutover.yml`** (R8):
  - in both jobs, "Fetch git-data root key" moves before "CF Tunnel SSH bridge"
  - if that job gets the doppler CLI only from the bridge, the moved step first installs it with the pinned `DopplerHQ/cli-action` (same SHA as the job at the `DopplerHQ/cli-action@5351693…` pattern); the work phase checks each of the two jobs
  - the bridge gets `git-data-key`/`git-data-pin`; both "Write git-data ssh_config" steps are deleted
  - `GIT_DATA_SSH` comes from the bridge
  - "Tear down cloudflared SSH bridge" and "Tear down the SSH bridge and scratch (W13)" call teardown.sh
- **`workspaces-luks-{cutover,verify}.yml`:**
  - their `${WEB_HOST_SSH} "$WEB_HOST"` uses stay unchanged; `WEB_HOST=10.0.1.10` resolves to `Host jump`
  - the iptables `-D … --to-ports 2222` teardown blocks become teardown.sh
- **Script consumers** (`git-data-cutover.sh`, `workspaces-cutover.sh`) take `WEB_HOST_SSH`/`GIT_DATA_SSH` unchanged.
- **The ADR-220 D1a proof** `$WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10` keeps working: `10.0.1.10` is `Host jump`, which is a direct login to web-1, then direct-tcpip, exactly as today.
- **Push-apply's SSH stage is skipped when the CI-SSH token is absent** ("Check CI-SSH token presence (gates the SSH apply)"). In that case the generator does not run on that merge. The post-merge hold reads the stage's `jump_up` line, not only the run's colour.

### F5 — bastion pin, precondition, capture

- **The pin file** `apps/web-platform/infra/bastion-ssh-host-key.pub` has a `#` header (purpose, ADR-327, capture method, UTC date, source #12867 comment 7485856633), then one `ssh-ed25519` key line written by the capture. The draft carries the header only (T2). The header holds no fingerprint; the test computes it.
- **The pinned-key local in `bastion.tf`:**
  - `bastion_pinned_host_key = length(regexall("(?m)^ssh-ed25519 ", file(var.bastion_pin_path))) == 1 ? try(regexall("(?m)^ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}$", file(var.bastion_pin_path))[0], "") : ""`. Not `try(one(regexall(...)), "")`: `one([])` returns null, not an error, so `try` never falls back, and null against an unknown key reds every existing tftest run at plan (measured on 1.10.5 with the header-only draft pin). With `""`, a plan whose key is unknown defers, and a real plan (key in state) still fails until capture.
  - `var.bastion_pin_path` defaults to `"bastion-ssh-host-key.pub"` (a default cannot reference `path.module`; same pattern as `ssh_key_path`) with validation `can(regex("^(tests/fixtures/)?[a-z0-9-]+\\.pub$", var.bastion_pin_path))`, so tftests can point it at synthesized pins under `tests/fixtures/` and nothing can point it outside the module. A planted `TF_VAR_bastion_pin_path` gains nothing: the precondition still requires the file to equal the Terraform key, and the generator reads the committed path, not the variable.
- **The precondition on `hcloud_server.bastion`:**
  - condition `local.bastion_pinned_host_key == trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)`
  - message: "bastion-ssh-host-key.pub does not equal the Terraform host key: run `bash scripts/capture-bastion-host-key.sh --expect-fingerprint <published fingerprint>` (T2 hold)". It never prints a key.
  - The regex is the twin of `write-known-hosts.sh`'s ED25519 arm; a suite row compares them.
- **R11: before capture, the precondition is red on any plan that includes `hcloud_server.bastion`**: `infra-validation.yml`'s PR plan on this draft, and a full drift plan. That red is the hold; the PR body names it. `main` never sees it, because J-a cannot merge before capture.
- **R10: the replace route refuses key replacement.** `bastion_host_replace_gate` and its TOCTOU re-check refuse any plan JSON with `delete` or `create` on `tls_private_key.bastion_host_ssh`, recovery (`none`) included: "a replace never mints a host key; rotation is #13116's pin-first sequence". This runs before the destroy, so the precondition never has to fire after the old server is gone.
- **Birth.** A fresh birth mints a new key, which is unknown at plan. The precondition then defers to apply and fails there, after the key is created and before the server is. `bastion-host.md` gets the sequence: capture, pin PR, re-dispatch the birth. The birth gate allows the key as a no-op on the re-run (`bastion-host-birth-gate.sh` `key_touched`).
- **`scripts/capture-bastion-host-key.sh`** (+ `.test.sh`, synthesized keys):
  1. **Refusals.** It refuses when `CI` or `GITHUB_ACTIONS` is set, and refuses when `terraform init`'s backend is not configured, with the message "no state backend: run from a session with prd_terraform access".
  2. **Read.** It reads one `terraform console` expression, `tls_private_key.bastion_host_ssh.public_key_openssh`, through `scripts/lib/doppler-read.sh tf` (the R3 pattern: never `terraform state show`, which prints the whole resource), and refuses if the output holds `PRIVATE KEY` or is not exactly one `ssh-ed25519` line.
  3. **Extract and compare.** It extracts `public_key_openssh` and prints the three-way result: the `ssh-keygen -lf` fingerprint, `terraform output -raw bastion_ssh_host_key_fingerprint`, and `--expect-fingerprint`. It refuses unless all three are equal.
  4. **Write.** It runs the key through `write-known-hosts.sh` and writes the pin.
  5. **Next commands.** It prints: `bash apps/web-platform/infra/bastion-ssh-host-key.test.sh`, then `git add apps/web-platform/infra/bastion-ssh-host-key.pub && git commit`.
- **Pin-shape test** `apps/web-platform/infra/bastion-ssh-host-key.test.sh`: exactly one valid key line, whose `ssh-keygen -lf` equals the `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU` constant that the test cites with its source. RED on the draft by design, with "no key line".

### J-8 — verifier

- `verify-tunnel-ingress-origin.sh`: one console expression reads `jsonencode([local.jump_holder_private_ip, var.web_hosts["web-1"].private_ip, local.registry_endpoint])`. The rows become `deploy|http://${WEB1_IP}:9000`, `ssh|ssh://${JUMP_IP}:22` and `registry|…`. The `ssh` row's error text names the holder.
- **T5:** the Cloudflare read block moves into `scripts/lib/tunnel-config-read.sh` as `tunnel_config_read <out-json>`, with xtrace refusal, a token shape check, a stdin-config curl, and a non-zero exit on any failure.
  - The verifier's `::error::`/`echo` strings, as a set, are unchanged apart from the named `ssh`-row string.
  - Its exit codes are unchanged.
  - Its two existing suites run against the extracted helper.

### DR-1, R10 and C2 — `tests/scripts/lib/jump-holder-gate.sh`

- **`jump_holder_verdict <repo-root>`** prints one of `clear`, `bastion-committed`, `bastion-live` or `live-unreadable`.
  - The committed value comes from `jump_holder_committed`.
  - The live value comes from `tunnel_config_read`: the `ssh.` service is compared exactly to `ssh://10.0.1.70:22`, an address cross-checked against `local.bastion_private_ip`.
- **DR-1:** `bastion_replace_jump_refusal <pin>` in `bastion-host-replace-gate.sh`.
  - Pin `none` (recovery) returns 0 without a read.
  - Otherwise it refuses unless the verdict is `clear`, with `bastion_replace_jump_refusal: ABORT — <verdict> … NOTHING HAS BEEN DESTROYED.`
  - It is called in `bastion-host-replace.yml`'s plan step after `bastion_host_replace_gate`, and again in its TOCTOU step.
- **R10:** `bastion_host_replace_gate` gains the host-key refusal above. Its row lives in `test-bastion-host-replace-gate.sh`.
- **R6:** `test-bastion-host-replace-workflow.sh` gains one row: the file stays `on: workflow_call` only, its only caller is `apply-web-platform-infra.yml`'s `bastion_host_replace` job, and that workflow declares `group: terraform-apply-web-platform-host` at workflow level (every job inherits it; the replace file itself declares no concurrency).
- **C2 (R4):** `ci_key_rotation_gate <plan.json>`.
  - If the plan has no `delete`/`create` on any instance of `tls_private_key.ci_ssh`, it returns 0 **without** a live read, so ordinary merges gain no Cloudflare dependency.
  - Otherwise it refuses unless the verdict is `clear`.
  - It runs on `terraform show -json <saved plan>` before every `terraform apply` whose working directory is `apps/web-platform/infra`, in every workflow.
  - An apply site without a saved plan is converted to `plan -out`, gate, then `apply <plan>`. The work phase lists every converted site in `ja-evidence.md`.
- **Runbook commands.** `ci-ssh-key.tf`'s rotation comment and `bastion-host.md` name the gate's runnable command first: `terraform -chdir=apps/web-platform/infra show -json tfplan > plan.json && bash -c 'source tests/scripts/lib/jump-holder-gate.sh && ci_key_rotation_gate plan.json'`. The order is drain, rotate, replace, flip back.
- **Sweeps.** These are rows in `tests/scripts/test-jump-holder-gate.sh`, over every `.github/workflows/*.yml`:
  - every workflow whose text holds `-replace=` with `hcloud_server.bastion` or `tls_private_key.bastion_host_ssh`, or that sources `bastion-host-replace-gate.sh`, calls `bastion_replace_jump_refusal` before its apply step
  - every `terraform apply` step of this root is preceded, in the same job, by a `ci_key_rotation_gate` call on the plan it applies

  #13116's route reds until it calls DR-1. A comment on #13116 says so, and states the R10 refusal (posted at ship).

### F6 — `jump-dial-probe.yml` and `apps/web-platform/infra/scripts/jump-dial-probe.sh`

- **Workflow shape.**
  - `on: workflow_dispatch` only, with no inputs; job `if: github.ref == 'refs/heads/main'`. That `if` is advisory: a dispatch with `--ref <branch>` runs that branch's copy of the file. The probe's secret reach (CI key, CF Access token, a public pin) is the same as every existing bridge caller, none of which has a protected `environment:`; that cross-workflow gap is filed as its own issue at ship, not widened here.
  - `permissions: contents: read`; `concurrency: jump-dial-probe` (no cancel); pinned checkout.
  - The bridge runs in bash mode (`server-ip: 10.0.1.10`, with only the `git-data-pin` input from `GIT_DATA_SSH_HOST_KEY`; the probe never fetches the git-data root key, because it logs in to no target), then the probe script, then an `if: always()` teardown.sh.
  - The security shape (environment, secrets, runner) mirrors `workspaces-luks-verify.yml`'s read-only job.
- **Order.** `jump` first; then each non-holder target from the generated config (holder web-1: web-2, git-data). If the jump does not pass, the targets are not tried, and each prints `hostkey=skipped`.
- **Per host.**
  - **Banner (targets only):** `ssh -F <cfg> -W <ip>:22 jump </dev/null`; the first stdout line starts `SSH-2.0-`.
  - **Host key:** the shared `jump_dial_check <alias>` from `scripts/lib/jump-dial.sh`, which is the up-check's function. It runs `ssh -F <cfg> -v -o PreferredAuthentications=none <alias> true </dev/null`.
    - **ok:** exit 255, stderr holds `Host '<alias>' is known and matches the <ALG> host key` for that exact alias, and the exact `<user>@<hostname>: Permission denied (` line for that target's user and HostName.
    - **mismatch:** any host-key failure text.
    - **jump_refused:** a jump-hop failure, i.e. stderr lines that name `127.0.0.1` or the jump alias, which are attributed to the jump, not to the target.
    - **unreachable:** otherwise.
  - No identity is offered to the target. The jump authenticates with the CI key as usual, because ProxyJump's child ssh does not inherit command-line `-o`.
- **Output.** One line per host, then a verdict, also written to `$GITHUB_STEP_SUMMARY`:
  - `SOLEUR_JUMP_DIAL v=1 holder=<h> target=jump banner=n/a hostkey=<ok|mismatch|unreachable|kex_closed>`
  - `SOLEUR_JUMP_DIAL v=1 holder=<h> target=<t> banner=<ok|absent|skipped> hostkey=<ok|mismatch|jump_refused|unreachable|skipped>`
  - `SOLEUR_JUMP_DIAL v=1 holder=<h> verdict=<PASS|FAIL> targets=<n> ok=<n>`, where `targets` counts `jump` plus the targets

  FAIL exits 1, and `targets=0` is FAIL.

### Docs

- **ADR-327 addendum** "2026-12-07 (#12867 jump PR, J-a)", status adopting until J-b merges, appended after the last addendum present at merge. It covers:
  - the four-PR split
  - `jump_holder`, the role map and the R12 precondition
  - the generator, its one holder table and the alias rule (R1)
  - the pin, its capture and R10
  - DR-1 and C2 (R4)
  - the probe's holder arm and its owner-only dispatch
  - T7, and R2's move of the bastion rehearsal to J-b
- **Ledger rows** (bash callers, Terraform connection blocks, git-data): `enforced_at` names the generator, the forwards and teardown.sh. The holder text stays "web-1" (J-b's job). No new row (R2).
- **C4 `model.c4`:** the `github -> tunnel` transport sentence and the `github -> gitDataStore` text (the generator) are edited on the existing edges. No new edge or element.
- **Runbook** `knowledge-base/engineering/operations/runbooks/bastion-host.md`:
  - CI-key rotation order with the C2 gate command
  - pin capture
  - birth and the pin
  - the R10 refusal
  - the J-a revert recipe rehearsed in Phase 5

## Implementation Phases

1. **Measure first.** Record in `knowledge-base/project/specs/feat-one-shot-12867-jump-a/ja-evidence.md` a local container rehearsal:
   - **Setup:** `ubuntu:24.04` with `openssh-server`, three containers on one docker network standing in for web-1, web-2 and git-data, plus a `soleur-jump`-shaped container (`restrict,port-forwarding`, `PermitOpen`). Host and client keys are synthesized. A local `socat` plays cloudflared on `127.0.0.1:2222`.
   - **Run:** the action's real `run:` bodies (steps 4 to 8, with `terraform console` stubbed to return the containers' addresses, and iptables in a network namespace), then teardown.sh twice, for holder web-1 and for holder bastion.
   - **Record:**
     - `ssh -G` per host
     - the up-check `ok` line
     - the D1a banner through `jump`
     - the forwards' `/dev/tcp` banners
     - teardown's `forward_exit`
     - a second teardown that deletes nothing
   - No production host is touched.
2. **RED.** Each Guard's mutation rows are committed rows of its suite, and each runs red against the mutated input inside the suite. The rows to write:
   - `write-ssh-config.test.sh`, `teardown.test.sh`, `bridge-run-bodies.test.sh`
   - `jump-holder-role.tftest.hcl`
   - `test-jump-holder-gate.sh`
   - the `test-no-tofu-ssh.sh` second arm and census
   - the pin-shape test, the capture test, `jump-dial-probe.test.sh`
   - the verifier tests
3. **GREEN**, in this order:
   1. F1 (Terraform, tftest, census edits)
   2. the generator
   3. the bridge and teardown
   4. the callers
   5. the verifier and the T5 helper
   6. the pin file header, the precondition and the capture
   7. DR-1, R10 and C2, with the apply-site conversion
   8. the probe

   Register every new suite in `scripts/test-all.sh` with one `run_suite` line each.
4. **Full battery** (learning 2026-12-03). Each run is detached, with output and exit code written to files under the scratchpad, and the exit-code file is read afterwards:
   - `bash scripts/test-all.sh`
   - `bash apps/web-platform/infra/run-registered-suites.sh`
   - `bash scripts/lint-orphan-test-suites.sh`
   - `cd apps/web-platform && npx vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`
   - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
   - `bash apps/web-platform/infra/registry-render-delta.test.sh`

   Fix every census hit.
5. **Docs and revert rehearsal.**
   - **Docs:** the ADR-327 addendum; the ledger (lint with `python3 scripts/lint-encryption-posture.py`); C4 (vitest, plus `bash plugins/soleur/test/c4-count-parity.test.sh`); the runbook.
   - **Revert rehearsal:** in a scratch worktree, `git revert --no-commit` the J-a commits, then run the bridge, workflow and tftest suites. The resulting recipe goes into `bastion-host.md`.
6. **Rebase check.** If J-log #13671 merged first:
   - rebase
   - re-run `test-bastion-host-replace-workflow.sh`, `terraform-target-parity.test.ts`, `lint-encryption-posture.py`, the C4 tests and both tftests
   - confirm that the J-a diff of `bastion.tf` adds only the local, the variable and the precondition
7. **Draft PR body.** First lines:
   > "Merging fires apply-web-platform-infra.yml (push-apply: the tunnel config renders the same `ssh://10.0.1.10:22`; the bastion is outside `-target`), and its SSH stage runs on the new generator. It also wakes registry-host-replace-dispatch.yml (variables.tf), whose render-delta gate sees no registry render change. No bastion mutation, no caller moves, no new CI SSH destination."

   The body also includes:
   - `Ref #12867`
   - the RED pin-shape test and the red `infra-validation` bastion plan as the capture hold (R11)
   - T7's supersession
   - R2's move to J-b
   - the decision-challenges rows
   - a note that push-apply's SSH stage is skipped when the CI-SSH token is absent

## Files to Create

- `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`
- `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh`
- `.github/actions/cf-tunnel-ssh-bridge/teardown.sh`
- `.github/actions/cf-tunnel-ssh-bridge/teardown.test.sh`
- `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (executes the action's `run:` bodies with argv-logging stubs)
- `.github/workflows/jump-dial-probe.yml`
- `apps/web-platform/infra/scripts/jump-dial-probe.sh`
- `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`
- `apps/web-platform/infra/bastion-ssh-host-key.pub`
- `apps/web-platform/infra/bastion-ssh-host-key.test.sh`
- `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`
- `scripts/capture-bastion-host-key.sh`
- `scripts/capture-bastion-host-key.test.sh`
- `scripts/lib/jump-holder.sh`
- `scripts/lib/jump-dial.sh` (the shared no-auth host-key check)
- `scripts/lib/tunnel-config-read.sh`
- `tests/scripts/lib/jump-holder-gate.sh`
- `tests/scripts/test-jump-holder-gate.sh`
- `knowledge-base/project/specs/feat-one-shot-12867-jump-a/ja-evidence.md`

## Files to Edit

- `apps/web-platform/infra/variables.tf` (jump_holder and bastion_pin_path variables; drop `jump`; no key `bastion`)
- `apps/web-platform/infra/tunnel.tf` (role map locals, `ssh.` service, R12 precondition, the comment beside the ingress)
- `apps/web-platform/infra/main.tf` (`required_version`)
- `apps/web-platform/infra/bastion.tf` (pinned-key local, precondition)
- `apps/web-platform/infra/ci-ssh-key.tf` (rotation comment names the C2 gate)
- `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl` (drop `jump = true` from four fixtures)
- `apps/web-platform/infra/web-hosts-generic.test.sh` (the `jump` expression, fixtures, refusal rows, the bastion-literal row)
- `apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh` (ssh exemption)
- `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` (holder address; T5 helper)
- `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh` (holder fixtures)
- `apps/web-platform/infra/git-data-cutover-access.test.sh` (WEB_HOST_SSH, GIT_DATA_SSH, export set, ssh_config rows)
- `apps/web-platform/infra/workspaces-luks-cutover-workflow.test.sh`, `workspaces-luks-verify-workflow.test.sh` (teardown, WEB_HOST_SSH)
- `.github/actions/cf-tunnel-ssh-bridge/action.yml`
- `.github/workflows/apply-web-platform-infra.yml` (web-2 forward step removed; SSH-stage apply on a saved plan; C2 gate before every apply of this root; teardowns)
- `.github/workflows/apply-deploy-pipeline-fix.yml` (web-2 forward step removed; C2 gate; teardown)
- `.github/workflows/git-data-cutover.yml` (fetch before bridge; bridge git-data inputs; ssh_config steps removed; two teardowns)
- `.github/workflows/workspaces-luks-cutover.yml`, `.github/workflows/workspaces-luks-verify.yml` (teardowns)
- `.github/workflows/bastion-host-replace.yml` (DR-1 in the plan and TOCTOU steps)
- the other workflows that run `terraform apply` on this root (`scheduled-terraform-drift.yml`, `cf-lb-overlay.yml`, `bastion-host-create.yml`, `apply-git-data-root-key.yml`, `git-data-rung2-rehearsal.yml`, `inngest-provision-rehearsal.yml`, `bastion-host-replace.yml`), each listed in `ja-evidence.md` with its gate call (R4)
- `tests/scripts/lib/bastion-host-replace-gate.sh` (`bastion_replace_jump_refusal`; R10)
- `tests/scripts/test-bastion-host-replace-workflow.sh` (R6 row), `tests/scripts/test-bastion-host-replace-gate.sh` (R10 rows)
- `tests/scripts/test-no-tofu-ssh.sh` (second pattern arm, role-field census, teardown sweep, PROPERTY header), `tests/scripts/test-no-tofu-ssh-mutation.sh`, `tests/scripts/test-vector-redeliver-wiring.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, and any other census suite the Phase 4 run names
- `scripts/test-all.sh` (one `run_suite` line per new suite)
- `scripts/check-cloudflare-token-drift.test.sh`, `scripts/cf-tunnel-liveness-gate-mutations.test.sh` (step list; gate still last)
- `plugins/soleur/test/terraform-target-parity.test.ts` (new files, if its census reads them)
- `scripts/encryption-posture-ledger.json` (three existing rows)
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`

**Not edited** (HARD SCOPE):
- `ci.yml`'s bubblewrap/socat apt step
- the inngest host-replace window
- ADR-327's 2026-12-07 re-read text
- `.mcp.json` in the bare repo root
- web-1's `cloud-init.yml` `01-hardening.conf` and `terraform_data.root_authorized_keys` (J-4)

## Open Code-Review Overlap

2 open scope-outs touch these files (checked 2026-12-07 against open `code-review` issues):

- #13542 (follow-ups from the #13382 review: webhook dual-secret, Access pair holders) names `apply-deploy-pipeline-fix.yml`. **Acknowledge**: it concerns webhook secret delivery, not the SSH transport.
- #7098 (audit `run:` bodies whose `set` omits `-e`) names `apply-web-platform-infra.yml`. **Acknowledge**: J-a's new and edited `run:` bodies use `set -euo pipefail` (or an explicit, commented `set +e`); the audit stays its own cycle.

## User-Brand Impact

**If this lands broken, the user experiences:**
- The next merge's push-apply cannot reach web-1 or web-2, so SSH-delivered fixes stop landing until a revert. These include the disk and resource monitors, the egress gateway, the kernel marker and the deploy pipeline fix.
- The LUKS verify, the git-data cutover and the deploy-pipeline fix cannot run.
- The `vector_redeliver` arm, which delivers only to web-1, also stops while web-2 is down or refuses the CI key: the bridge forwards and logs in to every non-holder web host before any NAT. A `vector.toml` fix (for example to its PII redaction) then waits for web-2 (runbooks/vector-redeliver.md).
- The web app keeps serving: no host, tunnel route or app container changes.
- A broken DR-1, R10 or C2 either blocks a needed bastion replace or CI-key rotation (fail-closed, visible as a named ABORT), or, if it is vacuous, lets a later rotation or replace cut CI off from every host once the bastion holds the jump.
- A wrong R12 regex would red every per-merge plan, again fail-closed.

**If this leaks, the user's data is exposed via:** the jump path reaches git-data:22, the store holding every user's repositories. A generator that accepted an unpinned or wrong key on any hop would let an adversary at the Cloudflare edge or on the private net sit in the middle of root SSH to git-data. The pin file is a public key, and the probe authenticates to no target.

**Brand-survival threshold:** single-user incident.

CPO sign-off: carried from #12867's B and the governing plan (same threshold, same path, no new user-facing surface). `user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: SOLEUR_JUMP_DIAL v=1 holder=<h> verdict=PASS in the jump-dial-probe.yml run log and step summary; plus the bridge's jump_up attempt=<n> reason=ok holder=<h> line in every bridge-using run
  cadence: the probe on each owner dispatch; jump_up on every bridge-using run (each merge's push-apply SSH stage, unless the CI-SSH token gate skips it)
  alert_target: a failed GitHub Actions run (apply-web-platform-infra.yml's existing failure path; the probe's red run, read by the dispatching session with gh run watch --exit-status)
  configured_in: .github/workflows/jump-dial-probe.yml, .github/actions/cf-tunnel-ssh-bridge/action.yml
error_reporting:
  destination: named ::error:: annotations in the GitHub Actions run (jump_hostkey_mismatch, jump_unreachable cause=..., jump_kex_closed, forward_down target=<t> port=<p>, auth_denied, pin_refused, bastion_replace_jump_refusal ABORT, bastion host-key replace refusal, ci_key_rotation_gate ABORT, the R12 precondition)
  fail_loud: every refusal exits non-zero before any terraform apply or destroy; the liveness gate stays the action's last step
failure_modes:
  - mode: ssh. lands on a host other than the committed holder
    detection: the jump hop's host-key verification fails; bridge prints jump_up reason=hostkey_mismatch per attempt, then jump_hostkey_mismatch
    alert_route: the run goes red; push-apply red means the rehearsed revert PR
  - mode: the CF Access token is dead, so the jump never answers
    detection: jump_up reason=unreachable|kex_closed per attempt, then jump_unreachable cause=cf_access_token_<verdict> from the liveness check run before the final failure
    alert_route: red run naming the token, not the holder
  - mode: the web-2 forward fails or drops
    detection: forward_down target=web-2 port=2232 from the /dev/tcp banner check before any terraform step; teardown logs forward_exit and forward_dropped_during_run
    alert_route: red push-apply run; rerun
  - mode: a planted TF_VAR_jump_holder
    detection: the R12 precondition on the tunnel config fails the plan
    alert_route: red per-merge plan
  - mode: a bastion replace attempted while the bastion holds the jump, or the live read fails
    detection: bastion_replace_jump_refusal ABORT line in bastion-host-replace.yml's plan or TOCTOU step
    alert_route: the dispatching session reads the red run; nothing destroyed
  - mode: a replace plan that would mint a new bastion host key
    detection: bastion_host_replace_gate refusal (R10) at plan and TOCTOU
    alert_route: red run; nothing destroyed
  - mode: CI-key rotation planned while the bastion holds the jump
    detection: ci_key_rotation_gate ABORT line before the apply of that plan, in whichever workflow
    alert_route: red run, nothing applied
  - mode: the bastion pin is missing or differs from the Terraform key
    detection: bastion-ssh-host-key.test.sh red in PR CI; the hcloud_server.bastion precondition refuses any bastion plan, naming the capture script
    alert_route: PR checks; the replace run's plan step; the daily drift run
logs:
  where: GitHub Actions run logs and step summaries (jump-dial-probe.yml, apply-web-platform-infra.yml, bastion-host-replace.yml)
  retention: 90 days (repository Actions log retention)
discoverability_test:
  command: grep -m1 -o "SOLEUR_JUMP_DIAL v=1" apps/web-platform/infra/scripts/jump-dial-probe.sh
  expected_output: "SOLEUR_JUMP_DIAL v=1"
```

Layer citations (`hr-observability-layer-citation`): every signal above is GitHub Actions (run log, step summary, run status). No Sentry or Better Stack surface is added; J-a's code runs only on CI runners and on the operator's session (the capture).

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/variables.tf` (two variables), `tunnel.tf` (locals and a precondition), `main.tf`, `bastion.tf` (a local and a precondition), and `ci-ssh-key.tf` (a comment). No provider change, no new resource, no new secret, no new `TF_VAR` read from a store.

### Apply path

**The per-merge push-apply.**
- The tunnel config renders the same `ssh://10.0.1.10:22`, so its plan is a no-op on `cloudflare_zero_trust_tunnel_cloudflared_config`, and the R12 precondition passes.
- The bastion is outside `-target`, so the bastion precondition is first evaluated in CI by `infra-validation.yml`'s full PR plan on this draft. It is red until capture (R11), then by the drift job and the next bastion-targeted plan.
- No replace, no downtime.
- The SSH stage of that same push-apply is the first live run of the generator (R).

### Host fan-out

No new `terraform_data` provisioner. The existing web-2 resources keep `host = web-2's public IP`; the bridge's second NAT rule carries them, replacing the callers' own web-2 forward.

### Distinctness / drift safeguards

The precondition compares the pin to state, and the pin-shape test compares it to the published fingerprint, so the file can drift from neither. `bastion-jump-inputs.lock` does not move, because no bastion user_data input changes.

### Vendor-tier reality check

None: no vendor resource is added.

## Encryption Posture

```yaml
at_rest:
  - store: Terraform state in R2 (existing), read by scripts/capture-bastion-host-key.sh
    mechanism: R2 server-side encryption, unchanged by this PR
    evidence: scripts/encryption-posture-ledger.json existing R2 state row
    defends_against: nothing new; the capture reads one public attribute with Terraform's sensitive redaction on, and refuses output holding PRIVATE KEY
    does_not_defend: a reader of state holds the bastion's private host key (the existing ADR-327 residual)
    disclosed_as: existing ledger row
    live_verification: the capture's three-way fingerprint check
in_transit:
  - connection: GitHub Actions runner -> jump holder sshd (web-1 today) through the CF tunnel, generator Host jump
    tls: SSH-2 inside Cloudflare-verified TLS; the holder authenticated by its committed pin (web-1 ECDSA P-256; bastion ED25519 after J-b)
    cert_verification: on
    does_not_defend: a compromised holder; a stolen CI key plus a CF Access service token
    disclosed_as: existing bash-caller ledger row (enforced_at rewritten)
  - connection: GitHub Actions runner -> web-2 and git-data sshd, nested in the jump session (ProxyJump or the Terraform-mode -L forward)
    tls: SSH-2 end to end per target, each target authenticated by its own pin, inside the jump session
    cert_verification: on
    does_not_defend: a compromised jump holder can deny or observe traffic metadata, not decrypt the nested session
    disclosed_as: existing Terraform connection-block and git-data ledger rows (enforced_at rewritten)
  - connection: bastion-host-replace.yml and every C2-gated apply -> Cloudflare API (tunnel config read, DR-1 and C2, only when the plan touches the gated key)
    tls: HTTPS, curl with default CA verification (the verifier's existing read, T5)
    cert_verification: on
    does_not_defend: a Cloudflare-side lie about the config (the probe's pin check is the counterpart)
    disclosed_as: existing verifier ledger coverage
```

## Task Design

Detection fires: J-a creates `.github/workflows/jump-dial-probe.yml`.

```yaml
tasks:
  - task: jump-dial-probe
    trigger: workflow_dispatch on main only (owner's typed go for each dispatch, ADR-327 owner-only list)
    services: reads Doppler prd_terraform (CI key, CF Access token), the git-data key and GIT_DATA_SSH_HOST_KEY; dials ssh. through the CF tunnel; authenticates to the jump holder only; writes only its run log and step summary
    next: nothing
    human_reentry: the owner dispatches it; cancel the run to stop it; it holds no lock and writes no state
    dedupe: read-only and idempotent by construction (no write, no flag, no ticket); concurrency group jump-dial-probe without cancel-in-progress keeps two dials from overlapping
    source_dedupe: not a ticket source
```

## Guard Contract

### Guard 1 — generator resolved values (`write-ssh-config.test.sh`)

**Property.** For each holder in {web-1, bastion}, and for each host row the test lists with its expected values, `ssh -G -F <generated> <host>` resolves the following.

**On every host:**
- `stricthostkeychecking true`
- that host's own `user`, `hostkeyalias` and `hostkeyalgorithms`
- `userknownhostsfile` = the generated known_hosts
- `globalknownhostsfile /dev/null`, `updatehostkeys false`
- exactly one `identityfile`, equal to that host's key
- `forwardagent no`, `permitlocalcommand no`

**Deny list:** `proxycommand`, `localcommand`, `remotecommand` and `knownhostscommand` resolve to `none` or are absent.

**By host class:**
- `jump` and its holder aliases: no `proxyjump`, `port 2222`, `hostname 127.0.0.1`, `clearallforwardings no`.
- Each non-holder target: `proxyjump jump`, `port 22`, `clearallforwardings yes`.

**The known_hosts** holds exactly one line per alias, and that line's key equals the committed pin.

The expected rows are:

| Holder | Rows |
| --- | --- |
| web-1 | `jump`, `web-1`, `10.0.1.10` (jump class); `web-2`, `10.0.1.11`, `git-data`, `10.0.1.20` (target class) |
| bastion | `jump`, `bastion`, `10.0.1.70` (jump class); `web-1`, `10.0.1.10`, `web-2`, `10.0.1.11`, `git-data`, `10.0.1.20` (target class) |

**Assembly.** The generator's single holder table, single target table and single emit function. The bridge's generate step is its only caller (R8); Guard 2 keeps every other site out. The test asserts that the set of `Host` patterns parsed from the output equals the listed rows exactly, with no extra and no missing patterns.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | the dispatch: the emit function writes no Host blocks | "Host patterns parsed != listed rows" (zero parsed) |
| 2 | holder bastion keeps `HostKeyAlgorithms ecdsa-sha2-nistp256` on `jump` | resolved-algorithm row for (bastion, jump) |
| 3 | a second `Host web-1` block appended after the compliant first, adding an `IdentityFile` line naming a second key (a path under the runner home's ssh directory) (first-match lets a later block add to an accumulating option) | "exactly one identityfile" row |
| 4 | a later `Host web-2` block adds `RemoteCommand sh` | deny-list row |
| 5 | `ProxyJump jump` dropped from `web-2` only, after a compliant `git-data` | per-host proxyjump row |
| 6 | `ClearAllForwardings yes` on `Host jump` | jump-class `clearallforwardings no` row |
| 7 | `User root` missing from target blocks (falls back to the runner user) | per-host user row |
| 8 | the known_hosts gets web-2's key under alias web-1 | per-alias key-equals-pin compare |
| 9 | pin-only git-data (no key) emits `IdentityFile` from `Host *` or drops `PreferredAuthentications none` | pin-only row: `preferredauthentications none` and no configured identity |

**Harness rows.**
- Replace `ssh` on PATH with a stub that prints nothing for `-G`: the suite must fail, not pass with zero rows.
- One row runs the real `write-known-hosts.sh` and the real `ssh -G`.
- Must-PASS: holder bastion with a different synthesized ED25519 pin.

**Anchor.** Pins are compared against the pin files read at test time (synthesized for the bastion), not a stored hash; moving a pin is a reviewed diff to that file.

### Guard 2 — no raw dial outside the generator, and no role field (`test-no-tofu-ssh.sh` second arm and census)

**Property.** Outside the generator, `teardown.sh`, `scripts/lib/jump-dial.sh` and the arm's exact-count allow-list, no tracked file in the universe carries any of:
- `-W 10.0.1.N:22`
- `HostKeyAlias[= ](../web-1|web-2|bastion|git-data)`
- `ProxyJump` or `ProxyCommand`
- `root@127.0.0.1`
- a `--to-ports 22NN` NAT
- a command-line override of the pin: `StrictHostKeyChecking=(no|accept-new|off)`, `UserKnownHostsFile=`, `GlobalKnownHostsFile=`, `HostKeyAlgorithms=`, `KnownHostsCommand=`, or `-J ` (zero allowed hits; a `-o` beats every config block)

A census arm with zero allowed hits finds no `jump *= *(true|false)` or `h.jump` in any `*.tf`, `*.tftest.hcl` or `*.test.sh`. The census's own fixtures are built by concatenation, and the named refusal rows in `web-hosts-generic.test.sh` are excluded by name.

**Assembly.**
- The universe is `test-no-tofu-ssh.sh`'s existing one, `git ls-files` minus explicit exclusions (`knowledge-base/`, `*.md`, test files that build literals by concatenation). It is not hand-listed roots.
- One pattern list per arm, counted per file.
- The baseline is the table in `### Relevant files`; the work phase writes the post-J-a counts into the allow-list.

**Mutation matrix** (rows in `test-no-tofu-ssh-mutation.sh`).

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | add `-o HostKeyAlias=web-1` to a workflow step | the per-file count |
| 2 | a compliant first file, then `-W 10.0.1.11:22` in a second script | second-file hit |
| 3 | an allow-list entry whose file no longer matches | zero-hit entry is RED |
| 4 | `jump = true` added back to a tftest fixture | the role-field census |
| 5 | the dispatch: the universe enumerates zero files | "0 files scanned" floor |

**Harness rows.**
- A fixture tree with one planted literal per pattern must go red once per pattern.
- A tree whose only hit is inside the generator path must PASS.

**Anchor.** The allow-list lives in the test with exact counts and is reviewed under CODEOWNERS (existing anchoring).

### Guard 3 — the bastion pin precondition (`jump-holder-role.tftest.hcl` pin runs, `bastion-ssh-host-key.test.sh`)

**Property.** No plan that includes `hcloud_server.bastion` passes unless the pin file holds exactly one ED25519 key line equal to `trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)`. The committed file's fingerprint equals the published `SHA256:13Vgres8…`.

**Assembly.**
- One local, `bastion_pinned_host_key`, reading `var.bastion_pin_path`.
- One precondition on `hcloud_server.bastion`.
- The pin-shape test.
- The regex twin of `write-known-hosts.sh`'s ED25519 arm.
- The tftest pin runs use `command = apply` with `plan_options { target = [hcloud_server.bastion] }`, mock providers, `override_resource` on `tls_private_key.bastion_host_ssh` giving a synthesized public key, and `mock_resource` id defaults (`"1"`) for the hcloud network, server, firewall, ssh_key, placement_group and volume (a random mocked `hcloud_network.private.id` is not a number, and a whole-root apply hits remote-exec provisioners). On 1.10.5 an override is unknown at plan and `override_during` does not exist (it arrives in 1.11.0), so `command = plan` cannot fire the precondition. **Run order:** the mismatch `apply` (expecting failure) runs first; once a matching apply has written the key to state, later runs can be `command = plan`. Measured 3/3 passing on 1.10.5 in a scratch copy of the root.
- `var.bastion_pin_path` points at synthesized pin fixtures the harness writes under `apps/web-platform/infra/tests/fixtures/` (git-ignored, generated at test time).

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | pin holds a different valid ED25519 key | tftest `expect_failures = [hcloud_server.bastion]` |
| 2 | a compliant key line, then a second key line | `one()` fails, precondition refuses; pin-shape count row |
| 3 | key line with a trailing comment | regex refuses; pin-shape row |
| 4 | the precondition's condition becomes `true` | run 1 (different key, `expect_failures`) goes red because nothing failed |
| 5 | the committed key line is substituted with another valid key | pin-shape test's fingerprint-equals-cited-constant row |

**Harness rows.**
- Must-PASS: the matching synthesized key with an extra `#` header line.
- Removing the `override_resource` makes the tftest error, not pass.

**Anchor.** The published fingerprint comes from outside the commit (#12867 comment 7485856633 and the replace run's `record_pin` notice), so one diff cannot move both the key and its witness unseen.

### Guard 4 — DR-1 and R10 (`test-jump-holder-gate.sh`, `test-bastion-host-replace-gate.sh`)

**Property.** A `bastion-host-replace` run with a server-id pin passes neither its plan step nor its TOCTOU step unless all of these hold:
- the committed holder is not `bastion`
- the live `ssh.` service is not `ssh://10.0.1.70:22`
- the live read succeeded

Recovery (`none`) is exempt from those three conditions. No run passes, recovery included, while its plan deletes or creates `tls_private_key.bastion_host_ssh`. Every workflow that replaces a bastion address calls DR-1 before its apply.

**Assembly.**
- `jump_holder_verdict` (one function, two inputs) and `bastion_replace_jump_refusal`.
- The R10 arm in `bastion_host_replace_gate`.
- The two call sites in `bastion-host-replace.yml`.
- The sweep over every workflow under `.github/workflows/`.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | committed `web-1`, live `ssh://10.0.1.70:22` | refusal expected, `bastion-live` |
| 2 | tunnel read exits non-zero | refusal expected, `live-unreadable` |
| 3 | committed `bastion`, read never attempted | refusal expected without a read |
| 4 | reorder: the call moves after the apply step | sweep's step-order row |
| 5 | a second workflow with `-replace='hcloud_server.bastion'` and no call | sweep row |
| 6 | the dispatch: the verdict function prints nothing | empty verdict refuses |
| 7 | recovery plan (`none`) that also creates `tls_private_key.bastion_host_ssh` | R10 refusal |

**Harness rows.**
- Stub `tunnel_config_read` with a fixture JSON. Removing the stub must make the suite fail, because there is no network.
- Must-PASS: committed `web-2`, live `ssh://10.0.1.11:22`, plan without key change.

**Anchor.** A suite row cross-checks the bastion address in the comparison against `bastion.tf`'s `local.bastion_private_ip`.

### Guard 5 — C2 (`test-jump-holder-gate.sh`)

**Property.** No `terraform apply` of the `apps/web-platform/infra` root, in any workflow, applies a plan that deletes or creates any instance of `tls_private_key.ci_ssh` unless the verdict is `clear`. A plan that leaves the key alone passes without a live read.

**Assembly.**
- `ci_key_rotation_gate`, and its call on the saved-plan JSON before each apply of this root.
- The sweep row that pairs each apply step with a preceding gate call on the same plan file in the same job.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | plan replaces the key, verdict `bastion-committed` | refusal |
| 2 | plan replaces the key, read fails | refusal |
| 3 | plan with a no-op on the key, then a `create` on a second instance address of `tls_private_key.ci_ssh` | refusal (matches every instance) |
| 4 | gate reads live even when the key is untouched | "no read on untouched" row (read stub counts calls) |
| 5 | an apply step of this root without a preceding gate call (including one whose `-target` never names the key) | sweep |
| 6 | the gate runs on a different plan file than the one applied | sweep's same-file row |

**Harness rows.** Must-PASS: the key replaced while the verdict is `clear`.

**Anchor.** None stored; the gate reads the plan and the live config at run time.

### Guard 6 — the probe verdict and the up-check classifier (`jump-dial-probe.test.sh`, `bridge-run-bodies.test.sh`)

**Property.** The probe prints `verdict=PASS` only when both hold:
- the `jump` line shows `hostkey=ok`
- every target in its list shows an `SSH-2.0-` banner and `hostkey=ok`, with at least one target

`hostkey=ok` for a host means exit 255, plus both of these for that host's own alias, user and HostName:
- the whole-line `-v` match `^debug1: Host '<alias>' is known and matches the <ALG> host key\.$`
- the whole-line match `^<user>@<hostname>: Permission denied \(`

Any host-key failure text outranks `ok`. Remote-controlled text (server version string, login banner) cannot satisfy an anchored `debug1:` line for the wrong alias.

The bridge's up-check uses the same function.

**Assembly.**
- The one `jump_dial_check` in `scripts/lib/jump-dial.sh`, sourced by the bridge's up-check and the probe.
- The one verdict function in `jump-dial-probe.sh`, fed by one loop over the host list read from the generated config.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | the jump stub presents web-2's key | `target=jump hostkey=mismatch`, FAIL |
| 2 | first target ok, second target `Host key verification failed` | FAIL (no stop at the first member) |
| 3 | the dispatch: the host list is empty | `targets=0` FAIL |
| 4 | banner absent but host key ok | FAIL |
| 5 | the jump hop prints `soleur-jump@127.0.0.1: Permission denied (`, the target never runs | target `hostkey=jump_refused`, FAIL (the jump's line is not the target's) |
| 6 | stderr has the target's `Permission denied (` line but the `is known and matches` line names a different alias | `hostkey=unreachable`, FAIL |
| 7 | up-check: `Host key verification failed` twice, then ok | three logged attempts, then pass; seven failures exhaust at 6 with `jump_hostkey_mismatch` |

**Harness rows.**
- The run bodies execute under `bash --noprofile --norc -e` with an ssh stub that logs argv; removing the stub must fail the suite.
- Must-PASS: holder bastion with synthesized pins, targets web-1, web-2, git-data.

**Anchor.** None stored.

### Guard 7 — teardown on every bridge job (`test-no-tofu-ssh.sh` teardown sweep, `teardown.test.sh`)

**Property.** Every job that uses `./.github/actions/cf-tunnel-ssh-bridge` has an `if: always()` step after it that runs `teardown.sh` with the bridge's exported variables in its environment, passed explicitly when the step uses `env -i`. `teardown.sh` removes every NAT rule and process the bridge recorded, even when the bridge failed between recording and creating them.

**Assembly.** The bridge appends each PID and NAT rule to `$GITHUB_ENV` as it creates them, before `-A` and right after `&`. `teardown.sh` reads only those variables. The sweep parses each workflow's jobs with `yq`.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | a bridge job's teardown step loses `if: always()` | sweep row |
| 2 | the W13 `env -i` teardown omits `BRIDGE_NAT_RULES` | sweep's env-pass row |
| 3 | the bridge records the NAT rule after `-A` and fails in between (stub iptables exits 1 after adding) | `teardown.test.sh` leftover-rule row |
| 4 | teardown runs `-D` without `-C` on an absent rule | second-run row (exit 0, nothing deleted) |
| 5 | the dispatch: the sweep finds zero bridge jobs | "0 bridge jobs" floor (8 expected) |

**Harness rows.**
- With no bridge env set, teardown exits 0 and calls nothing.
- Must-PASS: a full bridge run, then teardown twice.

**Anchor.** None stored.

Dissent (T9): hosted runners discard leftovers today. The guard is for persistent runners and to stop eight copies drifting.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with the addendum "2026-12-07 (#12867 jump PR, J-a)", status adopting until J-b merges (F9, T6). No new ADR. ADR-220 D1a/D4 and ADR-114 I2 move with J-b.

### C4 views

Read all three of `model.c4`, `views.c4` and `spec.c4` before editing. The check found:
- **Actors:** none new; CI is `github`.
- **Systems:** the Cloudflare tunnel, which already exists.
- **Containers:** `bastion`, the `hetzner` web hosts and `gitDataStore`, all existing.
- **Relationships:** only the text of `github -> tunnel` (generator, forwards, alias) and `github -> gitDataStore` (generator) changes. No new edge (R2).

Run the two vitest C4 suites and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The addendum describes J-a's state (holder web-1, gates armed) as true at merge, and names J-b's flip as the step that takes the bastion path live. J-log (#13671) and J-a overlap on ADR-327, `bastion.tf`, `model.c4`, the ledger and `terraform-target-parity.test.ts`. Whichever merges second rebases and re-runs the Phase 6 list.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F1-F9 and C2 (governing plan); T1-T9 and R1-R12 (this session). No product, legal, marketing, finance, sales, operations or support surface: no UI, no change to personal-data processing, no vendor or cost change.

## Operator Holds

- Hold (Class R, operator session with prd_terraform read): J-a is ready only after `bash scripts/capture-bastion-host-key.sh --expect-fingerprint SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU` has printed three equal fingerprints and written the pin, and `bash apps/web-platform/infra/bastion-ssh-host-key.test.sh` passes; the pin commit is pushed to this branch
- Hold: J-a merges only after main's latest push-apply and web-platform deploy are green with the SSH stage run, not skipped (B-pre-1)
- Hold: the bastion monitor reads `paused=false status=up` at merge (B-pre-4c)
- Hold: no infra apply, bastion create/replace/recovery, or bridge-using workflow is queued, waiting or in progress when J-a merges, and no stranded-cutover issue is open
  Gate: no-inflight-run apply-web-platform-infra.yml
  Gate: no-inflight-run bastion-host-replace.yml
  Gate: no-inflight-run git-data-cutover.yml
  Gate: no-inflight-run workspaces-luks-cutover.yml
  Gate: no-inflight-run workspaces-luks-verify.yml
  Gate: no-inflight-run apply-deploy-pipeline-fix.yml
- Hold: Operator-authorizes: the merge of J-a (one typed go naming `gh pr merge 13684 --squash`)
- Hold: after the merge, no other PR merges to main until the push-apply's SSH stage is green on the generator: auto-merge is disarmed (`gh pr merge <n> --disable-auto`) on every open PR touching either apply workflow's `paths` before the merge, then `gh run watch <id> --exit-status`, then the log holds `jump_up attempt=` with `reason=ok holder=web-1`, `forward_up target=web-2 port=2232` and `target_login_ok target=jump`, `target_login_ok target=web-2` (positive lines: the step body is echoed, so an absent `forward_down` proves nothing); red means the rehearsed revert PR, whose own push-apply runs the old bridge
- Hold: no bash-mode bridge caller (`git-data-cutover.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`) is dispatched until the probe prints `verdict=PASS`; the probe is dispatched right after the push-apply is green, before the next 04:41 UTC `workspaces-luks-verify.yml` cron run (the same day's when the merge lands between 00:00 and 04:41 UTC; no hold stops it); a second `verdict=FAIL`, or a red cron run that day with the probe failing, is a revert trigger (runbook "Reverting J-a")
- Hold: Operator-authorizes: the dispatch of `jump-dial-probe.yml` (`gh workflow run jump-dial-probe.yml --ref main`, then `gh run watch <id> --exit-status` and `gh run view <id> --log | grep -m1 'SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict='`), its own typed go

## Class R Checks

- Unverified: the capture's `terraform console` read of `public_key_openssh` through `doppler-read.sh tf` on the operator's session - the script refuses on anything but one `ssh-ed25519` line, measured at capture.
- Unverified: the Cloudflare tunnel-config read inside `bastion-host-replace.yml` (credentials present in that job) - the verifier's use of the helper is the precedent; the DR-1 test stubs it; first live use is the next `plan_only` replace dispatch, whose log must show `jump_holder_verdict clear`.
- Unverified: the tftest bastion pin precondition firing under `command = apply` with mocks on Terraform 1.10.5 - the first local run in Phase 2, recorded in `ja-evidence.md`.
- Unverified: whether each `git-data-cutover.yml` job installs the doppler CLI before the bridge - read in the work phase; the moved "Fetch git-data root key" step installs it with the pinned action if not.
- Unverified: whether any census suite beyond those listed reads workflow or bridge text - Phase 4's full battery.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
| --- | --- | --- | --- |
| 1 | "var.jump_holder role map (value stays \"web-1\")" | F1, R12 | mapped |
| 2 | "one ssh_config generator in the cf-tunnel-ssh-bridge for either holder with each hop pinned" | F3/F4, Guards 1, 2, 6, 7 | mapped |
| 3 | "the pin file plus its precondition" | F5, R10, Guard 3 | mapped |
| 4 | "the verifier" | J-8 | mapped |
| 5 | "DR-1" | DR-1, Guard 4 | mapped |
| 6 | "the CI-key guard" | C2, R4, Guard 5 | mapped |
| 7 | "the read-only jump-dial-probe.yml workflow" | F6, Guard 6 | mapped (holder arm; R2) |
| 8 | "plan + code + tests + a DRAFT PR whose body says \"Ref #12867\"" | Implementation Phases 1-7 | mapped |
| 9 | "never mark the PR ready, never merge, never dispatch any workflow" | `## Operator Holds` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
| --- | --- | --- |
| teardown.sh | "one ssh_config generator in the cf-tunnel-ssh-bridge" | inferred — justification: T9; the bridge now owns the processes and rules it must remove |
| T5 tunnel-config helper | "DR-1" | inferred — justification: T5; DR-1's live read |
| capture script | "the pin file plus its precondition" | inferred — justification: T2; the only way the pin gets its bytes |
| R10 host-key replace refusal | "the pin file plus its precondition" | inferred — justification: the precondition alone fires after the destroy |
| R12 committed-default precondition | "var.jump_holder role map" | inferred — justification: a branch-writable store must not move the holder |
| C2 on every apply of the root | "the CI-key guard" | inferred — justification: R4; dependency pull-in |
| ADR-327 addendum, ledger, C4, runbook | — | inferred — justification: wg-architecture-decision-is-a-plan-deliverable; EP-J |
| `required_version` bump | "var.jump_holder role map" | inferred — justification: T3 |

### Split Assessment

- Subsystems touched: 5 roots (`.github`, `apps/web-platform`, `scripts`, `tests`, `knowledge-base`), plus `plugins/soleur/test` for one census file.
- Planned files: 19 to create, about 40 to edit. Estimated changed lines: about 2,500, with R4's apply-site conversion as the largest single share.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines. All are exceeded.
- Recommendation: a single PR, as the operator scoped it. Every part reads the one holder value. Splitting the generator from the role map would ship a bridge with no holder input, and the series is already split four ways. This is recorded as an operator (scope) row in `decision-challenges.md`.

## Acceptance Criteria

### J-a draft (this pipeline)

- [ ] `terraform -chdir=apps/web-platform/infra test -filter=tests/jump-holder-role.tftest.hcl` and `-filter=tests/bastion-jump-locals.tftest.hcl` pass on Terraform 1.10.5.
- [ ] Each of these prints PASS:
  - `bash .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh`
  - `teardown.test.sh`
  - `bridge-run-bodies.test.sh`
  - `bash apps/web-platform/infra/scripts/jump-dial-probe.test.sh`
  - `bash tests/scripts/test-jump-holder-gate.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `bash tests/scripts/test-no-tofu-ssh-mutation.sh`
  - `bash tests/scripts/test-bastion-host-replace-gate.sh`
  - `bash tests/scripts/test-bastion-host-replace-workflow.sh`
  - `bash scripts/capture-bastion-host-key.test.sh`
- [ ] Every Guard 1-7 mutation row exists as a committed row in its suite.
- [ ] `ja-evidence.md` holds the container rehearsal for both holders and the R4 apply-site list.
- [ ] `bash apps/web-platform/infra/bastion-ssh-host-key.test.sh` is RED with the reason "no key line" (the T2 hold), and the PR body says so.
- [ ] Each of these is run detached, with output and exit code written to files:
  - `bash scripts/test-all.sh`
  - `bash apps/web-platform/infra/run-registered-suites.sh`

  The only red is the pin-shape test, and every other census hit is fixed.
- [ ] `bash scripts/lint-orphan-test-suites.sh` reports no orphans.
- [ ] `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion-cloud-init.yml apps/web-platform/infra/bastion-jump-inputs.lock apps/web-platform/infra/cloud-init.yml` exits 0 (J-4).
- [ ] The `verify-tunnel-ingress-origin` suites pass with fixtures for holder web-1 and bastion. The sorted set of the verifier's `::error::`/`echo` strings before and after differs only in the `ssh`-row string.
- [ ] `bash apps/web-platform/infra/registry-render-delta.test.sh` passes.
- [ ] The diff contains the ADR-327 addendum, the ledger rows, the C4 edge text and the runbook. `python3 scripts/lint-encryption-posture.py`, the C4 vitest suites and `c4-count-parity` pass.
- [ ] Draft PR #13684 is updated: `Ref #12867`, not ready, no auto-merge, no workflow dispatched.

### Before J-a is ready

- [ ] The pin capture hold is met: `bastion-ssh-host-key.test.sh` passes, and `ssh-keygen -lf` of the key line prints `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU`.
- [ ] A comment on #13116 states that its route must call `bastion_replace_jump_refusal` (the sweep reds otherwise) and that the replace route refuses host-key replacement (R10).
- [ ] B-pre-1 and B-pre-4c read green.

### After the merge (owner-gated)

- [ ] The push-apply run's per-merge plan shows no change to `cloudflare_zero_trust_tunnel_cloudflared_config`. Its SSH stage logs `jump_up attempt=<n>` with `reason=ok holder=web-1`, `forward_up target=web-2 port=2232`, `target_login_ok target=jump` and `target_login_ok target=web-2` (positive lines; the step body is echoed, so an absent `forward_down` proves nothing).
- [ ] On the owner's dispatch, `jump-dial-probe.yml` prints `SOLEUR_JUMP_DIAL v=1 holder=web-1 target=jump banner=n/a hostkey=ok` first, and `SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3` last.

## Test Scenarios

- Holder web-1:
  - `ssh -G jump`, `ssh -G web-1` and `ssh -G 10.0.1.10` each resolve `user root`, `hostkeyalias web-1`, `port 2222`, `hostname 127.0.0.1` and no proxyjump.
  - `ssh -G web-2` resolves `user root`, `proxyjump jump` and `hostname 10.0.1.11`.
- Holder bastion: `ssh -G jump` resolves `user soleur-jump`, `hostkeyalias bastion` and `hostkeyalgorithms ssh-ed25519`, and `ssh -G web-1` resolves `proxyjump jump`.
- Holder web-1 never opens the bastion pin, so the draft's header-only pin breaks neither bash nor Terraform mode.
- Bash mode installs no NAT rule (the iptables stub logs no `-A`). Terraform mode with holder web-1 installs exactly two rules: web-1 public to `2222`, and web-2 public to `2232`.
- teardown.sh with no bridge env set exits 0 and calls nothing. Run twice after a full bridge, the second run deletes nothing and exits 0.
- The jump up-check sees `Host key verification failed` twice, then an ok: three logged attempts, then a pass.
- The bridge with `git-data-key`/`git-data-pin` exports `GIT_DATA_SSH=ssh -F <cfg>`, and `ssh -G git-data` resolves `proxyjump jump`, `hostkeyalias git-data` and identity the git-data key.
- `jump_holder_committed` behaves as follows on fixture `variables.tf` files:
  - `default = "bastion"` prints `bastion`
  - two `jump_holder` blocks refuse
  - a commented-out `# default = "bastion"` above the real default prints the real default
  - a nested block's `default` is ignored
  - the tftest regex gives the same answer for each
- `TF_VAR_jump_holder=web-2` with the committed default `web-1` fails the plan on the tunnel config precondition.
- DR-1 with pin `none` performs no read and passes, unless the plan touches the bastion host key (R10).
- C2 on an ordinary per-merge plan performs no read and passes.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6. This one is filled.
- `ClearAllForwardings` also clears command-line `-L` forwards, so it never goes on `Host jump`.
- ssh_config is first-match. A later `Host` block cannot change an option an earlier block set, but it can add one the earlier block left unset, and it can add to the accumulating options (`IdentityFile`, `CertificateFile`). Guard 1 checks exactly one `identityfile`, plus a deny-list.
- `ssh -G` prints `stricthostkeychecking true` for `yes`, and `updatehostkeys false` for `no`.
- When ProxyJump is set, a later ProxyCommand is ignored, so a ProxyCommand mutation cannot go red on a target block. Use an accumulating option.
- ProxyJump's child ssh does not inherit command-line `-o` options, so `PreferredAuthentications=none` applies to the target only. Stderr from the jump hop is mixed in, which is why Guard 6 matches on alias, user and HostName.
- `terraform console` prints only the last result when piped (#13149); keep one expression per call.
- On 1.10.5 an `override_resource` value is unknown at plan and `override_during` is unsupported, so the pin runs use `command = apply`, targeted at `hcloud_server.bastion`, mismatch run first.
- The precondition fires on every plan that includes `hcloud_server.bastion`, including a full operator plan and this draft's `infra-validation` plan. The pin must be captured before J-a merges (T2, R11).
- The pin-shape test is RED on the draft by design. Do not "fix" it with a synthesized key line.
- #12880 (git-data nftables SSH source allowlist) must admit the jump holder's private address; J-b's flip moves it to `10.0.1.70`.
- Edit instructions are anchored on step `name:` values. The line numbers in `### Relevant files` move once the PR edits earlier lines.

## Review amendments (2026-12-08)

The soleur:review round changed this plan in place of the sections above where they conflict. Rulings: the spec's
`cto-review-rulings-2026-12-08.md` (Ruled by CTO agent, 2026-12-08). Record: ADR-327, "Amendment — 2026-12-08".
Findings and dispositions: the spec's `review-ledger.md`.

- **D2 supersedes F1's variable and R12.** The holder is `local.jump_holder = "web-1"` in `tunnel.tf`. No
  `variable "jump_holder"`, no R12 precondition or locals, no override tftests; `required_version` stays `>= 1.7`.
  `jump-holder.sh` lexes the tunnel.tf line, and its suite needs no terraform binary.
- **D1 supersedes the R10 host-key refusal.** The replace gate's per-address table admits the bastion host key only as
  exactly no-op; the TOCTOU re-check runs DR-1 only.
- **D4 amends F3.** The generator's holders are the web targets (a forward port) plus `bastion`.
- **The verdict** adds `live-unexpected` and a stderr cause line; C2 passes a zero-change plan and prints `::error::`
  ABORTs with a remedy and `This apply has not run.`
- **The bridge** logs in with the CI key to each forwarded target before NAT (`target_login_ok`, `target_login_failed`,
  `target_hostkey_mismatch`), prints the forward's log tail on `forward_down`/`auth_denied`, emits
  `ci_ssh_access_denied` from the up-check when the token is dead, bounds a dial at 30 s, keeps alive 30 s x 6, and
  classifies `no matching host key type found` as `hostkey_mismatch`.
- **The post-merge acceptance** reads positive lines (`forward_up`, `target_login_ok`), not an absent `forward_down`.
