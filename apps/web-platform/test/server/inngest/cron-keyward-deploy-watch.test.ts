// Guard 2 (ADR-341): the keyward deploy watcher. Every mutation row in the
// plan's matrix is a case here; a green run must raise nothing.
import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => {
  process.env.NEXT_PHASE = "phase-production-build";
  return {
    requestSpy: vi.fn(),
    reportSilentFallbackSpy: vi.fn((..._args: unknown[]) => {}),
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
  return { ...actual, mintInstallationToken: vi.fn(async () => "fake-installation-token") };
});

vi.mock("@/server/observability", async () => {
  const actual = await vi.importActual<typeof import("@/server/observability")>("@/server/observability");
  return { ...actual, reportSilentFallback: h.reportSilentFallbackSpy };
});

import { keywardModuleHash, KeywardHashInputError } from "@/server/inngest/_keyward-module-hash";
import {
  cronKeywardDeployWatch,
  cronKeywardDeployWatchHandler,
} from "@/server/inngest/functions/cron-keyward-deploy-watch";
import { runLikeInngest } from "../../helpers/inngest-step-harness";

const ACCOUNT = "0123456789abcdef0123456789abcdef";
const enc = new TextEncoder();
const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };

type World = {
  main: Record<string, string>;
  deployed: Record<string, string>;
  bindings: Array<Record<string, string>>;
  subdomain: { enabled: boolean; previews_enabled: boolean };
  domains: string[];
  invocationLogs: boolean;
  failCf?: string;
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
  };
}

let world: World;

const cfOk = (result: unknown) => new Response(JSON.stringify({ success: true, result }), { status: 200 });

function installWorld(w: World) {
  world = w;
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
    const u = String(url);
    if (w.failCf && u.includes(w.failCf)) return new Response("{}", { status: 500 });
    if (u.endsWith("/workers/scripts/keyward/content/v2")) {
      const fd = new FormData();
      for (const [name, body] of Object.entries(w.deployed)) {
        fd.append(name, new File([enc.encode(body)], name, { type: "application/javascript+module" }));
      }
      return new Response(fd);
    }
    if (u.endsWith("/workers/scripts/keyward/settings")) {
      return cfOk({ bindings: w.bindings, observability: { enabled: true, logs: { enabled: true, invocation_logs: w.invocationLogs } } });
    }
    if (u.endsWith("/workers/scripts/keyward/subdomain")) return cfOk(w.subdomain);
    if (u.includes("/workers/domains?service=keyward")) return cfOk(w.domains.map((hostname) => ({ hostname, service: "keyward" })));
    throw new Error(`unexpected fetch ${u}`);
  });
}

async function run() {
  const r = await runLikeInngest(({ step }) => cronKeywardDeployWatchHandler({ step, logger }), { maxAttempts: 1 });
  expect(r.outcome).toBe("returned");
  return r.value;
}

function raised(): Array<{ event: string; cause: string }> {
  return h.reportSilentFallbackSpy.mock.calls.map((c) => {
    const tags = (c[1] as { tags: Record<string, string> }).tags;
    return { event: tags.event, cause: tags.cause, component: tags.component } as never;
  });
}

beforeEach(() => {
  h.requestSpy.mockReset();
  h.reportSilentFallbackSpy.mockClear();
  process.env.KEYWARD_WATCH_CF_TOKEN = "cf-read-token";
  process.env.KEYWARD_WATCH_CF_ACCOUNT_ID = ACCOUNT;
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

describe("cron-keyward-deploy-watch (Guard 2)", () => {
  it("registers", () => {
    expect(cronKeywardDeployWatch).toBeDefined();
  });

  it("green: deployed matches main, raises nothing", async () => {
    installWorld(greenWorld());
    const out = await run();
    expect(out).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
  });

  const rows: Array<[string, (w: World) => void, string, string]> = [
    ["1 deployed bytes differ", (w) => (w.deployed["index.js"] = "export default { evil: 1 }\n"), "deploy_mismatch", "module_hash"],
    ["2a CF returns zero modules", (w) => (w.deployed = {}), "watch_blind", "deployed_empty"],
    ["2b GitHub returns zero files", (w) => (w.main = {}), "watch_blind", "main_empty"],
    ["3 module 2 altered", (w) => (w.deployed["policy.js"] = "export const x = 2;\n"), "deploy_mismatch", "module_hash"],
    ["3b extra deployed module", (w) => (w.deployed["extra.js"] = "1"), "deploy_mismatch", "module_hash"],
    [
      "4 second binding",
      (w) => w.bindings.push({ type: "plain_text", name: "ADMIN_PUBKEY", text: "x" }),
      "deploy_mismatch",
      "bindings",
    ],
    ["5 workers.dev enabled", (w) => (w.subdomain.enabled = true), "deploy_mismatch", "workers_dev"],
    ["5b previews enabled", (w) => (w.subdomain.previews_enabled = true), "deploy_mismatch", "workers_dev"],
    ["extra custom domain", (w) => w.domains.push("evil.soleur.ai"), "deploy_mismatch", "domains"],
    ["invocation logs on", (w) => (w.invocationLogs = true), "deploy_mismatch", "invocation_logs"],
    ["6a content fetch fails", (w) => (w.failCf = "/content/v2"), "watch_blind", "cf_content"],
    ["6b settings fetch fails", (w) => (w.failCf = "/settings"), "watch_blind", "cf_settings"],
    ["6c subdomain fetch fails", (w) => (w.failCf = "/subdomain"), "watch_blind", "cf_subdomain"],
    ["6d domains fetch fails", (w) => (w.failCf = "/workers/domains"), "watch_blind", "cf_domains"],
    ["6e GitHub fails", (w) => (w.failGithub = true), "watch_blind", "github"],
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
  });

  it("6f missing read token is watch_blind, never ok", async () => {
    installWorld(greenWorld());
    delete process.env.KEYWARD_WATCH_CF_TOKEN;
    const out = await run();
    expect(out).toMatchObject({ ok: false });
    expect(raised()).toContainEqual({ event: "watch_blind", cause: "config", component: "keyward" });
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
    expect(seen.length).toBeGreaterThanOrEqual(4);
    expect(new Set(seen)).toEqual(new Set(["api.cloudflare.com"]));
  });
});
