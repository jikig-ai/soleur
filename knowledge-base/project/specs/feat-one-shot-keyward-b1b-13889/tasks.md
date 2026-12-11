---
title: "Tasks: keyward slice B-1b, rotate-admin-keys, ack-recovery expected hashes, window settings check (#13889)"
plan: knowledge-base/project/plans/2026-12-11-feat-keyward-b1b-rotate-admin-keys-ack-recovery-plan.md
branch: feat-one-shot-keyward-b1b-13889
issue: 13889
pr: 13969
lane: cross-domain
---

# Tasks: keyward slice B-1b (#13889)

Derived from the plan. Rulings are in `decision-challenges.md` (F1-F8, M1-M3, G1-G4, H1-H9, PR1-PR5, CPO P1-P3). Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`. No test reads `$KEYWARD_HOME` or `~/.config/keyward`: every test makes a fresh `mkdtemp` home and generates its keys. No agent runs `deploy`, `window`, `arm`, `ack-recovery`, `status` or `rotate-admin-keys` against ORIGIN. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Phase 1 - ack-recovery expected hashes (B6, F5)

- [x] 1.0 Tests that read stdin run `main()` via `Bun.spawn` with stdin closed, `KEYWARD_URL` at an `example.invalid` origin and a hard timeout.
- [x] 1.1 RED: missing or malformed `--expect-r-sha256` / `--expect-age-r-sha256` exits 64 before stdin or any key is read.
- [x] 1.2 RED: status `r_sha256` mismatch and `age_r` hash mismatch refuse before `decrypt`; decrypted-R mismatch refuses before `write`; nothing posted.
- [x] 1.3 RED: no refusal message contains keyward's `r_sha256`, sha256 of `age_r`, or sha256(R); uppercase hex accepted; `age_r` ending in a newline hashed exactly.
- [x] 1.4 GREEN: `COMMAND_FLAGS`, shape check in `ackRecovery()`, new order in `ackRecoveryCore()`, the old hash-printing message removed.

## Phase 2 - window read-back (D1, F6)

- [x] 2.1 RED: `windowCore` tests for each tampered field (`expect_kek`, `pinned_ipv4` incl. `--no-pin`, `discard_unacked_recovery`, `not_after` vs `window_not_after`), missing label, closed/null window after the 200, failed status, refused POST still exit 3; each failure names its next step; empty stdout on failure.
- [x] 2.2 GREEN: export `windowCore`; `windowCmd` wraps it.

## Phase 3 - classifier, fixture, rotate-admin-keys (B5, F3b, G2)

- [x] 3.0 `classifyKey(home, role)` with a table test over presence x inode sharing x verify; `deployWorld()` moves to real synthesized keys written 0600 into its `home` with `ADMIN_KEYS` set to them; existing suite green; commit alone.
- [x] 3.1 RED: in-flight states (a `.new` matching committed keys, or a `.new`/`.old` mix) refuse with "run --promote" first; `.new` pair written 0600 in a 0700 home; refusal on a lone `.old`; refusal on a half pair; re-run regenerates nothing and prints the same keys; no `stored` → exit 1, no key printed; FIFO `age-identity.txt` never opened (subprocess with hard timeout); modes asserted under `process.umask(0o022)`; printed keys verify `.new` signatures.
- [x] 3.2 GREEN: `rotateCore` (umask set in `main()`), `derivePublicKey` (JWK re-import, `exportKey("spki")`), state read through `classifyKey` (no `rotationState(home)` was built); temp-dir-then-`linkSync` writes.

## Phase 4 - promote (F1, F3a)

- [x] 4.1 RED: each F3a state (pending with and without current, resume after link-before-rename crash, done, idle exits 0, lost key as one rename, `k`==`.new` inode refuses); stale `ADMIN_KEYS` refuses with nothing sent; deployed 401 renames nothing; unrelated `.old` refuses; lock renamed only after the full key and its re-check; idempotent re-run.
- [x] 4.1b RED: crashes injected through the fs seam (`{link, rename, fsyncDir}`; promote never unlinks a key file; promote and rotate sweep only stale `.keygen-*` temp dirs older than 60 s, outside the seam) between steps, then a real re-run; deployed-key 401 via a `signedStatus` stub; retries asserted through `d.sleep` (1 + 6 attempts, six 10000 ms sleeps, no retry for other reasons or standalone); stale-checkout test asserts zero requests.
- [x] 4.2 GREEN: `promoteCore` with its own deps (bigint lstat state, one sign/verify against committed keys, status with the new full key, no `pqPreflight` per H1, H2 retry inside deploy only, refusal → exit 1, `linkSync`/`renameSync`/shared `fsyncDir`).

## Phase 5 - deploy rotation mode (F2, G1)

- [x] 5.1 RED: mode selection (normal: full key verifies, no `.new`, present lock key verifies, absent lock key allowed; half-promoted refuses); lost-key rotation deploy with no current keys; rotation-mode smoke retries a signature 401; `appliedMessage(step, e, mode)` per-mode formatting; (normal, rotation, refusal before any terraform command for `.old`, half pair, no match); rotation order `… apply, re-pin, post-apply PQ, promote, smoke`; rotation post-apply messages name `rotate-admin-keys --promote` (real `pqPostApply` failing via injected curl exit 35 gives the H1 text); `applyWithRepin` failures in rotation mode name `--promote`; no-change rotation plan runs promote before smoke; rotation-mode announcement; normal-mode deploy after a simulated rollback; normal message unchanged.
- [x] 5.2 RED: `status` and `lock --lock-key` with only `.new` files present fail with "missing:".
- [x] 5.3 GREEN: `rotationMode()`, `DeployDeps.promote`, the no-change branch, the mode-dependent `"applied, "` pass-through and messages.

## Phase 6 - HELP, README, ADR-341

- [x] 6.1 RED: HELP and README anchor tests (`rotate-admin-keys`, `--expect-r-sha256` form, rotation section heading, agent-safe sentence excludes `rotate-admin-keys`).
- [x] 6.2 HELP rows (`--promote` as resume step, rotation-mode line); README commands row, files table `.new`/`.old`, "Rotating the admin keys" with copy-paste commands, storage rule, expected refusal pages, rollback (routine only, new pair aside first), `deploy_mismatch` triage line, exit-code line, `ack-recovery` form, "ack-recovery refused" remedy (`arm` before a replace; newest enroll line; never hash `status`'s `age_r`), `window` read-back note.
- [x] 6.3 ADR-341 "B-1b note (2026-12-11, #13889)" under the 2026-12-10 amendment.

## Phase 6b - Shared hardening (CTO H8, H9)

- [x] 6b.1 RED: `sanitizeRemote` table test; `readResponse` refusal with escape bytes; window read-back prints `<invalid>` for a non-conforming value; `assertKeywardHome` with 0700, 0755, symlinked and foreign-owned homes (uid via deps); `readSecretFile` foreign owner.
- [x] 6b.2 GREEN: `sanitizeRemote` in `readResponse` and new messages; `assertKeywardHome` before every key load; owner check in `readSecretFile`.
- [x] 6b.3 README: row 14 and refusal text (newest replace run's line only), rollback branches (never-applied, reverse rotation), password-manager lifecycle and `cmp` read-back; test that a reverse rotation deploys in rotation mode.

## Phase 7 - #13942 T3, T1, T2 (CTO H3)

- [x] 7.1 Inline byte-equal `assert_fixture_dir` defined before the `mktemp` lines; bind `tmp`, guard, `trap 'rm -rf "$tmp"' EXIT`; bind `outbase`, guard, trap both. No `outbase=""`, no forced-failure row, no scanner-only guards.
- [x] 7.2 Run `build.test.sh` with the local Go; `fixture-dir-operand-assert.test.sh`; regenerate the baseline once (expect 17 -> 16); add the dated T2 header line; `fixture-relative-assert.test.sh`.
- [x] 7.3 File a tracking issue for the scanner change (per-file guard credit for never-rebound roots) and cite it in the T2 line and the #13942 comment.

## Phase 8 - S1 and G4

- [x] 8.1 Test first: check (6) moved into `ceiling_problems()`, anchored on `id: suite`, job >= sum of step ceilings + 15, with its own `C` mutation rows (Go step at 10 RED at 35, `id: suite` removed, second step ceiling, suite at 9); M12 selects setup-node by `uses`; PAR extended to setup-go with a missing-go.sum mutation; APT and MW reason texts rewritten. Green against the unchanged workflow.
- [x] 8.2 Workflow: Setup Go (keyward-host) `timeout-minutes: 5`, `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`; drop the workaround comment.
- [ ] 8.3 Run the plan's "Workflow-consumer suites to run before ready" list from the worktree top level, re-derived by `git grep`.

## Phase 9 - Close-out

- [x] 9.1 `bun test apps/keyward/worker/`, `c4-count-parity.test.sh`, `lint-guard-contract.py` on the plan.
- [ ] 9.2 Guard 1-6 mutation rows applied by hand; RED/GREEN table in the PR body.
- [ ] 9.3 PR body `Closes #13889`, `Ref #13942`, `Ref #13762`; comment on #13942 listing T1, T2, T3, S1 done and the rest owned by B-2.
