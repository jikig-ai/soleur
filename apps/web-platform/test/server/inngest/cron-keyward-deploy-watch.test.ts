// Guard 2 (ADR-341): the keyward deploy watcher. Every mutation row in the
// plan's matrix is a case here; a green run must raise nothing.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => {
  process.env.NEXT_PHASE = "phase-production-build";
  return {
    requestSpy: vi.fn(),
    reportSilentFallbackSpy: vi.fn((..._args: unknown[]) => {}),
    mintSpy: vi.fn(async (..._args: unknown[]) => "fake-installation-token"),
    heartbeatSpy: vi.fn(async (..._args: unknown[]) => {}),
  };
});

vi.mock("@octokit/core", () => ({
  Octokit: class {
    request = h.requestSpy;
  },
}));

vi.mock("@/server/inngest/functions/_cron-shared", async () => {
  const actual = await vi.importActual<typeof import("@/server/inngest/functions/_cron-shared")>(
    "@/server/inngest/functions/_cron-shared",
  );
  return { ...actual, mintInstallationToken: h.mintSpy, postSentryHeartbeat: h.heartbeatSpy };
});

vi.mock("@/server/observability", async () => {
  const actual = await vi.importActual<typeof import("@/server/observability")>("@/server/observability");
  return { ...actual, reportSilentFallback: h.reportSilentFallbackSpy };
});

import { keywardModuleHash, KeywardHashInputError } from "@/server/inngest/_keyward-module-hash";
import {
  cronKeywardDeployWatch,
  cronKeywardDeployWatchHandler,
  KEYWARD_EXPECTED,
  routeCoversHost,
} from "@/server/inngest/functions/cron-keyward-deploy-watch";
import { runLikeInngest } from "../../helpers/inngest-step-harness";

const ACCOUNT = "0123456789abcdef0123456789abcdef";
const ZONE = "fedcba9876543210fedcba9876543210";
const NS_ID = "aaaabbbbccccddddeeeeffff00001111";
const enc = new TextEncoder();
const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };
const hoursAgo = (n: number) => new Date(Date.now() - n * 3600_000).toISOString();

type Obj = Record<string, unknown>;
type World = {
  main: Record<string, string>;
  deployed: Record<string, string>;
  bindings: Obj[];
  subdomain: { enabled: boolean; previews_enabled: boolean };
  domains: string[];
  invocationLogs: boolean;
  observability: boolean;
  deployments: Obj[];
  namespaces: Obj[];
  scripts: string[];
  scriptBindings: Record<string, Obj[]>;
  pages: Obj[];
  routes: Obj[];
  failCf?: string;
  failPathEnd?: string;
  failGithub?: boolean;
};

const SRC = { "index.js": "export default {}\n", "label-do.js": "// kek\n", "policy.js": "export const x = 1;\n" };

function greenWorld(): World {
  return {
    main: { ...SRC },
    deployed: { ...SRC },
    bindings: [{ type: "durable_object_namespace", name: "KEYWARD", class_name: "KeywardDO" }],
    subdomain: { enabled: false, previews_enabled: false },
    domains: ["keyward.soleur.ai"],
    invocationLogs: false,
    observability: true,
    deployments: [
      { id: "d2", created_on: hoursAgo(3), source: "terraform", strategy: "percentage", versions: [{ version_id: "v2", percentage: 100 }] },
      { id: "d1", created_on: hoursAgo(50), source: "terraform", strategy: "percentage", versions: [{ version_id: "v1", percentage: 100 }] },
    ],
    namespaces: [
      { id: NS_ID, class: "KeywardDO", name: "keyward_KeywardDO", script: "keyward", use_sqlite: true },
      { id: "9".repeat(32), class: "RoomDO", name: "chat_RoomDO", script: "chat", use_sqlite: true },
    ],
    scripts: ["keyward", "chat"],
    scriptBindings: { chat: [{ type: "durable_object_namespace", name: "ROOM", class_name: "RoomDO", namespace_id: "9".repeat(32) }] },
    pages: [{ name: "docs", deployment_configs: { production: { env_vars: {} }, preview: {} } }],
    routes: [{ id: "r1", pattern: "soleur.ai/api/*", script: "chat" }],
  };
}

const cfOk = (result: unknown, result_info?: unknown) =>
  new Response(JSON.stringify({ success: true, result, ...(result_info ? { result_info } : {}) }), { status: 200 });

function page<T>(items: T[], u: URL) {
  const p = Number(u.searchParams.get("page"));
  const per = Number(u.searchParams.get("per_page"));
  expect(p).toBeGreaterThanOrEqual(1);
  expect(per).toBeGreaterThanOrEqual(1);
  const total_pages = Math.max(1, Math.ceil(items.length / per));
  return cfOk(items.slice((p - 1) * per, p * per), { page: p, per_page: per, total_pages, count: items.length });
}

const fetched: string[] = [];

function installWorld(w: World) {
  h.requestSpy.mockImplementation(async (route: string, params: Record<string, string>) => {
    if (w.failGithub) throw new Error("github down (injected)");
    if (route === "GET /repos/{owner}/{repo}/commits/{ref}") return { data: { sha: "a".repeat(40) } };
    if (route === "GET /repos/{owner}/{repo}/contents/{path}") {
      if (params.path === "apps/keyward/worker/src") {
        return { data: Object.keys(w.main).map((name) => ({ type: "file", name, path: `${params.path}/${name}` })) };
      }
      const name = params.path.split("/").pop() as string;
      return { data: { type: "file", encoding: "base64", content: Buffer.from(w.main[name]).toString("base64") } };
    }
    throw new Error(`unexpected route ${route}`);
  });
  vi.stubGlobal("fetch", async (url: string) => {
    const u = new URL(String(url));
    fetched.push(`${u.pathname}${u.search}`);
    if (w.failCf && u.href.includes(w.failCf)) return new Response("{}", { status: 500 });
    if (w.failPathEnd && u.pathname.endsWith(w.failPathEnd)) return new Response("{}", { status: 500 });
    const acct = `/client/v4/accounts/${ACCOUNT}`;
    const p = u.pathname;
    if (p === `${acct}/workers/scripts/keyward/content/v2`) {
      const fd = new FormData();
      for (const [name, body] of Object.entries(w.deployed)) {
        fd.append(name, new File([enc.encode(body)], name, { type: "application/javascript+module" }));
      }
      return new Response(fd);
    }
    if (p === `${acct}/workers/scripts/keyward/settings`) {
      const observability = w.observability ? { observability: { enabled: true, logs: { enabled: true, invocation_logs: w.invocationLogs } } } : {};
      return cfOk({ bindings: w.bindings, ...observability });
    }
    if (p === `${acct}/workers/scripts/keyward/subdomain`) return cfOk(w.subdomain);
    if (p === `${acct}/workers/scripts/keyward/deployments`) return cfOk({ deployments: w.deployments });
    if (p === `${acct}/workers/domains` && u.searchParams.get("service") === "keyward") {
      return cfOk(w.domains.map((hostname) => ({ hostname, service: "keyward" })));
    }
    if (p === `${acct}/workers/durable_objects/namespaces`) return page(w.namespaces, u);
    if (p === `${acct}/workers/scripts`) return cfOk(w.scripts.map((id) => ({ id })));
    const settings = new RegExp(`^${acct}/workers/scripts/([^/]+)/settings$`).exec(p);
    if (settings && settings[1] in w.scriptBindings) return cfOk({ bindings: w.scriptBindings[settings[1]] });
    if (p === `${acct}/pages/projects`) return page(w.pages, u);
    if (p === `/client/v4/zones/${ZONE}/workers/routes`) return cfOk(w.routes);
    throw new Error(`unexpected fetch ${u.href}`);
  });
}

async function run() {
  const r = await runLikeInngest(({ step }) => cronKeywardDeployWatchHandler({ step, logger }), { maxAttempts: 1 });
  expect(r.outcome).toBe("returned");
  return r.value;
}

function raised(): Array<{ event: string; cause: string; component: string }> {
  return h.reportSilentFallbackSpy.mock.calls.map((c) => {
    const tags = (c[1] as { tags: Record<string, string> }).tags;
    return { event: tags.event, cause: tags.cause, component: tags.component };
  });
}

const heartbeat = () => h.heartbeatSpy.mock.calls.map((c) => c[0] as { ok: boolean; sentryMonitorSlug: string });

beforeEach(() => {
  h.requestSpy.mockReset();
  h.reportSilentFallbackSpy.mockClear();
  h.heartbeatSpy.mockClear();
  h.mintSpy.mockReset();
  h.mintSpy.mockImplementation(async () => "fake-installation-token");
  fetched.length = 0;
  process.env.KEYWARD_WATCH_CF_TOKEN = "cf-read-token";
  process.env.KEYWARD_WATCH_CF_ACCOUNT_ID = ACCOUNT;
  process.env.KEYWARD_WATCH_CF_ZONE_ID = ZONE;
});
afterEach(() => {
  vi.unstubAllGlobals();
});

describe("keywardModuleHash", () => {
  const m = (name: string, s: string) => ({ name, bytes: enc.encode(s) });
  it("is order-independent and covers every module", () => {
    const a = keywardModuleHash([m("a.js", "1"), m("b.js", "2")]);
    expect(keywardModuleHash([m("b.js", "2"), m("a.js", "1")])).toBe(a);
    expect(keywardModuleHash([m("a.js", "1"), m("b.js", "3")])).not.toBe(a);
    expect(keywardModuleHash([m("a.js", "1")])).not.toBe(a);
    expect(keywardModuleHash([m("a.js", "1"), m("c.js", "2")])).not.toBe(a);
  });
  it("refuses empty input and duplicate names", () => {
    expect(() => keywardModuleHash([])).toThrow(KeywardHashInputError);
    expect(() => keywardModuleHash([m("a.js", "1"), m("a.js", "1")])).toThrow(KeywardHashInputError);
  });
});

describe("routeCoversHost", () => {
  it.each([
    ["keyward.soleur.ai/*", true],
    ["keyward.soleur.ai/release", true],
    ["*.soleur.ai/*", true],
    ["*soleur.ai/*", true],
    ["https://keyward.soleur.ai/*", true],
    ["KEYWARD.soleur.ai/*", true],
    ["soleur.ai/*", false],
    ["app.soleur.ai/*", false],
    ["*.app.soleur.ai/*", false],
    ["keyward.soleur.ai.evil.com/*", false],
  ])("%s -> %s", (pattern, covers) => {
    expect(routeCoversHost(pattern, "keyward.soleur.ai")).toBe(covers);
  });
});

describe("watcher expectations match apps/keyward/infra (parity)", () => {
  const infra = join(__dirname, "../../../../keyward/infra");
  const workerTf = readFileSync(join(infra, "worker.tf"), "utf8");
  const block = (src: string, type: string, label: string) => {
    const start = src.indexOf(`resource "${type}" "${label}"`);
    expect(start, `${type}.${label}`).toBeGreaterThanOrEqual(0);
    const rest = src.slice(start);
    return rest.slice(0, rest.search(/\n\}\n/) + 2);
  };

  it("script name and the one binding", () => {
    const script = block(workerTf, "cloudflare_workers_script", "keyward");
    expect(/^\s*script_name\s*=\s*"([^"]+)"/m.exec(script)?.[1]).toBe(KEYWARD_EXPECTED.script);
    const bindings = /bindings\s*=\s*\[([\s\S]*?)\n\s*\]/.exec(script)?.[1] ?? "";
    const entries = bindings.split(/\},\s*\{/);
    expect(entries).toHaveLength(1);
    const attr = (k: string) => new RegExp(`\\b${k}\\s*=\\s*"([^"]+)"`).exec(bindings)?.[1];
    expect({ name: attr("name"), type: attr("type"), class_name: attr("class_name") }).toEqual(KEYWARD_EXPECTED.binding);
    expect(bindings).not.toMatch(/script_name|namespace_id|environment/);
  });

  it("custom domain hostname", () => {
    const domain = block(workerTf, "cloudflare_workers_custom_domain", "keyward");
    const literal = /^\s*hostname\s*=\s*"([^"]+)"/m.exec(domain)?.[1];
    let hostname = literal;
    if (!hostname) {
      const v = /^\s*hostname\s*=\s*var\.([a-z_]+)/m.exec(domain)?.[1];
      expect(v, "hostname is neither a literal nor a var").toBeDefined();
      const vars = readFileSync(join(infra, "variables.tf"), "utf8");
      const vstart = vars.indexOf(`variable "${v}"`);
      expect(vstart).toBeGreaterThanOrEqual(0);
      hostname = /default\s*=\s*"([^"]+)"/.exec(vars.slice(vstart))?.[1];
    }
    expect(hostname).toBe(KEYWARD_EXPECTED.hostname);
  });
});

describe("cron-keyward-deploy-watch (Guard 2)", () => {
  it("registers", () => {
    expect(cronKeywardDeployWatch).toBeDefined();
  });

  it("green: deployed matches main, raises nothing, checks in ok", async () => {
    installWorld(greenWorld());
    const out = await run();
    expect(out).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: true, sentryMonitorSlug: "cron-keyward-deploy-watch" })]);
  });

  it("green: Cloudflare's echoed namespace_id on the KEYWARD binding is allowed", async () => {
    const w = greenWorld();
    w.bindings[0].namespace_id = NS_ID;
    installWorld(w);
    expect(await run()).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
  });

  it("every Cloudflare read is scoped to the configured account or zone", async () => {
    installWorld(greenWorld());
    await run();
    for (const f of fetched) {
      expect(f.startsWith(`/client/v4/accounts/${ACCOUNT}/`) || f.startsWith(`/client/v4/zones/${ZONE}/`), f).toBe(true);
    }
    expect(fetched).toContain(`/client/v4/zones/${ZONE}/workers/routes`);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/scripts/keyward/deployments`);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/scripts/chat/settings`);
    expect(fetched.some((f) => f.startsWith(`/client/v4/accounts/${ACCOUNT}/workers/durable_objects/namespaces?`))).toBe(true);
    expect(fetched.some((f) => f.startsWith(`/client/v4/accounts/${ACCOUNT}/pages/projects?`))).toBe(true);
  });

  const foreignDo = { type: "durable_object_namespace", name: "K", class_name: "KeywardDO", script_name: "keyward" };
  const rows: Array<[string, (w: World) => void, string, string]> = [
    ["1 deployed bytes differ", (w) => (w.deployed["index.js"] = "export default { evil: 1 }\n"), "deploy_mismatch", "module_hash"],
    ["2a CF returns zero modules", (w) => (w.deployed = {}), "watch_blind", "deployed_empty"],
    ["2b GitHub returns zero files", (w) => (w.main = {}), "watch_blind", "main_empty"],
    ["3 module 2 altered", (w) => (w.deployed["policy.js"] = "export const x = 2;\n"), "deploy_mismatch", "module_hash"],
    ["3b extra deployed module", (w) => (w.deployed["extra.js"] = "1"), "deploy_mismatch", "module_hash"],
    ["4 second binding", (w) => w.bindings.push({ type: "plain_text", name: "ADMIN_PUBKEY", text: "x" }), "deploy_mismatch", "bindings"],
    ["4b binding to a foreign script's KeywardDO", (w) => (w.bindings[0].script_name = "evil"), "deploy_mismatch", "bindings"],
    ["4c binding to another class", (w) => (w.bindings[0].class_name = "EvilDO"), "deploy_mismatch", "bindings"],
    ["4d binding in a dispatch namespace", (w) => (w.bindings[0].dispatch_namespace = "x"), "deploy_mismatch", "bindings"],
    ["4e binding renamed", (w) => (w.bindings[0].name = "KW"), "deploy_mismatch", "bindings"],
    ["5 workers.dev enabled", (w) => (w.subdomain.enabled = true), "deploy_mismatch", "workers_dev"],
    ["5b previews enabled", (w) => (w.subdomain.previews_enabled = true), "deploy_mismatch", "workers_dev"],
    ["extra custom domain", (w) => w.domains.push("evil.soleur.ai"), "deploy_mismatch", "domains"],
    ["invocation logs on", (w) => (w.invocationLogs = true), "deploy_mismatch", "invocation_logs"],
    ["settings without observability", (w) => (w.observability = false), "deploy_mismatch", "invocation_logs"],
    [
      "7 gradual deployment split",
      (w) => (w.deployments[0].versions = [{ version_id: "v2", percentage: 99 }, { version_id: "evil", percentage: 1 }]),
      "deploy_mismatch",
      "version_split",
    ],
    ["7b active version below 100", (w) => (w.deployments[0].versions = [{ version_id: "v2", percentage: 50 }]), "deploy_mismatch", "version_split"],
    ["8 KeywardDO namespace owned by another script", (w) => (w.namespaces[0].script = "evil"), "deploy_mismatch", "namespace_owner"],
    ["8b no KeywardDO namespace", (w) => w.namespaces.splice(0, 1), "deploy_mismatch", "namespace_owner"],
    [
      "8c a second KeywardDO namespace",
      (w) => w.namespaces.push({ id: "b".repeat(32), class: "KeywardDO", script: "evil" }),
      "deploy_mismatch",
      "namespace_owner",
    ],
    ["9 another Worker binds KeywardDO", (w) => w.scriptBindings.chat.push(foreignDo), "deploy_mismatch", "foreign_binding"],
    [
      "9b another Worker binds the namespace id",
      (w) => w.scriptBindings.chat.push({ type: "durable_object_namespace", name: "K", namespace_id: NS_ID }),
      "deploy_mismatch",
      "foreign_binding",
    ],
    [
      "9c another Worker service-binds keyward",
      (w) => w.scriptBindings.chat.push({ type: "service", name: "K", service: "keyward" }),
      "deploy_mismatch",
      "foreign_binding",
    ],
    [
      "9d a Pages project binds the KeywardDO namespace",
      (w) => (w.pages[0].deployment_configs = { production: { durable_object_namespaces: { K: { namespace_id: NS_ID } } }, preview: {} }),
      "deploy_mismatch",
      "foreign_binding",
    ],
    [
      "9e a Pages preview service-binds keyward",
      (w) => (w.pages[0].deployment_configs = { production: {}, preview: { services: { K: { service: "keyward", environment: "production" } } } }),
      "deploy_mismatch",
      "foreign_binding",
    ],
    [
      "9f a Pages project on page 2 binds KeywardDO",
      (w) => {
        for (let i = 0; i < 12; i++) w.pages.push({ name: `p${i}`, deployment_configs: { production: {}, preview: {} } });
        w.pages.push({ name: "late", deployment_configs: { production: { durable_object_namespaces: { K: { namespace_id: NS_ID } } } } });
      },
      "deploy_mismatch",
      "foreign_binding",
    ],
    ["10 route on keyward.soleur.ai", (w) => w.routes.push({ id: "r2", pattern: "keyward.soleur.ai/*", script: "chat" }), "deploy_mismatch", "zone_route"],
    ["10b wildcard route covering keyward", (w) => w.routes.push({ id: "r2", pattern: "*.soleur.ai/*", script: "chat" }), "deploy_mismatch", "zone_route"],
    ["10c route running keyward elsewhere", (w) => w.routes.push({ id: "r2", pattern: "soleur.ai/kw/*", script: "keyward" }), "deploy_mismatch", "zone_route"],
    ["6a content fetch fails", (w) => (w.failCf = "/content/v2"), "watch_blind", "cf_content"],
    ["6b settings fetch fails", (w) => (w.failCf = "/scripts/keyward/settings"), "watch_blind", "cf_settings"],
    ["6c subdomain fetch fails", (w) => (w.failCf = "/subdomain"), "watch_blind", "cf_subdomain"],
    ["6d domains fetch fails", (w) => (w.failCf = "/workers/domains"), "watch_blind", "cf_domains"],
    ["6e GitHub fails", (w) => (w.failGithub = true), "watch_blind", "github"],
    ["6g deployments fetch fails", (w) => (w.failCf = "/deployments"), "watch_blind", "cf_deployments"],
    ["6h deployments list empty", (w) => (w.deployments = []), "watch_blind", "cf_deployments"],
    ["6i namespaces fetch fails", (w) => (w.failCf = "/durable_objects/namespaces"), "watch_blind", "cf_namespaces"],
    ["6j script list fails", (w) => (w.failPathEnd = "/workers/scripts"), "watch_blind", "cf_scripts"],
    ["6k script list omits keyward", (w) => (w.scripts = ["chat"]), "watch_blind", "cf_scripts"],
    ["6l another script's settings fail", (w) => (w.failCf = "/scripts/chat/settings"), "watch_blind", "cf_script_settings"],
    ["6m Pages list fails", (w) => (w.failCf = "/pages/projects"), "watch_blind", "cf_pages"],
    ["6n Pages project without deployment_configs", (w) => delete w.pages[0].deployment_configs, "watch_blind", "cf_pages"],
    ["6o zone routes fail", (w) => (w.failCf = "/workers/routes"), "watch_blind", "cf_routes"],
  ];

  it.each(rows)("row %s -> RED", async (_name, mutate, event, cause) => {
    const w = greenWorld();
    mutate(w);
    installWorld(w);
    const out = await run();
    expect(out).toMatchObject({ ok: false });
    const r = raised();
    expect(r).toContainEqual({ event, cause, component: "keyward" });
    // Raised once per run, not once per step replay.
    expect(r.filter((e) => e.event === event && e.cause === cause)).toHaveLength(1);
    for (const e of r) expect(["deploy_mismatch", "watch_blind"]).toContain(e.event);
    // The cron check-in reports blind reads as error; drift is paged by the keyward rule, not the monitor.
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: event !== "watch_blind" })]);
  });

  it("a deploy in the last 65 minutes raises deploy_seen even when everything matches", async () => {
    const w = greenWorld();
    w.deployments.unshift({ id: "d3", created_on: hoursAgo(0.5), source: "terraform", author_email: "op@example.com", versions: [{ version_id: "v3", percentage: 100 }] });
    installWorld(w);
    const out = await run();
    expect(raised()).toEqual([{ event: "deploy_seen", cause: "recent_deploy", component: "keyward" }]);
    const detail = (h.reportSilentFallbackSpy.mock.calls[0][1] as { extra: { detail: string } }).extra.detail;
    expect(detail).toContain("d3");
    expect(detail).toContain("op@example.com");
    expect(out).toMatchObject({ ok: true });
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: true })]);
  });

  it("a mint that throws is watch_blind github_mint, tagged keyward, and the run still returns", async () => {
    installWorld(greenWorld());
    h.mintSpy.mockImplementation(async () => {
      throw new Error("installation lookup 401 (injected)");
    });
    const out = await run();
    expect(out).toMatchObject({ ok: false });
    expect(raised()).toEqual([{ event: "watch_blind", cause: "github_mint", component: "keyward" }]);
    expect(h.requestSpy).not.toHaveBeenCalled();
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: false })]);
  });

  it.each([
    ["KEYWARD_WATCH_CF_TOKEN", undefined],
    ["KEYWARD_WATCH_CF_ACCOUNT_ID", "not-hex"],
    ["KEYWARD_WATCH_CF_ZONE_ID", undefined],
    ["KEYWARD_WATCH_CF_ZONE_ID", "soleur.ai"],
  ])("6f %s=%s is watch_blind config, never ok", async (key, value) => {
    installWorld(greenWorld());
    if (value === undefined) delete process.env[key];
    else process.env[key] = value;
    const out = await run();
    expect(out).toMatchObject({ ok: false });
    expect(raised()).toEqual([{ event: "watch_blind", cause: "config", component: "keyward" }]);
    expect(fetched).toEqual([]);
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: false })]);
  });

  it("never sends the read token anywhere but api.cloudflare.com", async () => {
    const seen: string[] = [];
    installWorld(greenWorld());
    const inner = globalThis.fetch;
    vi.stubGlobal("fetch", async (url: string, init?: RequestInit) => {
      seen.push(new URL(String(url)).host);
      expect(JSON.stringify(init?.headers ?? {})).toContain("cf-read-token");
      return inner(url, init);
    });
    await run();
    expect(seen.length).toBeGreaterThanOrEqual(9);
    expect(new Set(seen)).toEqual(new Set(["api.cloudflare.com"]));
  });
});
