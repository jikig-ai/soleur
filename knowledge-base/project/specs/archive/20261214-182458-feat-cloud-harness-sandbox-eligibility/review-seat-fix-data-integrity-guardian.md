SEAT data-integrity-guardian verdict=0/1/2

# Data-integrity fix-round seat — PR #14165

Head `e1944d667ccf19b5575b92d63f821952382a98d8` (verified `git rev-parse HEAD`),
range `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD` (fix commit `e381cf48d5`
+ docs `e1944d667c`). Scope per brief: re-run of the prior seat's repros —
erase traversal/resurrection/lease-gating (DI-1), register literal binding
(DI-2), qualification expiry (DI-4), audit-on-denial + lease↔route binding
(DI-5). Verdict counts are remaining issues in the FIX diff only; DI-3/6/7/8
were outside this re-run's repro list and are not re-verdicted here.

## Re-run results

### Erase traversal — FIXED for the string-key vector

`opencodeTenantSegment` refuses `""`/whitespace/`"."`/`".."`/`/`/`\`/NUL
typed (`opencode_tenant_key_invalid`) and hashes the key to a 16-hex segment,
so no caller string can reach the filesystem as a path
(`opencode-launcher.ts:35-47`). `createOpencodeTenantRoots` fails closed on a
missing/relative base (`opencode_tenant_base_unconfigured`, no `/tmp` silent
default) and now chmods the tenant root itself as well as every child.
`eraseOpencodeTenantRoots` resolves both paths and refuses (`opencode_erase_refused`)
target = base or outside-base before `rmSync` (`:85-92`). Tests plant a
sentinel DB/log tree and assert deletion, refusal of crafted escape roots,
and refusal of `../evil`, `".."`, `"."`, `""`, `a/b`, `a\b`
(`opencode-launcher.test.ts:100-128`). The original `join(home,"..")` +
caller-supplied key traversal is closed. Residual symlink variant: see P3-1.

### Erase lease-gating — FIXED

Adapter `erase` calls `transport.erase` directly with no `acquire`/`refresh`
(`opencode-code-adapter.ts:432-436`); the transport signature takes no lease
(`:229-230`). Test asserts `acquire` is never called when it throws
revoked-credential and erase still resolves `confirmed`
(`opencode-code-adapter.test.ts:318-338`). Erasure no longer depends on the
credential being withdrawn.

### Erase resurrection (same run) — FIXED; sibling run — see P2-1

Transport erase kills and awaits the active proc for `context.runId` before
deleting (`opencode-code-adapter.ts:364-375`); the test holds the exit open,
asserts the sentinel survives until exit resolves, then asserts the planted
tree is gone (`opencode-code-adapter.test.ts:243-280`). The single-run
WAL-rewrite resurrection path from DI-1 is closed.

### Register literal binding — FIXED

`opencode-route-config.test.ts:192-246` now parses
`vendor-confirmations/register.md` by row `#`, reads only the Outcome cell's
leading token (index 7, never the Effect cell with its literal
`CONFIRMED →`), maps `SENT`/`REPLIED → UNVERIFIED`, and asserts equality with
each route's `registerCellState` for `register#N` refs; the Gemini
`documented-surface` backstop is handled explicitly, `checked >= 6` prevents
a vacuous pass, OpenAI counter-order (#3 BYOK / #4 Model-1) is pinned, and
#6's route absence is asserted. Flipping either the TS literal or the
register Outcome alone now fails the suite. Verified against the current
register rows #1–#7 (SENT/SENT/REPLIED/REPLIED/SENT/SENT/EXCLUDED).

### Qualification expiry — FIXED

`OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT = Date.parse("2026-12-28T00:00:00Z")`
(finite, gate-bound) replaces `Number.MAX_SAFE_INTEGER`, and
`OPENCODE_ADAPTER_VERSION = opencode-v${OPENCODE_BINARY_VERSION}` is used for
both definition `version` and qualification `adapterVersion`, so a binary
version bump invalidates the qualification until re-probed
(`agent-engine-reviewed-definitions.ts:13-14,43-54`). Registry already
requires finite `expiresAt > now`. Capabilities now carry the
registry-required `"verified"` token, asserted by test
(`opencode-route-config.test.ts:249-265`). The indefinite-evidence and
free-string-version defects from DI-4 are closed.

### Audit-on-denial + lease↔route binding — FIXED on the main paths; edges in P3-2

Factory (`opencode-web-runtime.ts:78-131`) emits a denial route-decision
before every refusal: `flag_off`, resolver reasons (`register_unverified`,
`residency`, `cap_exceeded`, `subscription_provider`, …), `route_missing`,
and `lease_mismatch` (auth mode and billing model). Transport `spawn()`
asserts `lease.providerId === route.providerId` and
`lease.credentialSource === route.billingModel` before building env, and
emits `lease_mismatch` / `credential_shape_env` denials before refusing
(`opencode-code-adapter.ts:287-308`); the allow event now carries
`tenantId` (workspace) and `runId` (`:255-268`, event shape at
`opencode-route-config.ts:351-376`). DI-5's silent-denial and unchecked
lease↔route defects are closed on these paths.

## Remaining findings (FIX diff only)

### P2-1. Erase waits only for its own run — a sibling live run on the same tenant root can still resurrect transcripts

Erase kills/awaits only `active.get(context.runId)`
(`opencode-code-adapter.ts:368-373`), but `active` is keyed by runId
(`:252,317`) and nothing serializes runs sharing one tenant root (no
mutex/queue in the adapter), and a second transport instance for the same
tenant (same base + hashed segment) is not in this map at all. Erasing run A
while run B (same tenantKey, same HOME/XDG/session DB) is still spawning
deletes the tree under B; B's open sqlite handles can rewrite WAL/journal
files after the delete — the same resurrection DI-1 described, one run over.
Fix: on erase, kill + await every active proc in the transport (and, at
wiring time, serialize per tenant root across instances), or refuse erase
while any sibling run for the root is live. Add a two-run test: erase run A,
assert B was killed/awaited and no planted file reappears.

### P3-1. Erase/create containment is lexical only — a pre-planted symlink at the tenant root escapes the base and survives erase

`createOpencodeTenantRoots` uses `resolve()` + `mkdirSync`/`chmodSync`
(`opencode-launcher.ts:60-76`) and `eraseOpencodeTenantRoots` compares
resolved-but-not-realpath strings before `rmSync` (`:85-92`) — no
`lstat`/`realpath` check on the tenant root or its children. If the hashed
tenant-root path (or a child such as `xdg-data`) pre-exists as a symlink to
outside the base, children (session DB, logs) are created/followed outside
the base, and erase removes only the link itself (verified against Node
`rmSync` on a symlinked dir: link removed, target contents intact) —
transcripts survive a `"confirmed"` erase outside the containment boundary.
Precondition is write access to the tenant base, so this is the residual
variant of DI-1's traversal, not the original string-key vector. Fix:
`lstat` each created root (refuse symlinks) and `realpath`-assert the erase
target and the data/config children are inside the realpathed base before
deleting.

### P3-2. Audit edges: allow is recorded before spawn succeeds, and lease-acquire denials record no route-decision

In transport `spawn()`, the `enabled: true` decision is emitted at
`opencode-code-adapter.ts:309`, before `rootsFor(...)` (can throw
`opencode_tenant_key_invalid`), `launcherFor(...)` (in production wiring
this resolves the binary, `opencode-web-runtime.ts:160`, and can throw
`opencode_binary_unavailable`), and `spawnRun()` — a dispatch that fails
there is logged as allowed with no following denial. Symmetrically, the
adapter wrapper's lease-acquire failure (`:390-394`) records only a Sentry
warning, no route-decision — the revoked-credential denial leaves the same
gap DI-5 flagged, one layer up. Fix: emit the allow event after a
successful spawn (or emit a denial on those throw paths), and thread a
denial route-decision through the acquire-failure path.

## Suites run

- `npx vitest run test/opencode-launcher.test.ts test/opencode-route-config.test.ts test/opencode-code-adapter.test.ts test/opencode-web-runtime.test.ts` — rc=0 (warnings in output are the expected route-denied Sentry-warn logs from passing denial tests).

## Not verified:

- Sibling-run resurrection (P2-1) and symlink escape (P3-1) reproduced by code reading + a Node `rmSync`-on-symlink probe, not by a live two-process/`ts`-level repro in this seat; no live opencode binary was spawned.
- Real-sandbox gauntlet and credential gauntlet suites (`opencode-credential-gauntlet.test.ts`) — not run in this fix-round repro set.
- `onRouteDecision` production persistence: still an optional callback with no production caller supplying it (factory remains test-wired only) — emission at the seam is fixed; durable audit storage belongs to the Guard-1 wiring, not counted above.
- DI-3 (workspace scoping, retention, concurrency beyond the erase race), DI-6 (credential row ordering), DI-7 (enumerator overclaim), DI-8 (native session capture) — outside the four repros named for this round; no verdict taken on their fix state.
- Full typecheck/lint battery — belongs to the lead.

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix-data-integrity-guardian.md
