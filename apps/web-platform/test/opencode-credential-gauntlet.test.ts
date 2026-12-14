// Phase 3 credential gauntlet, CI/unit arm (ADR-349, Guard 2).
// The real-sandbox arm (a live bwrap run of the pinned binary's Bash tool)
// cannot run in this harness — see opencode-adapter-design.md "Gauntlet
// outcome". What runs here is the ADR-272 sentinel-derivation method over
// the two builders: the launcher's lease-env builder (injected set) and
// buildAgentSandboxConfig (denied set). Every mutation row is a standing
// synthetic test; positive controls prove each arm can see the decoy.
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AGENT_AUTH_ENV_VARS } from "@/server/agent-auth-env-vars";
import { buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeTenantRoots,
  opencodeDenyReadRoots,
  writeOpencodeProxyTenantConfig,
} from "@/server/opencode-launcher";
import {
  deriveOpencodeCredentialEnvVars,
  type OpencodeRoute,
} from "@/server/opencode-route-config";
import { sanitizeOpencodeError } from "@/server/opencode-code-adapter";

const DECOY = "decoy-synthetic-not-real-7c1e4f";
let root: string;
let own: string;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "opencode-gauntlet-"));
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

const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-fixture#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env",
  egressHosts: ["api.openai.com"], ...over,
});

/** Env keys whose VALUE carries the sentinel — the ADR-272 derivation. */
function injectedSecretNames(env: Record<string, string>): string[] {
  return Object.entries(env).filter(([, v]) => v.includes(DECOY)).map(([k]) => k).sort();
}

function deniedOpencodeNames(routes: readonly OpencodeRoute[]): string[] {
  const cfg = buildAgentSandboxConfig(own, {
    opencodeCredentialEnvVars: deriveOpencodeCredentialEnvVars(routes),
  });
  return cfg.credentials.envVars
    .map((e) => e.name)
    .filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n))
    .sort();
}

/** The census assertion itself — Guard 2's property, as a reusable check. */
function assertCensusEquality(injected: string[], denied: string[]): void {
  expect(denied.length, "denied census is empty — 0 checked cannot pass").toBeGreaterThan(0);
  expect([...denied].sort()).toEqual([...injected].sort());
}

describe("opencode credential gauntlet — env shape (CI arm)", () => {
  it("injected set (sentinel derivation) equals denied set (sandbox census)", () => {
    const routes = [route()];
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, route(), roots,
    );
    const injected = injectedSecretNames(env);
    expect(injected).toEqual(["OPENAI_API_KEY"]);
    assertCensusEquality(injected, deniedOpencodeNames(routes));
  });

  it("positive control: emptying the deny census makes the decoy visible to a tool env", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, route(), roots,
    );
    // Simulated sandboxed-Bash env = lease env minus denied names.
    const withDeny = Object.fromEntries(
      Object.entries(env).filter(([k]) => !deniedOpencodeNames([route()]).includes(k)),
    );
    expect(injectedSecretNames(withDeny)).toEqual([]);
    const withoutDeny = { ...env }; // deny emptied
    expect(injectedSecretNames(withoutDeny)).toEqual(["OPENAI_API_KEY"]);
  });

  it("row 1: a lease env name absent from the census reddens the equality check", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const rogue = route({ credentialEnvVar: "ROGUE_PROVIDER_KEY" });
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, rogue, roots,
    );
    const injected = injectedSecretNames(env);
    // census derived from the compliant table only — rogue name missing
    expect(() => assertCensusEquality(injected, deniedOpencodeNames([route()]))).toThrowError();
  });

  it("row 3: compliant-first-then-second — derivation is set-based, second env name caught", () => {
    const second = route({
      routeId: "fixture-2", providerId: "provider-b", modelId: "provider-b/model-b",
      credentialEnvVar: "PROVIDER_B_API_KEY",
    });
    const routes = [route(), second];
    expect(deriveOpencodeCredentialEnvVars(routes)).toEqual(["OPENAI_API_KEY", "PROVIDER_B_API_KEY"]);
    assertCensusEquality(["OPENAI_API_KEY", "PROVIDER_B_API_KEY"], deniedOpencodeNames(routes));
    expect(() => assertCensusEquality(["OPENAI_API_KEY"], deniedOpencodeNames(routes))).toThrowError();
  });

  it("harness row 5 (must-PASS non-canonical): a non-canonical provider env name is still derived", () => {
    const custom = route({
      providerId: "gauntlet-local", modelId: "gauntlet-local/decoy-model",
      credentialEnvVar: "GAUNTLET_DECOY_KEY", egressHosts: ["127.0.0.1"],
    });
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, custom, roots,
    );
    expect(injectedSecretNames(env)).toEqual(["GAUNTLET_DECOY_KEY"]);
    assertCensusEquality(injectedSecretNames(env), deniedOpencodeNames([custom]));
  });

  it("decoy absent from argv, sanitized errors, and every file under the tenant roots", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const argv = buildOpencodeRunArgs({ model: route().modelId, message: "hi" });
    expect(argv.join(" ")).not.toContain(DECOY);
    const err = sanitizeOpencodeError(Object.assign(new Error(`failed ${DECOY}`), { code: "x" }));
    expect(err.message).not.toContain(DECOY);
    const walk = (dir: string): string[] =>
      readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
        e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]);
    for (const file of walk(root)) {
      expect(readFileSync(file, "utf8"), file).not.toContain(DECOY);
    }
  });
});

describe("opencode credential gauntlet — proxy shape (CI arm)", () => {
  const proxyRoute = route({
    credentialShape: "proxy", proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  });

  it("row 4: proxy route puts only the placeholder in process env — real key never injected", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, proxyRoute, roots,
    );
    expect(injectedSecretNames(env)).toEqual([]);
    expect(deriveOpencodeCredentialEnvVars([proxyRoute])).toEqual([]);
    // tenant config names the env slot, never the value
    writeOpencodeProxyTenantConfig(roots, proxyRoute);
    const written = readFileSync(join(roots.configDir, "opencode.json"), "utf8");
    expect(written).not.toContain(DECOY);
    expect(written).toContain("{env:OPENAI_API_KEY}");
  });

  it("harness row 5 (must-PASS): proxy route with no env key stays green under the census check", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY, expiresAt: Date.now() + 60_000 }, proxyRoute, roots,
    );
    const injected = injectedSecretNames(env);
    const denied = deniedOpencodeNames([proxyRoute]);
    expect(injected).toEqual([]);
    expect(denied).toEqual([]);
    expect([...denied].sort()).toEqual([...injected].sort());
  });
});

describe("opencode sandbox deny-read of tenant roots (Phase 4.3)", () => {
  it("opencodeDenyReadRoots land in denyRead when passed through the opt", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const cfg = buildAgentSandboxConfig(own, { opencodeDenyReadRoots: opencodeDenyReadRoots(roots) });
    for (const dir of opencodeDenyReadRoots(roots)) {
      expect(cfg.filesystem.denyRead, dir).toContain(dir);
      expect(existsSync(dir)).toBe(true);
    }
  });

  it("default config is unchanged when the opts are absent (no opencode roots denied)", () => {
    const cfg = buildAgentSandboxConfig(own);
    expect(cfg.credentials.envVars.map((e) => e.name).sort()).toEqual([...AGENT_AUTH_ENV_VARS].sort());
  });
});

describe("Guard 1 harness row 5 — direct-adapter census", () => {
  const allowed = new Set(["opencode-web-runtime.ts", "opencode-code-adapter.ts", "agent-engine-adapter-composition.ts"]);

  function findDirectCallSites(files: { path: string; content: string }[]): string[] {
    return files
      .filter((f) => /createOpencodeCodeAdapter\(/.test(f.content))
      .map((f) => f.path)
      .filter((p) => !allowed.has(p.split("/").pop() ?? p));
  }

  it("must-PASS: a non-canonical compliant route config stays green; a planted bypass reddens", () => {
    const compliant = [{
      path: "server/opencode-route-config.ts",
      content: "export const routes = [{ providerId: 'provider-b', modelId: 'provider-b/model-b' }];",
    }];
    expect(findDirectCallSites(compliant)).toEqual([]);
    const canonical = [{
      path: "server/opencode-web-runtime.ts",
      content: "factories.opencode = () => createOpencodeCodeAdapter(transport, auth);",
    }];
    expect(findDirectCallSites(canonical)).toEqual([]);
    const bypass = [{
      path: "server/some-dispatch.ts",
      content: "const a = createOpencodeCodeAdapter(fakeTransport, fakeAuth);",
    }];
    expect(findDirectCallSites(bypass)).toEqual(["server/some-dispatch.ts"]);
    expect(findDirectCallSites([])).toEqual([]);
  });

  it("real tree: no direct createOpencodeCodeAdapter call site outside the allowed files", () => {
    const serverDir = join(__dirname, "..", "server");
    const files = readdirSync(serverDir)
      .filter((f) => f.endsWith(".ts"))
      .map((f) => ({ path: f, content: readFileSync(join(serverDir, f), "utf8") }));
    expect(files.length).toBeGreaterThan(50);
    expect(findDirectCallSites(files)).toEqual([]);
  });
});
