---
title: "test(infra): close the eleven P3 gaps in the Inngest Doppler install pin (from PR #13292 verification)"
type: fix
date: 2026-12-02
slug: test-inngest-doppler-pin-p3-gaps
branch: feat-one-shot-13315-inngest-doppler-pin-p3
issue: 13315
closes: 13315
priority: P3
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# test(infra): close the eleven P3 gaps in the Inngest Doppler install pin

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

PR body: `Closes #13315` (all eleven items land in this PR). `Ref #13292`, `Ref #12742`.

## Enhancement Summary

**Deepened on:** 2026-12-02.
**Sections enhanced:** Observability, Guard Contract, Implementation Phases 1 to 5, Acceptance Criteria, Scope Check, Sharp Edges.
**Inputs:** a scoped advisor consult; a plan-review panel (DHH, Kieran with a full scratch-clone execution of Phases 1 to 3, code
simplicity, CTO for maintenance cost); deepen-plan gates 4.5 to 4.13; live verification of every cited issue, PR, commit and rule ID;
CTO rulings L to S.

### Key Improvements

1. The SURFACE exemption is gone. dd pins the one unit line verbatim, and DD-R2's FAIL line tells an editor what to copy where
   (rulings A and L).
2. DD-R7 is cut to the one signal no other row gives: a re-added exemption reds it (`tee:hit`) (rulings B and L).
3. The per-call bounds are `NG1_BOUND=60` and `DD_BOUND=240`, so two hangs in sequence still red a named row before the 360 s suite kill
   (ruling M).
4. The Guard Contract is 8 runs plus 1 control, each proving a property no other run proves (ruling N).
5. The discoverability probe is the 1-second dd mode, not the suite, so preflight Check 10 can run it (ruling R).

### Review amendments (CTO rulings T to Z, 2026-12-02; they supersede items 1 to 3 and 5 above)

The review panel on PR #13353 found that the single tee sample, the exact UNIT pin and the probe's shell form each left a gap. The shipped
shape differs from the phases below as follows; where a phase, a Guard Contract row, a Sharp Edge or an AC and this list disagree,
this list is what shipped (the Guard Contract's `tee:clear`, copy-into-UNIT, `NG1_BOUND`/`DD_BOUND` text describes the superseded
design; re-run its hang mutation with `DD_TIMEOUT_S=5`).

- **T:** `SAMPLES` holds 17 synthesized lines: one per SURFACE branch, one per alternative fix V added, and `case`, `execstart`,
  `unit-tail`, `unit-hash`, `unit-pin`. Each mode runs them through its own scan (dd: `raw + SAMPLES` through `outside()`, shared
  with DD-R2; ng1: the tail scan). The fact is `surface=hit:17` (a count, so a dropped sample reds) or `surface=miss:<names>`.
  DD-R7 compares `hit:17`; the NIC-G1 tail row compares `head=ok tail=none surface=hit:17`.
- **U:** `UNIT` is replaced by `UNIT_PREFIX = "      ExecStart=/usr/bin/doppler run "`. `outside()` judges blank, comment and
  pinned on the whole line, then scans only the text after the prefix. DD-R1 also pins the prefix's hash (`prefix=6895318e4df9`),
  so lengthening it over a regression reds. DD-R2's label routes three cases (remove the text; update the prefix and its hash;
  write a non-CLI install as a full target path) and forbids any exemption.
- **V:** SURFACE also covers sbin, `/bin`, `//`, `/./`, `--directory`, and `cp`/`mv`/`install` into a bin dir; `-C` is
  case-sensitive, so `sh -c /bin/x` is not a hit. It matches these literal spellings only; the rest are RESIDUALS.
- **W:** the test header states what is actually checked; the unlisted bypass classes and unlisted spellings are named in
  RESIDUALS and tracked in #13408 (`contested-design`).
- **X:** `NG1_TIMEOUT_S=20`, `DD_TIMEOUT_S=240`, `timeout --foreground`, and the exit code is printed in the completion rows.
- **Y:** dd's fixture root is optional (it makes and removes its own), so the probe is one plain command (below).
- **Z:** the AC greps are anchored (below).

### New Considerations Discovered

- Kieran ran every Phase 1 to 3 edit in a scratch clone. RED `got: missing`, GREEN `unconditional=224 floor=224 total=310`, and each
  Guard 1 mutation gave the stated result.
- The unit line has not changed since it was created in 30407a8597 (#10257) (ruling S).
- A bare `--summary` diff also prints `create mode` lines, and a template comment-block pointer would change host unit content (ruling Q).

## Overview

Issue #13315 collects eleven low-severity test and wording gaps left by PR #13292: three in the issue body and eight in issue
comment 7338160175. They sit in the Inngest bootstrap test, its Python helper, the archived plan of PR #13292, and one learning.
The change is test-only and documentation-only. The cloud-init template, Terraform and every host stay untouched.

Two of the gaps let a deliberately adversarial template edit pass the test. Both are reproduced below. The other nine are diagnostics,
wording, file mode and one stale plan pointer. Each of those already fails closed.

**HOLD (carried from the brief).** This work never dispatches `inngest-host-replace` and never runs `op=resume`. Another session owns that
replace. Either act needs the operator's explicit go, and this PR asks for neither.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / comment) | Reality (checked 2026-12-02) | Plan response |
|---|---|---|
| The stale plan is `knowledge-base/project/plans/2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md` | It was archived: `knowledge-base/project/plans/archive/20261201-222917-2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md` (Test Scenarios at its line 455, addendum at 469-483) | Edit the archived file (ruling J) |
| Comment item 1: state the ng1 `sys.exit(0)` exception in the docstring | The two exits are at helper lines 26-31; the docstring claim is at lines 7-8 | Ruling D2: make the exits `return`, so the docstring is true as written (the docstring is still edited, see Phase 2) |
| Comment item 5: stale header "about lines 2556-2566" | The DD contract comment runs from test line 2549 to 2574 | Edit by content anchor (`# CONTRACT. Two layers`), not line number |
| Issue item 1: both SURFACE regexes use the `(?! run )` exemption | Confirmed: helper lines 33-34 (ng1) and 93-94 (dd) | Ruling A (re-ruled after the advisor consult: no exemption, the unit line pinned verbatim in dd) + G: one module-level constant |
| The suite-level kill is 360 s | `SOLEUR_SUITE_TIMEOUT_DEFAULT` in `apps/web-platform/infra/run-registered-suites.sh` (comment near line 709) | 240 s per call fits under it |

## Research Insights

### Premise Validation

- #13315 is OPEN. PR #13292 is MERGED. #10431 and #12440 (the future shared install step) are OPEN, so the fixes land now rather than
  waiting for the DD block rewrite. #12742 is OPEN and is only referenced.
- Collision pre-check (`collision-precheck.sh 13315`): the only open PR naming #13315 is #13353, which is this branch's own draft PR.
  Three foreign `test-all.sh` processes belong to another worktree (`feat-one-shot-13310-kb-semantic-stage2`) and do not touch these files.
- Every cited file exists on this branch (`git ls-files`). The helper is `100755`; its siblings `lib/bastion-lint.py` and
  `lib/docker-run-tuple.py` are `100644`, each with a shebang.
- Baseline, measured on this branch: `bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` prints
  `BOOTSTRAP_SUITE_OK unconditional=223 floor=223 total=309 rendered=ran` in 13 s (terraform 1.17.2 present locally).
  `bash tests/scripts/test-trio-baseline-census.sh` prints `652 passed, 0 failed` in 43 s.
  `python3 plugins/soleur/scripts/lint-ratchet.py ruff --check` prints `OK (0 findings baselined, 76 files scanned)`.
  `bash scripts/guard-vacuity-floor.test.sh` prints `32 passed, 0 failed` in 3.5 min.

### Both adversarial gaps reproduced (scratch copies only, nothing committed)

- **Tee shape (issue item 1).** A rendered runcmd item `curl ... | tee /usr/bin/doppler run >/dev/null` appended after the Doppler item:
  the current helper prints `head=ok tail=none` (passes). With the exemption narrowed it prints `head=ok tail=runcmd39`. The same line
  inserted into the template after the `ln -sf` line: current `outside=none`, narrowed `outside=lines=2382`. The template's only
  `/usr/bin/doppler` text is its write_files unit line `ExecStart=/usr/bin/doppler run --project soleur-inngest ...`
  (`cloud-init-inngest.yml`, the `inngest-config-refresh` unit), a comment, and the pinned `ln -sf` line. With the exemption removed
  outright (plain `/usr/bin/doppler\b`, ruling A as re-ruled), the CTO measured in scratch: dd flags only that unit line, and with the
  unit line added verbatim to dd's `pinned` set dd flags nothing; ng1 is unaffected, because it never scans write_files content and no
  runcmd item after the pinned ones names the path.
- **Decoy suffix (issue item 2).** write_files gains `/usr/local/bin/curl` first and `/etc/ssl/x tail=none` last. The helper prints
  `head=ok tail=wf:/usr/local/bin/curl,wf:/etc/ssl/x tail=none`. The current glob `*' tail=none'` passes it, and its diagnostic
  `${NG1_DD##* tail=}` prints `none`, so the FAIL message would also be wrong. The exact compare `== 'head=ok tail=none'` reds it.

### The census constraint (load-bearing for every edit to the test file)

The test names a deploy-channel credential (the web render's dummy templatefile variable). `tests/scripts/test-trio-baseline-census.sh`
counts any file that both names one and holds a doppler-CLI command shape (the word `doppler`, optional flags, then a subcommand
such as `run`) as an unbaselined read site. Its `_DOP_WORD` pattern is `(?<![A-Za-z0-9_])doppler\b`, case-sensitive, so `/usr/bin/doppler run`
counts and the capitalized word `Doppler` does not. Consequence: every new sample string (tee shape, ExecStart unit line) lives in the
helper, and every new assertion description and comment in the test avoids the lowercase CLI word followed by a subcommand.
`knowledge-base/` Markdown is not scanned (`EXCLUDED_PREFIXES`), so this plan and the learning may quote the shapes.

### Merge-time side effects (no production act by this PR, but the merge fires two workflows)

The diff touches `apps/web-platform/infra/**`, so the merge commit fires `apply-web-platform-infra.yml` (push trigger; concurrency group
`terraform-apply-web-platform-host`, `cancel-in-progress: false`, so it queues behind any in-flight run) and `web-platform-release.yml`
(`apps/web-platform/**`; rebuilds and redeploys with no app change). No `.tf` file and no template changes, so the apply plans nothing new.
PR #13292 merged the same way (apply run 2026-12-02T09:11, success). The merge gate below reads that no run in that concurrency group is
in flight, so the per-merge apply does not queue behind the other session's replace.

Census of every workflow whose `on:` block matches the two changed code files (each `.github/workflows/*.yml` `on:` block, comments
stripped, read 2026-12-02): `apply-web-platform-infra.yml` and `web-platform-release.yml` (above), plus `infra-validation.yml`
(`apps/*/infra/**`) and `validate-vector-config.yml` (`apps/web-platform/infra/*.sh`), which only validate and touch no host. No
host-replace dispatcher matches: `registry-host-replace-dispatch.yml` keys on registry files only, and `inngest-watchdog-restart-dispatch.yml`
on its own file and issue labels.

### Relevant learnings

- `2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md`: test text is input to the trio census.
  Its remedy was to de-shape mutant text. This PR extends it (ruling I1) with the second remedy.
- `test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-...md` and `2026-12-01-a-narrower-credential-load-inherited-a-gate-...md`:
  the floor stays a literal; re-run `scripts/guard-vacuity-floor.test.sh` after the floor change.
- `best-practices/2026-07-22-a-guards-own-header-names-what-its-test-must-assert.md` and
  `test-failures/2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md`: pin whole text, and prove the exact compare with a
  mutant that the glob accepts.
- `best-practices/2026-06-02-chmod-glob-flips-tracked-modes-scope-to-the-script-under-test.md`: change one file's mode explicitly, confirm
  the mode diff names only the helper.
- `2026-11-11-a-whitespace-fixture-that-fails-empty-tests-nothing.md`: `$( )` strips trailing newlines; the decoy fixtures are distinct
  after substitution (verified above: the decoy output differs from `head=ok tail=none`).

### CLAUDE.md / AGENTS.md conventions applied

`cq-cite-content-anchor-not-line-number` (edits are specified by content anchor), `cq-test-fixtures-synthesized-only` (samples are
synthesized strings), `hr-never-git-stash-in-worktrees` (mutation runs restore with `git checkout HEAD -- <file>` after a WIP commit),
`wg-use-closes-n-in-pr-body-not-title-to`.

### Property List

1. A later runcmd item (rendered) or template line (source) that names the CLI at `/usr/bin/doppler` reds a row; the only exempt line is
   the one `inngest-config-refresh` unit line, pinned verbatim in dd.
2. The pattern stays exemption-free after merge: re-adding an exemption reds a persistent row (inferred, ruling L), and a stale unit-line
   pin reds DD-R2 with text that tells the editor what to copy where.
3. The second NIC-G1 rendered row passes only on exactly `head=ok tail=none`, and its FAIL message shows the real output.
4. The helper's docstring is true: every mode prints `DOPPLER_CHECKS_DONE=<mode>` last.
5. Row IDs in the DD block are unique.
6. A helper crash in ng1 shows its traceback in the suite log.
7. A hung helper reds a named row before the suite-level 360 s kill: the two per-call bounds plus the rest of the suite stay under 360 s
   (ruling M).
8. The SURFACE pattern has one definition, so the two modes cannot drift.
9. The helper's mode matches its siblings (`100644`).
10. The DD contract comment says where the constants live and that a lockstep edit spans two files.
11. The archived plan points at the design as shipped and lists the variable-spelling residual.
12. The census lesson records when to de-shape and when to split.

### Cut List

- MODES guard removal (comment item 8, optional) → buys no property → kept as is (ruling G1).
- Any `ExecStart=` exemption in the pattern (the lookbehind first ruled as A1, or a line-anchored A2) → buys no property beyond
  property 1 → the verbatim pin in dd's existing `pinned` set covers it (ruling A as re-ruled).
- Separate head/tail lines (C2) and `repr()` paths (C3) → property 3 → the exact compare already covers it.
- Stating the `sys.exit(0)` exception in the docstring (D1) → property 4 → `return` makes the docstring true instead.
- Dropping the exists row and lowering the floor (E2) → property 5 → the rename covers it without losing a diagnostic.
- A stderr file under `$NG1_DIR` (F2) → property 6 → dropping the redirect covers it.
- The `unit-pin` exactly-once count → property 2 → DD-R2 already reds a stale pin, and a duplicated identical unit line cannot write the
  CLI (ruling L).
- Seven Guard Contract mutation rows and four harness rows (ruling N) → each re-proved a kept row's signal, or tested bash `==`,
  coreutils `timeout` or the floor (owned by `scripts/guard-vacuity-floor.test.sh`).
- A comment on #12440 (ruling Q) → no property → the DD-R2 FAIL line carries the routing text.

## Implementation Phases

Rulings referenced below (A to S) are in `knowledge-base/project/specs/feat-one-shot-13315-inngest-doppler-pin-p3/decision-challenges.md`.

### Phase 1: RED (test first)

In `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`:

1. Anchor `assert "NIC-G1 render (#12742): nothing later in runcmd`: replace the condition `[[ "$NG1_DD" == *' tail=none' ]]` with the
   exact compare `[[ "$NG1_DD" == 'head=ok tail=none' ]]`, and change the diagnostic from `${NG1_DD##* tail=}` to the whole `$NG1_DD`
   (ruling C1). Keep the row's description free of the lowercase CLI word followed by a subcommand.
2. Anchor `assert "DD-R0 the checker helper exists`: rename to `DD-R0a`. Anchor `assert "DD-R0 the checker ran to completion`: rename
   to `DD-R0b` (ruling E1).
3. Append `DD_SURFACE="$(dd_fact surface)"` to the existing `dd_fact` read line (anchor `DD_OLD="$(dd_fact old)"`, before DD-R1). Put
   a new unconditional row after the DD-R6 row and before `UNCONDITIONAL_ASSERTIONS=`:
   `DD-R7 the one surface pattern both modes share flags a tee over the CLI's /usr/bin path, so no exemption has crept back in (got: ${DD_SURFACE:-missing})`,
   condition `[[ "$DD_SURFACE" == 'tee:hit' ]]` (rulings B, L).
4. Relabel DD-R2 (anchor `assert "DD-R2 no other source line names`), keeping its condition:
   `DD-R2 no other source line names the CLI's download or install surface; a hit on the inngest-config-refresh ExecStart line means that line changed, so copy it into UNIT in $DOPPLER_CHECKS (got: ${DD_OUTSIDE:-missing})`
   (ruling L; `$DOPPLER_CHECKS` expands to the helper's path in the FAIL line, and the source text stays census-safe).
5. Raise `BOOTSTRAP_MIN_ASSERTIONS` from 223 to 224 and append to the floor-history comment:
   `223 -> 224 (#13315): DD-R7, the self-test of the one SURFACE pattern ng1 and dd share.`

Run the suite: DD-R7 must be RED (`got: missing`, the helper prints no `surface=` fact yet) and the floor line must be satisfied
(224 rows ran). Record the RED line.

### Phase 2: GREEN (helper)

In `apps/web-platform/infra/cloud-init-inngest-doppler-checks.py`:

1. Add `import re` beside `import sys` at the top. Define once, at module level, above `def ng1`:
   `SURFACE = re.compile(r"(?i)doppler\.tar\.gz|/usr/local/bin/doppler|/usr/bin/doppler\b"`
   `r"|-C\s*/usr/(local/)?bin\b|dopplerhq|doppler\.com|\binstall\b.*\bdoppler\b")`, with a comment that ng1's tail scan and dd's
   `outside` scan both read it, that it has no exemption, and that dd exempts the one unit line by exact match in `pinned` (rulings A, G).
2. Delete the local `SURFACE = re.compile(...)` in `ng1` and the local one in `dd` (including dd's "keep the two in step" comment).
3. In `ng1`, change both `sys.exit(0)` (after `print("head=parse-error tail=parse-error")` and after
   `print("head=not-a-mapping tail=not-a-mapping")`) to `return` (ruling D2).
4. In `dd`, define `UNIT` as six spaces followed by the verbatim template line (`${inngest_doppler_config}` left unrendered), with a
   comment above it: it is the one template line SURFACE may name, copied byte for byte (6-space indent, the templatefile variable
   unrendered); a template edit to that line must be copied here or DD-R2 reds; never add an exemption to SURFACE instead, DD-R7 reds on
   that. The line:
   `ExecStart=/usr/bin/doppler run --project soleur-inngest --config ${inngest_doppler_config} --only-secrets INNGEST_CONFIG_DIGEST --no-exit-on-missing-only-secrets -- /usr/local/bin/inngest-config-refresh.sh`,
   and add it to `pinned`. Extract the inline condition of the `bad = [...]` comprehension into one function,
   `def outside(l): return bool(l not in pinned and l.strip() and not l.lstrip().startswith("#") and SURFACE.search(l))`, and use it for
   `bad` and for the sample, so the self-test and the real check cannot drift (Kieran ran exactly this: ruff clean). Add `"surface"` to
   the `facts` initial key tuple, starting as `missing`. Compute it from a synthesized tee sample held here (never in the test), the line
   `curl -fsSL https://x.invalid/d | tee /usr/bin/doppler run >/dev/null` with a 4-space indent: `outside(sample)` → `tee:hit`, else
   `tee:clear`. Print `surface=tee:<hit|clear>` through the existing `facts` loop (rulings B, L).
5. Rewrite the docstring: keep the two usage lines and the ADR-241 paragraph; replace "moved verbatim and indented one level (one change:
   ...)" with "the mode bodies began as the test's former heredocs" and nothing more (no list of divergences: it would go stale at the
   next edit, and git history holds it); keep "Each mode prints its KEY=VALUE facts, then a final DOPPLER_CHECKS_DONE=<mode> line", which
   is now true for every path that does not raise. Drop the now-duplicate local `import re` (and `sys`) from ng1's and dd's import lines.
   Add two comment sentences next to the code they govern: above the module `SURFACE`, "never re-define a local SURFACE inside ng1 or dd:
   the self-test reads only this module constant, so a local copy turns its check off without a red row"; above ng1's final
   `print("head=" ...)`, "the NIC-G1 render row compares this whole line to `head=ok tail=none`; a format change edits that literal in the
   same PR". Neither comment may quote the old `(?! run )` text.
6. Keep the MODES usage guard unchanged (ruling G1).
7. Mode: `chmod 644 apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` (that one path, never a glob), then confirm
   `git diff --summary` shows `mode change 100755 => 100644` for that file only (ruling H).

### Phase 3: Test-file wiring and comments

1. Directly under the `DOPPLER_CHECKS=` assignment (before the terraform gate, so both are set under `set -u`), add `NG1_BOUND=60` and
   `DD_BOUND=240`, with a comment above them: the two helper calls run one after the other, so (NG1_BOUND+5) + (DD_BOUND+5) plus the
   rest of the suite must stay under the 360 s per-suite kill (`SOLEUR_SUITE_TIMEOUT_DEFAULT` in `run-registered-suites.sh`), so that a
   hang reds a named row and not rc=124; ng1 parses one render in under a second, dd's subprocess worst case is about 200 s (ruling M).
2. NG1 call (anchor `NG1_RAW=$(python3 -I "$DOPPLER_CHECKS" ng1`): becomes
   `NG1_RAW=$(timeout -k 5 "$NG1_BOUND" python3 -I "$DOPPLER_CHECKS" ng1 "$NG1_RENDER" </dev/null || true)`. The `2>/dev/null` is
   dropped (rulings F1, G, M).
3. DD call (anchor `DD_RAW="$(python3 -I "$DOPPLER_CHECKS" dd`): becomes
   `DD_RAW="$(timeout -k 5 "$DD_BOUND" python3 -I "$DOPPLER_CHECKS" dd "$SCRIPT_DIR/cloud-init-inngest.yml" "$DD_DIR" </dev/null || true)"`.
4. NG1 call-site comment (anchor `# The checker lives in cloud-init-inngest-doppler-checks.py`): add that each call is bounded (see the
   bound variables) and that stderr reaches the log.
5. DD contract comment (anchor `# CONTRACT. Two layers, split by who owns the parsing:`), per comment item 5:
   - "DD-R3..R5 execute the test's own constants" becomes "execute the helper's constants (cloud-init-inngest-doppler-checks.py)".
   - Add a DD-R7 bullet: the one SURFACE pattern both modes share is self-tested on a tee sample held in the helper, through the same
     `outside` function DD-R2 uses, so a re-added exemption reds it. Add to the DD-R2 text: the one exempt unit line is pinned verbatim in
     the helper as UNIT; an edit to that template line must be copied there.
   - Residuals: "a network-reaching argument added to the constants in lockstep" becomes "... added in lockstep to the template and the
     helper's constants (a lockstep edit now spans two files)". No `ExecStart=` residual is added: the pattern has no exemption.
   - "A missing python3 leaves the facts at `missing`" becomes "A missing python3 or helper, or a helper hung past DD_BOUND, reds DD-R0b and
     leaves every fact at `missing`". Keep the curl sentence. Reword the coreutils `timeout` sentence, which the new outer wrapper makes
     false (a missing `timeout` no longer gives `rc=FileNotFoundError`; the helper call never starts): "a missing coreutils `timeout`
     stops the helper call itself: DD-R0b and the NIC-G1 completion row FAIL".
   - Wording rule: no lowercase CLI word followed by a subcommand anywhere in these comments (census).

### Phase 4: Documentation

1. `knowledge-base/project/plans/archive/20261201-222917-2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md` (ruling J2):
   - `## Test Scenarios`: replace "Rows R1 to R6 above and the mutation matrix." with a pointer to "Addendum: test design as shipped"
     below, noting that the R1 to R6 table above is superseded. Keep the "No end-to-end boot" sentence.
   - Addendum `Residuals` bullet: add "glob, quote or variable spellings of the CLI's paths in later runcmd items".
   - Append one dated postscript line to the addendum, with no numbers of its own (ruling O): "Postscript, 2026-12-02 (#13315): the 221
     and 18 above predate the helper split made inside PR #13292; for the counts as shipped read the floor-history comment above
     BOOTSTRAP_MIN_ASSERTIONS in cloud-init-inngest-bootstrap.test.sh and the suite's final BOOTSTRAP_SUITE_OK line." Leave the original
     221 and 18 text as written.
2. `knowledge-base/project/learnings/2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md`
   (ruling I1): add a section `## Second instance: real data, not a mutant (PR #13292, 2026-12-02)`. It states: the test named a
   deploy-channel credential (the web render's dummy variable) and its new checkers quoted the CLI's install lines as data; the census
   counted 13 read shapes in the test; the fix moved the checkers to a helper file that names no trio credential (CTO ruling T5); the rule
   is "mutant text a row needs only to go red: de-shape it; real data a checker must compare: split it into a file with no trio name;
   never respell real data, that evades a fail-closed census". Leave the frontmatter unchanged: its `issue:` and `pr:` keys are scalars
   (13149, 13155), and making them lists would add a schema shape; the new section's heading and body carry #13292 and #13315.

### Phase 5: Verify

Run on the final head, each command's last line recorded in the PR body:

1. `bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` → `BOOTSTRAP_SUITE_OK unconditional=224 floor=224 total=310 rendered=ran`.
2. `bash tests/scripts/test-trio-baseline-census.sh` → `0 failed`: the test file gains no read shape, and the helper, now holding the
   verbatim unit line, gains no row. `bash tests/scripts/test-infra-privileged-tier-census.sh` → green. A new row in either census for
   the helper or the test reverts ruling A to the lookbehind form (ruling A dissent).
3. `python3 plugins/soleur/scripts/lint-ratchet.py ruff --check` → `OK`.
4. `bash scripts/guard-vacuity-floor.test.sh` → `0 failed` (the floor stays a literal).
5. `bash .claude/hooks/grep-q-pipe-guard.test.sh` and `bash apps/web-platform/infra/web-hosts-generic.test.sh` (the whole-tree guards the
   2026-11-29 learning names) → green, or red identically on `origin/main`.
6. `git diff origin/main...HEAD --name-only` (merge base, not the moving tip) lists exactly: the test, the helper, the archived plan, the
   learning, this plan, and the spec dir files the pipeline writes (`decision-challenges.md`, `tasks.md`, `session-state.md`, and any
   run-health or INDEX file the one-shot pipeline adds there). `git diff origin/main...HEAD --summary | grep 'mode change'` prints exactly
   one line, naming the helper (`--summary` also prints `create mode` lines for every new file, which are expected).
7. The Guard Contract mutation rows below (8 runs plus 1 control, ruling N), each applied once on a WIP-committed head and restored with
   `git checkout HEAD -- <file>`. Template mutations edit the WIP copy of `cloud-init-inngest.yml` so they flow through terraform's own
   render; the K probe is the one helper-level run.

### Phase 6: Merge gate

1. Before merge: `gh run list --workflow apply-web-platform-infra.yml --status in_progress` and `--status queued` both print nothing.
   If either prints a run (including the other session's `inngest-host-replace`), wait for it to finish; never cancel it.
2. After merge: take the SHA from `gh pr view <PR> --json state,mergeCommit` only once `state` is `MERGED` (the field is empty
   before an auto-merge lands, and an empty SHA selects nothing, which would read as "no run yet"). Then
   `gh run list --workflow <file> --commit <sha> --json databaseId,event,conclusion` for `apply-web-platform-infra.yml` and
   `web-platform-release.yml`; read EVERY run it lists to the end (measured 2026-12-02 on b3aa907d48: the release workflow runs twice
   per SHA, once on `push` and once on `workflow_run`) and report their conclusions. Dispatch nothing.

## Files to Edit

- `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` — Phases 1 and 3.
- `apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` — Phase 2 (content and mode 100755 → 100644).
- `knowledge-base/project/plans/archive/20261201-222917-2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md` — Phase 4.1.
- `knowledge-base/project/learnings/2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md` — Phase 4.2.

## Files to Create

None outside this plan and `knowledge-base/project/specs/feat-one-shot-13315-inngest-doppler-pin-p3/` (decision-challenges.md, tasks.md).

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (98 issues) has no body naming either code file, the archived plan or the
learning. Two open issues name the test file outside that label and stay open: #10431 and #12440 (the future shared Doppler install step,
which will rewrite the DD block). Acknowledge: different concern, their own cycle.

## Guard Contract

Mutation set per ruling N: 8 runs plus 1 control; each kept run proves a property no other kept run proves.

### Guard 1 — the shared SURFACE pattern and the unit-line pin (NIC-G1 tail row, DD-R2, DD-R7)

**Property.** No runcmd item after the pinned ones in the render, and no non-comment, non-pinned template line, names a path that writes
or fetches the CLI or names `/usr/bin/doppler`. The one exempt line is the `inngest-config-refresh` unit line, pinned verbatim in dd as
`UNIT`; the pattern itself has no exemption.

**Assembly.** One chokepoint: the module-level `SURFACE` constant in the helper. It is read at exactly two sites: ng1's tail list
comprehension over `rc[len(HEAD):]`, and dd's `outside` function, which both the `bad` list and the DD-R7 tee sample call. The test reads
ng1 through the NIC-G1 tail row (terraform-gated) and dd through DD-R2 and DD-R7 (unconditional).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a runcmd item after the Doppler item in `cloud-init-inngest.yml`: `- curl -fsSL https://x.invalid/d \| tee /usr/bin/doppler run >/dev/null` | RED: NIC-G1 tail row (`tail=runcmdN`) and DD-R2 (`outside=lines=N`) |
| 2 | Restore the old exemption `/usr/bin/doppler\b(?! run )` in the module SURFACE | RED: DD-R7 (`tee:clear`); the only row that reds, since the real template has no tee line |
| 3 | Append `; cp x /usr/bin/doppler` to the real unit line in the template | RED: DD-R2 (`outside=lines=2305`), and the FAIL line carries the copy-into-UNIT routing text |

**Harness rows.** The GREEN suite run on the final head is the must-PASS row (the real unit line, pinned, keeps DD-R2 at `outside=none`
and the real render at `tail=none`). The Phase 1 RED (`got: missing`) is the dispatch row.

**Anchor.** The sample and the pattern sit in the same file, so one diff could edit both; such a diff shows both edits side by side in
review. DD-R2 and the NIC-G1 tail row run the pattern against the real template and render, and mutation 1 is the external proof. A
local `SURFACE` shadow that drops a sampled alternative reds DD-R7 or the NIC-G1 tail row (review amendment T).

### Guard 2 — the exact NIC-G1 rendered tail compare

**Property.** The second NIC-G1 rendered row passes only when the helper's whole ng1 output is exactly `head=ok tail=none`.

**Assembly.** One assert (anchor `nothing later in runcmd, in packages or in write_files`) reading `$NG1_DD`, which is `$NG1_RAW` with
the final `DOPPLER_CHECKS_DONE=ng1` line removed. The helper builds that line from `head` and the first six `tail` members.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Decoy: add two write_files entries to the WIP template, `/usr/local/bin/curl` first and `/etc/ssl/x tail=none` last, so they flow through terraform's own render | RED, and the diagnostic prints the whole `head=ok tail=wf:/usr/local/bin/curl,wf:/etc/ssl/x tail=none` |
| 2 | Same run as Guard 3 row K, not an extra run: an unparseable render, whose ng1 output is `head=parse-error tail=parse-error` | RED: the exact compare rejects it, and so does the head row (ruling K) |
| C | Control: with decoy 1 still applied, revert the assert to the suffix glob `*' tail=none'` and re-run | GREEN, which proves row 1's RED comes from the new compare |

**Harness rows.** The GREEN suite run is the must-PASS row; the compare admits exactly one string and the real render is its canonical.

**Anchor.** The literal is in the test and the format in the helper; one diff could change both. The real render (terraform's own
templatefile) is outside both, and the helper comment above ng1's final print names the literal.

### Guard 3 — helper completion, bound and stderr (DD-R0a, DD-R0b, NIC-G1 completion row)

**Property.** An absent, crashing, hung or early-exiting helper reds a named row within NG1_BOUND+5 s (ng1) or DD_BOUND+5 s (dd), with
its traceback in the log, and the two bounds plus the rest of the suite stay under the 360 s suite kill.

**Assembly.** Two helper call sites (ng1 and dd), each wrapped in `timeout -k 5 "$<MODE>_BOUND" python3 -I`, each followed by a
completion check on the last line `DOPPLER_CHECKS_DONE=<mode>`; the exists row DD-R0a; the bound variables set once under
`DOPPLER_CHECKS=`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Insert `raise RuntimeError("probe")` at the top of `ng1` | RED: NIC-G1 completion row; the suite log shows `RuntimeError: probe` |
| 2 | Insert `import time; time.sleep(30)` at the top of `dd` and set `DD_BOUND=5` | RED: DD-R0b in about 5 to 10 s, which proves the variable reaches the call |
| 3 | Rename the helper file | RED: DD-R0a and DD-R0b |
| K | Helper level: write `{` to a scratch file and run `python3 -I apps/web-platform/infra/cloud-init-inngest-doppler-checks.py ng1 <scratch>` | Prints `head=parse-error tail=parse-error`, then `DOPPLER_CHECKS_DONE=ng1` (ruling K: completion GREEN, while the head row and the exact tail row both red by the Guard 2 compare) |

**Harness rows.** The GREEN suite run is the must-PASS row. The floor is owned by `scripts/guard-vacuity-floor.test.sh`, which mutates it
from its own derivation.

**Anchor.** The bound variables and the call sites sit in one file; the anchored AC greps on `NG1_RAW=$(timeout -k 5 "$NG1_BOUND"` and
`DD_RAW="$(timeout -k 5 "$DD_BOUND"` pin the wiring at merge, and mutation 2 proves it by behaviour.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The change runs in CI; the merge also fires a no-op per-merge apply
  and a release redeploy of unchanged content (see Merge-time side effects). The risk is a weakened guard: a later
  template edit that breaks the Doppler install would pass CI, and the next Inngest host replace would come up without a working CLI,
  stopping scheduled jobs (reminders, cron-driven work, the GDPR erasure redrive) for every user until a second replace.
- **If this leaks, the user's data is exposed via:** no new exposure. The guard protects the line that installs a root-run binary on the
  host holding the scheduler's secrets; this PR only narrows what the guard lets through.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** inherited from PR #13292 (CTO ruling T4): a failure the guard misses stops the only scheduler
  for all users at once, while no individual's data is touched.
- **False red:** an incident edit that changes the refresh unit's `ExecStart=/usr/bin/doppler run ` prefix may red DD-R2 and blocks the
  merge; edits after the prefix that name no Doppler host, CLI path or bin-dir install do not. Installing a non-CLI binary into a
  bin dir reds unless the target is written as a full path. The DD-R2 label routes each case.

## Observability

```yaml
liveness_signal:
  what: "the bootstrap suite's final line BOOTSTRAP_SUITE_OK unconditional=224 floor=224 in the Infra Validation deploy-script-tests job"
  cadence: "every PR and merge that touches apps/web-platform/infra"
  alert_target: "red required check on the PR; main-health-monitor on main"
  configured_in: ".github/workflows/infra-validation.yml"
error_reporting:
  destination: "GitHub Actions job log (layer 6 workflow run log)"
  fail_loud: "a FAIL line naming the row (DD-R0a, DD-R0b, DD-R7, NIC-G1 render) and a non-zero suite exit"
failure_modes:
  - mode: "the helper hangs"
    detection: "layer 6 workflow run log: timeout --foreground -k 5 NG1_TIMEOUT_S (20) or DD_TIMEOUT_S (240) kills it, the completion row prints FAIL with got: no rc=124"
    alert_route: "layer 6 workflow run log: red required check"
  - mode: "the helper crashes in ng1"
    detection: "layer 6 workflow run log: the Python traceback (stderr now kept) next to the red completion row"
    alert_route: "layer 6 workflow run log: red required check"
  - mode: "a later template edit writes the CLI path"
    detection: "layer 6 workflow run log: NIC-G1 tail row and DD-R2 FAIL with the item or line number"
    alert_route: "layer 6 workflow run log: red required check"
  - mode: "an exemption is re-added to the pattern, or the unit-line pin goes stale or is duplicated"
    detection: "layer 6 workflow run log: DD-R7 and the NIC-G1 tail row FAIL with miss:<sample names> (branch narrowed or exempted), or DD-R2 FAIL naming cloud-init-inngest.yml:<line> (text after UNIT_PREFIX names the install surface)"
    alert_route: "layer 6 workflow run log: red required check"
logs:
  where: "GitHub Actions logs for Infra Validation"
  retention: "90 days"
discoverability_test:
  command: "python3 -I apps/web-platform/infra/cloud-init-inngest-doppler-checks.py dd apps/web-platform/infra/cloud-init-inngest.yml"
  expected_output: "surface=hit:17"
```

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled items A to Q on 2026-12-02 (A and B re-ruled after the advisor consult and plan review) with the reproductions above (decision-challenges.md). No user-facing surface,
so no Product/UX gate. GDPR gate does not fire: no schema, auth flow, API route or new processing. No new infrastructure, store,
connection or autonomous task, so the IaC, Encryption Posture and Task Design gates do not fire. No architectural decision: the same
guard, narrowed; no ADR or C4 change (no actor, system, store or access relationship changes).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [issue #13315] "narrow the exemption to `(?<!ExecStart=)/usr/bin/doppler\b`, or to that exact `ExecStart=` prefix. Add a matrix row for the `tee` shape." | Phase 2.1 and 2.4 (exemption removed, the unit line pinned, which is stricter than either option the ask names), Guard 1 mutation 1 (the tee matrix row) | mapped |
| 2 | [issue #13315] "compare the whole string exactly (`'head=ok tail=none'`), or print head and tail as separate fact lines, or `repr()` each path." | Phase 1.1, Guard 2 | mapped |
| 3 | [issue #13315] "It should point at the \"Addendum: test design as shipped\". That addendum's residual list should also name \"glob, quote or variable spellings of the CLI's paths in later runcmd items\"" | Phase 4.1 | mapped |
| 4 | [comment 7338160175] "State that exception in the docstring." | Phase 2.3 and 2.5 (ruling D2: the exception is removed, the docstring rewritten) | mapped |
| 5 | [comment] "Rename them `DD-R0a` and `DD-R0b`, or drop the exists row, since the completion row already reds on a missing helper, and lower the floor 223→222." | Phase 1.2 (rename) | mapped |
| 6 | [comment] "Keep stderr, as the dd call does, or write it to a file under `$NG1_DIR`." | Phase 3.1 | mapped |
| 7 | [comment] "Make it 100644." | Phase 2.7 | mapped |
| 8 | [comment] "the residuals list should say so." (stale header comment) | Phase 3.4 | mapped |
| 9 | [comment] "`timeout -k 5 240 python3 -I ...` would turn a hang into a red row." | Phase 3.1 to 3.3 (bounds per ruling M) | mapped |
| 10 | [comment] "Define it once at module level now that both live in one file." | Phase 2.1, 2.2 | mapped |
| 11 | [comment] "Optional: the `MODES` usage guard covers inputs neither call site sends." | — | descoped — justification: optional in the ask; CTO ruling G1 keeps the guard (fails closed with a readable message, no property gained by removing it) |
| 12 | [brief] "capture the learning ... extend ... if it already covers the class, otherwise add a new learning" | Phase 4.2 | mapped |
| 13 | [brief] "HOLD: never run inngest-host-replace or op=resume" | Overview HOLD, Phase 6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Test file edits other than DD-R7 | asks 1, 2, 5, 6, 8, 9 | asked |
| Helper edits other than the `surface` fact | asks 1, 4, 7, 10 | asked |
| DD-R7 row, the helper's `surface` fact, floor 223 -> 224 | — | inferred — justification: the only persistent check that no exemption returns to SURFACE; the issue's "matrix row for the tee shape" is Guard 1 mutation 1 (CTO rulings B, L) |
| Separate `NG1_BOUND=60` (ask 9 quoted 240 for both calls) | ask 9 | asked, value changed — justification: two 245 s bounds in sequence exceed the 360 s suite kill (CTO ruling M) |
| Archived plan edit | ask 3 | asked |
| Archived plan postscript line (no numbers; points at the floor-history comment and the final suite line) | — | inferred — justification: the addendum is titled "as shipped" and states 221 and 18; without the flag the pointer ask 3 adds lands on known-wrong counts (CTO rulings J2, O) |
| Learning extension | ask 12 | asked |
| Phase 6 merge gate | ask 13 | asked |
| Phase 5 whole-tree guard runs | — | inferred — justification: the census, ruff ratchet and vacuity-floor gates read these files; the 2026-11-29 learning shows a test edit can red them while the suite stays green |

### Split Assessment

- Subsystems touched: 2 — apps/web-platform, knowledge-base
- Planned files: 4 (plus this plan and its spec dir) | Estimated changed lines: 90
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [x] RED recorded: after Phase 1 and before Phase 2, DD-R7 prints FAIL with `got: missing`.
- [x] `bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` ends with `BOOTSTRAP_SUITE_OK unconditional=224 floor=224 total=310 rendered=ran`.
- [x] `grep -cE '^SURFACE = re\.compile' apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` prints `1`, and
  `grep -cE '^[[:space:]]+SURFACE[[:space:]]*(:[^=]*)?=([^=]|$)' apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` prints `0`
  (ruling Z; the SAMPLES scan in each mode is the behavioural guard against a local copy).
- [x] The K probe: `python3 -I apps/web-platform/infra/cloud-init-inngest-doppler-checks.py ng1 <scratch file holding {>` prints
  `head=parse-error tail=parse-error` then `DOPPLER_CHECKS_DONE=ng1`.
- [x] `git ls-files -s apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` starts with `100644`; `git diff origin/main...HEAD --summary | grep 'mode change'` prints one line, naming the helper.
- [x] `grep -cE '^[[:space:]]*NG1_RAW=\$\(timeout --foreground -k 5 "\$NG1_TIMEOUT_S" python3 -I ' apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
  prints `1`; `grep -cE '^DD_RAW="\$\(timeout --foreground -k 5 "\$DD_TIMEOUT_S" python3 -I ' apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
  prints `1`; `grep -c 'DOPPLER_CHECKS" ng1 "$NG1_RENDER" </dev/null 2>/dev/null' apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
  prints `0`.
- [x] `grep -cE '"DD-R0 ' apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` prints `0`; `DD-R0a` and `DD-R0b` each appear once as an assert label.
- [x] The test file and the helper gain no census row: `bash tests/scripts/test-trio-baseline-census.sh` ends `0 failed`, and
  `bash tests/scripts/test-infra-privileged-tier-census.sh` is green.
- [x] `python3 plugins/soleur/scripts/lint-ratchet.py ruff --check` prints `OK`; `bash scripts/guard-vacuity-floor.test.sh` ends `0 failed`.
- [x] The Guard Contract's 8 runs plus 1 control (ruling N) each applied once and seen with the expected result, restored after each.
- [x] The archived plan's Test Scenarios line names "Addendum: test design as shipped", its Residuals bullet contains "glob, quote or variable spellings", and the dated postscript line is present.
- [x] The learning contains the `## Second instance: real data, not a mutant` section.
- [x] `git diff origin/main...HEAD --name-only -- apps .github plugins scripts tests` lists the two code files plus, as amended at ship, `plugins/soleur/skills/work/SKILL.md` (the compound step's routed self-test bullet,
  disclosed in the PR body), and nothing else (pipeline-written files under `knowledge-base/project/specs/` are outside this pathspec by design).
- [x] PR body says `Closes #13315` and carries no closing keyword for #12742.
- [x] The PR body's first line answers the production question: "Merging changes no Terraform, template or host; it fires the per-merge
  `apply-web-platform-infra.yml` apply (no-op plan expected) and `web-platform-release.yml`, and dispatches nothing."

### Post-merge

- [ ] `apply-web-platform-infra.yml` and `web-platform-release.yml` runs for the merge SHA read to the end, conclusions reported.
- [ ] No `inngest-host-replace` dispatch and no `op=resume` by this session.

## Test Scenarios

All `unit` layer (the suite drives the helper directly; no boot, no network beyond 127.0.0.1).

- Given the real render and template, when the suite runs, then every NIC-G1 render row and DD-R0a to DD-R7 pass (the must-PASS row).
- Given a runcmd item that tees into the CLI's /usr/bin path, when the suite runs, then the NIC-G1 tail row and DD-R2 fail (regression for issue item 1).
- Given a decoy write_files path ending in a space then `tail=none` after a real shadow, added to the WIP template, when the suite runs, then the exact compare fails and prints the whole output (regression for issue item 2).
- Given a `(?! run )` exemption on the PATH branch of SURFACE, when the suite runs, then DD-R7 and the NIC-G1 tail row fail with `miss:path,execstart` (rulings L, T).
- Given any one SURFACE branch dropped, or `(?i)` removed, when the suite runs, then DD-R7 and the NIC-G1 tail row name the sample that missed (ruling T).
- Given a write to the CLI path appended to the real unit line, when the suite runs, then DD-R2 fails naming `cloud-init-inngest.yml:<line>` and saying to remove it (ruling U).
- Given a helper that raises in ng1, when the suite runs, then the completion row fails and the traceback is in the log (comment item 3).
- Given a helper that hangs, when DD_TIMEOUT_S expires, then DD-R0b fails with `rc=124` (comment item 6, rulings M, X).
- Given an unparseable render, when ng1 runs, then it prints the parse-error facts and the DONE line (comment item 1, ruling D2).

## Sharp Edges

- The census reads the test file: no new comment, label or sample in it may hold the lowercase CLI word followed by a subcommand. All
  samples go in the helper. Run the census before every push, not once.
- Mutation runs edit tracked files: commit GREEN first, then mutate, run, and restore with `git checkout HEAD -- <file>`. Never `git stash`.
- `chmod` one path only; check `git diff --summary` for a single mode line.
- The exact compare admits one string; any future change to the helper's ng1 output format must change the literal in the same PR (the
  helper comment above ng1's final print says so).
- Every AC grep anchors on a line start or an assignment, never on a bare token a comment could quote (ruling P); no new comment may
  quote the old `(?! run )` text or a full `timeout ... python3 -I` call.
- `UNIT` is a byte-for-byte copy of template line 2305 (6-space indent, `${inngest_doppler_config}` unrendered). Copy it with a tool
  (`sed -n` on the anchor `ExecStart=/usr/bin/doppler run --project soleur-inngest`), never retype it.
- No comment on #12440 and no edit to the template's unit comment block (ruling Q): that block is unit-file content on the host.
- A `## User-Brand Impact` section that is empty, placeholder or has no threshold fails `deepen-plan` Phase 4.6.
- The merge fires the per-merge infra apply and the web release; Phase 6 reads both and dispatches nothing.

## References

#13315, comment 7338160175; PR #13292; #12742; #10431; #12440; ADR-241; CTO rulings T4 and T5 in
`knowledge-base/project/specs/archive/20261201-222917-feat-one-shot-inngest-first-boot-doppler-retry/decision-challenges.md`;
rulings A to S in `knowledge-base/project/specs/feat-one-shot-13315-inngest-doppler-pin-p3/decision-challenges.md`.
