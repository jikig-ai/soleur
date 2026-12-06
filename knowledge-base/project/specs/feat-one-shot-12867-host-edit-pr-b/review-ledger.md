# Review ledger: PR #13428 at PANEL_SHA d5a0037bda (2026-12-06)

12 of 12 seats reported. No P1. CI reds on d5a0037bda: `plan (apps/web-platform/infra)` is #13461
(no value for `webhook_deploy_secret`, `cf_access_client_id`, `cf_access_client_secret`); `test` is
the light-draft rule (heavy legs skipped on a draft; full battery owed at ready). Neither is this diff.

C2 (user-impact seat, quoted for the PR body): every app path to git-data uses
`sshWithPrivateKeyAuth`/`gitWithPrivateKeyAuth` (`apps/web-platform/server/git-auth.ts`) with
`-F /dev/null` and no ProxyJump, dialing `git@${GIT_DATA_SSH_HOST}` (= `hcloud_server_network.git_data.ip`)
directly; ProxyJump/ProxyCommand/`ssh -J` grep over the app: 0 hits. Saves (host-local workspace,
GitHub API then `syncWorkspace`, `replicateToGitData`) and Art. 17 erasures (`removeGitDataRepo` from
`account-delete.ts` and `cron-git-data-erasure-redrive.ts`) never traverse the bastion or web-1's jump.
The only jump user is `.github/workflows/git-data-cutover.yml` (operator workflow).

## CTO rulings on review forks (D1-D8)

| id | ruling | shape |
|---|---|---|
| D1 | FIX-IN-B | Gate compares the whole printed input chain (trimmed lines) to the expected text: table line, chain line, policy-drop header first, then lo, ct established/related, dhcp 67->68, the connector row (from the gate env). Any difference: `chain_not_closed` (replaces `chain_not_drop` and `connector_row_absent`). Rows for M5 and the multi-line-comment mutant. Supersedes the plan-review "connector row, not whole chain" note. |
| D2 | FIX-IN-B via D1 | Exact sequence fixes header position and line count. |
| D3 | FIX-IN-B (a) | Drop-in: `ExecStart=` then `ExecStart=/usr/sbin/sshd -D`; DROPIN_TEXT pins it; rehearsal re-proves start, reload, one refused start. |
| D4 | FIX-IN-B | Heartbeat sends `ssh_gate_<word>` whenever the verdict file exists (after `egress_refresh_stale`); marker guards only `ssh_down_*`. |
| D5 | RESIDUAL | External power-off between marker and ready: a later power-on re-runs every gate check; only the off-host report is missing. One line in Residuals. |
| D6 | FIX-IN-B, amended | Write once to `/var/lib/soleur/ssh-at-first-bootcmd`: `socket=<active>/<enabled> service=<active>/<enabled>`; ready detail reads it. Update rehearsal row (~2269-2274), bastion.test.sh pin (~1636), runbook (~361). Lint pins the bootcmd list exactly (closes the prefix exemption, simplicity P2). |
| D7 | RESIDUAL + wording | Rewrite the plan's gdpr scope-out to admit the blind window (no off-host log of soleur-jump logins until the jump PR); accepted because web-2 already reaches git-data:22 and web hosts directly with the CI key as root. Shipping stays with the jump PR. |
| D8 | Split | FIX-IN-B: drop-in `[Unit] StartLimitIntervalSec=0`, `[Service] RestartSec=10s`; rehearsal proves refusal then recovery (RB-G re-aimed). DEFER: pkill on stop stays; jump PR callers must retry (Residuals). |

ADR addendum edits: "How each is bought" (D1/D2, D3, D8), F1 bullet "whether or not the marker exists" (D4), Residuals (D5, D6 record, D7, D8 retry). decision-challenges.md gets a superseding row for D1.

## Dispositions (all pr-introduced unless marked)

Status: `done` = fixed in the working tree; `todo` = to fix in this round; `refused` = with reason.

### Code and tests
- done: proof script no-arg run as a command exits 64 (security P3); `User=` comment fixed (arch, cq, pattern).
- done: proof suite: `expect()` self-test, DISPATCH gate/proof arms on a path-rewritten copy, fixed malformed-address rows (test-design P2 x2, P3 x2). 63/63; three mutants killed.
- done: parity suite: verdict word asserted per row, row 6 mirrored, row 6b `%{`, `expect_fail` self-test, `[$%]{` check (test-design P3, cq P3). 10/10; mutant killed.
- done (unverified until bastion.test.sh): lint `derived_jump` raises on a multi-line host (cq, data-int, simp); 01-hardening pinned whole (structural M1); runcmd marker writes by any form, `systemctl ... ssh` bare names, sshd run directly or unit written from runcmd (cq P3, structural M3/M4).
- todo: D1/D2 gate exact chain + rows; D3 drop-in ExecStart; D4 heartbeat order; D6 first-bootcmd record + exact bootcmd pin; D8 restart tuning; rehearsal re-proof.
- todo: heartbeat `timeout 5 systemctl` (perf P3), `deactivating` no-beat (cq P3).
- todo: ssh_listen: `_sl_why` defined first and `|| { _sl_why; exit 1; }` on unmask/enable (cq P3); `_sl_why` verdict regex + `invalid` (pattern P3); marker written after unmask/enable, right before start (agent-native P3).
- todo: bastion.test.sh marker-path grep scoped to the `gate)` arm (test-design P3).
- todo: rehearsal negated grep via process substitution (cq P3); stale `not_listening` comment and trail labels from arrays (simp P3); "three scripts" -> four (pattern P3, bastion.tf comments, bastion.test.sh, rehearsal).
- todo: proof/parity suite "Phase 0 file" headers (done in both suites).
- todo: size test comment "~0.8 KB" -> "~1 KB" (data-int P3).
- todo: ledger rows: enforced_at text names 01-hardening and 02-jump; live_verification "effective from the post-merge replace"; cert_verification on the jump client rows carries the jump-PR dependency (data-int P3 x3).
- refused: comment pointer in cloud-init-git-data.yml (pattern P3): any byte there changes git-data's rendered user_data and forces a git-data replace; the parity suite's failure text names the coupling instead.
- refused: precondition reduced to `distinct` (simp, cq, test-design): kept as written (text-pinned in two suites; the redundant arms cost nothing at plan time). New tftest row for a web host at 10.0.1.20: refused for this round (the tftest reads the real Cloudflare API, cannot be run locally); noted for the jump PR.
- refused: lint reads lock instead of HCL (simp, arch P3): the derivation is pinned by tftest plus the lock; the multi-line hole is now closed by the raise.
- refused: PermitOpen double check, ssh_inputs double check, proof-script triple check, awk extraction, sshd_jump_ok vs JF, reason shape `ssh_down result=` (simp/pattern P3): defence in depth or ruled shape (F1); no defect.
- refused: tftest preamble duplication (pattern P3): header documents the copy; a third copy would trigger a shared mock.
- refused: G6 label renumbering (pattern P3): nit.
- deferred to the jump PR (no code in B): JF root probe for the nft layer alone (test-design P3); `ROW_EXTRA_S` in the rehearsal deadline (perf P3: stated in the PR body instead, wall 189 s vs 900 s).
- pre_existing: a firewall attached to the bastion from another .tf is unchecked by the lint shape arm (structural): filed #13607.

### Documents
- todo runbook bastion-host.md: triage read 1 recognises `ssh_gate_*`/`ssh_down_*` (agent-native P2); body-retained reading on the post-merge replace and the empty-body path (agent-native P2); "Delivery read (sshd)" step with `--stage ssh_listen/ssh_hostkey` and the two status reads with timing (agent-native P2); read 3 stage list adds `ssh_hostkey`, `ssh_listen`; exit 108; `activating`/`reloading`/`deactivating`; "Once born" bullet; first-bootcmd record act (file an issue); mirror P1 issue handling; package-version check before a replace; `connector_row_absent`/`chain_not_closed` after an nft upgrade.
- todo ADR-327 addendum: D-rulings above; ExecStopPost residual; AB-2 citation points at the PR body section.
- todo plan: User-Brand Impact (a) "from B's replace", (b) D7 wording; `ssh_down` -> `ssh_down_<Result>`; "the grace PR (unnumbered)" -> #13540; D2 run job note; Risks line `User=`.
- todo PR body rewrite (git-history P2 x2, perf P3): phases shipped, AB-2 bytes, rehearsal wall/rows, C2 quote, C4 quote, spike findings, open merge preconditions, #13414 contradiction fixed, Ref only.

## Round 1 result (2026-12-06)

Every `todo` above is done in commit "review: ..." except the trail labels in the rehearsal (refused: cosmetic) and
the PR body (written at push). Verified locally: proof suite 69/69, parity 10/10 (mutants killed for the gate
arm, the proof arm's pin, `expect()`, the chain compare and the templated-body check), bastion.test.sh 401/401
(floor 399 + 2 nft), size and target parity 558/558, discoverability 179/179, guard-vacuity-floor 32/32,
web-hosts-generic 79/79, encryption-posture PASS, lint-diagnosis-claims OK, rehearsal static 116/116.
Stored user_data 26,132 B, raw 61,245 B, cap 32,768 B (6,636 B headroom).

## Round 2 (verification seat on d5a0037bda..4e13671069)

- P2 fixed (fix-introduced): with no start limit, a start that fails outside the gate (`sshd -t`) retried forever in
  `activating`/`auto-restart` and the heartbeat exited 108 forever. It now pages `ssh_down_<Result>` in auto-restart
  with no verdict (2 rows, 1 mutant).
- P3 fixed: lint verbs `revert|preset|preset-all|edit`; `sshd` by any `/s?bin` path or in `$(...)`; drop-ins under
  `sshd.service.d`, `service.d`, `/run/systemd/system`; a `write_files` allowlist for ssh unit, `/etc/ssh/`,
  `/var/lib/soleur/` and runtime unit paths (4 RED rows). The proof script loads only with `lib`; no argument exits 64
  however invoked (renamed copy and sourced rows). Chain compare: a line after the closing brace refuses, trailing
  whitespace passes (prefix-match and no-trim mutants killed).
- P3 accepted: `StartLimitIntervalSec=0` is held by the static DROPIN_TEXT pin only (RB-G label says so); the
  marker-after-enable window fails closed (no pinned unit starts ssh there).
- Verified: proof 75/75, parity 10/10, bastion.test.sh 408/408 (floor 406 + 2 nft), rehearsal static 116/116 and rows
  B1, B2, SL-G 186/186 (wall 481 s), size and target parity 557/558 with one timing flake under load average 23-32
  that passes alone. Stored user_data 26,284 B, raw 61,728 B, cap 32,768 B (6,484 B headroom).
