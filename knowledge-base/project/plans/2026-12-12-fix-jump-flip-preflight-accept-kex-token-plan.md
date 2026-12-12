---
title: "fix(scripts): accept kex= token in jump-flip-preflight _jump_up_read before J-b2 (Ref #12867)"
type: fix
date: 2026-12-12
slug: fix-jump-flip-preflight-accept-kex-token
branch: feat-one-shot-14023-jump-flip-preflight-kex
issue: 14023
closes: 14023
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# fix(scripts): accept kex= token in jump-flip-preflight _jump_up_read before J-b2 (Ref #12867)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** Hypotheses, Proposed Solution, Technical Considerations, Guard Contract, Acceptance Criteria, Test Scenarios, Implementation Phases
**Research & review agents used:** `repo-research-analyst`, `learnings-researcher`, `soleur:engineering:cto` (Rule interface T1–T3 + DevEx lens), `soleur:product:spec-flow-analyzer`, `architecture-strategist` + `security-sentinel` (Verify-the-Negative §4.45 + Precedent-Diff §4.4), `code-simplicity-reviewer`, Network-Outage Deep-Dive (§4.5) & Realism Auditor, `test-design-reviewer`

### Key Improvements

1. **Tightened `kex=` parser grammar to producer's closed ASCII alphabet (CTO ruling T1):** Replaced `[^[:space:]]+` with `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` matching `scripts/lib/jump-dial.sh:116`, blocking ANSI escape bytes admitted by `gh api --allow-escape-sequences` (`:315`), non-ASCII bytes under `LC_ALL=C`, and malformed punctuation (`=`, `;`, `@bad`, `a@b@c`).
2. **Closed `:621`-only drift escape in test matrix (`test-design-reviewer`):** Added multi-line rows with a valid `reason=ok` line at `10:15:00Z` followed by a `10:25:00Z` line violating each `:621` guard (`kex=foo=bar`, missing `jump_up_stderr=`, indented `HEAD_MSG:`), asserting `evid during_read` cites `at 2026-12-10T10:15:00Z` so a mutant weakening only `:621` cannot escape green.
3. **Corrected byte-exact test fixture encoding & AC2 typo:** Fixed AC2 typo (`mlkem768x25519-sha256` only), specified ANSI-C quoting (`$'...\x1b...'`, `$'...\r'`, `$'...\xc3\xa9...'`) with `fx` so raw ESC, CR, and non-ASCII bytes reach fixtures without adding raw `>` redirects (preserving `fixture-relative-assert.baseline.txt` at `8` / `29`), and added an explicit single-wrong-holder row with `kex=... jump_up_stderr=x`.

### New Considerations Discovered

- Every negative security/scope claim in the plan was mechanically verified (`confirms`) against the worktree in the §4.45 Verify-the-Negative pass (including `apply-web-platform-infra.yml:19-40` push paths, `secret-scan.yml:291,322` `lint-fixture-content` globs, `web-hosts-generic.test.sh:329,333` ceilings, and `fixture-relative-assert.baseline.txt:561-562` counts).
- Dry-ran proposed `grep -aoE` + `sed -E` on GNU grep 3.12 / GNU sed 4.10 (`LC_ALL=C`): capture group `\1` cleanly extracts holder, `grep -aoE` truncates before trailing `\r` and remote stderr, and `set -uo pipefail` (`:100`) without `-e` handles zero-match `grep` cleanly into the `else` branch.

## Stack Skills

- soleur:typescript-node (repo root has `tsconfig.json`; this PR touches only `scripts/*.sh`)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — applies only inside `apps/web-platform`; this PR touches only `scripts/*.sh`)

## Overview

Update `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (lines 619–621) and its test suite `scripts/jump-flip-preflight.test.sh` so the `jump_up` log-line parser accepts the optional `kex=<alg>` token emitted between `holder=<h>` and `jump_up_stderr=` by `.github/actions/cf-tunnel-ssh-bridge/action.yml:406` (introduced in PR #13965 while J-b1 PR #13763 was in flight). Keeps untrusted remote stderr strictly fenced after `jump_up_stderr=`, pins the closed producer KEX alphabet from `scripts/lib/jump-dial.sh:116` (CTO ruling T1), preserves backwards compatibility with legacy pre-#13965 `jump_up` lines, and adds positive, legacy, and negative mutation/escape rows to `scripts/jump-flip-preflight.test.sh` (CTO ruling T2).

PR body linking contract: use `Closes #14023` and `Ref #12867` / `Ref #9421` (NEVER `Closes #12867` or `Closes #9421`).

## Problem Statement / Motivation

While J-b1 (`#13763`, commit `ee465b718d`, merged 2026-12-12T00:27:47Z) was in flight, PR `#13965` (`dc6280cbaa`, merged 2026-12-11T18:12:41Z) added hybrid post-quantum KEX observability to `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`:

```text
jump_up attempt=${n} reason=${verdict} holder=${HOLDER} kex=${JUMP_DIAL_KEX:-unknown} jump_up_stderr=${JUMP_DIAL_STDERR}
```

Live post-merge push-apply run `48905918176` (`ee465b718dc1baa00fce1172d91cb8112e5d6078`, `apply-web-platform-infra.yml`, concluded `success`) emitted:

```text
jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=root@127.0.0.1: Permission denied (publickey).
```

However, `scripts/jump-flip-preflight.sh` `_jump_up_read()` (`:619,621`) matches:

```bash
${LOG_TS}jump_up attempt=[0-9]+ reason=ok holder=[a-z0-9-]+ jump_up_stderr=
```

with no optional `kex=` token before `jump_up_stderr=`. As a result:

1. `--act jb1-dispatch` item `post_merge_push_apply` (`scripts/jump-flip-preflight.sh:629`) returns `bad` (`ok holders: none`) even when the bridge succeeded.
2. `--act post-flip` item `during_read` (`scripts/jump-flip-preflight.sh:866-874`) returns `bad` (`verdict=STOP`), blocking UF-d dispatch during the J-b2 production jump-holder flip (`#12867`).
3. `--act post-flip-after` items `uf_d`, `uf_a_after`, `uf_b_after`, and `uf_c_after` (`scripts/jump-flip-preflight.sh:897-913`) cascade to `unverified` because `_during_eval()` leaves `DUR_T` empty (`JU_T=""`), breaking stop trigger 4 and the U5 window `[max(DUR_T+3600, UFD_T), DUR_T+14400]`.

## Hypotheses

Network-Outage Hypothesis Check (Phase 1.4 / `hr-ssh-diagnosis-verify-firewall`, triggered by `kex` and `SSH` in the issue description):

1. **L3 — Firewall allow-list:** Opt-out with verification artifact — this defect is NOT a network/firewall connectivity failure. Per `.github/actions/cf-tunnel-ssh-bridge/action.yml:1-5`, GitHub-hosted runners never traverse `var.admin_ips` (`:22` ingress); they bridge through Cloudflare Tunnel. Live post-merge push-apply run `48905918176` (`gh api repos/jikig-ai/soleur/actions/runs/48905918176`: `status=completed`, `conclusion=success`, `head_sha=ee465b718dc1baa00fce1172d91cb8112e5d6078`) completed the SSH bridge up-check on attempt 1 (`jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com`), proving packets traversed the tunnel to `web-1` sshd.
2. **L3 — DNS / routing:** Opt-out with verification artifact — the same live run `48905918176` resolved `ssh.soleur.ai` via `cloudflared access tcp` and completed SSH key exchange (`sntrup761x25519-sha512@openssh.com`) and host-key verification cleanly (`reason=ok`).
3. **L7 — TLS / proxy layer (HTTPS / CF Access):** Opt-out with verification artifact — Cloudflare Access admitted the `ci_ssh` service token and bridged TCP cleanly in run `48905918176` (`conclusion=success`); no 5xx or TLS handshake error occurred.
4. **L7 — Application / script parser layer (`scripts/jump-flip-preflight.sh`):** Verified directly in source (`scripts/jump-flip-preflight.sh:619,621` vs `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`, `git show dc6280cbaa`): `_jump_up_read()` requires `holder=... jump_up_stderr=` immediately adjacent, rejecting every post-#13965 log line that inserts `kex=<alg> ` between `holder=<h>` and `jump_up_stderr=`.

### Network-Outage Deep-Dive (Deepen-Plan Phase 4.5)

- **L3 firewall allow-list:** Verified opt-out with artifact — `action.yml:1-5` confirms CI bridge never uses `var.admin_ips`, and live run `48905918176` (`conclusion=success`) reached `web-1` sshd on attempt 1.
- **L3 DNS/routing:** Verified opt-out with artifact — run `48905918176` connected through `ssh.soleur.ai` (`cloudflared access tcp`) with `reason=ok`.
- **L7 TLS/proxy:** Verified opt-out with artifact — `curl -Iv` N/A for `cloudflared access tcp`; Cloudflare Access admitted `ci_ssh` in run `48905918176` (`conclusion=success`).
- **L7 application:** Verified directly against source (`scripts/jump-flip-preflight.sh:619,621` vs `action.yml:406` commit `dc6280cbaa`); zero remaining network-layer gaps before implementation.

## Proposed Solution

### 1. Update `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (`:619-627`)

Per CTO ruling T1 (2026-12-12, `decision-challenges.md`), define a single local POSIX ERE variable `kex_opt` pinned to the exact closed ASCII alphabet emitted by `scripts/lib/jump-dial.sh:116` and `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`, and interpolate it identically in both `:619` and `:621` strictly before `jump_up_stderr=`:

```bash
  # Optional kex= token emitted by .github/actions/cf-tunnel-ssh-bridge/action.yml (Jump up-check)
  # using scripts/lib/jump-dial.sh's closed KEX grammar (also matches `unknown`); fenced strictly
  # before jump_up_stderr= so untrusted remote stderr cannot forge a match (CTO ruling T1, #14023).
  local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'
  local hs; hs="$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=ok holder=[a-z0-9-]+ ${kex_opt}jump_up_stderr=" "$TMPD/log.$id" | sed -E "s/.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=\$/\1/" | sort -u | tr '\n' ' ')"
  if [[ "$hs" == "$2 " ]]; then
    JU_T="$(_line_t "$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=ok holder=$2 ${kex_opt}jump_up_stderr=" "$TMPD/log.$id" | tail -n 1)")"
    [[ -n "$JU_T" ]] || { unv "$ev jump_up line time unreadable"; return; }
    ok "$ev jump_up reason=ok holder=$2 at $(_iso "$JU_T")"
  else
    local seen; seen="$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=[a-z_0-9]+ holder=[a-z0-9-]+" "$TMPD/log.$id" | tail -n 1)"
    bad "$ev no single jump_up reason=ok holder=$2 (ok holders: ${hs:-none}; last: ${seen#* })"
  fi
```

Why this shape:

- **Single shared `kex_opt`:** prevents line `:619` (`hs`) and line `:621` (`JU_T`) from drifting out of sync (if `:619` matched `kex=` while `:621` did not, `_jump_up_read()` would fall into `unverified: jump_up line time unreadable`).
- **Closed producer alphabet (CTO ruling T1):** because `_run_logs()` fetches job logs with `gh api --allow-escape-sequences` (`scripts/jump-flip-preflight.sh:315`), `[^[:space:]]+` would admit ANSI escape bytes (`\x1b`), control chars, non-ASCII bytes, `=`, `;`, leading `@`, or double `@`. Pinning `[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?` under `export LC_ALL=C` (`:110`) matches `scripts/lib/jump-dial.sh:116` verbatim (covering `unknown`, `mlkem768x25519-sha256`, `sntrup761x25519-sha512@openssh.com`, `curve25519-sha256@libssh.org`) and rejects all non-algorithm characters fail-closed.
- **Anchored `sed -E` extraction:** `s/.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=$/\1/` explicitly bounds holder extraction to the matched prefix ending at `jump_up_stderr=`, keeps `\1` ahead of `${kex_opt}`'s capture groups (`\2`, `\3`), and uses pure POSIX ERE (no PCRE `(?:...)`, `\s`, or `\t`).
- **Diagnostic `seen` on `:625` unchanged (CTO ruling T2):** avoids pushing `during_read` failure evidence past `emit()`'s 240-char cap (`:257`); failed dials emit `kex=unknown` anyway (`scripts/lib/jump-dial.sh:20,48`).

### 2. Update `scripts/jump-flip-preflight.test.sh`

Per CTO ruling T2 (2026-12-12, `decision-challenges.md`) and deepened test-design review:

- Update base fixtures at `:355` (`base_jb1_dispatch`), `:388` (`base_post_flip`, cloned to `fx.base.post-flip-after` at `:457`), and `:606` (U3 `bridge-run` fallback) to emit the live post-#13965 format `kex=sntrup761x25519-sha512@openssh.com`, so the entire existing `jb1-dispatch`, `post-flip`, and `post-flip-after` suite (including `JU_T` and U5 window assertions) exercises live `action.yml:406` output.
- Add dedicated positive, legacy-compatibility, multi-attempt, same-holder/mixed-holder, single-wrong-holder-with-`kex=`, CRLF, `:621`-only drift, and negative mutation/escape rows under `=== review rows: the jump_up read ===` (`:1068+`) using `fx "$A/jobs/..."` only (never raw `>`/`rm`/`cp`/`mv`, to keep `plugins/soleur/test/fixture-relative-assert.baseline.txt` exact at `8` / `29`), using ANSI-C `$'...'` quoting wherever ESC (`\x1b`), CR (`\r`), or non-ASCII (`\xc3\xa9`) bytes are injected.
- Keep malformed-`kex=` negative rows readable with a compact loop over `(label, log_line)` pairs.
- Bump `MIN_CASES` at `scripts/jump-flip-preflight.test.sh:1227` (plain integer literal directly above `if [[ "$cases" -lt "$MIN_CASES" ]]`, no intervening comments/commands) to the exact new assertion count.

## Files to Edit

- `scripts/jump-flip-preflight.sh` — update `_jump_up_read()` (`:619-621`) with shared `kex_opt` strictly before `jump_up_stderr=` and anchored `sed -E` extraction (~6 lines changed).
- `scripts/jump-flip-preflight.test.sh` — update base fixtures (`:355`, `:388`, `:606`) to live `kex=` format, add positive/legacy/`:621`-drift/negative/escape rows for `_jump_up_read()`, and raise `MIN_CASES` at `:1227` (~50 lines changed).

## Files to Create

None.

## Technical Considerations

- **Security / Forgery Resistance:** `_jump_up_read()` reads GitHub Actions job logs fetched with `--allow-escape-sequences` (`:315`) that also echo commit messages, workflow inputs, and remote SSH stderr. `${LOG_TS}` anchors matches to column 0 immediately after the timestamp; `kex_opt` strictly allows 0 or 1 producer-grammar ASCII KEX token before `jump_up_stderr=`; `grep -aoE` truncates the match at `jump_up_stderr=` before piping to `sed`, fencing all untrusted remote stderr.
- **POSIX ERE Portability:** Both `grep -aoE` and `sed -E` run under `export LC_ALL=C` (`scripts/jump-flip-preflight.sh:110`). Pattern uses only standard POSIX ERE (`(...)`, `?`, `*`, `+`, `[A-Za-z0-9._-]`) — compatible with both CI GNU `grep`/`sed` and host `ugrep`.
- **Repo Ratchet Preservation:**
  - `scripts/guard-vacuity-floor.test.sh`: `MIN_CASES=<N>` stays as a plain integer assignment immediately above `if [[ "$cases" -lt "$MIN_CASES" ]]` on `:1227-1228`.
  - `plugins/soleur/test/fixture-relative-assert.test.sh`: baseline pinned by equality at `8` (`scripts/jump-flip-preflight.sh`) and `29` (`scripts/jump-flip-preflight.test.sh`); write all new fixtures via `fx "$A/jobs/..."` only.
  - `apps/web-platform/infra/web-hosts-generic.test.sh`: do not add new `10.0.1.10` or double-quoted `"web-1"` literals (unquoted `holder=web-1` is unaffected; `:329,333`).
  - `apps/web-platform/scripts/lint-fixture-content.mjs`: does not scan `scripts/`, so `sntrup761x25519-sha512@openssh.com` in `scripts/jump-flip-preflight.test.sh` is permitted; any post-work learning written to `knowledge-base/project/learnings/` must avoid bare `@openssh.com` tokens.
- **No CI push-apply trigger:** `.github/workflows/apply-web-platform-infra.yml:19-40` `on.push.paths` excludes `scripts/jump-flip-preflight*.sh`, so merging this PR does not trigger push-apply.
- **Performance:** Negligible (one short optional ASCII group added to two `grep -aoE` invocations on a single job log; linear-time DFA in GNU grep, disjoint `@` prevents backtracking in `sed -E`).

### Deepen-Plan Verification (Precedent-Diff §4.4 & Verify-the-Negative §4.45)

- **Precedent-Diff against sibling log parsers (`scripts/jump-flip-preflight.sh:716,718,888,895,1001,1081`):**
  - `_arm_derive` (`:716,718`), `_ufd_eval` (`:888,895`), `it_arm_pass` (`:1001`), and `it_r11_lock_row` (`:1081`) all use `${LOG_TS}` column-0 anchoring + closed ASCII character classes + `set -uo pipefail` (no `-e`, so zero-match `grep` flows cleanly into the failure branch).
  - Unlike `it_r11_lock_row:1081` (which anchors to `\$` and therefore runs `tr -d '\r'`), `_jump_up_read:619,621` stops at `jump_up_stderr=` (no `\$`), naturally excluding trailing `\r` on both non-empty and empty `jump_up_stderr=\r\n` while still rejecting forged `\r` injected before `jump_up_stderr=`.
  - `$2` in `:621` is only ever called with hardcoded `web-1` (`:629`) or `bastion` (`:870`), and `:620` (`[[ "$hs" == "$2 " ]]`) already rejects any non-`[a-z0-9-]+` `$2` before `:621` runs.
- **Verify-the-Negative pass (§4.45):** All 11 negative claims in this plan (sole production parser, sole emitter, unchanged sibling verdict lines, stderr forgery fence, no push-apply path match, `lint-fixture-content` scope, `web-hosts-generic` ceiling, `fixture-relative-assert` baseline counts, `SENSITIVE_PATH_RE` exclusion, ADR corpus rejected-alternatives, shard-10 registration) returned `confirms` with verified `file:line` citations in the worktree.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues & PRs (verified live 2026-12-12):**
  - `#14023`: `OPEN`, no closing PRs.
  - `#12867` (`infra: web-1 retirement step 3 — move the ssh jump, registry, tunnel connector and CI key to the bastion`) and `#9421` (`epic: retire web-1 — dedicated bastion, identical replaceable web hosts (ADR-327)`): both `OPEN`. This PR MUST use `Closes #14023` and `Ref #12867` / `Ref #9421` (never `Closes #12867` or `Closes #9421`).
  - PR `#13965` (`MERGED` 2026-12-11T18:12:41Z, commit `dc6280cbaa`): added `kex=${JUMP_DIAL_KEX:-unknown}` to `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`.
  - PR `#13763` (`MERGED` 2026-12-12T00:27:47Z, commit `ee465b718d`, verified ancestor of `origin/main`): introduced `scripts/jump-flip-preflight.sh` (1140 lines) and `scripts/jump-flip-preflight.test.sh` (1234 lines).
  - Live evidence run `48905918176` (`gh api repos/jikig-ai/soleur/actions/runs/48905918176`): `conclusion: success`, `event: push`, `head_sha: ee465b718dc1baa00fce1172d91cb8112e5d6078`, `path: .github/workflows/apply-web-platform-infra.yml`.
- **Collision pre-check (`collision-precheck.sh 14023`, exit 10):** PR `#14028` and PR `#14029` are empty draft WIP PRs (`files: []`) on this exact branch `feat-one-shot-14023-jump-flip-preflight-kex` (created by the pipeline wrapper, not competing implementations). Foreign `test-all.sh` PIDs `2500906` / `2855170` belong to an unrelated sibling worktree (`feat-one-shot-13832-g1e-secrets-star`).
- **ADR corpus grep:** `git grep -ni 'jump_up\|kex=\|jump-flip-preflight' knowledge-base/engineering/architecture/decisions/` returned zero rejected-alternative hits (only 1 unrelated hit in `ADR-341:88` for Cloudflare `/cdn-cgi/trace`).
- **Codebase scope check:** `git grep -n 'jump_up'` confirmed `scripts/jump-flip-preflight.sh:619,621,625` is the ONLY production log parser matching `jump_up attempt=` / `jump_up_stderr=`. All other log parsers in `scripts/jump-flip-preflight.sh` (`SOLEUR_JUMP_DIAL` summary verdict at `:888,894-895`, `SOLEUR_JUMP_REHEARSAL` verdict at `:716,1001`, `git_data_pin=present fp=` at `:718,809`) were verified unchanged by PR #13965 (`apps/web-platform/infra/scripts/jump-dial-probe.sh:25-27,79` added `kex=` only to per-target lines, not summary verdict lines).

### Property List & Cut List (Phase 0.6b)

- **Property List:**
  1. `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (`:619` holder extraction and `:621` timestamp extraction) accepts `jump_up` log lines with an optional `kex=<alg>` token matching `scripts/lib/jump-dial.sh:116`'s closed alphabet strictly between `holder=<h>` and `jump_up_stderr=`, matching both post-#13965 lines (with `kex=<alg>` including `@openssh.com` / `@libssh.org` vendor suffixes or `kex=unknown`) and legacy pre-#13965 lines (without `kex=`), across `post_merge_push_apply` (`--act jb1-dispatch`) and `_during_eval()` (`--act post-flip` and `--act post-flip-after`).
  2. Untrusted remote output after `jump_up_stderr=` remains strictly fenced: forged `jump_up` / `holder=` / `kex=` tokens inside stderr, missing `jump_up_stderr=`, empty `kex=`, whitespace/extra tokens or malformed/non-ASCII/control characters before `jump_up_stderr=`, duplicate `kex=`, or unanchored/indented lines cannot produce `ok` or shift `JU_T`.
  3. `scripts/jump-flip-preflight.test.sh` proves both properties via positive fixtures and negative mutation/escape rows (including `:621`-only drift rows), with `MIN_CASES` raised to the exact new assertion count and all repo ratchets (`fixture-relative-assert`, `guard-vacuity-floor`, `web-hosts-generic`) preserved.
- **Existing `origin/main` coverage:** Inspected `scripts/jump-flip-preflight.sh:595-628` directly — no existing mechanism handles `kex=` in `_jump_up_read()`.
- **Cut List:** None — every mechanism requested by #14023 maps directly to a property with no existing coverage.

### Technical Rulings (CTO Agent, 2026-12-12)

Persisted in `knowledge-base/project/specs/feat-one-shot-14023-jump-flip-preflight-kex/decision-challenges.md`:

- **T1 (`kex=` regex alphabet):** Ruled by CTO agent, 2026-12-12: Option A (producer-strict) — use `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` on both `scripts/jump-flip-preflight.sh:619` and `:621` - sole emitter `action.yml:406` / `jump-dial.sh:116` enforces this closed ASCII alphabet, whereas `[^[:space:]]+` would admit ANSI escape bytes from `gh api --allow-escape-sequences` (`:315`) and non-algorithm punctuation. Dissent: if OpenSSH and `jump-dial.sh:116` ever widen the KEX alphabet (e.g. `+` or `/`), update `kex_opt` in lockstep.
- **T2 (test base fixtures & `:625` `seen` diagnostic):** Ruled by CTO agent, 2026-12-12: Option B — update base fixtures `:355`, `:388`, and `:606` to live post-#13965 `kex=sntrup761x25519-sha512@openssh.com`, add dedicated legacy no-`kex=` compatibility + variant + adversarial/mutation rows, and keep `seen` (`:625`) unchanged - makes the full existing suite exercise live output while preventing 240-char evidence truncation (`:257`) on failure diagnostics. Dissent: if `lint-fixture-content.mjs` ever expands to scan `scripts/*.test.sh`, `@openssh.com` will need an exemption or waiver.
- **T3 (`Brand-survival threshold`):** Ruled by CTO agent, 2026-12-12: `aggregate pattern` - diff touches only read-only `scripts/jump-flip-preflight*.sh` (outside `SENSITIVE_PATH_RE`, no user data/auth/deploy mutation), ruling out `single-user incident`, while `_jump_up_read()` gates J-b2's live flip stop-rule window, ruling out `none`. Dissent: if scope ever expands to `action.yml`, `jump-dial.sh`, or `apps/web-platform/infra/`, escalate to `single-user incident`.

### Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-12-10-a-preflight-that-reads-tokens-from-logs-must-anchor-them-and-a-scan-receipt-must-come-from-a-fresh-root.md`: Anchor every log-token parser to `${LOG_TS}` (`^<timestamp> <producer grammar>`), fence before untrusted stderr, and pair fixes with mutant/escape rows.
- `knowledge-base/project/learnings/2026-12-11-ubuntu-2404-openssh-96p1-hybrid-pq-kex-and-debug1-auth-matching.md`: Ubuntu 24.04 OpenSSH 9.6p1 emits vendor-suffixed `sntrup761x25519-sha512@openssh.com`; `jump-dial.sh` enforces `[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?`; watch `lint-fixture-content.mjs` on `@openssh.com` in learnings.
- `knowledge-base/project/learnings/2026-11-09-ere-group-addition-renumbers-bash-rematch-and-sed-bre-mutation-escapes.md` & `2026-05-15-pcre-vs-ere-and-pr-range-rename-detection.md`: `grep -E` / `sed -E` are POSIX ERE — never use PCRE `(?:...)`, `\s`, or `\t`.
- `knowledge-base/project/learnings/test-failures/2026-07-01-host-ugrep-vs-ci-gnu-grep-bre-backslash-escapes.md`: Prefer `grep -E` / `grep -F` over BRE backslash escapes (host `ugrep` vs CI GNU `grep`).
- `knowledge-base/project/learnings/test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md`: Keep `MIN_CASES` directly above its `if` guard and run `scripts/guard-vacuity-floor.test.sh`.

### Open Code-Review Overlap (Phase 1.7.5)

None — queried `gh issue list --label code-review --state open --limit 200` against `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (0 matches).

## Implementation Phases

### Phase 1: Update `_jump_up_read()` in `scripts/jump-flip-preflight.sh`

- Define `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` in `_jump_up_read()` (`scripts/jump-flip-preflight.sh:619`) with an inline comment citing `scripts/lib/jump-dial.sh:116` and `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`.
- Interpolate `${kex_opt}` strictly before `jump_up_stderr=` on both `:619` (`hs`) and `:621` (`JU_T`), and anchor the `sed -E` holder extraction on `:619` to `s/.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=\$/\1/`.
- Leave `:625` (`seen`) unchanged per CTO ruling T2.

### Phase 2: Update fixtures and add positive + negative mutation/escape rows in `scripts/jump-flip-preflight.test.sh`

- Update base fixtures at `:355` (`base_jb1_dispatch`), `:388` (`base_post_flip`), and `:606` (U3 bridge-run fallback) to include `kex=sntrup761x25519-sha512@openssh.com` strictly before `jump_up_stderr=`.
- Under `=== review rows: the jump_up read ===` (`:1068`), add rows (all using `fx "$A/jobs/..."`, never raw `>` redirects) covering:
  - **Positive:** legacy pre-#13965 line without `kex=` (`jb1-dispatch`, `post-flip`, and `post-flip-after` U5 window with distinct timestamp `10:15:00Z` verified in `evid during_read`), bare `kex=mlkem768x25519-sha256`, `kex=unknown`, multi-attempt retry (`attempt=1..2` failed with `kex=unknown`, `attempt=3` `reason=ok` with `kex=sntrup761x25519-sha512@openssh.com`), same-holder two `reason=ok` lines (mixed `kex=` + legacy, verifying `JU_T` takes the latest timestamp), CRLF (`\r\n`) log lines via ANSI-C `$'...\r'` (both non-empty and empty `jump_up_stderr=`).
  - **`:621`-only drift rows:** multi-line `post-flip` logs with a valid `reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` line at `10:15:00Z` followed by a `10:25:00Z` line violating each `:621` guard (`kex=foo=bar`, missing `jump_up_stderr=`, and indented `  HEAD_MSG: ...`), asserting `during_read` is `ok` AND `evid during_read` cites `at 2026-12-10T10:15:00Z` (not `10:25:00Z`).
  - **Negative / forgery-fence / mutation-catching rows (compact loop for malformed `kex=` cases):** single wrong holder with `kex=... jump_up_stderr=x` (`bad` with `ok holders: web-1`), mixed holders (`bastion` with `kex=` + `web-1` legacy and vice versa -> `bad`), empty `kex= `, space inside `kex=a b`, malformed `kex=foo=bar`, `kex=@bad`, `kex=a@b@c`, raw ANSI ESC byte (`$'...kex=foo\x1bbar jump_up_stderr=x'`), raw non-ASCII byte (`$'...kex=foo\xc3\xa9bar jump_up_stderr=x'`), pre-`jump_up_stderr=` CR (`$'...kex=unknown\r jump_up_stderr=x'`), duplicate `kex=a kex=b`, extra token between `holder=` and `jump_up_stderr=`, missing `jump_up_stderr=` with `kex=`, unanchored indented `  HEAD_MSG: jump_up ... kex=...`, forged `jump_up ... reason=ok holder=bastion kex=unknown jump_up_stderr=x` inside `jump_up_stderr=` of a `reason=hostkey_mismatch` line (`bad`), and forged `holder=web-1` inside `jump_up_stderr=` of a `reason=ok holder=bastion kex=unknown` line (`ok` for `bastion`).
- Bump `MIN_CASES` at `:1227` (plain integer literal directly above `if [[ "$cases" -lt "$MIN_CASES" ]]`) to the exact new assertion count.

### Phase 3: Verification

- Run `bash -n scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` and `shellcheck scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`.
- Run `bash scripts/jump-flip-preflight.test.sh` (must print `jump-flip-preflight: PASS` with all assertions >= updated `MIN_CASES`).
- Run ratchet guards: `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash apps/web-platform/infra/web-hosts-generic.test.sh`.

## User-Brand Impact

- **If this lands broken, the user experiences:** During the J-b2 production jump-holder flip (`#12867`), `--act post-flip` (`during_read`) and `--act post-flip-after` (`uf_d`, `uf_a_after`, `uf_b_after`, `uf_c_after`) false-fail (`bad`/`STOP` or `unverified`), stalling production infrastructure cutover or triggering a spurious rollback to `web-1` while operators manage the web-platform fleet.
- **If this leaks, the user's workflow / production operations are exposed via:** A loosened `jump_up_stderr=` fence in `_jump_up_read()` would allow untrusted remote SSH stderr or echoed workflow text to forge a `jump_up reason=ok` verdict during `--act post-flip`, failing open on an unverified bastion jump bridge that carries production deploy and Terraform applies.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-12 (T3): diff touches only read-only `scripts/jump-flip-preflight*.sh` (outside `SENSITIVE_PATH_RE`, no direct customer data/auth/billing/deploy mutation), ruling out `single-user incident`, while `_jump_up_read()` gates J-b2's live production flip stop-rule window, ruling out `none`.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_JUMP_PREFLIGHT v=1 act=<act> item=<post_merge_push_apply|during_read> result=<ok|bad|unverified> evidence=... and final verdict=<GO|STOP>"
  cadence: "per gated J-b1/J-b2/post-flip act execution (on-demand before each cutover step)"
  alert_target: "operator / CTO agent running preflight; non-zero exit (1=STOP, 2=usage) halts the gated act"
  configured_in: "scripts/jump-flip-preflight.sh (_jump_up_read, it_post_merge_push_apply, _during_eval, it_during_read)"

error_reporting:
  destination: "stdout structured verdict lines (SOLEUR_JUMP_PREFLIGHT v=1 ...); stderr for usage errors"
  fail_loud: "any missing/unparseable jump_up line emits result=bad (no single jump_up reason=ok holder=<h>) or result=unverified (jump_up line time unreadable) and forces verdict=STOP (exit 1)"

failure_modes:
  - mode: "jump_up log grammar drift (e.g. new or widened token between holder= and jump_up_stderr=)"
    detection: "result=bad with evidence 'no single jump_up reason=ok holder=<h> (ok holders: none; last: ...)' in SOLEUR_JUMP_PREFLIGHT stdout and CI suite scripts/jump-flip-preflight.test.sh"
    alert_route: "preflight exits 1 (verdict=STOP), halting the gated flip act; CI infra-validation deploy-script-tests fails red on regression"
  - mode: "holder= regex (:619) and timestamp regex (:621) diverge in _jump_up_read()"
    detection: "result=unverified with evidence 'jump_up line time unreadable' and post-flip-after U5 window unit tests failing"
    alert_route: "preflight exits 1 (verdict=STOP); scripts/jump-flip-preflight.test.sh fails red"
  - mode: "untrusted jump_up_stderr= content forges a reason=ok or holder= match"
    detection: "negative forgery-fence and mutation rows in scripts/jump-flip-preflight.test.sh"
    alert_route: "CI scripts/jump-flip-preflight.test.sh (shard 10) fails red before merge"

logs:
  where: "GitHub Actions job logs (apply-web-platform-infra.yml, jump-dial-probe.yml) read via gh api; preflight stdout in operator/agent session"
  retention: "GitHub Actions default 90 days"

discoverability_test:
  command: bash scripts/jump-flip-preflight.sh --act jb1-dispatch --jb1-pr 13763
  expected_output: "SOLEUR_JUMP_PREFLIGHT"
  credentials_required: "GitHub API auth (gh CLI) and Better Stack read via Doppler prd_terraform — post_merge_push_apply reads live GitHub Actions job logs for run 48905918176 and Better Stack heartbeat status; no unauthenticated sandbox command reaches live GitHub Actions logs"
```

## Guard Contract

### Guard 1 — `_jump_up_read()` `kex=` token parser and `jump_up_stderr=` forgery fence

**Property.** `_jump_up_read()` emits `ok` with timestamp `JU_T` if and only if the run's job logs contain column-0 `${LOG_TS}`-anchored `jump_up attempt=<n> reason=ok holder=<h>` line(s) for a single holder `<h> == $2`, carrying zero or one `kex=<alg>` token matching `scripts/lib/jump-dial.sh:116`'s closed ASCII alphabet strictly before `jump_up_stderr=`, with all untrusted stderr after `jump_up_stderr=` excluded from holder and timestamp matching.

**Assembly.** The single log-parsing chokepoint `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (`:595-628`), shared by both callers (`it_post_merge_push_apply` at `:629` for `--act jb1-dispatch` and `_during_eval` at `:870` feeding `during_read`, `uf_d`, and `_after_gate` for `--act post-flip` and `--act post-flip-after`), consuming logs from the sole `jump_up` emitter `.github/actions/cf-tunnel-ssh-bridge/action.yml:406` (which sources `scripts/lib/jump-dial.sh:116`). Verified by `scripts/jump-flip-preflight.test.sh` (registered in `scripts/test-all.sh:7795`, shard 10, floor-protected by `scripts/guard-vacuity-floor.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `${kex_opt}` from `:619` (`hs`) or `:621` (`JU_T`) in `_jump_up_read()` | RED |
| 2 | Drop the `jump_up_stderr=` fence or `${LOG_TS}` anchor on `:619` OR `:621` independently (or widen `kex_opt` to `[^[:space:]]+` allowing `=`/`@bad`/ESC/non-ASCII bytes on either line) | RED |
| 3 | Add a second `reason=ok` line naming a different holder (one carrying `kex=`, one legacy without `kex=`) after a compliant first line — a check that stops at the first line or ignores one format falsely returns `ok` | RED |
| 4 | Neuter the suite's dispatch (`eq`/`ok` always pass) or drop assertions below `MIN_CASES` | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Update `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (lines 619–621) and its suite (`scripts/jump-flip-preflight.test.sh`) to accept the optional `kex=<alg>` token emitted between `holder=<h>` and `jump_up_stderr=` by `.github/actions/cf-tunnel-ssh-bridge/action.yml` (introduced by #13965 while J-b1 #13763 was in flight)." [issue #14023] | Phase 1 (`scripts/jump-flip-preflight.sh:619-621`), Phase 2 (`scripts/jump-flip-preflight.test.sh`) | mapped |
| 2 | "Required fix: allow `(kex=[^[:space:]]+ )?` strictly before `jump_up_stderr=` (keeping untrusted stderr fenced) and add positive + negative mutation test rows in `scripts/jump-flip-preflight.test.sh`." [issue #14023] | Phase 1 (producer-strict `kex_opt` strictly before `jump_up_stderr=` per CTO ruling T1; satisfies the stricter subset of the ask), Phase 2 (positive + negative mutation rows) | mapped |
| 3 | "Also check `.github/actions/cf-tunnel-ssh-bridge/action.yml` to verify the exact `kex=` token format (including empty/unknown/special chars if any) and check whether any other regexes in `scripts/jump-flip-preflight.sh` or elsewhere match `jump_up attempt=`." [brief] | Research Insights (Premise Validation, Repo Research Findings, CTO ruling T1) | mapped |
| 4 | "Always use `Closes #14023` and `Ref #12867` / `Ref #9421` (NEVER `Closes #12867` or `Closes #9421`)." [brief] | Overview PR linking contract, AC10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/jump-flip-preflight.sh` (`_jump_up_read()` `:619-621` `kex_opt` + anchored `sed`) | asks 1–2 ("Update `_jump_up_read()` in `scripts/jump-flip-preflight.sh` (lines 619–621)", "keeping untrusted stderr fenced") | asked |
| `scripts/jump-flip-preflight.test.sh` (positive, legacy, `:621`-drift, and negative mutation/escape rows) | asks 1–2 ("and its suite (`scripts/jump-flip-preflight.test.sh`)", "add positive + negative mutation test rows in `scripts/jump-flip-preflight.test.sh`") | asked |
| `scripts/jump-flip-preflight.test.sh` (`MIN_CASES` floor bump at `:1227`) | — | inferred — justification: `scripts/guard-vacuity-floor.test.sh` and the suite's own anti-vacuity floor at `:1227-1231` require `MIN_CASES` to track newly added assertions so tests cannot be silently dropped |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 | Estimated changed lines: ~56
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 — Shared producer-strict `kex_opt` in `_jump_up_read()` (`scripts/jump-flip-preflight.sh:619-621`):** Both the holder-extraction `grep -aoE` (`:619`) and the timestamp-extraction `grep -aoE` (`:621`) share `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` strictly before `jump_up_stderr=` (matching `scripts/lib/jump-dial.sh:116` and `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`, per CTO ruling T1), and the `sed -E` on `:619` is explicitly bounded by `${kex_opt}jump_up_stderr=$`.
- [ ] **AC2 — Post-#13965 `kex=` acceptance (`scripts/jump-flip-preflight.sh:619-629,866-913`):** `_jump_up_read()` returns `ok` (with accurate `JU_T`) on `jump_up` lines carrying `kex=sntrup761x25519-sha512@openssh.com`, bare `kex=mlkem768x25519-sha256`, and `kex=unknown` across `--act jb1-dispatch` (`post_merge_push_apply`, including `src=bridge-run` fallback), `--act post-flip` (`during_read`), and `--act post-flip-after` (`uf_d` stop trigger 4 and U5 window `[max(DUR_T+3600, UFD_T), DUR_T+14400]`).
- [ ] **AC3 — Legacy pre-#13965 compatibility (`scripts/jump-flip-preflight.sh:619-621`):** `_jump_up_read()` continues to return `ok` (with accurate `JU_T` verified in `evid during_read` and U5 window) on legacy `jump_up` lines that omit `kex=` (`holder=<h> jump_up_stderr=...`) in both `jb1-dispatch` and `post-flip` / `post-flip-after`.
- [ ] **AC4 — Multi-attempt retry, same-holder dedup, and CRLF handling (`scripts/jump-flip-preflight.sh:619-621`):** Earlier failed attempts (`reason=hostkey_mismatch` / `unreachable` with `kex=unknown`) before a `reason=ok` attempt with `kex=<alg>` return `ok` with the `reason=ok` timestamp; two `reason=ok` lines for the same holder (mixed `kex=` + legacy) return `ok` with the final (`tail -n 1`) timestamp; CRLF (`\r\n` via `$'...\r'`) job log lines with empty or non-empty `jump_up_stderr=` return `ok`.
- [ ] **AC5 — Strict `jump_up_stderr=` forgery fence, `:621` parity, and fail-closed rejection (`scripts/jump-flip-preflight.sh:619-627`):** All of the following return `bad` (never `ok`): single wrong holder with `kex=... jump_up_stderr=x`, empty `kex= `, space inside `kex=a b`, malformed `kex=foo=bar`, `kex=@bad`, `kex=a@b@c`, raw ANSI ESC (`$'\x1b'`) inside `kex=`, raw non-ASCII (`$'\xc3\xa9'`) inside `kex=`, pre-`jump_up_stderr=` CR (`$'\r'`), duplicate `kex=a kex=b`, extra token between `holder=` and `jump_up_stderr=`, missing `jump_up_stderr=` with `kex=`, unanchored indented `  HEAD_MSG: jump_up ... kex=...`, mixed holders (`bastion` with `kex=` + `web-1` legacy and vice versa), and forged `jump_up ... reason=ok ...` inside `jump_up_stderr=` of a `reason=hostkey_mismatch` line. A forged `holder=web-1` inside `jump_up_stderr=` of a valid `holder=bastion kex=unknown` line is ignored (`ok` for `bastion`). Multi-line logs with a valid `10:15:00Z` line followed by a malformed/missing-stderr/indented `10:25:00Z` line return `ok` with timestamp `2026-12-10T10:15:00Z` (proving `:621` enforces the same guards as `:619`).
- [ ] **AC6 — Diagnostic `seen` preserved (`scripts/jump-flip-preflight.sh:625`):** Line `:625` stays unchanged so failure evidence remains within `emit()`'s 240-char cap (`:257`) (CTO ruling T2).
- [ ] **AC7 — Base fixtures updated & comprehensive suite rows (`scripts/jump-flip-preflight.test.sh:355,388,606,1068+,1227`):** Base fixtures `:355`, `:388`, `:606` emit `kex=sntrup761x25519-sha512@openssh.com`; all positive, legacy, `:621`-drift, and negative/escape rows from AC2–AC5 are present; `MIN_CASES` at `:1227` is raised to the exact new assertion count; `bash scripts/jump-flip-preflight.test.sh` exits 0 (`jump-flip-preflight: PASS`).
- [ ] **AC8 — Shell lint & repo ratchets green:** `bash -n scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`, `shellcheck scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash apps/web-platform/infra/web-hosts-generic.test.sh` all exit 0.
- [ ] **AC9 — Diff scope strictly bounded:** Only `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`, and this feature's planning/knowledge-base artifacts are touched (no `.github/workflows/`, no `apps/web-platform/infra/`).
- [ ] **AC10 — Issue linking discipline:** PR body uses `Closes #14023` and `Ref #12867` / `Ref #9421` (never `Closes #12867` or `Closes #9421`).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent (`soleur:engineering:cto`) ruled on all three technical forks (T1: producer-strict `kex_opt` alphabet matching `scripts/lib/jump-dial.sh:116` to block ANSI escapes from `gh api --allow-escape-sequences` and non-algorithm punctuation; T2: update base fixtures `:355,388,606` to live post-#13965 format + add explicit legacy/variant/adversarial rows while leaving `:625` `seen` unchanged to stay inside the 240-char evidence cap; T3: `Brand-survival threshold: aggregate pattern`). Plan Review (`architecture-strategist` + `security-sentinel`, `code-simplicity-reviewer`, `cto` DevEx lens) and Deepen-Plan (`test-design-reviewer`, Network-Outage Deep-Dive, Realism Auditor) verified all claims and closed the `:621`-only drift and byte-encoding gaps. All rulings and taste notes are persisted in `knowledge-base/project/specs/feat-one-shot-14023-jump-flip-preflight-kex/decision-challenges.md`. No UI surfaces, billing, legal documents, marketing copy, or vendor procurement are touched (`Product: NONE`).

## Test Scenarios

All scenarios live at pyramid layer **`unit`** inside `scripts/jump-flip-preflight.test.sh` (synthetic stub fixtures written via `fx "$A/jobs/..."`, deterministic, zero network calls):

1. **[unit] Base fixtures with live `kex=sntrup761x25519-sha512@openssh.com`:** Given `base_jb1_dispatch` (`:355`), `base_post_flip` (`:388`, cloned to `post-flip-after`), and U3 `bridge-run` fallback (`:606`) emitting `kex=sntrup761x25519-sha512@openssh.com` before `jump_up_stderr=`, when running `--act jb1-dispatch`, `--act post-flip`, and `--act post-flip-after`, then `post_merge_push_apply`, `during_read`, `uf_d`, and `uf_{a,b,c}_after` all return `ok` (`verdict=GO`) and stop trigger 4 boundary rows (`DUR_T+3600` ok, `DUR_T+3601` bad) still pass.
2. **[unit] Legacy pre-#13965 compatibility (no `kex=`):** Given `jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=...` (in `jb1-dispatch`) and `2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=...` (in `post-flip` and `post-flip-after`), when running each act, then `post_merge_push_apply`, `during_read` (citing `at 2026-12-10T10:15:00Z`), `uf_d`, and `uf_a_after` all return `ok`.
3. **[unit] Bare KEX and `kex=unknown`:** Given `kex=mlkem768x25519-sha256` and `kex=unknown` strictly before `jump_up_stderr=`, when running `jb1-dispatch` and `post-flip`, then both return `ok`.
4. **[unit] Multi-attempt retry:** Given attempts 1–2 with `reason=hostkey_mismatch` / `reason=unreachable` and `kex=unknown`, followed by attempt 3 `reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=...` at `10:21:00Z`, when running `post-flip`, then `during_read` returns `ok` with evidence citing `at 2026-12-10T10:21:00Z`.
5. **[unit] Same-holder multiple `reason=ok` lines (mixed `kex=` + legacy):** Given two `reason=ok holder=bastion` lines (first legacy at `10:15:00Z`, second `kex=sntrup761x25519-sha512@openssh.com` at `10:20:00Z`), when running `post-flip`, then `during_read` returns `ok` with timestamp `2026-12-10T10:20:00Z` (`tail -n 1`).
6. **[unit] CRLF (`\r\n`) job logs:** Given ANSI-C quoted `$'... kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x\r'` and `$'... kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=\r'` via `fx`, when running `post-flip`, then `during_read` returns `ok` with clean timestamp parsing.
7. **[unit] `:621`-only drift rows:** Given a valid `10:15:00Z` `reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` line followed by a `10:25:00Z` line with (a) `kex=foo=bar jump_up_stderr=x`, (b) missing `jump_up_stderr=`, or (c) indented `  HEAD_MSG: jump_up ...`, when running `post-flip`, then `during_read` returns `ok` AND `evid during_read` cites `at 2026-12-10T10:15:00Z` (not `10:25:00Z`).
8. **[unit] Wrong-holder & mixed-holder across formats:** Given a single wrong-holder line `holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` in `post-flip` -> `bad` (`ok holders: web-1`). Given `holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` plus `holder=web-1 jump_up_stderr=x` (and the reverse: `bastion` legacy + `web-1` with `kex=`), when running `post-flip`, then `during_read` returns `bad`.
9. **[unit] Forgery-fence & malformed `kex=` negative rows (ANSI-C quoting for raw bytes):** Given each malformed/adversarial log line below in `jb1-dispatch` or `post-flip`:
   - empty `kex= jump_up_stderr=x` -> `bad`
   - space inside `kex=foo bar jump_up_stderr=x` -> `bad`
   - punctuation / bad syntax `kex=foo=bar`, `kex=@openssh.com`, `kex=a@b@c` -> `bad`
   - raw ANSI ESC byte (`$'... kex=foo\x1bbar jump_up_stderr=x'`, without `[`) -> `bad`
   - raw non-ASCII byte (`$'... kex=foo\xc3\xa9bar jump_up_stderr=x'`) -> `bad`
   - pre-`jump_up_stderr=` CR (`$'... kex=unknown\r jump_up_stderr=x'`) -> `bad`
   - duplicate `kex=unknown kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` -> `bad`
   - extra token `kex=unknown extra=1 jump_up_stderr=x` -> `bad`
   - missing `jump_up_stderr=` (`holder=bastion kex=sntrup761x25519-sha512@openssh.com`) -> `bad`
   - unanchored indented echo `  HEAD_MSG: jump_up attempt=1 reason=ok holder=web-1 kex=unknown jump_up_stderr=x` -> `bad`
   - forged `jump_up attempt=1 reason=ok holder=bastion kex=unknown jump_up_stderr=x` inside `jump_up_stderr=` of a `reason=hostkey_mismatch` line -> `bad`
   - forged `holder=web-1` inside `jump_up_stderr=` of a valid `reason=ok holder=bastion kex=unknown jump_up_stderr= holder=web-1 jump_up_stderr=x` -> `during_read` returns `ok` (ignores stderr payload, sees only `bastion`).
10. **[unit] Verification commands:**
    - `bash -n scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` -> exit 0
    - `shellcheck scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` -> exit 0
    - `bash scripts/jump-flip-preflight.test.sh` -> exit 0 (`jump-flip-preflight: PASS`)
    - `bash scripts/guard-vacuity-floor.test.sh` -> exit 0
    - `bash plugins/soleur/test/fixture-relative-assert.test.sh` -> exit 0
    - `bash apps/web-platform/infra/web-hosts-generic.test.sh` -> exit 0

## Success Metrics

- `scripts/jump-flip-preflight.test.sh` passes 100% with bumped `MIN_CASES` covering live `kex=`, legacy, `:621`-drift, variant, and adversarial/mutation cases.
- Live `--act jb1-dispatch --jb1-pr 13763` reads run `48905918176`'s `post_merge_push_apply` as `ok` instead of `bad` (post-merge verification for `#12867` J-b2 preflight readiness).
- Zero regressions across `guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, and `web-hosts-generic.test.sh`.

## Dependencies & Risks

- **Upstream producer drift:** If a future PR widens `scripts/lib/jump-dial.sh:116`'s KEX algorithm regex beyond `[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?`, `_jump_up_read()` will fail closed until updated in lockstep (documented in inline comment and CTO ruling T1 dissent).
- **Future `lint-fixture-content.mjs` scope expansion:** Currently scans only fixture/golden/snapshot/learnings paths, not `scripts/`; if expanded to `scripts/*.test.sh`, the `@openssh.com` literal in `scripts/jump-flip-preflight.test.sh` will require an exemption or `issue:#NNN` waiver (documented in CTO ruling T2 dissent).
- **Duplicate WIP PRs on branch:** Collision pre-check saw two empty draft WIP PRs (`#14028`, `#14029`) on `feat-one-shot-14023-jump-flip-preflight-kex` (`files: []`); the parent one-shot orchestrator handles PR selection/cleanup at ship time.

## References & Research

- Issue: `#14023` (Ref `#12867`, Ref `#9421`)
- Related PRs: `#13965` (`dc6280cbaa`, added `kex=` to bridge up-check), `#13763` (`ee465b718d`, added `scripts/jump-flip-preflight.sh`)
- Live run evidence: `apply-web-platform-infra.yml` run `48905918176` (`ee465b718dc1baa00fce1172d91cb8112e5d6078`)
- Producer contract: `.github/actions/cf-tunnel-ssh-bridge/action.yml:25,393-394,406` and `scripts/lib/jump-dial.sh:18-20,48,116-127`
- Target files: `scripts/jump-flip-preflight.sh:595-629,866-913` and `scripts/jump-flip-preflight.test.sh:355,388,606,1068-1078,1227-1234`
- Technical rulings: `knowledge-base/project/specs/feat-one-shot-14023-jump-flip-preflight-kex/decision-challenges.md`
