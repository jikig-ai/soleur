---
title: Fix review-trailer completion-floor range check and overlap-preflight generic subject filter
branch: feat-one-shot-13202-13139-review-trailer-gates
pr: 13820
date: 2026-12-09
issues:
  closes: [13202, 13139]
  refs: [12533]
---

# Plan: Review-Trailer Completion-Floor Range Check & Overlap-Preflight Generic Subject Filter

## Context

Two tightly related machinery bugs around `emit-review-trailer.sh` (ADR-267) repeatedly cause false gate failures across active PRs:

1. **Issue #13202** (`completion-floor: review check reads trailers from the last commit only`, `Ref #12533`):
   - Measured across PRs #13186, #13252, #13441, #13543, and #13690.
   - Under ADR-267, `soleur:review` emits a full-panel attestation commit (`Reviewed-By-Soleur:` + `Reviewed-Coverage:`) and, after targeted fixes, emits a fix-round attestation commit (`Reviewed-Fix-Round:` + `Reviewed-Fix-Range:`, deliberately omitting `Reviewed-Coverage:` to prevent branch-coverage overclaims).
   - Because `plugins/soleur/scripts/completion-floor.sh` (`check_review`) reads only `git log -1 --format='%B'` with `grep -qi`, every branch ending in a fix-round commit (or any subsequent compound/archive commit) falsely fails `completion-floor.sh --phase review` with `SOLEUR_FLOOR_GATE phase=review status=fail missing=attestation-trailers`. On PR #13252, this false red even induced a hand-crafted trailer overclaim.
2. **Issue #13139** (`fix(ship): overlap preflight calls two unrelated PRs duplicates when both ran a review fix round`):
   - Measured across PRs #13136 (vs #13006), #13216 (vs #12966/#13006), #13211, #13252 (vs #13154), and #13154 (vs #13153).
   - `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` (`def generic:` at `# mut:generic`) does not filter out machine-written review trailer subjects emitted by `plugins/soleur/skills/review/scripts/emit-review-trailer.sh` — notably `review-fix-round: targeted fix-commit round` (43 chars) and fixed default main-panel subjects (`review: review complete` at 23 chars, `review: <N> finding(s) triaged` at 28+ chars, and `review: no findings` at 19 chars).
   - Consequently, any two unrelated open team PRs that share even one file (e.g., `scripts/test-all.sh` or an ADR) and each ran a review fix round collide with exit 12 (duplicate, hold back), burning CTO spawn budget or stranding PRs in draft.

## Scope

- **PR Footer:** `Closes #13202`, `Closes #13139`, `Ref #12533`.
- **CRITICAL CONSTRAINT:** **NEVER** write `Closes #12533` or `Fixes #12533`. Tracker `#12533` editing/closing is founder-only per standing delegation §9.
- **Files to modify during implementation:**
  1. `plugins/soleur/scripts/completion-floor.sh` — scope `check_review` `attestation-trailers` to parsed `Reviewed-Coverage` git trailers over `${BASE_REF}..HEAD` (fail-closed on missing/unresolvable base or git error), and update zero-remote base handling / comments per CTO ruling T2.
  2. `plugins/soleur/lib/completion-floors.ts` — update `FLOORS.review` `attestation-trailers` description and remediation to match branch-range parsed `Reviewed-Coverage` trailer verification (keep `id: "attestation-trailers"` unchanged).
  3. `plugins/soleur/scripts/completion-floor.test.sh` — add RED→GREEN unit, edge-case, negative-control, and mutation-check tests for `attestation-trailers`; ratchet `MIN_ASSERTIONS`.
  4. `plugins/soleur/test/ship-local-merge-no-remote.test.sh` — *(conditional on CTO ruling T2 Option A)* update the single `review floor reads no base` assertion to test `--phase postmerge` as base-independent and assert `--phase review` exits 2 with `missing=base-unresolved` on an undecidable zero-remote base; ratchet `print_results`.
  5. `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` — update `def generic:` (`# mut:generic`) and header comment to ignore `^review-fix-round:` and exact default `emit-review-trailer.sh` subjects while preserving real `review: <specific fix>` commits.
  6. `plugins/soleur/skills/ship/references/pr-overlap.md` — update `## What counts as an overlap` item 2 prose to document the ignored machine-written review trailer subjects.
  7. `plugins/soleur/test/pr-overlap-preflight.test.sh` — add fixture repo(s), positive rows (fix-round + default main-panel review subjects ignored), negative-control rows (real shared title AND real shared `review: <fix summary> (P<N>)` title still exit 12), and Arm 4 `# mut:generic` mutation rows (`M12g`–`M12i`); ratchet `print_results`.
- **Explicit Non-Goals:**
  - Adding `--supersede <sha> --reason` to `emit-review-trailer.sh` (mentioned as a separate follow-up in the 2026-12-01 CTO note on #13202).
  - Enforcing `Reviewed-Coverage` value strength (`full` vs `degraded` vs `unknown`) in `completion-floor.sh` — coverage strength remains the `/ship` merge gate's responsibility; `completion-floor.sh` verifies presence of a parsed trailer in the branch range.
  - Broadening `pr-overlap-preflight.sh` `def generic:` to blanket-ignore `^review:` commits (explicitly disqualified because `review: <summary> (P<N>)` is this repo's real fix-commit subject format).

## Root-Cause Analysis

### Issue #13202 — `completion-floor.sh` `check_review`

- **Content anchor (`plugins/soleur/scripts/completion-floor.sh`, inside `check_review()`, comment `# attestation-trailers`):**
  ```bash
  # attestation-trailers
  last_commit_msg="$(git log -1 --format='%B')"
  if ! grep -qi 'Provenance:\|Reviewed-Coverage:\|Attestation:' <<< "$last_commit_msg" ; then
    add_missing "attestation-trailers"
  fi
  ```
- **Content anchor (`plugins/soleur/lib/completion-floors.ts`, inside `FLOORS.review`, entry `id: "attestation-trailers"`):**
  - `description: "Latest commit carries attestation trailers."`
  - `remediation: "Add attestation trailers to the commit message."`
- **Content anchor (`plugins/soleur/scripts/completion-floor.sh`, zero-remote block `if remotes="$(git remote 2>/dev/null)" && [[ -z "$remotes" ]]; then`):**
  - Resolves `BASE_REF="refs/heads/${detect_line#SHIP_REMOTE=none base=}"` (or sets `base_missing="base-unresolved"` / `"detect-failed"`).
  - Currently gates only `plan | work | qa | ship` on `base_missing`, with comment noting `review and postmerge read no base and are not blocked by it` (pinned by `plugins/soleur/test/ship-local-merge-no-remote.test.sh` at `"review floor reads no base: an undecidable base does not block it"`).
- **Two distinct defects in the current check:**
  1. **Single-commit window (`git log -1`):** Only inspects `HEAD`. Under ADR-267 (`plugins/soleur/skills/review/scripts/emit-review-trailer.sh`, branch `if [[ "$FIX_ROUND" -eq 1 ]]; then`), a fix-round commit carries `Reviewed-Fix-Round:` and `Reviewed-Fix-Range:` and intentionally omits `Reviewed-Coverage:`. Any commit after the main-panel trailer commit (fix-round trailer, compound learning, KB archive) causes a false negative.
  2. **Unparsed body substring match (`grep -qi` on `%B`):** Matches arbitrary prose lines in the commit body rather than git-parsed trailers from the final trailer paragraph (`git log --format='%(trailers:key=Reviewed-Coverage,valueonly)'`). Verified directly with `git interpret-trailers --parse`: a body line followed by prose or a final paragraph containing a non-trailer line (`Refs #13202.`) yields empty trailer output, whereas `grep -qi` falsely passes both. Additionally, repo-wide grep across `plugins/soleur/` confirms zero scripts write `Provenance:` or `Attestation:` git commit trailers; only `emit-review-trailer.sh` emits review attestation trailers (`Reviewed-By-Soleur:`, `Reviewed-Coverage:`, `Reviewed-Commit:`, optional `Reviewed-Risk-Tier:`).

### Issue #13139 — `pr-overlap-preflight.sh` `def generic:`

- **Content anchor (`plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh`, inside `JQ_DEFS`, marker `# mut:generic`):**
  ```jq
  def norm: clean | sub("\\s*\\(#[0-9]+\\)\\s*$";"") | ascii_downcase | gsub("\\s+";" ") | sub("^ +";"") | sub(" +$";""); # mut:norm
  def short: length < 20; # mut:short
  def generic: test("^(chore: initialize|wip(:| |$)|fixup!|squash!|merge )") or . == "chore: record plan-phase session state" or short; # mut:generic
  ```
- **Content anchor (`plugins/soleur/skills/review/scripts/emit-review-trailer.sh`, default `SUMMARY` derivation `if [[ -z "$SUMMARY" ]]; then` and commit formatting `if [[ "$FIX_ROUND" -eq 1 ]]; then`):**
  - Fix-round commit subject: `"review-fix-round: ${SUMMARY}"`, default `"review-fix-round: targeted fix-commit round"` (normalized length: **43 chars**). Exclusively written by `emit-review-trailer.sh --fix-round`; never used for human/agent fix commits.
  - Main-panel commit subject: `"review: ${SUMMARY}"`, with three fixed defaults:
    - `"review: no findings"` (normalized length: **19 chars** — currently masked by `short` (`length < 20`), but should be explicitly covered in `generic` for parity with `emit-review-trailer.sh`).
    - `"review: review complete"` (normalized length: **23 chars** — NOT masked by `short`, collides as exit 12).
    - `"review: <N> finding(s) triaged"` (normalized length: **28+ chars** — NOT masked by `short`, collides as exit 12).
- **Critical constraint (`emit-review-trailer.sh`, idempotence comment above `if [[ "$FIX_ROUND" -eq 1 ]]; then`):**
  - `review: <summary> (P<N>)` is this repo's prescribed real fix-commit subject format. Therefore `^review:` MUST NOT be blanket-filtered; only `^review-fix-round:` (prefix) and the exact anchored default main-panel subjects (`^review: (no findings|review complete|[0-9]+ finding\\(s\\) triaged)$`) may be classified as `generic`.
- **Consumer call sites in `pr-overlap-preflight.sh`:**
  - `SUBJ_OURS_JSON` (own commit subjects via `git log --no-merges --format=%s origin/main..HEAD`, piped through `norm` then `generic | not`).
  - `TITLE_HITS` (other PR titles, piped through `norm` then `generic | not`).
  - Per-sharing-PR commit history (`pulls/$n/commits?per_page=100`, piped through `norm` then `generic | not`).
  - All three call sites share `JQ_DEFS` and run `norm` BEFORE `generic`, so lowercase matching and stripped trailing `(#N)` are guaranteed before `generic` evaluates.

## Pending Technical Rulings (CTO Batch)

Three non-trivial technical forks are recorded as `pending - assumed` in `knowledge-base/project/specs/feat-one-shot-13202-13139-review-trailer-gates/decision-challenges.md` for one batched `soleur:engineering:cto` ruling before `work` begins:

- **T1 (`completion-floor.sh` trailer key & parser):** Assumed Option A — parse `Reviewed-Coverage` only via `git log` `%(trailers:key=Reviewed-Coverage,valueonly)` (matching the 2026-12-01 CTO comment on #13202), rejecting body prose and unparseable trailer blocks and removing unused `Provenance:`/`Attestation:` substrings.
- **T2 (`completion-floor.sh` base resolution & zero-remote `base-unresolved` on `--phase review`):** Assumed Option A — include `review` in the `NO_REMOTE` `base_missing` fail-closed `exit 2` block (`plan | work | review | qa | ship`), update `ship-local-merge-no-remote.test.sh` to assert `postmerge` ignores `base-unresolved` while `review` exits 2 `missing=base-unresolved`, use `--first-parent` on `${BASE_REF}..HEAD`, and keep the existing CLI flags (no new `--base` flag).
- **T3 (`pr-overlap-preflight.sh` `def generic:` scope):** Assumed Option A — filter `^review-fix-round:` (prefix) plus exact anchored default `emit-review-trailer.sh` main-panel subjects `^review: (no findings|review complete|[0-9]+ finding\\(s\\) triaged)$`, keeping all custom `review: <fix summary>` subjects specific (exit 12).

## Exact Design & Edge Cases

### Fix 1 — `completion-floor.sh` & `completion-floors.ts` (#13202)

1. **Zero-remote base resolution (`completion-floor.sh`, `NO_REMOTE` block):**
   - Update comment above `NO_REMOTE=0`: `plan, work, review, qa, ship` read `BASE_REF`; only `postmerge` reads no base.
   - *(Under T2 Option A)* Add `review` to `case "$PHASE" in plan | work | review | qa | ship)` so an undecidable zero-remote base fails closed immediately with `SOLEUR_FLOOR_GATE phase=review status=fail missing=${base_missing}` (exit 2). *(If CTO rules T2 Option B, leave `case "$PHASE"` unchanged and rely on the `check_review` fail-closed guard below, which marks `missing=attestation-trailers`.)*
2. **`check_review()` `attestation-trailers` check (`completion-floor.sh`):**
   ```bash
   # attestation-trailers — parsed Reviewed-Coverage trailer in branch range (#13202)
   if [[ -n "${base_missing:-}" ]] || ! git rev-parse --verify --quiet "${BASE_REF}^{commit}" >/dev/null 2>&1; then
     add_missing "attestation-trailers"
   else
     trailers_out="$(git log --first-parent "${BASE_REF}..HEAD" --format='%(trailers:key=Reviewed-Coverage,valueonly)' 2>/dev/null)"
     trailers_rc=$?
     if [[ "$trailers_rc" -ne 0 ]] || ! grep -q '[^[:space:]]' <<< "$trailers_out"; then
       add_missing "attestation-trailers"
     fi
   fi
   ```
   *(Note: if CTO rules against `--first-parent` in T2, omit `--first-parent`; `BASE_REF..HEAD` semantics for linear and `merge origin/main` histories are identical, while `--first-parent` additionally prevents a merged side branch from smuggling a foreign trailer.)*
3. **Edge-case matrix for Fix 1:**
   - **Normal review + fix round:** `origin/main` → `feat` → `review: 2 finding(s) triaged` (`Reviewed-Coverage: full 10/10 agents`) → `review: fix thing (P2)` → `review-fix-round: targeted fix-commit round` (`Reviewed-Fix-Round: full 4/4 agents`, no `Reviewed-Coverage:`) → **PASS**.
   - **Post-review commit (compound / archive):** `Reviewed-Coverage:` commit followed by `chore(kb): archive ...` → **PASS**.
   - **Fix-round commit ONLY (no branch-level `Reviewed-Coverage:`):** `origin/main` → `feat` → `review-fix-round:` (`Reviewed-Fix-Round:` only) → **FAIL** (`missing=attestation-trailers`).
   - **Body prose false positive:** Commit body contains `Reviewed-Coverage: full 10/10 agents` followed by a trailing prose paragraph (not in final trailer block) → **FAIL**.
   - **Broken trailer paragraph:** Final paragraph contains `Reviewed-Coverage: full 10/10 agents` followed by `Refs #13202.` → **FAIL**.
   - **Empty trailer value:** Final paragraph contains `Reviewed-Coverage:` with blank/whitespace value → **FAIL**.
   - **Trailer only on `origin/main` (not on feature branch):** `origin/main` carries `Reviewed-Coverage: full 10/10 agents` from a prior PR; feature branch has only `feat: new work` → **FAIL** (never inherits from base).
   - **Empty range (`HEAD == BASE_REF`, 0 commits on branch):** `BASE_REF..HEAD` is empty → **FAIL**.
   - **Detached HEAD on attested branch commit:** `git checkout --detach HEAD` with `origin/main` ancestor and `Reviewed-Coverage:` in `origin/main..HEAD` → **PASS**.
   - **Missing/unresolvable `origin/main` (e.g., shallow clone or non-origin remote without `origin/main`):** `git rev-parse --verify --quiet "${BASE_REF}^{commit}"` fails → fail closed (`missing=attestation-trailers`, never falls back to unbounded `git log HEAD`).
   - **Zero-remote repo with resolved local default branch (`main`):** `BASE_REF="refs/heads/main"`, feature branch ahead of `main` with `Reviewed-Coverage:` + trailing `review-fix-round:` → **PASS**.
   - **Zero-remote repo with ambiguous default (`main` AND `master`):** *(T2 Option A)* exits 2 with `missing=base-unresolved`.
   - **Existing `no-open-code-review-issues` fixture (`$T/repo` in `completion-floor.test.sh`):** Has zero remotes and a single commit on the default branch (`HEAD == refs/heads/main`). Its `assert_review` helper tests `[[ "$out" == *"no-open-code-review-issues"* ]]` only, so those 13 assertions remain completely unaffected.
4. **TypeScript SSoT parity (`plugins/soleur/lib/completion-floors.ts`, `FLOORS.review` `attestation-trailers`):**
   - `description`: `"Branch range since base carries a parsed Reviewed-Coverage attestation trailer."`
   - `remediation`: `"Run emit-review-trailer.sh on the feature branch so a commit in the branch range carries a parsed Reviewed-Coverage trailer."`
   - `id` stays `"attestation-trailers"`.

### Fix 2 — `pr-overlap-preflight.sh` & `pr-overlap.md` (#13139)

1. **`def generic:` update (`plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh`, `# mut:generic`):**
   ```jq
   def generic: test("^(chore: initialize|wip(:| |$)|fixup!|squash!|merge |review-fix-round:)") or test("^review: (no findings|review complete|[0-9]+ finding\\(s\\) triaged)$") or . == "chore: record plan-phase session state" or short; # mut:generic
   ```
   - Verified with `jq -n` on 10 positive and negative subjects:
     - `generic: true`: `review-fix-round: targeted fix-commit round` (43), `review-fix-round: CI-red reduced fix round (#13820)` (42), `review: no findings` (19), `review: review complete` (23), `review: 3 finding(s) triaged` (28), `review: 12 finding(s) triaged (#999)` (29).
     - `generic: false` (still triggers exit 12 on collision): `review: harden overlap preflight subject filter (P2)` (52), `review: review complete with extra fixes (P2)` (45), `review: 3 finding(s) triaged in auth module (P1)` (48), `feat: add widget cache` (22).
   - Remains on a single line carrying `# mut:generic` exactly once (required by `pr-overlap-preflight.test.sh` Arm 2 static check).
   - Portable bash 3.2 / mawk / jq (zero new bash constructs, zero new `gh`/`git` calls).
2. **Header comment (`pr-overlap-preflight.sh`) and reference doc (`plugins/soleur/skills/ship/references/pr-overlap.md`):**
   - Document `review-fix-round: ...` and the fixed default review trailer subjects (`review: no findings`, `review: review complete`, `review: <N> finding(s) triaged`) alongside the existing generic titles list.
   - Verify no pinned static assertions in `pr-overlap-preflight.test.sh` Arm 2 are disturbed (Arm 2 does not pin `## What counts as an overlap` item 2).
3. **Mutation-testing nuance for `"review: no findings"`:**
   - `"review: no findings"` has normalized length 19 (`< 20`), so `or short` ALSO classifies it as generic. Do NOT create a standalone mutation row that drops only `no findings` while leaving `or short` intact (that mutant would survive).
   - Instead, kill each length-≥-20 clause independently in Arm 4:
     - `M12g`: drop `review-fix-round:` from `# mut:generic` → `review_trailer_generic` row MUST go red.
     - `M12h`: drop `review complete` from `# mut:generic` → `review_trailer_generic` row MUST go red.
     - `M12i`: drop `[0-9]+ finding\\(s\\) triaged` from `# mut:generic` → `review_trailer_generic` row MUST go red.
     - Negative controls in `review_trailer_generic` (shared real title AND shared real `review: <specific fix summary> (P2)` title) remain exit 12; a mutant that replaces the anchored `^review: (...)` clause with blanket `^review:` (`M12j`) MUST turn the negative-control row red!
4. **Fixture-scan baseline safety:**
   - `plugins/soleur/test/fixture-relative-assert.baseline.txt` pins counts for `pr-overlap-preflight.sh` (4) and `pr-overlap-preflight.test.sh` (2).
   - Do not add any unanchored relative paths or `cp`/`mv` inside redirected `sed` strings in either file; use `mk_subject_repo` / `mk_list` / `jq` helpers already established in `pr-overlap-preflight.test.sh`.

## Strict TDD Implementation Steps (RED → GREEN)

1. **Step 1 — RED tests for #13202 (`completion-floor.test.sh` + optional `ship-local-merge-no-remote.test.sh`):**
   - Add a dedicated fixture setup in `plugins/soleur/scripts/completion-floor.test.sh` with a remote `origin` + `refs/remotes/origin/main` and helper `assert_attestation` (with helper self-test verifying it can both pass and fail).
   - Add RED test cases covering:
     1. Main-panel `Reviewed-Coverage: full 10/10 agents` followed by `review-fix-round:` commit (`Reviewed-Fix-Round:` only) → expects `pass` (FAILS before fix — proves #13202).
     2. Main-panel `Reviewed-Coverage:` followed by post-review `chore(kb): archive` commit → expects `pass` (FAILS before fix).
     3. Detached HEAD on attested branch after fix-round commit → expects `pass` (FAILS before fix).
     4. Zero-remote repo with resolved `main` + feature branch carrying `Reviewed-Coverage:` followed by `review-fix-round:` → expects `pass` (FAILS before fix).
     5. Negative control: fix-round commit ONLY (`Reviewed-Fix-Round:`, no `Reviewed-Coverage:` in range) → expects `missing=attestation-trailers`.
     6. Negative control: body prose `Reviewed-Coverage: full` followed by trailing prose paragraph → expects `missing=attestation-trailers` (FAILS before fix because old `grep -qi` passes prose!).
     7. Negative control: broken trailer paragraph (`Reviewed-Coverage: full` + `Refs #13202.`) → expects `missing=attestation-trailers` (FAILS before fix!).
     8. Negative control: empty `Reviewed-Coverage:` value → expects `missing=attestation-trailers` (FAILS before fix!).
     9. Negative control: `Reviewed-Coverage:` only on `origin/main`, absent on feature branch → expects `missing=attestation-trailers`.
     10. Negative control: empty range (`HEAD == origin/main`) → expects `missing=attestation-trailers`.
     11. Negative control: missing `origin/main` ref (unresolvable base in remote repo) → expects `missing=attestation-trailers` (fail-closed, never falls back to `HEAD`).
     12. Mutation check on a `$T/mut` copy of `completion-floor.sh` (using the remote fixture repo so `NO_REMOTE=0`, per the 2026-11-30 learning): mutating `BASE_REF..HEAD` back to `-1` MUST red the fix-round row, and mutating `%(trailers:...)` back to `%B` + `grep -qi` MUST red the prose row.
   - Run `bash plugins/soleur/scripts/completion-floor.test.sh` and confirm expected RED failures.
2. **Step 2 — GREEN implementation for #13202 (`completion-floor.sh`, `completion-floors.ts`, conditional `ship-local-merge-no-remote.test.sh`):**
   - Implement `check_review()` parsed trailer range scan in `plugins/soleur/scripts/completion-floor.sh` and update `NO_REMOTE` `PHASE` handling per CTO ruling T2.
   - Update `FLOORS.review` `attestation-trailers` description & remediation in `plugins/soleur/lib/completion-floors.ts`.
   - *(If T2 Option A)* Update `plugins/soleur/test/ship-local-merge-no-remote.test.sh` (test `--phase postmerge` ignores `base-unresolved`, and `--phase review` exits 2 `missing=base-unresolved`) and ratchet its `print_results` floor.
   - Ratchet `MIN_ASSERTIONS` in `plugins/soleur/scripts/completion-floor.test.sh` to the exact measured green count.
   - Run `bash plugins/soleur/scripts/completion-floor.test.sh` and `bash plugins/soleur/test/ship-local-merge-no-remote.test.sh` — both MUST pass with 0 failures.
3. **Step 3 — RED tests for #13139 (`pr-overlap-preflight.test.sh`):**
   - Add a fixture repo (`REPO_REV`) in `plugins/soleur/test/pr-overlap-preflight.test.sh` with a branch editing `a.sh` plus commits carrying:
     - `review-fix-round: targeted fix-commit round`
     - `review-fix-round: CI-red reduced fix round`
     - `review: no findings`
     - `review: review complete`
     - `review: 3 finding(s) triaged`
   - Add `row_review_trailer_generic` (and register `review_trailer_generic` in `ALL_ROWS`):
     - Other open team PR shares `a.sh` (different edit) and has commit history containing `review-fix-round: targeted fix-commit round` → expects exit **13** (shared file only, NO `"same title"`, FAILS with exit 12 before fix!).
     - Other open team PR shares `a.sh` (different edit) and has commit history containing `review-fix-round: CI-red reduced fix round` → expects exit **13** (FAILS with exit 12 before fix!).
     - Other open team PR shares `a.sh` (different edit) and has commit history containing `review: review complete` → expects exit **13** (FAILS with exit 12 before fix!).
     - Other open team PR shares `a.sh` (different edit) and has commit history containing `review: 3 finding(s) triaged` → expects exit **13** (FAILS with exit 12 before fix!).
     - Other open team PR shares `a.sh` (different edit) and has commit history containing `review: no findings` → expects exit **13** (defensive parity check).
     - **Negative control 1 (real shared non-review title):** Other open team PR shares `a.sh` (different edit) and carries a real shared commit title (`feat: tighten review gate logic`, >= 20 chars) alongside `review-fix-round: targeted fix-commit round` → expects exit **12** with `"same title as one of yours"`.
     - **Negative control 2 (real shared `review: <fix summary>` title):** Other open team PR shares `a.sh` (different edit) and carries a real shared review fix commit title (`review: harden overlap preflight subject filter (P2)`) → expects exit **12** with `"same title as one of yours"`.
     - **Negative control 3 (extended prefix near-miss):** Other open team PR shares `a.sh` (different edit) and carries `review: review complete with extra fixes (P2)` → expects exit **12** (proves `$` anchor holds).
   - Add Arm 4 mutation rows (`M12g` drops `review-fix-round:`, `M12h` drops `review complete`, `M12i` drops `[0-9]+ finding\\(s\\) triaged`, `M12j` widens to blanket `^review:` killing negative control 2).
   - Run `bash plugins/soleur/test/pr-overlap-preflight.test.sh` and confirm expected RED failures.
4. **Step 4 — GREEN implementation for #13139 (`pr-overlap-preflight.sh` + `pr-overlap.md`):**
   - Update `def generic:` (`# mut:generic`) and header comment in `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh`.
   - Update `## What counts as an overlap` item 2 in `plugins/soleur/skills/ship/references/pr-overlap.md`.
   - Ratchet `print_results` in `plugins/soleur/test/pr-overlap-preflight.test.sh` to the exact measured green count.
   - Run `bash plugins/soleur/test/pr-overlap-preflight.test.sh` — all 4 arms (instrument, static, rows, mutation) MUST pass with 0 failures.

## Acceptance Criteria

1. `completion-floor.sh --phase review` passes `attestation-trailers` when a parsed `Reviewed-Coverage` git trailer with a non-whitespace value exists on any commit in `${BASE_REF}..HEAD`, even when followed by `review-fix-round:` or later commits, on both attached and detached HEADs and on both remote (`origin/main`) and zero-remote (`refs/heads/<default>`) repositories.
2. `completion-floor.sh --phase review` fails closed (`missing=attestation-trailers`) when:
   - only `Reviewed-Fix-Round:` exists in `${BASE_REF}..HEAD` (no `Reviewed-Coverage:`),
   - `Reviewed-Coverage:` appears only in commit body prose or inside a malformed/broken final paragraph,
   - `Reviewed-Coverage:` has an empty/whitespace value,
   - `Reviewed-Coverage:` exists only on `BASE_REF` (`origin/main`) and not in `${BASE_REF}..HEAD`,
   - `${BASE_REF}..HEAD` is empty (`HEAD == BASE_REF`), or
   - `${BASE_REF}` cannot be resolved to a commit (and on zero-remote ambiguous base, fails closed per CTO ruling T2).
3. `plugins/soleur/lib/completion-floors.ts` `FLOORS.review` `attestation-trailers` description and remediation match the branch-range parsed `Reviewed-Coverage` behavior while keeping `id: "attestation-trailers"` unchanged.
4. `pr-overlap-preflight.sh --mode merge` exits 13 (shared file only, not duplicate) when two unrelated open team PRs share a file with different edits and share only machine-written review trailer subjects (`review-fix-round: ...`, `review: no findings`, `review: review complete`, `review: <N> finding(s) triaged`).
5. `pr-overlap-preflight.sh --mode merge` still exits 12 (duplicate) when two open team PRs share a real commit title — including a real review fix commit title (`review: <specific fix summary> (P<N>)`) or an extended near-miss (`review: review complete with extra fixes (P2)`).
6. All Arm 1–4 assertions (including new `# mut:generic` mutations `M12g`–`M12j`) in `pr-overlap-preflight.test.sh`, all assertions (including mutation checks) in `completion-floor.test.sh`, `ship-local-merge-no-remote.test.sh`, `shellcheck-polite.sh`, `fixture-scan.py`, and `technical-ruling-gate.sh` pass cleanly with ratcheted assertion floors.

## Test Scenarios

| Scenario | Suite | Expected Result |
|---|---|---|
| Branch has `Reviewed-Coverage: full` at `HEAD~1` and `review-fix-round:` (`Reviewed-Fix-Round:`) at `HEAD` | `completion-floor.test.sh` | `attestation-trailers` passes |
| Branch has `Reviewed-Coverage: full` followed by `chore(kb): archive` commit | `completion-floor.test.sh` | `attestation-trailers` passes |
| Detached HEAD at fix-round commit with `Reviewed-Coverage:` at `HEAD~1` | `completion-floor.test.sh` | `attestation-trailers` passes |
| Zero-remote repo (`main` default) with `Reviewed-Coverage:` + `review-fix-round:` on feature branch | `completion-floor.test.sh` | `attestation-trailers` passes |
| Branch has only `Reviewed-Fix-Round:` (no `Reviewed-Coverage:`) | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| Commit has `Reviewed-Coverage: full` in body prose (followed by non-trailer paragraph) | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| Commit has broken final paragraph (`Reviewed-Coverage: full` + `Refs #13202.`) | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| Commit has empty `Reviewed-Coverage:` trailer value | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| `Reviewed-Coverage:` exists only on `origin/main`, not on feature branch | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| Empty branch range (`HEAD == origin/main`) | `completion-floor.test.sh` | fails with `missing=attestation-trailers` |
| Remote repo missing `origin/main` ref | `completion-floor.test.sh` | fails closed (`missing=attestation-trailers`) |
| Zero-remote ambiguous base (`main` + `master`) on `--phase review` vs `--phase postmerge` | `ship-local-merge-no-remote.test.sh` | per CTO ruling T2 (`review` exit 2 `missing=base-unresolved`, `postmerge` unaffected) |
| Two team PRs share `a.sh` (different edits) + `review-fix-round: targeted fix-commit round` | `pr-overlap-preflight.test.sh` | exit 13 (no `"same title"`) |
| Two team PRs share `a.sh` (different edits) + custom `review-fix-round: CI-red reduced fix round` | `pr-overlap-preflight.test.sh` | exit 13 (no `"same title"`) |
| Two team PRs share `a.sh` (different edits) + `review: review complete` / `review: 3 finding(s) triaged` / `review: no findings` | `pr-overlap-preflight.test.sh` | exit 13 (no `"same title"`) |
| Two team PRs share `a.sh` (different edits) + real shared title (`feat: ...`) | `pr-overlap-preflight.test.sh` | exit 12 (`"same title as one of yours"`) |
| Two team PRs share `a.sh` (different edits) + real shared `review: harden overlap preflight subject filter (P2)` | `pr-overlap-preflight.test.sh` | exit 12 (`"same title as one of yours"`) |
| Two team PRs share `a.sh` (different edits) + near-miss `review: review complete with extra fixes (P2)` | `pr-overlap-preflight.test.sh` | exit 12 (`"same title as one of yours"`) |
| Mutants `M12g`–`M12j` on `# mut:generic` and range/parser mutants on `completion-floor.sh` | both suites | every mutant killed (rows go red) |

## Mutation-Testing & Verification Plan

Run all checks inside the worktree before marking work complete:

1. **Direct suites:**
   - `bash plugins/soleur/scripts/completion-floor.test.sh`
   - `bash plugins/soleur/test/pr-overlap-preflight.test.sh`
   - `bash plugins/soleur/test/ship-local-merge-no-remote.test.sh`
2. **Shellcheck & portability guards:**
   - `bash plugins/soleur/scripts/lib/shellcheck-polite.sh -S warning plugins/soleur/scripts/completion-floor.sh plugins/soleur/scripts/completion-floor.test.sh plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh plugins/soleur/test/pr-overlap-preflight.test.sh`
   - `bash plugins/soleur/test/shellcheck-polite.test.sh`
3. **Repo-wide static / baseline / path-reader guards:**
   - `bash plugins/soleur/test/changed-path-readers.test.sh`
   - `python3 scripts/fixture-scan.py --rule relative` (verify `fixture-relative-assert.baseline.txt` counts for `pr-overlap-preflight.sh` and `pr-overlap-preflight.test.sh` do not regress)
   - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` (must exit 0 `[PASS]` after CTO rulings replace `pending - assumed`)
   - `bash plugins/soleur/scripts/token-sweep-preflight.sh --base origin/main` (run any selected suites)

## Risk & Observability

- **Machine-line contracts preserved:** `SOLEUR_FLOOR_GATE phase=<p> status=pass|fail missing=<list>` (exit 0/1/2) and `SOLEUR_OVERLAP exit=<code> prs=<list> vehicle=<v>` (exit 0/2/10/11/12/13) keep their exact schemas and fail-closed semantics.
- **False-positive / false-negative balance:**
  - `completion-floor.sh` closes a measured 5-PR false negative (#13202) while simultaneously tightening against body-prose and malformed-trailer false positives via git's native trailer parser (`%(trailers:key=Reviewed-Coverage,valueonly)`).
  - `pr-overlap-preflight.sh` closes a measured 5-PR false duplicate (#13139) while preserving exit-12 duplicate detection on every real `review: <fix summary>` commit via `$`-anchored exact defaults and negative-control + mutation tests.
- **Zero new runtime dependencies:** Both scripts remain pure bash + `git` + `jq` (bash 3.2 / mawk portable in `pr-overlap-preflight.sh`).
