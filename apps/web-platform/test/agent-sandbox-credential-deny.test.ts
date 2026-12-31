// W1 (#9601): the hosted agent's sandboxed Bash must not see the owner's
// Anthropic credential. `buildAgentSandboxConfig` carries
// `credentials.envVars` deny entries for exactly the auth variables
// `buildAgentEnv` can inject, the OpenCode provider names (#14177) and the
// stored GitHub token (#12668); the other service tokens and GH_TOKEN stay
// readable (Connected Services depends on them — see ADR-272).
//
// The injected set is DERIVED from `buildAgentEnv`'s output by value flow: the
// credential is a unique sentinel, and an auth variable is any key whose value
// carries it. That makes the guard independent of the constant it checks — a
// third variable set verbatim from the credential, in one scheme or in every
// scheme, with or without the sampled options, changes the derived set and fails
// here. Value flow cannot see a TRANSFORMED copy (a hash, an encoding), a branch
// gated on an option the shapes below do not set, or a production-only branch,
// so a source fence below pins where `credential.value` may be used at all. The
// wire from the builder to the real `query()` options is pinned in
// agent-runner-query-options.test.ts.

import { mkdirSync, mkdtempSync, readFileSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { ALLOWED_SERVICE_ENV_VARS, buildAgentEnv, type AgentCredential } from "@/server/agent-env";
import { API_KEY_ENV_VAR, AGENT_AUTH_ENV_VARS, deriveOpencodeCredentialEnvVars } from "@/server/agent-auth-env-vars";
import { OPENCODE_PRODUCTION_ROUTES } from "@/server/opencode-route-config";
import { DENIED_NEVER_INJECTED, expectedBaselineDeny } from "./helpers/expected-sandbox-deny";
import { buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { PROVIDER_CONFIG } from "@/server/providers";
import { stripComments } from "./helpers/strip-comments";

// Every auth scheme. A Record keyed on the union makes a NEW scheme a compile
// error here, so it cannot be added to the injector without being sampled.
const SCHEME_REGISTRY: Record<AgentCredential["scheme"], true> = {
  api_key: true,
  oauth_token: true,
};
const SCHEMES = Object.keys(SCHEME_REGISTRY) as AgentCredential["scheme"][];

const SENTINEL = "credential-sentinel-7c1e4f";

// Option shapes buildAgentEnv takes: bare, and with every optional input set.
const SHAPES: { label: string; tokens?: Record<string, string>; opts?: Parameters<typeof buildAgentEnv>[2] }[] = [
  { label: "bare" },
  {
    label: "all inputs",
    tokens: Object.fromEntries(Object.values(PROVIDER_CONFIG).map((c) => [c.envVar, "service-token-value"])),
    opts: {
      ghToken: "gh-token-value",
      gitAskpassScriptPath: "/tmp/askpass.sh",
      gitInstallationToken: "installation-token-value",
      pluginPath: "/tmp/plugins/soleur",
    },
  },
];

describe("buildAgentSandboxConfig — Anthropic credential deny (W1)", () => {
  let root: string;
  let own: string;

  beforeEach(() => {
    root = mkdtempSync(join(tmpdir(), "sbx-cred-deny-"));
    own = join(root, "00000000-0000-0000-0000-000000000001");
    mkdirSync(own);
    vi.stubEnv("WORKSPACES_ROOT", root);
    vi.stubEnv("C4_RENDER_STAGING_ROOT", `${root}-c4-staging`);
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    rmSync(root, { recursive: true, force: true });
    rmSync(`${root}-c4-staging`, { recursive: true, force: true });
  });

  const denied = (): { name: string; mode: string }[] =>
    buildAgentSandboxConfig(own).credentials.envVars;

  // Keys of buildAgentEnv's output whose VALUE carries the credential.
  const authVarsFor = (scheme: AgentCredential["scheme"], shape: (typeof SHAPES)[number]): string[] =>
    Object.entries(buildAgentEnv({ scheme, value: SENTINEL }, shape.tokens, shape.opts))
      .filter(([, v]) => v.includes(SENTINEL))
      .map(([k]) => k)
      .sort();

  const injectedAuthVars = (): string[] =>
    [...new Set(SCHEMES.flatMap((scheme) => SHAPES.flatMap((shape) => authVarsFor(scheme, shape))))].sort();

  // #14177: the deny census now ALSO carries the opencode credential names
  // derived inside buildAgentSandboxConfig from the production route table.
  // Assertions below that encoded "exactly the Claude auth vars" are updated
  // to the widened, still-derived expected set.
  const expectedDeniedVars = (): string[] =>
    expectedBaselineDeny(injectedAuthVars());

  it("injects exactly ONE auth variable per scheme and option shape (the silent-billing trap)", () => {
    for (const scheme of SCHEMES) {
      for (const shape of SHAPES) {
        expect(authVarsFor(scheme, shape), `${scheme} / ${shape.label}`).toHaveLength(1);
      }
    }
  });

  it("denies exactly the auth variables buildAgentEnv can inject plus the builder-derived opencode census and the stored GitHub token, in deny mode (#14177, #12668)", () => {
    const entries = denied();
    expect(entries.map((e) => e.name).sort()).toEqual(expectedDeniedVars());
    for (const e of entries) expect(e.mode).toBe("deny");
  });

  // The source fence: the owner's credential value may be used in exactly the two
  // auth assignments in agent-env.ts, and the identifier may not be aliased or
  // destructured. Covers the shapes value-flow derivation cannot (transformed
  // copy, option-gated or production-only branch, a new option).
  it("agent-env.ts uses the credential value only in the two auth assignments", () => {
    const code = stripComments(
      readFileSync(join(__dirname, "..", "server", "agent-env.ts"), "utf8"),
      "agent-env.ts",
    );
    const allowed = [
      /^\s*credential: AgentCredential,\s*$/,
      /^\s*switch \(credential\.scheme\) \{\s*$/,
      /^\s*env\[API_KEY_ENV_VAR\] = credential\.value;\s*$/,
      /^\s*env\[OAUTH_ENV_VAR\] = credential\.value;\s*$/,
      /^\s*const _exhaustive: never = credential\.scheme;\s*$/,
    ];
    const uses = code.split("\n").filter((line) => /\bcredential\b/.test(line));
    const offenders = uses.filter((line) => !allowed.some((re) => re.test(line)));
    expect(offenders).toEqual([]);
    // The instrument is not empty: both auth assignments really are there.
    expect(uses.filter((l) => /= credential\.value;/.test(l))).toHaveLength(2);
  });

  it("is anchored to the shared constant, and the instrument is not empty", () => {
    // (unchanged: injected set still equals the shared constant)
    expect(SCHEMES.length).toBeGreaterThanOrEqual(2);
    expect(injectedAuthVars()).toEqual([...AGENT_AUTH_ENV_VARS].sort());
    expect(new Set(denied().map((e) => e.name)).size).toBe(denied().length);
  });

  it("the provider table names the same API-key variable as the shared constant", () => {
    // `providers.ts` repeats the literal (it must stay importable on the client
    // side); a rename in one place must not leave the other behind.
    expect(PROVIDER_CONFIG.anthropic.envVar).toBe(API_KEY_ENV_VAR);
  });

  it("does NOT deny the other connected-service tokens, GH_TOKEN, or the git installation token", () => {
    const names = new Set(denied().map((e) => e.name));
    // #14177: OPENAI_API_KEY is now denied as part of the opencode census
    // (an env-shape opencode route can inject it) — excluded here by the
    // same derivation, not by hand-listing.
    const opencodeVars = deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES);
    const serviceVars = Object.values(PROVIDER_CONFIG)
      .map((c) => c.envVar)
      .filter((v) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(v) && !opencodeVars.includes(v) && v !== DENIED_NEVER_INJECTED);
    expect(serviceVars.length).toBeGreaterThan(5);
    for (const v of serviceVars) expect(names.has(v)).toBe(false);
    expect(names.has("GH_TOKEN")).toBe(false);
    expect(names.has("GIT_INSTALLATION_TOKEN")).toBe(false);
  });

  it("CTO T1 / W02: splits injection allowlist from tool deny census (OPENROUTER_API_KEY excluded from injection, explicitly denied to tools)", () => {
    expect(ALLOWED_SERVICE_ENV_VARS.has("OPENROUTER_API_KEY")).toBe(false);
    expect(denied()).toContainEqual({ name: "OPENROUTER_API_KEY", mode: "deny" });
  });

  it("#12668: a stored GitHub token is neither injected nor readable by tools: it can write, the session's own token cannot", () => {
    expect(ALLOWED_SERVICE_ENV_VARS.has("GITHUB_TOKEN")).toBe(false);
    expect(denied()).toContainEqual({ name: "GITHUB_TOKEN", mode: "deny" });
  });

  it("keeps the credentials block on the read-only (support persona) and egress configs too", () => {
    for (const opts of [{ readOnly: true }, { allowGithubEgress: true }]) {
      const entries = buildAgentSandboxConfig(own, opts).credentials.envVars;
      // #14177: widened expected set (see expectedDeniedVars).
      expect(entries.map((e) => e.name).sort(), JSON.stringify(opts)).toEqual(expectedDeniedVars());
    }
  });

  // A command the SDK runs OUTSIDE the sandbox sees the full environment, so the
  // deny is only as strong as the unsandboxed-command surface is closed.
  it("leaves no unsandboxed-command escape in any config shape", () => {
    for (const opts of [undefined, { readOnly: true }, { allowGithubEgress: true }]) {
      const cfg = buildAgentSandboxConfig(own, opts);
      expect(cfg.allowUnsandboxedCommands, JSON.stringify(opts)).toBe(false);
      expect(cfg.excludedCommands, JSON.stringify(opts)).toBeUndefined();
    }
  });
});
