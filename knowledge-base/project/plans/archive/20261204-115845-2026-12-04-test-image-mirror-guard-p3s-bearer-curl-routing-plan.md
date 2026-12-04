---
title: "test(infra): close the image-mirror guard P3s, route the engine through bearer-curl.sh, drop the census arm-f floor"
date: 2026-12-04
slug: test-image-mirror-guard-p3s-bearer-curl-routing
branch: feat-one-shot-13327-iron-proxy-mirror-guard-p3s
issue: 13327
lane: single-domain
type: chore
closes: 13327
brand_survival_threshold: none
---

# test(infra): close the image-mirror guard P3s, route the engine through bearer-curl.sh, drop the census arm-f floor

## Overview

Tracker #13327 collects the review tail of the merged image-mirror PR #13316: three guard-test gaps
(a crane-write denylist that should be an allowlist, a copy() call counter blind to unquoted calls, and
a GitHub path-filter glob emulator that misreads `?`, `+`, `[...]` and a leading `**/`), the
architecture seat's request that the mirror engine send its GitHub token through the shared
`scripts/lib/bearer-curl.sh` library rather than a hand-built stdin-config curl, two test-file nits,
and four Guard 3 census edges posted from #13340. Once the engine stops carrying its own `case` token
guard, the stale-ghs census arm f has no live corpus member, so its `f >= 1` per-arm liveness floor is
dropped in the same change, as the floor's own failure text prescribes.

## Enhancement Summary

**Deepened on:** 2026-12-04
**Sections enhanced:** Scope Check (rewritten to the Ask Mapping / Provenance / Split schema), Guard 5
matrix (rows 3 and 5 corrected to the real failure path), Phase 2.2 (harness change the new env row needs).
**Research agents used:** CTO agent (9 rulings, F1-F9), learnings-researcher (8 learnings). The full
per-section research and review-agent fan-out was not run in this pass, to stay inside the planning
subagent's token budget; the plan is test-and-tooling only with every fork already ruled, and
`soleur:review` runs the full panel on the diff.

### Key Improvements
1. Gates checked mechanically: User-Brand Impact (threshold none, sensitive-path scope-out present),
   Observability (allowlisted `grep` probe, literal expected output), PAT halt (no PAT-shaped variable),
   Guard Contract (`lint-guard-contract.py`: 5 entries, OK), Scope Check (one live section, all rows mapped
   or justified), Task Design / Encryption / UI / Downtime (not triggered: no new workflow, store,
   connection, UI or serving-surface change).
2. Guard 5's mutation rows now name the path a mutant actually takes: without the pre-guard, bc_curl's
   rc 2 falls into the existing "could not reach" arm (rc 1), so the discriminator is the message, not
   the rc.
3. The SSLKEYLOGFILE row needs `run()` to accept extra environment; added to Phase 2.2.

### New Considerations Discovered
- Verify-the-negative: "the token never reaches argv" holds by construction in `_bc_send` (the value goes
  only into the `printf` feeding `--config -`); "assert_zot_reachable's curl carries no credential" holds
  (engine line 179: no header, no `-u`).
- `bc_ok` trims trailing whitespace; `ghcr_login` does not. Recorded as an accepted asymmetry.

## Research Insights

**Premise Validation (Phase 0.6).** #13327 is OPEN (P3, chore). Its body holds items 1-3; its comment thread
adds item 4 (fixed on #13316), item 5 (route `ghcr_visibility` through `scripts/lib/bearer-curl.sh`, the
architecture seat's 14th P3), item 6 (two test-file nits) and four arm-F/E census edges from #13340's
ship-time consult. #13316 and #13340 are merged. The collision pre-check found one open PR naming #13327:
#13527, this branch's own draft (`SOLEUR_COLLISION exit=10 prs=13527 foreign=none`), not a duplicate.
Every cited path exists on this branch (cut from main at 068d85de84).

**Locating "Guard 3's f>=1 corpus floor" (verified, not assumed).** It is NOT in the pin test's Guard 3
(A-5 scope) nor in the argv-bearer S8 "Guard 3" (registry login census, floors 15/9, untouched by this
change: the engine's two `--password-stdin` crane logins stay). It is the per-arm liveness floor of the
stale-ghs census ("Guard 3 (#9999)") in `scripts/lint-shell-trace-credential-refusal.test.sh`, the
`[ "$_ghs_n_f" -ge 1 ]` conjunct of the `stale-ghs census per-arm liveness` row. Its own fail text reads:
"f=… (floor 1: the #13316 image-mirror engine's case guard; when #13327 routes that engine through
bc_ok_var, drop this floor, the arms e+f end-to-end row keeps arm f proven)". Measured with the suite's
own `_GHS_ARM_F_ERE` and `_G3_PATHS`: arm f's file list is exactly two files, and only the engine
produces an f row (`.github/scripts/bump-inngest-bootstrap-pin.sh:256` is `case "${GH_TOKEN:-}" in
*[[:cntrl:]]*)`, no negated glob, and its window closes on the same line). After routing, n_f = 0 on the
real corpus, so the floor must go in the same change or the suite reds. Arm f stays proven by the
end-to-end fixture (`_GHS_FX_HEAD_WANT="rc=0,… n=1,1,1,1,1,2,6 seen=13"`), which is untouched.

**Relevant files.**
- `scripts/iron-proxy-image-mirror.sh` — `ghcr_visibility()` (the inline `case "$GITHUB_TOKEN"` guard and
  the hand-built `curl … --config -`); xtrace refusal at the top; `ROOT` resolved after arg parsing;
  `copy()`, `ghcr_login()`, the three mode arms.
- `scripts/lib/bearer-curl.sh` — `bc_ok_var`, `bc_refuse`, `bc_curl` (`_bc_send`: per-spec `bc_ok`,
  trailing-whitespace trim, `_bc_tail_ok`, `env -u SSLKEYLOGFILE … curl --disable --noproxy '*' "$@"
  --config -`). `--proto`, `-m`, `-sS`, `-w`, `-H 'Accept: …'` are all accepted by `_bc_tail_ok`.
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` — Guard 2b (arm pins, crane-write
  denylist `\bcrane\s+(copy|cp|push|tag|mutate|append|delete|rebase|flatten)\b`, copy counter
  `/\bcopy\s+"/g` == 4), xtrace describe, Guard 2c (`extract()` of fail/REMEDY/3 functions run under a
  fake `curl` on PATH; rows for stdin channel, refusal kinds, byte sweep 0x01-0x7f), Guard 3 (A-5
  closed allowlist over `git grep -lIiE 'iron[^a-z0-9]{0,3}proxy|<digest hex>'`).
- `apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh` — `probe_infra` python heredoc,
  `gh_glob`, `gh_paths_include`, the `callers_paths` check; `MIN_ASSERTIONS=63`.
- `scripts/lint-shell-trace-credential-refusal.test.sh` — Guard 3 header (arms A-F, residual list),
  `_ghs_census_scan` arm f loop (`sed -n "${_fl},$(( _fl + 30 ))p" | sed '/esac/q' | grep -aoE
  '\*\[[!^][^]]{1,80}\]'`), the per-arm liveness row, the end-to-end fixture.
- `.github/workflows/iron-proxy-image-mirror.yml` — `pull_request.paths` (5 entries, pinned verbatim by
  the pin test's Guard 2).
- `scripts/lib/test-affected-paths.sh` — `AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS` declares the pin
  test's ENGINE/WORKFLOW edges by glob (`glob:scripts/*-image-mirror.sh`) precisely so the image name
  is never spelled there.
- `knowledge-base/engineering/architecture/decisions/ADR-280-…md` — "The inline-wrapper clause": an
  inline wrapper only where sourcing a repo file is ruled out; the engine knows `$ROOT`, so the library
  is the form.

**Constraint (gate A-5).** Every tracked file outside `knowledge-base/` that matches
`iron[^a-z0-9]{0,3}proxy` (case-insensitive) must be on the pin test's closed allowlist. Edits to
`scripts/lint-shell-trace-credential-refusal.test.sh`, `scripts/lib/bearer-curl.sh`,
`scripts/lib/test-affected-paths.sh` must therefore never spell the image name (the lint test already
says "image-mirror engine" for this reason).

**Floor ledger (ADR-193).** `apps/web-platform/infra/` and `apps/web-platform/test/infra/` are
`DEFERRED_DIRS` in `scripts/guard-vacuity-floor.test.sh`. The zot guard suite already carries a
`MIN_ASSERTIONS` floor, so it is already floor-bearing; adding rows (and raising `MIN_ASSERTIONS` to the
new measured count) does not change the deferral ledger. If CI's guard-vacuity-floor reds naming a
touched suite as a new floor-bearing file, promote it as a FILE in `PROMOTED_FILES`; never raise
`MAX_DEFERRED`.

**Property List (Phase 0.6b).**
- P1: no registry write outside `copy()` in the engine can be added without the pin test going red,
  whatever its spelling (subcommand, global flag, continuation, quoting, other tool).
- P2: every call of `copy` outside its definition is one of the four reviewed arm lines.
- P3: the zot guard's path-coverage probe never reports "covered" for a path GitHub would not trigger on.
- P4: the GitHub token reaches GitHub only through the one maintained library (shape judged by `bc_ok`,
  tail checked, TLS/key-log environment unset), never argv, and a bad token is refused with zero requests.
- P5: the census suite stays green and non-vacuous after the engine stops carrying its own token `case`.
- P6: the census's only silent-pass window edge (`sed '/esac/q'`) is closed or stated.

**Cut List.** None of the ask's mechanisms is cut: each maps to one property above, and no mechanism on
main already provides P1-P3 or P6. Item 4 of the tracker (bundle-edge comment) was already fixed on
#13316 (df643cabfe) and is out of scope.

**Institutional learnings applied.**
- `2026-10-05-a-guard-built-from-spellings-needed-an-allowlist-…` — a guard over an open set of spellings
  is a denylist that review defeats round by round; state the allowed set (items 1, 2).
- `2026-08-20-every-guard-i-fixed-was-narrower-than-the-claim-it-carried.md` — a floor counting rows is
  propped up by degenerate rows; after dropping arm f's corpus floor, its proof is the synthetic fixture,
  which asserts exact rows, not a count.
- `2026-08-13-the-fixture-shape-decided-what-the-assertion-could-possibly-catch.md` — floors must not route
  through the machinery they audit; keep the census floors' direct-exit shape untouched.
- `2026-10-08-a-pipe-tail-swapped-for-a-command-substitution-aborts-mute-…` — under `set -euo pipefail` a
  non-zero helper inside `{ …; }` aborts before the next statement; the reason `bc_refuse … || true`.
- `2026-10-06-an-argv-bearer-sweep-needed-a-ratchet-…` — process substitution, never a pipe, for the
  config channel (bc_curl already does this).
- `2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md` — a home-made paths-filter emulator
  drifts from the runner; supports failing closed on unsupported metacharacters instead of emulating.

**Technical rulings.** Nine forks were ruled by the CTO agent on 2026-12-04 and are persisted in
`knowledge-base/project/specs/feat-one-shot-13327-iron-proxy-mirror-guard-p3s/decision-challenges.md`
(F1-F9). No question goes to the operator.

## Research Reconciliation — Spec vs. Codebase

| Claim (brief / tracker) | Reality | Plan response |
|---|---|---|
| "Guard 3 f>=1 corpus floor … likely in the argv-bearer census" | It is the stale-ghs census per-arm liveness floor in `scripts/lint-shell-trace-credential-refusal.test.sh`; the argv-bearer S8 "Guard 3" is a different census (registry login, 15/9) | Drop only `[ "$_ghs_n_f" -ge 1 ]`; leave S8 untouched |
| Tracker item 5: map bc_curl rc 2 to `fail visibility` | ADR-280 decision 3: never branch on rc 2 (collides with curl's exit 2) | Pre-guard with `bc_ok_var` + `bc_refuse`, so shape refusal never reaches bc_curl (F1) |
| Tracker item 6: "é also pins the C-locale match" is false | After routing, the class lives in `bc_ok` (`local LC_ALL=C`) | Reword per F8; the row stays |
| Tracker item 3: "implement the quantifiers and classes" | No consumer pattern uses them | Fail closed instead (F6), implement only the leading `**/` |

## Scope Check

### Ask Mapping

| Ask (quoted from the brief / tracker) | Plan item | Status |
|---|---|---|
| "close the deferred review P3s in the iron-proxy mirror guards" — #13327 item 1 (crane-write allowlist) | Phase 2.4 | mapped |
| same — #13327 item 2 (copy() call counter) | Phase 2.5 | mapped |
| same — #13327 item 3 (gh_glob semantics) | Phase 3 | mapped |
| same — #13327 item 6 (two pin-test nits) | Phase 2.3 | mapped |
| same — the four arm-F/E census edges posted on #13327 | Phase 4.2-4.4 | mapped (item 1 fixed, 2-4 stated as fail-closed residuals, CTO F7) |
| "route the image-mirror engine through scripts/lib/bearer-curl.sh" (#13327 item 5) | Phase 1.1-1.3, 2.1-2.2 | mapped |
| "then drop Guard 3's f>=1 corpus floor" | Phase 4.1 | mapped |
| "If a floor-bearing suite lands in a deferred directory, promote it as a FILE in PROMOTED_FILES; never raise MAX_DEFERRED" | Files to Edit (conditional guard-vacuity-floor entry), task 6.3 | mapped |
| #13327 item 4 (bundle-edge comment) | none | descoped — justification: already fixed on #13316 in df643cabfe |

### Plan-Item Provenance

| Plan item | Provenance | Justification |
|---|---|---|
| Phases 1-4 core edits | asked | quoted above |
| Phase 1.4 workflow `pull_request.paths` + pin-test list entry for the library | inferred | once the engine runs library code, a library-only change can break rehearse's live GitHub read; the pin test itself says a dropped path "silently stops the rehearsal" (CTO F3) |
| Phase 1.5 selection edge in test-affected-paths.sh (DROPPED, CTO R2) | inferred | the pin test's Guard 2c now executes library code; without the edge a library-only PR skips the suite that pins the engine's use of it (CTO F3) |
| Phase 1.6 fan-out ledger row wording | inferred | its row states the path filter; touched only if a ledger suite pins the wording or it becomes false |
| Phase 3.3 `MIN_ASSERTIONS` raise | inferred | the suite's own floor must cover the new rows or deleting them stays green (Guard 3 harness row) |

### Split Assessment

Files to Edit: 6 certain + 2 conditional; Files to Create: 0. The routing, the census floor drop and the
arm-f window fix are coupled (the floor cannot drop before the routing lands; the window fix becomes arm
f's only proof once it does); the test-only items touch the same two suites.
- Recommendation: one PR.

## Implementation Phases

### Phase 1 — route `ghcr_visibility` through the library (engine + harness + wiring)

Write the failing pin-test rows first (Phase 2's Guard 2c changes), then:

1. `scripts/iron-proxy-image-mirror.sh`, right after `ROOT="$(cd …)"`:
   `source "$ROOT/scripts/lib/bearer-curl.sh" || fail setup "could not load scripts/lib/bearer-curl.sh"`
   (`fail` must be defined before this line, or use an inline `echo ::error:: …; exit 1` with the same
   `IRON_PROXY_MIRROR_FAIL stage=setup` shape; pick the one that keeps `fail` defined exactly once).
2. In `ghcr_visibility()`: delete the `local LC_ALL=C bad=""` block, the `case "$GITHUB_TOKEN"` and the
   refusal; keep the `[[ -n "${GITHUB_TOKEN:-}" ]]` check. Add
   `bc_ok_var GITHUB_TOKEN || { bc_refuse iron-proxy-image-mirror GITHUB_TOKEN || true; fail visibility
   "GITHUB_TOKEN has an unexpected shape; not sent. Locally: export the output of gh auth token (after gh
   auth refresh -s read:packages). If this is the workflow's own secrets.GITHUB_TOKEN, GitHub changed its
   token alphabet: widen bc_ok in scripts/lib/bearer-curl.sh (ADR-280)"; }`.
3. Replace the curl with
   `out="$(bc_curl iron-proxy-image-mirror 'Authorization:Bearer :GITHUB_TOKEN' -- --proto '=https' -m 30
   -sS -w '\n%{http_code}' -H 'Accept: application/vnd.github+json'
   "https://api.github.com/orgs/${org}/packages/container/${package}")" || fail visibility "could not reach …"`
   (message unchanged). Update the comment above the function: the token rides the library's stdin
   config.
4. `.github/workflows/iron-proxy-image-mirror.yml` `pull_request.paths`: append
   `'scripts/lib/bearer-curl.sh'`; update the pin test's exact list (Guard 2) to match.
5. ~~`scripts/lib/test-affected-paths.sh` selection edge~~ — not added (CTO R2, decision-challenges.md):
   a bundle-level edge selects the whole web-platform bundle on every library edit; CI's test-webplat
   leg runs on any library diff (not oracle-skippable) and the workflow's `pull_request.paths` covers
   rehearse.
6. `scripts/pr-fanout-ledger.txt` row for the mirror workflow says "path-filtered to the engine, the pins
   and the guard test": extend to name the library if a ledger suite pins the wording (check with
   `grep -n 'image-mirror.yml' scripts/pr-fanout-ledger.txt` and the ledger's test).

### Phase 2 — pin test (`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`)

1. **Guard 2c harness.** `extract()` also lifts the engine's exact `source "$ROOT/scripts/lib/bearer-curl.sh" …`
   line (regex on content, throw if absent) and the script sets `ROOT=<REPO_ROOT>` before it. `FUNCS`
   unchanged; the "defined exactly once" row also asserts the source line occurs exactly once.
2. **Guard 2c rows.**
   - stdin row: keep `--config -` in argv, token absent from argv, `Authorization: Bearer fake_token` on
     stdin; add `Accept: application/vnd.github+json` in argv (it moved from the config to `-H`).
   - refusal row: for each bad token assert `[rc, calls] == [1, 0]`, stderr contains `unexpected shape`,
     `gh auth token`, `SOLEUR_CREDENTIAL_REFUSED script=iron-proxy-image-mirror reason=<r>` with
     `control_char` for `\n`/`\r` rows and `token_shape` for space, quote, apostrophe, backslash, `$`, é;
     token never in stderr; stdin empty.
   - new row: `zq9x\n` (trailing newline) is sent as `Bearer zq9x` (rc 0, 1 call) — pins bc_ok's trim.
   - byte sweep: unchanged (characters sit mid-token).
   - new row: with `SSLKEYLOGFILE=/tmp/x` in the environment, the fake curl records `env` and the variable
     is absent (proves the library, not an inline curl, made the request). `run()` today passes only
     PATH, GITHUB_TOKEN and HOME: add an optional extra-env parameter, and have the fake curl append
     `env` output to a file.
3. **Nits (item 6).** Reword the é comment to "é pins that bc_ok's class is matched in the C locale";
   move the xtrace `describe` so the Guard 2c header comment sits directly above Guard 2c.
4. **Guard 2b crane allowlist (item 1, F4).** Build a normalised view of the engine: quote-aware
   comment strip (`#` only at word start, outside quotes), join `\`-continued lines, drop the message
   string of every `fail <stage> "…"` call. Outside `copy()`: every `crane` token (bare or `*/crane`) in
   command position — line start, after `$(`, `|`, `;`, `&&`, `||`, after `retry`, after
   `timeout [-k N] <secs>` — must be followed directly by a subcommand in {auth, digest, manifest, blob,
   validate}; `command -v crane` is the one allowed presence probe; any other `crane` token fails as
   unclassifiable. Inside `copy()`: exactly one `crane copy`. Negative check over the whole normalised
   text: no `oras`, `skopeo`, `gcrane`, `regctl`, `docker push`, `podman push`, `buildah push`.
5. **copy call set (item 2, F5).** Outside `copy()`, on the normalised view, the lines carrying the word
   `copy` equal exactly the set {`copy "$SRC" "$A"`, `copy "$A" "$B"`, `copy "$SRC" "$GHCR_REF"`,
   `copy "$GHCR_REF" "$ZOT_REF"`} (trimmed), count 4.
6. **Self-tests for 4 and 5.** Factor the two checks into functions over a text argument and run them on
   synthetic mutants (Guard Contract matrices) in an `it.each`, so each RED row is executed, not argued.

### Phase 3 — `gh_glob` (`apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh`, F6)

1. In `probe_infra`'s python: `gh_glob` raises `Unsupported` on `?`, `+`, `[` or `]`; a leading `**/`
   compiles to `(?:.*/)?`. `gh_paths_include` lets the exception propagate; the `callers_paths` check
   catches it and prints `no` plus a stderr line naming the pattern.
2. Add a `glob_selftest` check to the same heredoc (so the rows exercise the production function, not a
   copy): `**/x.yml` matches `x.yml` and `a/b/x.yml`; `*.yml` does not cross `/`; `**` crosses; `!`
   negation after inclusion excludes; `a?.yml`, `a+.yml`, `[ab].yml` each raise. Assert it with one
   `assert` row, plus one row that feeds a synthetic workflow whose `paths` holds `'.github/workflows/*-mirror?.yml'`
   through `callers_paths` and expects `no`.
3. Raise `MIN_ASSERTIONS` from 63 to the new measured count (state the count in the comment).

### Phase 4 — census (`scripts/lint-shell-trace-credential-refusal.test.sh`, F7)

1. Per-arm liveness row: delete `&& [ "$_ghs_n_f" -ge 1 ]` and the `f=…` floor clause of the fail text;
   keep `f=$_ghs_n_f` in the pass/fail report as an observed count. Comment: arm f has no live corpus
   member since the image-mirror engine moved to the library (ADR-280 inline-wrapper clause, #13327);
   the end-to-end fixture row is its proof. Do not spell the image name.
2. Arm f window: replace `sed '/esac/q'` with an awk that strips `#` comments (word-start, outside
   quotes is enough for shell `case` bodies), counts `case … in` / `esac` depth from the head line, and
   stops when depth returns to 0; keep the 30-line cap and the byte-wise `LC_ALL=C`.
3. End-to-end fixture: add one file whose token `case` holds a nested `case … esac` on an early arm and a
   comment containing `esac`, then a stale negated glob after both; update `_GHS_FX_HEAD_WANT`
   (`n_f` 6 → 7, `seen` 13 → 14) and the expected stale rows.
4. Guard 3 header: update arm F's text (no live member; window is depth-tracked); add residuals 2-4 from
   #13340's consult as fail-closed: POSIX bracket classes cut at the first `]` (arms E and F), an earlier
   `case` on the token head's line, an allowlist key cut at the first `:` and C-quoted paths (rc 2).
   Replace "scripts that can source scripts/lib/bearer-curl.sh should (#13327)" with the present tense.

## Files to Edit

- `scripts/iron-proxy-image-mirror.sh`
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`
- `apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh`
- `scripts/lint-shell-trace-credential-refusal.test.sh`
- `.github/workflows/iron-proxy-image-mirror.yml`
- ~~`scripts/lib/test-affected-paths.sh`~~ (dropped, CTO R2)
- `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh` (the S4 library-user manifest gains
  the engine through a glob, never its name; review finding)
- `scripts/pr-fanout-ledger.txt` (only if its row's wording is pinned or now false)
- `scripts/guard-vacuity-floor.test.sh` (only if CI names a touched suite as a new floor-bearing file:
  add it to `PROMOTED_FILES`; never raise `MAX_DEFERRED`)

## Files to Create

None.

## Open Code-Review Overlap

1 open code-review issue touches these files: #13327 itself (the tracker this plan closes). Disposition:
fold in, `Closes #13327` in the PR body.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly; the engine runs only in the
dispatch-only mirror/verify jobs and the advisory rehearse job. A broken routing would fail the
operator's next mirror or verify run at the visibility read (`IRON_PROXY_MIRROR_FAIL stage=visibility`),
delaying the iron-proxy image rollout (PR-3 of #11637).
**If this leaks, the user's workflow is exposed via:** the job's `GITHUB_TOKEN` (packages: read/write
scoped to this repo), only if the token reached argv or a trace; the library keeps it on stdin config and
refuses xtrace, and the pin test asserts both.
- **Brand-survival threshold:** none
- threshold: none, reason: CI-only test and tooling change; the one credential path changed moves to the
  repo's tested library with the same stdin channel, and no user data or production host is touched.

## Guard Contract

### Guard 1 — crane registry writes live only in copy() (pin test Guard 2b)

> **Superseded 2026-12-04 (review, CTO R1):** the Property, Assembly, matrix and harness rows below
> describe the work-phase guard. The guard now reads: against accidental drift, outside copy(), neither
> the engine nor the library it sources contains a registry-writing command spelled with a literal tool
> name, in any quoting, escaping, comment or continuation form; the engine's network calls are exactly
> the pinned lines. It scans every `crane` substring, a dequoted view, the exact retry()/copy() bodies,
> every retry call's shape, the exact bc_curl and zot curl lines and a widened writer/dispatch denylist;
> every mutant asserts its reason; the always-true harness row is gone. The Guard 2b header in the pin
> test owns the current wording and its residuals.

**Property.** Outside `copy()`, the engine invokes no registry-writing command in any spelling.
**Assembly.** Chokepoint: the normalised engine text (comment-stripped, continuations joined, fail
messages dropped), scanned for every `crane` token in command position (bare or path) and every other
registry-writing tool name; the allowed set is the five read/auth subcommands plus `command -v crane`.
**Mutation matrix.**

| # | Mutation (on a synthetic copy of the engine) | Expected |
|---|---|---|
| 1 | add `crane index append …` to `verify_target` | RED (subcommand not allowed) |
| 2 | add `crane --insecure copy a b` to `ghcr_login` | RED (flag before subcommand) |
| 3 | add `retry timeout -k 5 60 crane \` + next line `mutate x` | RED (continuation joined) |
| 4 | add `echo "#"; crane push x y` at top level | RED (quote-aware `#` strip) |
| 5 | add `/usr/local/bin/crane tag x y` | RED (path-invoked) |
| 6 | add `skopeo copy a b` / `oras push x` / `docker push x` | RED (negative list) |
| 7 | a compliant `crane digest` then a second, non-compliant `crane edit manifest` in the same helper | RED (scan does not stop at first member) |
| 8 | guard dispatch: normalised view returns empty text | RED (the scan must see ≥ the measured count of `crane` tokens on the real engine) |

**Harness rows.** Must-PASS: the real engine, and the real engine with a new `crane manifest` read added
to `verify_target` (permitted). Harness RED: replacing the allowlist with an always-true predicate makes
mutation rows 1-7 fail the `it.each`.
**Anchor.** The allowed-subcommand set is a literal in the test, reviewed in the PR diff; widening it is a
visible test edit, not a value the engine can move.

### Guard 2 — copy calls are exactly the four reviewed arm lines

**Property.** Every use of `copy` outside its definition is one of the four reviewed call texts.
**Assembly.** The normalised engine text outside the `copy()` body, every line carrying the word `copy`.
**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | add `copy $GHCR_REF $ZOT_REF` (unquoted) to `verify_target` | RED |
| 2 | add `for r in a b; do copy "$r" x; done` | RED |
| 3 | delete `copy "$A" "$B"` from rehearse | RED (set differs, count 3) |
| 4 | duplicate `copy "$SRC" "$GHCR_REF"` | RED (count 5) |
| 5 | dispatch: copy() body bounds not found | RED (throws) |

**Harness rows.** Must-PASS: the real engine with a comment line `# copy later` added. Harness RED: a
set comparison replaced by a count-only check lets row 2 + row 3 combined (net count 4) pass — include
that combined mutant.
**Anchor.** The four texts are also pinned by the arm() rows; both live in the reviewed test.

### Guard 3 — the zot guard's path probe fails closed on unsupported glob syntax

**Property.** `callers_paths` never answers `yes` for a pattern whose GitHub meaning the probe does not
implement.
**Assembly.** `gh_glob` is the only compiler of `paths` patterns in `probe_infra`; `gh_paths_include` the
only consumer.
**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | `paths` entry `.github/workflows/*-mirror?.yml` | `no` + stderr names it |
| 2 | `paths` entry `.github/workflows/[a-z]*.yml` | `no` |
| 3 | `paths` entry `.github/workflows/a+.yml` | `no` |
| 4 | a supported entry first, then a `?` entry second | `no` (every pattern compiled) |
| 5 | `glob_selftest` with `gh_glob` reverted to the old body | RED (the `?` rows stop raising) |

**Harness rows.** Must-PASS: `**/x.yml` matches `x.yml` (zero directories) and the real infra-validation
paths still give `yes`. Harness RED: deleting the `glob_selftest` assert line drops the run below the
raised `MIN_ASSERTIONS`.
**Anchor.** `MIN_ASSERTIONS` is a literal in the suite; ADR-193's ledger guards its deferred-dir status.

### Guard 4 — census arm f judges every negated glob in a token case

**Property.** Every negated glob inside a GitHub-token `case … esac` (nesting and comments included) is
judged.
**Assembly.** `_ghs_census_scan`'s arm f loop is the only producer of f rows; its window extractor is the
chokepoint.
**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | revert the window to `sed '/esac/q'` | RED (fixture's nested-case file loses its stale row; n_f 7 → 6) |
| 2 | depth counter that ignores `case` (closes at first `esac`) | RED (same row) |
| 3 | comment strip removed | RED (comment-`esac` closes the window early) |
| 4 | a second token `case` after a compliant first in one file | RED unless both judged (fixture already holds case.sh with two) |
| 5 | arm f dropped from the `_ghs_hits` merge | RED (fixture head `n=…,7`) |

**Harness rows.** Must-PASS: canonical `case` guards in the fixture stay clean; a non-token `case` after
an `esac` stays unjudged. Harness RED: changing `_GHS_FX_HEAD_WANT` back to `n_f=6` fails on the new file.
**Anchor.** The fixture inputs and expected rows are literals in the suite, reviewed in the diff.

### Guard 5 — the visibility read goes through the library

**Property.** The engine's GitHub request is made by `bc_curl`, with the token on stdin config only, and
a bad token causes zero requests.
**Assembly.** `ghcr_visibility` is the only credentialed curl in the engine (`assert_zot_reachable`'s curl
carries no credential); the harness lifts the engine's own source line and functions.
**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | restore the inline curl | RED (SSLKEYLOGFILE row: variable reaches curl's env) |
| 2 | delete the engine's `source` line | RED (harness extract throws) |
| 3 | drop the `bc_ok_var` pre-guard | RED (bc_curl's own refusal returns 2, the `|| fail visibility "could not reach …"` arm fires: rc 1 and calls 0 still hold, but stderr lacks `unexpected shape` and the gh remedy) |
| 4 | `bc_refuse` without `|| true` | RED (rc 2, remedy line missing) |
| 5 | put the token in `-H` argv | RED (bc_curl's tail check refuses with 64 before any request: the stdin row sees 0 calls) |

**Harness rows.** Must-PASS: a GitHub-format token with `.`, `-`, `~`, `+`, `/`, `=` is sent. Harness
RED: a fake curl that drops stdin makes the stdin row fail.
**Anchor.** The library is reviewed by its own suite (`scripts/lib/bearer-curl.test.sh`); the census
floor drop is in the same diff as the routing, so a reviewer sees both.

## Observability

```yaml
liveness_signal:
  what: the rehearse job's engine completion line IRON_PROXY_MIRROR_DONE mode=rehearse targets=2 (the job requires it)
  cadence: every PR touching the engine, the pins, the guard test or scripts/lib/bearer-curl.sh
  alert_target: the PR's check run (advisory, CTO ruling R-T11)
  configured_in: .github/workflows/iron-proxy-image-mirror.yml
error_reporting:
  destination: GitHub Actions log annotations (::error::IRON_PROXY_MIRROR_FAIL stage=<stage>) plus the library marker SOLEUR_CREDENTIAL_REFUSED script=iron-proxy-image-mirror reason=<r>
  fail_loud: true
failure_modes:
  - mode: library not loaded (missing or broken checkout)
    detection: IRON_PROXY_MIRROR_FAIL stage=setup on the job log
    alert_route: failed check run on the PR or dispatch
  - mode: token shape refused
    detection: SOLEUR_CREDENTIAL_REFUSED script=iron-proxy-image-mirror plus IRON_PROXY_MIRROR_FAIL stage=visibility
    alert_route: failed check run
  - mode: packages API unreachable or non-200
    detection: IRON_PROXY_MIRROR_FAIL stage=visibility with the HTTP code
    alert_route: failed check run
logs:
  where: GitHub Actions run logs for iron-proxy-image-mirror.yml (and the tee'd engine.log step output)
  retention: GitHub default (90 days)
discoverability_test:
  command: grep -c "bc_curl iron-proxy-image-mirror" scripts/iron-proxy-image-mirror.sh
  expected_output: "1"
```

## Acceptance Criteria

- [ ] AC1 `scripts/iron-proxy-image-mirror.sh` sources `scripts/lib/bearer-curl.sh` exactly once, right
  after `ROOT=`, and contains no `--config -` and no `case "$GITHUB_TOKEN"`
  (`grep -c -- '--config -' scripts/iron-proxy-image-mirror.sh` → 0).
- [ ] AC2 `ghcr_visibility` calls `bc_ok_var GITHUB_TOKEN` then `bc_curl iron-proxy-image-mirror
  'Authorization:Bearer :GITHUB_TOKEN' -- …`; the pin test's refusal rows assert the marker reason per
  token, the trailing-newline row passes, the byte sweep is unchanged and green.
- [ ] AC3 The workflow's `pull_request.paths` and the pin test's pinned list both end with
  `scripts/lib/bearer-curl.sh`; the library is deliberately not a local selection edge (CTO R2); CI's
  test-webplat leg covers library-only diffs.
- [ ] AC4 Guard 2b is an allowlist; every Guard 1 and Guard 2 matrix row runs as an executed mutant and
  goes RED; must-PASS rows pass.
- [ ] AC5 `gh_glob` raises on `?`, `+`, `[`, `]`; a leading `**/` matches zero directories;
  `glob_selftest` and the synthetic `callers_paths` row pass; `MIN_ASSERTIONS` equals the new count.
- [ ] AC6 The stale-ghs per-arm liveness row no longer floors `f`; the arm f window is depth-tracked; the
  end-to-end fixture asserts the nested-case row and `n_f=7`; the Guard 3 header lists residuals 2-4.
- [ ] AC7 No new file outside `knowledge-base/` matches `iron[^a-z0-9]{0,3}proxy`
  (`git diff --name-only origin/main... | xargs git grep -lIiE 'iron[^a-z0-9]{0,3}proxy' --` lists only
  files already on the A-5 allowlist).
- [ ] AC8 CI green except the known flakes #13305, #13380, #13461; the rehearse job of
  `iron-proxy-image-mirror.yml` is green on the PR head (live visibility read through `bc_curl`).
- [ ] AC9 PR body: `Closes #13327`, names the ADR-280 inline-wrapper clause, and states that no
  mirror/verify dispatch was run (production writes need the operator's go-ahead).

## Test Scenarios

Covered by the Guard Contract matrices (executed as mutants inside the suites) and by CI: the pin test
(vitest, repo-wide bundle), the zot guard suite (deploy-script-tests runner), the trace-credential lint
suite, guard-vacuity-floor, and the rehearse job. Local runs are optional (rely on CI per the brief);
a cheap local check is `bash scripts/lint-shell-trace-credential-refusal.test.sh` and
`npx vitest run test/infra/iron-proxy-image-pin.test.ts` from `apps/web-platform`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (CI guard tests and a CI-only
engine). Engineering forks were ruled by the CTO agent (decision-challenges.md F1-F9); no legal question
arises (no change to what is pushed, where, or its visibility), so no CLO ruling is needed.

## Sharp Edges

- Gate A-5: any edit that spells the image name in a file outside `knowledge-base/` and off the pin
  test's allowlist reds Guard 3 of the pin test. Write "image-mirror engine" or `<image>`.
- `bc_refuse` returns 2; under `set -e` inside `{ …; }` it aborts before `fail` unless written
  `bc_refuse … || true`.
- bc_ok trims trailing whitespace and sends; `ghcr_login` still pipes the untrimmed token to crane. The
  Actions token has no trailing whitespace; a local operator token with a trailing newline would be
  sent trimmed to the API and untrimmed to crane. Accepted, noted in the engine comment.
- `fail` must be defined before the `source` line if the line uses it.
- The census fixture's expected head line and stale rows are exact; update both together.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails deepen-plan Phase
  4.6 (filled above).
- The plan-sharp-edges catalogue (`plugins/soleur/skills/plan/references/plan-sharp-edges.md`, ~58k
  tokens) was not read in this run for token budget; deepen-plan and review cover the same ground.
