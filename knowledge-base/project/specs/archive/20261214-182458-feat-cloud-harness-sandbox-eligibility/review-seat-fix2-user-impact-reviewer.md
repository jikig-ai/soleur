SEAT user-impact-reviewer verdict=0/0/0

# Round-2 targeted re-run — PR #14165 (HEAD 551a9e5e73, range e1944d667c..HEAD)

Verdict counts remaining issues in the round-2 range only. Re-ran (1) the
fix-round UI-1 repro — `euTenant` omission → factory constructed — against the
fixed tree, and (2) the UI-3 teardown residual disposition.

## UI-1 repro — FIXED (executed, not just read)

Direct bun probe importing `createOpencodeWebEngineFactories` from the fixed
tree, mirroring the fix-round repro (CONFIRMED, `euEligible:false`,
proxy-shape, `capWithinLimit:true`, BYOK):

```text
omitted  THREW opencode_route_unavailable residency
true     THREW opencode_route_unavailable residency
false    CONSTRUCTED function
```

The omission path that previously constructed a factory now fails closed.
Code: `euTenant` is a required boolean on both contracts
(`opencode-route-config.ts:253`, `opencode-web-runtime.ts:50`), forwarded at
`opencode-web-runtime.ts:129`, and the resolver denies any non-boolean
residency statement before the EU-eligibility check
(`opencode-route-config.ts:307-308`, reason `residency`); the factory throws
`opencode_route_unavailable` on denial (`opencode-web-runtime.ts:133-141`).
Encoded as a regression test at `opencode-web-runtime.test.ts:162-178`
(omitted ⇒ residency, zero construction; explicit true ⇒ residency; explicit
false ⇒ constructs) and `opencode-route-config.test.ts:105-114`.
Artifact: EU tenant code/workspace payload. Vector (cross-tenant residency
dispatch on omitted flag): closed. Plan section coverage: test-covered +
mitigated in the production factory path.

Suites (one foreground call each): direct probe rc=0 (probe file removed
afterwards, see status below); `vitest run test/opencode-route-config.test.ts
test/opencode-web-runtime.test.ts test/opencode-code-adapter.test.ts
test/opencode-launcher.test.ts` — 4 files, 64 tests passed, rc=0.

## UI-3 residual disposition — verified as recorded residual, not counted

Artifact: `opencode.db`, session transcripts/logs under per-tenant HOME/XDG
roots. Round-2 disposition checked in the range diff:

- Deny-read: the unwired seam is deleted, not silently left claiming
  protection — the `opencodeDenyReadRoots` sandbox opt is removed with the
  reason recorded (`agent-runner-sandbox-config.ts`, #14182 comment: the prod
  seam has no tenant base, so roots derived there could never match the real
  spawn roots), and the residual is recorded at
  `exploration/opencode-adapter-design.md:73` (wire from `OpencodeTenantRoots`
  at the seam that owns the tenant base when the web-runtime prod caller
  lands).
- Erase path strengthened in range: `erase()` now kills + awaits every live
  run on the tenant root (module live-run registry,
  `opencode-code-adapter.ts:439-452`; `opencode-launcher.ts`
  `stopLiveOpencodeRunsOnTenantRoot`) before `eraseOpencodeTenantRoots`, with
  realpath containment on create/erase.
- Teardown: `dispose()` remains kill-only (`opencode-code-adapter.ts:454-457`);
  deletion still happens on explicit `erase()`, not on dispose. No
  teardown-erase claim is added by this range.

Not counted as a round-2 finding because the exposure remains unreachable in
this range: no production caller of `createOpencodeWebEngineFactories` exists
in `apps/web-platform/server` (definition + binding helper only), customer
data class is still refused at the resolver, and flag-off returns no factory.
Condition: this residual becomes a blocking P2 the moment a prod caller or
customer enablement lands without the deny-read wiring at the tenant-base
seam — the recorded residual names exactly that gate.

All enumerated failure modes covered. CONCUR.

Not verified:
- Real-sandbox/decoy gauntlet not run (recorded NOT RUN upstream); UI-3
  disposition rests on code + diff inspection and the no-prod-caller grep,
  not a sandbox pass.
- No live prod caller exists, so flip-time `euTenant` derivation in a future
  enablement PR was assessed from the factory contract and the executed
  omission probe, not from a live caller.
- UI-6 and round-1 UI-2/UI-4/UI-5 not re-run — outside this seat's round-2
  scope; not counted.
- Git status: probe file `apps/web-platform/probe-eu-repro.ts` removed before
  return (absence confirmed); status otherwise shows only pre-existing
  entries not from this seat (modified `agent-engine-adapter-composition.ts`,
  other seats' untracked fix2 reports).

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix2-user-impact-reviewer.md
