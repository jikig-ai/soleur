import { accessSync, constants, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "fs";
import { c4RenderStagingRoot } from "./c4-staging-root";
import {
  getWorkspacesRoot,
  isGitDataStoreEnabled,
  workspaceEffectiveRoot,
  workspaceTenantDenyRoots,
} from "./workspace-resolver";
import {
  AGENT_AUTH_ENV_VARS,
  LEGACY_EXCLUDED_SERVICE_ENV_VARS,
  deriveOpencodeCredentialEnvVars,
} from "./agent-auth-env-vars";
import { OPENCODE_PRODUCTION_ROUTES } from "./opencode-route-config";
import { basename, dirname, isAbsolute, join, resolve } from "path";
import { homedir } from "os";
import * as Sentry from "@sentry/nextjs";

import { ALLOWED_SERVICE_ENV_VARS } from "./agent-env";
import {
  SECCOMP_BASE_ARTIFACT,
  SECCOMP_SELECTOR_ENV,
  recordSandboxPosture,
  unixdenyArtifactPath,
  usesUnixDenyArtifact,
} from "./agent-sandbox-seccomp";
import { AGENT_SESSION_TMP_ROOT } from "./agent-session-tmp";
import {
  BWRAP_SHIM_PATH,
  checkShimSettings,
  reportShimNotEnforced,
  type ShimSettingsFault,
} from "./agent-shim-enforcement";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";

// Match the agent-runner logging convention (`createChildLogger` — see
// agent-runner.ts / agent-runner-query-options.ts) so the shared test mocks
// that stub `createChildLogger` (not the default export) keep working.
const log = createChildLogger("agent-sandbox");

/** Memoized (#14182, perf F2; CTO T1/W02): union of the production route-table
 *  derivation and the legacy exclusions (OpenRouter, stored GitHub token) so excluding
 *  a provider from `ALLOWED_SERVICE_ENV_VARS` never drops it from the tool deny
 *  census. */
const OPENCODE_CREDENTIAL_ENV_VARS: readonly string[] = Object.freeze(
  Array.from(
    new Set([
      ...deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES),
      ...LEGACY_EXCLUDED_SERVICE_ENV_VARS,
    ]),
  ).sort(),
);

// Sandbox config helper extracted from agent-runner.ts so two consumers
// — `startAgentSession` (legacy domain-leader path) and the cc-soleur-go
// `realSdkQueryFactory` in `cc-dispatcher.ts` — share the same literal
// shape, identical except for the derived `network.allowedDomains`
// (#5041 follow-up). See drift-guard `agent-runner-helpers.test.ts`.
//
// Field semantics:
//   - `failIfUnavailable: true` — refuse to start if bwrap/socat are
//     missing. Tier 4 defense-in-depth (see #2634). Without this flag the
//     SDK silently runs unsandboxed; agent-runner stderr-substring check
//     for `sandbox required but unavailable` mirrors to Sentry under
//     `feature: "agent-sandbox"` (the cc path mirrors the same precedent
//     — see `cc-dispatcher.ts realSdkQueryFactory` body).
//   - `enableWeakerNestedSandbox: true` — Docker containers cannot mount
//     /proc inside user namespaces; this skips `--proc /proc` in bwrap
//     (#1557) — the vendor emits a tail `--bind /proc /proc` instead, which
//     the bwrap shim neutralizes (#9723/#10032). `denyRead` is NOT what keeps
//     the CLI parent's environment out
//     of reach. Measured (ADR-272): no process environment readable from
//     inside the sandbox carries the key. Which bubblewrap flag does that work
//     is not established, so a change to the sandbox flags needs re-measuring
//     (`sandbox-credential-deny-runtime.test.ts` repeats it).
//   - `network.allowedDomains` + `allowManagedDomainsOnly: true` —
//     no outbound network by default; `opts.allowGithubEgress` widens
//     the allowlist to exactly `ENTITLED_EGRESS_DOMAINS` (a session with
//     a token, or a refused broker session that reads without one; see
//     `allowGithubEgress` below). A live broker chain gets the inject
//     hosts and `BROKER_LIVE_UNCREDENTIALED_DOMAINS` instead.
//   - `filesystem.allowWrite: [workspacePath]` + broad PARENT `denyRead` —
//     the agent gets full READ+WRITE of its OWN `/workspaces/<uuid>` while
//     every OTHER tenant workspace (present AND future) is masked. History
//     (#5733): the SDK at v0.2.85 emitted write-plane binds FIRST, then
//     `--tmpfs <denyRead-dir>` LAST — a broad `/workspaces` deny obscured the
//     own workspace and the only post-tmpfs re-bind (`allowRead`) was
//     READ-ONLY, shadowing the rw bind (PR #5848's read-only regression). So
//     the interim fix denied each sibling individually via dispatch-time
//     `readdirSync` — which carried a residual TOCTOU (a sibling created
//     after namespace build was never enumerated).
//     The vendored CLI 2.1.284 builder closes that gap (#5862, ADR-075 exit
//     criterion): per covering `denyRead` landing, the builder emits
//     `--tmpfs <landing>` BEFORE re-binding each covered `allowWrite` path rw
//     (`Re-bound write path wiped by denyRead tmpfs`) and each covered
//     `allowRead` path ro (`Re-allowed read access within denied region`).
//     Broad `denyRead: [<tenant roots>]` is
//     therefore expressible AND safe — the parent tmpfs masks the whole tree
//     at namespace build, so a sibling created mid-session is never visible.
//     The committed argv fixture pins this ordering; a future SDK drift that
//     re-inverts it fails `test/sandbox-canary.test.ts`'s ordering pin and the
//     capture gate's byte-diff.
//
// #10445 — `network.allowAllUnixSockets: true` is deliberate. The vendored
// builder otherwise wraps every Bash command in `apply-seccomp`, whose first
// call (unshare(CLONE_NEWUSER)) the shim filter below denies. That helper WAS
// the per-command AF_UNIX block until 2026-10-06, so this returns to a state
// with no AF_UNIX block; the residual is bounded by (1) a per-tenant CLI temp base
// (`agentSessionTmpDir`, denied as a whole root below) so no sibling can READ a
// persisted Bash output that carries a proxy credential, (2) per-session proxy
// authentication on the bridge sockets as the backstop
// (test/sandbox-wrapped-command-runtime.test.ts), (3) the peer-socket and transcript
// masks below, and (4) `--unshare-net` for abstract sockets (ADR-075 addendum 2026-10-16).
//
// #8752 — the two hardening layers this config cannot express through the SDK
// (the vendored builder owns the whole bwrap argv, transported on `--args
// <fd>`) live OUTSIDE this object, at the spawn layer: the shim
// `infra/bwrap-shim/bwrap` (installed at /usr/local/bin/bwrap, selected by
// the admin settings file: agent-shim-enforcement.ts) closes
// inherited fds not referenced by the argv and injects the shared
// nested-userns filter via --add-seccomp-fd before exec'ing the real
// /usr/bin/bwrap. `probeAgentSandboxHardening` below is the boot-time
// measurement of that pair; the deploy-time measurement is the canary's
// `runHardeningProbes`.

// SDK's `SandboxSettings` is a Zod-inferred type with `[x: string]: unknown`
// index signature. Our helper returns a structurally-compatible object
// without re-deriving from Zod (keeps the helper Zod-import-free).
// Index-signature intersection lets the call site assign without `as`
// at the SDK boundary.
export type AgentSandboxConfig = {
  enabled: true;
  failIfUnavailable: true;
  autoAllowBashIfSandboxed: false;
  allowUnsandboxedCommands: false;
  enableWeakerNestedSandbox: true;
  network: {
    allowedDomains: string[];
    allowManagedDomainsOnly: true;
    /** #10445: makes the vendored builder skip the SDK's `apply-seccomp`
     *  unix-socket helper (see the header note and the ADR-075 addendum). */
    allowAllUnixSockets: true;
  };
  filesystem: {
    allowWrite: string[];
    denyRead: string[];
    /** ADR-113 support persona only: ro re-bind of `workspacePath` inside the
     * denied parent (the vendor's allowWithinDeny restore). */
    allowRead?: string[];
  };
  // W1 (#9601, ADR-272): unset the owner's Anthropic credential for every
  // sandboxed Bash command. Typed (not left to the index signature) so a test
  // reads the entries as data, not `unknown`.
  credentials: {
    envVars: { name: string; mode: "deny" }[];
  };
} & { [x: string]: unknown };

/**
 * GitHub-owned Actions log/artifact download hosts: `api.github.com`
 * 302s `/actions/{runs,jobs}/.../logs` and artifact zips to signed
 * per-account Azure Blob URLs. Enumerated, NOT a wildcard — a
 * `*.blob.core.windows.net` entry would admit EVERY Azure storage
 * account, and exact hosts keep both layers (this domain filter AND
 * the container nftables allowlist) GitHub-scoped even off-host.
 * Fleet verified 2026-10-05: sa0..sa99 resolve EXCEPT sa22 (NXDOMAIN —
 * listing it would page via the resolver failcount). Keep in sync with
 * the productionresultssa block in infra/cron-egress-allowlist.txt and
 * the fleet guards in cron-egress-firewall.test.sh.
 */
const GITHUB_ACTIONS_LOG_ACCOUNTS = Object.freeze([
  "productionresultssa0.blob.core.windows.net",
  "productionresultssa1.blob.core.windows.net",
  "productionresultssa2.blob.core.windows.net",
  "productionresultssa3.blob.core.windows.net",
  "productionresultssa4.blob.core.windows.net",
  "productionresultssa5.blob.core.windows.net",
  "productionresultssa6.blob.core.windows.net",
  "productionresultssa7.blob.core.windows.net",
  "productionresultssa8.blob.core.windows.net",
  "productionresultssa9.blob.core.windows.net",
  "productionresultssa10.blob.core.windows.net",
  "productionresultssa11.blob.core.windows.net",
  "productionresultssa12.blob.core.windows.net",
  "productionresultssa13.blob.core.windows.net",
  "productionresultssa14.blob.core.windows.net",
  "productionresultssa15.blob.core.windows.net",
  "productionresultssa16.blob.core.windows.net",
  "productionresultssa17.blob.core.windows.net",
  "productionresultssa18.blob.core.windows.net",
  "productionresultssa19.blob.core.windows.net",
  "productionresultssa20.blob.core.windows.net",
  "productionresultssa21.blob.core.windows.net",
  "productionresultssa23.blob.core.windows.net",
  "productionresultssa24.blob.core.windows.net",
  "productionresultssa25.blob.core.windows.net",
  "productionresultssa26.blob.core.windows.net",
  "productionresultssa27.blob.core.windows.net",
  "productionresultssa28.blob.core.windows.net",
  "productionresultssa29.blob.core.windows.net",
  "productionresultssa30.blob.core.windows.net",
  "productionresultssa31.blob.core.windows.net",
  "productionresultssa32.blob.core.windows.net",
  "productionresultssa33.blob.core.windows.net",
  "productionresultssa34.blob.core.windows.net",
  "productionresultssa35.blob.core.windows.net",
  "productionresultssa36.blob.core.windows.net",
  "productionresultssa37.blob.core.windows.net",
  "productionresultssa38.blob.core.windows.net",
  "productionresultssa39.blob.core.windows.net",
  "productionresultssa40.blob.core.windows.net",
  "productionresultssa41.blob.core.windows.net",
  "productionresultssa42.blob.core.windows.net",
  "productionresultssa43.blob.core.windows.net",
  "productionresultssa44.blob.core.windows.net",
  "productionresultssa45.blob.core.windows.net",
  "productionresultssa46.blob.core.windows.net",
  "productionresultssa47.blob.core.windows.net",
  "productionresultssa48.blob.core.windows.net",
  "productionresultssa49.blob.core.windows.net",
  "productionresultssa50.blob.core.windows.net",
  "productionresultssa51.blob.core.windows.net",
  "productionresultssa52.blob.core.windows.net",
  "productionresultssa53.blob.core.windows.net",
  "productionresultssa54.blob.core.windows.net",
  "productionresultssa55.blob.core.windows.net",
  "productionresultssa56.blob.core.windows.net",
  "productionresultssa57.blob.core.windows.net",
  "productionresultssa58.blob.core.windows.net",
  "productionresultssa59.blob.core.windows.net",
  "productionresultssa60.blob.core.windows.net",
  "productionresultssa61.blob.core.windows.net",
  "productionresultssa62.blob.core.windows.net",
  "productionresultssa63.blob.core.windows.net",
  "productionresultssa64.blob.core.windows.net",
  "productionresultssa65.blob.core.windows.net",
  "productionresultssa66.blob.core.windows.net",
  "productionresultssa67.blob.core.windows.net",
  "productionresultssa68.blob.core.windows.net",
  "productionresultssa69.blob.core.windows.net",
  "productionresultssa70.blob.core.windows.net",
  "productionresultssa71.blob.core.windows.net",
  "productionresultssa72.blob.core.windows.net",
  "productionresultssa73.blob.core.windows.net",
  "productionresultssa74.blob.core.windows.net",
  "productionresultssa75.blob.core.windows.net",
  "productionresultssa76.blob.core.windows.net",
  "productionresultssa77.blob.core.windows.net",
  "productionresultssa78.blob.core.windows.net",
  "productionresultssa79.blob.core.windows.net",
  "productionresultssa80.blob.core.windows.net",
  "productionresultssa81.blob.core.windows.net",
  "productionresultssa82.blob.core.windows.net",
  "productionresultssa83.blob.core.windows.net",
  "productionresultssa84.blob.core.windows.net",
  "productionresultssa85.blob.core.windows.net",
  "productionresultssa86.blob.core.windows.net",
  "productionresultssa87.blob.core.windows.net",
  "productionresultssa88.blob.core.windows.net",
  "productionresultssa89.blob.core.windows.net",
  "productionresultssa90.blob.core.windows.net",
  "productionresultssa91.blob.core.windows.net",
  "productionresultssa92.blob.core.windows.net",
  "productionresultssa93.blob.core.windows.net",
  "productionresultssa94.blob.core.windows.net",
  "productionresultssa95.blob.core.windows.net",
  "productionresultssa96.blob.core.windows.net",
  "productionresultssa97.blob.core.windows.net",
  "productionresultssa98.blob.core.windows.net",
  "productionresultssa99.blob.core.windows.net",
] as const);

/**
 * Egress allowlist for an entitled (ghToken-minting) session, and for a
 * refused broker session that reads GitHub without a credential. Exact
 * hosts only, no wildcards — each added host is exfiltration surface:
 *  - `github.com` — raw `git push/fetch` via the GIT_ASKPASS path.
 *  - `api.github.com` — `gh` (REST + GraphQL).
 *  - `registry.npmjs.org` — sessions regenerate package-lock.json via
 *    `npx npm@11` (the lockfile-sync gate pins npm@11); npm serves
 *    metadata and tarballs from this one host.
 *  - `...GITHUB_ACTIONS_LOG_ACCOUNTS` — the signed-URL hosts above.
 * Widening further (gist/upload/CDN, GitHub user-content domains)
 * requires its own security review. The one done so far is recorded at
 * `BROKER_LIVE_UNCREDENTIALED_DOMAINS`; it did not widen this list.
 */
const ENTITLED_EGRESS_DOMAINS = Object.freeze([
  "github.com",
  "api.github.com",
  "registry.npmjs.org",
  ...GITHUB_ACTIONS_LOG_ACCOUNTS,
] as const);

/**
 * #11637 PR-3e: the hosts a session with a LIVE broker chain reaches besides
 * the four inject hosts. Exact names, no wildcard, none an inject host, so
 * their TLS is never terminated here and no Soleur credential is added:
 *  - the npm registry and the Actions log accounts, as in the list above
 *    (CTO E12);
 *  - the last two entries: GitHub's Git LFS file host (CTO E9) and its
 *    release file host (CTO E10). A signed link that GitHub issues opens one
 *    object there.
 * This is the security review the list above asks for: CTO E9 and E10, CLO
 * L6. The last two are admitted only for a session that started with a live
 * chain, so never with the flag off at the start and never in a refused
 * session. After the chain ends they stay reachable until web access or the
 * session ends (CLO L6 as amended on review, 2026-12-26: a fixed list, no
 * credential). They are admitted through
 * `allowedDomains` alone; the SandboxNetworkAccess arm keeps to the inject
 * hosts. `infra/cron-egress-firewall.test.sh` lets this file spell each of
 * the two exactly once.
 */
export const BROKER_LIVE_UNCREDENTIALED_DOMAINS = Object.freeze([
  "registry.npmjs.org",
  ...GITHUB_ACTIONS_LOG_ACCOUNTS,
  "github-cloud.githubusercontent.com",
  "release-assets.githubusercontent.com",
] as const);

// feat-open-web-egress (#9534) — Phase-A credential quarantine for sessions
// whose workspace enabled open web egress. With an open egress path, ANY
// secret readable inside the sandbox is one prompt-injected `curl` away
// from an attacker host — so the entitled session runs with NO readable
// credentials in-sandbox (the UI copy promises "sessions run without stored
// credentials in sandboxed commands"; the Phase-B broker #9543 restores
// credentialed push). This census lives HERE (next to the deny emission) so
// a new credential-bearing env var lands in the deny set the moment it is
// added — derived from ALLOWED_SERVICE_ENV_VARS (the injection allowlist),
// never hand-copied.
//
// Fixed names:
//   - `GH_TOKEN`, `GIT_ASKPASS`, `GIT_INSTALLATION_TOKEN`, `GIT_USERNAME` —
//     the in-sandbox gh/raw-git auth set (the askpass pair is deliberately
//     injected for non-entitled sessions; under open egress it becomes an
//     exfiltratable secret, so ALL four go — the both-or-nothing env pair
//     is denied as a unit).
//   - `GIT_TERMINAL_PROMPT` — not a secret, but denying the whole GIT_*
//     auth surface keeps the census one rule ("no GIT_* auth plumbing
//     readable") rather than a per-name judgment call. The `0` value only
//     suppresses credential prompts — irrelevant once the credential set
//     itself is denied.
//   - the two CLI auth vars — denied for EVERY session by the W1 baseline
//     (#9601); the census omits them because the CWE-526 sentinel pins even
//     the identifiers to agent-env.ts and denies-reference right is reserved
//     to AGENT_AUTH_ENV_VARS below.
//     `deny` unsets for SANDBOXED COMMANDS ONLY (the CLI process keeps
//     them; model calls unaffected — see plan §corrections).
//   - every ALLOWED_SERVICE_ENV_VARS name — the full BYOK service-token
//     census (STRIPE_SECRET_KEY, DOPPLER_TOKEN, …), plus the excluded ones
//     (GITHUB_TOKEN, #12668), which are never injected and denied anyway.
// Every GIT_CARRIER_ENV_PIN name (GIT_CONFIG_NOSYSTEM/GLOBAL/COUNT/KEY_0/VALUE_0) is deliberately
// ABSENT: they are git-config neutralizations and the safe.bareRepository pin (#9600), and denying
// them would unset the pin for sandboxed commands (plan review correction (a); asserted in
// test/web-egress.test.ts against Object.keys(GIT_CARRIER_ENV_PIN)).
// Deduped: GITHUB_TOKEN appears in BOTH the fixed list and
// ALLOWED_SERVICE_ENV_VARS (plan review correction (b)). The two Anthropic
// auth vars are absent on purpose — the W1 baseline denies them for every
// session and the credentials block unions both lists.
const WEB_EGRESS_ENV_DENY_CENSUS = Object.freeze(
  Array.from(
    new Set([
      "GH_TOKEN",
      "GH_ENTERPRISE_TOKEN",
      "GIT_ASKPASS",
      "GIT_INSTALLATION_TOKEN",
      "GIT_USERNAME",
      "GIT_TERMINAL_PROMPT",
      "GIT_SSH_COMMAND",
      "SSH_AUTH_SOCK",
      "SSH_AGENT_PID",
      "AWS_SECRET_ACCESS_KEY",
      "AWS_SESSION_TOKEN",
      // Proxy steering is denied too — a *sandboxed* override could point
      // traffic at an attacker listener; the sanctioned proxy path is the
      // CLI-process env, outside sandbox reach.
      "ALL_PROXY",
      "all_proxy",
      ...ALLOWED_SERVICE_ENV_VARS,
      ...LEGACY_EXCLUDED_SERVICE_ENV_VARS,
    ]),
  ),
);

/**
 * #11637 PR-3b2 Phase 6 (CTO and CLO fork 10, AC-B1): the names a brokerLive session's sandboxed commands receive although the
 * web-egress census denies them otherwise. Their values are the per-session stand-in (`GH_TOKEN`, `GIT_INSTALLATION_TOKEN`),
 * the fixed askpass path, `x-access-token` and `0`; the real scoped token is held by the injector alone. `GH_ENTERPRISE_TOKEN`
 * and every other census name stay denied. Any of these values becoming secret or token-derived reopens CLO 8.1.
 */
export const BROKER_PLACEHOLDER_ENV_NAMES = Object.freeze(["GH_TOKEN", "GIT_ASKPASS", "GIT_INSTALLATION_TOKEN", "GIT_USERNAME", "GIT_TERMINAL_PROMPT"] as const);

/** Absolute paths denied to the entitled session's sandboxed commands:
 *  the conventional credential file locations
 *  (`GOOGLE_APPLICATION_CREDENTIALS` holds a PATH, so its target is a file
 *  deny, not an env deny). `~` resolves against the container HOME.
 *  The token dir is denied SEPARATELY — for EVERY session, not only the
 *  entitled one: the dir holds every CONCURRENT session's live token (the
 *  file's existence is the gateway credential), so an unentitled session
 *  under `--ro-bind / /` could otherwise harvest a neighbor's bearer. */
function webEgressDenyReadPaths(): string[] {
  // Resolve against every plausible child HOME — the sandboxed process's
  // effective HOME can diverge from the dispatcher's env under bwrap.
  const homes = Array.from(
    new Set([process.env.HOME ?? "/root", "/root", "/home/soleur"]),
  );
  const relDirs = [
    ".ssh",
    ".gnupg",
    ".aws",
    ".docker",
    ".doppler",
    ".azure",
    ".kube",
    ".config/gh",
    ".config/git",
    ".config/gcloud",
    ".claude",
  ];
  const relFiles = [
    ".netrc",
    ".git-credentials",
    ".gitconfig",
    ".npmrc",
    ".pypirc",
    ".config/git/credentials",
    ".claude/.credentials.json",
    ".claude.json",
  ];
  const paths = homes.flatMap((home) =>
    [...relDirs, ...relFiles].map((r) => join(home, r)),
  );
  // A GOOGLE_APPLICATION_CREDENTIALS path (when set) is a credential FILE —
  // deny its target too (resolve first: a relative value is a dead deny).
  const gac = process.env.GOOGLE_APPLICATION_CREDENTIALS;
  if (gac) paths.push(resolve(gac));
  // Late-create hole: the SDK SKIPS non-existent deny paths, so a credential
  // file materialized after sandbox start would be readable. Pre-create the
  // denied paths (0700 dirs / 0600 files — inert to any real consumer).
  for (const home of homes) {
    for (const r of relDirs) {
      try {
        mkdirSync(join(home, r), { recursive: true, mode: 0o700 });
      } catch {
        /* best-effort */
      }
    }
    for (const r of relFiles) {
      try {
        const fp = join(home, r);
        mkdirSync(dirname(fp), { recursive: true, mode: 0o700 });
        // "{}" not "" for JSON config files — an empty .claude.json would
        // crash the CLI's startup parse before the sandbox even mattered.
        // `flag: "wx"` — exclusive create, atomic: no existsSync-then-write
        // TOCTOU (a same-uid process could swap the path for a symlink and
        // make this write clobber an arbitrary file — CodeQL
        // js/file-system-race).
        writeFileSync(fp, r.endsWith(".json") ? "{}" : "", {
          mode: 0o600,
          flag: "wx",
        });
      } catch {
        /* best-effort — EEXIST means the path is already there (deny applies) */
      }
    }
  }
  return paths;
}


/** Directories the CLI binds its peer-messaging sockets in. Measured in the vendored CLI 2.1.284: the primary path is
 *  `(XDG_RUNTIME_DIR || CLAUDE_CODE_TMPDIR || os.tmpdir())/cc-socks/<pid>.sock`, and the CLI falls back to
 *  `/tmp/cc-socks-<uid>/<pid>.sock` when that path is over 103 bytes or its directory is refused (shared/world-writable
 *  without sticky, or not owned by the caller). The CLI's env is the allowlisted one (`TMPDIR` is forwarded, `XDG_RUNTIME_DIR`
 *  is not), so this returns the UNION of every base: masking a dir the CLI never uses is free, missing one is a
 *  cross-tenant channel. Only absolute bases count (the CLI ignores a relative one). */
export function peerMessagingSocketDirs(
  env: Record<string, string | undefined> = process.env,
  uid: number | undefined = typeof process.getuid === "function" ? process.getuid() : undefined,
): string[] {
  const bases = [env.XDG_RUNTIME_DIR, env.CLAUDE_CODE_TMPDIR, env.TMPDIR, "/tmp"].filter(
    (b): b is string => typeof b === "string" && b !== "" && isAbsolute(b),
  );
  const dirs = bases.map((b) => join(b, "cc-socks"));
  if (uid !== undefined) dirs.push(`/tmp/cc-socks-${uid}`);
  return Array.from(new Set(dirs));
}

/** Directories holding the CLI's session transcripts. With AF_UNIX allowed, a sibling session's proxy credential that
 *  its own `env`/`printenv` output put into a transcript under a SHARED HOME becomes usable against that sibling's
 *  bridge socket, so a tenant's Bash must not read them (the CLI process itself runs outside the sandbox). */
export function sessionTranscriptDirs(env: Record<string, string | undefined> = process.env): string[] {
  const dirs: string[] = [];
  if (env.HOME && isAbsolute(env.HOME)) dirs.push(join(env.HOME, ".claude", "projects"));
  // The CLI falls back to the passwd home when HOME is unset, so an unset HOME must not silently drop the mask.
  else if (!env.HOME) dirs.push(join(homedir(), ".claude", "projects"));
  if (env.CLAUDE_CONFIG_DIR && isAbsolute(env.CLAUDE_CONFIG_DIR)) dirs.push(join(env.CLAUDE_CONFIG_DIR, "projects"));
  return Array.from(new Set(dirs));
}

/**
 * Build the canonical sandbox options block. Drift here propagates to BOTH
 * the legacy domain-leader runner AND the cc-soleur-go factory (they both
 * call this helper), so the constant tenant deny stays byte-identical across
 * paths automatically.
 *
 * `opts.allowGithubEgress` widens ONLY `network.allowedDomains` to the
 * exact hosts of `ENTITLED_EGRESS_DOMAINS`. Callers derive it from
 * entitled-token presence (`Boolean(ghToken)`) or, with web access on,
 * from a refused broker session's `uncredentialedGithubReads` (#11637
 * PR-3e); they never pass `true` unconditionally — for every other host the sandbox proxy ASKS canUseTool
 * (`SandboxNetworkAccess {host}`), and the explicit arm in
 * permission-callback.ts denies it (#12585; ADR-278 addendum 2026-11-18).
 * `allowManagedDomainsOnly` stays on.
 */
export function buildAgentSandboxConfig(
  workspacePath: string,
  opts?: {
    allowGithubEgress?: boolean;
    readOnly?: boolean;
    denyReadExtra?: readonly string[];
    /** feat-open-web-egress (#9534) — the workspace's `web_egress` grant is
     *  ON for this dispatch AND the forwarder is live (fail-closed: the
     *  dispatcher passes false when spawn fails). Phase-A quarantine:
     *  `credentials.envVars` deny census unsets every secret var for
     *  sandboxed commands and `denyRead` gains the credential-file + token-
     *  dir paths. Open egress NEEDS no `httpProxyPort` here — the spawned
     *  CLI's env proxy URL already steers both the in-process and the
     *  SRT-chained sandboxed paths (Phase-0 spike, spec TR7). */
    allowWebEgress?: boolean;
    /** #10455 (a) — the resolved runtime flag `agent-sandbox-unix-deny` (default OFF). Recorded with the
     *  session's egress so `checkSeccompAgreement` can check it against `buildAgentEnv`'s selector. */
    sandboxUnixDeny?: boolean;
    /** #11637 PR-3b2 Phase 6 (CTO fork 9, AC-L6): the egress-chain root, passed whenever the broker flag read on for the
     *  session (a chain was attempted), so its sandboxed commands can never read a chain directory (CA key, hook roots,
     *  the token file). Absent (flag off) the config is byte-identical. */
    brokerChainRoot?: string;
    /** #11637 PR-3b2 Phase 6 (CTO fork 3 and 10, AC-B1, AC-B2): the inject hosts (`GITHUB_INJECT_HOSTS`, carried from
     *  the B-1 seam's live outcome), passed ONLY when the session's chain is live. `allowedDomains` gains exactly these
     *  hosts and `BROKER_LIVE_UNCREDENTIALED_DOMAINS` (PR-3e; not `ENTITLED_EGRESS_DOMAINS`), and the five placeholder names leave the web-egress deny census (their
     *  values are the non-secret stand-in and the fixed askpass path; CLO fork 10 conditions). Never with
     *  `allowGithubEgress` (a flag-on session never holds the unscoped token). */
    brokerLiveHosts?: readonly string[];
    // #14182/#14188/#14220: the ADR-349 `opencodeDenyReadRoots` opt stays
    // deleted here — this generic builder has no opencode tenant BASE.
    // OpenCode deny-read IS wired at the base-owning dispatch seam:
    // `buildOpencodeSandboxConfig` derives the roots, brands the config,
    // and the OpenCode transport refuses spawn unless denyRead exactly
    // covers every derived tenant root. OS-level bwrap enforcement on the
    // second-order subprocess remains the recorded #9773 residual. The
    // generic Claude path is unchanged.
  },
): AgentSandboxConfig {
  const brokerLiveHosts = opts?.brokerLiveHosts;
  if (brokerLiveHosts !== undefined) {
    if (opts?.allowGithubEgress) throw new Error("buildAgentSandboxConfig: brokerLive with the unscoped GitHub egress");
    if (!opts?.allowWebEgress) throw new Error("buildAgentSandboxConfig: brokerLive without the egress forwarder");
    if (brokerLiveHosts.length === 0 || brokerLiveHosts.some((h) => !/^[a-z0-9.-]+$/.test(h))) {
      throw new Error("buildAgentSandboxConfig: brokerLive hosts are malformed");
    }
  }
  // ADR-113 — support-persona containment: additional absolute paths to obscure
  // (`--tmpfs`) from the read-only support session. The support agent runs under
  // `--ro-bind / /` (whole FS readable) with Bash retained as the
  // deny+escalate tripwire (kb-search itself is Read/Grep/Glob-only, #9559), so the
  // internal `knowledge-base/` (confidential operator post-mortems/roadmap/ADRs)
  // is denied here at the tool/root level — NOT by prompt. Deduped with the
  // constant deny set. NOTE: this is defense-in-depth; the LIVE `support-live` flag
  // stays OFF until a deployed-env QA confirms no internal-KB content leaks.
  //
  // #8623: the C4 re-render stages OTHER tenants' committed `.c4` sources
  // under this server-private root for the length of a render. Deny it so no
  // agent can read a concurrent render's stage. The SDK SKIPS a deny landing
  // that does not exist or cannot be mounted ("mounts nothing this wrap can
  // place (absent, or uninspectable, …)" in the vendored builder), so create it
  // first (0700, best-effort) — otherwise the first render after boot would
  // create an undenied root under a sandbox that started earlier.
  const c4StagingRoot = c4RenderStagingRoot();
  let c4StagingRootReady = true;
  try {
    mkdirSync(c4StagingRoot, { recursive: true, mode: 0o700 });
  } catch (err) {
    // The SDK skips a missing deny path, so a root created LATER (by a render)
    // would be readable from this session. Surface it rather than swallow it.
    c4StagingRootReady = false;
    warnSilentFallback(err, {
      feature: "agent-sandbox",
      op: "c4-staging-root",
      message: "agent-sandbox: C4 staging root could not be created; its read-deny may not apply",
    });
  }
  // #5862 (ADR-075 exit criterion): the CONSTANT parent deny. The vendored
  // CLI 2.1.284 builder emits `--tmpfs <landing>` per denyRead entry, then
  // re-binds each covered `allowWrite`/`allowRead` path after the covering
  // landing — so masking the whole workspaces root also masks every sibling
  // created after the namespace build (the enumeration-era TOCTOU). A deny
  // landing that does not exist mounts nothing and is skipped by the builder,
  // which reproduces the old benign-ENOENT posture on dev hosts with no
  // /workspaces volume — but in PRODUCTION the volume is bind-mounted at
  // boot, so a missing root is a vanished-mount fault worth paging on
  // (the signal the deleted `degraded` arm carried; restored here as a
  // cheap existence bit, not enumeration).
  //
  // #9725 (ADR-068 aftermath): the deny set is every root where tenant
  // working trees can live — workspaceTenantDenyRoots() returns the volume
  // root AND the raw worktree root UNCONDITIONALLY (the flag-collapsed form
  // would leave the pre-flip staging + post-rollback windows unmasked, and
  // denying only WORKSPACES_ROOT post-cutover would mask an empty directory
  // while sibling trees sit readable under /var/lib/soleur/worktrees).
  // Constant per dispatch (roots, not dir entries), so the mid-session
  // TOCTOU posture is unchanged.
  // #5863 (T2.4): this deny also stays unconditional while `AGENT_OUTER_WRAP`
  // exists — it is load-bearing on the flag-off arm (the inner sandbox is
  // the only boundary there) and vestigial under the wrap (the outer mount
  // table never carries sibling paths at all; a deny against an absent
  // landing is a builder skip). Removal is the flag-deletion follow-up
  // (#9798), never part of this PR — the `denyRead` arm must not fork
  // per-flag.
  // The SDK skips a deny landing that does not exist, so create each masked dir first (0700, the mode the CLI
  // itself uses). A failure here leaves that dir's mask OFF for a cross-tenant channel, so it is reported to
  // Sentry (unlike the c4 staging root above) and routed by the Sentry rule `masked-dir-precreate-failed`
  // (infra/sentry/issue-alerts.tf, filters feature=agent-sandbox AND op=masked-dir-precreate; #10455). The entry
  // stays in denyRead (fail-open per dir, never by dropping it).
  // The emit is on the MESSAGE path: the first argument is the literal `null`, NEVER the caught Error. An Error
  // makes reportSilentFallback log `logger.error({ err })`, whose pino mirror captures it as
  // `feature=pino-mirror` and Sentry then drops the second, tagged capture (#8629 class), so the rule could never
  // match. The errno goes in `extra.code` / `extra.syscall` instead; `dir_kind` is a closed three-value tag (never
  // the env-derived path, which is unbounded). The message is constant per kind with no path, so the three kinds
  // are three Sentry issues and an acknowledged benign one cannot silence a later one.
  // Contract tests: sentry-masked-dir-precreate-alert-op-contract.test.ts, agent-sandbox-precreate-sentry-path.test.ts.
  const peerSocketDirs = peerMessagingSocketDirs();
  const transcriptDirs = sessionTranscriptDirs();
  for (const [kind, dirs] of [
    ["peer-socket", peerSocketDirs],
    ["transcript", transcriptDirs],
    ["session-tmp", [AGENT_SESSION_TMP_ROOT]],
  ] as const) {
    for (const dir of dirs) {
      try {
        mkdirSync(dir, { recursive: true, mode: 0o700 });
      } catch (err) {
        const e = err as NodeJS.ErrnoException;
        reportSilentFallback(null, {
          feature: "agent-sandbox",
          op: "masked-dir-precreate",
          tags: { dir_kind: kind },
          extra: { dir, code: e?.code ?? "unknown", syscall: e?.syscall ?? "unknown" },
          message: `agent-sandbox: ${kind} masked dir could not be created; its read-deny may not apply`,
        });
      }
    }
  }
  const denyRoots = workspaceTenantDenyRoots();
  const denyRootsExist = denyRoots.map((root) => existsSync(root));
  denyRoots.forEach((root, i) => {
    // Page only on roots expected to exist NOW: the volume root always, the
    // worktree root once the flag is on (pre-flip, a not-yet-staged NVMe root
    // is expected-absent — reporting it would desensitize the real
    // vanished-mount tripwire this arm restores).
    const expected = i === 0 || isGitDataStoreEnabled();
    if (expected && process.env.NODE_ENV === "production" && !denyRootsExist[i]) {
      reportSilentFallback(new Error(`tenant deny root missing: ${root}`), {
        feature: "agent-sandbox",
        op: "tenant-deny",
        extra: { denyRoot: root, workspace: basename(workspacePath) },
      });
    }
  });
  // Guard the catastrophic misconfiguration: a workspacePath that IS or
  // CONTAINS a deny root would make the vendor's restore re-bind the whole
  // root after the tmpfs — unmasking every sibling rw. Impossible under the
  // uuid layout (join(root, uuid)); fail loud if it ever drifts.
  const wsNorm = workspacePath.replace(/\/+$/, "");
  for (const rootNorm of denyRoots) {
    if (wsNorm === rootNorm || rootNorm.startsWith(`${wsNorm}/`)) {
      throw new Error(
        `buildAgentSandboxConfig: workspacePath ${workspacePath} equals/contains deny root ${rootNorm} — refusing to build a sandbox that would unmask every tenant`,
      );
    }
  }
  // denyReadExtra contract: absolute paths to existing DIRECTORIES (a file →
  // `--tmpfs` → spawn failure). An extra under the own workspace only masks
  // if the vendor emits it after the ws restore — do not rely on that order.
  //
  // #9723: the vendored builder's `enableWeakerNestedSandbox` tail re-binds
  // the real `--bind /proc /proc` AFTER every denyRead entry — so under a
  // verbatim argv the `/proc` tmpfs here is intent only. #10032: the shim
  // now DROPS that tail bind (and every procfs mount at /proc) instead of
  // re-masking with `--proc` — the fresh-procfs splice EPERMs under docker's
  // masked /proc — so this `--tmpfs /proc` lands as the REALIZED mask (an
  // empty, mountless /proc), with the vendored multicall's `/proc/self/fd/N`
  // exec path re-homed as a literal `--ro-bind` mount (see
  // infra/bwrap-shim/bwrap + test/bwrap-shim.test.ts). `/sys` (#1285)
  // has no such re-bind — nothing restores it after the tmpfs, so the
  // `--tmpfs /sys` landing is a real mask. It also masks `/sys/fs/cgroup`,
  // which changes heap sizing for sandboxed subprocesses (no visible cgroup
  // limit → they size off host RAM); the kernel cgroup still enforces.
  const denyRead = Array.from(
    new Set([
      ...denyRoots,
      c4StagingRoot,
      "/proc",
      "/sys",
      ...(opts?.denyReadExtra ?? []),
      // feat-open-web-egress (#9534): the shared session-token dir is denied
      // for EVERY session — a file's existence IS a live gateway credential,
      // so no session may read another's bearer. Credential files are denied
      // ONLY for the entitled session (the extra denies would be dead config
      // where no gateway exists — tracked as a hardening follow-up).
      process.env.EGRESS_TOKEN_DIR ?? "/var/lib/soleur/egress-tokens",
      // #10445: the CLI's peer-messaging sockets (`<dir>/cc-socks/<pid>.sock`, 0700, same uid for every tenant
      // session in the container) were unreachable while the apply-seccomp helper blocked AF_UNIX for the
      // command; with allowAllUnixSockets set they would be connectable from a sibling's Bash. Masked for every
      // session (pre-created above: the SDK skips a deny landing that does not exist yet). The shared-HOME
      // session transcripts are masked for the same reason (a sibling's proxy credential can land in one).
      ...peerSocketDirs,
      ...transcriptDirs,
      // #10445: sibling sessions' CLI temp bases (persisted Bash output incl. proxy credentials). The session's own
      // `<root>/<id>/claude-<uid>` is re-bound writable by the builder (the CLI's own allowWrite), nothing else is.
      AGENT_SESSION_TMP_ROOT,
      ...(opts?.allowWebEgress ? webEgressDenyReadPaths() : []),
      ...(opts?.brokerChainRoot ? [opts.brokerChainRoot] : []),
    ]),
  );
  // Structured, no-SSH observability of the isolation decision per dispatch
  // (observability-coverage-reviewer §Step 4.6 — the affected surface is the
  // agent sandbox). `deniedCount` is config-derived (raw roots + c4 staging +
  // /proc + /sys + realpath aliases) per session — a drift in it is a config
  // diff, not live directory state.
  const posture = {
    hasEgress: Boolean(opts?.allowGithubEgress) || Boolean(opts?.allowWebEgress),
    unixDenyFlag: opts?.sandboxUnixDeny === true,
  };
  log.info(
    {
      feature: "agent-sandbox",
      op: "tenant-deny",
      // #10455 A7: the seccomp artifact this config is PAIRED with at build time (same predicate as the selector),
      // not necessarily the one the session ran: the spawn-time correction toward the base artifact and an ambient
      // override are applied later in buildAgentQueryOptions. This info line is host-local (the log pipeline keeps
      // level>=40); the same field is on the classified bash-tool-result mirror event (cc-dispatcher.ts), which is the
      // surface that reaches Sentry / Better Stack.
      seccompArtifact: usesUnixDenyArtifact(posture.hasEgress, posture.unixDenyFlag) ? "unixdeny" : "base",
      // Self-describing per-root rows (not parallel arrays) — a Sentry query
      // reads root+existence as one record, no positional correlation.
      tenantDenyRoots: denyRoots.map((root, i) => ({
        root,
        exists: denyRootsExist[i],
      })),
      // The git-data flag state + the effective resolution root — the pair a
      // cutover-window reader needs to tell a legit flag-off deny from drift.
      gitDataStoreEnabled: isGitDataStoreEnabled(),
      workspaceEffectiveRoot: workspaceEffectiveRoot(),
      // Own workspace UUID — the join key so this isolation decision is
      // attributable to a session (every sibling shares the deny roots).
      workspace: basename(workspacePath),
      deniedCount: denyRead.length,
      c4StagingRootReady,
      // Detection surface for the vanished-volume fault (replaces the deleted
      // enumeration arm's `degraded`): emitted per dispatch, always. Resolved
      // from the resolver's own getter, not the deny-set position (a "/" env
      // value is excluded from the set and would mislabel index 0).
      workspacesRootExists: existsSync(getWorkspacesRoot()),
      workspaceUnderDenyRoot: denyRoots.some((root) => wsNorm.startsWith(`${root}/`)),
      // The drift tripwire #9725 names: the workspace resolves under the
      // resolver's EFFECTIVE root (flag-shaped), not just any deny root — a
      // post-flip workspace still under the volume root must read false.
      workspaceUnderEffectiveRoot: wsNorm.startsWith(`${workspaceEffectiveRoot()}/`),
    },
    "agent-sandbox: computed tenant denyRead",
  );
  const config: AgentSandboxConfig = {
    enabled: true,
    // Refuse to start if sandbox deps (bubblewrap, socat) are missing.
    // Without this flag, the SDK silently runs unsandboxed on dependency
    // drift (per `Options.sandbox.failIfUnavailable` in
    // @anthropic-ai/claude-agent-sdk) — Tier 4 defense-in-depth
    // disappears with no Sentry signal. See #2634.
    failIfUnavailable: true,
    // #10054: false so a sandboxed Bash call still reaches `canUseTool` (the SDK auto-allows it
    // before the callback otherwise, and the must-ask lane / safe-Bash allowlist / autonomous
    // toggle never run). The sandbox itself stays on. Pinned against the real SDK by the
    // real-SDK C9 probe under scripts/ (ADR-284 post-merge verification).
    autoAllowBashIfSandboxed: false,
    allowUnsandboxedCommands: false,
    // A fresh procfs mount inside a nested user namespace is refused (EPERM) under
    // docker's default masked /proc, so enableWeakerNestedSandbox makes the vendored
    // builder emit a tail `--bind /proc /proc` instead of `--proc /proc` (#1557). The
    // bwrap shim then DROPS that tail bind (#10039), so the vendored `--tmpfs /proc`
    // is the realized mask: an empty /proc tmpfs with no /proc/<pid> entries inside the sandbox (the container procfs sits beneath it). `denyRead` alone is
    // not what protects the CLI parent's environment;
    // the outcome (no readable environ carries the key) is measured in ADR-272
    // and pinned by sandbox-credential-deny-runtime.test.ts, the mechanism is not.
    enableWeakerNestedSandbox: true,
    network: {
      allowedDomains: opts?.allowGithubEgress ? [...ENTITLED_EGRESS_DOMAINS] : brokerLiveHosts !== undefined ? [...brokerLiveHosts, ...BROKER_LIVE_UNCREDENTIALED_DOMAINS] : [],
      allowManagedDomainsOnly: true,
      // #10445: with this off, the vendored builder wraps EVERY Bash command in
      // its embedded `apply-seccomp` helper to block AF_UNIX sockets, and the
      // helper's first call is unshare(CLONE_NEWUSER) — which the bwrap-shim
      // nested-userns filter denies, so every hosted Bash call died with EPERM
      // from 2026-10-06. Setting it makes the builder skip the helper ("Skipping
      // seccomp filter - allowAllUnixSockets is enabled"); the nested-userns /
      // clone3 filter is untouched. Posture and residual bounds: ADR-075 addendum.
      allowAllUnixSockets: true,
    },
    filesystem: {
      // Full read+write of the agent's OWN workspace: it sits UNDER the
      // denied parent root, but the vendored builder (CLI 2.1.284) re-binds
      // every covered `allowWrite` path rw AFTER the `--tmpfs` landing
      // (deny-then-restore — see module header), so the bind survives the
      // mask. PR #5848's read-only regression cannot recur under this
      // ordering, and the committed-fixture ordering pin
      // (test/sandbox-canary.test.ts) reddens on any SDK drift that
      // re-inverts it.
      //
      // feat-wire-concierge-support-chat (ADR-113): `readOnly` (support persona)
      // sets `allowWrite: []` — the whole session is read-only. This is
      // load-bearing: the support cwd is `getPluginPath()` (the shared platform
      // plugin root), so a default `allowWrite:[workspacePath]` would grant WRITE
      // to platform-controlled code (the CTO-flagged P1 supply-chain escape). The
      // read-only invariant is enforced HERE (a sandbox-write fact), not merely by
      // the cwd or the disallowedTools list.
      allowWrite: opts?.readOnly ? [] : [workspacePath],
      denyRead,
      // readOnly arm: if `workspacePath` ever lands under the denied parent
      // (a root-resident read-only session), `allowRead` → the vendor's
      // `allowWithinDeny` re-binds it `--ro-bind` after the tmpfs. Today's
      // support persona sets workspacePath=pluginPath (outside the root), so
      // the arm is inert — kept as the forward-declared contract so a future
      // root-resident read-only caller doesn't silently blank.
      ...(opts?.readOnly ? { allowRead: [workspacePath] } : {}),
    },
    // feat-open-web-egress (#9534) — Phase-A credential quarantine. The W1
    // baseline denies the two Anthropic auth vars to sandboxed Bash for EVERY
    // session (#9601, ADR-272). For a web-egress-entitled session the deny
    // widens to the full secret census: service tokens, GH_* auth vars, the
    // GIT_* auth surface — the CLI process keeps them all (in-process tools
    // unaffected). No `mask` entries: masking would re-inject the real value
    // at the SRT proxy for allowedDomains hosts, and under open egress the
    // whole point is that NOTHING credential-shaped leaves the box through
    // the agent's channel.
    credentials: {
      // envVars: AGENT_AUTH_ENV_VARS.map(...) is the slice1-security pinned
      // shape — the shared constant must lead the expression, so the egress
      // census joins via concat rather than a Set-wrapped spread.
      envVars: AGENT_AUTH_ENV_VARS.map(
        // The widened return type ({name: string}) is required so .concat can
        // take the census entries — AGENT_AUTH_ENV_VARS.map alone yields the
        // literal-union name type. `mode: "deny" as const` on its own line is
        // the slice1-security pinned denial marker.
        (name): { name: string; mode: "deny" } => ({
          name,
          mode: "deny" as const,
        }),
      ).concat(
        // filter, not concat-dupes: the census spreads ALLOWED_SERVICE_ENV_VARS,
        // which already contains ANTHROPIC_API_KEY (the provider envVar) — a
        // second deny row for it would break the dedup invariant the tests pin.
        (opts?.allowWebEgress ? WEB_EGRESS_ENV_DENY_CENSUS : [])
          .filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n))
          // #11637 PR-3b2 (CTO and CLO Phase 6 fork 10): a live chain's stand-in set reaches sandboxed git and gh.
          .filter((n) => brokerLiveHosts === undefined || !(BROKER_PLACEHOLDER_ENV_NAMES as readonly string[]).includes(n))
          .map((name) => ({
            name,
            mode: "deny" as const,
          })),
      ).concat(
        // ADR-349 Guard 2 (#14177): opencode provider credential names are
        // DERIVED inside the builder from the production route table via
        // the one derivation point — no caller/test-only opts seam. A new
        // env-shape route lands its name in the deny census the moment it
        // lands in the table. Deduped against both prior blocks.
        OPENCODE_CREDENTIAL_ENV_VARS
          .filter(
            (n) =>
              !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n) &&
              !(opts?.allowWebEgress ? WEB_EGRESS_ENV_DENY_CENSUS : []).includes(n),
          )
          .map((name) => ({
            name,
            mode: "deny" as const,
          })),
      ),
    },
  };
  // #10455 (a): record which seccomp posture this config pairs with. Egress is the union of the two
  // egress widenings (GitHub hosts, web egress); `buildAgentEnv` derives the same bit from the
  // `ghToken` / `egressProxy` handles and `checkSeccompAgreement` compares them at spawn time.
  return recordSandboxPosture(config, posture);
}

// ---------------------------------------------------------------------------
// #8752 — boot self-check for the Agent SDK sandbox hardening pair.
// ---------------------------------------------------------------------------

/** Default path of the committed nested-userns filter artifact inside the
 *  runner image (Dockerfile COPY) — the same default the C4 close-fds prelude
 *  and the bwrap shim resolve via `SOLEUR_BWRAP_SECCOMP_BPF`. */
const BWRAP_SECCOMP_BPF_DEFAULT = SECCOMP_BASE_ARTIFACT;

export interface AgentSandboxHardeningProbe {
  /** Which property of the admin settings file does not hold; null when it selects the shim. Production sessions are refused on it. */
  shimFault: ShimSettingsFault | null;
  /** The file at the selected path is executable and carries the shim's `bwrap-shim:` marker. */
  shim: boolean;
  bpfPath: string;
  bpfBytes: number;
  /** Readable, non-empty, raw-sock_filter-sized (multiple of 8 bytes). */
  filter: boolean;
  /** #10455 (a): the AF_UNIX-deny variant artifact, measured the same way. A missing variant is
   *  reported even while the runtime flag is OFF, so the first flag flip cannot be the first time it is found. */
  unixdenyPath: string;
  unixdenyBytes: number;
  unixdenyFilter: boolean;
  ok: boolean;
}

/**
 * Measure — never throw — whether the agent-sandbox hardening pair is live in
 * this image: the CLI is made to start our shim (closes inherited fds +
 * injects the filter) and the committed seccomp artifact is present and
 * `sock_filter`-shaped. PATH says nothing here (agent-shim-enforcement.ts). Shim identity is a CONTENT marker (`bwrap-shim:`), not the path, so a
 * binary swap cannot satisfy it.
 */
export function probeAgentSandboxHardening(
  env: Record<string, string | undefined> = process.env,
  deps: { checkSettings?: () => ShimSettingsFault | null; shimPath?: string } = {},
): AgentSandboxHardeningProbe {
  const shimFault = (deps.checkSettings ?? checkShimSettings)();
  const shimPath = deps.shimPath ?? BWRAP_SHIM_PATH;
  let shim = false;
  try {
    const marked = readFileSync(shimPath, "utf8").includes("bwrap-shim:");
    accessSync(shimPath, constants.X_OK);
    shim = marked;
  } catch {
    // absent or not executable
  }
  const sizeOf = (path: string): number => {
    try {
      return statSync(path).size;
    } catch {
      return 0; // artifact absent
    }
  };
  const bpfPath = env[SECCOMP_SELECTOR_ENV] || BWRAP_SECCOMP_BPF_DEFAULT;
  const bpfBytes = sizeOf(bpfPath);
  const filter = bpfBytes > 0 && bpfBytes % 8 === 0;
  const unixdenyPath = unixdenyArtifactPath(env);
  const unixdenyBytes = sizeOf(unixdenyPath);
  const unixdenyFilter = unixdenyBytes > 0 && unixdenyBytes % 8 === 0;
  return {
    shimFault,
    shim,
    bpfPath,
    bpfBytes,
    filter,
    unixdenyPath,
    unixdenyBytes,
    unixdenyFilter,
    ok: shimFault === null && shim && filter && unixdenyFilter,
  };
}

/**
 * Emit the #8752 self-probe result once at boot: `log.info` + Sentry info on
 * success (the success signal — Vector ships WARN+ to Better Stack, so info
 * goes to Sentry like `c4 render sandbox probe ok`), otherwise one report per
 * fact that does not hold: `shim-not-enforced` (paged) for the settings file
 * (every session is refused until it is fixed) or for the shim binary it names
 * (missing: Bash cannot start; present without our marker: Bash can run WITHOUT
 * isolation, and sessions are not refused), and `warnSilentFallback` for a filter artifact. Never throws; called un-awaited from the server `listen`
 * callback in production.
 */
export function verifyAgentSandboxHardening(probe: () => AgentSandboxHardeningProbe = probeAgentSandboxHardening): void {
  try {
    const p = probe();
    if (p.ok) {
      log.info(
        { feature: "agent-sandbox", op: "sandbox-hardening-selfprobe", ...p },
        "agent-sandbox: hardening self-probe ok (shim enforced + filter artifact present)",
      );
      try {
        Sentry.captureMessage("agent sandbox hardening probe ok", {
          level: "info",
          tags: { event_type: "agent-sandbox-hardening-probe" },
          extra: { ...p },
        });
      } catch {
        // Sentry must never break the probe.
      }
      return;
    }
    if (p.shimFault !== null) reportShimNotEnforced(p.shimFault, "boot");
    if (!p.shim) reportShimNotEnforced("shim_binary", "boot");
    if (p.filter && p.unixdenyFilter) return;
    warnSilentFallback(null, {
      feature: "agent-sandbox",
      op: "sandbox-hardening-selfprobe",
      message: "agent sandbox hardening self-probe: filter artifact missing",
      extra: { ...p },
    });
  } catch (err) {
    warnSilentFallback(err, {
      feature: "agent-sandbox",
      op: "sandbox-hardening-selfprobe",
      message: "agent sandbox hardening self-probe threw",
    });
  }
}
