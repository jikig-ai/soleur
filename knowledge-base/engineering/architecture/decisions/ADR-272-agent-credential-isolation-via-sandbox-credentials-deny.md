---
title: Agent credential isolation uses sandbox.credentials deny, scoped to the Anthropic auth variables
status: adopting
date: 2026-10-06
supersedes: none
issue: 9601
related: [9543, 9599, 9614]
related_adrs: [ADR-075, ADR-079]
tags: [security, credentials, sandbox, bwrap, byok, claude-agent-sdk]
brand_survival_threshold: single-user incident
---

# ADR-272: Agent credential isolation uses `sandbox.credentials` deny, scoped to the Anthropic auth variables

## Status

**Adopting — 2026-10-06.** The mechanism is measured live (below) and guarded in CI at the config, the production-wire, the
argv and the real-sandbox level. It becomes `accepted` when the faithful in-image canary (#9614) shows the `--unsetenv` pairs on
the production image; "sessions start normally" is not evidence for this control (see next paragraph), so it is not the
criterion. W1 of the agent-security epic #9601.

**There is no runtime tripwire, by construction.** Measured on SDK 0.3.284: a renamed (`credentialz`), re-shaped (`vars`, a
string instead of an array) or unknown-mode `credentials` block is accepted silently. The session starts, the turn completes, and
the key is still present in sandboxed Bash (`AK=PRESENT`, four variants, no error). So an SDK that renamed or ignored
`sandbox.credentials` would start every session normally with the key exposed, and nothing would reach Sentry:
`failIfUnavailable` covers missing sandbox dependencies (bubblewrap, socat), not option acceptance. The always-on detectors are
the argv test and the real-sandbox test, both in the required webplat job. The capture gate (it fires on a change to the sandbox
config, the names module or an SDK bump) is dark-launch and cannot give a verdict while the fixture is stale (#9614), so it is not
counted. Whoever bumps the SDK owns that signal. (A runtime canary that probes the live image is the stronger control; it is
blocked on the canary fixture, #9614.)

## Context

A hosted agent session runs the Claude CLI with an environment built by `buildAgentEnv` (`apps/web-platform/server/agent-env.ts`).
That environment carries the owner's Anthropic credential (`ANTHROPIC_API_KEY`, or `CLAUDE_CODE_OAUTH_TOKEN` for a subscription),
the short-lived GitHub App installation token (`GH_TOKEN`, `GIT_INSTALLATION_TOKEN`) and the owner's connected-service tokens
(`PROVIDER_CONFIG` env vars). The CLI process needs the Anthropic credential for its own API calls. The agent's `Bash` tool
commands, which a prompt-injected instruction controls, do not. ADR-075 isolates tenants from one another's files; this ADR
isolates a tenant from its own credential, which a session needs and its shell does not.

The only barrier between an injected `printenv` and the owner's key was a regex on the command text in the sandbox hook. A
review of an external article ("three layers of AI agent security") against this code found that gap to be the largest of the
exposures it could name.

## Decision

1. **Deny the Anthropic auth variables to sandboxed Bash with the SDK's per-variable `sandbox.credentials.envVars` entries**
   (`mode: "deny"`, which "unsets the variable for sandboxed commands"). `buildAgentSandboxConfig` returns the entries, built from
   one shared constant, `AGENT_AUTH_ENV_VARS` in `server/agent-auth-env-vars.ts`, whose names `buildAgentEnv` also injects. The
   constant is hand-listed; what keeps it complete is a test that derives the injected set from `buildAgentEnv`'s output (a
   sentinel credential, every scheme, a bare and an all-inputs option shape, any key whose value carries it) and requires it to
   equal the denied set (since 2026-12-15 one part of it; see the note below Decision 3), plus a source fence that allows the credential value to be used in exactly the two auth assignments
   (which a transformed copy, an option-gated branch or a production-only branch would break). A third auth variable on the
   injection side fails one of them. The CLI process keeps the variable for its own calls.
2. **Do not set `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB`.** It strips every credential-shaped variable (by name or by value shape) from
   Bash, hook and stdio-MCP subprocesses. Connected Services depends on service tokens reaching Bash: `agent-runner.ts` tells the
   agent they are available. The scrub would revoke that promise for every connected service.
3. **Leave service tokens, `GH_TOKEN` and `GIT_INSTALLATION_TOKEN` readable for now.** They are not denied. The fix for them is a
   credential broker (#9543); the SDK's `mask` mode (below) is the in-SDK candidate for it.

   > **Superseded in part, as to which variables are denied.** In every session the denied names are now the auth variables, the
   > keys that an OpenCode route carries in the environment (on main since 2026-12-15, #14177: today `OPENAI_API_KEY`,
   > `DEEPSEEK_API_KEY` and `OPENROUTER_API_KEY`, besides the Anthropic key) and the stored `GITHUB_TOKEN` (on main since 2026-12-31,
   > #12668). That token is no longer injected either, because it can write; the session's own token can only read, except that it
   > can open an issue on a public repository (#15000, ADR-309 addendum of 2026-12-30). The other service tokens stay readable, except
   > while the session's Agent web access is running: then they are denied too (`WEB_EGRESS_ENV_DENY_CENSUS`, ADR-278).

4. **Tell the agent, in every hosted prompt, not to solicit the credential or any secret in the chat.** One behavioural directive
   (`CREDENTIALS_PROMPT_DIRECTIVE`, pinned verbatim by a test) rides the legacy runner and all three branches of the Concierge
   builder (router baseline, support persona, CRM lead). An agent that finds the variable empty would otherwise ask the owner to
   paste it, and the paste would land in `messages.body` and the transcript. It names no mechanism and makes no claim about other
   credentials; an earlier wording that did was false and was removed. It is a second, weaker control: a prompt is not a barrier.

## Measurements (2026-10-06, SDK 0.3.284, details in `phase-0-measurements.md`)

A scripted stand-in for the Anthropic Messages API drove one `Bash` tool call through the real SDK and the real
`buildAgentSandboxConfig` object, with decoy variable values. The model is out of the assertion path and no real credential is
involved.

- Without the deny, `ANTHROPIC_API_KEY` **is present** in sandboxed Bash. With it, absent. The CLI turn still completes.
- `CLAUDE_CODE_OAUTH_TOKEN` is **already absent** from sandboxed Bash without the deny (the CLI withholds it), while the CLI
  authenticates with it. Its entry is defense in depth against a CLI behaviour change, not a fix for a live exposure. The
  brainstorm's statement that the OAuth token reaches Bash is corrected here.
- Service tokens and `GH_TOKEN` are present in both arms: the deny touches only the named variables.
- A credentials file under the CLI's `HOME` is readable from sandboxed Bash in both arms (see Residuals).
- No process environment readable from inside the sandbox carries the key. With a positive control: with the deny entries
  emptied, the shell sees the decoy variable and its own and its parent's `/proc/<pid>/environ` carry it; with the production
  config the variable is absent and no readable `environ` carries it (3 pids visible; pid 1, bubblewrap's init, is unreadable).
  Amended #10445: with `network.allowAllUnixSockets` set (no `apply-seccomp` helper, so no helper-created nested user namespace) a
  plain-bubblewrap run can read the launcher's `environ`; the barrier is the bwrap shim's empty `/proc` (#10032), measured under
  the production run tuple (0 pid dirs, 0 readable environs), so the CI test now runs its treatment arm through the shim.
  `ps eww` shows nothing either. This pins the OUTCOME, not a mechanism: hand-built bubblewrap runs by two reviewers, using the
  shipped argv shape without the SDK, saw host pids and reached different conclusions about which flag does the work, so no
  mechanism (PID namespace, user namespace, dumpability) is claimed, and `denyRead` is explicitly not the barrier. A change to
  the sandbox flags needs this re-measured; `sandbox-credential-deny-runtime.test.ts` repeats it on every CI run with real
  bubblewrap. Measured on a dev host (the CI test has not yet been seen to run on a runner as this is written), and not inside the
  production container image (its seccomp and AppArmor profiles differ), which stays an open item with #9614.
- A renamed, re-shaped or unknown-mode `credentials` block is accepted without error and the key stays present (Status).

## Rejected / deferred alternatives

- **`CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1`** — rejected (Decision 2). It would also cover hooks and stdio MCP servers, which the deny
  does not, but those run outside the sandbox and are not agent-authorable in a hosted session (`settingSources: []`).
- **`sandbox.credentials` `mask` mode for service tokens** — deferred to slice 2 with #9543. It shows the sandbox a sentinel and
  substitutes the real value at the sandbox proxy for requests to listed hosts, so it needs per-service `injectHosts` and matching
  `network.allowedDomains` entries. It is the placeholder-and-swap pattern the article describes, without a custom gateway.
- **A runtime flag to disable the block** — not adopted. The rollback is a revert and redeploy; a flag would add a way to turn the
  control off at runtime for the benefit of no failure mode we have measured. A malformed or ignored block does not fail
  loudly (Status), so a flag would not help detect one either.

## Residuals (stated so W1 is not read as complete credential isolation)

- Service tokens, `GH_TOKEN` and `GIT_INSTALLATION_TOKEN` stay readable by a prompt-injected agent until #9543.
  (No longer true for the stored `GITHUB_TOKEN`, nor while Agent web access is running; see the note below Decision 3.)
- The owner's other LLM-provider keys (`OPENAI_API_KEY`, `AWS_ACCESS_KEY_ID`, `GOOGLE_APPLICATION_CREDENTIALS`) are connected-service
  tokens in `PROVIDER_CONFIG`, so they are readable exactly like the other service tokens, and are covered by the same #9543 follow-up,
  not by this deny. (No longer true for `OPENAI_API_KEY`, nor while Agent web access is running; see the note below Decision 3.) Ambient proxy variables (`HTTP_PROXY`, `HTTPS_PROXY`) pass the environment allowlist and may carry proxy credentials.
- Outbound network from sandboxed Bash is closed (`allowedDomains: []`) unless the entitled-token GitHub allowlist applies, and
  `api.anthropic.com` is never on it. That is why the deny removes nothing a session could have used from inside Bash.
- Any credential file readable by the server uid is readable from sandboxed Bash: the sandbox read-binds `/`, and `denyRead`
  lists only sibling workspaces, `/proc` and the C4 staging root. A workspace `.env` is readable by design.
- The deny applies to sandboxed `Bash` only. Hooks and in-process MCP tools run outside the sandbox with the full environment. A
  hosted session loads no project settings or hooks (`settingSources: []`), so the agent does not author them; whether sandboxed
  Bash can write a path a platform hook later executes is unmeasured.

## Out of scope: other places that hold an Anthropic credential

Customer BYOK reaches the CLI only through `agent-runner.ts` → `buildAgentQueryOptions` → `buildAgentEnv`. The rest are different
properties or different credentials:

| Site | Env source | Why not covered here |
|---|---|---|
| `server/inngest/functions/*` agent spawns (`cron-*.ts` via `_cron-claude-eval-substrate.ts`, `event-ship-merge.ts`, `oneshot-*.ts`) | the **operator's** `process.env.ANTHROPIC_API_KEY`; run with `sandbox.enabled:false` behind an allowlist hook | operator credential on platform-authored jobs, not customer BYOK; their containment is the allowlist hook |
| `server/pdf-chapter-router.ts` (`query()` for chapter routing) | passes no `env` and no `sandbox`, so the CLI inherits the server environment | a single-request routing turn, not a Bash surface; hardened in this PR with `tools: []` (no built-in tool) and `settingSources: []` (no settings, hooks or settings-declared MCP servers). A census test (`sdk-query-sites.test.ts`) names every file that can start a CLI session through the SDK, so a new one cannot appear unseen |
| `server/c4-render.ts` (`spawn` of the C4 renderer) | an explicit `env`; no Anthropic variable in the file | does not carry the credential |
| `server/codex-app-server-launcher.ts` | `options.environment(lease)`; no Anthropic variable in the file | a different provider's lease |
| `server/byok-lease.ts`, `server/email-triage/summarize.ts` | direct API calls, not a shell | no shell to read an environment from |

## Consequences

- The owner's Anthropic API key is not readable from a sandboxed shell command, by the routes measured here (the process
  environment, every readable `/proc/<pid>/environ`, `ps`), on a dev host. The deny is not a claim about any other credential, and
  not a claim about the production container image.
- The deny changes the real bwrap argv: it adds `--unsetenv ANTHROPIC_API_KEY` and `--unsetenv CLAUDE_CODE_OAUTH_TOKEN`
  (measured on SDK 0.3.284). The committed canary fixture (`infra/sandbox-canary-argv.json`) is a function of (SDK version,
  sandbox config) and was **not** re-captured here: it was already stale (captured at SDK 0.3.197 against the 0.3.284 pin; see
  ADR-079) and cannot be re-captured today because the canary's projection refuses SDK 0.3.284's
  `--tmpfs <HOME>/.claude/bridge-spawn` (#9614). So the faithful canary cannot yet give a trustworthy verdict on this change; the
  deny is guarded at the argv level without the fixture (Verification).
- The deny removes no legitimate in-session workflow, because sandboxed Bash has no route to the Anthropic API: egress is closed
  unless the entitled-token GitHub allowlist applies (`allowedDomains: []` otherwise, and `api.anthropic.com` is never on that
  list; read from the config, not probed), so a command that needed the key could not have used it. (A grep of `plugins/` finds skills that mention the variable, for example `eval-harness` and `model-launch-review`;
  they are operator-side or CI-side, and whether any is ever invoked from a hosted session was not established; the closed egress is
  what makes it moot.)
- Public security claims stay unchanged until the controls are measured in production (#9603). The Art. 30 register gains a
  measured-control entry only.

## Verification

- `apps/web-platform/test/agent-sandbox-credential-deny.test.ts`: the config object. The injected set derived from
  `buildAgentEnv`'s output equals the denied set, deny mode, service tokens not denied.
  (The denied set also holds the OpenCode route keys since 2026-12-15, #14177, and the stored `GITHUB_TOKEN` since 2026-12-31, #12668.)
- `apps/web-platform/test/agent-runner-query-options.test.ts`: the wire. The `sandbox` option the production options builder
  hands `query()` carries the deny for every combination of the inputs production varies (32 cases: ghToken, askpass, service
  tokens, extra disallowed tools, read-only), and the factory adds no key to the environment `buildAgentEnv` built. The two
  call sites are pinned too: `agent-runner-tools.test.ts` (legacy) and `cc-dispatcher-real-factory.test.ts` (the sandbox is the
  builder's object, unchanged).
- `apps/web-platform/test/sandbox-credential-deny-runtime.test.ts`: the behaviour. Real SDK, real production config, real
  bubblewrap, a scripted API stand-in and a decoy key. A control arm (deny entries emptied) must find the decoy; the production
  config must not. Skips where bubblewrap is unusable, fails where `C4_BWRAP_REQUIRED` is set (CI).
- `apps/web-platform/test/sdk-query-sites.test.ts`: a census of every module that can start a CLI session through the SDK, each
  with the control it relies on.
- `apps/web-platform/test/credentials-prompt-directive.test.ts`: the directive's exact wording, once in each of the three
  Concierge prompt branches.
- `apps/web-platform/test/sandbox-credential-deny-argv.test.ts`: what the real SDK does with it. Drives the canary's own capture
  function (real SDK, real config, a bwrap shim) against a scripted API stand-in and asserts the real setup argv carries
  `--unsetenv` for exactly the auth variables (no service token, no later `--setenv` of them). No credential, no bubblewrap run, no
  model; about 8 seconds locally. It needs `bwrap` and `socat` on PATH for the SDK's own startup check (CI installs both in the
  webplat job). If an SDK bump stops honouring `sandbox.credentials`, this reds; it is the only detector (see Status).
  (2026-12-31, #15051: the expected set is the auth variables, the OpenCode route keys and the stored `GITHUB_TOKEN`; it is
  written once, in `test/helpers/expected-sandbox-deny.ts`.)
- Mutation proof: two batteries against these guards (24 rows), each row confirmed to land, are recorded in
  `knowledge-base/project/specs/archive/20261013-062704-feat-agent-security-three-layers/phase-0-measurements.md` §1.4.
- `scripts/verify-agent-security-slice1.sh` as the local discoverability probe.

## Note — 2026-10-08 (#9723): the `/proc` deny is now realized by the shim, not incidental

The `denyRead` `/proc` landing this ADR relies on for credential-adjacent procfs isolation was, in
effect, dead code: the vendored bwrap argv ends with `--bind /proc /proc`, which re-mounted the host
procfs after the `--tmpfs /proc` deny landing. Since this PR's `infra/bwrap-shim/bwrap` change, the
spawn-time shim appends `--proc /proc` after that tail — a fresh pidns-scoped procfs — so the deny is
REALIZED at namespace build, not merely declared. `/proc/self/environ` still exists for the sandboxed
process itself (the vendored `apply-seccomp` helper requires `/proc/self/fd`), which is why the
discriminator is host-PID absence, not an empty procfs; sibling/host task rows — including their
`environ` files — are unreachable. Measured by the canary `proc_mask` probe and the FR7b isolation
arm; pinned for regression by `test/bwrap-shim.test.ts` tail-ordering rows.

> **See also ADR-311 (#9543, 2026-10-30):** its deferral of the SDK `mask` mode to #9543 is measured for one carrier (see ADR-311 Decision 2).

> **Addendum 2026-11-04 (#12026):** the canary fixture was re-captured at SDK 0.3.311 (with the `${CANARY_SEED_ADMIN}` placeholder), so the "not re-captured / cannot be re-captured" statement above describes 0.3.284 only. See ADR-079's 2026-11-04 addendum.

> **Addendum 2026-11-18 (#12585):** "Outbound network from sandboxed Bash is closed (`allowedDomains: []`)" (Residuals, Consequences) needs one correction: the empty allowlist makes the SDK ask `canUseTool` for every host, and it is the explicit `SandboxNetworkAccess` arm's deny that closes it (before #12585, the deny-default branch). The residual's conclusion stands. Measurements: ADR-278's 2026-11-18 addendum.
>
> **Addendum 2026-12-31 (#15051):** the same sentence, and the reason it gives in Consequences, do not hold while a session's Agent web access is running: sandboxed Bash then reaches the web through the gateway (ADR-278). The deny of the credential applies there too.

> **Addendum 2026-12-22 (#14404, Stage-1 PR B / CTO T1):** Hosted-OpenCode-only provider credentials (`LEGACY_EXCLUDED_SERVICE_PROVIDERS` / `LEGACY_EXCLUDED_SERVICE_ENV_VARS` in `server/agent-auth-env-vars.ts`, starting with `openrouter` / `OPENROUTER_API_KEY`) split the legacy Claude session injection allowlist (`ALLOWED_SERVICE_ENV_VARS` in `server/agent-env.ts`, plus `getUserServiceTokens` and `## Connected Services` in `server/agent-runner.ts`) from the legacy sandbox tool deny census (`server/agent-runner-sandbox-config.ts`). Excluding a provider from legacy injection never removes its env var from `credentials.envVars` or `WEB_EGRESS_ENV_DENY_CENSUS`; `OPENROUTER_API_KEY` stays explicitly denied to legacy sandboxed tools independently of `EXCLUDED_FROM_SERVICES_UI`.

> **Addendum 2026-12-22 (#14404, Stage-2 PR C / CTO T43):** For hosted OpenCode inference, provider keys never enter the sandbox or the web container's decryption boundary. `apps/web-platform/server/index.ts` fails closed at boot if `OPENCODE_BROKER_ENCRYPTION_KEY` is present in the web container; decryption of `"SBYK"` v1 ciphertexts (`server/byok.ts` `decryptOpencodeBrokerKey`) is confined to the sibling `soleur-opencode-broker` container (`UID/GID 1002:1002`, `server/opencode-broker-sidecar.ts`), invoked over per-attempt binary UDS sockets (`server/opencode-broker-plugin.ts`), and zeroized in `finally`. `server/sensitive-keys.ts` and `server/pii-redact.ts` additionally scrub `OPENROUTER_API_KEY`, `OPENCODE_BROKER_ENCRYPTION_KEY`, `sk-or-` tokens, `capabilityToken`, and ciphertext fields across all telemetry surfaces.

## Addendum — 2026-12-23 (ADR-354)

`server/pdf-chapter-router.ts` now passes an `env`: a copy of the server environment with the model address set to the loopback
relay, without the variables that select another endpoint, and with two CLI stream settings (ADR-354). What it inherits is otherwise
unchanged, and `tools: []` and `settingSources: []` still apply.

## Addendum — 2026-12-30 (#14980)

`server/pdf-chapter-router.ts` no longer gets a copy of the server environment. Its caller passes the founder's credential, and the environment is the
reduced one of a chat session (`buildAgentEnv`) with that one sign-in variable, then the relay settings above. This replaces what the table and the
addendum of 2026-12-23 say about its `env`. It still passes no `sandbox`; `tools: []` and `settingSources: []` still apply, and `persistSession` is
now `false`.
