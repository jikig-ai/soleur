# Data-integrity seat — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`, range `origin/main...HEAD`.
Lens: persistent shapes — per-tenant HOME/XDG lifecycle, session DB/transcript
retention vs erase, register-mirror fidelity, audit completeness, synthetic
qualification expiry. No dissent from settled DC-1..DC-10 on their own terms;
findings below are where the code as written does not yet carry those decisions.

Context that bounds severity: every production route is config-off
(`registerCellState` SENT/UNVERIFIED/EXCLUDED/UNKNOWN), `enabledForNewRuns`/
`enabledForExistingRuns` are false, `FLAG_OPENCODE_ENGINE=0`, dataClass is
forced synthetic, and `createOpencodeWebEngineFactories` has **zero production
callers** (grep: only its definition + tests). Nothing customer-bearing can
flow today. Several findings are therefore enablement-blocking rather than
merge-blocking; each says which.

## P1

### DI-1. Erase can delete outside the tenant root, races a live process, and is gated on a live credential

`eraseOpencodeTenantRoots` (`opencode-launcher.ts:49-51`) deletes
`join(roots.home, "..")` — the parent of `home`, i.e. `<base>/<tenantKey>` —
with no containment check. `tenantKey` is caller-supplied
(`opencode-web-runtime.ts:90` defaults it to `options.userId`; the transport
accepts any string). A key of `""`, `"."`, `".."`, or `"../../x"` makes erase
`rmSync` the shared base or a path outside it — cross-tenant destruction, not
just self-harm. There is also no symlink/workspace check on the target.

Two further erase-contract breaks in the same path:

- **Live-process race.** Transport `erase` (`opencode-code-adapter.ts:278-281`)
  never kills or awaits the active spawn for that run/tenant before `rmSync`.
  A running `opencode` holding the sqlite session DB open can recreate/rewrite
  files (incl. WAL/journal) after the delete — transcript resurrection after a
  "confirmed" erase.
- **Credential-gated deletion.** Adapter `erase` goes through
  `call()` → `runWithOpencodeRecovery(auth, …)`, which acquires a valid lease
  first. If the BYOK credential was revoked, deleted, or the Model-1 store is
  unconfigured, erase throws and the transcripts remain. Erasure must not
  depend on the very credential being withdrawn.

The erase test (`opencode-code-adapter.test.ts:173`) plants no files and
asserts no deletion — `rootsFor` inside erase creates fresh dirs that are then
removed, so the test passes even if a pre-existing session DB survived.

Fix: validate `tenantKey` (single path segment, no separators/`..`) and assert
the resolved erase target is strictly inside the resolved base before
`rmSync`; kill + await exit of active procs for the tenant before deleting;
perform erase without lease acquisition; plant a session-DB-like file in the
test and assert it is gone, and assert a traversal tenantKey throws.

## P2

### DI-2. No mechanical binding between `register.md` and the route table — a cell can flip silently in either direction

`registerCellState`/`registerCellRef` are hand-copied literals in
`opencode-route-config.ts:68-173`; nothing parses
`vendor-confirmations/register.md`. Consequences:

- Flipping the TS literal to `CONFIRMED` (the one-line change a future PR
  makes) is caught today only by `opencode-route-config.test.ts:32`
  ("no production route is CONFIRMED"), which the same PR would naturally edit
  — there is no anchor tying the flip to the register row, its gate date
  (2026-12-28), or a filed reply.
- Flipping `register.md` without the TS mirror fails closed but silently:
  outcome text is free-form ("SENT — awaiting reply", "REPLIED … substantive
  answer awaited"), and the *Effect* column contains the literal `CONFIRMED →`
  for every SENT row — any future parser that greps the row instead of the
  Outcome cell false-positives on day one.
- Ref mapping is trap-prone and unchecked: OpenAI Model-1 is register `#4`
  while BYOK is `#3` (counter-ordered vs Anthropic `#1/#2`), and the TS
  happens to match today. Nothing would catch a swap.

Fix (cheap, doable in this PR): a test that parses register.md's table by row
`#`, reads only the Outcome cell's leading token, and asserts it equals the
matching route's `registerCellState` (with register#7 `EXCLUDED` and the
no-cell Gemini backstop handled explicitly). That converts DC-10 "cells are
data" from prose into a gate.

### DI-3. Per-tenant root lifecycle: `/tmp` default, user-scoped (not workspace), no retention, modes not re-asserted

- Default base is `"/tmp"` (`opencode-web-runtime.ts:89`) with
  `tenantKey = userId`. `/tmp` is world-traversable, tmp-cleaner-visible, and
  container-ephemeral: a `/tmp` sweep deletes the session DB while the
  persisted `NativeSessionReference.resumeHandle` still points into it
  (dangling reference on `continue`); a predictable `/tmp/<userId>` path is
  trivially enumerable. The spec requires #9773's per-tenant executor/HOME
  before tenant credentials ride this engine (spec.md:43; ADR-349 §4) —
  these launcher-created dirs are not that executor, so the default must not
  survive wiring.
- Scope is the **user**, not the workspace: one user in two workspaces shares
  one HOME/XDG tree and one opencode session DB — transcripts and sessions
  cross the workspace boundary. Classification: opencode session state is
  workspace-scoped data (it contains that workspace's code/prompts); key by
  workspace (and run/session), not by bare userId.
- No retention/growth bound: roots persist across runs indefinitely (needed
  for `--session` continue) but nothing caps size, age, or count, and
  `dispose()` only kills processes — it does not erase roots, despite the
  plan's "deleted with the run root on erase/teardown" (plan:209,224).
- `mkdirSync(…, {mode:0o700})` does not chmod pre-existing dirs, and the
  tenant root itself (`<base>/<tenantKey>`) is never in the created list —
  a pre-created 0755 or symlinked dir silently widens every child. The
  launcher test asserts 0700 only on freshly created dirs.
- Concurrency: two simultaneous runs for one tenant share one sqlite DB and
  one `opencode.json`; `active` is keyed by runId, `writeFileSync` for proxy
  config is non-atomic and its `0o600` is ignored when the file already
  exists with looser mode. Cross-run session interleaving/corruption is
  unguarded.

Fix at wiring time (Guard-1 fix PR): base from the #9773 executor (never
`/tmp` default), workspace-scoped key, explicit `chmod 0700` + symlink refusal
on every root incl. the tenant root, per-tenant spawn serialization or
per-session subdirs, atomic config write, and a recorded retention rule
(e.g. erase on teardown or TTL sweep) matching the plan sentence.

### DI-4. Synthetic qualification never expires and is not bound to the binary it was measured against

`agent-engine-reviewed-definitions.ts:44` sets the sole (synthetic, BYOK)
qualification `expiresAt: Number.MAX_SAFE_INTEGER`. The registry's expiry
check (`agent-engine-registry.ts:55-56`) therefore passes forever: the
synthetic evidence (probed against opencode 2.5.1, `opencode-adapter-design.md`)
remains "qualified" after any future binary bump, because `adapterVersion` is
the free string `"opencode-v1"` with no linkage to
`OPENCODE_BINARY_VERSION`/`OPENCODE_BINARY_SHA256` (the pin test binds
Dockerfile↔route-config, not definition↔binary). If `enabledFor*Runs` is ever
flipped, stale synthetic evidence silently carries a customer-adjacent gate.

Also note the capability vocabulary mismatch: the qualification records
`streaming/cancellation/continuation: "supported"`, but the registry requires
`"verified"` (`agent-engine-registry.ts:63`) — fail-closed today, but it means
no selection requiring capabilities can ever resolve against this definition;
whoever flips enablement will meet it as a surprise rather than as a recorded
decision.

Fix: a finite synthetic expiry (or an expiry tied to re-qualification on
binary change) and derive `adapterVersion` from the pinned binary version, so
a binary bump invalidates the qualification until re-probed.

### DI-5. Audit event records the happy path only; deny decisions leave no trace, and lease↔route binding is unchecked

FR7's field set is present verbatim (`buildOpencodeRouteDecisionEvent`), but:

- The event is emitted only inside transport `spawn()` (pre-spawn, success
  path). Resolver denies (`register_unverified`, `residency`, `cap_exceeded`,
  `subscription_provider`) and factory construction refusals throw with **no
  audit record** — the legally significant "we refused this EU payload for
  xAI" decision is exactly what the log cannot show. The plan's acceptance
  check ("`dataClass=customer` + `engineId=opencode` count stays 0") works,
  but denied-dispatch auditing does not.
- No tenant/run/session identity, timestamp, deny reason, or cap/residency
  inputs — post-hoc reconstruction of *who* dispatched *what* is impossible
  from this event alone. `input.enabled` is accepted and voided (`void
  input.enabled`), a dead parameter masquerading as a recorded decision.
- Lease↔route mismatch is never checked in the transport: `validateLease`
  checks expiry/non-empty only; `spawn()` never asserts
  `lease.providerId === route.providerId` or
  `lease.credentialSource === route.billingModel`. An injected provider could
  place provider A's BYOK key in provider B's env slot and the audit event
  would faithfully record a billing pair (route model1 + lease byok) that
  never matched. The web-runtime mode lock covers mode, not provider/source.
- A credential-refresh retry re-spawns and emits a second identical event for
  the same logical dispatch; with no runId on the event they are
  indistinguishable duplicates.

Fix: emit on deny as well as allow (with reason), add run/tenant ids, drop or
record `enabled`, assert lease↔route provider+billing binding in `spawn()`
before building env or the event.

## P3

### DI-6. BYOK credential row selection is nondeterministic

`opencode-credential-provider.ts:79-86`: `.eq("is_valid", true).limit(1)
.maybeSingle()` with no `orderBy`. With multiple valid rows per
(user, provider) — key rotation — Postgres returns an arbitrary one, possibly
the superseded key. Mirrors the codex precedent; still worth an ordering
(e.g. newest `created_at`) and, ideally, a partial-unique guarantee upstream.

### DI-7. `enumerateResolvableOpencodeRoutes` overclaims; DeepSeek row contradicts proxy-first

The enumeration filters only subscription + `CONFIRMED`, ignoring residency,
cap, and billing exactness — its doc says "every route that would currently
resolve", which an EU/cap consumer would misread. Separately,
`opencode-deepseek-model1` is `credentialShape: "env"` (Soleur key in process
env) vs DC-5/ADR-349 §3 proxy-first with env as measured fallback; inert
while EXCLUDED, but the row as written pre-decides the unmeasured fallback.

### DI-8. Native session identity is never captured from the opencode stream

`translateOpencodeRunStream` yields text/progress/usage/error only; nothing in
the adapter extracts the native session id that `continue` later needs as
`session.resumeHandle`. Dispatch/persistence contain no `resumeHandle`
handling either, so the handle's provenance is outside this diff (presumably
the future wiring). Until wired, `start`→persist→`continue` continuity rests
on an unspecified store; combined with DI-3's `/tmp` ephemerality this is the
dangling-reference path. Record where the handle is minted/persisted in the
wiring PR.

## Verified not-an-issue (checked)

- No migration/DB schema changes in the diff; no `public.users` writes; the
  only DB read is the RLS-scoped `api_keys` select above.
- `deriveOpencodeCredentialEnvVars` is the single derivation for the sandbox
  deny census and dedupes against both prior deny blocks
  (`agent-runner-sandbox-config.ts` concat) — but note `opencodeCredentialEnvVars`
  and `opencodeDenyReadRoots` have no production caller yet (test-only), so
  Guard 2 is wired at the seam, not in a dispatch path. Same status as the
  factory itself; belongs to the Guard-1 wiring fix.
- Proxy config file names only `{env:…}` slots, never secret values; test
  asserts absence of the decoy key.
- Route table refs (#1–#7) match register.md rows as of this head (including
  the counter-ordered OpenAI #3/#4) — verified by eye; DI-2 is about the lack
  of a mechanical check, not a current mismatch.
- Capability/`"supported"` mismatch (DI-4) and all-config-off state fail
  closed; registry `resolve()` + synthetic-only dataClass match block
  customer selections even if flags were flipped piecemeal.

## Suites run

- `npx vitest run test/opencode-launcher.test.ts test/opencode-route-config.test.ts test/opencode-code-adapter.test.ts` — rc=0, 3 files / 27 tests passed.

## Not verified

- Real-sandbox gauntlet (acknowledged NOT RUN in the brief; synthetic-only) —
  did not run `test/opencode-credential-gauntlet.test.ts` or web-runtime suite.
- No live opencode binary probe, no `/proc`/env-dump measurement, no
  concurrent-spawn or erase-while-running reproduction (findings DI-1/DI-3
  are from code reading; the erase-while-running resurrection is inferred
  from sqlite WAL behaviour, not reproduced).
- `model.c4`/`model.likec4.json` regeneration (12057-line churn) — not
  diff-read; no persistent-data content apparent.
- Full app typecheck/lint battery — belongs to the lead per briefing.
- Whether the generic dispatch layer mints/persists `resumeHandle` somewhere
  outside `agent-engine-*` (DI-8) — grepped dispatch/persistence only.
