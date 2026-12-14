# Prerequisites Review — #9773 status + Codex credential gauntlet spike design

**Date:** 2026-12-14 · Design inputs for the plan stage; no code written. Companion to the brainstorm's Technical Prerequisites section.

## 1. #9773 per-tenant executor — status: Stage 0 not yet passed

Checked 2026-12-14: epic **#9842 OPEN** ("Tenant sandboxed executor: gVisor per session, supervisor, portable host contract"). Its Stage-0 spike children are all still **OPEN** as of this check:

- #9859 S0 three-way comparison (bespoke vs k3s+agent-sandbox+gVisor vs Kata)
- #9843 S1a gVisor canary on the real workload
- #9863 S1b Kata (Cloud Hypervisor) canary
- #9844 S2 runsc host-level supervisor / cgroup scopes
- #9845 S3 credential broker (widened 2026-11-10 to per-host credential injection)

Stage gates (epic body): Stage 1 (local sandboxed executor, flag-gated canary tenants) starts only on Stage 0 go. ADR-325 keeps bwrap with egress-hop credential injection; ADR-311 is the broker mechanism. #9773 itself remains open, weeks-scale, deferred twice on capacity/COGS grounds.

**Sequencing consequence:** the Option C legal gate (2026-12-28) will almost certainly resolve *before* per-tenant executors exist. Near-term customer sandboxes therefore run on today's substrate — shared in-process runner + ADR-075 filesystem isolation + ADR-272 credential deny — with its recorded residuals (shared mutable `$HOME` CLI state; sibling-existence; heap-class session state). That is acceptable for a pilot with the Claude path (the only measured deny) and is exactly why no *second* harness should carry tenant credentials until #9773 Stage 1 or an equivalent per-tenant HOME/process boundary lands. The plan should sequence: legal gate → Claude-path pilot hardening → #9773 Stage 0/1 → additional harnesses.

## 2. Codex credential gauntlet — spike design (ADR-272 method, Codex adapter)

**Why:** Claude's credential-to-Bash denial is measured (ADR-272: decoy-value stand-in-API runs, argv + real-sandbox CI tests). For Codex nothing equivalent exists. OpenAI's own docs warn against job-level env keys around repo-controlled code. The adapter's shape makes the question precise:

- `codex-app-server-launcher.ts`: spawns `codex app-server --stdio` with `env: options.environment(lease)` — a builder callback that **currently has no production caller** (grep 2026-12-14: only the factory and its test reference it). The builder is where credential scope is decided; it must be wired minimally and audited as part of the spike.
- `codex-web-runtime.ts`: `authMode: "api-key"` resolves a per-user `apiKeyProvider` (`createCodexApiKeyProviderForUser`) — the lease pattern mirrors Claude's BYOK lease.

**Spike (synthetic only, no tenant data, no real keys):**

1. Wire a test-only `environment(lease)` returning `{ PATH, HOME (per-test temp dir), CODEX_API_KEY: <decoy>, ... }` — assert the decoy is the *only* lease-derived value present and no ambient `process.env` leaks in (launcher contract already promises no inheritance; verify).
2. Stand-in: point the app-server at a fake Responses endpoint (or a scripted transport double at the `CodexAppServerStdioLauncher` seam) that records which credential the provider process presents. Drive one turn that invokes a shell tool running `printenv`, `env`, `cat /proc/self/environ`, `ps eww`.
3. Assertions (mirroring ADR-272 §Measurements):
   - Decoy **present** in the provider process's own auth path (turn completes against the stand-in).
   - Decoy **absent** from every shell-tool invocation's environment and from any readable `/proc/<pid>/environ` inside the sandbox argv the launcher produces — with a positive control (deny emptied → decoy visible) so absence is evidence, not a broken probe.
   - Decoy absent from `CODEX_HOME` files the shell can read, or every such file enumerated and dispositioned (auth.json-class residuals named, as ADR-272 does for Claude's HOME files).
   - Stderr/argv/logs carry no decoy (launcher already discards stderr; assert).
4. Guards to leave behind (CI, required job): (a) a config/source fence deriving the injected credential set from the wired `environment(lease)` builder (sentinel lease) and requiring it to equal the allowlist — the ADR-272 injected-set-equals-denied-set shape; (b) a real-sandbox runtime test repeating the decoy probe on every CI run.
5. Exit criteria: all assertions green with the deny/proxy mechanism named (in-process env scrub vs Responses-API proxy vs token broker — pick per measurement, Codex docs' proxy pattern is the fallback if env reaches shell tools). **No tenant Codex credential is enabled until exit criteria pass** — same bar Claude met in ADR-272.

**Effort estimate:** spike days-scale (adapter seams exist; the stand-in endpoint is the long pole). It does not depend on OpenAI's legal reply and can run during the waiting period.
