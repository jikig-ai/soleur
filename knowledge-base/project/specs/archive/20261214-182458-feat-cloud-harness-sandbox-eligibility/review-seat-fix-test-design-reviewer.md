SEAT test-design-reviewer verdict=1/0/2

# Fix-round test-design review — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `e1944d667ccf19b5575b92d63f821952382a98d8`; fix range
`5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD`. Counts below are remaining
issues **in the fix diff only**. Prior report: `review-seat-test-design-reviewer.md`
(1/3/4, 7.5/10).

Verdict counts: **P1=1, P2=0, P3=2.**

## P1

### P1-1 (residual). Guard 1 row 5 census: plain multiline + import-alias fixed, but two fresh shapes of my own still survive

Fix verified in `opencode-credential-gauntlet.test.ts:212-281`: whitespace
normalisation, import-`as` alias tracking, recursive walk, and must-RED rows
for plain multiline (`:253-257`) and import-aliased (`:259-263`) shapes.
Baseline (this seat): the 4 re-probed suites together, **rc=0**; clean-tree
`real tree` census after probes, **rc=0**.

Fresh planted probes (my own shapes, not the fix's rows), each run against
`-t 'real tree'`:

1. **Indirect-assignment alias in a subdirectory** — planted
   `server/zz-probe-subdir/probe-indirect.ts`:
   `const makeOcIndirect = createOpencodeCodeAdapter; export const probe = () => makeOcIndirect(...args)`.
   Result: **1 passed, rc=0** — survivor. The finder (`:224-231`) only tracks
   the literal name and import-`as` aliases, and requires `\s*\(` after the
   name; an assignment reference followed by a call under a new binding
   matches neither.
2. **Comment between callee and `(`** — planted top-level
   `server/zz-probe-comment.ts`:
   `createOpencodeCodeAdapter\n // the transport and auth pair\n ({} as never, {} as never)`.
   Result: **1 passed, rc=0** — survivor. Whitespace normalisation does not
   strip comments, so `\bname\s*\(` never sees the paren.

Both probes removed immediately after their run. The class the row promises
("a planted bypass must drive the census RED") is narrowed, not closed: the
finder remains a lexical denylist of spellings. Fix direction: strip
comments before matching and track simple assignment aliases
(`const x = createOpencodeCodeAdapter` ⇒ `x` ∈ names), or parse (AST) —
and add both shapes above as must-RED rows.

## Closed by the fix (re-probed, not trusted)

- **P2-1 composition seam — closed.** `agent-engine-adapter-composition.ts:32`
  registers opencode only when `opencodeEnabled === true`; the sole
  production caller (`opencode-web-runtime.ts:170-176`) passes `true` only
  after the single resolver succeeds (`:94-111`). New composition test
  (`agent-engine-adapter-composition.test.ts:24-38`) covers absent/false/
  true/missing-dep arms. My fresh gate-flip mutant (`=== true` → `!== true`)
  reddened exactly that test: 1 failed / 3 passed, **rc=1**; file restored.
- **P2-2 flag-OFF — closed at the factory-param layer.** `opencode-web-runtime.ts:87-93`
  returns no factory unless `enabled === true`; test at
  `opencode-web-runtime.test.ts:47-55` covers absent and `false`. My mutant
  (`if (options.enabled !== true)` → `if (false)`) reddened exactly it:
  1 failed / 9 skipped, **rc=1**; file restored. Residual naming gap → P3-1.
- **P2-3 SUT-loop — closed.** `opencode-route-config.test.ts:67-68` now pins
  the expected set as an independent literal and asserts the SUT list equals
  it. My fresh mutation (delete `"opencode-go"` from
  `OPENCODE_SUBSCRIPTION_PROVIDER_IDS`) reddened row 3:
  `expected [ 'opencode' ] to deeply equal [ 'opencode', 'opencode-go' ]`,
  1 failed / 13 skipped, **rc=1**; file restored.

## P3

### P3-1. "flag OFF" test exercises the `enabled` param, not the `opencode-engine` flag

`opencode-web-runtime.test.ts:47` is named for the flag but never references
`opencode-engine` / `isOpencodeEngineEnabled` (`lib/feature-flags/server.ts:312,347`),
and no production caller wires flag → `enabled` in this diff (the only
callers of `createOpencodeWebEngineFactories` are its own definition and
tests). The param gate is proven; the flag→param chain the AC names is not.
Rename or add the chain case when the production caller lands.

### P3-2. Composition "resolver-enabled" is a caller-supplied boolean

`agent-engine-adapter-composition.ts:15-18,32` takes `opencodeEnabled?: boolean`;
the test name (`agent-engine-adapter-composition.test.ts:24`) claims
"resolver-enabled", but nothing ties the boolean's type to a resolver
verdict — `opencodeEnabled: true` with fake deps registers (`:34`). Risk is
low today (sole production caller passes it post-resolver), but the test
enshrines caller-trust under a resolver name. A verdict-typed token would
make the seam self-enforcing.

## Score Table (Farley, fix-range suites)

| Property | Score | Notes |
|----------|-------|-------|
| Understandable | 8/10 | Row/issue-numbered names retained; census helper now documents its limits less honestly than its rows imply (P1-1). |
| Maintainable | 7/10 | Independent denial literal (P2-3) and recursive scan are real gains; census still spelling-based (P1-1). |
| Repeatable | 8/10 | Unchanged: fixed clocks, synthetic secrets, injected deps; no new nondeterminism in fix range. |
| Atomic | 7/10 | New composition/flag cases are single-behaviour; flag test bundles absent+false arms acceptably. |
| Necessary | 9/10 | Every prior P2 now has a discriminating case (all three mutants red, rc=1). |
| Granular | 8/10 | Typed `reason` assertions retained; P3-1/P3-2 are claim-naming gaps, not assertion weakness. |
| Fast | 9/10 | Pure unit vitest; targeted re-runs finished in seconds. |
| First (TDD) | 6/10 | As before: row-mapped to plan matrices; no RED-commit evidence inspected. |

**Test Quality Score: 7.8 / 10 (Grade: B)** (was 7.5)

## Top 3 Recommendations

1. **Maintainable** — `opencode-credential-gauntlet.test.ts:218-234` (P1-1):
   strip comments + track assignment aliases (or AST); add my two planted
   shapes as must-RED rows. Expected +1 Maintainable, closes the residual P1.
2. **Granular** — `opencode-web-runtime.test.ts:47` (P3-1): rename to the
   `enabled`-param claim or add a real `opencode-engine` flag-OFF case at the
   wiring point when a production caller lands.
3. **Necessary** — `agent-engine-adapter-composition.ts:18` (P3-2): type
   `opencodeEnabled` as a resolver verdict token so "resolver-enabled" is
   structural, not testimonial.

## Patterns Observed

Positive (fix-introduced, verified by mutant): outside-the-SUT expected
literal for the denial set; gate-flip-sensitive composition and flag cases
(each mutant reddened exactly its row, siblings green); honest recursive
real-tree scan with a `files.length > 50` floor.

Anti-pattern (residual): a lexical census extended spelling-by-spelling —
each fix round's rows cover the last round's shapes while the class
(indirection, comments) stays open. The fix diff's own mutation rows prove
the row, not the class.

## Mutation / probe verification performed by this seat (fix range)

Baseline: `opencode-credential-gauntlet`, `agent-engine-adapter-composition`,
`opencode-web-runtime`, `opencode-route-config` together — **rc=0**.

| Probe | Target | Result | rc |
|-------|--------|--------|----|
| Fresh planted indirect-alias file in `server/zz-probe-subdir/` | census real-tree | survivor (passed) | 0 |
| Fresh planted comment-between-callee-and-paren file | census real-tree | survivor (passed) | 0 |
| Fresh mutant: delete `"opencode-go"` from SUT denial list | row 3 | caught, exactly 1 failed | 1 |
| Fresh mutant: composition gate `=== true` → `!== true` | composition suite | caught, exactly 1 failed | 1 |
| Fresh mutant: web-runtime `enabled !== true` → `if (false)` | flag-OFF test | caught, exactly 1 failed | 1 |

Mutation discipline: every planted file and mutant was removed/reverted in
the same shell call that ran it where possible; final
`git status --porcelain -- apps/web-platform/server apps/web-platform/test`
is empty and `git diff` is empty. The only untracked files in the worktree
are parallel seats' `review-seat-fix-*.md` reports and this seat's own
report — no residue from my probes.

### Pyramid

Fix-range test files (layer-changed/added cases), all vitest unit:

| File | Layer | Signals | Verdict | Confidence |
|------|-------|---------|---------|------------|
| `apps/web-platform/test/agent-engine-adapter-composition.test.ts` | unit | vitest, pure composition calls, no I/O | PASS | high |
| `apps/web-platform/test/agent-sandbox-credential-deny.test.ts` | unit | vitest builder-level, no boot | PASS | high |
| `apps/web-platform/test/opencode-binary-pin.test.ts` | unit | vitest, `readFileSync` pins | PASS | high |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | unit | vitest, fake launcher/transport | PASS | high |
| `apps/web-platform/test/opencode-credential-gauntlet.test.ts` | unit | vitest sentinel derivation; no browser/binary run | PASS | high |
| `apps/web-platform/test/opencode-launcher.test.ts` | unit | vitest, fake child process | PASS | high |
| `apps/web-platform/test/opencode-route-config.test.ts` | unit | vitest, pure resolver fixtures | PASS | high |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | unit | vitest, `vi.fn` providers, fake transport | PASS | high |
| `apps/web-platform/test/server/settings-agent-engine-route.test.ts` | unit | vitest route-handler case, no browser | PASS | high |
| `apps/web-platform/test/web-egress.test.ts` | unit | vitest, no network boot | PASS | high |

No e2e-layer file added or reclassified in the fix range; no
`pyramid-justified` marker required. PR body: not provided to this seat —
body sink unchecked, file sink clean; no file classifies e2e on path,
framework, or cost signals, so no FAIL/WARN fires. No fast-feedback cost
signals (fixed waits, boots, network) in any file.

Not verified:
- Full fix-range suites beyond the 4 re-probed files (`opencode-launcher`, `opencode-code-adapter`, `opencode-credential-provider`, `opencode-binary-pin`, credential-deny, web-egress, settings route) — not re-run by this seat; lead-owned battery not duplicated.
- Sandbox-isolated (`run-isolated`) mutation form — mutants were applied in-place in the worktree and restored with `git checkout`, verified by empty `git diff`; no pid-namespace row claimed.
- PR-body `## Test Pyramid` sink — body not provided (see Pyramid).
- Prior P3s from round 1 outside this seat's re-probe list (mirror↔register parity, production-route enumeration in Guard 2, property-based alphabet, factory-invocation/residency-at-seam) — not re-scored here; verdict counts cover the fix diff only, per brief.
