import type { CredentialScheme } from "@/lib/auth-scheme";
import { PROVIDER_CONFIG } from "./providers";
import { assertTrustedPluginPath, isPluginPathTestEnv } from "./plugin-path";
import { API_KEY_ENV_VAR, LEGACY_EXCLUDED_SERVICE_ENV_VARS, OAUTH_ENV_VAR } from "./agent-auth-env-vars";
import { AGENT_GIT_GLOBAL_CONFIG } from "./host-git";
import { WEB_EGRESS_NO_PROXY } from "./sandbox-network-access";
import { SECCOMP_SELECTOR_ENV, seccompArtifactFor, usesUnixDenyArtifact } from "./agent-sandbox-seccomp";

/**
 * The auth scheme an agent run is funded by. `api_key` feeds the raw
 * Anthropic `ANTHROPIC_API_KEY`; `oauth_token` feeds the Claude Code
 * subscription `CLAUDE_CODE_OAUTH_TOKEN`. The scheme is the discriminator
 * that selects the mutually-exclusive env var in `buildAgentEnv`.
 */
export type AgentAuthScheme = CredentialScheme;

/**
 * A resolved agent credential. Carried as a single object (not two scalar
 * args) end-to-end from the lease to `buildAgentEnv` so a forgotten
 * `scheme` is a TYPE error, not a silent default to `api_key` (which would
 * inject the wrong env var — the both-keys/wrong-key trap, plan §Phase 3).
 */
export interface AgentCredential {
  /** Plaintext secret value. */
  value: string;
  /** Which auth env var `value` feeds. */
  scheme: AgentAuthScheme;
}

// ---------------------------------------------------------------------------
// Agent subprocess environment isolation (CWE-526)
//
// The Claude Agent SDK subprocess must NOT inherit server secrets like
// SUPABASE_SERVICE_ROLE_KEY or BYOK_ENCRYPTION_KEY. Node.js child_process.spawn
// replaces process.env entirely when options.env is set, so omitting a var from
// the allowlist is equivalent to blocking it.
// ---------------------------------------------------------------------------

export const AGENT_ENV_ALLOWLIST = Object.freeze([
  "HOME",
  "PATH",
  "NODE_ENV",
  "LANG",
  "LC_ALL",
  "TERM",
  "USER",
  "SHELL",
  "TMPDIR",
  // HTTP(S)_PROXY/NO_PROXY (both cases) are DELIBERATELY absent: ambient proxy
  // env on the dispatcher would steer EVERY session outside the egress guard
  // (#9534 review, structural A8). The only sanctioned carrier is the
  // entitled-session `egressProxy` injection below.
  // #8752 — the bwrap shim's artifact override. Forwarded so an incident-time
  // override reaches the Agent SDK spawn path symmetrically with the C4
  // prelude (which reads the same var); without it the shim would always
  // resolve the baked default while `probeAgentSandboxHardening` certified a
  // different file. Not secret — a path.
  "SOLEUR_BWRAP_SECCOMP_BPF",
] as const);

// #9600 — git config-carrier pin, applied to EVERY agent session (git-auth or not). A repo-local git
// config can name helpers that auto-approved reads execute (core.fsmonitor, diff.external, textconv,
// filter.*.clean, gpg.program), and a bare repository COMMITTED into an untrusted connected repo is a
// working config carrier after a plain clone: the agent only needs the already-approved `cd <dir> && git
// diff`. `safe.bareRepository=explicit` makes git REFUSE such a directory (a fatal "cannot use bare
// repository", git 2.38+; protected configuration, so repo-local config cannot undo it; the Dockerfile
// asserts the floor). GIT_CONFIG_NOSYSTEM keeps the system gitconfig out of the session, and
// GIT_CONFIG_GLOBAL points at the IMAGE-owned identity-only file instead of HOME's gitconfig: HOME is
// writable state, the image file under /usr is bound read-only into the sandbox, and a workspace's own
// local identity still beats it (local > global). It must not be `/dev/null`: that would strip the
// fallback identity from sessions with no git-auth and no seeded workspace identity (Start-Fresh
// workspaces, users with no email), and their `git commit` would fail with "Author identity unknown".
// The identity rides this FILE, never GIT_CONFIG_COUNT pairs: command-scope config beats local config
// and would override every real workspace identity. The file is created by the Dockerfile.
// Set outside the git-auth block on purpose: a session with no installation token is exactly as exposed.
// The GIT_CONFIG_COUNT/KEY/VALUE spelling is used because it needs no file the agent could rewrite.
// Nothing in AGENT_ENV_ALLOWLIST or ALLOWED_SERVICE_ENV_VARS may ever carry a GIT_CONFIG_* name
// (asserted in test/agent-env.test.ts), which is why the spread below needs no later re-assertion.
// One definition, in the shared host-git leaf; re-exported for existing importers.
export { AGENT_GIT_GLOBAL_CONFIG };
export const GIT_CARRIER_ENV_PIN: Readonly<Record<string, string>> = Object.freeze({
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_CONFIG_GLOBAL: AGENT_GIT_GLOBAL_CONFIG,
  GIT_CONFIG_COUNT: "1",
  GIT_CONFIG_KEY_0: "safe.bareRepository",
  GIT_CONFIG_VALUE_0: "explicit",
});

/**
 * At most 20 subagents at once per session or scheduled run. CLI 2.1.354 raised its own default from 20 to 32 or 64, which one
 * host shared by several sessions cannot carry (#14551).
 */
export const SUBAGENT_LIMIT_ENV = Object.freeze({ CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS: "20" });

const AGENT_ENV_OVERRIDES = Object.freeze({
  ...SUBAGENT_LIMIT_ENV,
  DISABLE_AUTOUPDATER: "1",
  DISABLE_TELEMETRY: "1",
  CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
  // The platform-deployed plugin's hooks.json is loaded into every web session
  // (`plugins:[{type:"local"}]`; `settingSources:[]` does not exclude it), and the
  // `unkept-promise-hook.sh` Stop hook is operator-CLI vocabulary whose block reason
  // made the Concierge write `<stop>OPERATOR-GATE...` over its own reply. It reads
  // this variable and exits early. Rides the overrides, not the allowlist, so an
  // ambient value cannot re-enable it. See the ADR-093 amendment (2026-09-30).
  SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK: "1",
  ...GIT_CARRIER_ENV_PIN,
  // The same plugin hooks.json also registers `operator-stage-approval.sh` (ADR-264), the PreToolUse
  // hook that turns the harness approval prompt into the human acknowledgement of a generated
  // operator script's production write. The web runtime has no such prompt yet (the web approval
  // adapter is a tracked follow-up), so the hook must be a no-op here and a staged write exits 75 and
  // writes nothing. Rides the overrides for the same reason as the line above: an ambient value
  // cannot re-enable it. `buildAgentEnv` decides the env of the hosted Concierge sessions only: the
  // server-side scheduled agents that load the plugin through their own `--plugin-dir` spawn build their
  // env with a per-function `buildSpawnEnv` allowlist and never receive these overrides (ADR-277).
  SOLEUR_DISABLE_OPERATOR_STAGE_APPROVAL_HOOK: "1",
  // `destructive-command-guard.sh` is a no-op in hosted sessions by decision D8 (ADR-277), which also states what actually gates hosted Bash. Hosted `canUseTool` asks, through a must-ask lane, before common forms of a default-branch force-push or delete, terraform destroy and a gh ref or repository delete (ADR-284, #9776); the hook itself stays off here and enabling it is a later consolidation.
  SOLEUR_DISABLE_DESTRUCTIVE_GUARD: "1",
  // `review-seat-guard.sh` (ADR-339, #13331) makes a review subagent run every Bash call under a credential-strip prefix. It is off
  // here NOT because a hosted session holds no login (it holds the founder's installation GH_TOKEN) but because that prefix sets
  // GIT_CONFIG_COUNT and would overwrite the safe.bareRepository pair above, and the hosted ask path is unmeasured (ADR-277 D8).
  // The hosted exposure is an ADR-339 residual with its own follow-up.
  SOLEUR_DISABLE_REVIEW_SEAT_GUARD: "1",
  // launch-check files issues in a customer's tracker, so the skill refuses `issues --create` and the report write when the run is unattended (CI set,
  // or this variable). A hosted session has no human at a terminal, so the refusal is switched on here: a seatbelt against an ambient or accidental run, and
  // not a mechanical gate (a Bash call can set the variable inline; no hosted Bash deny is added for it, ADR-314 L9). With it a hosted session may scan,
  // render --dry-run and preview, and a hosted `render` that writes the report is refused too (headless-write-refused).
  LAUNCH_CHECK_HEADLESS: "1",
  // gh sends usage data to GitHub unless this is false; DISABLE_TELEMETRY above is not read by gh (#14892).
  GH_TELEMETRY: "false",
} as const);

// Defense-in-depth: only env var names from PROVIDER_CONFIG (excluding
// the legacy exclusions in `agent-auth-env-vars.ts`) are allowed
// as legacy service token keys. Prevents injection of LD_PRELOAD, NODE_OPTIONS,
// OPENROUTER_API_KEY and GITHUB_TOKEN (#12668) into Claude sessions. The sandbox deny census in
// `agent-runner-sandbox-config.ts` explicitly unions both this allowlist and
// `LEGACY_EXCLUDED_SERVICE_ENV_VARS` so exclusion from injection never drops a
// key from the tool deny census.
export const ALLOWED_SERVICE_ENV_VARS = new Set(
  Object.values(PROVIDER_CONFIG)
    .map((c) => c.envVar)
    .filter((envVar) => !LEGACY_EXCLUDED_SERVICE_ENV_VARS.has(envVar)),
);

// The two auth variables are mutually exclusive: the CLI subprocess
// authenticates with `CLAUDE_CODE_OAUTH_TOKEN` (subscription) XOR
// `ANTHROPIC_API_KEY` (per-token API). Injecting BOTH is the silent-API-billing
// trap (FR2): the SDK prefers one but the operator believes they are on the
// subscription. Their names (`OAUTH_ENV_VAR`, `API_KEY_ENV_VAR`) live in
// `agent-auth-env-vars.ts`, which the sandbox config reads to deny the same set
// to sandboxed Bash (W1, ADR-272).

/**
 * Optional env extras that are NOT service tokens and NOT auth vars.
 *
 * `ghToken` is the freshly-minted GitHub App **installation** token for the
 * agent's connected repo. It is injected as `GH_TOKEN` — the var `gh` prefers
 * over `GITHUB_TOKEN` — so the Concierge agent's `gh` calls authenticate
 * without an interactive `gh auth login` (Issue A). It rides this dedicated
 * param rather than the `serviceTokens` map for three reasons: (1) the map is
 * keyed to `PROVIDER_CONFIG.envVar` which is `GITHUB_TOKEN` (the lower-
 * precedence var), (2) a user's BYOK GitHub PAT row would clobber it, and
 * (3) `GH_TOKEN` is intentionally NOT in `ALLOWED_SERVICE_ENV_VARS`, so the
 * service-token loop cannot carry it. Per `hr-github-app-auth-not-pat` the
 * value is a short-lived App installation token, never a PAT — and it is
 * NEVER logged.
 */
export interface BuildAgentEnvOptions {
  ghToken?: string;
  /**
   * Absolute path to the in-sandbox GIT_ASKPASS helper script. Written by
   * the server under the agent's own `workspacePath` (the only verified
   * sandbox-readable `allowWrite` dir) so a bwrap `git` subprocess can
   * read+exec it. `GH_TOKEN` authenticates the `gh` CLI; raw `git`
   * push/fetch/pull needs THIS separate askpass path. Paired with
   * `gitInstallationToken` — both-or-nothing (a half-wired askpass is a
   * silent auth failure).
   */
  gitAskpassScriptPath?: string;
  /**
   * The freshly-minted GitHub App **installation** token the askpass
   * script reads at runtime from `GIT_INSTALLATION_TOKEN`. It is delivered
   * via env ONLY — never interpolated into the askpass script body, never
   * embedded in a `.git/config` remote URL, NEVER logged. Per
   * `hr-github-app-auth-not-pat` this is an App installation token, never a
   * PAT. Same token value as `ghToken` at the cc call site (one is for
   * `gh`, the other for raw `git`); carried as a distinct field so the
   * both-present guard is explicit.
   */
  gitInstallationToken?: string;
  /**
   * feat-open-web-egress (#9534) — per-session egress forwarder. When the
   * workspace's `web_egress` grant is ON, the dispatcher mints a session
   * token and spawns a loopback forwarder; this field carries its
   * `{port, token, workspaceId}` so the spawned-CLI env gets
   * `HTTP(S)_PROXY=http://<workspaceId>:<token>@127.0.0.1:<port>` (+lowercase
   * twins) — the credentialed URL is BOTH the transport and the forwarder's
   * inbound auth (its token check reads the Proxy-Authorization password).
   * Phase-0 spike (spec TR7): this one env covers BOTH egress paths —
   * in-process WebFetch honors process-env proxy, and SRT chains the
   * sandboxed child's traffic upstream presenting THESE URL creds.
   * Overrides the AGENT_ENV_ALLOWLIST ambient copies for THIS dispatch.
   * The token never enters the sandbox child's env (SRT mints its own
   * child-side proxy creds) — it lives only in the CLI-subprocess env and
   * on the host loopback.
   */
  egressProxy?: { workspaceId: string; token: string; port: number };
  /**
   * The platform-deployed plugin root (`getPluginPath()` →
   * `/app/shared/plugins/soleur` in prod), injected as `CLAUDE_PLUGIN_ROOT`.
   * The deployed skills' shell-outs read this var so they execute the
   * platform-controlled script, NOT the connected repo's committed (untrusted)
   * `./plugins/soleur/` copy (the connected-repo-shadow delivery fix — plan
   * §Phase 2).
   *
   * Every skill now emits the BARE `"${CLAUDE_PLUGIN_ROOT}/…"` anchor with no default
   * arm (#7450 migrated the secret gates, #7453 the rest — ADR-179 A18). The SDK
   * loader most likely substitutes the token at delivery (`plugins:[{path}]` becomes
   * `--plugin-dir`; code inspection, not a server measurement), so for skill TEXT this
   * injection is defence-in-depth: with the var absent an unsubstituted token yields a
   * root-anchored nonexistent path and the step refuses, instead of resolving into the
   * connected repo. It stays FAIL-CLOSED because it still carries (a) the
   * non-substituting branch and (b) payload SCRIPTS that read the variable at runtime —
   * do not read the migration as making it optional.
   * It rides this
   * dedicated per-dispatch param rather than `AGENT_ENV_ALLOWLIST` on purpose:
   * the allowlist copies AMBIENT `process.env` (a whole-process constant),
   * whereas this is a per-dispatch value threaded from
   * `agent-runner-query-options.ts`. Keeping it out of the allowlist also
   * prevents an ambient `process.env.CLAUDE_PLUGIN_ROOT` from leaking into the
   * agent env.
   *
   * FAIL-CLOSED (#6223): in a production env this is a dispatch precondition —
   * absent/empty throws, and a present value is validated via
   * `assertTrustedPluginPath` before injection (see the injection site below).
   * The earlier "graceful CLI degradation / empty is a no-op" rationale was
   * fictional: `buildAgentEnv` is server-only (agent sessions and the chapter pick); the
   * CLI/worktree surface runs the plugin directly, never through this function.
   * Omission is tolerated ONLY under the VITEST/NODE_ENV=test bypass.
   */
  pluginPath?: string;
  /** Per-tenant CLI temp base (`agentSessionTmpDir(workspaceId)`), injected as `CLAUDE_CODE_TMPDIR`. */
  claudeTmpDir?: string;
  /**
   * #10455 (a) — the resolved runtime flag `agent-sandbox-unix-deny` (default OFF). With it ON a session
   * that has NO egress (no `ghToken`, no `egressProxy`) is spawned with the AF_UNIX-deny seccomp artifact
   * via `SOLEUR_BWRAP_SECCOMP_BPF`; every other session keeps the ambient value unchanged. The decision is
   * `seccompArtifactFor` in agent-sandbox-seccomp.ts, shared with `buildAgentSandboxConfig`.
   */
  sandboxUnixDeny?: boolean;
  /**
   * #11637 PR-3b2 Phase 6 (R6, F95, AC-B1): the flag-on row, present ONLY when the session's broker chain is live (armed and
   * acknowledged by the forwarder). The real scoped token is held by the injector alone; the session gets the per-session
   * stand-in `brokerPlaceholder` as `GH_TOKEN` and through the fixed-body askpass as `GIT_INSTALLATION_TOKEN`, the CA bundle
   * (system roots + the session CA, a copy sandboxed clients can read; server/broker-session-files.ts) as every key of
   * `BROKER_LIVE_TRUST_ENV`, and `noProxy` (the inject hosts removed;
   * the same value the SandboxNetworkAccess arm reads) as `NO_PROXY`. `HTTP(S)_PROXY` stays the forwarder and
   * `NODE_USE_ENV_PROXY` is never set. Requires `egressProxy` and `gitAskpassScriptPath`; never with `ghToken` or
   * `gitInstallationToken` (a flag-on session never mints the unscoped token, F2, AC-L15).
   */
  brokerLive?: BrokerLiveEnv;
}

/** The flag-on env row's inputs (see `BuildAgentEnvOptions.brokerLive`). */
export interface BrokerLiveEnv {
  brokerPlaceholder: string;
  /** The session's CA bundle: the system roots followed by the session CA (`prepareBrokerSessionFiles`). */
  caBundlePath: string;
  noProxy: string;
}

/**
 * The trust keys of the brokerLive row, all set to the CA bundle (review B1, design-architecture P2-1): `SSL_CERT_FILE` for
 * Go (`gh`) and OpenSSL clients, `GIT_SSL_CAINFO` for git (it REPLACES libcurl's roots, hence a bundle, not the CA alone), and
 * `NODE_EXTRA_CA_CERTS` for Node. The CI session rows (test/infra/egress-chain/session-rows.ts) take these values from
 * `buildAgentEnv`. The Claude Code CLI process inherits these keys too, not only its sandboxed tool children (CTO R7): the SDK
 * session's env is the CLI's env, so the CLI's own model calls trust this bundle (server/broker-session-files.ts).
 */
export const BROKER_LIVE_TRUST_ENV = ["SSL_CERT_FILE", "GIT_SSL_CAINFO", "NODE_EXTRA_CA_CERTS"] as const;

/** The stand-in's shape (CTO Phase 6 fork 8): printable, never a `gh*_` token prefix. */
const BROKER_PLACEHOLDER_RE = /^soleur-stand-in-[0-9a-f]{32}$/;

function assertBrokerLive(opts: BuildAgentEnvOptions, b: BrokerLiveEnv): void {
  if (opts.ghToken || opts.gitInstallationToken) throw new Error("buildAgentEnv: brokerLive with an installation token");
  if (!opts.egressProxy) throw new Error("buildAgentEnv: brokerLive without the egress forwarder");
  if (!opts.gitAskpassScriptPath) throw new Error("buildAgentEnv: brokerLive without the askpass path");
  if (!BROKER_PLACEHOLDER_RE.test(b.brokerPlaceholder)) throw new Error("buildAgentEnv: brokerLive stand-in is malformed");
  if (!b.caBundlePath.startsWith("/") || b.noProxy.length === 0) throw new Error("buildAgentEnv: brokerLive CA path or NO_PROXY missing");
}

/**
 * Does a session carry egress of any kind? `buildAgentEnv` (the seccomp selector) and the dispatcher (which skips the
 * flag read for an egress session, since the flag cannot change its artifact) both call this function. Egress = a
 * minted GitHub token (`ghToken` -> GH_TOKEN) or a web-egress proxy handle (`egressProxy` -> HTTPS_PROXY).
 * It is NOT the only spelling of the predicate: the same rule is written over the other handles at
 *   - `buildAgentSandboxConfig` (agent-runner-sandbox-config.ts, `posture.hasEgress`: `allowGithubEgress || allowWebEgress`),
 *   - `checkSeccompAgreement` (agent-sandbox-seccomp.ts, `env.GH_TOKEN || env.HTTPS_PROXY`).
 * `checkSeccompAgreement` re-checks them against each other at spawn time, which is what catches drift between the
 * three spellings; a fourth spelling must be added to that check.
 */
export function sessionHasEgress(ghToken: string | undefined, egressProxy: unknown): boolean {
  return Boolean(ghToken) || Boolean(egressProxy);
}

export function buildAgentEnv(
  credential: AgentCredential,
  serviceTokens?: Record<string, string>,
  opts?: BuildAgentEnvOptions,
): Record<string, string> {
  const env: Record<string, string> = {
    // Fixed overrides (telemetry suppression and plugin-hook opt-outs) ride
    // OUTSIDE the auth branch: a subscription token must NOT phone home to the
    // operator's personal Claude account, and no ambient value may re-enable an
    // opted-out hook. These names are not in ALLOWED_SERVICE_ENV_VARS, so the
    // service-token loop below cannot clobber them.
    ...AGENT_ENV_OVERRIDES,
  };

  // Copy allowlisted system vars from process.env first
  for (const key of AGENT_ENV_ALLOWLIST) {
    const value = process.env[key];
    if (value !== undefined) {
      env[key] = value;
    }
  }

  // Inject third-party service tokens AFTER the allowlist loop.
  // Service tokens take precedence over ambient process.env values,
  // and the env var names are validated against ALLOWED_SERVICE_ENV_VARS
  // to prevent injection of dangerous vars like LD_PRELOAD or NODE_OPTIONS.
  if (serviceTokens) {
    for (const [envVar, value] of Object.entries(serviceTokens)) {
      if (ALLOWED_SERVICE_ENV_VARS.has(envVar)) {
        env[envVar] = value;
      }
    }
  }

  // GitHub App installation token (Issue A). Injected as GH_TOKEN OUTSIDE
  // the service-token loop and OUTSIDE the auth switch — it is neither a
  // PROVIDER_CONFIG service var nor an Anthropic auth var. Empty/undefined
  // is a no-op (graceful degradation when no repo is connected). Never log.
  if (opts?.ghToken) {
    env.GH_TOKEN = opts.ghToken;
  }
  // #11637 PR-3b2 (R6, F95): the flag-on row's stand-in, never the token (see BuildAgentEnvOptions.brokerLive).
  const brokerLive = opts?.brokerLive;
  if (brokerLive) {
    assertBrokerLive(opts as BuildAgentEnvOptions, brokerLive);
    env.GH_TOKEN = brokerLive.brokerPlaceholder;
  }

  // In-sandbox raw-git credential path (plan item 1). `GH_TOKEN` authenticates
  // the `gh` CLI but NOT `git push`/`fetch`/`pull`. These six vars are the
  // credential-relevant subset of the server-side `gitWithInstallationAuth`
  // env block in `git-auth.ts` — same names + values, no novel credential
  // path. We intentionally omit that block's seventh var `GIT_TERMINAL_PROGRESS`
  // (a cosmetic progress-meter toggle, irrelevant to a non-interactive sandbox
  // subprocess) and cannot replicate its argv-level `HELPER_RESET`
  // (`-c credential.helper=`) because the agent builds its own `git` argv;
  // `GIT_CONFIG_NOSYSTEM`+`GIT_CONFIG_GLOBAL` (now set for EVERY session by GIT_CARRIER_ENV_PIN) neutralize system/global
  // helpers, and the connected repo is freshly cloned with no repo-local
  // `credential.helper`, so `GIT_ASKPASS` is authoritative. The token rides
  // `GIT_INSTALLATION_TOKEN` (env) and is `printf`'d by the fixed askpass
  // script; it is NEVER interpolated into the script body or a remote URL, and
  // is NEVER logged (`hr-github-app-auth-not-pat`). BOTH-OR-NOTHING: a
  // half-wired askpass (path without token, or token without path) is a silent
  // auth failure, so inject the set only when both inputs are present (empty
  // string counts as absent — graceful-degradation parity with `GH_TOKEN`).
  if (opts?.gitAskpassScriptPath && opts?.gitInstallationToken) {
    env.GIT_ASKPASS = opts.gitAskpassScriptPath;
    env.GIT_USERNAME = "x-access-token";
    env.GIT_INSTALLATION_TOKEN = opts.gitInstallationToken;
    env.GIT_TERMINAL_PROMPT = "0";
    // GIT_CONFIG_NOSYSTEM / GIT_CONFIG_GLOBAL ride GIT_CARRIER_ENV_PIN for every session (#9600).
  } else if (brokerLive && opts?.gitAskpassScriptPath) {
    // The same fixed-body askpass set, carrying the stand-in: the injector replaces the Authorization header (F95).
    env.GIT_ASKPASS = opts.gitAskpassScriptPath;
    env.GIT_USERNAME = "x-access-token";
    env.GIT_INSTALLATION_TOKEN = brokerLive.brokerPlaceholder;
    env.GIT_TERMINAL_PROMPT = "0";
  }

  // feat-open-web-egress (#9534) — credentialed per-session proxy URL. Set
  // AFTER the allowlist + service-token loops: this is a per-dispatch value
  // and MUST beat any ambient HTTP_PROXY the server process carries (the
  // allowlist copies ambient vars — an ambient proxy URL without the session
  // token would 407 at the forwarder). NO_PROXY enumerates the platform
  // control plane so API/telemetry traffic ideally bypasses the tenant
  // gateway. Measured caveat (spec TR7): the SDK's API path still transits
  // the proxy even with these hosts listed — the gateway must therefore
  // allow them (they are ordinary public CONNECTs) and the ADR records the
  // control-plane audit noise as accepted Phase-A posture.
  // > Superseded 2026-11-18 (#12585): re-measured on SDK 0.3.321, the CLI's
  // > own Messages API traffic to a NO_PROXY host (api.anthropic.com) goes
  // > DIRECT and never reaches the gateway (ADR-278 addendum, measurement 4). Since ADR-354 the host it calls is the model relay on
  // > 127.0.0.1, which NO_PROXY covers as well.
  // > Sandboxed commands never see this env: the SDK proxy gives them its
  // > own, and the canUseTool SandboxNetworkAccess arm denies the hosts below.
  if (opts?.egressProxy) {
    const proxyUrl = `http://${opts.egressProxy.workspaceId}:${opts.egressProxy.token}@127.0.0.1:${opts.egressProxy.port}`;
    // Curl-class stacks DO honor this. One source with the SandboxNetworkAccess
    // arm (#12585, CTO T1): server/sandbox-network-access.ts.
    // #11637 PR-3b2 (R6, Guard 6 row 4): a brokerLive session's one per-session value, shared with the arm.
    const noProxy = brokerLive ? brokerLive.noProxy : WEB_EGRESS_NO_PROXY;
    env.HTTP_PROXY = proxyUrl;
    env.HTTPS_PROXY = proxyUrl;
    env.http_proxy = proxyUrl;
    env.https_proxy = proxyUrl;
    env.NO_PROXY = noProxy;
    env.no_proxy = noProxy;
  }
  if (brokerLive) {
    for (const key of BROKER_LIVE_TRUST_ENV) env[key] = brokerLive.caBundlePath;
  }

  // Deployed plugin root for the agent's `bash` shell-outs (Slice B / #6223).
  // Injected OUTSIDE the allowlist loop and the auth switch — it is a
  // per-dispatch platform path (getPluginPath()), NOT an ambient process.env
  // value, so it is deliberately absent from AGENT_ENV_ALLOWLIST. The deployed
  // skills' bare `"${CLAUDE_PLUGIN_ROOT}/…"` anchors (ADR-179 A18, #7453) resolve to
  // the platform-controlled scripts, never the untrusted connected-repo copy.
  //
  // FAIL-CLOSED (#6223, ADR-093): the injection is the per-dispatch boundary at
  // which the export invariant is pinned. A dispatch whose env OMITS
  // CLAUDE_PLUGIN_ROOT leaves an unsubstituted skill token, and every payload
  // script that reads the variable at runtime, without the platform root. Since
  // #7453 no skill carries a `:-` default arm (ADR-179 A18), so the unset case
  // refuses on a root-anchored path rather than resolving into the connected
  // repo — but a refusal is an outage, and a future default arm would re-open
  // the ADR-093 hole silently. Do not "simplify" this on the strength of the
  // migration. So:
  //   - present → validate via assertTrustedPluginPath (rejects non-/app/ in
  //     prod; returns the value unchanged) then set. This is a SECOND, distinct
  //     call from the `assertTrustedPluginPath` guard in `buildAgentQueryOptions`
  //     (agent-runner-query-options.ts) — that one protects the SDK
  //     `plugins:[{path}]` binding sink; THIS one protects the exported
  //     CLAUDE_PLUGIN_ROOT bash-env sink. Both are deliberate; do not collapse
  //     (see ADR-093 amendment + the plan's Alternatives table).
  //   - absent/empty in a PRODUCTION env → THROW (fail closed). Enforcement
  //     travels WITH the value-injection point, so any future buildAgentEnv
  //     caller that bypasses buildAgentQueryOptions is still covered.
  //   - absent/empty in a test env → omit (fixture ergonomics for the many
  //     no-pluginPath unit tests). The VITEST/NODE_ENV=test bypass predicate is
  //     the shared `isPluginPathTestEnv()` from plugin-path.ts (the canonical
  //     source getPluginPath / assertTrustedPluginPath also consume) — a single
  //     definition so the three sinks cannot drift toward a more-permissive copy.
  if (opts?.pluginPath) {
    env.CLAUDE_PLUGIN_ROOT = assertTrustedPluginPath(opts.pluginPath);
  } else if (!isPluginPathTestEnv()) {
    throw new Error(
      "[plugin-path] CLAUDE_PLUGIN_ROOT export required for agent dispatch — pluginPath was empty/undefined",
    );
  }

  if (opts?.claudeTmpDir) {
    env.CLAUDE_CODE_TMPDIR = opts.claudeTmpDir;
    // #11764 — TMPDIR is the lever every descendant mktemp reads (hooks, skill
    // scripts, `srt` fixtures, `claude-http-*`, subagent scratch). Routing it
    // at the same per-tenant base lands that scratch under `/tmp/.cs/<tenant>`
    // — repo-owned and age-reaped by tmpfs-guard's owned-base arm — instead of
    // scattered across shared `/tmp` top level (the 6.3k-entry count-shaped
    // leak). Set AFTER the allowlist loop above so it beats an ambient
    // `process.env.TMPDIR` copy; TMPDIR was already allowlisted, and the
    // sandbox binds `/tmp/.cs` writable for exactly this path.
    // Scope caveat: the injected path is authoritative ONLY on the direct
    // spawn path. On the flag-gated outer-wrap arm, `agent-outer-wrap.ts:458`
    // re-pins `TMPDIR=/tmp` over this built env (the session tmpfs the wrap
    // itself provisions), and inside the inner sandbox `/tmp/.cs` is an
    // ephemeral tmpfs mask — so this value never reaches the sandboxed
    // child's /tmp tree on that arm.
    // Callsite contract: the tenant dir exists because the Claude Code CLI creates CLAUDE_CODE_TMPDIR before spawning — an unsandboxed consumer in the window before creation gets ENOENT (loud, safe direction).
    env.TMPDIR = opts.claudeTmpDir;
  }

  // #10455 (a): per-session seccomp artifact. Egress is read from the SAME handles that set the egress
  // env above (`ghToken` -> GH_TOKEN, `egressProxy` -> HTTPS_PROXY). Only a no-egress session with the
  // runtime flag ON gets the variant; every other session keeps the ambient allowlist copy (the ADR-075
  // #8752 incident-time override). `checkSeccompAgreement` re-checks this against the sandbox config.
  const hasEgress = sessionHasEgress(opts?.ghToken, opts?.egressProxy);
  if (usesUnixDenyArtifact(hasEgress, opts?.sandboxUnixDeny)) {
    env[SECCOMP_SELECTOR_ENV] = seccompArtifactFor(hasEgress, opts?.sandboxUnixDeny);
  }

  // Auth var LAST and mutually exclusive: the credential branch is
  // authoritative over any ambient/service value, and the NON-selected auth
  // var is explicitly removed so exactly one is ever present (both-keys
  // trap). The exhaustive `: never` rail makes a future scheme a TS build
  // break here rather than a silent fall-through to the wrong var.
  switch (credential.scheme) {
    case "api_key":
      delete env[OAUTH_ENV_VAR];
      env[API_KEY_ENV_VAR] = credential.value;
      break;
    case "oauth_token":
      delete env[API_KEY_ENV_VAR];
      env[OAUTH_ENV_VAR] = credential.value;
      break;
    default: {
      const _exhaustive: never = credential.scheme;
      throw new Error(`buildAgentEnv: unhandled auth scheme ${_exhaustive}`);
    }
  }

  return env;
}
