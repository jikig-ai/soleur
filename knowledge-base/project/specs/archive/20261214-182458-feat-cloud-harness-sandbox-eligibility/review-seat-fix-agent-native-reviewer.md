SEAT agent-native-reviewer verdict=0/0/2

# Agent-Native Fix-Round Re-Check — PR #14165

Range re-checked: `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..e1944d667ccf19b5575b92d63f821952382a98d8`
Prior report: `review-seat-agent-native-reviewer.md` (0/2/2). Counts below are
remaining issues from those four prior findings only.

## Disposition per prior finding

### Prior P2-1 (xAI BYOK orphan route) — FIXED

- `opencode-xai-byok` production row is removed; `server/opencode-route-config.ts:176-180`
  records it intentionally absent because `POST /api/keys` accepts only
  anthropic/openai, with re-add tied to the PR teaching the keys API
  `provider=xai`. The adapter-design fix-round residual and routes-v0 note
  record the same. The route is no longer advertised to a resolver that
  could never be credentialed; `opencode-xai-model1` remains a Model-1
  (operator-key) route, not a tenant BYOK write path, so it is not an orphan
  of this class.

### Prior P2-2 (eligibility invisibility) — FIXED (core parity harm)

- The settings GET now serializes a structured deny reason for the OpenCode
  engine on the same authenticated surface a tenant/agent already reads:
  `app/api/dashboard/settings/agent-engine/route.ts:43-50` adds
  `eligibilityDenyReason` (via `describeOpencodeEligibility`,
  `opencode-route-config.ts:301-326`, currently `register_unverified`),
  mirrored in `EngineSettingsMetadata` (`agent-engine-contract.ts`). A tenant
  or their agent no longer gets only the opaque `enabledForNewRuns` boolean.
- Denials in the web runtime and run transport now also emit a Sentry
  `warnSilentFallback` (`opencode-web-runtime.ts:105-109`,
  `opencode-code-adapter.ts:280-284`), so the route-decision denial is
  operator-readable, not only callback-shaped.
- Residual detail (no `qualifications[]`/data-class summary, no per-route
  list, `onRouteDecision` still has no production sink passed by a caller)
  is counted once under P3-1 below rather than re-raised as a P2: the
  "why is OpenCode off?" question is now answerable on the parity surface.

### Prior P3-1 (no enumeration API) — REMAINING (P3)

- Still no HTTP read surface lists eligible routes/models for user or agent.
  `enumerateResolvableOpencodeRoutes` / `resolveOpencodeRoute`
  (`opencode-route-config.ts:243-297`) remain server-internal (production
  use is the factory gate; enumeration use is test-only), and the settings
  GET exposes only the single coarse `eligibilityDenyReason` derived from
  the first route, not a per-route list.
- Mitigation in the fix diff: the enumerator is re-expressed on the single
  resolver (#14176), so a future listing cannot drift from the factory
  gate. No picker UI was added, so no new orphan feature was created; this
  remains the prior forward requirement (read API before any picker),
  unchanged in substance.

### Prior P3-2 (flag/runtime wiring observable but not reachable) — REMAINING, mitigated (P3)

- Mitigations landed: the factory is fail-closed by default
  (`enabled !== true` ⇒ no OpenCode factory, `opencode-web-runtime.ts:87-93`),
  composition requires `opencodeEnabled === true`
  (`agent-engine-adapter-composition.ts:32`), and construction goes through
  the one Guard-1 resolver. Transport/auth possession alone no longer
  registers a factory.
- What remains: `createOpencodeWebEngineFactories` /
  `createOpencodeWebEngineFactoriesForBinding` still have no production
  caller under `server/` (only tests and their own definitions reference
  them), and `enabled` is a caller-supplied boolean not read from
  `isEngineRolloutEnabled` — the same read the settings route uses to
  display `rolloutEnabled`. So display state and dispatch state are not yet
  mechanically coupled; the future session-wiring PR must pass the flag
  read (or equivalent) rather than a free boolean, or the prior divergence
  risk reopens. Unchanged from the prior report in that respect; safer by
  default.

## New agent-native issues in the fix diff

None found. The fix adds no tenant-facing write surface without an agent
equivalent: `eligibilityDenyReason` is read-only on the existing settings
API, the xAI row removal reduces (not adds) advertised-but-unreachable
capability, and the `enabled`/`opencodeEnabled` gates are server-internal
composition, not user actions.

## Not verified:

- No test suites were run (report-only re-check of the fix diff; suite
  results belong to the lead). The settings-route test expectation for
  `eligibilityDenyReason: "register_unverified"` was read, not executed.
- Full fix-diff files outside this lens (launcher spawn mechanics,
  credential gauntlet, binary pin, egress) were not re-reviewed here.
- Seat-guard canary not run: brief declares `guard: unsupported-harness`,
  so item 1 is skipped per seat-brief-base.
- Production-caller checks are grep-based over `apps/web-platform`
  (`createOpencodeWebEngineFactories`, `onRouteDecision`,
  `describeOpencodeEligibility`); a caller constructed dynamically
  (string-keyed registry) would not be visible to that grep.

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix-agent-native-reviewer.md
