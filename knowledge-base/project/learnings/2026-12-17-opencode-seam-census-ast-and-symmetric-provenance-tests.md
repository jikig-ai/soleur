---
module: OpenCode web-platform platform seams (#14225)
date: 2026-12-17
problem_type: test_failure
component: testing_framework
symptoms:
  - "First review fixes passed targeted suites, but the ForTest/registry census own-dispatch control only regex-tested a literal string and never drove the walker"
  - "Conversation wrapper provenance was covered only through a pure helper test while the routine wrapper captured its actual lookup arguments"
  - "Interface source-slice checks could miss optional `selection?`/`evidence?` fields, merged interface declarations, and heritage members"
  - "Direct-adapter and registry-channel censuses omitted `lib/` and root production TS files despite a claim over all production roots"
root_cause: missing_validation
resolution_type: test_fix
severity: medium
tags: [opencode, guard-contract, census, ast, planted-fixture, symmetric-tests, structural-enumeration, review-fix-round]
---

# Learning: exercise the census walker and pin both halves of a symmetric wrapper guard

## Problem

The #14225 hardening solved the production seam class, and its first review-fix commit made the
targeted suites green — yet the fix round found that several guard tests could stay green while
the property they named was broken:

- **Vacuous shared-census control.** The `opencode-production-seams.test.ts` control tested the
  symbol regex against an inline string, never invoking the shared tree walker; a walker that
  skipped every file would leave all five `*ForTest` census assertions green.
- **One-arm wrapper-provenance fix.** The routine wrapper test captured the exact argument
  passed to `resolveReviewedOpencodeEgressEvidence`, but the conversation wrapper only asserted
  the fail-closed error code (which any wrong identity also throws). A wrong workflow/model/data
  class passed.
- **Brace-naive / shallow AST checks.** Interface checks sliced source at the first `}` and
  matched only identifier members; optional fields, merged interface declarations, `extends`
  heritage, or `"selection"` string keys could re-enter the options type without a red test.
- **Root-scope claim mismatch.** Censuses claimed "all production roots" while walking only
  `server/` + `app/` (missing `lib/`, `components/`, `hooks/`, `scripts/`, root TS), and the
  direct-adapter walker missed root-level Next.js config files.

## Solution

- Give every shared census walker a real planted-tree control: write a referencing file, an
  allowed defining file, a `.tsx` nested reference, and a non-`.ts` decoy to a temp tree, then
  feed that tree through the **same** walker/allowlist logic and assert the exact returned paths.
- Pin both halves of a symmetric wrapper pair at runtime: mock the imported evidence lookup and
  dispatch entry (after splitting the lookup into `opencode-egress-evidence.ts`), then assert the
  exact lookup identity, derived workflow/selection, and evidence reaching dispatch for both
  conversation and routine arms.
- Parse interfaces and functions with the TypeScript compiler API: walk all merged interface
  declarations, resolve same-file heritage, read string/computed member names, require an
  implementation body with one non-optional parameter of the named request type, and AST-check
  call sites/counts instead of regexing source layout.
- Define one production-root list shared by both censuses (walk every production subdirectory
  plus top-level TS files), use exact relative-path allowlists rather than basename suffixes, and
  AST-confine the single registry-channel wrapper call and its `true` flag.
- Keep the new lookup module (`server/opencode-egress-evidence.ts`) separate from the wrapper so
  a test can mock lookup inputs without mocking the wrapper module itself.

## Key Insight

A guard-shaped test is itself a guard and needs a planted RED control that drives the actual
walker, parser, or call path — not just a regex against a string. For mirrored code paths
(conversation/routine wrappers) a helper unit test does not cover the call-site wiring on either
arm: assert the runtime call arguments on **both**. Claims like "all production roots" are
requirements to enumerate from the repository, not prose decorations; let one helper define the
population so the test and the claim cannot drift.

## Session Errors

- **Affected gate budget expired under sibling contention:** `AFFECTED_GATE_BUDGET_EXPIRED`
  at 2400s while two sibling `test-all.sh` runs were active; log showed unrelated timeout
  failures. Recovery: targeted suites, ratchet lane, scan gate and token sweeps green; CI is the
  authoritative full battery. Prevention: check `test-all.sh --capacity` before launching; rely
  on targeted suites + CI under contention.
- **`engineering/review/typescript-reviewer` spawn failed with `Unknown agent`** even though the
  canonical file exists (OpenCode loaded registry was stale). Recovery: spawned a general
  fallback seat applying the canonical definition file; disclosed in PR body/evidence. Prevention:
  refresh/restart the OpenCode adapter install after updates — see
  `2026-12-16-opencode-stale-adapter-refresh.md`.
- **First fix commit fixed only the routine wrapper provenance arm** while the conversation arm
  stayed covered only by the pure helper test. Recovery: second fix commit added the mocked
  lookup/dispatch runtime test; fresh-eyes verifier confirmed. Prevention: when fixing a paired
  wrapper/reader, write the runtime call-site assertion for both arms in the same commit.
- **Verification found the direct-adapter census still omitted root-level TS files** while the
  plan/session claim said all production roots. Recovery: accepted as non-blocking P3 residual and
  documented in the review evidence. **Prevention:** derive the root list from one shared census
  helper and make the prose claim quote that exact list.
- **`eslint` invoked from `apps/web-platform` with a repo-root-relative path returned rc=2** (no
  files matching). Recovery: re-ran with package-relative paths. Prevention: run package tooling
  from the package directory with package-relative file lists.
- **Seat-liveness sweep initially reported `crash` for completed panel seats** because the sweep
  was called without exit/artifact evidence flags. Recovery: re-ran with `--exited true
  --exit-code 0 --stop-class completed --artifact-verified true` and verified findings files.
  Prevention: always pass the completion flags or treat findings-file presence as the coverage
  source.
- **Follow-up fix commit landed before the round-1 fix-round trailer was emitted** (late
  attestation over the cumulative fix range). Recovery: emitted one fix-round trailer over
  `PANEL_SHA..HEAD` after all targeted seats and verification returned; no further code commits
  after verification. **Prevention:** emit the `--fix-round` trailer as soon as the targeted seats
  return and before any follow-up fix commit.
- **Review-Evidence comment was posted before the compound learning commit:** the arm check
  rejects any non-merge commit after the evidence head, so a later `learning:` commit would have
  forced a fresh review. Recovery (before pushing): moved the learning commit ahead of the main
  trailer commit and posted fresh Review-Evidence at the new head. **Prevention:** when running
  compound after review in one-shot, commit the learning before emitting the final main trailer
  and Review-Evidence comment (or re-emit evidence after a docs-only learning commit).

## Prevention

- Every tree-walking/parsing census test carries a planted-fixture RED control through the same
  helper, plus positive exclusion/extension controls (`.tsx`, decoy `.js`).
- Every symmetric wrapper/reader fix asserts runtime call arguments on both arms.
- Use the TypeScript compiler API for interface/function/call-shape contracts; avoid brace
  slicing and layout-sensitive source regexes.
- Define one production-root list for all censuses and keep plan/PR claims matching that list.
- Emit the fix-round attestation immediately after targeted seats return.

## Related Issues

- See also: [2026-12-15-seam-closure-enumerates-every-fabrication-path.md](./2026-12-15-seam-closure-enumerates-every-fabrication-path.md)
- See also: [2026-12-16-opencode-stale-adapter-refresh.md](./2026-12-16-opencode-stale-adapter-refresh.md)
