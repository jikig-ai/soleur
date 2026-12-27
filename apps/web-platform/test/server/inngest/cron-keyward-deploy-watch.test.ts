// Guard 2 (ADR-341): the keyward deploy watcher. Every mutation row in the
// plan's matrix is a case here; a green run must raise nothing.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => {
  process.env.NEXT_PHASE = "phase-production-build";
  // Guard 1 mutation 5 at module load: the retired account and zone keys name a foreign id while
  // the watcher is imported, so a watcher that captures either into a module-level constant
  // builds foreign URLs in every test (the per-test row below covers a read at run time).
  process.env.KEYWARD_WATCH_CF_ACCOUNT_ID = "0123456789abcdef0123456789abcdef";
  process.env.KEYWARD_WATCH_CF_ZONE_ID = "fedcba9876543210fedcba9876543210";
  return {
    requestSpy: vi.fn(),
    reportSilentFallbackSpy: vi.fn((..._args: unknown[]) => {}),
    mintSpy: vi.fn(async (..._args: unknown[]) => "fake-installation-token"),
    heartbeatSpy: vi.fn(async (..._args: unknown[]) => {}),
  };
});

// The verdict line's carrier is the watcher's module-scope pino at WARN (cert-reissue-marker.ts
// H-T1/H-T2): real pino serialization into a capture buffer, so the tests read the emitted level
// and msg exactly as Vector would, not a vi.fn() call record.
const pinoLines = vi.hoisted(() => [] as string[]);
vi.mock("pino", async (importOriginal) => {
  const actual = (await importOriginal()) as Record<string, unknown>;
  const realPino = actual.default as (o: unknown, d: unknown) => unknown;
  return {
    ...actual,
    // Object.assign keeps pino's statics (pino.levels, pino.stdSerializers) that server/logger.ts reads.
    default: Object.assign((opts: unknown) => realPino(opts, { write: (s: string) => void pinoLines.push(s) }), realPino),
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
  CF_RETRY,
  cronKeywardDeployWatch,
  cronKeywardDeployWatchHandler,
  KEYWARD_EXPECTED,
} from "@/server/inngest/functions/cron-keyward-deploy-watch";
import { runLikeInngest } from "../../helpers/inngest-step-harness";

// The committed dedicated account (#13799): every fixture URL is built from it, never from env.
const ACCOUNT = KEYWARD_EXPECTED.account;
// A synthetic other account, for the rows proving env cannot redirect the reads.
const OTHER_ACCOUNT = "0123456789abcdef0123456789abcdef";
const NS_ID = "aaaabbbbccccddddeeeeffff00001111";
const enc = new TextEncoder();
const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };
const hoursAgo = (n: number) => new Date(Date.now() - n * 3600_000).toISOString();

type Obj = Record<string, unknown>;
type World = {
  main: Record<string, string>;
  deployed: Record<string, string>;
  bindings: Obj[];
  /** The keyward script's workers.dev state. Obj, so rows can drop a field or give it a non-boolean. */
  subdomain: Obj;
  /** GET /accounts/{id}/workers/subdomain result. */
  accountSubdomain: Obj;
  domains: string[];
  invocationLogs: boolean;
  observability: boolean;
  deployments: Obj[];
  namespaces: Obj[];
  scripts: string[];
  scriptBindings: Record<string, Obj[]>;
  pages: Obj[];
  failCf?: string;
  failPathEnd?: string;
  failGithub?: boolean;
  /** Per-URL scripted answers, consumed in order: an HTTP status, or "throw" for a timeout. Then the normal answer. */
  flaky?: Array<{ match: string; responses: Array<number | "throw"> }>;
  /** Delay on other scripts' settings reads, to observe how many run at once. */
  settingsDelayMs?: number;
};

const SRC = { "index.js": "export default {}\n", "label-do.js": "// kek\n", "policy.js": "export const x = 1;\n" };

function greenWorld(): World {
  return {
    main: { ...SRC },
    deployed: { ...SRC },
    bindings: [{ type: "durable_object_namespace", name: "KEYWARD", class_name: "KeywardDO" }],
    // ORIGIN is the account's workers.dev hostname: the route is on, previews are off, no custom domain.
    subdomain: { enabled: true, previews_enabled: false },
    accountSubdomain: { subdomain: KEYWARD_EXPECTED.workersSubdomain },
    domains: [],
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
const settingsLoad = { inFlight: 0, max: 0 };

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
    const flaky = w.flaky?.find((f) => u.href.includes(f.match) && f.responses.length > 0);
    if (flaky) {
      const r = flaky.responses.shift();
      if (r === "throw") throw new DOMException("The operation was aborted due to timeout", "TimeoutError");
      return new Response("{}", { status: r });
    }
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
    if (p === `${acct}/workers/subdomain`) return cfOk(w.accountSubdomain);
    if (p === `${acct}/workers/scripts/keyward/deployments`) return cfOk({ deployments: w.deployments });
    if (p === `${acct}/workers/domains` && u.searchParams.get("service") === "keyward") {
      return cfOk(w.domains.map((hostname) => ({ hostname, service: "keyward" })));
    }
    if (p === `${acct}/workers/durable_objects/namespaces`) return page(w.namespaces, u);
    if (p === `${acct}/workers/scripts`) return cfOk(w.scripts.map((id) => ({ id })));
    const settings = new RegExp(`^${acct}/workers/scripts/([^/]+)/settings$`).exec(p);
    if (settings && settings[1] in w.scriptBindings) {
      settingsLoad.inFlight++;
      settingsLoad.max = Math.max(settingsLoad.max, settingsLoad.inFlight);
      try {
        if (w.settingsDelayMs) await new Promise((r) => setTimeout(r, w.settingsDelayMs));
        return cfOk({ bindings: w.scriptBindings[settings[1]] });
      } finally {
        settingsLoad.inFlight--;
      }
    }
    if (p === `${acct}/pages/projects`) return page(w.pages, u);
    throw new Error(`unexpected fetch ${u.href}`);
  });
}

async function run(event?: { name: string; ts?: number; data?: Record<string, unknown> }) {
  const r = await runLikeInngest(({ step }) => cronKeywardDeployWatchHandler({ event, step, logger } as never), { maxAttempts: 1 });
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
  settingsLoad.inFlight = 0;
  settingsLoad.max = 0;
  CF_RETRY.delayMs = 0;
  process.env.KEYWARD_WATCH_CF_TOKEN = "cf-read-token";
  // Retired keys (#13799): the watcher reads neither, so the default world runs without them.
  delete process.env.KEYWARD_WATCH_CF_ACCOUNT_ID;
  delete process.env.KEYWARD_WATCH_CF_ZONE_ID;
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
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

/**
 * HCL with every comment removed (block comments, `#` and `//` line comments), string literals kept intact,
 * so a commented-out copy of a block or attribute can neither satisfy nor trip an assertion.
 */
function stripHclComments(src: string): string {
  let out = "";
  let inStr = false;
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (inStr) {
      out += c;
      if (c === "\\") out += src[++i] ?? "";
      else if (c === '"') inStr = false;
    } else if (c === '"') {
      inStr = true;
      out += c;
    } else if (c === "/" && src[i + 1] === "*") {
      const end = src.indexOf("*/", i + 2);
      i = end < 0 ? src.length : end + 1;
    } else if (c === "#" || (c === "/" && src[i + 1] === "/")) {
      const nl = src.indexOf("\n", i);
      i = nl < 0 ? src.length : nl - 1;
    } else {
      out += c;
    }
  }
  return out;
}

/** The one `resource "T" "L" { ... }` block (comments stripped); undefined unless it occurs exactly once. */
function hclResource(src: string, type: string, label: string): string | undefined {
  const code = stripHclComments(src);
  const starts = [...code.matchAll(new RegExp(`^[ \\t]*resource[ \\t]+"${type}"[ \\t]+"${label}"[ \\t]*\\{`, "gm"))];
  if (starts.length !== 1) return undefined;
  const rest = code.slice(starts[0].index);
  const close = rest.search(/\n\}[ \t]*(\n|$)/);
  return close < 0 ? undefined : rest.slice(0, close + 2);
}

// The workers.dev and custom-domain rows live in apps/keyward/worker/test/infra-parity.test.js. This file
// owns only what pins the watcher's own constant (KEYWARD_EXPECTED.binding / .script) to worker.tf.
describe("watcher expectations match apps/keyward/infra/worker.tf (parity)", () => {
  const workerTf = readFileSync(join(__dirname, "../../../../keyward/infra/worker.tf"), "utf8");

  it("script name and the one binding", () => {
    const script = hclResource(workerTf, "cloudflare_workers_script", "keyward");
    expect(script, "exactly one uncommented cloudflare_workers_script.keyward").toBeDefined();
    expect(/^\s*script_name\s*=\s*"([^"]+)"/m.exec(script as string)?.[1]).toBe(KEYWARD_EXPECTED.script);
    const bindings = /bindings\s*=\s*\[([\s\S]*?)\n\s*\]/.exec(script as string)?.[1] ?? "";
    const entries = bindings.split(/\},\s*\{/);
    expect(entries).toHaveLength(1);
    const attr = (k: string) => new RegExp(`^\\s*${k}\\s*=\\s*"([^"]+)"`, "m").exec(bindings)?.[1];
    expect({ name: attr("name"), type: attr("type"), class_name: attr("class_name") }).toEqual(KEYWARD_EXPECTED.binding);
    expect(bindings).not.toMatch(/script_name|namespace_id|environment/);
  });

  it("the extractor ignores commented copies and refuses a duplicate (harness rows)", () => {
    const real = `resource "cloudflare_workers_script" "keyward" {\n  script_name = "keyward"\n}\n`;
    const evil = `resource "cloudflare_workers_script" "keyward" {\n  script_name = "evil"\n}\n`;
    const commented = (b: string) => `${b.trimEnd().replace(/^/gm, "# ")}\n`;
    expect(hclResource(`/*\n${evil}*/\n${real}`, "cloudflare_workers_script", "keyward")).toContain('"keyward"');
    expect(hclResource(`${commented(evil)}${real}`, "cloudflare_workers_script", "keyward")).not.toContain("evil");
    expect(hclResource(`// x\n${real}`, "cloudflare_workers_script", "keyward")).toContain('"keyward"');
    expect(hclResource(`${real}${evil}`, "cloudflare_workers_script", "keyward")).toBeUndefined();
    expect(hclResource(`/*\n${real}*/\n`, "cloudflare_workers_script", "keyward")).toBeUndefined();
    // A `#` or `//` inside a string literal is not a comment.
    expect(stripHclComments(`url = "https://a#b" # gone\n`)).toBe(`url = "https://a#b" \n`);
  });
});

/**
 * One `export const NAME = "..."` string literal from a JS module, or undefined. Keyed on the
 * declaration syntax, not on one spelling: indentation, spacing and a trailing comment are allowed.
 */
function constLiteral(src: string, name: string): string | undefined {
  return new RegExp(`^\\s*export\\s+const\\s+${name}\\s*=\\s*"([^"\\n]*)"\\s*;?\\s*(?://.*)?$`, "m").exec(src)?.[1];
}

describe("watcher expectations match apps/keyward/worker/src/config.js (Guard 1 parity)", () => {
  const configJs = readFileSync(join(__dirname, "../../../../keyward/worker/src/config.js"), "utf8");
  const read = (name: string) => {
    const v = constLiteral(configJs, name);
    // An extractor that finds nothing must fail here, not compare undefined with undefined.
    expect(v, `config.js ${name}`).toBeDefined();
    return v as string;
  };

  it("account id", () => {
    expect(read("CF_ACCOUNT_ID")).toMatch(/^[0-9a-f]{32}$/);
    expect(KEYWARD_EXPECTED.account).toBe(read("CF_ACCOUNT_ID"));
  });

  it("workers.dev subdomain", () => {
    expect(KEYWARD_EXPECTED.workersSubdomain).toBe(read("WORKERS_SUBDOMAIN"));
  });

  it("hostname is keyward.<subdomain>.workers.dev and ORIGIN is https on it", () => {
    expect(KEYWARD_EXPECTED.hostname).toBe(`${KEYWARD_EXPECTED.script}.${KEYWARD_EXPECTED.workersSubdomain}.workers.dev`);
    expect(read("ORIGIN")).toBe(`https://${KEYWARD_EXPECTED.hostname}`);
  });

  it("the extractor returns what the source says (H1 re-indented with a comment, H2 a different id)", () => {
    expect(constLiteral(`  export  const CF_ACCOUNT_ID="${OTHER_ACCOUNT}"; // moved\n`, "CF_ACCOUNT_ID")).toBe(OTHER_ACCOUNT);
    expect(constLiteral(`export const CF_ACCOUNT_ID_PREV = "${OTHER_ACCOUNT}";\n`, "CF_ACCOUNT_ID")).toBeUndefined();
    expect(constLiteral(`// export const ORIGIN = "x"\n`, "ORIGIN")).toBeUndefined();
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

  it("green: Cloudflare echoing unknown extra fields changes nothing (Guard 2 H1)", async () => {
    const w = greenWorld();
    w.subdomain.zone_id = "z";
    w.subdomain.something_new = { nested: true };
    w.accountSubdomain.created_on = "2026-12-09T00:00:00Z";
    installWorld(w);
    expect(await run()).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
  });

  it("every Cloudflare read is scoped to the committed dedicated account, and no zone is read", async () => {
    installWorld(greenWorld());
    await run();
    expect(fetched.length).toBeGreaterThan(0);
    for (const f of fetched) {
      expect(f.startsWith(`/client/v4/accounts/${KEYWARD_EXPECTED.account}/`), f).toBe(true);
    }
    expect(fetched.some((f) => f.includes("/zones/"))).toBe(false);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/scripts/keyward/subdomain`);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/domains?service=keyward`);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/subdomain`);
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
    ["5 workers.dev disabled", (w) => (w.subdomain.enabled = false), "deploy_mismatch", "workers_dev"],
    ["5b previews enabled", (w) => (w.subdomain.previews_enabled = true), "deploy_mismatch", "workers_dev"],
    // `enabled === true` is required: a missing or non-boolean field is not "on".
    ["5c enabled missing", (w) => delete w.subdomain.enabled, "deploy_mismatch", "workers_dev"],
    ["5d enabled is the string 'true'", (w) => (w.subdomain.enabled = "true"), "deploy_mismatch", "workers_dev"],
    ["5e enabled is 1", (w) => (w.subdomain.enabled = 1), "deploy_mismatch", "workers_dev"],
    ["5f enabled is null", (w) => (w.subdomain.enabled = null), "deploy_mismatch", "workers_dev"],
    // `previews_enabled !== false` is exposed: a missing or non-boolean field is not "off".
    ["5g previews_enabled missing", (w) => delete w.subdomain.previews_enabled, "deploy_mismatch", "workers_dev"],
    ["5h previews_enabled is the string 'false'", (w) => (w.subdomain.previews_enabled = "false"), "deploy_mismatch", "workers_dev"],
    ["5i route off and previews on", (w) => Object.assign(w.subdomain, { enabled: false, previews_enabled: true }), "deploy_mismatch", "workers_dev"],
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
    ["6a content fetch fails", (w) => (w.failCf = "/content/v2"), "watch_blind", "cf_content"],
    ["6b settings fetch fails", (w) => (w.failCf = "/scripts/keyward/settings"), "watch_blind", "cf_settings"],
    ["6c subdomain fetch fails", (w) => (w.failCf = "/scripts/keyward/subdomain"), "watch_blind", "cf_subdomain"],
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
    // Account subdomain (CTO F3; the rehearsal measured 200 on this read, so it is always checked).
    ["11 account subdomain re-registered", (w) => (w.accountSubdomain.subdomain = "soleur-keyward-2"), "deploy_mismatch", "account_subdomain"],
    ["11b account subdomain differs in case", (w) => (w.accountSubdomain.subdomain = "Soleur-Keyward"), "deploy_mismatch", "account_subdomain"],
    ["11c account subdomain read fails", (w) => (w.failPathEnd = `/accounts/${ACCOUNT}/workers/subdomain`), "watch_blind", "cf_account_subdomain"],
    ["11d account subdomain field missing", (w) => delete w.accountSubdomain.subdomain, "watch_blind", "cf_account_subdomain"],
    ["11e account subdomain not a string", (w) => (w.accountSubdomain.subdomain = 7), "watch_blind", "cf_account_subdomain"],
    ["11f account subdomain read refused (403, not retried)", (w) => (w.flaky = [{ match: `/accounts/${ACCOUNT}/workers/subdomain`, responses: [403] }]), "watch_blind", "cf_account_subdomain"],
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
    ["KEYWARD_WATCH_CF_TOKEN", ""],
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

  it.each([
    ["unset", {}],
    ["set to junk", { KEYWARD_WATCH_CF_ACCOUNT_ID: "not-hex", KEYWARD_WATCH_CF_ZONE_ID: "soleur.ai" }],
  ] as Array<[string, Record<string, string>]>)("the retired account and zone keys %s do not gate the run (only the token does)", async (_n, env) => {
    Object.assign(process.env, env);
    installWorld(greenWorld());
    expect(await run()).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
    expect(heartbeat()).toEqual([expect.objectContaining({ ok: true })]);
  });

  it("KEYWARD_WATCH_CF_ACCOUNT_ID naming another account cannot redirect a read (Guard 1 mutation 5)", async () => {
    process.env.KEYWARD_WATCH_CF_ACCOUNT_ID = OTHER_ACCOUNT;
    installWorld(greenWorld());
    expect(await run()).toMatchObject({ ok: true });
    expect(fetched.length).toBeGreaterThanOrEqual(9);
    for (const f of fetched) {
      expect(f.startsWith(`/client/v4/accounts/${KEYWARD_EXPECTED.account}/`), f).toBe(true);
      expect(f, f).not.toContain(OTHER_ACCOUNT);
    }
  });

  // Guard 2 row 3 (and H2: the domains URL must have been read, so a world that never wires
  // the override cannot pass): ORIGIN is the workers.dev hostname, so any custom domain pages.
  it.each([
    ["the old custom domain", ["keyward.soleur.ai"]],
    ["a custom domain on the workers.dev hostname itself", [KEYWARD_EXPECTED.hostname]],
    ["two custom domains", ["keyward.soleur.ai", "kw.example.com"]],
  ] as Array<[string, string[]]>)("%s is deploy_mismatch domains", async (_n, domains) => {
    const w = greenWorld();
    w.domains = domains;
    installWorld(w);
    expect(await run()).toMatchObject({ ok: false });
    expect(raised()).toEqual([{ event: "deploy_mismatch", cause: "domains", component: "keyward" }]);
    expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/domains?service=keyward`);
    const detail = (h.reportSilentFallbackSpy.mock.calls[0][1] as { extra: { detail: string } }).extra.detail;
    for (const d of domains) expect(detail).toContain(d);
  });

  describe("keyward_watch_verdict: one structured line on every run", () => {
    const verdictRows = () =>
      pinoLines
        .flatMap((l) => l.split("\n").filter(Boolean))
        .map((l) => JSON.parse(l) as Obj)
        .filter((r) => String(r.msg).startsWith("keyward_watch_verdict "));
    const FIELDS = ["fn", "verdict", "trigger", "main_sha", "event_id", "events"] as const;
    const verdictLines = () => verdictRows().map((r) => Object.fromEntries(FIELDS.map((k) => [k, r[k]])) as Obj);
    const verdictMessages = () => verdictRows().map((r) => r.msg as string);
    const ctxLoggerVerdictCalls = () =>
      [logger.info, logger.warn, logger.error].flatMap((fn) => fn.mock.calls).filter((c) => c.some((a) => String(a).includes("keyward_watch_verdict")));
    const MAIN_SHA = "a".repeat(10);
    const MANUAL = { name: "cron/keyward-deploy-watch.manual-trigger", data: {} };

    beforeEach(() => {
      pinoLines.length = 0;
      logger.info.mockClear();
      logger.warn.mockClear();
      logger.error.mockClear();
    });

    it("carrier: module pino at WARN (level 40, so Vector's warn filter ships it), never the ctx logger", async () => {
      installWorld(greenWorld());
      await run(MANUAL);
      const rows = verdictRows();
      expect(rows).toHaveLength(1);
      expect(rows[0].level).toBe(40);
      expect(rows[0].component).toBe("keyward");
      // pii_scrub_drop_userdata deletes a top-level `message`; the k=v text rides pino's `msg`.
      expect(rows[0]).not.toHaveProperty("message");
      expect(ctxLoggerVerdictCalls()).toEqual([]);
    });

    it("green", async () => {
      installWorld(greenWorld());
      await run(MANUAL);
      expect(verdictLines()).toEqual([
        { fn: "cron-keyward-deploy-watch", verdict: "green", trigger: MANUAL.name, main_sha: MAIN_SHA, event_id: "unknown", events: [] },
      ]);
      // The message text carries the verdict: Better Stack rows are double-encoded, so a grep sees only plain text.
      expect(verdictMessages()).toEqual([
        `keyward_watch_verdict verdict=green trigger=${MANUAL.name} main_sha=${MAIN_SHA} event_id=unknown events=none`,
      ]);
    });

    it("event_id: the Inngest event id, else the run id", async () => {
      installWorld(greenWorld());
      await runLikeInngest(({ step }) => cronKeywardDeployWatchHandler({ event: { ...MANUAL, id: "01EVENTID" }, step, logger, runId: "01RUNID" } as never), { maxAttempts: 1 });
      await runLikeInngest(({ step }) => cronKeywardDeployWatchHandler({ event: MANUAL, step, logger, runId: "01RUNID" } as never), { maxAttempts: 1 });
      expect(verdictLines().map((l) => l.event_id)).toEqual(["01EVENTID", "01RUNID"]);
      expect(verdictMessages()[0]).toContain(" event_id=01EVENTID ");
      expect(verdictMessages()[1]).toContain(" event_id=01RUNID ");
    });

    it("green with deploy_seen (a fresh deploy that matches main)", async () => {
      const w = greenWorld();
      w.deployments.unshift({ id: "d3", created_on: hoursAgo(0.5), source: "terraform", versions: [{ version_id: "v3", percentage: 100 }] });
      installWorld(w);
      await run({ name: "inngest/scheduled.timer", ts: Date.now() });
      expect(verdictLines()).toEqual([
        expect.objectContaining({ verdict: "green", trigger: "inngest/scheduled.timer", main_sha: MAIN_SHA, events: ["deploy_seen:recent_deploy"] }),
      ]);
    });

    it("drift", async () => {
      const w = greenWorld();
      w.deployed["index.js"] = "export default { evil: 1 }\n";
      installWorld(w);
      await run(MANUAL);
      expect(verdictLines()).toEqual([expect.objectContaining({ verdict: "drift", main_sha: MAIN_SHA, events: ["deploy_mismatch:module_hash"] })]);
      expect(verdictMessages()).toEqual([
        `keyward_watch_verdict verdict=drift trigger=${MANUAL.name} main_sha=${MAIN_SHA} event_id=unknown events=deploy_mismatch:module_hash`,
      ]);
    });

    it("blind (main unreadable: no main_sha)", async () => {
      const w = greenWorld();
      w.failGithub = true;
      installWorld(w);
      await run(MANUAL);
      expect(verdictLines()).toEqual([expect.objectContaining({ verdict: "blind", trigger: MANUAL.name, main_sha: null, events: ["watch_blind:github"] })]);
    });

    it("blind (no token, no event)", async () => {
      delete process.env.KEYWARD_WATCH_CF_TOKEN;
      installWorld(greenWorld());
      await run();
      expect(verdictLines()).toEqual([expect.objectContaining({ verdict: "blind", trigger: "unknown", main_sha: null, events: ["watch_blind:config"] })]);
      expect(verdictMessages()).toEqual(["keyward_watch_verdict verdict=blind trigger=unknown main_sha=none event_id=unknown events=watch_blind:config"]);
    });

    it("a mismatch outranks a blind read (drift)", async () => {
      const w = greenWorld();
      w.domains = ["keyward.soleur.ai"];
      w.failCf = "/pages/projects";
      installWorld(w);
      await run(MANUAL);
      expect(verdictLines()).toEqual([
        expect.objectContaining({ verdict: "drift", events: expect.arrayContaining(["deploy_mismatch:domains", "watch_blind:cf_pages"]) }),
      ]);
    });
  });

  it("a plain_text or secret binding whose value is 'keyward' is not a foreign binding", async () => {
    const w = greenWorld();
    w.scriptBindings.chat.push(
      { type: "plain_text", name: "SERVICE_LABEL", text: "keyward" },
      { type: "plain_text", name: "keyward", text: "KeywardDO" },
      { type: "json", name: "CFG", json: { target: "keyward", ns: NS_ID } },
    );
    installWorld(w);
    expect(await run()).toMatchObject({ ok: true });
    expect(raised()).toEqual([]);
  });

  it.each([
    ["script_name", { type: "durable_object_namespace", name: "K", class_name: "OtherDO", script_name: "keyward" }],
    ["class_name", { type: "durable_object_namespace", name: "K", class_name: "KeywardDO" }],
    ["dispatch outbound service (nested)", { type: "dispatch_namespace", name: "D", namespace: "tenants", outbound: { worker: { service: "keyward" } } }],
  ])("a binding naming keyward through %s is a foreign binding", async (_k, binding) => {
    const w = greenWorld();
    w.scriptBindings.chat.push(binding);
    installWorld(w);
    expect(await run()).toMatchObject({ ok: false });
    expect(raised()).toEqual([{ event: "deploy_mismatch", cause: "foreign_binding", component: "keyward" }]);
  });

  describe("Cloudflare reads retry once", () => {
    it.each([
      ["a 500", [500]],
      ["a 429", [429]],
      ["a timeout", ["throw"]],
    ] as Array<[string, Array<number | "throw">]>)("one %s then success is green", async (_n, responses) => {
      const w = greenWorld();
      w.flaky = [{ match: "/content/v2", responses: [...responses] }, { match: "/scripts/chat/settings", responses: [...responses] }];
      installWorld(w);
      expect(await run()).toMatchObject({ ok: true });
      expect(raised()).toEqual([]);
      expect(fetched.filter((f) => f.endsWith("/content/v2"))).toHaveLength(2);
      expect(fetched.filter((f) => f.endsWith("/scripts/chat/settings"))).toHaveLength(2);
    });

    it.each([
      ["500 then 503", [500, 503], "cf_content"],
      ["429 then timeout", [429, "throw"], "cf_content"],
    ] as Array<[string, Array<number | "throw">, string]>)("%s is watch_blind after exactly two tries", async (_n, responses, cause) => {
      const w = greenWorld();
      w.flaky = [{ match: "/content/v2", responses: [...responses] }];
      installWorld(w);
      expect(await run()).toMatchObject({ ok: false });
      expect(raised()).toEqual([{ event: "watch_blind", cause, component: "keyward" }]);
      expect(fetched.filter((f) => f.endsWith("/content/v2"))).toHaveLength(2);
    });

    it("a 403 is not retried and is watch_blind", async () => {
      const w = greenWorld();
      w.flaky = [{ match: "/scripts/chat/settings", responses: [403] }];
      installWorld(w);
      expect(await run()).toMatchObject({ ok: false });
      expect(raised()).toEqual([{ event: "watch_blind", cause: "cf_script_settings", component: "keyward" }]);
      expect(fetched.filter((f) => f.endsWith("/scripts/chat/settings"))).toHaveLength(1);
    });
  });

  it("reads other scripts' settings at most 5 at a time, and still reads every one", async () => {
    const w = greenWorld();
    for (let i = 0; i < 17; i++) {
      w.scripts.push(`s${i}`);
      w.scriptBindings[`s${i}`] = [];
    }
    w.scriptBindings.s16 = [foreignDo];
    w.settingsDelayMs = 5;
    installWorld(w);
    expect(await run()).toMatchObject({ ok: false });
    expect(raised()).toEqual([{ event: "deploy_mismatch", cause: "foreign_binding", component: "keyward" }]);
    expect(settingsLoad.max).toBeGreaterThan(1);
    expect(settingsLoad.max).toBeLessThanOrEqual(5);
    for (const s of ["chat", ...Array.from({ length: 17 }, (_, i) => `s${i}`)]) {
      expect(fetched).toContain(`/client/v4/accounts/${ACCOUNT}/workers/scripts/${s}/settings`);
    }
  });

  describe("deploy_seen window is anchored to the scheduled tick", () => {
    // The 10:23 tick's run starts 40 minutes late, at 11:03. The 09:23 run covered up to at least 09:23,
    // so this run must reach back to 09:18 (tick - 65 min), not 09:58 (start - 65 min).
    const START = Date.parse("2026-12-07T11:03:00Z");
    const TICK = Date.parse("2026-12-07T10:23:00Z");
    const at = (iso: string) => ({ id: `d@${iso}`, created_on: iso, source: "wrangler", versions: [{ version_id: "vx", percentage: 100 }] });
    const lateWorld = () => {
      const w = greenWorld();
      w.deployments.push(at("2026-12-07T09:53:00Z"), at("2026-12-07T09:10:00Z"));
      return w;
    };
    const detail = () => (h.reportSilentFallbackSpy.mock.calls[0][1] as { extra: { detail: string } }).extra.detail;

    beforeEach(() => {
      vi.useFakeTimers({ toFake: ["Date"], now: START });
    });

    it("a cron run 40 minutes late sees a deployment 70 minutes before its start (event ts)", async () => {
      installWorld(lateWorld());
      await run({ name: "inngest/scheduled.timer", ts: TICK + 40, data: { cron: "23 * * * *" } });
      expect(raised()).toEqual([{ event: "deploy_seen", cause: "recent_deploy", component: "keyward" }]);
      expect(detail()).toContain("2026-12-07T09:53:00Z");
      expect(detail()).not.toContain("2026-12-07T09:10:00Z");
    });

    it.each([
      ["no ts", undefined],
      ["a ts in the future", START + 3600_000],
      ["a ts days old", START - 3 * 86400_000],
    ])("a cron event with %s reaches back to the tick before the :23 tick at or before now", async (_n, ts) => {
      installWorld(lateWorld());
      await run({ name: "inngest/scheduled.timer", ...(ts === undefined ? {} : { ts }), data: { cron: "23 * * * *" } });
      expect(raised()).toEqual([{ event: "deploy_seen", cause: "recent_deploy", component: "keyward" }]);
      // 10:23 - 1 h - 65 min = 08:18: both deploys page (twice at worst, never missed).
      expect(detail()).toContain("2026-12-07T09:53:00Z");
      expect(detail()).toContain("2026-12-07T09:10:00Z");
    });

    it("a cron run more than an hour late still reaches back to its own tick via ts", async () => {
      vi.setSystemTime(Date.parse("2026-12-07T12:13:00Z"));
      installWorld(lateWorld());
      await run({ name: "inngest/scheduled.timer", ts: TICK, data: { cron: "23 * * * *" } });
      expect(detail()).toContain("2026-12-07T09:53:00Z");
    });

    it("a manual trigger looks back 65 minutes from now", async () => {
      const w = lateWorld();
      w.deployments.push(at("2026-12-07T10:00:00Z"));
      installWorld(w);
      await run({ name: "cron/keyward-deploy-watch.manual-trigger", ts: TICK, data: {} });
      expect(detail()).toContain("2026-12-07T10:00:00Z");
      expect(detail()).not.toContain("2026-12-07T09:53:00Z");
    });

    it("a deployment dated after now still pages (no upper bound)", async () => {
      const w = greenWorld();
      w.deployments.unshift(at("2026-12-07T11:30:00Z"));
      installWorld(w);
      await run({ name: "inngest/scheduled.timer", ts: TICK });
      expect(detail()).toContain("2026-12-07T11:30:00Z");
    });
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
