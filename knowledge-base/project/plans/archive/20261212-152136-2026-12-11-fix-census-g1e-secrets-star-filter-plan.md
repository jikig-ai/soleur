---
title: "fix(census): catch secrets.* object filter and non-static secrets expressions in G1e (and G3g)"
type: fix
date: 2026-12-11
slug: fix-census-g1e-secrets-star-filter
branch: feat-one-shot-13832-g1e-secrets-star
issue: 13832
closes: [13832]
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(census): catch secrets.* object filter and non-static secrets expressions in G1e (and G3g)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-11
**Sections enhanced:** Proposed Solution, Technical Considerations (Attack Surface Enumeration), Files to Edit, Implementation Phases, Observability, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks, Research Insights.
**Research & review agents used:** Repo Research Analyst, Learnings Researcher, CTO Ruling Agent (`soleur:engineering:cto`), SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), Code Simplicity Reviewer (`soleur:engineering:review:code-simplicity-reviewer`), Architecture & Security Sentinel + Verify-the-Negative Auditor (`soleur:engineering:review:architecture-strategist` / `security-sentinel`).

### Key Improvements

1. **Closed cross-guard `jdump` newline/tab bypass (Security S1):** Tightened `DYNAMIC`'s negative lookahead from `\s*\.\s*` to ASCII spaces only (` *\. *`) because `json.dumps` escapes `\n`/`\t` to `\\n`/`\\t`, which `G1b`/`SEC_REF` and `G3b`/`REF` would miss while `\s*` on raw YAML strings would have falsely allowed as static. Verified 0 live hits across all 125 YAML + 9 non-YAML `.github/` files and added `g1-5m-multiline-newline-dot` + `g3-dynamic-newline-dot` mutants.
2. **Prevented two runtime crashes before implementation (SpecFlow B1/B2, Simplicity #1, Arch A1/S2):** Added explicit hoisting of `g8_cause()` (currently defined at line 6174, ~1,390 lines after `g1-5-tojson-secrets` at line 4784) above the Guard 1 mutation block, and specified `isinstance(key, str)` / `isinstance(node, str)` guards in `has_dynamic_secrets` so non-string YAML keys/values (`int`, `float`, `None`, `date`) never raise `AttributeError`.
3. **Eliminated false-kill ambiguity and tested `parse_err` fail-closed (Simplicity #3, SpecFlow §4.1, Arch S3/A2):** Split `G1e`/`G3g` detail output into distinct labeled fields (`unparsed=[...]`, `dynamic=[...]`, `0 files scanned`), had `raw_doc` record exceptions into `parse_err` instead of silently returning `{}`, pinned `g8_cause` on all RED `G1e` mutants (`g1-5b..m`), and added broken-YAML mutants (`g1-5l-unparseable-yaml`, `g3-dynamic-unparseable-yaml`).
4. **Pinned exact `sed` anchors, quoting, and floor arithmetic (SpecFlow S1/F1/F2, Simplicity #4/#5/#7, Arch A2/A3):** Corrected `tierb-mapping.yml` step `env:` anchor to `/^          DOPPLER_TOKEN:/a\` (diff-line count `1`, not `$a\` which lands in `run: |`), pinned `g1-5k` inside `run: |` with 10-space indent (diff-line count `2`) and file-direct `awk` verdict check, anchored `H3e` to `^FAIL\tG3g:.*0 files scanned` on one line, short-circuited `if:` scanning in `has_dynamic_secrets`, and verified exact floors (`MUTANT_FLOOR=280` / `FLOOR=697` in `test-infra-privileged-tier-census.sh`; `MUTANT_FLOOR=14` / `FLOOR=42` in `test-git-data-root-token-census.sh`).
5. **Corrected two factual overstatements caught by Verify-the-Negative (VTN #8, #9):** Narrowed `secrets: inherit` attribution (`G3f` enforces repo-wide; `G1j` enforces empty-arm jobs only) and scoped `scripts/guard-vacuity-floor.test.sh` accurately (sweeps `*.test.sh`, not `test-*.sh`).

### Gate Results (Deepen-Plan §§4.6–4.13)

- **4.6 User-Brand Impact:** PASS (`threshold: none` with explicit Check 6 scope-out reason for comment-only edit to `scripts/lib/doppler-read.sh`, per CTO T4).
- **4.7 Observability:** PASS (all 5 fields non-placeholder; `discoverability_test.command` starts with allowlisted verb `grep`, no `ssh `, finishes in <1s, matches no test-suite path pattern, literal `expected_output: infra-privileged-tier-census`).
- **4.8 PAT-Shaped Variables:** PASS (0 hits).
- **4.9 UI-Wireframe:** Skipped (no UI-surface files).
- **4.10 Encryption Posture:** Skipped (no persistent store or new cross-component connection).
- **4.11 Guard Contract:** PASS (`python3 scripts/lint-guard-contract.py` verified 2 guard entries, structural assemblies, >= 3 matrix rows each including own-dispatch and second-member rows).
- **4.12 Scope Check:** PASS (1 unfenced `## Scope Check`, all asks mapped, inferred item justified by CTO T2, `Recommendation: single PR`).
- **4.13 Task Design:** Skipped (no new autonomous task surface).
- **Citations & Rule IDs:** All cited issues (`#13832`, `#13788`, `#13199`, `#13790`, `#13201`, PR `#14022`) verified live via `gh`; all cited AGENTS rule IDs (`cq-cite-content-anchor-not-line-number`, `hr-write-boundary-sentinel-sweep-all-write-sites`, `wg-defer-only-after-inline-triage`) verified active in `AGENTS.md`.

### New Considerations Discovered

- `plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh:410` carries an unrelated single-workflow regex (`toJSON(\s*secrets|secrets\s*\[\s*[^'"\s]`) outside the Tier-B credential census family; intentionally out of scope for `#13832`.
- In `extract_gha_exprs(s)`, backslash (`\`) MUST NOT be treated as an escape character inside `'...'` because GitHub Actions `DTExpressions2` escapes single quotes exclusively via `''` (never `\'`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

Note: Detected at repository level per `plan-community-discovery.md` Step 0; this fix touches only bash/embedded-python scripts under `tests/scripts/` and a shell comment in `scripts/lib/doppler-read.sh`, so existing repo bash/python test tooling governs verification.

## Overview

The Tier-B privileged-credential census row `G1e` in `tests/scripts/test-infra-privileged-tier-census.sh` currently scans `jdump(doc)` with `DYNAMIC = re.compile(r"tojson\s*\(\s*secrets\s*\)|secrets\s*\[", re.I)`. That denylist misses GitHub Actions' `secrets.*` object filter (`${{ join(secrets.*, ' ') }}`, `${{ toJSON(secrets.*) }}`), which would let a step in an `infra-privileged` job dump every environment secret — including `DOPPLER_TOKEN_INFRA_PRIVILEGED` — with the census green, and also misses wrapped/bare `secrets` expressions such as `toJSON((secrets))` or `format('{0}', secrets)`.

Directly appending `|secrets\s*\.\s*\*` to `DYNAMIC` over `jdump(doc)` false-reds 6 live `.github/` files (14 occurrences of `secrets.*` in shell comments and `echo "::error::..."` strings outside any `${{ ... }}` expression). In addition, the sibling Tier-B census `tests/scripts/test-git-data-root-token-census.sh` carries the verbatim duplicate `DYNAMIC` regex (`G3g`), exposing `DOPPLER_TOKEN_GIT_DATA_ROOT` to the identical bypass.

This plan replaces the denylist in both `G1e` (`tests/scripts/test-infra-privileged-tier-census.sh`) and `G3g` (`tests/scripts/test-git-data-root-token-census.sh`) with an expression-scoped non-static `secrets` allowlist over YAML parsed without boolean coercion (`_G8StrLoader` / `_G3StrLoader`), adds the `#13832` mutants (`join(secrets.*, ' ')`, `toJSON(secrets.*)`) plus parser/channel/newline/broken-YAML mutants and prose must-PASS controls, and updates the three claim texts named in `#13832` (`G8e` comment, `G8h` comment/message including its stale broad-R2-copies line, and `scripts/lib/doppler-read.sh` comment).

## Research Reconciliation — Spec vs. Codebase

| Issue / Brief claim | Codebase reality (verified 2026-12-11) | Plan response |
|---|---|---|
| "`DYNAMIC` is the same on `origin/main` (line 349)" | Verified via `git show origin/main:tests/scripts/test-infra-privileged-tier-census.sh \| grep -n 'DYNAMIC ='`: exact line on `origin/main` is **353** (`DYNAMIC = re.compile(r"tojson\s*\(\s*secrets\s*\)|secrets\s*\[", re.I)`). | Cite symbol anchor `DYNAMIC` (not line numbers) in code comments and tasks (`cq-cite-content-anchor-not-line-number`). |
| "Add `\|secrets\s*\.\s*\*` to `DYNAMIC`" | Empirical probe over all 125 live `.github/{workflows,actions}` YAML files shows adding `\|secrets\s*\.\s*\*` over `jdump(doc)` **false-reds 6 compliant files (14 hits)** in `run:` shell comments and `echo "::error::..."` strings (`.github/actions/infra-credentials/action.yml`, `apply-rundevoo-infra.yml`, `apply-sentry-infra.yml`, `apply-web-platform-infra.yml` x9, `scheduled-inngest-health.yml`, `tenant-integration.yml`), and a denylist still misses `toJSON((secrets))`, `toJSON(true && secrets)`, `format('{0}', secrets)`, and bare `${{ secrets }}`. | Per CTO ruling T1 + Security S1: hoist `_G8StrLoader`/`raw_doc` above `G1e` and replace the denylist with an expression-scoped non-static `secrets` allowlist over `${{ ... }}` expressions (quote-aware, fail-closed on unterminated `${{`) and case-insensitive `if:` values, using ASCII-space-only lookahead ` *\. *` (0 hits on all 125 YAML + 9 non-YAML live files). |
| Issue #13832 names only `tests/scripts/test-infra-privileged-tier-census.sh` | `tests/scripts/test-git-data-root-token-census.sh` carries the verbatim duplicate `DYNAMIC = re.compile(r"tojson\s*\(\s*secrets\s*\)|secrets\s*\[", re.I)` at row `G3g` protecting `DOPPLER_TOKEN_GIT_DATA_ROOT`. | Per CTO ruling T2 (`hr-write-boundary-sentinel-sweep-all-write-sites` + `wg-defer-only-after-inline-triage`): fold the identical expression-scoped allowlist fix + mutants into `tests/scripts/test-git-data-root-token-census.sh` in this PR. |
| "Narrow, or keep once fixed, three texts: G8e comment, G8h's 'Any other site reds', and `scripts/lib/doppler-read.sh`'s 'G8h keeps the broad Doppler token out of every non-loader step'" | Even after G1e is fixed, `scripts/lib/doppler-read.sh`'s `run` comment still overclaims because G8h permits three non-loader shapes (`mint`, `pass`, `present`) and relies on G1e for dynamic access; G8h's comment also still claims `soleur-infra-privileged/prd` holds "the broad R2 copies" (deleted by R2-O4 on 2026-12-10, recorded in `ADR-241` and `scripts/lib/doppler-read.sh`). | Per CTO ruling T3: update all three claim texts accurately (`G8e` comment, `G8h` comment + check message, `scripts/lib/doppler-read.sh` comment) and remove the stale broad-R2-copies phrase from the `G8h` comment block. |

## Research Insights

**Premise Validation.**

- `#13832` is OPEN (`priority/p2-medium`, `domain/engineering`, `type/security`, `meta/machinery`).
- Cited references verified live via `gh issue view`: `#13788` is MERGED (originating PR whose review round 2 surfaced `#13832`), `#13199` is OPEN (R2 bucket migration), `#13790` is OPEN (`DOPPLER_TOKEN_TF` isolation follow-up), `#13201` is OPEN (epic: close legacy Cloudflare account).
- `collision-precheck.sh 13832` returned `prs=14022 foreign=none`; PR `#14022` is this branch's own draft PR (`WIP: feat-one-shot-13832-g1e-secrets-star`, verified via `gh pr view 14022`). No foreign collision.
- `ADR-241` (`knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`) D8 establishes the Guard 1 tier census (including `secrets[<expr>]`, `toJSON(secrets)`, and `secrets: inherit`) and does not reject expression-scoped non-static `secrets` enforcement; its 2026-12-10 amendment confirms R2-O4 deleted `CF_API_TOKEN_R2` and `CF_API_TOKEN_R2_SOLEUR` from `soleur-infra-privileged/prd`. No ADR conflict.
- Verified via `git grep` across `tests/`, `scripts/`, `.github/`, `plugins/`: zero external tests grep the three claim text phrases, and no third Tier-B census duplicates `DYNAMIC` (`plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh:410` is an unrelated single-workflow probe test).

**Property List (Phase 0.6b).**

- **P1:** Any GitHub Actions `${{ ... }}` expression or bare `if:` value (in any YAML string key or value across `.github/workflows/*.{yml,yaml}` and `.github/actions/**/*.{yml,yaml}`) containing a standalone `secrets` context reference not immediately followed by an ASCII-space-only static `.NAME` dereference — including `secrets.*`, `secrets . *`, `secrets\n.\nNAME`, `join(secrets.*, ' ')`, `toJSON(secrets.*)`, `secrets[...]`, `toJSON(secrets)`, `toJSON((secrets))`, `format('{0}', secrets)`, and bare `${{ secrets }}` — drives both `G1e` and `G3g` RED.
- **P2:** Non-expression prose (shell comments and `echo` messages citing `secrets.*` outside `${{ ... }}` and `if:`) does NOT false-red `G1e` or `G3g` on the live `.github/` tree or synthetic control fixtures.
- **P3:** `G1e` and `G3g` fail closed on an empty scan set (`len(docs) == 0` / `len(files) == 0`) or YAML parse errors (`parse_err`), with distinct labeled detail fields (`unparsed=[...]`, `dynamic=[...]`, `0 files scanned`) preventing vacuous green passes and false kills.
- **P4:** Census mutation suites include `join(secrets.*, ' ')` and `toJSON(secrets.*)` (plus spacing/case, wrapped `toJSON`, `}}`-in-string, unterminated `${{`, bare `if:`, YAML key, multiline newline-dot, broken-YAML `parse_err`, empty-scan, and prose must-PASS controls) that drive `G1e` / `G3g` RED for the verified cause (or GREEN for controls), with `MUTANT_FLOOR` and `FLOOR` pinned to the exact new counts.
- **P5:** The three claim texts named in `#13832` (`G8e` comment, `G8h` comment/message, and `scripts/lib/doppler-read.sh` `run` comment) accurately state the `G8h` + `G1e` division of labor and allowed non-loader shapes without stale or overbroad claims.

**Cut List (Phase 0.6b).**

- Rewriting 14 prose comments / `echo` error messages across 6 live `.github/` workflow and action files → P2 → already solved at the scanner boundary by expression-scoping `G1e`/`G3g` (avoids editing live workflows and preserves operator messages).
- Stripping single-quoted string literals inside `${{ ... }}` before applying `DYNAMIC` → P2 → cut: 0 hits on all 125 live `.github/` files without stripping, and omitting string stripping guarantees an unmatched quote inside `${{ ... }}` can never swallow a subsequent `secrets.*`.
- Adding a new census row (bumping `CENSUS_ROWS` from 61 to 62) → P1 → cut: tightening `G1e` in place keeps `CENSUS_ROWS=61` and preserves every downstream consumer of the `G1e:` prefix.
- Extracting a shared `tests/scripts/lib/*.py` module for `ipt.py` and `g3.py` → P1 → cut: both census scripts are self-contained heredoc-Python suites with zero local imports; ~25 lines inline in each keeps them standalone with no `sys.path` coupling.

**Relevant Files.**

- `tests/scripts/test-infra-privileged-tier-census.sh` — `DYNAMIC` constant (`:353`), `_G8StrLoader`/`raw_doc` cache (`:2611-2626`), `G1e` check (`:763-765`), `G8e` comment (`:3059-3060`), `G8h` comment + check (`:3201-3222`, `:3271-3274`), `tierb-mapping.yml` fixture (`:3704-3720`), `g1-5-tojson-secrets` mutant (`:4779-4784`), `g8_cause` helper (`:6174-6184`, to be hoisted above the mutation block), `MUTANT_FLOOR` (`269`), `FLOOR` (`663`), `CENSUS_ROWS` (`61`).
- `tests/scripts/test-git-data-root-token-census.sh` — verbatim duplicate `DYNAMIC` constant (`:89`), `G3g` check (`:151`), `H3a..H3c` harness controls (`:184-197`), `g3-dynamic-spaced` mutant (`:282-288`), `MUTANT_FLOOR` (`9`), `FLOOR` (`29`).
- `scripts/lib/doppler-read.sh` — `run)` arm comment citing `G8h` (`:204-205`).
- `scripts/lib/doppler-read.test.sh` — behavioral suite for `doppler-read.sh` (does not grep comments).
- `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` — registers both census suites in the `scripts` group.
- Repo-global meta-guards: `scripts/guard-vacuity-floor.test.sh` (sweeps `*.test.sh`), `plugins/soleur/test/fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`.

**Learnings Applied.**

- `2026-10-15-a-guard-vocabulary-widened-and-its-census-did-not-and-prose-was-scoped-narrower-than-its-claims.md`: GitHub Actions context, property, and function names are case-insensitive (`SECRETS`, `toJson`), accept whitespace around `.` and `[`, and bare `if:` fields evaluate expressions without `${{ }}`. Walk the whole parsed YAML document.
- `2026-11-07-a-guard-must-equal-the-platforms-own-reader-not-yaml-semantics.md`: Match `actions/runner` `TemplateReader.cs` semantics — YAML mapping keys are compared case-insensitively (`isinstance(key, str) and key.lower() == "if"`).
- `2026-12-06-the-opt-in-was-tested-at-both-ends-and-the-env-binding-between-them-was-not.md`: Disable YAML 1.1 boolean implicit resolution (`_G8StrLoader` / `_G3StrLoader`) so unquoted scalars remain raw strings.
- `2026-12-09-hand-picked-suites-missed-three-readers-of-the-loader-prose.md` (from PR `#13788`, which filed `#13832`): Always run `scripts/test-all.sh --affected` plus repo-global ratchets (`guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`); never pipe a producer into `grep -q` (scan TSV files directly with `awk` or `grep -qP`); always call `assert_fixture_dir` before writing to any fixture directory.
- `2026-10-09-a-verdict-file-outlives-the-run-it-describes-and-a-floor-comment-narrates-the-wrong-delta.md` & `2026-12-02-an-elif-floor-is-not-a-constructible-vacuity-mutant.md`: Keep literal `MUTANT_FLOOR` / `FLOOR` directly above standalone multi-line `if` blocks, recompute exact counts on the merged tree, and match the delta comment to `git diff`.
- `2026-10-10-a-negative-row-passed-for-the-wrong-reason-four-times-in-the-guard-built-to-contain-mutants.md`: Assert specific labeled cause strings (`dynamic=['...']` vs `unparsed=['...']` vs `0 files scanned`) on mutants so a YAML syntax error or unrelated row failure never passes as a kill.

**External Research (GitHub Actions `DTExpressions2`).**

GitHub Actions' expression engine (`actions/runner`, `GitHub.DistributedTask.Expressions2`) evaluates `${{ ... }}` template expressions across workflow/action strings (with single-quoted string literals `'...'` escaping quotes exclusively via `''` — never `\` — so `'}}'` does not terminate `${{ ... }}`), evaluates job/step `if:` values as expressions even without `${{ ... }}`, compares YAML keys and context/function identifiers case-insensitively, permits whitespace (including newlines/tabs) around `.` and `[`, and supports object/array wildcard filters (`.*`) plus bracket indexing (`[...]`) and whole-context serialization (`toJSON(secrets)`, `join(secrets.*, ' ')`, `toJSON(secrets.*)`, `toJSON((secrets))`).

**Functional Overlap Note (Phase 1.5b).** This fix modifies internal repo-specific Tier-B credential census tests and a repo-internal shell comment; no community skill/agent overlap applies.

## Decisions

All technical forks were ruled by `soleur:engineering:cto` (recorded in `knowledge-base/project/specs/feat-one-shot-13832-g1e-secrets-star/decision-challenges.md`, alongside plan-review taste notes):

- **T1 — G1e detection mechanism:** Ruled by CTO agent, 2026-12-11: **Option A — expression-scoped non-static `secrets` allowlist over `raw_doc(rel, text)`** (hoisting `_G8StrLoader`/`raw_doc` above `G1e`, refined in deepen-plan with ASCII-space-only lookahead ` *\. *` per Security S1) — closes `secrets.*`, `secrets[...]`, `secrets\n.\nNAME`, `toJSON(secrets)`, `toJSON((secrets))`, `format('{0}', secrets)`, bare `${{ secrets }}`, `}}`-in-string, unterminated `${{`, YAML-key expressions, and case-insensitive bare `if:` without false-redding the 14 live prose/comment `secrets.*` lines in 6 `.github/` files.
- **T2 — Sibling census `tests/scripts/test-git-data-root-token-census.sh` (`G3g`):** Ruled by CTO agent, 2026-12-11: **Option B — fold the `G3g` fix and mutants into this same PR** — `test-git-data-root-token-census.sh` carries the verbatim duplicate `DYNAMIC` regex protecting `DOPPLER_TOKEN_GIT_DATA_ROOT`, and `hr-write-boundary-sentinel-sweep-all-write-sites` + `wg-defer-only-after-inline-triage` require closing sibling sites of the same broken sentinel inline.
- **T3 — Claim texts named in `#13832`:** Ruled by CTO agent, 2026-12-11: **Update all three claim sites (`G8e` comment, `G8h` comment + check message, `scripts/lib/doppler-read.sh` `run` comment) AND fix the stale broad-R2-copies phrase in the `G8h` comment** — ensures none of the texts overclaims or contradicts R2-O4's 2026-12-10 deletion of broad R2 copies, using content anchors rather than line numbers (`cq-cite-content-anchor-not-line-number`).
- **T4 — `Brand-survival threshold`:** Ruled by CTO agent, 2026-12-11: **Option A — `none` with explicit `threshold: none, reason: ...` scope-out bullet** — `scripts/lib/doppler-read.sh` receives a comment-only edit (zero executable diff) and the census changes modify static CI verification tests only (`meta/machinery`). Ruling voids automatically if any executable line in `scripts/lib/doppler-read.sh` or any `.github/` workflow/action file is modified.

## Problem Statement / Motivation

In `tests/scripts/test-infra-privileged-tier-census.sh`, `G8c`/`G8d` withhold `DOPPLER_TOKEN_TF` from jobs that do not opt in, `G8e` restricts `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` to the three R2 jobs, and `G8h` restricts named `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` bindings to four reviewed shapes. All three rely on `G1e` to block dynamic secret access that would bypass name-based inspection.

Because `G1e`'s `DYNAMIC` regex currently matches only `tojson\s*\(\s*secrets\s*\)|secrets\s*\[`, a step in any job bound to `infra-privileged` (or `web-platform-infra-apply`, which holds `DOPPLER_TOKEN_GIT_DATA_ROOT` guarded by the identical `DYNAMIC` regex in `G3g`) can write `${{ join(secrets.*, ' ') }}`, `${{ toJSON(secrets.*) }}`, or `${{ toJSON((secrets)) }}` and receive every secret in that environment while both censuses stay green.

## Proposed Solution

Replace the denylist `DYNAMIC` regex in both `tests/scripts/test-infra-privileged-tier-census.sh` (`G1e`) and `tests/scripts/test-git-data-root-token-census.sh` (`G3g`) with a shared structural design:

1. Parse YAML using the bool-disabled `SafeLoader` subclass (`_G8StrLoader` hoisted above `G1e` in `test-infra-privileged-tier-census.sh` with `raw_doc` recording any `yaml.load` exception into `parse_err`, and `_G3StrLoader` in `test-git-data-root-token-census.sh`).
2. Recursively walk every string **key and value** in the parsed YAML tree (and raw text for non-YAML files under `.github/workflows` or `.github/actions` in `test-git-data-root-token-census.sh`), with explicit `isinstance(k, str)`, `isinstance(key, str)`, and `isinstance(node, str)` guards so non-string YAML scalars (`int`, `float`, `None`, `date`) never crash.
3. Extract every `${{ ... }}` expression span with `extract_gha_exprs(s)` — a single-pass scanner that tracks GHA single-quoted strings (`'...'` with `''` escaped quotes only; **never** backslash escapes) so `'}}'` inside a string literal cannot close `${{ ... }}` early, and fails closed by capturing to end-of-string on any unterminated `${{`.
4. For any mapping entry whose key satisfies `isinstance(key, str) and key.lower() == "if"` (matching `actions/runner`'s case-insensitive `TemplateReader.cs`), short-circuit and scan the full string value directly with `DYNAMIC.search(node)` (which is a strict superset of scanning extracted `${{ ... }}` spans and covers bare `if:` plus mixed `if: ${{ true }} && secrets.*` forms).
5. Inside every extracted expression (without stripping single-quoted literals, so an unmatched quote can never hide a trailing `secrets.*`), match:
   ```python
   DYNAMIC = re.compile(
       r"(?<![A-Za-z0-9_.-])secrets(?![A-Za-z0-9_-])(?! *\. *[A-Za-z_][A-Za-z0-9_]*)",
       re.I,
   )
   ```
   Using ASCII spaces only (` *\. *`, not `\s*\.\s*`) guarantees that a multiline `${{ secrets\n.\nNAME }}` or tab-separated `${{ secrets\t.\tNAME }}` — whose `\n`/`\t` `json.dumps` escapes to `\\n`/`\\t`, evading `jdump`-based `SEC_REF` (`G1b`) and `REF` (`G3b`) — cannot slip through as "static".
6. Require `len(docs) >= 1 and not parse_err and not dyn` on `G1e` (and `len(files) >= 1 and not parse_err and not dynamic` on `G3g`), formatting failure detail with distinct labeled tags (`unparsed=[...]`, `dynamic=[...]`, `0 files scanned` — checking `parse_err` before `not docs`/`not files`) so an empty scan set or broken YAML fails closed and cause checks distinguish `dynamic=` from `unparsed=`.
7. Update the three claim texts named in `#13832` (`G8e` comment, `G8h` comment + check message, `scripts/lib/doppler-read.sh` `run` comment) and remove the stale broad-R2-copies phrase from `G8h`'s comment.

### Reference Implementation (Embedded Python in `ipt.py` & `g3.py`)

```python
# Expression-scoped non-static `secrets` allowlist (#13832): inside every GitHub Actions
# `${{ ... }}` expression (parsed with GHA single-quote `''` rules -- never `\` escapes --
# and fail-closed on unterminated `${{`) and every case-insensitive `if:` value, any
# standalone `secrets` context identifier NOT immediately followed by an ASCII-space-only
# static `.NAME` dereference reds this row. Restricting whitespace to ` *` (not `\s*`) closes
# the cross-guard `jdump` newline/tab bypass where `\n`/`\t` becomes `\\n`/`\\t` in JSON.
DYNAMIC = re.compile(
    r"(?<![A-Za-z0-9_.-])secrets(?![A-Za-z0-9_-])(?! *\. *[A-Za-z_][A-Za-z0-9_]*)",
    re.I,
)

def extract_gha_exprs(s):
    """Every `${{ ... }}` expression body in `s`, respecting GHA single-quoted strings
    (where ONLY `''` escapes a quote, never `\\`). Fail-closed: an unterminated `${{`
    extends to end-of-string so nothing hides behind it."""
    exprs = []
    i, n = 0, len(s)
    while i < n:
        j = s.find("${{", i)
        if j < 0:
            break
        k = j + 3
        in_sq = False
        while k < n:
            c = s[k]
            if in_sq:
                if c == "'":
                    if k + 1 < n and s[k + 1] == "'":
                        k += 2
                        continue
                    in_sq = False
                k += 1
            else:
                if c == "'":
                    in_sq = True
                    k += 1
                elif c == "}" and k + 1 < n and s[k + 1] == "}":
                    exprs.append(s[j + 3:k])
                    k += 2
                    break
                else:
                    k += 1
        else:
            exprs.append(s[j + 3:])
        i = k
    return exprs

def has_dynamic_secrets(node, key=None):
    """True if any YAML string key or value in `node` contains a non-static `secrets`
    reference inside a `${{ ... }}` expression or a case-insensitive `if:` value."""
    if isinstance(node, dict):
        for k, v in node.items():
            if isinstance(k, str) and any(DYNAMIC.search(e) for e in extract_gha_exprs(k)):
                return True
            if has_dynamic_secrets(v, k if isinstance(k, str) else None):
                return True
        return False
    if isinstance(node, list):
        return any(has_dynamic_secrets(v, None) for v in node)
    if isinstance(node, str):
        if isinstance(key, str) and key.lower() == "if":
            return bool(DYNAMIC.search(node))
        return any(DYNAMIC.search(e) for e in extract_gha_exprs(node))
    return False
```

## Technical Considerations

- **Performance:** Hoisting `_G8StrLoader` / `raw_doc` above `G1e` reuses the existing `_g8_raw` cache across `G1e`, `raw_steps`, `G8e`, and `G8h` — zero extra YAML parses per file (~125 files). In `test-git-data-root-token-census.sh`, replacing `yaml.safe_load` with `yaml.load(..., Loader=_G3StrLoader)` keeps exactly one parse per file. `DYNAMIC` has no nested quantifiers (linear-time scan, zero ReDoS risk).
- **Security:** Shifts from a bypassable denylist (`toJSON(secrets)` / `secrets[...]`) to an expression-scoped allowlist ("the ONLY permitted reference to the `secrets` context in any expression is an ASCII-space-only static dotted `secrets.<IDENT>`").
- **NFR register assessment:** Reviewed `knowledge-base/engineering/architecture/nfr-register.md` (655 lines). No NFR rows govern CI workflow secret-tier census scripts; nearest entries `NFR-014` (Doppler externalized config) and `NFR-024` (attack prevention) are unaffected/strengthened.
- **ADR/C4 check (Plan Phase 2.10):** No architectural decision changes — this is a bug fix hardening an existing ADR-241 D8 guard. No ADR or C4 edit needed.

### Attack Surface Enumeration (for security fixes)

All ways a GitHub Actions workflow or composite action can read secrets without statically naming `secrets.<IDENT>`:

| Channel / Expression shape | Checked by this fix? | Mechanism / Justification |
|---|---|---|
| `${{ join(secrets.*, ' ') }}`, `${{ toJSON(secrets.*) }}`, `${{ format('{0}', secrets.*) }}`, `${{ secrets.* }}` | **Yes (`G1e`, `G3g`)** | `DYNAMIC` negative lookahead `(?! *\. *[A-Za-z_][A-Za-z0-9_]*)` fails on `*`. |
| Whitespace / case variants: `${{ SECRETS . * }}`, `${{ TOJSON( Secrets ) }}`, `${{ secrets [ 'X' ] }}` | **Yes (`G1e`, `G3g`)** | `re.I` + ` *` inside lookahead; `[` and `)` fail the `.IDENT` lookahead. |
| Multiline / tab-split dot dereference: `${{ secrets\n.\nDOPPLER_TOKEN_WRITE }}`, `${{ secrets\t.\tNAME }}` | **Yes (`G1e`, `G3g`)** | ASCII-space-only ` *` lookahead rejects `\n`/`\r`/`\t` around `.`, closing the `jdump` `\\n`/`\\t` evasion against `G1b`/`G3b`. |
| Wrapped / bare `secrets` object: `${{ toJSON((secrets)) }}`, `${{ toJSON(true && secrets) }}`, `${{ format('{0}', secrets) }}`, `${{ secrets }}` | **Yes (`G1e`, `G3g`)** | Standalone `secrets` not followed by `.IDENT` matches `DYNAMIC`. |
| Computed bracket indexing: `${{ secrets[format('{0}', env.K)] }}`, `${{ secrets['DOPPLER_TOKEN_INFRA_PRIVILEGED'] }}` | **Yes (`G1e`, `G3g`)** | `[` fails `.IDENT` lookahead. |
| Close-brace decoy in single-quoted string: `${{ format('{0} }} {1}', 'a', join(secrets.*, ' ')) }}` (including `''` escaped quotes) | **Yes (`G1e`, `G3g`)** | `extract_gha_exprs` tracks `'...'` with `''` escapes only (never `\`); does not terminate early at `'}}'`. |
| Unterminated `${{` expression: `${{ join(secrets.*, ' ')` | **Yes (`G1e`, `G3g`)** | `extract_gha_exprs` fails closed by returning `s[j + 3:]` to end-of-string. |
| Unmatched single quote trying to hide trailing `secrets.*` inside `${{ ... }}` | **Yes (`G1e`, `G3g`)** | Raw expression body is scanned without stripping `'...'` literals. |
| Bare `if:` expression (any case: `if:`, `IF:`, `If:`, or mixed `if: ${{ true }} && secrets.*`) | **Yes (`G1e`, `G3g`)** | `isinstance(key, str) and key.lower() == "if"` short-circuits and scans full `node` directly with `DYNAMIC`. |
| YAML mapping key containing expression: `"${{ join(secrets.*, '_') }}": x` | **Yes (`G1e`, `G3g`)** | `has_dynamic_secrets` scans every string dict key `k` as well as value `v`. |
| YAML anchors/aliases, merge keys, flow mappings, double-quoted unicode escapes (`"\u0024{{ ... }}"`) | **Yes (`G1e`, `G3g`)** | PyYAML decodes all YAML constructs before `has_dynamic_secrets` walks the tree. |
| Composite actions at any depth under `.github/actions/` | **Yes (`G1e`, `G3g`)** | Both censuses `os.walk` both `workflows/` and `actions/`. |
| `secrets: inherit` on reusable workflow callers | **Already covered** | Enforced repo-wide by `G3f` (`test-git-data-root-token-census.sh`) and on empty-arm jobs by `G1j` (`test-infra-privileged-tier-census.sh`). |
| Static named `secrets.<IDENT>` (ASCII spaces around `.`) | **Already covered** | Visible to `SEC_REF`, `G1b`/`G1c`, `G8e`, `G8h`, and `G3b`..`G3e` (and `g7f-h2` / `g7f-h4` controls remain GREEN). |
| Unparseable YAML file or empty `.github/` scan set | **Yes (`G1e`, `G3g`)** | Both rows require `len(docs/files) >= 1 and not parse_err`, with `raw_doc` recording parse errors into `parse_err`. |
| **Residual (documented, safe fail-closed direction):** `foo . secrets` (whitespace around `.`) or a literal `'secrets'` string inside `${{ ... }}` | Fail-closed (possible false-red, never false-green) | Empirically verified 0 hits across all 125 live `.github/` YAML files and 9 non-YAML files. |

## Files to Edit

1. `tests/scripts/test-infra-privileged-tier-census.sh`
   - Hoist `_G8StrLoader`, `_g8_raw`, and `raw_doc(rel, text)` immediately after the `docs, parse_err` loading loop (above `G1e`), updating `raw_doc` to record any `yaml.load` exception into `parse_err` (deduped) and updating its docstring to include `G1e`.
   - Replace `DYNAMIC` with the ASCII-space-lookahead non-static `secrets` regex and add `extract_gha_exprs(s)` and `has_dynamic_secrets(node, key=None)`.
   - Update `G1e` to scan `raw_doc(rel, text)` via `has_dynamic_secrets`, require `len(docs) >= 1 and not parse_err and not dyn`, format detail with distinct labeled tags (`unparsed=...`, `dynamic=...`, `0 files scanned`), and update the `G1e:` check description.
   - Update the `G8e` comment (`Dynamic/non-static access ... is the G1e limb.`).
   - Update the `G8h` comment (remove stale broad-R2-copies phrase referencing R2-O4/#13623 deletion; narrow `Any other site reds` to `Any other named reference site reds ... (dynamic/non-static secrets access is the G1e limb)`) and the `G8h:` check description (`named secrets.%s references are bound only as ... (dynamic access: G1e)`).
   - Hoist `g8_cause()` from line ~6174 up to the shared helper section (right after `H7b`, before the top-level `{` mutation block) so `g1-5b..m` can call it.
   - Add 10 RED landing mutants (`g1-5b`..`g1-5i`, `g1-5l`, `g1-5m`), 1 empty-scan reuse (`g1-5j`, 0 landings), and 1 prose must-PASS control (`g1-5k`, 1 landing via `mutate`) — 12 rows / 11 landings / 34 assertions total — right after `g1-5-tojson-secrets`, with `g8_cause` asserting exact labeled cause (`dynamic=[...]`, `unparsed=[...]`, `0 files scanned`) on every RED mutant, `assert_fixture_dir` on every copy, and file-direct `awk` on `g1-5k`.
   - Raise `MUTANT_FLOOR` from `269` to `280` (+11 landings) and `FLOOR` from `663` to `697` (+34 assertions), updating both delta comments accurately.
2. `tests/scripts/test-git-data-root-token-census.sh`
   - Add `_G3StrLoader(yaml.SafeLoader)` (dropping only `tag:yaml.org,2002:bool`), replace `DYNAMIC` with the identical ASCII-space-lookahead regex, and add `extract_gha_exprs(s)` and `has_dynamic_secrets(node, key=None)`.
   - Update YAML parsing in `g3.py` to use `_G3StrLoader`, scan YAML docs via `has_dynamic_secrets`, scan non-YAML files via `extract_gha_exprs(text)`, require `len(files) >= 1 and not parse_err and not dynamic` on `G3g`, and format detail with distinct labeled tags (`unparsed=...`, `dynamic=...`, `0 files scanned`).
   - Update header comment and `G3g:` check description.
   - Add harness rows `H3d` (prose `secrets.*` inside `run: |` stays `ok` on `G3g:`) and `H3e` (empty scan `$T/g3e.tsv` matches `^FAIL\tG3g:.*0 files scanned` on the same line), plus 5 RED mutants (`g3-dynamic-join-secrets-star`, `g3-dynamic-tojson-secrets-star`, `g3-dynamic-bare-if-secrets-star`, `g3-dynamic-unparseable-yaml` with `unparsed=` cause check, and `g3-dynamic-newline-dot`).
   - Raise `MUTANT_FLOOR` from `9` to `14` (+5 landings) and `FLOOR` from `29` to `42` (+2 harness + 11 mutant assertions = +13), updating the delta comments.
3. `scripts/lib/doppler-read.sh`
   - Comment-only edit in the `run)` arm (zero executable lines changed): update `# CI guard is census G8h, which keeps the broad Doppler token out of every non-loader step.` to `# CI guard is census G8h + G1e, which confine named and dynamic bindings of the broad Doppler token to the loader and G8h's reviewed non-loader shapes (mint broad shape, local workflow_call pass-through, presence boolean).`

## Files to Create

None (beyond this feature's planning artifacts under `knowledge-base/project/plans/` and `knowledge-base/project/specs/feat-one-shot-13832-g1e-secrets-star/`).

## Open Code-Review Overlap

None. Verified via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` piped to standalone `jq --arg path` across all three planned file paths (`tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/test-git-data-root-token-census.sh`, `scripts/lib/doppler-read.sh`).

## Implementation Phases

### Phase 1: Tighten `G1e`, claim texts, and mutation matrix in `tests/scripts/test-infra-privileged-tier-census.sh`

1. **RED first (verify current blind spot):** Confirm against pristine `ipt.py` that `ALL: ${{ join(secrets.*, ' ') }}` and `ALL: ${{ toJSON(secrets.*) }}` in `tierb-mapping.yml` leave `G1e:` GREEN before the fix.
2. **Hoist `_G8StrLoader` / `raw_doc`:** Move `_G8StrLoader`, `_g8_raw`, and `raw_doc(rel, text)` immediately after the `docs, parse_err` loading loop; update `raw_doc` so any `yaml.load` exception appends `rel` to `parse_err` (if not already present) rather than silently swallowing it, and update `raw_doc`'s docstring to include `G1e`.
3. **Implement expression-scoped non-static `secrets` allowlist:** Replace `DYNAMIC` with the ASCII-space-lookahead regex (`re.compile(r"(?<![A-Za-z0-9_.-])secrets(?![A-Za-z0-9_-])(?! *\. *[A-Za-z_][A-Za-z0-9_]*)", re.I)`), add `extract_gha_exprs(s)` and `has_dynamic_secrets(node, key=None)`, and update `G1e` to require `len(docs) >= 1 and not parse_err and not dyn` with distinct labeled detail (`unparsed=...`, `dynamic=...`, `0 files scanned` — checking `parse_err` before `not docs`).
4. **Update `G8e` and `G8h` claim texts:** Update the `G8e` comment, the `G8h` comment (removing the stale broad-R2-copies phrase referencing R2-O4/#13623 and narrowing `Any other site reds` to named references), and the `G8h:` check text per CTO T3 (no line numbers in comments).
5. **Hoist `g8_cause()`:** Move `g8_cause()` from its current position before the G8d composite rows up to the shared helper section right after `H7b` (before the top-level `{` mutation block).
6. **Add the full `G1e` mutant + control battery (`g1-5b`..`g1-5m`, 11 landings, 34 assertions) right after `g1-5-tojson-secrets`:**
   - `g1-5b-join-secrets-star`: `mutate` `tierb-mapping.yml` (anchor `/^          DOPPLER_TOKEN:/a\`, diff=1) inserting `ALL: ${{ join(secrets.*, ' ') }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`. (+1 landing, +3 assertions)
   - `g1-5c-tojson-secrets-star`: `mutate` `tierb-mapping.yml` (anchor `/^          DOPPLER_TOKEN:/a\`, diff=1) inserting `ALL: ${{ toJSON(secrets.*) }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`. (+1 landing, +3 assertions)
   - `g1-5d-secrets-star-spaced-upper`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-star-spaced.yml` (sorts after compliant fixtures) with `ALL: ${{ join( SECRETS . * , ' ' ) }}` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-star-spaced.yml']"`. (+1 landing, +3 assertions)
   - `g1-5e-wrapped-tojson-secrets`: `mutate` `tierb-mapping.yml` (anchor `/^          DOPPLER_TOKEN:/a\`, diff=1) inserting `ALL: ${{ toJSON((secrets)) }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`. (+1 landing, +3 assertions)
   - `g1-5f-braces-in-quoted-string`: `mutate` `tierb-mapping.yml` (anchor `/^          DOPPLER_TOKEN:/a\`, diff=1) inserting `ALL: ${{ format('{0} }} {1}', 'a', join(secrets.*, ' ')) }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`. (+1 landing, +3 assertions)
   - `g1-5g-unterminated-expr`: `mutate` `tierb-mapping.yml` (anchor `/^          DOPPLER_TOKEN:/a\`, diff=1) inserting `ALL: ${{ join(secrets.*, ' ')` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`. (+1 landing, +3 assertions)
   - `g1-5h-bare-if-secrets-star`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-if.yml` with step `IF: secrets.* != ''` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-if.yml']"`. (+1 landing, +3 assertions)
   - `g1-5i-yaml-key-secrets-star`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-key.yml` with step `env:` mapping key `"${{ join(secrets.*, '_') }}": x` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-key.yml']"`. (+1 landing, +3 assertions)
   - `g1-5j-empty-scan`: `mutant_red g1-5j-empty-scan wf_row "$T/empty-gh.tsv" "G1e:"` + `g8_cause g1-5j-empty-scan "$T/empty-gh.tsv" "G1e:" "0 files scanned"` (reuses `$T/empty-gh.tsv`; **no** `MUTANTS_RUN` increment). (+0 landings, +2 assertions)
   - `g1-5k-prose-secrets-star-must-pass`: `mutate` `tierb-mapping.yml` (anchor `$a\          # unlike secrets.*\n          echo "secrets.* not exposed"`, 10-space indent inside `run: |`, diff=2) → assert `G1e:` stays `ok` via file-direct `awk -F'\t' 'index($2, "G1e:") == 1 && $1 == "ok" { f = 1 } END { exit !f }' "$T/mut/g1-5k.tsv"`. (+1 landing, +2 assertions)
   - `g1-5l-unparseable-yaml`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-bad.yml` with broken YAML (`jobs: [`) → `mutant_red` `G1e:` + `g8_cause` `"unparsed=['workflows/zz-g1e-bad.yml']"`. (+1 landing, +3 assertions)
   - `g1-5m-multiline-newline-dot`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-nl.yml` with multiline `env:` value containing `${{ secrets` + newline + `.` + newline + `DOPPLER_TOKEN_WRITE }}` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-nl.yml']"`. (+1 landing, +3 assertions)
7. **Pin floors:** Update `MUTANT_FLOOR=280` (`269 + 11`) and `FLOOR=697` (`663 + 34`) with accurate delta comments matching `git diff`.

### Phase 2: Tighten sibling `G3g` and mutation matrix in `tests/scripts/test-git-data-root-token-census.sh`

1. Add `_G3StrLoader(yaml.SafeLoader)` (bool resolver dropped), `DYNAMIC` (ASCII-space-lookahead regex), `extract_gha_exprs(s)`, and `has_dynamic_secrets(node, key=None)`.
2. Switch YAML parsing in `g3.py` to `yaml.load(text, Loader=_G3StrLoader)`, evaluate `has_dynamic_secrets(doc)` for YAML and `any(DYNAMIC.search(e) for e in extract_gha_exprs(text))` for non-YAML files, require `len(files) >= 1 and not parse_err and not dynamic` on `G3g`, and emit distinct labeled detail (`unparsed=...`, `dynamic=...`, `0 files scanned`).
3. Update header comment and `G3g:` check text.
4. Add harness rows `H3d` (standalone `zz-prose-star.yml` with 10-space-indented `# unlike secrets.*` and `echo "secrets.* not exposed"` inside `run: |`, asserting `grep -qP '^ok\tG3g:'`) and `H3e` (reusing `$T/g3e.tsv`, asserting `grep -qP '^FAIL\tG3g:.*0 files scanned' "$T/g3e.tsv"` on the same line). (+0 landings, +2 assertions)
5. Add 5 RED mutants using `cat > ... <<'EOF'` + `fixture_written`:
   - `g3-dynamic-join-secrets-star` (`zz-dynamic-join-star.yml`, `ALL: ${{ join(secrets.*, ' ') }}`) → `mutant_red` `G3g:`. (+1 landing, +2 assertions)
   - `g3-dynamic-tojson-secrets-star` (`zz-dynamic-tojson-star.yml`, `ALL: ${{ toJSON(secrets.*) }}`) → `mutant_red` `G3g:`. (+1 landing, +2 assertions)
   - `g3-dynamic-bare-if-secrets-star` (`zz-dynamic-if-star.yml`, `if: secrets.* != ''`) → `mutant_red` `G3g:`. (+1 landing, +2 assertions)
   - `g3-dynamic-unparseable-yaml` (`zz-dynamic-bad.yml`, broken YAML `jobs: [`) → `mutant_red` `G3g:` + `grep -qP '^FAIL\tG3g:.*unparsed='` cause check. (+1 landing, +3 assertions)
   - `g3-dynamic-newline-dot` (`zz-dynamic-nl.yml`, multiline `${{ secrets\n.\ndoppler_token_git_data_root }}`) → `mutant_red` `G3g:`. (+1 landing, +2 assertions)
6. Update `MUTANT_FLOOR=14` (`9 + 5`) and `FLOOR=42` (`29 + 13`) with accurate delta comments.

### Phase 3: Narrow the claim comment in `scripts/lib/doppler-read.sh`

1. Update only the `run)` arm comment in `scripts/lib/doppler-read.sh` per CTO T3; verify `git diff -- scripts/lib/doppler-read.sh` touches only `#` comment lines (zero executable code change).

### Phase 4: Verification Battery

Run all targeted suites and repo-global meta-guards:

1. `bash tests/scripts/test-infra-privileged-tier-census.sh` (expect exit 0, 697 passed, 0 failed)
2. `bash tests/scripts/test-git-data-root-token-census.sh` (expect exit 0, 42 passed, 0 failed)
3. `bash scripts/lib/doppler-read.test.sh` (expect exit 0)
4. `bash scripts/guard-vacuity-floor.test.sh` (expect exit 0 — validates `scripts/lib/doppler-read.test.sh` and repo-wide `*.test.sh` anti-vacuity closure; note it sweeps `*.test.sh`, not `test-*.sh`)
5. `bash plugins/soleur/test/fixture-relative-assert.test.sh` (expect exit 0 — confirms every fixture write is guarded by `assert_fixture_dir`)
6. `bash .claude/hooks/grep-q-pipe-guard.test.sh` (expect exit 0 — confirms zero `producer | grep -q` introductions)
7. `bash scripts/test-all.sh --affected` (expect exit 0 across every affected suite)

## Alternative Approaches Considered

| Approach | Why rejected |
|---|---|
| Append `\|secrets\s*\.\s*\*` directly to `DYNAMIC` over `jdump(doc)` | False-reds 6 live `.github/` files (14 prose/comment hits) and still misses `toJSON((secrets))`, `format('{0}', secrets)`, and bare `${{ secrets }}` (CTO ruling T1). |
| Expression-scoped denylist (`tojson\|secrets[\|secrets.*`) | Same scanner complexity as the allowlist while leaving `toJSON((secrets))`, `toJSON(true && secrets)`, `format('{0}', secrets)`, and bare `${{ secrets }}` open (CTO ruling T1). |
| Allow `\s*` (including `\n`/`\t`) in `DYNAMIC`'s static-`.NAME` lookahead | Opens a cross-guard bypass: `json.dumps` escapes `\n`/`\t` to `\\n`/`\\t`, evading `jdump`-based `SEC_REF`/`REF` in `G1b`/`G3b` while raw-string `\s*` in `G1e`/`G3g` would treat `secrets\n.\nNAME` as static (Security S1). |
| Defer `tests/scripts/test-git-data-root-token-census.sh` (`G3g`) to a follow-up issue | Violates `hr-write-boundary-sentinel-sweep-all-write-sites` and `wg-defer-only-after-inline-triage` by leaving a verified identical bypass open on `DOPPLER_TOKEN_GIT_DATA_ROOT` (CTO ruling T2). |

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct user-facing artifact; a broken census either causes false CI failures on pull requests or fails to catch a future workflow PR that attempts dynamic secret exfiltration from a Tier-B environment.
- **If this leaks, the user's workflow and source-code infrastructure are exposed via:** A hypothetical future workflow PR on `main` using `secrets.*` to dump `DOPPLER_TOKEN_INFRA_PRIVILEGED` or `DOPPLER_TOKEN_GIT_DATA_ROOT` into an unauthorized step if `G1e`/`G3g` fail to block it — this PR closes that blind spot and introduces no runtime secret handling.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Only static CI census guards and a prose comment in `scripts/lib/doppler-read.sh` change; zero runtime, credential-handling, or user-facing code is modified.

`threshold: none, reason: scripts/lib/doppler-read.sh receives a comment-only wording correction with zero executable change, and the census edits modify static CI verification tests only.`

## Observability

```yaml
liveness_signal:
  what: "CI scripts-group execution of infra-privileged-tier-census (G1e) and git-data-root-token-census (G3g) plus infra-validation workflow trigger"
  cadence: "per-PR, per-merge-group, and per-push to main"
  alert_target: "GitHub Actions required status check (blocks PR merge on FAIL)"
  configured_in: ".github/workflows/ci.yml (scripts job invoking scripts/test-all.sh scripts) and .github/workflows/infra-validation.yml (paths trigger)"

error_reporting:
  destination: "GitHub Actions job log and required check summary (no Sentry DSN — pure CI bash/python test suite)"
  fail_loud: "Prints `FAIL G1e:` / `FAIL G3g:` with labeled cause (`dynamic=[...]`, `unparsed=[...]`, or `0 files scanned`) and exits non-zero, blocking merge"

failure_modes:
  - mode: "A workflow or composite action introduces `secrets.*`, `secrets[...]`, `secrets\\n.\\nNAME`, `toJSON(secrets)`, or any non-static `secrets` expression"
    detection: "G1e and G3g evaluate every `.github/workflows` and `.github/actions` file on every PR and fail loud with `dynamic=[...]`"
    alert_route: "GitHub Actions required check failure on the PR"
  - mode: "Census scans 0 files or encounters unparseable YAML"
    detection: "Both G1e and G3g assert `len(docs/files) >= 1 and not parse_err`, pinned by empty-scan and broken-YAML mutants (`g1-5j`, `g1-5l`, `H3e`, `g3-dynamic-unparseable-yaml`) plus each suite's own `MUTANT_FLOOR`/`FLOOR` anti-vacuity checks"
    alert_route: "GitHub Actions required check failure on the PR"
  - mode: "Prose comment mentioning `secrets.*` outside `${{ ... }}` triggers false-red"
    detection: "Must-PASS controls (`g1-5k-prose-secrets-star-must-pass`, `H3d`) plus live-tree scan of all 125 `.github/` YAML files"
    alert_route: "GitHub Actions required check failure on the PR"

logs:
  where: "GitHub Actions workflow run logs (stdout verdict table + stderr `IPT_FILES_SCANNED` diagnostic)"
  retention: "GitHub Actions default 90-day log retention"

discoverability_test:
  command: grep -n 'infra-privileged-tier-census' .github/workflows/infra-validation.yml
  expected_output: infra-privileged-tier-census
```

## Guard Contract

### Guard 1 — Tier-B census `G1e` non-static `secrets` expression guard

**Property.** No workflow or composite action under `.github/workflows/` or `.github/actions/` may reference the GitHub Actions `secrets` context inside any `${{ ... }}` expression or case-insensitive `if:` value except via an ASCII-space-only static dotted `secrets.<IDENT>` lookup.

**Assembly.** The single filesystem walk of `$GHDIR/workflows` and `$GHDIR/actions` (`*.yml`, `*.yaml`) in `tests/scripts/test-infra-privileged-tier-census.sh` (`ipt.py`), parsed once through `_G8StrLoader` (`raw_doc`, recording exceptions into `parse_err`) and checked against `parse_err` + `len(docs) >= 1`, feeding `has_dynamic_secrets(node, key)` which recursively visits every YAML string mapping key and value and applies `DYNAMIC` across every `extract_gha_exprs(s)` span plus every case-insensitive `if:` value.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `ALL: ${{ join(secrets.*, ' ') }}` to a Tier-B job step `env:` (`g1-5b-join-secrets-star`) | RED (`G1e:`, `dynamic=`) |
| 2 | Add `ALL: ${{ toJSON(secrets.*) }}` to a Tier-B job step `env:` (`g1-5c-tojson-secrets-star`) | RED (`G1e:`, `dynamic=`) |
| 3 | Drive `ipt.py` against an empty `.github/` tree with 0 workflows/actions (`g1-5j-empty-scan` — own-dispatch anti-vacuity) | RED (`G1e:`, `0 files scanned`) |
| 4 | Add a second workflow file sorting after compliant fixtures using `ALL: ${{ join( SECRETS . * , ' ' ) }}` (`g1-5d-secrets-star-spaced-upper` — second member after compliant first, plus case/whitespace) | RED (`G1e:`, `dynamic=`) |
| 5 | Add `ALL: ${{ toJSON((secrets)) }}` to a Tier-B job step `env:` (`g1-5e-wrapped-tojson-secrets` — parenthesized whole-context bypass) | RED (`G1e:`, `dynamic=`) |
| 6 | Add `ALL: ${{ format('{0} }} {1}', 'a', join(secrets.*, ' ')) }}` (`g1-5f-braces-in-quoted-string`) and unterminated `ALL: ${{ join(secrets.*, ' ')` (`g1-5g-unterminated-expr`) | RED (`G1e:`, `dynamic=`) |
| 7 | Add bare `IF: secrets.* != ''` (`g1-5h-bare-if-secrets-star`) and YAML mapping key `"${{ join(secrets.*, '_') }}": x` (`g1-5i-yaml-key-secrets-star`) | RED (`G1e:`, `dynamic=`) |
| 8 | Add broken YAML `jobs: [` (`g1-5l-unparseable-yaml`) and multiline `${{ secrets\n.\nDOPPLER_TOKEN_WRITE }}` (`g1-5m-multiline-newline-dot`) | RED (`G1e:`, `unparsed=` / `dynamic=`) |

### Guard 2 — Git-data root-token census `G3g` non-static `secrets` expression guard

**Property.** No file under `.github/workflows/` or `.github/actions/` may reference the GitHub Actions `secrets` context inside any `${{ ... }}` expression or case-insensitive `if:` value except via an ASCII-space-only static dotted `secrets.<IDENT>` lookup.

**Assembly.** The single filesystem walk of `$GHDIR/workflows` and `$GHDIR/actions` in `tests/scripts/test-git-data-root-token-census.sh` (`g3.py`), parsing every `.yml`/`.yaml` file through `_G3StrLoader` into `has_dynamic_secrets(doc)` and scanning every non-YAML file through `extract_gha_exprs(text)`, gated on `len(files) >= 1 and not parse_err and not dynamic`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a workflow file `zz-dynamic-join-star.yml` sorting after compliant workflows with `ALL: ${{ join(secrets.*, ' ') }}` (`g3-dynamic-join-secrets-star` — second member after compliant first) | RED (`G3g:`, `dynamic=`) |
| 2 | Add a workflow file `zz-dynamic-tojson-star.yml` with `ALL: ${{ toJSON(secrets.*) }}` (`g3-dynamic-tojson-secrets-star`) | RED (`G3g:`, `dynamic=`) |
| 3 | Drive `g3.py` against an empty `.github/` tree `$T/gh-empty` (`H3e` — own-dispatch anti-vacuity) | RED (`G3g:`, `0 files scanned`) |
| 4 | Add `zz-dynamic-if-star.yml` (`if: secrets.* != ''`), `zz-dynamic-bad.yml` (`jobs: [`), and `zz-dynamic-nl.yml` (multiline `secrets\n.\ndoppler_token_git_data_root`) | RED (`G3g:`, `dynamic=` / `unparsed=`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13832] Add `\|secrets\\s*\\.\\s*\\*` to `DYNAMIC`." / "[brief] Fix DYNAMIC in tests/scripts/test-infra-privileged-tier-census.sh to match GitHub's secrets.* object filter (and any equivalent object-filter bypasses if discovered)" | Phase 1 (steps 2–3), `Files to Edit` #1 | mapped |
| 2 | "[issue #13832] Add census mutants `join(secrets.*, ' ')` and `toJSON(secrets.*)` that must red G1e." | Phase 1 (steps 5–6: `g1-5b-join-secrets-star`, `g1-5c-tojson-secrets-star`, plus edge-case mutants & controls) | mapped |
| 3 | "[issue #13832] Narrow, or keep once fixed, three texts that currently claim more: the G8e comment (\"Dynamic access is the G1e limb\"), G8h's \"Any other site reds\", and `scripts/lib/doppler-read.sh`'s \"G8h keeps the broad Doppler token out of every non-loader step\"." | Phase 1 (step 4), Phase 3, `Files to Edit` #1 & #3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `tests/scripts/test-infra-privileged-tier-census.sh` — `G1e` expression-scoped non-static `secrets` allowlist + hoisted `_G8StrLoader`/`raw_doc` | Ask 1: "Fix DYNAMIC in tests/scripts/test-infra-privileged-tier-census.sh to match GitHub's secrets.* object filter (and any equivalent object-filter bypasses if discovered)" | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` — hoisted `g8_cause`, `g1-5b`..`g1-5m` mutants/controls + `MUTANT_FLOOR`/`FLOOR` bumps | Ask 2: "Add census mutants `join(secrets.*, ' ')` and `toJSON(secrets.*)` that must red G1e." | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` — `G8e` & `G8h` comment/message updates (incl. stale R2-copies phrase in `G8h` comment) | Ask 3: "Narrow, or keep once fixed, three texts that currently claim more: the G8e comment (\"Dynamic access is the G1e limb\"), G8h's \"Any other site reds\"" | asked |
| `scripts/lib/doppler-read.sh` — `run)` arm comment update | Ask 3: "and `scripts/lib/doppler-read.sh`'s \"G8h keeps the broad Doppler token out of every non-loader step\"" | asked |
| `tests/scripts/test-git-data-root-token-census.sh` — sibling `G3g` expression-scoped allowlist + mutants + `MUTANT_FLOOR`/`FLOOR` bumps | — | inferred — justification: verbatim duplicate `DYNAMIC` sentinel protecting `DOPPLER_TOKEN_GIT_DATA_ROOT`; ruled in-scope by CTO agent (T2, 2026-12-11) per `hr-write-boundary-sentinel-sweep-all-write-sites` and `wg-defer-only-after-inline-triage` |

### Split Assessment

- Subsystems touched: 2 — `tests`, `scripts`
- Planned files: 3 | Estimated changed lines: ~240
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (`G1e` catches `secrets.*` and all non-static `secrets` expressions):** `tests/scripts/test-infra-privileged-tier-census.sh` hoists `_G8StrLoader`/`raw_doc` above `G1e` (recording parse errors into `parse_err`) and enforces `has_dynamic_secrets` (with `isinstance` type guards, ASCII-space-only lookahead ` *\. *`, quote-aware fail-closed `extract_gha_exprs`, and case-insensitive `if:` short-circuit) over every YAML string key and value, failing closed on `len(docs) == 0` or non-empty `parse_err` with labeled detail (`unparsed=`, `dynamic=`, `0 files scanned`). Verified by `bash tests/scripts/test-infra-privileged-tier-census.sh` exiting 0 with `CENSUS_ROWS=61`.
- [ ] **AC2 (`G1e` mutants and must-PASS control):** `tests/scripts/test-infra-privileged-tier-census.sh` hoists `g8_cause()` above the mutation block and includes mutants `g1-5b-join-secrets-star` (`join(secrets.*, ' ')`) and `g1-5c-tojson-secrets-star` (`toJSON(secrets.*)`) plus `g1-5d`..`g1-5m` (spacing/case second-member, `toJSON((secrets))`, `}}`-in-string, unterminated `${{`, bare `IF:`, YAML key, empty-scan dispatch, prose `secrets.*` must-PASS control via file-direct `awk`, broken YAML `parse_err`, and multiline `secrets\n.\nNAME`), with `g8_cause` asserting exact labeled cause on every RED mutant, `MUTANT_FLOOR=280`, and `FLOOR=697`.
- [ ] **AC3 (Sibling `G3g` hardened in lockstep):** `tests/scripts/test-git-data-root-token-census.sh` uses `_G3StrLoader`, ASCII-space-lookahead `DYNAMIC`, `extract_gha_exprs`, and `has_dynamic_secrets` (with `len(files) >= 1 and not parse_err and not dynamic` and labeled detail), includes `H3d` (prose must-PASS), `H3e` (same-line `^FAIL\tG3g:.*0 files scanned`), and 5 mutants (`g3-dynamic-join-secrets-star`, `g3-dynamic-tojson-secrets-star`, `g3-dynamic-bare-if-secrets-star`, `g3-dynamic-unparseable-yaml` with `unparsed=` cause check, `g3-dynamic-newline-dot`), with `MUTANT_FLOOR=14` and `FLOOR=42`. Verified by `bash tests/scripts/test-git-data-root-token-census.sh` exiting 0.
- [ ] **AC4 (Three `#13832` claim texts + stale `G8h` R2 phrase accurate):**
  - `tests/scripts/test-infra-privileged-tier-census.sh` `G8e` comment names `secrets.*` and non-static `secrets` expressions as the `G1e` limb.
  - `tests/scripts/test-infra-privileged-tier-census.sh` `G8h` comment removes the stale "and the broad R2 copies" claim (noting R2-O4/#13623 deletion) and narrows `Any other site reds` to named reference sites (citing `G1e` for dynamic access); `G8h:` check text states `named secrets.%s references ... (dynamic access: G1e)`.
  - `scripts/lib/doppler-read.sh` `run)` comment names `G8h + G1e` and G8h's reviewed non-loader shapes (`mint`, `pass`, `present`), and `git diff -- scripts/lib/doppler-read.sh` contains only `#` comment lines (zero executable code change).
- [ ] **AC5 (No regressions across meta-guards and affected battery):** `bash scripts/lib/doppler-read.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, and `bash scripts/test-all.sh --affected` all exit 0.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Reviewed by `soleur:engineering:cto` across four binding technical rulings (T1–T4). Ruled in favor of an expression-scoped non-static `secrets` allowlist over `raw_doc` (eliminating both the 14-hit live prose false-positive trap and residual denylist bypasses like `toJSON((secrets))` / `format('{0}', secrets)`), folding the verbatim duplicate `G3g` sentinel in `tests/scripts/test-git-data-root-token-census.sh` inline, updating all three `#13832` claim sites plus the stale broad-R2-copies statement in `G8h`'s comment, and setting `brand_survival_threshold: none` with a Check 6 scope-out bullet for the comment-only edit in `scripts/lib/doppler-read.sh`.

Marketing, Operations, Product, Legal, Sales, Finance, and Support were assessed against `brainstorm-domain-config.md` and found not relevant (no user-facing UI, copy, vendor/ops workflow, legal surface, billing, or support impact).

## Test Scenarios

- **[unit] Live-tree cleanliness:** Given the unmodified `.github/workflows/` and `.github/actions/` tree (125 YAML files including 6 files with 14 prose/comment `secrets.*` lines, plus 9 non-YAML files), when `test-infra-privileged-tier-census.sh` and `test-git-data-root-token-census.sh` run, then `G1e:` and `G3g:` both report `ok` with 0 false positives.
- **[unit] Regression — `join(secrets.*, ' ')`:** Given a compliant Tier-B workflow mutated in step `env:` to add `ALL: ${{ join(secrets.*, ' ') }}`, when the census runs, then `G1e:` (and `G3g:` in the git-data census) reports `FAIL` with `dynamic=['...']` naming the mutated workflow file.
- **[unit] Regression — `toJSON(secrets.*)`:** Given a compliant Tier-B workflow mutated in step `env:` to add `ALL: ${{ toJSON(secrets.*) }}`, when the census runs, then `G1e:` (and `G3g:`) reports `FAIL` with `dynamic=['...']` naming the mutated workflow file.
- **[unit] Edge cases — spacing, case, wrapped context, parser/channel escapes, multiline newline-dot:** Given fixtures carrying `join( SECRETS . * , ' ' )` in a second workflow sorting after compliant files, `toJSON((secrets))`, `format('{0} }} {1}', 'a', join(secrets.*, ' '))`, unterminated `${{ join(secrets.*, ' ')`, bare `IF: secrets.* != ''`, YAML key `"${{ join(secrets.*, '_') }}": x`, and multiline `${{ secrets\n.\nDOPPLER_TOKEN_WRITE }}`, when the census runs, then each mutant drives `G1e:` RED with `dynamic=[...]`.
- **[unit] Anti-vacuity dispatch & broken YAML:** Given an empty `.github/` tree (`$T/empty-gh` / `$T/gh-empty`) or a broken YAML file (`jobs: [`), when each census runs, then `G1e:` and `G3g:` both report `FAIL` with `0 files scanned` or `unparsed=[...]`.
- **[unit] Control — non-expression prose stays GREEN:** Given a workflow whose `run: |` block contains 10-space-indented `# unlike secrets.*` and `echo "secrets.* not exposed"` outside `${{ ... }}`, when each census runs, then `G1e:` (`g1-5k`) and `G3g:` (`H3d`) stay `ok`.
- **[integration] Meta-guards and affected battery:** Given the edited census scripts and `scripts/lib/doppler-read.sh` comment, when `doppler-read.test.sh`, `guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, and `scripts/test-all.sh --affected` run, then all exit 0.

## Success Metrics

- Both `G1e` and `G3g` block `secrets.*`, `secrets\n.\nNAME`, and every non-static `secrets` expression across `.github/{workflows,actions}` with 0 live false positives.
- Exact mutant and assertion floors (`MUTANT_FLOOR=280`/`FLOOR=697` and `MUTANT_FLOOR=14`/`FLOOR=42`) pass with 0 failures.
- All three `#13832` claim texts match the implemented guard boundary.

## Dependencies & Risks

- **Risk: `g8_cause` forward-reference failure.** Mitigation: hoist `g8_cause()` above the Guard 1 mutation block before calling it in `g1-5b..m`.
- **Risk: `grep-q-pipe-guard.test.sh` pipe ban.** Mitigation: scan TSV files directly with `awk` or `grep -qP` (zero `producer | grep -q` pipes) and verify with `.claude/hooks/grep-q-pipe-guard.test.sh`.
- **Risk: `fixture-relative-assert.test.sh` unguarded fixture write.** Mitigation: call `assert_fixture_dir "$MUTDIR"` / `assert_fixture_dir "$_gm"` before every write into a mutant directory.
- **Risk: `MUTANT_FLOOR` exact-equality mismatch during implementation.** Mitigation: verify exact diff-line counts (`1` for step `env:` insertions, `2` for `g1-5k` `run:` prose) against pristine fixtures and confirm measured `MUTANTS_RUN` and `_ran` match the pinned floors (`280`/`697` and `14`/`42`).

## References & Research

- Tracking issue: `#13832` (Ref `#13788`, `#13199`, `#13790`, epic `#13201`)
- Architecture decision: `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- Primary targets: `tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/test-git-data-root-token-census.sh`, `scripts/lib/doppler-read.sh`
- Institutional learnings: `knowledge-base/project/learnings/2026-10-15-a-guard-vocabulary-widened-and-its-census-did-not-and-prose-was-scoped-narrower-than-its-claims.md`, `2026-11-07-a-guard-must-equal-the-platforms-own-reader-not-yaml-semantics.md`, `2026-12-09-hand-picked-suites-missed-three-readers-of-the-loader-prose.md`
