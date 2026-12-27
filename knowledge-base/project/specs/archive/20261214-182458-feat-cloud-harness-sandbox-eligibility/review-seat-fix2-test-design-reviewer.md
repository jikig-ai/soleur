SEAT test-design-reviewer verdict=1/0/1

# Round-2 test-design review — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `551a9e5e73`; round-2 range `e1944d667c..HEAD`. Counts below are
remaining issues **in the round-2 range only**. Prior reports:
`review-seat-test-design-reviewer.md` (1/3/4, 7.5/10) and
`review-seat-fix-test-design-reviewer.md` (1/0/2, 7.8/10).

Verdict counts: **P1=1, P2=0, P3=1.**

## P1

### P1-1 (residual). Guard 1 row 5 AST census: multiline/comment/alias-assignment closed, but two fresh shapes of my own still survive the real-tree run

Round-2 fix verified in `opencode-credential-gauntlet.test.ts:206-323`: the
regex finder is replaced by a TypeScript-compiler-API census (import-`as`
bindings + fixpoint identifier-assignment aliases + recursive walk), with
must-RED rows for the plain multiline, comment-between-callee-and-paren,
import-aliased, and assignment-aliased shapes (`:283-306`). Clean-tree
baseline (this seat): `-t 'real tree'` **rc=0**.

Fresh planted probes (my own shapes, different from the multiline / comment /
alias-assignment shapes already proven and now closed), each run against the
real-tree census (`npx vitest run test/opencode-credential-gauntlet.test.ts
-t 'real tree'` from `apps/web-platform`):

1. **Namespace-import member access** — planted
   `server/zz-probe-ns/probe-ns.ts`:
   `import * as oc from "../opencode-code-adapter"; export const probeNs = () => oc.createOpencodeCodeAdapter({} as never, {} as never);`
   Result: **1 passed, rc=0** — survivor. The finder tracks only
   `NamedImports` bindings (`:227-232`) and requires an `Identifier` callee
   (`:255`); a `PropertyAccessExpression` callee (`oc.createOpencodeCodeAdapter(...)`)
   matches neither pass. This is ordinary TypeScript style, not an exotic
   spelling.
2. **Allowed-basename file in a subdirectory** — planted
   `server/zz-probe-base/opencode-code-adapter.ts` containing a plain
   named-import direct call. Result: **1 passed, rc=0** — survivor. The
   allowlist test is basename-only (`:220-221`, `f.path.split("/").pop()`),
   so *any* file named `opencode-code-adapter.ts` — or
   `agent-engine-adapter-composition.ts` — anywhere under `server/` is
   skipped unscanned, whatever it calls.

Instrument control (so the survivors are not a dead instrument): a third
planted file, `server/zz-probe-control.ts`, with the canonical named-import
direct call reddened the same real-tree test — **1 failed, rc=1**. The census
can go red; shapes 1 and 2 specifically do not.

All three probes were removed immediately after their run; after each,
`git status --porcelain -- server test` was empty (see verification table).

The class the row promises ("a planted bypass must drive the census RED") is
again narrowed, not closed: the AST census resolves two binding forms and
exempts by basename. Fix direction: resolve namespace imports and
property-access callees (or use the compiler's checker / a symbol resolution
pass), key the allowlist on full repo-relative path rather than basename,
and add both shapes above as must-RED rows — plus, by construction, the
destructuring-alias and element-access forms this seat did not plant.

## P3 residuals re-checked (per brief)

### P3-1 (residual, naming-only). "flag OFF" test still exercises the `enabled` param, not the `opencode-engine` flag

Re-checked at `opencode-web-runtime.test.ts:52`: still named
`flag OFF (enabled absent/false) ⇒ no opencode factory exists`, still
exercises only the `enabled` option; the decision reason `"flag_off"`
(`opencode-web-runtime.ts:120`) likewise names the param as the flag. Round-2
partially answers the substance: `isOpencodeEngineEnabled` was *deleted*
deliberately (`lib/feature-flags/server.ts:341-343`, "zero callers…
Reintroduce with a real caller when dispatch wires"), and the param gate
itself is proven (round-1 mutant, rc=1; clean re-run this round, rc=0). What
remains is the claim-naming gap from the fix-round report: neither a rename
to the `enabled`-param claim nor a flag→param chain case landed (the line is
unchanged in the round-2 range), and no production caller of
`createOpencodeWebEngineFactories` exists outside its definition and tests
(grep over `apps/web-platform`: definition + test file only), so the wiring
the AC names is still untested at the seam. Counted P3 for the naming/chain
debt; the gate behavior is not in doubt.

### P3-2 (closed). Composition gate is now a branded verdict, not a caller-supplied boolean

`agent-engine-adapter-composition.ts:33` registers opencode only when
`isOpencodeRouteVerdict(options.opencodeVerdict)` holds; the brand is a
module-private `WeakSet` membership plus symbol
(`opencode-route-config.ts:223-232`), minted only by `resolveOpencodeRoute`
(`:316`), so a forged `{ok:true, route}` literal, a spread copy, or the old
cast `true` cannot enter the set. The test
(`agent-engine-adapter-composition.test.ts:42-59`) covers absent / cast-`true`
/ forged-literal / minted / minted-but-missing-dep arms. My fresh mutant
(guard → `true`) reddened exactly that test: 1 failed / 3 passed, **rc=1**;
file restored, tree clean. Clean re-run of composition + web-runtime suites:
**rc=0**. The round-1 "resolver-enabled" testimonial is now structural.

## Score Table (Farley, round-2 range suites)

| Property | Score | Notes |
|----------|-------|-------|
| Understandable | 8/10 | Row/issue-numbered names retained; the census header (`:209-215`) claims "directly, via an import alias, or via simple identifier-assignment aliases" resolution — accurate, but the row's must-RED promise still overclaims the class (P1-1). |
| Maintainable | 7/10 | AST census is a real gain over the regex (parser owns comments/multiline); namespace-import and basename shapes keep the finder spelling-list-shaped (P1-1). |
| Repeatable | 8/10 | Unchanged: fixed clocks, synthetic secrets, injected deps; no new nondeterminism in round-2 range. |
| Atomic | 7/10 | New census/behaviour cases are single-shape; composition verdict test bundles five arms in one `it` acceptably. |
| Necessary | 9/10 | Every round-1 P2 and the round-1 P1 shapes now have discriminating cases (mutants/probes red where claimed). |
| Granular | 8/10 | Typed `reason` assertions retained; P3-1 is a claim-naming gap, not assertion weakness. |
| Fast | 9/10 | Pure unit vitest; targeted re-runs finished in seconds (real-tree census ≈7–10 s). |
| First (TDD) | 6/10 | As before: row-mapped to plan matrices; no RED-commit evidence inspected. |

**Test Quality Score: 7.8 / 10 (Grade: B)** (unchanged from fix round; the AST
gain and the two fresh survivors roughly offset).

## Top 3 Recommendations

1. **Maintainable** — `opencode-credential-gauntlet.test.ts:217-265` (P1-1):
   resolve namespace imports / property-access callees and key the allowlist
   on full path; add my two planted shapes (namespace member access,
   allowed-basename in subdirectory) as must-RED rows. Expected +1
   Maintainable, closes the residual P1 class rather than the last shapes.
2. **Granular** — `opencode-web-runtime.test.ts:52` (P3-1): rename to the
   `enabled`-param claim now that the flag helper is deleted, or restore a
   real flag chain case when the production caller lands. Expected +0.5
   Granular (honest naming).
3. **Necessary** — none outstanding beyond P1-1/P3-1; the branded-verdict seam
   (closed P3-2) is the pattern to copy: structural token + forged-input arm
   + gate-flip mutant sensitivity, all verified this round.

## Patterns Observed

Positive (round-2, verified by probe/mutant): AST census kills the entire
lexical class of the previous two rounds (comments, multiline, aliasing
spellings) by construction; WeakSet-branded verdict makes "resolver-minted"
structural, with forged-literal and cast-boolean arms in the test; honest
recursive real-tree scan with a `files.length > 50` floor, and this seat's
canonical-shape control reddened it (rc=1), so the green is meaningful.

Anti-pattern (residual): each census round closes the *previous seat's*
planted shapes while adjacent binding forms stay open — the finder resolves
the forms its rows name. A census that enumerates spellings will keep
admitting one shape per round; symbol-level resolution (or a closed-set
allowlist keyed on path) is the class fix.

## Probe / mutation verification performed by this seat (round-2 range)

Baseline: clean-tree real-tree census **rc=0**; composition + web-runtime
suites together **rc=0**.

| Probe | Target | Result | rc |
|-------|--------|--------|----|
| Fresh planted namespace-import member-access file in `server/zz-probe-ns/` | census real-tree | survivor (passed) | 0 |
| Fresh planted allowed-basename file in `server/zz-probe-base/opencode-code-adapter.ts` | census real-tree | survivor (passed) | 0 |
| Control: planted canonical named-import direct call `server/zz-probe-control.ts` | census real-tree | caught, exactly 1 failed | 1 |
| Fresh mutant: composition verdict guard → `true` | composition suite | caught, exactly 1 failed / 3 passed | 1 |

Probe discipline: every planted file was removed and the mutant reverted
(`git checkout`) in the same shell call that ran it; after every run
`git status --porcelain -- server test` (from `apps/web-platform`) printed
nothing. Final full-worktree `git status --porcelain` shows only other seats'
report files and this seat's own report — no census-probe residue.

### Pyramid

Round-2 test files (added/modified cases), all vitest unit:

| File | Layer | Signals | Verdict | Confidence |
|------|-------|---------|---------|------------|
| `apps/web-platform/test/agent-engine-adapter-composition.test.ts` | unit | vitest, pure composition calls, resolver fixture, no I/O | PASS | high |
| `apps/web-platform/test/c4-likec4-version-pin.test.ts` | unit | vitest, `readFileSync` text pins | PASS | high |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | unit | vitest, fake launcher/transport | PASS | high |
| `apps/web-platform/test/opencode-credential-gauntlet.test.ts` | unit | vitest sentinel derivation + AST census over `server/`; no browser/binary run | PASS | high |
| `apps/web-platform/test/opencode-launcher.test.ts` | unit | vitest, fake child process | PASS | high |
| `apps/web-platform/test/opencode-route-config.test.ts` | unit | vitest, pure resolver fixtures | PASS | high |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | unit | vitest, `vi.fn` providers, fake transport | PASS | high |

No e2e-layer file added or reclassified in the round-2 range; no
`pyramid-justified` marker required. PR body: not provided to this seat —
body sink unchecked, file sink clean; no file classifies e2e on path,
framework, or cost signals, so no FAIL/WARN fires. No fast-feedback cost
signals (fixed waits, boots, network) in any file.

Not verified:
- Round-2 suites beyond those probed here (`opencode-launcher`, `opencode-code-adapter`, `opencode-credential-provider`, `opencode-binary-pin`, `opencode-route-config`, `c4-likec4-version-pin`, deny-read/egress/settings suites) — not re-run by this seat; lead-owned battery not duplicated.
- Sandbox-isolated (`run-isolated`) mutation form — probes/mutant were applied in-place in the worktree and removed/reverted in the same call, verified by empty `git status --porcelain` after each; no pid-namespace row claimed.
- Census shapes beyond the two planted (destructuring alias, element access `oc["createOpencodeCodeAdapter"]`, `.call`/re-export indirection) — argued by construction from the finder code, not planted; not counted.
- PR-body `## Test Pyramid` sink — body not provided (see Pyramid).
- Prior round-1 P3s outside this seat's re-check list (mirror↔register parity, production-route enumeration in Guard 2, property-based alphabet, factory-invocation/residency-at-seam) — not re-scored here; verdict counts cover the round-2 range only, per brief.
