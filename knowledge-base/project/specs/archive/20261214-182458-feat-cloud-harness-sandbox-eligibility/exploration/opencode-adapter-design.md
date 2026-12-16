# OpenCode Adapter Design — Probe & Gauntlet Evidence (ADR-349)

**Date:** 2026-12-14 · Binary probed: `opencode v2.5.1` (`/usr/bin/opencode` wrapper → `/usr/lib/opencode/opencode`) · Plan: `knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md`

This doc records measured evidence only. Provider ids and presence were recorded; no real credential values were read or recorded anywhere in this work (the operator's real auth store was never opened — all probes ran in an isolated HOME).

## Phase 1.1 — Clean-HOME probe

Method: `mktemp -d` isolated root with per-probe `HOME` **and** all four XDG roots (`XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, `XDG_STATE_HOME`) pointed inside it. `--standalone` was passed on every server-touching invocation (`models`, `auth list`, `run`). One measured nuance: in v2.5.1 the `debug paths`/`debug config` subcommands **reject** `--standalone` ("Unrecognized flag: --standalone in command opencode debug paths") — they are local introspection commands, not server commands, so they were run without it. The launcher hard-codes `--standalone` only on `run`, where it is accepted and meaningful.

Measured results:

- **Storage roots** (`opencode debug paths`, clean HOME): `data=<xdg-data>/opencode` (holds `opencode.db`, `log/opencode.log`, repos/snapshots), `config=<xdg-config>/opencode`, `cache=<xdg-cache>/opencode`, `state=<xdg-state>/opencode`, `db=<xdg-data>/opencode/opencode.db`. Consequence (plan TR3): per-tenant isolation needs HOME + all four XDG roots; the data dir is a credential-adjacent store (session DB) and is deny-read from the tenant's tools.
- **`opencode --standalone auth list` (clean HOME):** "No authenticated integrations" — a clean tenant root starts with zero credentials.
- **`opencode --standalone models` (clean HOME):** exactly **11 models, sole provider id `opencode`** (the hosted free-tier surface: `big-pickle`, `*-free` ids). No `openai`/`anthropic`/`xai` providers appear until a key/config exists. The operator's own profile additionally carries the subscription provider id **`opencode-go`** (observed in the plan's verification; not probed here — a real home was never read).

### Subscription-billed denial set (derivation)

The only provider a keyless install exposes is the hosted one; anything under it is billed through OpenCode's own hosted/subscription surface, never through a tenant API key. Combined with the observed `opencode-go`, the empirically derived denial set pinned in `opencode-route-config.ts` (`OPENCODE_SUBSCRIPTION_PROVIDER_IDS`) is:

```
opencode, opencode-go
```

DC-6 enforcement is allowlist-by-route (a route exists only when resolved from the route table with a CONFIRMED cell); this set is the probe-pinned backstop the FR2 enumeration test holds — adding either id as a route provider reddens `test/opencode-route-config.test.ts` row 3.

### Custom-provider config verdict (DC-7): YES, verifiable by tenant config file

Writing this `opencode.json` into the clean config root (no auth store, no login flow):

```json
{"$schema":"https://opencode.ai/config.json","provider":{"gauntlet-local":{"npm":"@ai-sdk/openai-compatible","name":"Gauntlet Local","options":{"baseURL":"http://127.0.0.1:9/v1","apiKey":"{env:GAUNTLET_DECOY_KEY}"},"models":{"decoy-model":{"name":"Decoy Model"}}}}}
```

made `opencode --standalone models` list `gauntlet-local/decoy-model` alongside the hosted ids. The config file references the env var **by name** (`{env:...}`); it never contains a secret value. This is the proxy-shape tenant config the launcher writes (`writeOpencodeProxyTenantConfig`): baseURL = loopback credential-injecting proxy, apiKey = env-name reference, process env carries only the non-secret placeholder.

### Decoy run against a dead endpoint (synthetic only)

`GAUNTLET_DECOY_KEY=decoy-synthetic-not-real-0000 opencode --standalone run --format json -m gauntlet-local/decoy-model "say hi"`, bounded at 25 s against `127.0.0.1:9`:

- stdout emitted NDJSON events (`step_start` with `sessionID`, then `retry` records with `provider.transport` / ECONNREFUSED) until the timeout kill — the `--format json` event shape the adapter translates is real, and the stream carries a session id usable for `--session` continuation.
- The decoy value appeared **0 times** in stdout, stderr, and the on-disk `opencode.log` (grep-verified). Decoy only; no real credential was involved.

`opencode debug config` printed empty output in this build (noted, not relied on). The npm `opencode-ai` package has no 2.5.1 (1.x line tops at 1.19.6), so the Dockerfile pins the GitHub release asset `opencode-linux-x64.tar.gz` v2.5.1 by SHA256 (`44fb9fb3…291def`, verified against the release SHA256SUMS and a local download) — the same binary line that was probed.

## Phase 3 — Credential gauntlet outcome

**CI/unit arm: PASS** (`test/opencode-credential-gauntlet.test.ts`, 12 tests). Sentinel derivation in the ADR-272 method: the injected set is derived by value flow from the launcher's lease-env builder with a decoy sentinel; the denied set is derived from `buildAgentSandboxConfig`'s credentials census with `deriveOpencodeCredentialEnvVars` (the one derivation point in `agent-auth-env-vars.ts`). Arms covered, each with positive controls:

- env shape: injected == denied (`OPENAI_API_KEY`); deny emptied → decoy visible in the simulated tool env (positive control).
- Guard 2 rows 1/3: a lease env name absent from the census reddens; compliant-first-then-second is caught set-wise.
- Guard 2 row 4 / harness row 5 must-PASS arms: proxy shape injects only the placeholder (real key never in process env; tenant config names the env slot only); a non-canonical provider env name (`GAUNTLET_DECOY_KEY`) is still derived and denied.
- Decoy absent from argv, sanitized error messages, and every file under the tenant roots (walked).
- Phase 4.3: per-tenant opencode roots land in `denyRead` via the opt-in seam; default config unchanged when opts absent.
- Guard 1 harness row 5: direct-`createOpencodeCodeAdapter` census over `server/` — no call site outside the binding factory/composition/adapter files; a planted bypass fixture reddens the checker.

**Real-sandbox arm: NOT RUN — qualification stays synthetic-only.** The existing runtime harness (`sandbox-credential-deny-runtime.test.ts`) does run in this environment (1 passed, measured 2026-12-14), but it drives the Claude Agent SDK sandbox builder against an Anthropic stand-in; it cannot exercise OpenCode-spawned Bash tools, whose wrapping under bwrap is precisely the unmeasured question (plan Dependencies & Risks). Completing a turn against a local OpenAI-compatible stand-in also failed at the probe stage (the binary retried ECONNREFUSED against the dead endpoint; no SSE stand-in was built). No pass is claimed for this arm: whether `buildAgentSandboxConfig`'s bwrap shape wraps OpenCode's own tool subprocesses at all remains unmeasured, and per DC-3/DC-5 no real tenant credential may enter an OpenCode run until that measurement (or a CTO-recorded equivalent) exists.

**Mechanism decision (DC-5):** proxy-first. Env-shape routes are permitted by the census machinery only where a provider's real-sandbox gauntlet later proves that shape safe; until then both shapes stay synthetic-only behind the flag.

## What this evidence does not show

- No register cell is CONFIRMED (all SENT/UNVERIFIED, gate 2026-12-28); production routes are all config-off and the `opencode-engine` flag defaults OFF.
- No real credential of any kind was used; every key in probes/tests is a synthetic decoy.
- `#9773` Stage 1 (per-tenant executor) has not landed; shared-HOME interim stays synthetic-only (DC-3).

## Fix-round residuals (2026-12-14, PR #14165 review bundles #14176–#14181)

- **Proxy tenant-config writer deleted (#14177).** `writeOpencodeProxyTenantConfig` was test-only dead code (no production consumer; the loopback credential-injecting proxy does not exist yet). It and its tests are removed. Residual: when a real proxy lands, the tenant-config writer must be reintroduced by that work — the DC-7 config shape above remains the recorded probe evidence for it.
- **Orphan `opencode-xai-byok` production row removed (#14181).** `POST /api/keys` accepts only `anthropic`/`openai` providers, so an xAI BYOK route (register#6) has no write path even if the cell confirms. The row returns in the PR that teaches the keys API `provider=xai`; until then register#6 intentionally has no production route (pinned by the register-parity test).
- **`import "server-only"` not added (#14181).** Checked first, per the bundle: `apps/web-platform/package.json` carries no `server-only` dependency and no `server/*.ts` module imports it (the c4-* comments record the same absence for vitest/esbuild reasons). Adding a broken import would redden every suite; the secret-reading opencode modules stay server-only by construction (importers are server code only). Revisit if the package is ever added.
- **Guard 2 census derivation moved into the builder (#14177).** `buildAgentSandboxConfig` now derives the opencode credential deny names itself from `OPENCODE_PRODUCTION_ROUTES` via `deriveOpencodeCredentialEnvVars`; the test-only `opencodeCredentialEnvVars` opt is deleted. The launcher env builder remains the synthetic sentinel-derivation seam for the census test, but the factory refuses env-shape delivery until a per-provider gauntlet record exists (the approved-provider set is empty; the real-sandbox arm remains NOT RUN).
- **Deny-read roots opt deleted (#14182).** The `opencodeDenyReadRoots` sandbox-config opt and the `opencodeDenyReadRoots()` launcher helper are deleted: the opt had no production caller, and the prod caller seam (`agent-runner-query-options.ts`) has the tenant identity (`workspaceId`) but NO opencode tenant base — the base is injected by the opencode web-runtime caller, which has no production wiring yet — so roots derived at that seam could never match the real spawn roots. Residual CLOSED for wiring (#14220): the dispatch seam (`buildOpencodeSandboxConfig` in `opencode-conversation-dispatch.ts`) derives deny-read roots from `OpencodeTenantRoots` at the seam that knows the tenant base (tenantKey bound to the persisted workspaceId), brands the config, and the OpenCode transport refuses spawn unless denyRead exactly covers every derived root. Remaining residual: OS-level bwrap enforcement on the second-order subprocess (#9773), unchanged below. The credential-env census derivation above (builder-internal, from the production route table) is unaffected and remains.

## Fix-round-2 residuals (2026-12-14, #14182)

- **Second-order unsandboxed spawn unchanged.** OpenCode's own tools still run unsandboxed inside the host-spawned opencode process; wrapping them (bwrap around the second-order subprocess) remains the recorded #9773 residual and was NOT attempted in this round. The `opencodeDenyReadRoots` deletion above does not change that posture.
- **Credential-injecting proxy still planned, not built.** No proxy process stamps real keys server-side yet; proxy-shape routes carry only the non-secret placeholder and env-shape routes fail closed at the resolver until a per-provider gauntlet record exists. The C4 model no longer draws a proxy component or edges for this unbuilt leg (#14182).
