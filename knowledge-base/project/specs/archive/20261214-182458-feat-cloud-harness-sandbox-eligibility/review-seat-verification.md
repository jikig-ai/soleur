SEAT verification verdict=0/2/6

Verification pass (fresh eyes, report-only) over PR #14165 cumulative fix range
`5c3d1b2c739d7729a290b9b9c7abb83d8922d867..b0099f1b1161c4ff28a597e93ecefb6bf7e3dc55`
(HEAD verified by `git rev-parse HEAD` = `b0099f1b11`). Fix commits in range:
`e381cf48d5` (bundles, cites #14176–#14181), `e1944d667c` (panel reports +
corrigenda), `258164301b` (round-2, cites #14182), `551a9e5e73` (docs/C4),
`b0099f1b11` (lead micro-fix, round-2 targeted residuals).

Targeted suites run by this seat (foreground, one call): `npx vitest run`
over `opencode-route-config`, `opencode-credential-gauntlet`,
`opencode-code-adapter`, `opencode-launcher`, `opencode-web-runtime`,
`agent-engine-adapter-composition`, `opencode-binary-pin`,
`c4-likec4-version-pin` — **8 files, 140 tests, rc=0** (the real-tree census
row is inside the gauntlet file and was green). Issue closed-states
(#14176–#14182) were taken as given by the brief: no `gh` was run (brief
forbids it in Bash), so closure *status* is not independently verified here;
closure *content* was verified against code below.

## Q1 — Does each fix commit close its finding?

**Round-1 bundle `e381cf48d5` (#14176–#14181): substantially yes**, as
corroborated by the 14 fix-seat reports committed in range
(`review-seat-fix-*.md`), which credit the main arms (single Guard-1
resolver in `opencode-route-config.ts`, env-shape fail-closed via the empty
`OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` set, erase without lease +
hashed/contained tenant segment, NDJSON typed skips + kill-on-abandon,
denial audit + `warnSilentFallback`, register-parity, fixture inertness,
single-sourced engine id, xai orphan row removed, TS-3/4/5/7 fixed) and carry
the residuals forward. Docs commit `e1944d667c` closes the git-history P3s
(letters "not sent" corrigenda, ADR-030 slug disambiguation, "file-for-file"
divergence record) — verified in `review-seat-fix-git-history-analyzer.md`
(0/0/0) and TS-8's server-only point is honestly recorded as not-added in
the design doc (no `server-only` dependency exists) rather than claimed fixed.

**Round-2 `258164301b` (#14182) + lead micro-fix `b0099f1b11`: each named
residual is closed in code, mapped as follows:**

- Branded verdict (fix-test P3-2, fix-security FIX-SEC-01 arm): resolver mints
  WeakSet-branded verdicts (`opencode-route-config.ts` `brandedVerdicts` /
  `isOpencodeRouteVerdict`); composition registers the opencode factory only
  on a branded verdict (`agent-engine-adapter-composition.ts:33`); transport
  spawn re-checks the brand and denies `verdict_invalid`
  (`opencode-code-adapter.ts:357`). Factory takes provider/model/billing ids,
  not a route object (`opencode-web-runtime.ts`).
- `euTenant` fail-closed (fix-user-impact P1): required `boolean` in both
  request and factory options; resolver denies `residency` for anything other
  than explicit `true`/`false` (`opencode-route-config.ts:331`).
- AST census (fix-test P1, fix2-test P1): TS-compiler-API census in
  `opencode-credential-gauntlet.test.ts` — comment/multiline/import-alias/
  assignment-alias/subdir rows must-RED; `b0099f1b11` adds namespace-member
  callee flagging and exact `server/`-path allowlist (no basename-anywhere
  exemption). Named round-2 shapes are closed (see Q2 for the next shapes).
- Pin-only binary (fix-security FIX-SEC-04, fix-arch P2-3): `OPENCODE_BIN`
  env override and `/usr/bin/opencode` fallback deleted;
  `resolveOpencodeBinary` resolves the pinned path or an explicit injected
  `binaryPath` only (`opencode-launcher.ts`).
- NDJSON cap (fix-perf F1): 1 MiB line cap with discard-until-newline and
  offset-tracked scan in `translateOpencodeRunStream`
  (`opencode-code-adapter.ts`, `OPENCODE_MAX_STREAM_LINE_CHARS`); numerics
  clamped (fix-code-quality P3-1 arm).
- Erase registry + realpath (fix-data P2-1/P3-1, fix-code-quality P2-1 arm):
  module-level `liveRunsByTenantRoot` registry; erase kills+awaits all
  registered runs on the root before `rmSync`
  (`opencode-code-adapter.ts:439-452`); duplicate-runId spawn kills the
  displaced predecessor and exit deletes only if still registered; kill
  escalation latched (fix-perf F3 arm); census memoized (F2 arm);
  `isOpencodeEngineEnabled` deleted (dead flag helper); foreign coded errors
  no longer rethrown verbatim (fix-TS TS-6 arm, `isOpencodeCodedError`);
  `describeOpencodeEligibility` single-pass (fix-simplicity P3-1 arm).
- C4 proxy (fix-arch P2-2, fix2-arch "C4 edges FIXED" reaffirmed): proxy
  component and both proxy edges removed from `model.c4`/`views.c4`, json
  regenerated (`551a9e5e73`); `c4-likec4-version-pin.test.ts` extended with
  an exact-shape opencode install row + exactly-one count — that file was
  green in this seat's run (the commit's "58/58" subtotal was not isolated).
- Route-shape validation (`b0099f1b11`, fix2-security FIX-SEC-05 P3):
  resolver denies cross-provider/no-slash model prefixes and reserved or
  malformed `credentialEnvVar` as `route_shape_invalid`
  (`opencode-route-config.ts:311-321`), with tests in
  `opencode-route-config.test.ts` / gauntlet. All production rows pass the
  shape check (provider-prefixed models, plain `*_API_KEY` names), so the
  new denial does not change their `register_unverified` posture.

**Recorded residuals correctly not claimed closed** (per brief, not counted):
real-sandbox gauntlet NOT RUN (synthetic-only), second-order spawn unsandboxed
(#9773), proxy unbuilt (env-shape denied, set empty), no production dispatch
caller (factory `routeTable` / `binaryPath` seams), qualification dispatch
optionality (fix2-arch P2-1), dead enumerator (fix2-arch P3-1 — now
resolver-derived but still unconsumed in production), deny-read opt deleted
with the seam that owns the tenant base named as the future wiring point
(design doc, `551a9e5e73`).

## Q2 — Defects introduced / surviving in the fix areas (fresh eyes)

- **[P2] AST census: next shapes in the same class survive.**
  `findDirectCallSites` (`opencode-credential-gauntlet.test.ts:219-272`)
  tracks named-import bindings and *identifier-initializer* aliases, and
  flags property-access callees named `createOpencodeCodeAdapter`. By node
  type it therefore misses: destructured namespace import
  (`const { createOpencodeCodeAdapter: m } = oc; m(...)` — binding pattern,
  not `isIdentifier` initializer), member-assignment alias
  (`const m = oc.createOpencodeCodeAdapter; m(...)` — initializer is
  PropertyAccess, not Identifier), and element access
  (`oc["createOpencodeCodeAdapter"](...)` — neither Identifier nor
  PropertyAccess callee). Not a regression — the two round-2 shapes are
  genuinely closed — but the census is a tripwire with a known-shape
  envelope, and the fix commits' "AST census" phrasing should not be read
  as shape-complete. Mitigating: runtime brand re-check at spawn
  (`verdict_invalid`) means a direct-adapter bypass still cannot spawn
  without a resolver-minted verdict, which is why this is P2 and not the
  P1 the fix2 test seat assigned to its (now-closed) shapes. Graded by code
  reading of the visitor, not by a planted-file probe in this seat.
- **[P3] `createOpencodeTenantRoots` creates before it refuses.**
  `mkdirSync`+`chmodSync` over root and all subdirs run *before*
  `assertRealpathContained` (`opencode-launcher.ts:73-79`): a pre-planted
  symlink at the tenant root pointing outside the base gets subdirectories
  created and chmodded 0700 in the target before the refusal throws.
  Containment is also checked only at the tenant root, not per subdir
  (`root/home` → symlink still escapes on write). The threat needs write
  access inside the server-owned base, hence P3; the fix's ordering should
  assert on the existing prefix before any mkdir.
- **[P3] Erase registry is a snapshot, not a quiesce.** `stopLiveOpencodeRunsOnTenantRoot`
  kills+awaits the set registered at call time; a run that spawns (and
  registers) during erase's remaining awaits — after the snapshot, before
  `rmSync` — is not killed and can resurrect data (WAL rewrite) after a
  "confirmed" erase. The registry is also keyed by lexical `resolve()` path,
  so sibling transports spelling the same root differently (symlinked base)
  miss each other; and erase awaits `whenExit()` with no timeout. The
  same-run and pre-existing-sibling cases named in #14182 are closed; the
  concurrent-spawn-during-erase case is not.
- **[P3] NDJSON diagnostic is per-record undebounced.** The 258 rewrite adds
  a default `warnSilentFallback` (Sentry-mirroring) diagnostic for *every*
  unknown/assistant record type and parse failure
  (`opencode-code-adapter.ts` `handleLine`). Retry/unknown records can be
  frequent in a real stream; this is the fix-perf F5 shape carried into the
  new code. The cap itself is sound (overflow emits one error event per
  oversized line and discards to newline; offset scan does not rescan).
- **[P3] Reserved-env set is enumerated, not a prefix rule (see also Q3).**
  `OPENCODE_RESERVED_ENV_VARS` lists four `OPENCODE_*` names; any other
  `OPENCODE_*` credential env var (e.g. a future `OPENCODE_API_KEY`-style
  slot) passes the route-shape check. All current production rows are plain
  provider keys, so impact is latent, not live.
- **[P3] `createOpencodeLauncher` kill latch vs `settled`:** first `kill()`
  wins and arms one SIGKILL escalation — correct — but a *second* transport
  `dispose()`/erase kill after a first kill that somehow failed to settle
  cannot re-SIGTERM. Bounded by the latched SIGKILL timer; noted only.

No defect found in branded-verdict minting logic itself (WeakSet membership
survives neither spread, literal, nor JSON; the symbol property alone is
never trusted — `isOpencodeRouteVerdict` checks the WeakSet), in `euTenant`
handling (no server caller omits it; both surfaces are required-typed, and
the resolver re-checks runtime non-booleans), or in the C4 test extension's
RUN-line shape (exact regex + count; see Q3 for the ARG-count nit).

## Q3 — Honesty grading of receipt / mode / remedy lines added by fixes

- **[P2] ADR-349 and C4 still describe two mechanisms as built that the fix
  range itself records as unbuilt/deleted.**
  ADR-349 decision 3 (touched by `e1944d667c`, slug-only edit) still reads
  in present tense: keys "are stamped server-side at a loopback
  credential-injecting proxy; the OpenCode process env carries only a
  non-secret placeholder" — while `258164301b`/`551a9e5e73` correctly record
  the proxy as PLANNED, not built, in the design doc and C4. ADR-349
  decision 5 still says the binary "is resolved from the pinned image path
  *first*" (implying a fallback) although `258164301b` made resolution
  pin-only and its commit message cites ADR-349 §5 as the pin-only basis.
  The C4 `opencodeTenantRoots` description retained by `551a9e5e73` still
  claims "deny-read from the tenant's own sandboxed Bash", and
  `opencode-launcher.ts:53` repeats it, although the same fix range deleted
  the deny-read opt/helper as test-only with no production caller
  (`258164301b`, honestly recorded in the design doc). A reader of the ADR
  or C4 alone would credit a credential-stamping proxy and a session-DB
  deny-read that do not exist; the panel's P2-2/P2-3 claims are therefore
  closed in code+C4-edges but not in the ADR text. FAIL (partial).
- **[P3] `b0099f1b11` commit message overstates the env-var rule**:
  "Resolver denies reserved credential env vars (PATH/HOME/LD_*/NODE_OPTIONS/
  OPENCODE_*)" — the code denies an enumerated set (4 `OPENCODE_*` names),
  not the `OPENCODE_*` prefix. The LD_*/DYLD_ prefix half is accurate.
- **[P3] `258164301b` commit message overstates the factory table**:
  "factory resolves by ids against the production table (no
  caller-fabricated singleton)" — `routeTable` remains a public factory opt
  (documented in-code as test-seam-only, and a known residual per brief), so
  a caller *can* still fabricate the table the ids resolve against; the
  branded verdict proves resolver issuance, not production-table provenance.
  Same shape for "Erase kills all live runs on the root (registry) +
  realpath containment" (snapshot/root-level only, Q2) and the C4 test's
  ARG lines, which are allowlisted by shape but not count-checked
  exactly-one (only the RUN line is), so a duplicate later `ARG
  OPENCODE_VERSION` would pass this file (the pin-agreement file is the
  backstop, green in this run).
- **Passing honesty checks (credit):** `551a9e5e73` design residuals are
  accurate and specific (deny-read deletion + correct future seam, proxy
  planned-not-built, second-order #9773 unchanged, gauntlet NOT RUN);
  `e381cf48d5`'s "census proven against planted multiline bypass" was
  re-proved by fix seats rather than merely asserted; `e1944d667c`
  corrigenda are append-only and dated; the fix2 seat reports committed in
  `b0099f1b11` retain their P1/P2 residuals verbatim rather than being
  rewritten to green. No mode label in the range claims a real-sandbox or
  production-dispatch posture the code lacks.

## Not verified:
- Issue closed-states for #14176–#14182 (no `gh` per brief; taken as given).
- Full gate / battery, CI, tsc/lint — lead's lane per brief; only the 8
  targeted suites above were run (140 tests, rc=0).
- Census survivor shapes in Q2 graded by AST-node code reading, not by
  planted probe files (no writes to `server/` by this seat).
- `model.likec4.json` regeneration fidelity beyond the proxy-edge removal
  diff and the green c4 pin suite; ADR-349 sections outside decisions 2–5.
- Real-sandbox gauntlet, second-order sandboxing, production dispatch
  caller — recorded residuals, not run (synthetic-only by design).
- The "58/58" subtotal claimed for `c4-likec4-version-pin.test.ts` in
  `258164301b` (file green within the combined run; count not isolated).

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-verification.md
