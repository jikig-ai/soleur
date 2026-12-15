# Review seat — git-history-analyzer — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`; range `origin/main...HEAD` (16 commits, 0 behind — merge-base == `origin/main` at `257e0f4cf1`). Clone not shallow. Lens: historical claims and precedents only. No dissent from settled DC-1..DC-10 in this lens.

## Verdict counts

- P1: 0
- P2: 0
- P3: 3 (findings 1–3 below; finding 4 records verified claims with one wording nuance)

## Verified (historical claims hold on this base)

### Codex precedent — flag-off, no production caller (with one nuance)

Checked against `origin/main` (`git grep`, server + app + lib, tests excluded):

- `createCodexAppServerLauncher` (`codex-app-server-launcher.ts`, the `environment(lease)` builder) has exactly two references on main: its definition and `test/codex-app-server-launcher.test.ts`. `exploration/prerequisites.md` §2's "currently has no production caller (only the factory and its test reference it)" is accurate as of this base — in fact stronger: no non-test code constructs the launcher at all.
- `dispatchCodexConversationToWebSocket` / `dispatchCodexRoutineToEvents` likewise have no non-test caller on main (definitions + their tests only). The whole dispatch chain dead-ends before production wiring.
- `composeReviewedEngineFactories` registers `codex` only when both `codexTransport` and `codexAuth` are injected; the transport is built only from an injected `launcher`/`transport` (`codex-web-runtime.ts`, `createCodexWebEngineFactories`), and the launcher is never constructed in production code — so the factory cannot produce a Codex adapter in prod today.
- Flag-off in code: `.env.example` on main carries `FLAG_CODEX_ENGINE=0` ("Keep OFF until synthetic qualification"); `codex-engine` env mirror is documented default-off because it is role-blind during a Flagsmith outage (`lib/feature-flags/server.ts`, `ENV_FLAGS` + `ENGINE_ROLLOUT_FLAGS`).
- Nuance (not a defect): `isCodexEngineEnabled` itself has no production caller, but the same flag is consulted in production — `isEngineRolloutEnabled` is called in `app/api/dashboard/settings/agent-engine/route.ts` (listing + binding-creation gate). So "gated by `codex-engine`" (plan Research Insights) is true of the flag, not of the named wrapper. File history: the Codex files landed via `a76f489b0d` WIP feat-pluggable-web-agent-engines (#8082) plus later fix commits on main; extensive test coverage, never wired to a production launcher — consistent with the plan's mirroring rationale and with plan §Precedent diff's own correction that the Dockerfile carries no Codex binary either (verified: main's Dockerfile Stage 3 installs only `@anthropic-ai/claude-code@2.1.321` and `likec4@1.60.0`).

### ADR citations (030 / 272 / 278 / 291)

- ADR-272 (credential isolation via `sandbox.credentials` deny, Anthropic-scoped) exists on main, status `adopting`, mechanism measured live per its Status section. ADR-349's "ADR-272 pattern generalized" / "credential deny measurement" citations are accurate; the brainstorm's "Claude is measured" phrasing matches ADR-272's own status text (adopting, not yet `accepted` — the ADR's acceptance criterion is the in-image canary, which the brainstorm does not overclaim).
- ADR-278 (opt-in open-web egress via CONNECT gateway + per-session forwarder) exists, status `accepted`; ADR-349's "egress forwarder reuse point" is a fair characterization.
- ADR-291 ("Add an OpenCode plugin adapter", status `accepted`, shipped `v3.342.0` PR #10571) is the operator-side dev-machine plugin adapter. ADR-349's statement that it is a different surface from the new sandbox engine, and the C4 `opencodeEngine` naming, correctly avoid conflation.
- ADR-030 multi-tenant substrate (accepted 2026-05-14): the addendum in this PR is appended to that file and explicitly leaves the tenant-cloud-credential hard constraint unchanged while carving out per-tenant Soleur-owned model-provider keys. The brainstorm prerequisite #3 ("ADR-030 amendment before Model 1 at scale") and DC-2's addendum path are consistent with the original constraint text ("at no point may Soleur-owned infrastructure hold credentials for more than one tenant's cloud account") — model-provider keys are distinguished from tenant cloud credentials, as the addendum argues.

### ADR-349 ordinal — no collision at this head

`origin/main` (= merge-base) carries ADR ordinals up to ADR-348 as its maximum; ADR-349 does not exist on main (`git ls-tree`). 349 is the next free ordinal at HEAD `5c3d1b2c73`. ADR-349's own ordinal note ("next free ordinal at authoring time (provisional); ship-time gate re-verifies") is the correct hygiene and remains the only protection — main is moving fast (ADR-347 landed via #14166 in recent history), so the ship-time re-check is load-bearing, not boilerplate.

### Register cell states vs route-config mirror

`opencode-route-config.ts` (`OPENCODE_PRODUCTION_ROUTES`) mirrors `vendor-confirmations/register.md` cells faithfully: cells #1–#6 `UNVERIFIED`, #7 `EXCLUDED`, register refs correctly mapped (openai-model1 → register#4, openai-byok → register#3, anthropic model1/byok → #1/#2; xAI rows → #5/#6 — refs checked row by row). The code comment ("register cells #1–#6 are SENT/UNVERIFIED (gate 2026-12-28)") matches register.md. Fail-closed shape holds: no route resolves without `CONFIRMED`.

### Brainstorm measured claims still hold on this base

- Dockerfile claim (Claude + LikeC4 pins only, no Codex/OpenCode binary): verified above against main.
- ADR-272 census/deny tests exist on main (`test/agent-sandbox-credential-deny.test.ts`, `sandbox-credential-deny-runtime.test.ts`, plus behavioural/tenant/argv variants).
- #9773 not landed (code-side evidence): main's `agent-outer-wrap.ts` header still lists "shared in-process heap (#9773)" among known limits; ADR-311/ADR-325 (broker / egress-hop injection) exist as the cited follow-on mechanisms. Issue-state itself is not git-verifiable (see Not verified).

## Findings

### P3-1 — Letters and brainstorm still say "not sent"; register says sent

`vendor-confirmations/letters/{anthropic,openai,xai}.md` each still carry the header "DRAFT — … Status: draft prepared 2026-12-14. Not sent", and the brainstorm's Open Questions still describe the pack as "not sent; operator + counsel approval required first". The sent-logging commit `3c417f59b9` ("log all three vendor letters sent 2026-12-14") touched only `register.md` (1 file), which now records all three sent 2026-12-14 with channels, and the OpenAI intake reply + operator details reply are filed (`replies/openai-intake-response-2026-12-14.md`, SENT). Cell states are unaffected (all still UNVERIFIED, fail-closed), but the two records contradict each other on the legal-gate artifact itself: a reader flipping cells from `letters/` would conclude nothing was ever sent, and the 2026-12-28 gate clock depends on the register's sent dates. Fix: stamp each letter header SENT with channel/date and a pointer to register.md as the record of sent text (note OpenAI's sent text was a condensed 536-char form version — the letter file is not verbatim what was submitted), and update the brainstorm's "not sent" line the same way.

### P3-2 — Bare "ADR-030" citations are ambiguous: two ADR-030s exist on main

Main already carries two ADR-030 files: `ADR-030-multi-tenant-deploy-substrate.md` (2026-05-14) and `ADR-030-inngest-as-durable-trigger-layer.md` (2026-05-17, PR #3940). This is pre-existing on main, but this PR compounds it: the addendum lands in one ADR-030 while ADR-349's body, the plan, and DC-2 repeatedly say "ADR-030 addendum" bare. ADR-349's `related:` frontmatter does disambiguate (`ADR-030-multi-tenant-deploy-substrate`), and "ADR-030 addendum" text-search resolves to the right file because only one contains an addendum — so this is citation hygiene, not a correctness defect. Optional fix: first mention in ADR-349 §Decision.3/§References could carry the slug.

### P3-3 — ADR-349 "mirroring the Codex precedent file-for-file" overstates the precedent it cites

The plan's own Precedent diff already records two deliberate divergences: no Codex binary in the Dockerfile (the pin follows the Claude pattern) and Codex's launcher has no production `environment(lease)` caller (OpenCode wires its builder). ADR-349 Decision §1 compresses this to "mirroring the Codex precedent file-for-file" without the divergence note. The shapes do mirror (adapter/launcher/credential-provider/runtime files all have Codex counterparts — verified), so this is a wording precision issue in the ADR of record, which future readers will treat as the precedent summary. Optional fix: one clause in ADR-349 §1 noting the two divergences, pointing at the plan.

## Not verified

- Live agent states: `codex-engine` / `opencode-engine` values in Flagsmith, and GitHub issue states for #9773 / #9842 / Stage-0 children (#9859, #9843, #9863, #9844, #9845) — not readable from git (and `gh` is barred for this seat); the lead can query workflow/flag state via the Actions/Flagsmith APIs. Code-side evidence above supports the "not landed" claim, but issue-open/closed status was not checked.
- Vendor-terms quotes in the brainstorm matrix (live-fetched 2026-12-14 per its header): not re-fetched this seat; only their internal handling (UNVERIFIED marking, register discipline) was checked.
- OpenCode binary pin (v2.5.1, SHA256) and `--standalone` collision reproduction (exploration/opencode-adapter-design.md): claims rest on the exploration probe record; not re-run this seat (synthetic-only per brief).
- ADR-075 filesystem-isolation substrate cited in prerequisites §1: existence/content not opened this seat (budget); ADR-311/ADR-325 existence verified by filename only.
- No test suites run (history lens; suites belong to the lead per brief).
