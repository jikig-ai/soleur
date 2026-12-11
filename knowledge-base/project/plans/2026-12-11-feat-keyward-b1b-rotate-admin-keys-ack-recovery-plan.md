---
title: "feat(keyward): slice B-1b, rotate-admin-keys, ack-recovery expected hashes, window settings check"
date: 2026-12-11
slug: feat-keyward-b1b-rotate-admin-keys-ack-recovery
branch: feat-one-shot-keyward-b1b-13889
issue: 13889
closes: 13889
refs: [13889, 13762, 13620, 13942, 13890, 13779]
type: feat
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# keyward slice B-1b: admin key rotation, ack-recovery expected hashes, window settings check

## Enhancement Summary

**Deepened on:** 2026-12-11. **Sections enhanced:** Proposed Solution §2, §4, §5, §7, new §8; Guard Contract (Guard 3 rows, new Guard 6); Implementation Phases; Acceptance Criteria; Sharp Edges. **Agents used:** plan review (typescript-reviewer, code-simplicity-reviewer, architecture-strategist, spec-flow-analyzer, CTO devex, CPO), a scoped advisor consult, then for deepening: security-sentinel, test-design-reviewer, a verify-the-negative and precedent sweep, and CTO rulings H1-H9.

### Key Improvements

1. The rotation can no longer strand the operator: normal mode refuses a half-promoted home, rotate refuses while a rotation is in flight, a no-change re-run promotes, promote retries the old Worker version for 60 s and never needs the PQ check, and rollback after an applied rotation is a reverse rotation (seconds of 401, not the life of a PR).
2. The ack-recovery laundering paths found in review are closed in the docs and the refusal text: never select an enroll line by matching `status`, never hash `status`'s `age_r`.
3. Keyward-controlled text is sanitized at `readResponse`, and keys load only from an own-uid 0700 home.
4. Tests inject crashes and retries through seams instead of building end states by hand, so the Guard 3 mutation rows actually go RED.

### New Considerations Discovered

- Measured in Bun 1.4.5 (synthesized key, scratchpad): the JWK re-import yields the same SPKI; JWK `x` is base64url; `rename(2)` between two names of one inode leaves `.new` in place; `lstat({bigint: true})` and directory fsync work.
- `pqPreflight` runs only in deploy, preflight and smoke; window, lock, arm, status and ack-recovery never ran it (verified at `keyward-admin.ts` call sites).
- Check (6) of the monitor test is unreachable from the existing M-table harness; it moves into `ceiling_problems()` with its own `C` rows.

## Overview

Increment B-1b of keyward slice B (parent #13620, ADR-341, requirements #13762; slice plan `knowledge-base/project/plans/archive/20261210-230819-2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md`, rulings B1-B11, R1-R5, D1-D5). B-1a merged on 2026-12-10 (PR #13884, merge `cf166524f6`). This PR changes only the operator CLI `apps/keyward/bin/keyward-admin.ts`, its tests and docs, plus four small follow-ups from the B-1a review (#13942 T1, T2, T3, S1). No Worker change, no deploy, no host change and no operator act.

1. **`rotate-admin-keys` (+ `--promote`)** rotates the two Ed25519 admin keys and never touches the age identity (#13762 requirement 6, ruling B5). `deploy` gains a rotation mode that runs the promote step itself right after the apply (ruling G1), so the window in which both old keys are revoked lasts seconds.
2. **`ack-recovery --expect-r-sha256 <hex> --expect-age-r-sha256 <hex>`**, both required. It refuses, before R is shown, unless the host's own enroll emission agrees with keyward's status and with the decrypted R (#13762 requirement 7, ruling B6).
3. **`window` reads back admin `status`** and exits 1 unless the opened window carries exactly the settings it was asked for (ruling D1, extended by F6).
4. **#13942 fold-ins:** `assert_fixture_dir` guards in `apps/keyward/host/build.test.sh` (T1), a dated baseline header note (T2), the trap set before the second `mktemp` (T3), and `timeout-minutes: 5` plus the go.sum cache on the main-health-monitor keyward-host Setup Go step, after check (6) and mutation M12 of `main-health-monitor-workflow.test.sh` are re-anchored (S1, ruling G4).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; no file in this plan is under that directory, so it does not apply here)

The project's own conventions win over the skill: `apps/keyward/worker/package.json` has no `tsc` or Biome script, the CLI already uses `any` at JSON boundaries, and the gate is `bun test` (run from `scripts/test-all.sh` as `bun test apps/keyward/worker/`). New exported functions get a one-line TSDoc summary.

## Research Insights

### Premise Validation

Checked 2026-12-11 against `origin/main` (no commits ahead of this branch's base `e7e73ba051`):

- **#13889** is OPEN and is the issue this plan closes. The B-1b scope (B5, B6, B10) and the D1 comment (2026-12-10) are on it.
- **B-1a is merged:** PR #13884 MERGED 2026-12-11T02:33:14Z as `cf166524f6`, an ancestor of this branch. `apps/keyward/host/` and the README's "Host client (slice B)" section, which already tells the operator to run `ack-recovery` only with `--expect-*` values from a `keyward_enroll` line, are on main.
- **#13942** is OPEN. Its body (items 1-4, deferred to B-2) and its CQA-V1/V2 comment stay out of scope. Only the T1/T2/T3 comment and the S1 comment are folded in, so this PR uses `Ref #13942`, not `Closes`.
- **#13890** (B-2), **#13762**, **#13620** and **#13779** are OPEN. B-2 is blocked by this issue (recorded on #13890).
- **Collision pre-check** (`collision-precheck.sh 13889`, `13942`): the only open PR naming #13889 is this branch's draft PR #13969. Foreign `test-all.sh` processes belong to another worktree (`feat-credential-broker-pr3b2-11637`) and share no file with this plan.
- **ADR corpus:** ADR-341's "Amendment 2026-12-10" already records B-1b's scope (`rotate-admin-keys`, both `--expect-*` flags) and the enroll emission's field names. No ADR rejects any mechanism in this plan.
- **No `rotate`, `.new` or `.old` handling exists** in `keyward-admin.ts` or the README today (`grep -n "rotate\|\.new\b\|\.old\b"` finds only the watcher-token rotation prose).
- **S1 is an addition, not a restore:** `git log -S'timeout-minutes' -- .github/workflows/main-health-monitor.yml` shows `cf166524f6` added the Setup Go step with `cache: false` and no step ceiling; no commit ever had one there. The target is `ci.yml`'s step.

### Property List

1. P1: The admin keys can be replaced without opening, reading or requiring the age identity (#13762 req 6).
2. P2: No step of a rotation leaves the operator without a working full key for longer than one deploy run, and no step can lock the operator out when the deploy lags the key change (B5 "checked promote").
3. P3: The public keys that go into `config.js` are printed only after the operator has attested that the new private keys are backed up (CPO P2, G2).
4. P4: `ack-recovery` acknowledges only an R whose hash and ciphertext hash match the values the host emitted at enroll, so a keyward that substitutes `age_r` or `r_sha256` is caught before R is shown or saved (#13762 req 7, B6).
5. P5: No `ack-recovery` message prints a hash that keyward supplied or that was computed from keyward's data, so a refused value cannot be pasted back as an expected value (laundering learning).
6. P6: `window` reports success only when keyward's own record of the open window has the requested `expect_kek`, `pinned_ipv4`, `discard_unacked_recovery` and expiry (D1).
7. P7: A stalled Go download in the main-health-monitor test-bun leg is killed by its own step ceiling, so the leg still reports, and the structural test enforces the job budget over every timed step (S1, G4).
8. P8: `build.test.sh` leaves no temp directory behind on any exit path and guards its fixture roots (T1, T3).

### Cut List

- A lock-key probe at promote (a `status` signed with the new lock key, expecting 403) → P2 is already bought by F1's committed-key check plus the full-key `status`; the probe would raise one refusal page per rotation. Cut (F1).
- A `--key-type` flag → buys no property today; `parseArgs` already refuses unknown flags, so #13779 can add it. Cut (F4).
- A `--print-public` flag → G2's re-run path re-derives the public keys from the `.new` files. Cut (G2).
- A Worker route returning window settings without the admin key → D1 kept `GET /v1/window-open` boolean-only (C7); the `window` verb's signed `status` read covers P6. Cut.
- An `ack-recovery` override flag → would reopen the substitution path P4 closes. Cut (G3).
- Smoke choosing among several local keys → G1 runs promote inside deploy, so smoke keeps the one `admin-full.key` path. Cut.

### Relevant files (read on this branch)

- `apps/keyward/bin/keyward-admin.ts`: `COMMAND_FLAGS` and `parseArgs()` (unknown flags refuse, exit 64); `readSecretFile()` (0600, `O_NOFOLLOW`, regular file); `loadPrivateKey()` (non-extractable pkcs8 import); `newKeyPair()`; `keygen()` (temp dir `.keygen-*`, `linkSync` into place, rollback, `sweepKeygenTemps()`); `windowBody()` (exported) / `windowCmd()` (not exported; `attend()` on `/dev/tty`); `writePin()` (already fsyncs its directory: extract a shared `fsyncPath()` (as built: one helper for files and directories)); `applyWithRepin()` (its failure messages name only `--accept-state-etag`); `deployCore`'s final `catch` rethrows any `AdminError` whose message starts with `"applied, "` unchanged, and `pqPostApply`'s errors all end in "re-run keyward-admin smoke"; `deployCore` returns `d.smoke({pq: true})` early when the plan shows no changes; `statusJson()`; `ackRecoveryCore()` (injectable) / `ackRecovery()` (age on stdin, `age --decrypt -i /dev/stdin`); `deployCore()` (post-apply `pqPostApply` then `d.smoke({pq:false})`, "applied, but the post-apply check failed … re-run keyward-admin smoke"); `smokeCore()` (two `d.statusJson()` calls); `HELP`; `main()`; `exitCodeFor()` (3 refusal, 64 usage, else 1).
- `apps/keyward/worker/src/config.js`: `ADMIN_KEYS = {full, lock}` (SPKI base64), `ORIGIN`.
- `apps/keyward/worker/src/crypto.js`: `verifySignature(spkiB64, sigB64, message)` (never throws), `adminRole()`, `sha256Hex()` (hashes the UTF-8 bytes of a string), `fingerprint()`.
- `apps/keyward/worker/src/policy.js`: `decideAdmin` (role null → 401 `signature`; non-lock op with the lock key → 403 `key_role`); `decideEnroll` refusals `expect_kek`, `kek_exists`, `recovery_unacked`.
- `apps/keyward/worker/src/control-do.js`: `authorizeAdmin()`; `adminControl()` emits a `refusal` event (an error, which pages) for a refused admin call and an `admin` event (a warning) for `status`.
- `apps/keyward/worker/src/label-do.js`: `handleWindow()` stores `{not_after, expect_kek, pinned_ipv4, discard_unacked_recovery}` and answers `{window: true, not_after}`; `handleStatus()` returns per label `window: {open, not_after, expect_kek, pinned_ipv4, discard_unacked_recovery}` and `recovery: {acked, acked_at, r_sha256, age_r (only while unacked)}`; `handleAckRecovery()` refuses `hash_mismatch`.
- `apps/keyward/host/internal/enroll/enroll.go`: hashes `[]byte(pend.AgeR)` verbatim for `age_r_sha256` (CTO F5 citation).
- `apps/keyward/worker/test/admin-cli.test.js` (2,096 lines): in-memory Worker (`helpers.js` `makeEnv`, `call`, `enroll`), `cliKeys()` mutates `ADMIN_KEYS` per test and restores it in `afterEach`; `enrolledWithR()`; envelope, ack-recovery, safety, exit-code and deployCore-wiring suites.
- `apps/keyward/README.md`: §Files on the operator's machine (table), §Deploy step 1 (public keys PR, deploy after merge), §Operating (commands, agent-safe list, exit codes, steady-state replace), §Triage (`deploy_mismatch`: lock first), §Host client (exit 14 row and enroll emission already cite B-1b's flags).
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` §"Amendment 2026-12-10: slice B host client (#13762)".
- `.github/workflows/main-health-monitor.yml` job `test-bun` (L442, job `timeout-minutes: 30`): Setup Go (keyward-host) L460 with `cache: false` and no step ceiling, under the workaround comment L455-459; Setup Node.js L466 `cache: npm` with a two-line `cache-dependency-path`; `Run test suite` L483 `id: suite`, L485 `timeout-minutes: 10`. Every leg's only step ceiling today is its `id: suite` step, the line after `id: suite` (webplat 30, mutations 20, test-bun 10, scripts 60, heavy 65, infra 60).
- `.github/workflows/ci.yml` L1921-1927 Setup Go (keyward-host): `timeout-minutes: 5`, `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`.
- `plugins/soleur/test/main-health-monitor-workflow.test.sh`: check (6) L229-265 reads `_sm = re.search(r'^        timeout-minutes:…', _b, re.M)` over the comment-stripped job block, the first step ceiling (with Setup Go at 5 it would read 5 and fail the 10-minute floor); `_m_stale_cache` (M12, L1353-1357, row L1413) rewrites the first step whose `with.cache-dependency-path` is a string (with go.sum there, the `replace("kb-semantic/", …)` is a no-op and the framework reports M12 "did not change either document"); the PAR stale-cache check (L1172) already selects setup-node by `uses.startswith("actions/setup-node@")`; check (8k) (L612) already counts `^        id: suite\s*$` (6). MW (L958-971) forbids a step ceiling on the mintwatch step and its comment already says "job >= sum(step ceilings)+15"; APT (L998-1014) forbids one on the apt steps, citing the first-step reading.
- `apps/keyward/host/build.test.sh` L7 `set -uo pipefail`; L26 `tmp=$(realpath "$(mktemp -d …)") || exit 1`, L27 `outbase=…|| exit 1`, L28 `trap 'rm -rf "$tmp" "$outbase"' EXIT`; function heads at L22 `ok`, L23 `ko`, L45 `gate_row`, L57 `expect_refusal`, L149 `gitc`.
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`: per-file rows `<count>\t<path>` (`17 apps/keyward/host/build.test.sh` L192, `3 apps/keyward/host/build.sh` L191); header ends L188, dated entries `# YYYY-MM-DD (#NNN …): …` up to L184; `--write-baseline` keeps every `^#` line and drops the row of a file that reaches 0. Scanner `plugins/soleur/test/lib/fixture-scan.py`: no `realpath` handling; a guard counts only inside the window opened by the nearest preceding function-head line (`_rel_guard_window`), even when that function has closed. Canonical `assert_fixture_dir`: `plugins/soleur/test/test-helpers.sh` L367-376; `fixture-dir-operand-assert.test.sh` checks every inline copy is byte-equal.

### Verified facts

- Deriving an Ed25519 SPKI from a pkcs8 private key works in Bun 1.4.5 (measured 2026-12-11 with a synthesized key in the session scratchpad, via JWK `x` plus the fixed SPKI prefix). Plan review changed the production path to re-import the JWK as a public key and `exportKey("spki")`, which needs no hand-written prefix and no base64url handling; work re-measures it in the first rotate test. G2 needs it; F1 uses sign/verify and keeps the non-extractable import.
- T1 what-if scans on scratch copies of `build.test.sh` (2026-12-11, research agent): the 17 rows sit at lines 28, 48, 60, 65, 69, 71, 73, 78, 81, 114, 116, 135, 138, 150, 164, 165, 166, all `root=other-cmdsubst`. Guards right after the two bindings clear only the trap row (17 → 16); guards at file top clear nothing; guards at the top plus one statement in each function-head window clear all 17. The baseline is in sync on this branch today (0 differing rows), so regenerating carries no unrelated drift.
- `set -u` plus a trap naming an unset `$outbase` aborts the trap and leaves `$tmp` (measured in scratch), so the T3 order (CTO H3) sets a trap naming only `$tmp` first and re-sets it with both after `outbase` is bound.
- `pr-fanout-ledger.test.sh` reads only `pull_request` workflows; `main-health-monitor.yml` is `workflow_dispatch` only, has no ledger row, and is unaffected. It stays in the run list because the brief names it.
- `.github/scripts/test/test-apt-install-retry.sh` W5 sums step ceilings only for jobs with an apt step (the two webplat legs, not test-bun).

### Institutional learnings applied

- `security-issues/2026-12-09-two-correct-rulings-composed-into-a-laundering-path.md`: a recovery instruction may trust only a passed verdict; a refused value must not be printable in a form that can be pasted back (F5, G3).
- `2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md`: state the property and enumerate every site (Guard 3 lists every full-key consumer).
- `2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md`: make bad states unrepresentable; this is the shape of F3's closed state machine.
- `security-issues/2026-12-06-key-custody-is-every-copy-not-the-disk.md`: every `.old` and `.new` file is a custody copy; the README says when to delete each.
- `2026-09-14-read-a-never-completed-rotation-script-before-firing-it.md` and `best-practices/2026-06-18-live-credential-rotation-and-argv-to-env-redeploy.md`: trace every exit path of a rotation, and a rotation is done only when the consumer accepts the new key (B5's signed request).
- `2026-09-21-a-selector-that-settles-on-the-first-qualifier-cannot-see-the-candidate-created-after-it.md`: the exact class of check (6) and M12 (S1).
- `best-practices/2026-06-02-grep-based-acs-over-multiregister-docs-must-scope-to-asserting-subsection.md`: scope a check to its block (the `id: suite` step, the setup-node step).
- `2026-11-07-a-required-shard-on-its-timeout-edge-made-the-merge-queue-a-coin-flip.md`: test-bun lands exactly on its budget (30 = 5 + 10 + 15); recorded under Risks.
- `2026-05-15-github-push-protection-rejects-synthetic-tokens-in-plan-prose.md`: tests generate keys at run time; no key-shaped literal enters a test file or this plan.

### Conventions

- `cq-test-fixtures-synthesized-only` and the binding brief: no test reads `$KEYWARD_HOME` or `~/.config/keyward`; every new test sets `KEYWARD_HOME` to a fresh `mkdtemp` directory and generates its keys there.
- `hr-menu-option-ack-not-prod-write-auth` and ADR-341 D3: `rotate-admin-keys`, `--promote`, `window`, `ack-recovery` and `deploy` are operator-only; no agent runs them against the real Worker.
- `cq-write-failing-tests-before`: each phase below writes the failing test first.
- `wg-use-closes-n-in-pr-body-not-title-to`: the PR body carries `Closes #13889` and `Ref #13942`.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality on this branch | Plan response |
|---|---|---|
| B5: "`--promote` … only after a request signed with the new full key succeeds" | Deploy's own smoke signs with `admin-full.key`, so after the rotation's deploy it would be refused (401, paged) before promote could run | G1: deploy's rotation mode runs promote itself after the apply; standalone `--promote` is the resume path |
| B5: "never opens or requires `age-identity.txt`" | `keygen` refuses if any of its three files exists, `age-identity.txt` included | `rotate-admin-keys` has its own name list (`admin-full.key`, `admin-lock.key`); a test with a FIFO named `age-identity.txt` proves it is never opened |
| D1: "exits non-zero unless `expect_kek`/`pinned_ipv4` match" | status names the expiry `not_after`, the request body `window_not_after`; status also carries `discard_unacked_recovery` | F6: compare all four, across the renamed field |
| #13942 S1: "restore timeout-minutes: 5 and the go.sum cache" | The step never had either (added without them by `cf166524f6`) | Add them, matching `ci.yml`; same work |
| #13942 S1: check (6) reads "the FIRST step ceiling" | Confirmed; M12 likewise picks the first string `cache-dependency-path`, which would become go.sum's | G4: anchor on `id: suite`, sum every step ceiling; M12 selects setup-node by `uses` |
| #13942 T1: "clears most of the 17 baselined rows" | One aggregated row; the scanner's guard window is per function head, so guards only at the bindings clear 1 of 17 | CTO H3: guards after the bindings only (17 → 16), no scanner-only guards; a tracking issue for the scanner change |

## CTO Rulings (binding, 2026-12-11)

Full text in `knowledge-base/project/specs/feat-one-shot-keyward-b1b-13889/decision-challenges.md`.

| # | Ruling (short form) |
|---|---|
| F1 | Promote checks both `.new` keys against the committed `ADMIN_KEYS` by signing a fixed local message and `verifySignature`, before sending anything; then one `status` signed with `admin-full.key.new` must return 200. No lock-key probe. |
| F2 | Deploy picks a key mode before the apply: normal (`admin-full.key` matches the committed full key) or rotation (both `.new` keys match the committed keys); anything else refuses before the apply. (Its smoke clause is replaced by G1.) |
| F3a | Promote is a closed per-key state machine: {current + .new}, {current ≡ .old + .new} (resume), {current new + .old, no .new} (done), {no current + .new} (lost key). Steps: `linkSync(current, .old)`, `renameSync(.new, current)`, fsync of the directory. Any other combination refuses. |
| F3b | `rotate-admin-keys` does not need the current keys; it refuses if any `admin-*.key.old` exists; it writes the pair through keygen's temp-dir-then-`linkSync` pattern. |
| F4 | No `--key-type` until #13779. |
| F5 | `ack-recovery` order: flag shape (64 hex, lowercased, else exit 64) → status `r_sha256` and sha256 of the exact `age_r` bytes → decrypt → length → sha256(R) → show. Mismatch: exit 1, nothing sent, no keyward-derived hash in any message. |
| F6 | `windowCore` with injected attend, send and status; after the 200 it requires the label entry, `open === true`, equal `expect_kek`, `pinned_ipv4`, `discard_unacked_recovery`, and `not_after === window_not_after`; on failure stdout is empty and the exit is 1; on success stdout prints the unchanged POST response. |
| F7 | S1 in scope with both `timeout-minutes: 5` and the go.sum cache; remove the workaround comment. |
| F8 | A "B-1b note" under ADR-341's 2026-12-10 amendment; no C4 change. |
| M1 | (Replaced by G1.) |
| M2 | README rotation runbook in this PR. |
| M3 | Tests for F2 mode selection, each F3 state and resume, F5's no-hash rule, F6's renamed field. |
| G1 | Rotation-mode deploy runs promote after `pqPostApply` and before smoke; rotation-mode pre-apply checks also refuse on any `.old`, on an F3 state other than {current + .new} or {no current + .new}, or on a `.new` that does not match; every post-apply failure says "applied, but <step> failed (...): run rotate-admin-keys --promote, then smoke"; standalone promote runs `pqPreflight` first (amended by H1: promote never runs it). |
| G2 | Rotate prints the public keys only after `attend(... "stored")`; a re-run with both `.new` files and no `.old` re-asks and prints keys derived from them; one `.new` refuses. |
| G3 | No ack override; README remedy (re-check the `keyward_enroll` source, never copy from `status`, then lock if substitution is suspected, investigate, re-enroll with `--expect-kek --discard-unacked-recovery`). |
| G4 | Check (6): suite ceiling from `id: suite` (>= 10), job >= sum of every step ceiling + 15; new mutation raising the Go step to 10 must go RED; APT comment and message reason rewritten; MW and APT bans stay. |
| H1 | (plan review) Promote never runs `pqPreflight` (amends G1): only local checks; a post-apply PQ failure in rotation mode says "run rotate-admin-keys --promote now (it needs no PQ check), then investigate the PQ path before smoke". |
| H2 | (plan review) Inside deploy, promote retries a 401 `signature` refusal 6 × 10 s; standalone promote tries once; exhausted retries are exit 1, never "deploy first" from inside deploy. |
| H3 | (plan review) T1: guards only after the two bindings (17 → 16), tracking issue for the scanner change; T3: definition first, guard before each trap, two traps, no forced-failure row. |
| H4 | (plan review) Extend the PAR stale-cache check to setup-go with one mutation; rewrite the MW comment and failure text to the real reason (an empty verdict reads as green). |
| H5 | (plan review) Roll back only a routine rotation; never restore keys after suspected compromise (the rollback mechanics are H7's). |
| H6 | (deepen) Take the `keyward_enroll` line only from the newest replace run's stdout, never by matching `status`; README row 14 rewritten; flags unchanged, `--enroll-line` cut. |
| H7 | (deepen) Rollback after an applied rotation is a reverse rotation (promote first, `.old` → `.new`, current files stay, revert PR, rotation-mode deploy); `rm .new` only when no rotation deploy applied. |
| H8 | (deepen) One shared `sanitizeRemote` in `readResponse` and all new messages; keyward values print only after a type check. |
| H9 | (deepen) `assertKeywardHome` (real dir, own uid, no group/other bits) before every key load; `readSecretFile` checks the owner. |

CPO plan-time sign-off (2026-12-11): approved with conditions P1 (threshold frontmatter and a per-class User-Brand Impact table, done below), P2 (bound the lock-key gap, rollback, recorded backup check: G1, G2 and the runbook), P3 (no ack override, README remedy: G3).

## Proposed Solution

### 1. `rotate-admin-keys` (B5, F3b, G2)

`keyward-admin rotate-admin-keys` (no flag except `--promote`), via an exported `rotateCore({home, attend, write})`:

1. `process.umask(0o077)` is set in `main()`'s `rotate-admin-keys` case (as `deploy` does), never inside the exported core, so tests do not change the `bun test` process umask; `home` comes from deps (production: `keywardHome()`); create it 0700 if absent (as `keygen` does).
2. **Rotation in flight** (checked first, plan review): any `.new` that verifies against the committed `ADMIN_KEYS`, or any mix of `.new` and `.old` files, refuses: "a rotation is in progress (its PR is merged): run rotate-admin-keys --promote, never delete these files". This stops the two refusals below from walking the operator into deleting the deployed key.
3. Refuse (AdminError, exit 1) if `admin-full.key.old` or `admin-lock.key.old` exists with no `.new`: "a previous rotation's .old file is still here: confirm the password manager holds that old key under its own entry, delete the .old file, and re-run".
4. Exactly one of `admin-full.key.new` / `admin-lock.key.new` present (and it matches no committed key): refuse "half a key pair: delete <file> and re-run".
5. Both `.new` present: generate nothing; go to step 7.
6. Neither present: sweep stale `.keygen-*` temp dirs (reuse `sweepKeygenTemps`), `mkdtempSync(join(home, ".keygen-"))`, `newKeyPair()` twice, write both with `{mode: 0o600, flag: "wx"}` inside the temp dir, `linkSync` each into `<name>.new` (link refuses an existing target), roll back the linked one on failure, then `fsyncPath(home)` (keygen's precedent at `keygen()` links without a directory fsync; `writePin` has one inline, so the shared helper is extracted from `writePin` and used by rotate and promote), remove the temp dir in `withSignalCleanup`. The name list is exactly `["admin-full.key", "admin-lock.key"]`: `age-identity.txt` is never named, stat'ed or opened.
7. Print to stderr which files were written (paths only) and the storage rule: store each `.new` under a new password-manager entry (for example `keyward/admin-full.key.new`), keep the old entries until promote and smoke are green, and check both entries back byte for byte before answering (the README gives `pass show keyward/admin-full.key.new | cmp - "$KEYWARD_HOME"/admin-full.key.new` and the same for the lock key). Then `attend('Type "stored" once both .new files are in the password manager: ', "stored")`. No answer, or a different one: exit 1, no public key printed, the `.new` files stay.
8. Derive each public key from its `.new` private key (`readSecretFile`, extractable pkcs8 import, `exportKey("jwk")`, re-import `{kty: "OKP", crv: "Ed25519", x}` as a public key, `exportKey("spki")`, standard base64). JWK `x` is base64url, which `crypto.js` `unb64` rejects, and the re-import removes any hand-written SPKI prefix. Print the `config.js` lines exactly as `keygen` does (`full: "…",` / `lock: "…",`), followed by the next steps: open the PR, merge it, then `deploy` (which promotes in rotation mode).

The derivation and the `.new`/`.old` state reading are exported helpers (`derivePublicKey(path)`, `classifyKey(home, role)`) so tests, `rotateCore`, `promoteCore` and `deployCore` share them (as built: there is no `rotationState(home)`; RV8 moved `rotateCore` onto `classifyKey`).

### 2. Promote (B5, F1, F3a, G1)

One exported core, `promoteCore(deps)`, used by `rotate-admin-keys --promote` and by deploy's rotation mode. It has its own deps, like `ackRecoveryCore`: `{home, signedStatus(keyPath), preflight, sleep, write}`; every path derives from `deps.home`, never from `keywardHome()` or `fullKeyPath()`.

1. **Read state** through the shared classifier `classifyKey(home, role) → {state, verifiesCommitted}` (advisor consult: one pure function, table-tested over presence × inode sharing × verify, used by `rotateCore`, `promoteCore` and `rotationMode`; built in Phase 3 before any consumer). Presence and inode identity come from `lstatSync(p, {bigint: true})` (bigint so 64-bit inode numbers compare exactly); `verifiesCommitted` loads the key with `loadPrivateKey` and signs a fixed local message, so the classifier reads secrets but never prints or sends them. For each key `k` in `[admin-full.key, admin-lock.key]`: which of `k`, `k.new`, `k.old` exist, whether `k` and `k.old` share `dev`/`ino`, and whether `k` and `k.new` do. Classify per F3a:
   - `pending`: `.new` present, `.old` absent, `k` absent or a different inode from `.new`.
   - `resume`: `.new` present, `.old` present and the same inode as `k`.
   - `done`: no `.new`, `.old` present, and `k` matches the committed key.
   - `idle`: no `.new` and no `.old`, and `k` matches the committed key: nothing to promote (exit 0, "nothing to promote").
   - anything else (an unrelated `.old`, `.old` without `k`, `k` and `.new` the same inode, a symlink, a non-regular file): refuse, naming the file and the one repair.
2. **Committed-key check (F1)**, before any network call, once for both keys: for every key still holding a `.new`, load it with `loadPrivateKey`, sign a fixed local message, and require `verifySignature(ADMIN_KEYS.<role>, sig, msg)` from `worker/src/crypto.js` (newly imported into the CLI). For a key in `done`, the same check runs on `k`. A mismatch refuses, naming both causes: "the .new keys do not match ADMIN_KEYS at origin/main: if the rotation PR is not merged, merge it first; if it is, these .new files are not the keys in that PR: restore them from the password manager", nothing sent. Nothing changes between the two keys inside one process, so this single check before the first rename is the check F3a requires before every rename.
3. **Deployed-key check (B5)**: promote runs the local checks `refuseInterceptionEnv` and `assertOriginPinned` and **no `pqPreflight`** (CTO H1, amending G1: only deploy, preflight and smoke run it; `window`, `lock`, `arm`, `status` and `ack-recovery` never did, and promote sends only a nonce-bound `status`). Then one `status` signed with `admin-full.key.new` (or with `admin-full.key` when the full key is already `done`) must return 200. Inside deploy (`{retry: true}`, CTO H2): a 401 refusal with `reason=signature` is retried 6 times 10 s apart through `d.sleep` (the old Worker version can still answer for a few seconds after the apply; each try raises one refusal page); any other status or reason fails at once; exhausted retries throw "applied, but promote failed (the Worker still refuses admin-full.key.new after 60 s): the Worker is live; re-run rotate-admin-keys --promote in a minute, then keyward-admin smoke". Standalone promote tries once and names both causes: "the Worker refuses admin-full.key.new: not deployed yet (deploy first), or deployed under a minute ago (re-run in a minute)". Rename nothing until it returns 200. A keyward refusal is converted to an `AdminError` (exit 1), not passed through as an `AdminRefusal` (exit 3).
4. **Renames**, full key first, then lock, each per F3a: if `k` exists and `k.old` does not, `linkSync(k, k.old)`; then `renameSync(k.new, k)`; then `fsyncPath(home)` (shared with `writePin`). Lost-key case (no `k`): a single `renameSync(k.new, k)`, then `fsyncPath`. A link-then-unlink would leave `k` and `k.new` as one file after a crash, and `rename(2)` between two names of one file succeeds without removing either, so promote could never finish.
5. **Success** means both `k` files verify against the committed keys and no `.new` remains. Print the promoted line (as built, `promotedLine`): both keys now hold the new keys, it lists only the `.old` files that exist, and it cites README step 6 for when to delete them. It prints no `pass show | cmp` commands of its own: README step 6 holds the one copy of that check. Idempotent: with both keys `done`, it prints the same line after the step-3 status check and changes nothing.

### 3. Deploy's rotation mode (F2, G1)

In `deployCore`, after `localChecks(d)` and before any token is read:

1. `mode = rotationMode(home)`:
   - `normal` when `admin-full.key` verifies against the committed full key (sign/verify as in F1), no `admin-*.key.new` exists, and `admin-lock.key`, if present, verifies against the committed lock key (it may live off the deploy machine, so absence is allowed). A crash between the full-key and lock-key renames leaves `admin-lock.key.new` in place, so the no-`.new` rule refuses that half-promoted home; a present lock key that matches neither refuses too. Leftover `.old` files from a finished rotation do not block a normal deploy.
   - `rotation` when the F3a state of both keys is `pending` (current present or absent, no `.old`) and both `.new` keys verify against the committed keys.
   - anything else (an in-flight `resume`/`done` mix, an `.old` beside a `.new`, a half pair, a key matching neither) refuses before the apply with the reason and "run rotate-admin-keys --promote" where a promote can finish it, sending nothing.
2. In rotation mode, print one stderr line before the apply's typed confirmation: "rotation mode: deploy will promote admin-full.key.new and admin-lock.key.new after the apply". Otherwise unchanged until the apply.
3. After `pqPostApply`, in rotation mode only: `await d.promote({retry: true})`. Then `d.smoke({pq: false, retrySignature: true})` on the normal `admin-full.key` path: rotation-mode smoke retries a 401 `signature` refusal with the same 6 × 10 s policy as promote (advisor consult: rollout may not be monotonic across edges, so smoke can still reach the old version once after promote's first 200).
4. **No-change plan in rotation mode** (a re-run after a crash between the apply and the promote): the early `if (!applied) return d.smoke({pq: true})` becomes, in rotation mode, `d.promote({retry: true})`, then `d.smoke({pq: true})` (deploy already ran `pqPreflight` before the plan). Smoke never signs with a key the deployed config has revoked.
5. **Messages in rotation mode.** Every failure from the moment the apply starts names the promote:
   - post-apply: a failed promote says `applied, but promote failed (<what>): the Worker is live; run rotate-admin-keys --promote, then keyward-admin smoke`; a failed smoke runs only after the promote succeeded, so it says `applied, promoted, but smoke failed (<what>): the Worker is live and the new keys are in place; re-run keyward-admin smoke (not rotate-admin-keys --promote, not deploy)`; a failed post-apply PQ check says instead (CTO H1): "applied, but the post-apply PQ check failed (...): the Worker is live and accepts only the new keys; run rotate-admin-keys --promote now (it needs no PQ check), then investigate the PQ path before keyward-admin smoke";
   - `applyWithRepin` failures (state ETag changed, pending ETag, apply non-zero) keep their `--accept-state-etag` text and append "; this is a rotation deploy: once the apply has succeeded, run rotate-admin-keys --promote before smoke".
   Post-apply failures are formatted once per mode by `appliedMessage(step, e, mode)` at the final `catch` (exit 1; as built, RV2 removed the planned `AppliedError` class), instead of matching the `"applied, "` prefix and rewriting `pqPostApply`'s "re-run keyward-admin smoke" suffix. Normal mode's formatted text stays byte-identical to today's messages (asserted by the existing tests).
6. `DeployDeps` gains `promote: (o) => Promise<void>` so `deployCore` wiring tests inject it, like `smoke`.

Smoke and every other verb (`window`, `lock`, `arm`, `status`, `ack-recovery`) keep `admin-full.key` / `admin-lock.key` only.

### 4. `ack-recovery --expect-r-sha256 H --expect-age-r-sha256 A` (B6, F5, G3)

- `COMMAND_FLAGS["ack-recovery"]` gains `"expect-r-sha256": "value"`, `"expect-age-r-sha256": "value"`.
- In `ackRecovery()`, before reading stdin or any key: both flags present and each matches `/^[0-9a-fA-F]{64}$/`, else `UsageError` (exit 64) naming the flag and "take it from the host's keyward_enroll line, never from status".
- `ackRecoveryCore` gains required `expectRSha256` and `expectAgeRSha256` (already lowercased). It re-checks their shape at run time (the `.js` tests call it without type checking), so a call without them throws instead of acking. New order:
  1. label entry, `recovery`, not acked, `age_r` is a string (unchanged).
  2. `entry.recovery.r_sha256 !== expectRSha256` → AdminError "keyward's r_sha256 for <label> differs from --expect-r-sha256: do not ack. Take the keyward_enroll line only from the stdout of the newest replace run for this label, never by matching status (a replayed older record would match an older line); if that newest line does not match, reopen the window with --discard-unacked-recovery and run the replace again, never try older lines. Re-check that the value came from the keyward_enroll line (not keyward_escrow, never status); if it did, keyward's record may be substituted (README §ack-recovery refused)".
  3. `await sha256Hex(entry.recovery.age_r) !== expectAgeRSha256` (the exact string, no trim) → the same shape of message for `age_r`.
  4. decrypt; `recoveryRToBase64(R)` length check (unchanged; it prints no hash).
  5. `sha256Hex(R) !== expectRSha256` → "the decrypted R does not match --expect-r-sha256: do not ack …".
  6. Show R, ask for the paste, post `{label, r_sha256: expectRSha256}`.
- The existing message `sha256(R) ${got} does not match the enrolled r_sha256 ${entry.recovery.r_sha256}` goes: no message prints `got`, `entry.recovery.r_sha256` or any hash of `age_r`. The expected values the operator typed may be echoed.
- README host exit-code table row 14 (`recovery_unacked`) is rewritten the same way (CTO H6): it currently says to use the `keyward_enroll` line that matches the label's `recovery.r_sha256`, which is selection by `status` and lets a replayed older record pass all three checks. The two `--expect-*` flags stay as named (B-2 consumes them); `--enroll-line` is cut.
- Never hash `status`'s `age_r` by hand to obtain an `--expect-age-r-sha256` value: that is the same laundering path as copying `r_sha256` from `status` (README §ack-recovery refused says so).

### 5. `window` settings read-back (D1, F6)

- Export `windowCore({body, attend, send, status, write})`: print the summary and warning (unchanged), `attend`, `res = await send(window request)`, then `st = await status()`; find `st.labels[].label === body.label`; require `entry.window` non-null, `entry.window.open === true`, `entry.window.expect_kek === body.expect_kek`, `entry.window.pinned_ipv4 === body.pinned_ipv4`, `entry.window.discard_unacked_recovery === body.discard_unacked_recovery`, `entry.window.not_after === body.window_not_after` (the Worker stores `window_not_after` unchanged, so strict equality holds). Return `res` only when all hold.
- A refused window POST still exits 3 (unchanged); only the read-back failures below are exit 1. Each prints nothing to stdout and names the next step:
  - a field differs: "the window for <label> is open with <field> = <keyward's value, printed only if it passes its type check (boolean, integer, IPv4 or null, 64-hex), else `<invalid>`>, not <requested>: do not dispatch the git-data replace. Re-run window with the intended flags (a new window replaces this one); if it differs again, run lock --lock-key and treat it like deploy_mismatch (README §Triage)". Window fields are not secrets; the type check stops a substituted keyward from writing terminal escape sequences (CTO H8).
  - the window is closed or null after a 200: "the window for <label> closed before it could be read back: a waiting host may have enrolled in it. Run status and check the label's enrollment before opening another window (README §Reboot or deadline during enrollment)".
  - the label entry is missing, or `status` fails (network, refusal, non-JSON): "the window for <label> opened but could not be read back (<why>): run status and compare expect_kek, pinned_ipv4, discard_unacked_recovery and not_after by eye, or re-run window; do not dispatch the replace until one of them matches".
- `windowCmd` becomes a thin wrapper around `windowCore` and prints `JSON.stringify(res)`. Stdout is unchanged on success and empty on failure.

### 6. #13942 fold-ins

- **T3 + T1 order** (`apps/keyward/host/build.test.sh` L25-28, CTO H3): define the inline `assert_fixture_dir` (byte-equal copy of `plugins/soleur/test/test-helpers.sh` L367-376, with the canonical-copy header comment the hook suites carry) before the `mktemp` lines, so its function head does not move the scanner's windows; bind `tmp`, `assert_fixture_dir "$tmp"`, `trap 'rm -rf "$tmp"' EXIT`; bind `outbase`, `assert_fixture_dir "$outbase"`, re-set `trap 'rm -rf "$tmp" "$outbase"' EXIT`. A guard precedes each trap that would `rm -rf` its root; a failing second `mktemp` now removes `$tmp`; no `outbase=""` workaround; no regression row forcing the second `mktemp` to fail (a two-line ordering visible on reading, CTO H3).
- **T1** (CTO H3): no guards that exist only for the scanner. `tmp` and `outbase` are never rebound, so the two guards above protect every use at run time. The scanner credits a guard only inside the window of the nearest preceding function head, so the row moves 17 → 16 (measured on scratch copies; re-measure after the reorder). Regenerate with `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline` and confirm the diff touches only the build.test.sh row. Clearing the remaining rows needs a scanner change (per-file guard credit for never-rebound roots): work files a tracking issue for it and the #13942 comment says "T1 cleared 1 of 17; the rest needs a scanner change (#<new issue>)".
- **T2**: add a dated line to the baseline header's movement list, in the existing format: `# 2026-12-11 (#13942 T1/T2): apps/keyward/host/build.test.sh 17->16 (assert_fixture_dir on $tmp and $outbase after their bindings). The scanner credits a guard per function-head window and cannot resolve realpath, so the other rows stay as other-cmdsubst until the scanner change (#<new issue>).` (16 from the regenerated row.)
- **S1** (`.github/workflows/main-health-monitor.yml`, job `test-bun`): Setup Go (keyward-host) gets `timeout-minutes: 5`, `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`, identical to `ci.yml` L1921-1927; the L455-459 workaround comment is replaced by ci.yml's comment text.
- **G4** (`plugins/soleur/test/main-health-monitor-workflow.test.sh`):
  - check (6): per leg job, find the suite ceiling with `re.search(r'^        id: suite\s*\n        timeout-minutes:\s*(\d+)', _b, re.M)`; no match → fail "<job>: no id: suite step with a timeout". Keep the 10-minute floor on it. Sum `re.findall(r'^        timeout-minutes:\s*(\d+)', _b, re.M)`; require `job >= sum + 15`. The ok line names each leg's job ceiling and step sum.
  - M12 (`_m_stale_cache`): select the step with `str(step.get("uses","")).startswith("actions/setup-node@")` (the PAR check's predicate) and rewrite its `cache-dependency-path`; return False when no such step exists.
  - Check (6) moves into a function, `ceiling_problems(text) -> list[str]`, called on the module-level comment-stripped text. The existing M-table harness (`_mutant_kinds`) re-runs only `parity_violations` and `perm_violations` on YAML copies, so a row there never reaches check (6); `ceiling_problems` gets its own small mutation list (text edits on a copy of `stripped`), with ids in a new `C` series (`C1`…) because `M13` is already `_m_after_suite`. Rows: the Go step at 10 (RED, names test-bun and 35), `id: suite` removed from test-bun (RED), a second 5-minute step ceiling in test-bun (RED, 40), the test-bun suite at 9 (RED, floor). Each row asserts its edit changed the text before checking the verdict.
  - APT comment (L998-1001) and failure message (L1013-1014): the reason becomes "check (6) sums every step ceiling into the job budget, and the apt step is already bounded by apt-install-retry.sh (W5 pins its 690 s)". The MW comment stays (it already states the sum rule).
  - MW comment (L958) and failure text (L971), CTO H4: check (6) sums only `LEG_JOBS` and mintwatch runs in `report`, so the "sum" reason is false. The real reason: a step-level kill skips the `echo "verdict=..." >> $GITHUB_OUTPUT` line, the verdict is empty, and the closer's `!= 'red'` test reads empty as green, so a red run is reported green. Both texts say this.
  - PAR stale-cache check (~L1172), CTO H4: extend its `uses` predicate to `actions/setup-go@` too, so the new `apps/keyward/host/go.sum` path is checked to exist; add one mutation (go.sum path renamed to a missing file → RED).

### 7. Docs

- `apps/keyward/README.md`:
  - The `bin/keyward-admin.ts` commands row adds `rotate-admin-keys`.
  - §Files table: rows for `admin-full.key.new`, `admin-lock.key.new` (made by `rotate-admin-keys`; into the password manager before the PR) and `admin-full.key.old`, `admin-lock.key.old` (made by promote; delete once the password manager holds the new keys; `rotate-admin-keys` refuses while one exists).
  - New §Rotating the admin keys (M2, G1, CPO P2), every step as a copy-paste command block:
    1. `rotate-admin-keys`; store each `.new` file under its own new password-manager entry (old entries stay until step 6), check both back with `cmp`, type `stored`.
    2. PR with the printed `config.js` lines.
    3. Merge, then deploy at once. Between merge and deploy the watcher pages `deploy_mismatch` naming only `config.js`: that page is expected; locking is safe (the old lock key still works) but not needed, and an operator who locks re-arms with the new full key after step 4.
    4. `deploy` announces rotation mode, applies, promotes, smokes. Up to six `refusal` (signature) pages from the promote's readiness retries are expected in the first minute (CTO H2).
    5. If deploy says "applied, but … run rotate-admin-keys --promote", do exactly that, then `smoke`, before anything else.
    6. Once smoke is green, one password-manager lifecycle: rename the old entries to a dated retired name (`keyward/admin-full.key.retired-<date>`), move the `.new` entries to the canonical names (`keyward/admin-full.key`), then delete the `.old` files (`rm "$KEYWARD_HOME"/admin-full.key.old "$KEYWARD_HOME"/admin-lock.key.old`). The retired entries are the rollback source from then on and are deleted at the next rotation's step 6; no `.new` entry outlives its rotation, so the next rotation cannot overwrite the only backup of the live key.
    - The gap: between the apply and the promote both old keys are revoked, so `lock --lock-key` answers 401 until promote succeeds. Promote needs no PQ check (CTO H1), so a PQ failure after the apply never blocks it.
    - Rollback (routine rotation only; CTO H5, H7), exact commands:
      - No rotation-mode deploy has applied yet (deploy never printed "applied", and a `status` signed with `admin-full.key.new` is refused): `rm "$KEYWARD_HOME"/admin-full.key.new "$KEYWARD_HOME"/admin-lock.key.new`, close the `config.js` PR or revert it if merged, deploy.
      - A rotation-mode deploy applied: run `rotate-admin-keys --promote` first, then roll back as a reverse rotation: `mv admin-full.key.old admin-full.key.new` and the same for the lock key, inside `$KEYWARD_HOME`, leaving the current files in place; revert the `config.js` PR, merge, deploy. Deploy sees both `.new` files matching the reverted committed keys, runs in rotation mode and promotes seconds after the apply, so `lock --lock-key` never stays dead for the life of the revert PR. Moving the current files aside instead would recreate the lost-key state and leave no `.old`.
      - A rotation started for suspected compromise is never rolled back: start a new rotation instead.
  - §Operating: the `window` line notes the `status` read-back and exit 1 on different settings; the `ack-recovery` line becomes `pass show keyward/age-identity | bun $A ack-recovery --label prd --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>` with "both values from the host's keyward_enroll line, never from keyward_escrow or status". New paragraph "ack-recovery refused" with G3's remedy. The steady-state replace paragraph names the `--expect-*` flags. The "ack-recovery refused" remedy's host replace step starts with `arm` when the label was locked (an enroll on a locked label refuses with `locked`, exit 14), and states that an enrolled host never re-enrolls on its own (no `--reenroll`), so "re-enroll" means a git-data host replace. Where the `keyward_enroll` line is read from in production (without SSH) is B-2's channel (#13890); until then this command has no production use.
  - §Triage `deploy_mismatch` row gains one line: "if you just merged a `config.js` rotation PR, this page is expected: deploy now (§Rotating the admin keys)".
  - The exit-codes paragraph's "after an apply, re-run smoke" gains "(after a rotation deploy: rotate-admin-keys --promote first, then smoke)". No new exit code.
  - Agent-safe paragraph: `rotate-admin-keys` is operator-only (it writes admin keys and asks for typed input).
- `HELP` in `keyward-admin.ts`: the `rotate-admin-keys [--promote]` row, with `--promote` described as the resume step after a deploy that printed "applied, but"; one line saying `deploy` runs in rotation mode by itself when both `.new` files match the committed keys; the new `ack-recovery` form; the `window` read-back sentence; `rotate-admin-keys` among the commands that need a typed answer.
- ADR-341: append "**B-1b note (2026-12-11, #13889).**" under the 2026-12-10 amendment, recording F1, F3, G1, G2, F5 and F6 and linking `decision-challenges.md`.

### 8. Shared hardening (CTO H8, H9)

- **One sanitizer for keyward-controlled text** (`sanitizeRemote(text)`): `readResponse` (the single place every refusal reason and error body passes through, today printing `text.slice(0, 200)` and `j.reason` raw) and every new message that quotes a keyward value use it. As built (RV13), one class `REMOTE_UNSAFE_RE` (`[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]`: every control and format character and the line/paragraph separators) serves two sinks: `sanitizeRemote` strips it from error text and caps it at 200 code points, and `remoteJson` (success JSON on stdout, and the smoke `/health` error text) escapes each such character as `\uXXXX`; indentation newlines stay, and space separators (Zs) are untouched. A keyward value quoted as data prints only if it passes its type check (hex of the expected length, base64, integer, boolean, IPv4 or null), else `<invalid>`.
- **`$KEYWARD_HOME` check** (`assertKeywardHome(home)`): `lstat` the home; require a real directory (not a symlink), owned by `process.getuid()`, with `mode & 0o077 === 0`; refuse naming the repair (`chmod 700 <home>`). Called before every key load (`loadPrivateKey`, `readSecretFile` callers, `classifyKey`). `readSecretFile` gains `st.uid === process.getuid()`. `keygen` already creates the home 0700, so a home it made passes.

## Files to Edit

- `apps/keyward/bin/keyward-admin.ts`
- `apps/keyward/worker/test/admin-cli.test.js`
- `apps/keyward/README.md`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- `apps/keyward/host/build.test.sh`
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`
- `.github/workflows/main-health-monitor.yml`
- `plugins/soleur/test/main-health-monitor-workflow.test.sh`

## Files to Create

None. (`knowledge-base/project/specs/feat-one-shot-keyward-b1b-13889/decision-challenges.md` and `tasks.md` are planning artifacts.)

## Implementation Phases

Each phase writes its failing tests first (`cq-write-failing-tests-before`), then the code. Test command: `cd apps/keyward/worker && bun test test/admin-cli.test.js 2>&1 | tail -40`.

1. **ack-recovery (B6).** Tests: a missing flag and malformed hex → UsageError 64 with nothing read; each of the three mismatches (status `r_sha256`, sha256 of `age_r`, decrypted R) refuses with `decrypt`/`prompt`/`post` call counts as specified (`decrypt` not called for the first two), nothing written; no refusal message contains keyward's `r_sha256`, sha256 of `age_r`, or sha256(R) (P5); uppercase hex accepted; an `age_r` ending in `\n` hashed exactly (a value computed after `trim()` refuses); the round-trip test passes the new required values. Then the code.
2. **window (D1).** Tests on `windowCore` with the in-memory Worker: matching window → returned value equals the POST response; each of `expect_kek`, `pinned_ipv4` (including `--no-pin` null on `rehearsal`), `discard_unacked_recovery`, `not_after` tampered in the status answer → AdminError naming the field and nothing written to stdout; missing label entry; `open: false`; status throws → "could not be verified". The `not_after` row compares `window_not_after` to `not_after` (M3). Plus: a closed/null window after the 200 gets the "closed before it could be read back" message, and a refused POST still exits 3.
3. **classifier, then rotate-admin-keys (B5, G2).** First `classifyKey` with a table test over every presence × inode-sharing × verify combination; and the `deployWorld()` real-keypair fixture change (moved here from Phase 5, committed alone with the existing suite green). Then rotate. Tests with `KEYWARD_HOME` = a fresh tmp dir and an injected `attend`: writes both `.new` at 0600 in a 0700 dir; refuses an existing `.old`; refuses a half pair; a re-run with both `.new` regenerates nothing (bytes unchanged) and prints the same public keys; no `stored` → exit 1 and no key on stdout; `age-identity.txt` created with `mkfifo` in the home is never opened (the run finishes; a read open would block); printed public keys verify signatures made by the `.new` private keys. Plus: the in-flight states (a `.new` matching the committed keys; a `.new` + `.old` mix) refuse with "run rotate-admin-keys --promote", checked before the `.old` and half-pair refusals.
4. **promote (F1, F3a).** Tests: each F3a state (pending with and without current; resume after a simulated crash between `linkSync` and `renameSync`; done; lost key) against the in-memory Worker with `ADMIN_KEYS` set to the new public keys; refusal when `ADMIN_KEYS` still hold the old keys (no request sent, no rename); refusal when the deployed Worker rejects the new key (401) with no rename; an unrelated `.old` refuses; the lock key is renamed only after the full key's rename and a passing re-check; idempotent second run. Plus: `idle` (nothing to promote) exits 0; `k` and `.new` sharing an inode refuses; the lost-key case is one `renameSync`; a 401 becomes exit 1, not 3.
5. **deploy rotation mode (F2, G1).** Extend the `deployCore wiring` suite: mode selection (normal, rotation, refusal before apply for `.old` present, half pair, neither key matching), with the injected `run` recording that no terraform command ran on a refusal; rotation-mode order `… apply, re-pin, post-apply PQ, promote, smoke`; each post-apply failure step's message starts with `applied, but` and names `rotate-admin-keys --promote`; normal mode's message unchanged. Plus: normal mode refuses a half-promoted home (full done, lock pending); the rotation-mode no-change plan runs pqPreflight, promote, smoke; `applyWithRepin` failures in rotation mode name `--promote`; the real `pqPostApply` failing (injected `run` returning curl exit 35) gives the rotation message; the rotation-mode stderr announcement; one normal-mode deploy after a simulated rollback (`.old` moved back, `ADMIN_KEYS` restored to the old keys) succeeds (CPO note 2). The `deployWorld()` fixture (Phase 3) already holds real keys: it used placeholder `ADMIN_KEYS` strings and no `admin-full.key`, which the new normal-mode check would refuse in its ~36 existing calls. Also: an end-to-end rotation-mode deploy with no current keys (lost-key `pending`), proving no pre-apply step loads `admin-full.key`; normal mode with `admin-lock.key` absent deploys; normal mode with a non-matching `admin-lock.key` refuses; rotation-mode smoke retries a signature 401; `appliedMessage(step, e, mode)` formatting per mode.
6. **HELP, README, ADR-341.** Tests: HELP contains the new forms; `rotate-admin-keys` is not in the agent-safe sentence; README contains the `--expect-r-sha256` form and the rotation section heading (anchor strings, per `cq-assert-anchor-not-bare-token`). Plus (CTO H6, H8, H9): README row 14 anchor test (no "matches the label's" selection wording); `sanitizeRemote` table test (C0, DEL, C1, U+2028/2029, length cap); `readResponse` refusal with escape bytes; `assertKeywardHome` with 0700, 0755, symlinked and foreign-owned homes (uid through deps); `readSecretFile` foreign owner; a reverse-rotation rollback (`.old` renamed to `.new`, committed keys reverted) deploys in rotation mode and promotes, and `rotate-admin-keys` has no refusal that blocks it.
7. **#13942 T3, T1, T2.** Edit `build.test.sh`; run `bash apps/keyward/host/build.test.sh 2>&1 | tail -20` with the local Go (`export PATH=/var/tmp/claude-go/go/bin:$PATH GOPATH=/var/tmp/claude-go/gopath GOCACHE=/var/tmp/claude-go/cache GOTOOLCHAIN=local GOFLAGS=`); run `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh 2>&1 | tail -5`; regenerate the baseline; add the T2 line; run `bash plugins/soleur/test/fixture-relative-assert.test.sh 2>&1 | tail -5`.
8. **S1 and G4.** First the test changes (check (6) sum and anchor, M12 target, new mutation) and run `bash plugins/soleur/test/main-health-monitor-workflow.test.sh 2>&1 | tail -30` against the unchanged workflow (it must stay green: today each job's step sum equals its suite ceiling); then edit the workflow step and run it again; then the workflow-consumer suites below.

### Research Insights (deepen-plan, test design)

- **Crash states come from an injected fs seam, not from the test.** `promoteCore`'s deps carry `{link, rename, fsyncDir}` (production: `node:fs`; no `unlink`, since promote never unlinks a key file, per step 4's link-then-rename; its sweep of stale `.keygen-*` temp dirs older than 60 s sits outside the seam); a crash test passes a seam that throws after a named step, then runs promote again for real. A test that builds the crashed state with its own `linkSync` never executes the mutated code (Guard 3 rows 3 and 10).
- **The "Worker refuses the new key" case uses a `signedStatus` stub**, because the in-memory Worker and F1 read the same `ADMIN_KEYS` object, so "committed keys match but deployed Worker refuses" cannot be built from it.
- **Retries are asserted through the injected `d.sleep`**: the recorded sleep values, the attempt count and the no-retry cases (H2); no wall-clock waits anywhere.
- **Tests that read stdin or could block run in a subprocess with a hard timeout**: the `ack-recovery` exit-64 tests run `main()` via `Bun.spawn` with stdin closed, `KEYWARD_URL` pointing at an `example.invalid` origin and `timeout`; the FIFO `age-identity.txt` test runs `rotateCore` in a subprocess, because a synchronous open on a FIFO blocks the event loop and bun's per-test timeout would never fire. The FIFO proves "never opened"; it cannot prove "never stat'ed", and the PR says so.
- **Mode assertions pin the umask**: the home under test is a not-yet-existing subdirectory of the `mkdtemp` dir, and the call runs under `process.umask(0o022)` in try/finally, so a missing `mode` on `mkdirSync`/`writeFileSync` shows.
- **Unobservable properties are stated, not implied**: no test observes `fsyncPath`; Guard 5's `$outbase` guard and the H3 trap order are review-checked.

## Workflow-consumer suites to run before ready

`.github/workflows/main-health-monitor.yml` changes (one step). Before marking the PR ready, run each from the worktree top level (`cd "$(git rev-parse --show-toplevel)"`, `export CLAUDE_PLUGIN_ROOT="$(git rev-parse --show-toplevel)/plugins/soleur"`), each piped through `tail -n 30`:

- `bash plugins/soleur/test/main-health-monitor-workflow.test.sh` (the structural suite: check (6), M12, the new mutation, MW, APT, 8k).
- `bash plugins/soleur/test/pr-fanout-ledger.test.sh` (named by the brief; reads only `pull_request` workflows, so expected unaffected).
- `bash .github/scripts/test/test-apt-install-retry.sh` (W2/W5 read step ceilings in every workflow).
- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh` (version and SHA pins in this workflow; the Go step's pin is unchanged).
- `bash plugins/soleur/test/scripts-shard-totality.test.sh` and `bash plugins/soleur/test/scripts-shard-totality-mutations.sh` (read matrix rows and copy this workflow).
- `bash scripts/test-all-webplat-gate.test.sh`, `bash scripts/test-all-killed-classification.test.sh`, `bash scripts/followthroughs/jobs1-stopgap-7432.test.sh` (read tokens from this workflow).
- `bash .github/scripts/test/test-check-workflow-duplicate-keys.sh` (a step gains keys).
- `bun test apps/web-platform/test/adhoc-npm-install-pin-table.test.ts apps/web-platform/test/c4-likec4-version-pin.test.ts` (both name `main-health-monitor`; run only these two files).
- Re-derive before ready: `git grep -ln "main-health-monitor" -- '*.sh' '*.ts' '*.py' | grep -v '^knowledge-base\|apps/web-platform/server\|apps/web-platform/app'`, and run any test the list adds.

Also: `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash apps/keyward/host/build.test.sh`, `bun test apps/keyward/worker/`, `bash plugins/soleur/test/c4-count-parity.test.sh` (backs "no C4 impact"), and `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-11-feat-keyward-b1b-rotate-admin-keys-ack-recovery-plan.md`. No whole-repo battery runs locally (the host is loaded); CI runs the shards.

## Open Code-Review Overlap

None. Queried `gh issue list --label code-review --state open` (200) for every planned path and for `keyward-admin`, `ADR-341`, `main-health-monitor`; no body names one. #13942 (not labelled `code-review`) is folded in partially and stays open (`Ref #13942`); a comment on it will list T1, T2, T3 and S1 as done and items 1-4 and CQA-V1/V2 as still owned by B-2.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at merge time (no host, Worker or production change). Later, through the operator: a rotation that cannot complete leaves keyward without a working full key, so no new enrollment window opens and, after slice C, a git-data host that needs re-enrollment stays locked and users see B-3's "git-data temporarily unavailable" state; a wrong `ack-recovery` acceptance saves a recovery secret that does not open the volume, so a later break-glass fails and users lose access to their repositories until the KEK-intact path runs.
- **If this leaks, the user's data is exposed via:** a stolen `admin-full.key.new` or `.old` file (each is a full admin key until the deploy revokes it or the next rotation replaces it); the 401 window in which `lock --lock-key` cannot stop releases during a compromise; an operator who pastes keyward's own hashes back as `--expect-*` values, laundering a substituted R.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the admin keys and the recovery secret guard every user's git data at once, so one operator mistake on either path is a data-availability or custody incident for all users, not an aggregate trend.

Per failure class (CPO P1):

| Failure | What the user sees | Bound |
|---|---|---|
| B-1b merged | nothing | CLI only |
| Lock-key 401 gap between the rotation apply and promote | nothing unless a compromise coincides; then releases cannot be stopped until promote runs | G1: seconds inside deploy; a post-apply failure names `--promote` as the next command |
| New full key lost after the rotation deploy | no new windows; after slice C, B-3's unavailable state on the next re-enroll | G2: keys printed only after the backup is attested; README rollback (revert the PR, redeploy with the old keys) |
| `ack-recovery` refused | nothing now; break-glass stays unavailable for that R until a re-enroll | G3 remedy in the README; no override flag |
| `window` mismatch | nothing; the operator re-opens the window before dispatching the replace | exit 1 before B-2's dispatch |

`requires_cpo_signoff: true`: CPO signed off at plan time with conditions P1-P3 (addressed above). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "keyward-admin is an operator-run CLI with no daemon; every signed call it makes (status, window, ack-recovery) is recorded by the keyward Worker as a Sentry `admin` event, and every refused call as a `refusal` error event that pages"
  cadence: "per operator invocation"
  alert_target: "keyward Sentry project (EU, component=keyward) for refusals; the operator's terminal for local refusals"
  configured_in: "apps/keyward/worker/src/control-do.js adminControl() emit; apps/keyward/worker/src/telemetry.js"
error_reporting:
  destination: "stderr line `keyward-admin: <message>` and the exit code (1 local error or refusal, 3 keyward refusal, 64 usage); Worker-side refusals in the keyward Sentry project"
  fail_loud: "every new check exits 1 with a message naming the failed comparison and the next command; a post-apply failure starts with `applied, but`"
failure_modes:
  - mode: "rotation deploy applied but promote failed"
    detection: "deploy exits 1 with `applied, but promote failed`, naming `rotate-admin-keys --promote`; any later full-key call with the old key raises a `refusal` (signature) event that pages"
    alert_route: "operator terminal; keyward Sentry refusal page"
  - mode: "ack-recovery expected-hash mismatch (possible substituted R)"
    detection: "ack-recovery exits 1 before showing R; the label's R stays unacknowledged, so /health degrades after 24 h and Better Stack pages (existing recovery_pending alarm)"
    alert_route: "operator terminal; Better Stack /health page after 24 h"
  - mode: "window opened with settings other than requested"
    detection: "window exits 1 with the differing field; an enroll in that window still fails closed at keyward (kek_exists or ip refusal event, paged)"
    alert_route: "operator terminal; keyward Sentry refusal page"
  - mode: "stalled Go download in the main-health-monitor test-bun leg"
    detection: "the Setup Go step's 5-minute ceiling kills it and the leg's always() stage/upload steps report the failure to the monitor"
    alert_route: "main-health-monitor report job (existing Sentry check-in and issue filer)"
logs:
  where: "operator terminal (stderr); keyward Sentry events; GitHub Actions run logs for the workflow change"
  retention: "Sentry project retention; GitHub Actions log retention (90 days)"
discoverability_test:
  command: bun apps/keyward/bin/keyward-admin.ts --help
  expected_output: "rotate-admin-keys"
```

The discoverability probe reads no key and makes no network call (`main()` prints `HELP` before `baseUrl()` and before any key load).

## Encryption Posture

No new persistent store and no new connection: the new code reads and writes files only in the operator's existing `$KEYWARD_HOME` (0700, files 0600, as `keygen` does), and every request goes to the existing ORIGIN through `adminRequest` + `send`. The `operator machine -> keyward` row in `scripts/encryption-posture-ledger.json` is unchanged.

## Guard Contract

### Guard 1 — ack-recovery expected-hash gate

**Property.** `ack-recovery` shows R and sends an acknowledgment only when the operator-supplied `--expect-r-sha256` equals keyward's `r_sha256` and sha256(R), and `--expect-age-r-sha256` equals sha256 of keyward's exact `age_r` bytes; no failure message carries a keyward-derived hash.

**Assembly.** The single chokepoint is `ackRecoveryCore()` (the only caller of `post` for `ack-recovery`), reached from `ackRecovery()` (flag parse and shape check) via `main()`. Inputs: `parseArgs` `COMMAND_FLAGS["ack-recovery"]`, `status.labels[].recovery.{r_sha256, age_r}`, `decrypt()`'s output. Outputs: `write()` (shows R), `prompt()`, `post()`, and every `AdminError` message thrown on the path.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the `age_r` hash comparison (step 3) | RED: the substituted-`age_r` test acks |
| 2 | Compare `sha256(age_r.trim())` instead of the exact bytes | RED: the trailing-newline test refuses a correct run |
| 3 | Make `--expect-age-r-sha256` optional in `ackRecovery()` (default to the status value) | RED: the missing-flag test does not exit 64 |
| 4 | Move the decrypted-R comparison after `write()` | RED: the wrong-R test sees R written |
| 5 | Put `entry.recovery.r_sha256` back into the mismatch message | RED: the no-keyward-hash test finds it in the message |
| 6 | (dispatch) `ackRecoveryCore` skips every comparison when `expect*` is undefined | RED: the core test called without expectations must throw, not ack |
| 7 | (second member) the `r_sha256` comparison stays, the `age_r` one always passes | RED: the `age_r`-only substitution test acks |
| H1 | (harness) the substitution test leaves the in-memory status unsubstituted | RED: the test first asserts its status differs from the enrolled record |
| H2 | (must-PASS) uppercase hex for both flags with a correct record | PASS (acks) |

### Guard 2 — window settings read-back

**Property.** `window` prints success and exits 0 only when keyward's own status for the label shows an open window whose `expect_kek`, `pinned_ipv4`, `discard_unacked_recovery` and `not_after` equal what was sent.

**Assembly.** One chokepoint, `windowCore()`; `windowCmd()` is its only production caller and prints only `windowCore`'s return value. The status answer flows from `statusJson()` (production) or the injected `status` (tests). The four compared fields are every field of `windowBody()`'s output except `label`, which selects the entry.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the `pinned_ipv4` comparison | RED: the tampered-pin test exits 0 |
| 2 | Compare `entry.window.window_not_after` (absent) with `body.window_not_after` loosely | RED: the tampered-expiry test exits 0 |
| 3 | Print the POST response before the status read | RED: the mismatch tests find stdout non-empty |
| 4 | (dispatch) skip verification when `status()` throws | RED: the status-failure test exits 0 |
| 5 | (second member) check `expect_kek`, then return at the first matching field | RED: a status with only `discard_unacked_recovery` tampered exits 0 |
| H1 | (harness) the tamper helper changes a field `windowCore` never reads | RED: each tamper test asserts its status differs from the untampered one in exactly the named field |
| H2 | (must-PASS) `--no-pin` on `rehearsal`, `pinned_ipv4: null` on both sides | PASS |

### Guard 3 — promote and rotation-mode deploy

**Property.** No admin key file is renamed or replaced unless both `.new` keys verify against the committed `ADMIN_KEYS` and the deployed Worker has just accepted a status signed with the new full key; after deploy's pre-apply mode check passes, the promote it runs cannot refuse on local file state.

**Assembly.** Chokepoints: `classifyKey(home, role)` (the only reader of `.new`/`.old` presence and inode identity, shared by `rotateCore`, `promoteCore`, `rotationMode` and `withRotationHint`, which also classifies both keys through `classifyKey` before it adds the rotation hint; RV11), `promoteCore()` (the only caller of `linkSync`/`renameSync` on `admin-*.key*` outside `keygen` and `rotateCore`; it never unlinks a key file, and promote and rotate sweep only stale `.keygen-*` temp dirs older than 60 s), and `rotationMode()` in `deployCore` (the only pre-apply decision). Callers of `promoteCore`: `rotate-admin-keys --promote` in `main()` and `deployCore` rotation mode via `d.promote`. Every key consumer is enumerated so none silently changes key: `windowCmd`, `lockCmd` (full and lock), `armCmd`, `statusJson` (status and smoke), `ackRecovery`; none signs a request with a `.new` key (on a 401 `signature` refusal `withRotationHint`, and on a missing `admin-full.key` `missingKeyRepair` in `loadPrivateKey`, classifies both keys, which for each admin key reads its `.new` file, or its current file when there is no `.new`, and signs/verifies it locally against the committed keys; RV11, RV14. Only the commands that load `admin-full.key` reach that missing-file path: `lock --lock-key` reads `admin-full.key` only after a 401, and a missing `admin-lock.key` gets the password-manager text and reads no other key file) (one test runs `status` and `lock --lock-key` with only `.new` files present and expects "missing:"; the other verbs share `fullKeyPath()`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip the committed-key check (F1) | RED: the stale-checkout test asserts zero requests sent (the Worker would refuse anyway, so "no rename" alone is vacuous) |
| 2 | Rename before the deployed-key status call | RED: the 401 test (a `signedStatus` stub returning 401 `signature`; the in-memory Worker shares `ADMIN_KEYS` with F1 so it cannot produce this state) finds a renamed file |
| 3 | Use `renameSync(k, k.old)` instead of `linkSync` (no same-inode resume) | RED: the injected-crash test (`promoteCore`'s fs seam throws after the first step) leaves a state the next run cannot resume |
| 4 | Accept an unrelated `.old` as `resume` (drop the inode comparison) | RED: the unrelated-`.old` test promotes |
| 5 | (dispatch) `rotationMode` returns `normal` when nothing matches | RED: the neither-key-matches test reaches terraform |
| 6 | (second member) the F1 check covers only the full key's `.new` | RED: the lock-key-mismatch test renames `admin-lock.key` |
| 7 | (order) move the promote call after smoke in `deployCore` | RED: the wiring test's recorded order differs |
| 8 | `statusJson` falls back to `admin-full.key.new` when `admin-full.key` is missing | RED: the only-`.new`-present test for status succeeds |
| 9 | `rotationMode` ignores `admin-lock.key.new` when choosing `normal` | RED: the half-promoted test (full done, lock pending) deploys |
| 14 | A pre-apply deploy step loads `admin-full.key` in rotation mode | RED: the lost-key rotation deploy (no current keys) refuses |
| 10 | Lost-key promote uses `linkSync` + `unlinkSync` | RED: the injected-crash test (fs seam throws between the two calls) leaves `k` and `.new` as one inode, which the next run refuses |
| 15 | Retry count or interval changed (H2) | RED: the retry test asserts 1 + 6 attempts and `d.sleep` called with exactly six 10000 ms values |
| 16 | A 401 with a reason other than `signature`, or standalone promote, is retried | RED: the no-retry tests assert exactly one attempt |
| 17 | Exhausted retries say "deploy first" inside deploy | RED: the exhausted-retry message test |
| 18 | Rotation-mode smoke without `retrySignature` | RED: the smoke-after-promote test with one signature 401 fails the deploy |
| 11 | Rotation-mode no-change plan returns straight to smoke | RED: the re-run-after-crash wiring test records smoke without promote |
| 12 | `appliedMessage(step, e, mode)` formats with the normal-mode text in rotation mode | RED: the rotation PQ-failure test (real `pqPostApply`, injected `run` returning curl exit 35) says "re-run keyward-admin smoke" |
| 13 | `rotateCore` checks the `.old` refusal before the in-flight check | RED: the mixed-state test is told to delete `.old` |
| H1 | (harness) a new suite forgets the `ADMIN_KEYS` restore | RED: a guard test compares `ADMIN_KEYS` with a frozen copy taken at module load (a `beforeEach` snapshot would adopt a leak as its baseline) |
| H2 | (must-PASS) lost-key promote (no current file, `.new` present, deployed) | PASS |

### Guard 4 — check (6) job budget in main-health-monitor-workflow.test.sh

**Property.** Every leg job's `timeout-minutes` is at least the sum of all its step-level `timeout-minutes` plus 15, and its `id: suite` step's ceiling is at least 10.

**Assembly.** Every job in `LEG_JOBS` (`test-webplat`, `test-webplat-mutations`, `test-bun`, `test-scripts`, `test-scripts-heavy`, `test-infra`); within each, every step-level `timeout-minutes` line (8-space indent in the comment-stripped block), not the first; the suite ceiling selected by adjacency to `id: suite`. M12's target is the setup-node step selected by `uses: actions/setup-node@`, not by position.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Raise the keyward-host Setup Go `timeout-minutes` to 10 (`C1`, in `ceiling_problems`' own list) | RED (35 > 30) |
| 2 | (dispatch) remove `id: suite` from the test-bun suite step | RED ("no id: suite step with a timeout") |
| 3 | (second member) add `timeout-minutes: 5` to a later step in test-bun | RED (40 > 30) |
| 4 | Lower the test-bun suite step to 9 | RED (floor) |
| 5 | M12 run with the Go step (go.sum cache) placed before setup-node | M12 still lands on setup-node, so the stale-cache check goes RED as the row expects |
| 6 | (second member, PAR) the setup-go `cache-dependency-path` renamed to a missing file | RED: the PAR stale-cache check, extended to `actions/setup-go@` (CTO H4) |
| H1 | (harness) `_m_stale_cache` returns True without editing anything | RED: the framework's "did not change either document" check |
| H2 | (must-PASS) the edited workflow (5 + 10 + 15 = 30) | PASS |

### Guard 5 — build.test.sh temp cleanup and fixture roots

**Property.** `build.test.sh` asserts each fixture root is absolute before the trap that would `rm -rf` it, and removes every temp directory it created on every exit path.

**Assembly.** The inline `assert_fixture_dir` definition (before the `mktemp` lines), the two `mktemp -d` bindings (`tmp`, `outbase`), the guard statement after each, the two `trap … EXIT` lines (first `$tmp` alone, then both); the scanner `plugins/soleur/test/lib/fixture-scan.py` and the file's baseline row (16 after the change).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `assert_fixture_dir "$tmp"` | RED: `fixture-relative-assert.test.sh` row equality (16 → 17) |
| 2 | Reword the inline `assert_fixture_dir` copy | RED: `fixture-dir-operand-assert.test.sh` byte equality |
| 3 | (second member) keep the `$tmp` guard, delete the `$outbase` one | RED: row equality (or, if the scanner gives no credit for it, the work phase records that the `$outbase` guard is runtime-only and keeps it) |
| 4 | (dispatch) move the inline definition below the `mktemp` lines | RED: row equality (its function head moves the window) |
| H1 | (must-PASS) the edited file with the regenerated baseline, and `bash apps/keyward/host/build.test.sh` with the local Go | PASS |

The trap order itself (a failing second `mktemp` no longer leaks `$tmp`) is a two-line ordering checked by review, not by a test row (CTO H3).

### Guard 6 — keyward-controlled text and the key home

**Property.** No byte a keyward response controls reaches the terminal unless it passed `sanitizeRemote`, `remoteJson` or its type check, and no admin key is loaded from a home or file that another user could have written.

**Assembly.** Chokepoints: `readResponse` (every Worker response body the CLI reads), `sanitizeRemote` (every message that quotes keyward text: strips `REMOTE_UNSAFE_RE`, Cc/Cf/Zl/Zp, then caps at 200 code points), `remoteJson` (every keyward success body printed as JSON, and the smoke `/health` error text: escapes the same class as `\uXXXX`; indentation newlines stay; RV5, RV13), `assertKeywardHome` (called by every key-loading path: `loadPrivateKey`, `classifyKey`, the `readSecretFile` callers), and `readSecretFile`'s own `lstat` check.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `readResponse` prints `j.reason` without `sanitizeRemote` | RED: a refusal whose reason carries `\x1b]52;` and `\x1b[2K` prints them |
| 2 | `windowCore` prints keyward's `pinned_ipv4` without its type check | RED: a tampered status with an escape-laden string prints it instead of `<invalid>` |
| 3 | (second member) sanitizer strips C0 but not C1 or U+2028 | RED: the `\x9b` and U+2028 rows |
| 4 | `assertKeywardHome` accepts mode 0755 | RED: the 0755-home test loads a key |
| 5 | (dispatch) `classifyKey` loads keys without `assertKeywardHome` | RED: the 0755-home test for `rotate-admin-keys --promote` |
| 6 | `readSecretFile` drops the uid check | RED: the foreign-owner test (uid injected through deps, since a test cannot chown without root) loads the key |
| H1 | (must-PASS) a 0700 home made by `keygen` and a 0600 own-uid key | PASS |

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-341 (no new ADR): append "**B-1b note (2026-12-11, #13889).**" under `## Amendment 2026-12-10: slice B host client (#13762)`, recording the rotation protocol (F1 committed-key check plus deployed-key status; F3 per-key state machine with `.old` kept; G1 promote inside the rotation-mode deploy; G2 public keys only after the typed backup attestation), F5's comparison order and no-keyward-hash rule, and F6's window read-back, linking `decision-challenges.md`. This extends the existing decision; it reverses nothing.

### C4 views

No C4 change. Checked against all three files on 2026-12-11: `spec.c4` (element kinds and tags only); `views.c4` (no keyward view; keyward is modelled as edges on `cloudflare`); `model.c4` ~L907-913: keyward is deliberately not an element; the operator actor `founder` already has `founder -> cloudflare` "… Ed25519-signed admin calls bound to the workers.dev ORIGIN (window, lock, arm, status, ack-recovery) from apps/keyward/bin/keyward-admin.ts". B-1b adds no human actor (the operator is `founder`), no external system or vendor, no container or store, and no access relationship: `rotate-admin-keys` makes no call, and promote and the window read-back send `status`, which the edge lists. No description is falsified. Backed by a green `bash plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

None: the ADR note describes behaviour this PR ships.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "keyward-admin `rotate-admin-keys` (+ `--promote`): rotates admin keys only, never the age identity." [brief] | Proposed Solution §1-§3; Phases 3-5; `keyward-admin.ts`, `admin-cli.test.js` | mapped |
| 2 | "`ack-recovery --expect-r-sha256 <hex> --expect-age-r-sha256 <hex>`: both flags required; refuse when either is missing or mismatches." [brief] | §4; Phase 1; Guard 1 | mapped |
| 3 | "the `window` verb reads admin status and exits non-zero unless expect_kek / pinned_ipv4 match its flags (ruling D1)." [brief] | §5; Phase 2; Guard 2 | mapped |
| 4 | "No operator act in this PR." [brief] | Conventions; no deploy, window, arm or ack-recovery run anywhere in the phases | mapped |
| 5 | "assert_fixture_dir in build.test.sh" [brief; #13942 T1] | §6 T1; Phase 7; Guard 5 | mapped |
| 6 | "the baseline header note" [brief; #13942 T2] | §6 T2; Phase 7 | mapped |
| 7 | "the build.test.sh:26-28 trap" [brief; #13942 T3] | §6 T3; Phase 7; Guard 5 | mapped |
| 8 | "restore the Go step `timeout-minutes` after re-anchoring main-health-monitor check 6 and its mutation M12" [brief; #13942 S1] | §6 S1, G4; Phase 8; Guard 4 | mapped |
| 9 | "when a workflow file changes (the Go step timeout-minutes, main-health-monitor), the plan must name the workflow-consumer suites to run before ready" [brief] | §Workflow-consumer suites to run before ready | mapped |
| 10 | "Both commands ship with tests that use a temporary `KEYWARD_HOME` and synthesized keys; the README Operating section shows the new forms; no test reads a real key file." [issue #13889 Done when] | Phases 1-6; §7 Docs; Conventions | mapped |
| 11 | "prints both SPKI public keys for a `config.js` PR" [issue #13889] | §1 step 7 (after G2's attestation) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/keyward/bin/keyward-admin.ts` | asks 1-3, 11 | asked |
| `apps/keyward/worker/test/admin-cli.test.js` | ask 10 | asked |
| `apps/keyward/README.md` | "the README Operating section shows the new forms" (ask 10) | asked |
| ADR-341 B-1b note | — | inferred — justification: plan Phase 2.10 makes the ADR record of a custody procedure a deliverable of the plan that creates it (`wg-architecture-decision-is-a-plan-deliverable`); CTO F8 |
| `apps/keyward/host/build.test.sh` | asks 5, 7 | asked |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` | ask 6; "regenerate the baseline afterwards" (#13942 T1) | asked |
| `.github/workflows/main-health-monitor.yml` | ask 8 | asked |
| `plugins/soleur/test/main-health-monitor-workflow.test.sh` | ask 8 | asked |
| Go step's go.sum cache (with the timeout) | — | inferred — justification: #13942 S1's fix text names both ("restore timeout-minutes: 5 and the go.sum cache to match ci.yml"), and D5 requires the cache plus `go mod verify` in required tests (CTO F7) |
| Deploy rotation mode (§3) | — | inferred — justification: without it the rotation's own deploy is refused at smoke with the old key (a signature page), so B5's checked promote cannot complete; CTO F2, G1 and CPO P2 |
| Typed backup attestation before printing public keys (G2) | — | inferred — justification: CPO sign-off condition P2 ("a recorded check that the offline backup of the new keys exists before the config.js PR") |
| G4's sum rule and new mutation | — | inferred — justification: with the Go ceiling present, a first-step or suite-only reading leaves the job budget unenforced for the new step (CTO G4); the mutation proves the sum is enforced, not declared |
| APT comment and message rewrite | — | inferred — justification: their stated reason ("check (6) reads the FIRST step ceiling") becomes false with ask 8's re-anchor (CTO G4) |

### Split Assessment

- Subsystems touched: 4 — `apps/keyward`, `plugins/soleur`, `.github`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: ~1,300 (keyward-admin.ts ~380, admin-cli.test.js ~680, README ~100, ADR ~10, build.test.sh ~25, baseline ~3, workflow ~8, monitor test ~100); the plan-review CTO seat re-estimated the tests at ~50 cases
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the seam is the #13942 fold-ins (`build.test.sh`, baseline, workflow, monitor test) versus the CLI. Kept as one PR because the brief says "Fold in the #13942 P3 follow-ups that touch B-1a files", and the two halves share no file; the `knowledge-base` root is the ADR note only. Work commits the #13942 half (T1-T3, S1/G4) as separate commits from the CLI half, so it can be reverted alone if its consumer battery blocks ship (whether to drop it to a follow-up PR then is recorded in `decision-challenges.md` as a scope question, not decided here).

## Acceptance Criteria

- [ ] `bun test apps/keyward/worker/test/admin-cli.test.js` passes, including new suites for ack-recovery expectations, `windowCore`, `rotateCore`, `promoteCore` and deploy rotation mode; every new test sets `KEYWARD_HOME` to a fresh `mkdtemp` directory, and the diff adds no `homedir()` or `.config/keyward` reference to the test file.
- [ ] `ack-recovery` without either `--expect-*` flag, or with a value that is not 64 hex characters, exits 64 before reading stdin or any key.
- [ ] Each of the three expected-hash mismatches exits 1 with nothing written and nothing posted, and the two status-side mismatches never call `decrypt`; no thrown message contains keyward's `r_sha256`, sha256 of `age_r`, or sha256(R). Guard 1 rows 1-7 are applied by hand during work and each observed RED; the RED/GREEN table goes in the PR body.
- [ ] `window` exits 1 with empty stdout when status shows a different `expect_kek`, `pinned_ipv4`, `discard_unacked_recovery` or `not_after`, a missing label, `open: false`, or a failed status read, each with its own next step (re-run then lock; check enrollment; compare by eye); a refused POST still exits 3; on a match stdout is the unchanged POST response line.
- [ ] `rotate-admin-keys` writes `admin-full.key.new` and `admin-lock.key.new` at mode 0600, never opens `age-identity.txt` (FIFO test), refuses with any `admin-*.key.old` present or a half pair, prints the two SPKI public keys only after `stored`, and on a re-run with both `.new` files prints the same keys without regenerating.
- [ ] `rotate-admin-keys --promote` covers every F3a state, refuses (sending nothing) when the `.new` keys do not match the committed `ADMIN_KEYS`, and renames nothing when the deployed Worker refuses the new key.
- [ ] `deploy` refuses before running any terraform command when the key mode is neither normal nor rotation; in rotation mode the recorded order is `… apply, re-pin, post-apply PQ, promote, smoke`, and each post-apply failure message starts `applied, but` and names `rotate-admin-keys --promote`. Normal mode's post-apply message is unchanged.
- [ ] `window`, `lock`, `arm`, `status`, `ack-recovery` and standalone `smoke` never read a `.new` or `.old` file (test with only `.new` present expects "missing:").
- [ ] `deploy` picks normal mode only when the full key verifies, no `.new` exists and a present lock key verifies (absent lock key allowed); a lost-key rotation deploy works with no current keys; rotation-mode smoke retries a signature 401; a half-promoted home refuses before any terraform command and names `--promote`; a rotation-mode re-run whose plan shows no changes runs promote before smoke; every rotation-mode failure after the apply starts names `rotate-admin-keys --promote`, including `applyWithRepin`'s and `pqPostApply`'s.
- [ ] `rotate-admin-keys` with a `.new` matching the committed keys, or a `.new`/`.old` mix, refuses with "run rotate-admin-keys --promote" and deletes nothing; `--promote` with nothing to do exits 0.
- [ ] Existing `deployCore` wiring tests stay green after `deployWorld()` moves to real synthesized keys (committed before the mode-selection change).
- [ ] `bun apps/keyward/bin/keyward-admin.ts --help` prints `rotate-admin-keys` and the `--expect-r-sha256` form; HELP's agent-safe sentence does not name `rotate-admin-keys`.
- [ ] README: `rotate-admin-keys` in the commands row; `.new`/`.old` rows in the files table; a "Rotating the admin keys" section with the order, the `deploy_mismatch` note, the 401 gap, the rollback and the `.old` deletion; the `ack-recovery` form with both flags and the "never from keyward_escrow or status" rule; an "ack-recovery refused" remedy.
- [ ] ADR-341 carries the "B-1b note (2026-12-11, #13889)" paragraph.
- [ ] README row 14 and the ack refusal text say to take the `keyward_enroll` line only from the newest replace run's stdout, never by matching `status`; the rollback section has the never-applied branch and the reverse-rotation branch with exact commands; the password-manager lifecycle (retired dated entries, canonical names, `cmp` read-back of both keys) is written out.
- [ ] `readResponse` and every new message pass keyward text through `sanitizeRemote` or a type check; `assertKeywardHome` runs before every key load and `readSecretFile` checks the owner (Guard 6 rows RED when applied by hand).
- [ ] `build.test.sh`: inline `assert_fixture_dir` defined before the `mktemp` lines; each root guarded right after its binding and before the trap that removes it; the first trap names `$tmp` alone, the second both; `bash apps/keyward/host/build.test.sh` passes with the local Go; `fixture-dir-operand-assert.test.sh` and `fixture-relative-assert.test.sh` pass; the baseline diff moves only the build.test.sh row (17 → 16, or the re-measured value) and adds the dated T2 header line; a tracking issue exists for the scanner change and the #13942 comment cites it.
- [ ] `main-health-monitor.yml` test-bun Setup Go (keyward-host) has `timeout-minutes: 5`, `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`, matching `ci.yml`; the workaround comment is gone.
- [ ] `main-health-monitor-workflow.test.sh` passes; check (6) lives in `ceiling_problems()`, anchors on `id: suite` and sums step ceilings; its own `C` mutation rows are RED; M12 targets setup-node; PAR checks setup-go cache paths and its new mutation is RED; the APT and MW reason texts are updated.
- [ ] Every suite in "Workflow-consumer suites to run before ready" passes, run from the worktree top level.
- [ ] `python3 scripts/lint-guard-contract.py <this plan>` passes; `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] No step in the PR, its tests or its CI runs `keyward-admin deploy|window|arm|ack-recovery|status|rotate-admin-keys` against ORIGIN, and nothing reads `admin-full.key`, `admin-lock.key` or `age-identity.txt` outside a test's tmp `KEYWARD_HOME`.
- [ ] PR body: `Closes #13889`, `Ref #13942`, `Ref #13762`; a comment on #13942 lists T1, T2, T3 and S1 as done and the rest as B-2's.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F8, M1-M3 and G1-G4 (2026-12-11, `decision-challenges.md`). Risks it raised and the plan absorbs: the rotation's own deploy cannot smoke with the old key (G1 runs promote inside deploy); the emergency lock is dead between apply and promote (bounded to seconds by G1); check (6) and M12 select by position, which the Go step's ceiling and cache would silently break (G4).

### Product

**Status:** reviewed
**Assessment:** CPO plan-time sign-off: approved with conditions P1 (threshold and per-class impact table), P2 (bounded lock-key gap, rollback, recorded backup check), P3 (no ack override, documented remedy); all three are met in this plan. No user-facing surface changes in this PR, so no Product/UX Gate tier applies (no UI file in Files to Edit; the mechanical UI-surface override does not fire).

## Test Scenarios

- unit: given a status whose `r_sha256` differs from `--expect-r-sha256`, when `ackRecoveryCore` runs, then it throws before `decrypt`, and the message contains the expected value the operator typed but not keyward's value.
- unit: given an `age_r` substituted in status (same `r_sha256`), when `ackRecoveryCore` runs, then it refuses on the `age_r` comparison before `decrypt`.
- unit: given a correct record whose `age_r` ends in `\n`, when the expected value is sha256 of the exact string, then it acks; when it is sha256 of the trimmed string, it refuses.
- integration (in-memory Worker): window opened with `--expect-kek --pin-ipv4 203.0.113.7`, status answered by the DO → returns the POST response; the same with a status wrapper that flips `expect_kek` → AdminError, nothing printed.
- unit: `rotateCore` with an injected `attend` that answers `"no"` → exit 1, `.new` files present, stdout empty; with `"stored"` → two `config.js` lines whose keys verify signatures from the `.new` private keys.
- unit: `age-identity.txt` made with `mkfifo` in the tmp home; `rotateCore` completes (a read open would block until the test times out).
- integration: `promoteCore` resume: the test runs `linkSync(admin-full.key, admin-full.key.old)` itself, then promote renames, ends `done`, both keys verify.
- integration: `deployCore` with injected `run`/`promote`/`smoke` in rotation mode; `promote` throws → message `applied, but promote failed (...): ... run rotate-admin-keys --promote, then keyward-admin smoke`.
- structural: `main-health-monitor-workflow.test.sh` new mutation (Go step at 10 minutes) → check (6) RED naming test-bun and 35.
- structural (T3/T1): the source order in `build.test.sh` is definition, bind `tmp`, guard, trap, bind `outbase`, guard, trap (read at review; no forced-failure row, CTO H3).

## Dependencies & Risks

- **test-bun's budget lands exactly on its ceiling** (5 + 10 + 15 = 30). Any further step ceiling in that job needs the job ceiling raised; G4's check now says so instead of hiding it.
- **`--write-baseline` scans the whole repo** (over 2,000 files). Run it once, at Phase 7, never during planning.
- **The rotation runbook has never run against the Worker.** Its first real use is an operator act after merge (with #13779's ML-DSA migration, or on suspected key loss). Every step is covered by the in-memory Worker tests, and the README section cites `2026-09-14-read-a-never-completed-rotation-script-before-firing-it.md`.
- **`deploy_mismatch` between merge and deploy** of the rotation PR: the README's triage says "lock first", which during a rotation is the wrong reflex; the rotation section overrides it explicitly.
- **B-2 (#13890) depends on this PR** for the prd `ack-recovery` (B6) and on the `window` read-back for R2.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `loadPrivateKey` imports keys non-extractable; only `derivePublicKey` (G2) uses an extractable import, on a `.new` file. Do not widen `loadPrivateKey`.
- `status` names the window expiry `not_after`; the request body names it `window_not_after`. Comparing by one name on both sides compares `undefined` to a number.
- `sha256Hex` of a JavaScript string hashes its UTF-8 bytes; never `trim()` `age_r` before hashing (the host hashes it verbatim).
- `linkSync` refuses an existing target, which makes `k.old` creation safe; `renameSync` replaces its target, so it is used only for `.new → k` after `k.old` exists.
- Tests mutate `ADMIN_KEYS`; every new suite relies on the file's `beforeEach`/`afterEach` snapshot and restore.
- `build.test.sh` runs under `set -u`: a trap that names an unset `$outbase` aborts and leaks `$tmp`, which is why the first trap names `$tmp` alone (CTO H3).
- The fixture scanner's guard window starts at the nearest preceding function head, even a closed one: a guard at file top does not cover code after `ok()`/`ko()`. CTO H3 accepts 17 → 16 rather than adding guards that only the scanner reads.
- Never put a key-shaped literal (base64 SPKI or pkcs8) in a test or in docs: GitHub push protection rejects them; generate per run.
- The one-keystroke repair of each new refusal, checked: an `ack-recovery` refusal's natural repair is to copy `r_sha256` from `status` into `--expect-r-sha256`, which would launder a substituted record; the refusal message and README both say "never from status", and `status` prints no `age_r_sha256` at all, so the `age_r` check cannot be satisfied from keyward's output without hashing it by hand. `rotate-admin-keys` refusing on `.old`: the natural repair is `rm *.key.old`, so the message says to copy it to the password manager first. `promote` refusing on a stale checkout: `git pull` is the right repair. `window` refusing: re-running `window` is the right repair.

## References & Research

- Slice plan: `knowledge-base/project/plans/archive/20261210-230819-2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md` (B5, B6, B10, D1).
- Rulings: `knowledge-base/project/specs/feat-one-shot-keyward-b1b-13889/decision-challenges.md`; prior: `knowledge-base/project/specs/archive/20261210-230819-feat-one-shot-keyward-slice-b-host-enroll-13762/decision-challenges.md`.
- Issues: #13889, #13942, #13762, #13620, #13890, #13779; PRs #13884 (B-1a), #13969 (this draft).
