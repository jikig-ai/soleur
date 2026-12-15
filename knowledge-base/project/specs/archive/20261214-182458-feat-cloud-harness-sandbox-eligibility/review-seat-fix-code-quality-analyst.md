SEAT code-quality-analyst verdict=0/2/2

# Code Quality — Fix Round, PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `e1944d667ccf19b5575b92d63f821952382a98d8` · Fix range `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD` (code fix `e381cf48d5` + docs `e1944d667c`) · Prior verdict 2/6/6.
Counts below = remaining issues in the FIX diff only. Prior P1s (Findings 1–2) are closed; no new P1/P2 was introduced by the fix on the evidence re-run.

## Suite re-run (exact prior repro suite)

- `bunx vitest run` over the same 6 opencode unit files as the prior report (adapter, launcher, route-config, credential-provider, web-runtime, binary-pin): **62 passed, 6 files passed, rc=0** (prior run: 40 passed). New tests pinning the prior repros include chunk-split parsing, null/non-object skips, kill-on-abandon (adapter + launcher), stderr-drain catch, typed spawn_error, missing tenantBase/cwd, traversal-key refusal, and resolver-backed enumeration.

## Prior findings — disposition

| # | Prior | Disposition | Anchor |
|---|-------|-------------|--------|
| 1 | NDJSON chunk split (P1) | Fixed: line buffer carries trailing partial fragment, flushed at EOF | `opencode-code-adapter.ts:171-219` |
| 2 | Silent `/tmp` defaults (P1) | Fixed: missing tenantBase/cwd throws typed; launcher also refuses non-absolute base | `opencode-web-runtime.ts:128-131`, `opencode-launcher.ts:56-60` |
| 3 | Kill-on-abandon + active overwrite (P2) | Partially fixed — kill-on-abandon landed; overwrite/delete-by-key remains (residual P2-1) | `opencode-code-adapter.ts:317,321,330-333`; `opencode-launcher.ts:285-289` |
| 4 | Stderr drain / spawn error (P2) | Fixed: drain `.catch` → report; sync throw and async `error` both settle as discriminated `spawn_error`, never a bare exit | `opencode-launcher.ts:235-243,263-266,274-278` |
| 5 | Zero observability (P2) | Partially fixed: `warnSilentFallback` wired at route-denied, lease-acquire, launcher diagnostic, runtime refusal; three silent sites remain (residual P2-2) | `opencode-code-adapter.ts:280,392`; `opencode-launcher.ts:220-222`; `opencode-web-runtime.ts:105` |
| 6 | Enumeration overstates (P2) | Fixed: enumerator delegates to `resolveOpencodeRoute` per candidate (cap/residency/billing/shape included) | `opencode-route-config.ts:282-296` |
| 7 | Unchecked JSON.parse cast/null (P2) | Crash fixed (`unknown` + record guard); numeric validation residual (P3-1) | `opencode-code-adapter.ts:177-182,189-190,198` |
| 8 | tenantKey traversal / erase rm (P2) | Fixed: key rejected if separator/`.`/`..`/empty, segment hashed; erase proves containment under resolved base before `rmSync` | `opencode-launcher.ts:35-47,85-92` |
| 9 | Dead `lastSessionByRun`, cancel/reconcile defaults (P3) | Unchanged (residual P3-2) | `opencode-code-adapter.ts:253,322,348-354` |
| 10 | Dead `enabled` param (P3) | Fixed: threaded into event (`enabled:false`+reason on deny, `true` pre-spawn on allow) | `opencode-route-config.ts:351-376`; `opencode-code-adapter.ts:279,309` |
| 11 | `spawnImpl as never` (P3) | Fixed: structural per-field adaptation at the node boundary; only acknowledged env cast remains | `opencode-web-runtime.ts:132-152` |
| 12 | BYOK `maybeSingle` duplicates (P3) | Does not reproduce / closed: `.limit(1)` caps the result (`opencode-credential-provider.ts:105-106`) and `api_keys_user_provider_unique` UNIQUE(user_id, provider) exists (`supabase/migrations/002_add_byok_and_stripe_columns.sql:11`). Prior seat had not read the schema. | — |
| 13 | Duplicate OPENCODE_ENGINE_ID (P3) | Fixed: defined once in route-config; adapter/reviewed-definitions/web-runtime all import that copy | `opencode-route-config.ts:15`; `agent-engine-reviewed-definitions.ts:4` |
| 14 | Composition partial wiring silent (P3) | Not counted: now a pinned, tested contract — partial pairs register nothing by design behind the resolver-enabled gate, and the factory path throws typed on missing tenantBase/cwd upstream | `agent-engine-adapter-composition.ts:32`; `test/agent-engine-adapter-composition.test.ts:36-37` |

## Remaining findings (fix diff only)

### P2-1 — `active` map still overwrites per runId; exit handler deletes by key unconditionally
- Location: `opencode-code-adapter.ts:317` (`active.set(context.runId, proc)`, no live-entry guard) and `:321` (`active.delete(context.runId)` on any proc's exit).
- Residual mechanism: a second spawn for the same runId orphans the first proc from the map (cancel/erase/dispose at `:348-353,368-372,378` can no longer reach it), and when the first proc exits its handler deletes the *second* proc's registration. Kill-on-abandon (`:330-333`) mitigates the abandoned-iterator case only.
- Refactoring: guard the set (kill-or-throw typed on a live duplicate) and delete only if the mapped proc is this proc (`active.get(runId) === proc`).

### P2-2 — Three prior silent sites still emit no observability signal
- Translator drops: malformed JSON `catch { return; }` at `opencode-code-adapter.ts:178` and null/non-object skip at `:180` (unknown-type fallthrough `:206-207` is by-design comment). The malformed-drop is the exact mechanism the prior report flagged as hiding stream corruption.
- Auth refresh-once recovery: silent success path at `opencode-code-adapter.ts:409-412` (acquire failure warns at `:392`; refresh does not).
- Binary host-path fallback: `/usr/bin/opencode` candidate returned silently at `opencode-launcher.ts:161-162` (candidates list `:143`).
- Refactoring: one tagged `warnSilentFallback` per site (no untrusted text), mirroring the seams the fix already added elsewhere.

### P3-1 — Usage/cost numerics still unvalidated after the record guard
- Location: `opencode-code-adapter.ts:189-190` (`typeof === "number"` admits negative/NaN/Infinity tokens) and `:198` (same for cost). The null/non-object crash half of prior Finding 7 is fixed (`:177-182`).
- Refactoring: `Number.isFinite(v) && v >= 0` before emitting usage/cost.

### P3-2 — Dead `lastSessionByRun` map and definitive cancel/reconcile defaults unchanged
- Location: `opencode-code-adapter.ts:253` (grep-verified: no `set`/`get` anywhere in `apps/web-platform`; only the `:322` delete), `:350` cancel returns `"confirmed"` with no tracked proc, `:354` reconcile returns `"failed"` for any inactive run.
- Refactoring: remove the map; document or align the two defaults with the `EngineAdapter` contract (as prior Finding 9).

## Not verified:
- Real-sandbox gauntlet (residual: NOT RUN per brief); binary behavior of v2.5.1 against the translator's assumed record shapes.
- `opencode-credential-gauntlet.test.ts`, `test/c4-*.test.tsx`, feature-flag provider tests, and the edited `agent-runner-sandbox-config.ts` suite — not run by this seat (foreground targeted suite only, per brief).
- Typecheck (`tsc`) and lint — not run; Finding 11 closure graded from the adaptation site, not a compiler run.
- PostgREST `.limit(1).maybeSingle()` runtime behavior against a live Supabase instance — Finding 12 closed from source + migration evidence, not a live query.
- Duplicate-runId spawn reachability in production callers (residual P2-1 graded from the map operations, not an exercised double-spawn).
- Docs/ADR/commit-message quality of the docs commit `e1944d667c` and the 13 prior seat reports added in the range — inventoried, not graded by this seat.

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix-code-quality-analyst.md
