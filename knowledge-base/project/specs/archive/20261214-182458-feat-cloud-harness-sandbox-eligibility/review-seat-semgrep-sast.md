# Semgrep SAST seat — PR #14165 (`feat-cloud-harness-sandbox-eligibility`)

Head: `5c3d1b2c739d7729a290b9b9c7abb83d8922d867` · Range: `origin/main...HEAD`

## Receipt (quoted verbatim, orchestrator-run; this seat did not run semgrep)

```text
SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=22 rules=221 findings=23
```

Per the canonical agent protocol this is **not** a clean scan: `ok` with
`findings=23`. The brief enumerated 12 finding sites (path-traversal audit hits,
`path.join`/`resolve` patterns); the full 23-row `file:line rule-id` list was not
in the brief, so rows below are keyed by the enumerated sites re-derived by
reading the flagged lines in context. Settled ledger DC-1..DC-10 taken as given
per brief (CTO-ruled DC-2..DC-8); no dissent recorded against the ledger itself.

## Triage

### `apps/web-platform/server/opencode-launcher.ts:33` — NEEDS-FIX (P2, latent)

```ts
const root = join(base, tenantKey);
```

`tenantKey` is interpolated with no validation or hashing, then used for
`mkdirSync(..., { recursive: true, mode: 0o700 })` (lines 43–45) and, via
`eraseOpencodeTenantRoots`, `rmSync(join(roots.home, ".."), { recursive: true,
force: true })` (lines 49–51). A `tenantKey` of `../x` or an absolute path
escapes `base` entirely — worst case a recursive delete outside the tenant base.

Why P2 and not P1 / not FP: no production caller exists in this diff. The only
production wiring is `opencode-web-runtime.ts:90` (`tenantKey: options.tenantKey
?? options.userId`) inside `createOpencodeWebEngineFactories`, whose only
callers are tests (`test/opencode-web-runtime.test.ts`, literal `"tenant-1"` /
`"user-1"`); the runtime also refuses the customer data class outright
(`opencode-web-runtime.ts:63–67`). So no untrusted input reaches the sink today.
But the sibling helper for exactly this concern — `agentSessionTmpDir`
(`server/agent-session-tmp.ts:11–13`, CTO ruling #10445) — hashes the tenant key
precisely because the raw key is not trusted as a path segment. The launcher
sink should get the same treatment before any production caller is wired:
reject keys outside a safe segment charset (or hash as `agentSessionTmpDir`
does) and/or assert `resolve(root)` is inside `resolve(base)` before mkdir/rm.

### `apps/web-platform/server/opencode-launcher.ts:35,36,37,38,39` — FP as flagged (covered by the :33 fix)

```ts
home: join(root, "home"), configHome: join(root, "xdg-config"), …
```

Every second argument is a server-side string literal (`home`, `xdg-config`,
`xdg-data`, `xdg-cache`, `xdg-state`); the only variable input is `root`, i.e.
the :33 site above. No independent traversal vector at these lines.

### `apps/web-platform/server/agent-runner-sandbox-config.ts:366` — FP

```ts
[...relDirs, ...relFiles].map((r) => join(home, r))
```

`r` iterates hardcoded literal arrays (`relDirs`/`relFiles`, lines 342–364 —
`.ssh`, `.netrc`, …); `home` comes from `process.env.HOME ?? "/root"` plus the
literals `/root`, `/home/soleur` (lines 339–341). Operator/container environment,
not tenant input; the result feeds a deny-read list (fail-safe direction).

### `apps/web-platform/server/agent-runner-sandbox-config.ts:419` — FP

```ts
const dirs = bases.map((b) => join(b, "cc-socks"));
```

`b` is filtered to non-empty absolute strings from the server process env
(`XDG_RUNTIME_DIR`, `CLAUDE_CODE_TMPDIR`, `TMPDIR`, `/tmp`; lines 416–418);
second segment is a literal. Builds the peer-socket mask list — an operator-set
base can at most widen/narrow its own mask.

### `apps/web-platform/server/agent-runner-sandbox-config.ts:429` — FP

```ts
if (env.HOME && isAbsolute(env.HOME)) dirs.push(join(env.HOME, ".claude", "projects"));
```

Guarded by `isAbsolute` (line 429; `CLAUDE_CONFIG_DIR` same at 432), remaining
segments are literals, and the output is a deny/mask list for session
transcript dirs. Input is the server process env.

### `apps/web-platform/server/agent-runner-sandbox-config.ts:819` — FP

```ts
const p = join(dir, name);
```

Sole caller is `resolveOnPath("bwrap", env)` (line 857) — `name` is a literal;
`dir` iterates the server process's own `PATH`. Boot self-check probe only
(`accessSync(p, X_OK)`, no write).

### `apps/web-platform/test/opencode-credential-gauntlet.test.ts:142` — FP (test-only)

```ts
e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]
```

`dir` roots at a `mkdtempSync(join(tmpdir(), "opencode-gauntlet-"))` tree
(lines 31–34) populated by the launcher under test with literal subsegments;
`e.name` is a `readdirSync` entry name, which cannot contain a path separator.
Test-only code over its own scratch tree.

### `apps/web-platform/test/opencode-credential-gauntlet.test.ts:230` — FP (test-only)

```ts
.map((f) => ({ path: f, content: readFileSync(join(serverDir, f), "utf8") }))
```

`serverDir = join(__dirname, "..", "server")` and `f` is a `readdirSync(serverDir)`
entry filtered to `*.ts` (lines 227–230) — entry names only, no separators, and
the tree is the repo's own source dir read by a test.

## Summary

- NEEDS-FIX (P2): 1 site — `opencode-launcher.ts:33` unvalidated `tenantKey` segment (latent; no prod caller yet; fix before wiring, mirroring `agentSessionTmpDir` hashing or segment validation + containment assert).
- FP: all remaining enumerated sites — hardcoded literal segments, operator/server-process env (absolute-filtered where flagged), deny-list construction, or test-only code over its own trees.
- No true-positive exploitable finding reachable from untrusted input in this head.

Note on protocol tension: the canonical agent definition says inline-only / do
not write findings files; this seat's brief explicitly requires the findings
file, so the brief was followed and the receipt quoted verbatim above.

## Not verified

- Semgrep/shellcheck were not run by this seat (orchestrator receipt only, per protocol).
- The full 23-row `file:line rule-id` list was not provided in the brief; triage covers the 12 enumerated sites. Any unenumerated rows inherit the FP rationale only if they are the same `join` patterns at these lines — not independently confirmed.
- No test suites run; no runtime reachability beyond static reads of the flagged lines and their immediate callers.
- Real-sandbox gauntlet residual (brief: NOT RUN) not verified by this seat.
- `decision-challenges.md` (DC-1..DC-10) not read directly; ledger taken as settled per brief.
