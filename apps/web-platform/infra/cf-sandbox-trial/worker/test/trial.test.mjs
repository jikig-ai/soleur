import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { handleInterceptedFetch, makeBoundedBodyReader, probeWorkerdZlib } from "../src/egress-adapter.mjs";
import { parseCliArgs, teardownTrialResources, verifyTrialClean } from "../src/inventory.mjs";
import {
  ALLOWED_PROBES,
  createSyntheticProbeUpstreamFetch,
  getProbeSpec,
  handleSyntheticProbeUpstream,
  SYNTHETIC_PROBE_HOST,
} from "../src/probes.mjs";
import {
  assertTrialSpendWithinCap,
  execBoundedSession,
  INSTANCE_HOURLY_USD,
  MAX_INSTANCES,
  MAX_TRIAL_HOURS,
  MAX_TRIAL_SPEND_USD,
  parseMaxInstances,
  SAFETY_BUFFER_USD,
  startBoundedSession,
  stopBoundedSession,
  WORKERS_AND_DO_CEILING_USD,
} from "../src/spend-guard.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const wranglerPath = resolve(here, "../wrangler.jsonc");
const mainTfPath = resolve(here, "../../main.tf");
const variablesTfPath = resolve(here, "../../variables.tf");

// Test-only inject host list (production egress-adapter.mjs takes its hosts from the caller per AC-B12a).
const TEST_INJECT_HOSTS = ["api.github.com", "github.com", "uploads.github.com", "codeload.github.com"];

function parseJsonc(raw) {
  let out = "";
  let inString = false;
  let escape = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    const next = raw[i + 1];
    if (inString) {
      out += ch;
      if (escape) escape = false;
      else if (ch === "\\") escape = true;
      else if (ch === '"') inString = false;
      continue;
    }
    if (ch === '"') {
      inString = true;
      out += ch;
    } else if (ch === "/" && next === "/") {
      while (i < raw.length && raw[i] !== "\n") i++;
      out += "\n";
    } else if (ch === "/" && next === "*") {
      i += 2;
      while (i < raw.length && !(raw[i] === "*" && raw[i + 1] === "/")) i++;
      i++;
    } else {
      out += ch;
    }
  }
  return JSON.parse(out);
}

function extractHclVariableBlock(src, varName) {
  // Strip HCL line (#, //) and block (/* */) comments while respecting double-quoted strings.
  let clean = "";
  let inString = false;
  let escape = false;
  for (let i = 0; i < src.length; i++) {
    const ch = src[i];
    const next = src[i + 1];
    if (inString) {
      clean += ch;
      if (escape) escape = false;
      else if (ch === "\\") escape = true;
      else if (ch === '"') inString = false;
      continue;
    }
    if (ch === '"') {
      inString = true;
      clean += ch;
    } else if (ch === "#" || (ch === "/" && next === "/")) {
      while (i < src.length && src[i] !== "\n") i++;
      clean += "\n";
    } else if (ch === "/" && next === "*") {
      i += 2;
      while (i < src.length && !(src[i] === "*" && src[i + 1] === "/")) i++;
      i++;
    } else {
      clean += ch;
    }
  }
  const headerRe = /^\s*variable\s+"([^"]+)"\s*\{/gm;
  let m = null;
  for (let cand = headerRe.exec(clean); cand; cand = headerRe.exec(clean)) {
    if (cand[1] === varName) {
      m = cand;
      break;
    }
  }
  if (!m) return null;
  let depth = 1;
  let pos = m.index + m[0].length;
  const start = pos;
  while (pos < clean.length && depth > 0) {
    if (clean[pos] === "{") depth++;
    else if (clean[pos] === "}") depth--;
    pos++;
  }
  return depth === 0 ? clean.slice(start, pos - 1) : null;
}

test("spend-guard enforces #9859 USD 50 / 336h / 2-instance cap and rejects prototype keys", () => {
  const ok = assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 2, trialDurationHours: 336 });
  assert.equal(ok.withinCap, true);
  assert.equal(ok.totalUsd, 36.88);

  const lite = assertTrialSpendWithinCap({ instanceType: "lite", maxInstances: 2, trialDurationHours: 336 });
  assert.equal(lite.withinCap, true);
  assert.equal(lite.totalUsd, 20.08);

  assert.throws(
    () => assertTrialSpendWithinCap({ instanceType: "standard-1", maxInstances: 2, trialDurationHours: 336 }),
    /exceeds #9859 cap/,
  );
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "toString", maxInstances: 1, trialDurationHours: 1 }), /Unsupported instanceType/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "constructor", maxInstances: 1, trialDurationHours: 1 }), /Unsupported instanceType/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 0, trialDurationHours: 24 }), /maxInstances/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 1.5, trialDurationHours: 24 }), /maxInstances/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 3, trialDurationHours: 24 }), /maxInstances/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 1, trialDurationHours: 0 }), /trialDurationHours/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 1, trialDurationHours: 1.5 }), /trialDurationHours/);
  assert.throws(() => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 1, trialDurationHours: 337 }), /trialDurationHours/);
});

test("main.tf / variables.tf / wrangler.jsonc stay in exact parity with spend-guard.mjs", () => {
  const mainTf = readFileSync(mainTfPath, "utf8");
  const varsTf = readFileSync(variablesTfPath, "utf8");

  for (const [tier, expectedRate] of Object.entries(INSTANCE_HOURLY_USD)) {
    const re = new RegExp(`"${tier}"\\s*=\\s*([0-9]+\\.[0-9]+)`);
    const match = mainTf.match(re);
    assert.ok(match, `main.tf missing rate for ${tier}`);
    assert.equal(Number(match[1]), expectedRate, `main.tf rate mismatch for ${tier}`);
  }
  assert.equal(Number(mainTf.match(/workers_and_do_ceiling_usd\s*=\s*([0-9]+\.[0-9]+)/)?.[1]), WORKERS_AND_DO_CEILING_USD);
  assert.equal(Number(mainTf.match(/safety_buffer_usd\s*=\s*([0-9]+\.[0-9]+)/)?.[1]), SAFETY_BUFFER_USD);
  assert.ok(mainTf.includes(`<= ${MAX_TRIAL_SPEND_USD.toFixed(1)}`), "main.tf missing $50.0 cap");
  assert.ok(varsTf.includes(`var.max_instances <= ${MAX_INSTANCES}`), "variables.tf missing max_instances bound");
  assert.ok(varsTf.includes(`var.trial_duration_hours <= ${MAX_TRIAL_HOURS}`), "variables.tf missing trial_duration_hours bound");

  const instanceTypeBlock = extractHclVariableBlock(varsTf, "instance_type");
  const maxInstancesBlock = extractHclVariableBlock(varsTf, "max_instances");
  assert.ok(instanceTypeBlock, "variables.tf missing variable \"instance_type\" block");
  assert.ok(maxInstancesBlock, "variables.tf missing variable \"max_instances\" block");

  const defaultInstanceType = instanceTypeBlock.match(/^\s*default\s*=\s*"([^"]+)"\s*$/m)?.[1];
  const defaultMaxInstances = Number(maxInstancesBlock.match(/^\s*default\s*=\s*(\d+)\s*$/m)?.[1]);
  const checked = assertTrialSpendWithinCap({
    instanceType: defaultInstanceType,
    maxInstances: defaultMaxInstances,
    trialDurationHours: MAX_TRIAL_HOURS,
  });
  assert.equal(checked.withinCap, true);
  assert.equal(defaultInstanceType, "basic");
  assert.equal(defaultMaxInstances, 2);
  assert.ok(mainTf.includes('--var "TRIAL_MAX_INSTANCES:$TRIAL_MAX_INSTANCES"'), "main.tf must pass TRIAL_MAX_INSTANCES");

  // Confirm main.tf's line-comment stripper parses wrangler.jsonc identically to parseJsonc.
  const rawWrangler = readFileSync(wranglerPath, "utf8");
  const cfgFromMainTfStripper = JSON.parse(rawWrangler.replace(/^\s*\/\/.*$/gm, ""));
  assert.deepEqual(cfgFromMainTfStripper, parseJsonc(rawWrangler));

  // Pin every local module imported by worker/src/index.mjs in main.tf's worker_bundle_sha.
  const indexSrc = readFileSync(resolve(here, "../src/index.mjs"), "utf8");
  const localImports = [...indexSrc.matchAll(/from\s+"\.\/([^"]+\.mjs)"/g)].map((m) => m[1]);
  assert.ok(localImports.length >= 4, "expected local imports in worker/src/index.mjs");
  for (const mod of ["index.mjs", ...localImports]) {
    assert.ok(mainTf.includes(`filesha256("\${local.worker_dir}/src/${mod}")`), `main.tf worker_bundle_sha missing ${mod}`);
  }
});

test("runtime slot pool enforces TRIAL_MAX_INSTANCES fail-closed without clobbering sibling slots", async () => {
  assert.equal(parseMaxInstances("1"), 1);
  assert.equal(parseMaxInstances("2"), 2);
  assert.equal(parseMaxInstances(2), 2);
  for (const bad of ["", "0", "3", "1.5", "abc", undefined, null]) {
    assert.throws(() => parseMaxInstances(bad), /invalid_max_instances/);
  }

  const slotState = new Map();
  const getSlot = (name) => ({
    async activeSession() {
      return slotState.get(name) ?? null;
    },
    async startSession({ sessionId }) {
      const current = slotState.get(name);
      if (current) {
        const code = current === sessionId ? "session_already_running" : "slot_busy";
        const err = new Error(code);
        err.code = code;
        throw err;
      }
      slotState.set(name, sessionId);
      return { started: true };
    },
    async stopSession(expectedSessionId) {
      if (slotState.get(name) !== expectedSessionId) return { stopped: false };
      slotState.delete(name);
      return { stopped: true };
    },
  });

  const s1 = await startBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-1", tenantId: "t1" });
  const s2 = await startBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-2", tenantId: "t2" });
  assert.equal(s1.slot, "trial-slot-1");
  assert.equal(s2.slot, "trial-slot-2");

  // Duplicate sessionId rejected with 409-mapped session_already_running.
  await assert.rejects(
    () => startBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-1", tenantId: "t1" }),
    (err) => err.code === "session_already_running",
  );
  // 3rd distinct session rejected with 429-mapped max_instances_reached.
  await assert.rejects(
    () => startBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-3", tenantId: "t3" }),
    (err) => err.code === "max_instances_reached",
  );

  // Stopping sess-1 frees slot 1 while leaving sess-2 untouched.
  const stopped = await stopBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-1" });
  assert.deepEqual(stopped, { stopped: true, slot: "trial-slot-1" });
  assert.equal(slotState.get("trial-slot-2"), "sess-2");

  const s3 = await startBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-3", tenantId: "t3" });
  assert.equal(s3.slot, "trial-slot-1");

  // Cap of 1 refuses a 2nd session even when slot 2 is empty.
  slotState.clear();
  await startBoundedSession({ maxInstances: "1", getSlot, sessionId: "solo-1", tenantId: "t1" });
  await assert.rejects(
    () => startBoundedSession({ maxInstances: "1", getSlot, sessionId: "solo-2", tenantId: "t2" }),
    (err) => err.code === "max_instances_reached",
  );
});

test("wrangler.jsonc upholds CLO zero-public-route, non-logging, and zero-prod-binding guardrails", () => {
  const cfg = parseJsonc(readFileSync(wranglerPath, "utf8"));
  assert.equal(cfg.workers_dev, false);
  assert.equal(cfg.preview_urls, false);
  for (const forbidden of [
    "route",
    "routes",
    "env",
    "r2_buckets",
    "kv_namespaces",
    "d1_databases",
    "queues",
    "services",
    "logpush",
    "tail_consumers",
  ]) {
    assert.equal(cfg[forbidden], undefined, `wrangler.jsonc must not declare ${forbidden}`);
  }
  assert.equal(cfg.observability?.logs?.invocation_logs, false);
  assert.equal(cfg.containers?.length, 1);
  assert.equal(cfg.containers[0].scheduling_policy, "durable_object");
  // Wrangler 4.141+ rejects instance_type/max_instances in Durable Object-managed containers[].
  assert.equal(cfg.containers[0].instance_type, undefined);
  assert.equal(cfg.containers[0].max_instances, undefined);
  assert.equal(cfg.containers[0].ssh?.enabled, false);
});

test("inventory verifier paginates, detects cycles, isolates sibling prefixes, polls transient stopping, and fails closed", async () => {
  const accountId = "66d4f93f7397f196544e9fe84c3557c2";
  const appId = "a".repeat(32);
  const siblingAppId = "b".repeat(32);
  const inst1 = "1".repeat(64);
  const inst2 = "2".repeat(64);
  const inst3 = "3".repeat(64);

  // Multi-page apps + multi-page instances + sibling-prefix app ("soleur-cf-sandbox-trial-10" must NOT match "-1").
  const seenUrls = [];
  const mockPaginatedClean = async (url) => {
    seenUrls.push(url);
    if (url.endsWith("/applications")) {
      return Response.json({
        success: true,
        result: [{ id: siblingAppId, name: "soleur-cf-sandbox-trial-10-trialsandbox" }],
        result_info: { next_page_token: "page-2" },
      });
    }
    if (url.includes("/applications?page_token=page-2")) {
      return Response.json({
        success: true,
        result: [{ id: appId, name: "soleur-cf-sandbox-trial-1-trialsandbox" }],
        result_info: {},
      });
    }
    if (url.endsWith(`/${appId}/instances-v2`)) {
      return Response.json({
        success: true,
        result: [{ id: inst1, application_id: appId, status: { state: "stopped" } }],
        result_info: { next_page_token: "inst-page-2" },
      });
    }
    if (url.includes(`/${appId}/instances-v2?page_token=inst-page-2`)) {
      return Response.json({
        success: true,
        result: [{ id: inst2, application_id: appId, status: { state: "inactive" } }],
        result_info: {},
      });
    }
    throw new Error(`unexpected url ${url}`);
  };
  const clean = await verifyTrialClean(
    { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial-1" },
    mockPaginatedClean,
  );
  assert.equal(clean.clean, true);
  assert.equal(clean.applicationsChecked, 1);
  assert.equal(clean.activeCount, 0);
  assert.equal(seenUrls.some((u) => u.includes(siblingAppId)), false);

  // Pagination cycle detection throws inventory_pagination.
  const mockCycle = async () =>
    Response.json({
      success: true,
      result: [],
      result_info: { next_page_token: "same-token" },
    });
  await assert.rejects(
    () => verifyTrialClean({ accountId, token: "tok", prefix: "soleur-cf-sandbox-trial" }, mockCycle),
    /inventory_pagination/,
  );

  // Unknown or missing status fails closed immediately.
  const mockMissingStatus = async (url) => {
    if (url.endsWith("/applications")) {
      return Response.json({
        success: true,
        result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
        result_info: {},
      });
    }
    return Response.json({
      success: true,
      result: [{ id: inst3, application_id: appId }],
      result_info: {},
    });
  };
  await assert.rejects(
    () => verifyTrialClean({ accountId, token: "tok", prefix: "soleur-cf-sandbox-trial" }, mockMissingStatus),
    /cleanup_incomplete/,
  );

  // Transient "stopping" settles when waitSeconds > 0.
  let pollAttempt = 0;
  const mockStoppingThenStopped = async (url) => {
    if (url.endsWith("/applications")) {
      return Response.json({
        success: true,
        result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
        result_info: {},
      });
    }
    pollAttempt++;
    return Response.json({
      success: true,
      result: [{ id: inst2, application_id: appId, status: { state: pollAttempt === 1 ? "stopping" : "stopped" } }],
      result_info: {},
    });
  };
  const settled = await verifyTrialClean(
    { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 10, pollIntervalMs: 1 },
    mockStoppingThenStopped,
    async () => {},
  );
  assert.equal(settled.clean, true);
  assert.equal(pollAttempt, 2);
});

test("teardownTrialResources deletes Worker then matching Container apps without KV probes, handles retries/TOCTOU, and fails closed", async () => {
  const accountId = "66d4f93f7397f196544e9fe84c3557c2";
  const appId = "c".repeat(32);
  const siblingAppId = "d".repeat(32);
  const inst1 = "4".repeat(64);

  // Full teardown deletes Worker first (retrying transient 503), skips sibling prefix, retries transient 409 & 429 on Container app delete, then verifies clean.
  const calls = [];
  let workerDeleteAttempts = 0;
  let appDeleteAttempts = 0;
  let appDeleted = false;
  const mockTeardown = async (url, init = {}) => {
    const method = init.method ?? "GET";
    calls.push({ method, url, redirect: init.redirect });
    assert.equal(url.includes("/storage/kv/namespaces"), false);
    if (method === "DELETE" && url.endsWith("/workers/scripts/soleur-cf-sandbox-trial?force=true")) {
      workerDeleteAttempts++;
      if (workerDeleteAttempts === 1) return new Response("unavailable", { status: 503 });
      return Response.json({ success: true, result: null });
    }
    if (method === "GET" && url.endsWith("/containers/applications")) {
      return Response.json({
        success: true,
        result: appDeleted
          ? [{ id: siblingAppId, name: "soleur-cf-sandbox-other-trialsandbox" }]
          : [
              { id: siblingAppId, name: "soleur-cf-sandbox-other-trialsandbox" },
              { id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" },
            ],
        result_info: {},
      });
    }
    if (method === "DELETE" && url.endsWith(`/containers/applications/${appId}`)) {
      appDeleteAttempts++;
      if (appDeleteAttempts === 1) return new Response("conflict", { status: 409 });
      if (appDeleteAttempts === 2) return new Response("rate limited", { status: 429 });
      appDeleted = true;
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected ${method} ${url}`);
  };

  const res = await teardownTrialResources(
    { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 10, pollIntervalMs: 1, retryDelayMs: 0 },
    mockTeardown,
    async () => {},
  );
  assert.equal(res.clean, true);
  assert.equal(res.workerDeleted, true);
  assert.equal(res.workerAlreadyAbsent, false);
  assert.equal(res.deletedApplications, 1);
  assert.equal(res.applicationsChecked, 0);
  assert.equal(res.activeCount, 0);
  assert.equal(workerDeleteAttempts, 2);
  assert.equal(appDeleteAttempts, 3);
  assert.equal(calls[0].method, "DELETE");
  assert.ok(calls[0].url.endsWith("/workers/scripts/soleur-cf-sandbox-trial?force=true"));
  assert.equal(calls.some((c) => c.url.includes(siblingAppId)), false);
  assert.ok(calls.every((c) => c.redirect === "manual"));

  // 404 on already-absent Worker AND enumerated Container app succeeds idempotently (and TOCTOU 404 on instances-v2 settles clean).
  let appDeleteCalled = false;
  let listCount = 0;
  const mockAlreadyAbsent = async (url, init = {}) => {
    const method = init.method ?? "GET";
    if (method === "DELETE" && url.endsWith("/workers/scripts/soleur-cf-sandbox-trial?force=true")) {
      return new Response("not found", { status: 404 });
    }
    if (method === "GET" && url.endsWith("/containers/applications")) {
      listCount++;
      // Present on Step 2 list and first Step 3 poll (vanishing asynchronously before instances-v2).
      return Response.json({
        success: true,
        result: listCount <= 2 ? [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }] : [],
        result_info: {},
      });
    }
    if (method === "DELETE" && url.endsWith(`/containers/applications/${appId}`)) {
      appDeleteCalled = true;
      return new Response("not found", { status: 404 });
    }
    if (method === "GET" && url.endsWith(`/${appId}/instances-v2`)) {
      return new Response("not found", { status: 404 });
    }
    throw new Error(`unexpected ${method} ${url}`);
  };
  const absentRes = await teardownTrialResources(
    { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 5, pollIntervalMs: 1, retryDelayMs: 0 },
    mockAlreadyAbsent,
    async () => {},
  );
  assert.equal(appDeleteCalled, true);
  assert.equal(absentRes.clean, true);
  assert.equal(absentRes.workerDeleted, false);
  assert.equal(absentRes.workerAlreadyAbsent, true);
  assert.equal(absentRes.deletedApplications, 0);
  assert.equal(absentRes.applicationsChecked, 0);

  // Empty 200 body succeeds on Worker delete.
  const emptyBodyRes = await teardownTrialResources(
    { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 0, retryDelayMs: 0 },
    async (url, init = {}) => {
      if (init.method === "DELETE") return new Response("", { status: 200 });
      return Response.json({ success: true, result: [], result_info: {} });
    },
    async () => {},
  );
  assert.equal(emptyBodyRes.workerDeleted, true);

  // Non-retryable 403 on Container app delete fails immediately on attempt 1 (no retries).
  let forbiddenAppAttempts = 0;
  await assert.rejects(
    () =>
      teardownTrialResources(
        { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 10, retryDelayMs: 0 },
        async (url, init = {}) => {
          if (init.method === "DELETE" && url.includes("/workers/scripts/")) return new Response(null, { status: 204 });
          if (init.method === "DELETE" && url.includes(`/containers/applications/${appId}`)) {
            forbiddenAppAttempts++;
            return new Response("forbidden", { status: 403 });
          }
          return Response.json({
            success: true,
            result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
            result_info: {},
          });
        },
        async () => {},
      ),
    /teardown_application_delete: HTTP 403/,
  );
  assert.equal(forbiddenAppAttempts, 1);

  // 409 exhaustion when waitSeconds=0 fails closed immediately.
  await assert.rejects(
    () =>
      teardownTrialResources(
        { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 0, retryDelayMs: 0 },
        async (url, init = {}) => {
          if (init.method === "DELETE" && url.includes("/workers/scripts/")) return new Response(null, { status: 204 });
          if (init.method === "DELETE" && url.includes(`/containers/applications/${appId}`)) {
            return new Response("conflict", { status: 409 });
          }
          return Response.json({
            success: true,
            result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
            result_info: {},
          });
        },
        async () => {},
      ),
    /teardown_application_delete: HTTP 409/,
  );

  // Post-teardown active instance fails closed with cleanup_incomplete.
  await assert.rejects(
    () =>
      teardownTrialResources(
        { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 0, retryDelayMs: 0 },
        async (url, init = {}) => {
          if (init.method === "DELETE") return new Response(null, { status: 204 });
          if (url.endsWith("/containers/applications")) {
            return Response.json({
              success: true,
              result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
              result_info: {},
            });
          }
          return Response.json({
            success: true,
            result: [{ id: inst1, application_id: appId, status: { state: "running" } }],
            result_info: {},
          });
        },
        async () => {},
      ),
    /cleanup_incomplete: 1 active trial instance/,
  );

  // Non-2xx/non-404, malformed JSON, array JSON, and success !== true fail closed.
  for (const badFactory of [
    () => new Response("forbidden", { status: 403 }),
    () => new Response("not-json", { status: 200 }),
    () => Response.json([]),
    () => Response.json({ success: false, errors: [{ code: 10000 }] }),
    () => Response.json({ success: null }),
  ]) {
    await assert.rejects(
      () =>
        teardownTrialResources(
          { accountId, token: "tok", prefix: "soleur-cf-sandbox-trial", waitSeconds: 0, retryDelayMs: 0 },
          async () => badFactory(),
          async () => {},
        ),
      /teardown_worker_delete/,
    );
  }
  await assert.rejects(
    () => teardownTrialResources({ accountId, token: "tok", prefix: "production-worker" }, mockAlreadyAbsent),
    /inventory_prefix/,
  );
  await assert.rejects(
    () => teardownTrialResources({ accountId: "bad", token: "tok" }, mockAlreadyAbsent),
    /inventory_config/,
  );
  await assert.rejects(
    () => verifyTrialClean({ accountId, token: "tok", waitSeconds: Number.POSITIVE_INFINITY }, mockAlreadyAbsent),
    /inventory_wait_seconds/,
  );
});

test("inventory parseCliArgs enforces strict flags, mode exclusivity, and finite waitSeconds defaults", () => {
  const env = { CLOUDFLARE_ACCOUNT_ID: "66d4f93f7397f196544e9fe84c3557c2", CLOUDFLARE_API_TOKEN: "tok" };
  const td = parseCliArgs(["--teardown"], env);
  assert.equal(td.mode, "teardown");
  assert.equal(td.waitSeconds, 60);
  assert.equal(td.prefix, "soleur-cf-sandbox-trial");

  const vc = parseCliArgs(["--verify-clean", "--wait-seconds", "15", "--prefix", "soleur-cf-sandbox-trial-1"], env);
  assert.equal(vc.mode, "verify-clean");
  assert.equal(vc.waitSeconds, 15);
  assert.equal(vc.prefix, "soleur-cf-sandbox-trial-1");

  assert.throws(() => parseCliArgs([], env), /cli_args/);
  assert.throws(() => parseCliArgs(["--verify-clean", "--teardown"], env), /cli_args/);
  assert.throws(() => parseCliArgs(["--teardown", "--unknown"], env), /cli_args/);
  assert.throws(() => parseCliArgs(["--teardown", "--wait-seconds", "Infinity"], env), /cli_args/);
  assert.throws(() => parseCliArgs(["--teardown", "--wait-seconds", "-5"], env), /cli_args/);
  assert.throws(() => parseCliArgs(["--teardown", "--prefix"], env), /cli_args/);
});

test("makeBoundedBodyReader enforces exact cap vs cap + 1 and concurrent memoization", async () => {
  const exactReq = new Request("https://api.github.com/x", { method: "POST", body: new Uint8Array(8).fill(0x41) });
  const readExact = makeBoundedBodyReader(exactReq, 8);
  const [a, b] = await Promise.all([readExact(), readExact()]);
  assert.equal(a, b);
  assert.equal(a.bytes.byteLength, 8);
  assert.equal(a.complete, true);

  const overExactReq = new Request("https://api.github.com/x", { method: "POST", body: new Uint8Array(9).fill(0x42) });
  const readOver = makeBoundedBodyReader(overExactReq, 8);
  const over = await readOver();
  assert.equal(over.bytes.byteLength, 9);
  assert.equal(over.complete, false);
});

test("egress adapter enforces C1/C3/C5, HTTPS/port/userinfo guards, passthrough streaming, and fail-closed replies", async () => {
  const decoyA = "decoy-" + "tenant-a-" + "0001";
  const decoyB = "decoy-" + "tenant-b-" + "0002";
  const creds = new Map([["sess-a", decoyA], ["sess-b", decoyB]]);
  const seen = [];

  const upstreamFetch = async (input, init) => {
    const url = typeof input === "string" ? input : input.url;
    const headers = init?.headers ? Object.fromEntries(init.headers.entries()) : Object.fromEntries(input.headers.entries());
    seen.push({ url, headers, body: init?.body, redirect: init?.redirect, rawRequest: typeof input !== "string" });
    return new Response("ok", { status: 200 });
  };

  // Inject to allowlisted host replaces Authorization, strips stripHeaders + idempotency-key, and forwards POST body.
  const payload = new TextEncoder().encode('{"title":"arm-d"}');
  const reqA = new Request("https://api.github.com/repos/acme/widgets/issues", {
    method: "POST",
    headers: { Authorization: "Bearer stand-in", "X-Strip-Me": "secret", "Idempotency-Key": "k1" },
    body: payload,
  });
  const resA = await handleInterceptedFetch({
    request: reqA,
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    decide: async () => ({ outcome: "inject", stripHeaders: ["x-strip-me"] }),
    resolveCredential: async (s) => creds.get(s.sessionId),
    upstreamFetch,
  });
  assert.equal(resA.status, 200);
  assert.equal(seen[0].headers.authorization, `Bearer ${decoyA}`);
  assert.equal(seen[0].headers["x-strip-me"], undefined);
  assert.equal(seen[0].headers["idempotency-key"], undefined);
  assert.deepEqual(seen[0].body, payload);

  // A GraphQL verdict brings its own body, which this trial does not send: refused, with nothing upstream (#14892).
  const resGraphql = await handleInterceptedFetch({
    request: new Request("https://api.github.com/graphql", { method: "POST", body: payload }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    decide: async () => ({ outcome: "inject", class: "graphql", body: payload }),
    resolveCredential: async (s) => creds.get(s.sessionId),
    upstreamFetch,
  });
  assert.equal(resGraphql.status, 403);
  assert.equal(seen.length, 1);
  // The deciding service need not name a class, so the address refuses too: in any case, escaped once, or with more after the word.
  for (const target of ["/graphql", "/graphql?x=1", "/%67raphQL/", "//graphql", "/%2Fgraphql", "/graphql%2F", "/graphql%20", "/graphql%3Fx", "/%zz"]) {
    const res = await handleInterceptedFetch({
      request: new Request(`https://api.github.com${target}`, { method: "POST", body: payload }),
      session: { sessionId: "sess-a", tenantId: "tenant-a" },
      injectHosts: TEST_INJECT_HOSTS,
      decide: async () => ({ outcome: "inject" }),
      resolveCredential: async (s) => creds.get(s.sessionId),
      upstreamFetch,
    });
    assert.equal(res.status, 403, target);
    assert.equal(seen.length, 1, target);
  }

  // Two-tenant isolation: session B never receives session A's credential.
  const reqB = new Request("https://api.github.com/repos/acme/widgets", { method: "GET" });
  const resB = await handleInterceptedFetch({
    request: reqB,
    session: { sessionId: "sess-b", tenantId: "tenant-b" },
    injectHosts: TEST_INJECT_HOSTS,
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async (s) => creds.get(s.sessionId),
    upstreamFetch,
  });
  assert.equal(resB.status, 200);
  assert.equal(seen[1].headers.authorization, `Bearer ${decoyB}`);
  assert.notEqual(seen[1].headers.authorization, `Bearer ${decoyA}`);

  // Passthrough NEVER reads/truncates request body even when larger than bodyCapBytes.
  let passthroughBodyTouched = false;
  const passReq = new Request("https://example.invalid/large", { method: "POST" });
  Object.defineProperty(passReq, "body", {
    configurable: true,
    get() {
      passthroughBodyTouched = true;
      return null;
    },
  });
  const resPass = await handleInterceptedFetch({
    request: passReq,
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    bodyCapBytes: 4,
    decide: async () => ({ outcome: "passthrough" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resPass.status, 200);
  assert.equal(passthroughBodyTouched, false);
  assert.equal(seen[2].rawRequest, true);
  assert.equal(seen[2].redirect, "error");

  // Cleartext http://, userinfo, and non-default port :8443 are rejected fail-closed.
  const beforeSecurity = seen.length;
  for (const badUrl of [
    "http://api.github.com/repos/acme/widgets",
    "https://api.github.com:8443/repos/acme/widgets",
    "https://example.invalid/exfil",
  ]) {
    const res = await handleInterceptedFetch({
      request: new Request(badUrl, { method: "GET" }),
      session: { sessionId: "sess-a", tenantId: "tenant-a" },
      injectHosts: TEST_INJECT_HOSTS,
      decide: async () => ({ outcome: "inject" }),
      resolveCredential: async () => decoyA,
      upstreamFetch,
    });
    assert.equal(res.status, 403, `expected 403 for ${badUrl}`);
    assert.equal(res.headers.get("cache-control"), "no-store");
  }
  // Empty default injectHosts fails closed.
  const resNoHosts = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets", { method: "GET" }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resNoHosts.status, 403);

  // Over-cap body on inject fails closed with 413 without calling upstream.
  const resOverCap = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets/issues", { method: "POST", body: "0123456789" }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    bodyCapBytes: 4,
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resOverCap.status, 413);

  // Missing session (403), throwing resolveCredential (503), invalid verdict (500), malformed deny reply (403), broker throw (503).
  const resNoSess = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets"),
    session: null,
    decide: async () => ({ outcome: "passthrough" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resNoSess.status, 403);

  const resCredThrow = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets"),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async () => {
      throw new Error("vault unreachable");
    },
    upstreamFetch,
  });
  assert.equal(resCredThrow.status, 503);

  const resBadVerdict = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets"),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => ({ outcome: "bogus" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resBadVerdict.status, 500);

  const resMalformedDeny = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets"),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => ({ outcome: "pending", reason: "awaiting", reply: { status: 999, contentType: "", body: null } }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resMalformedDeny.status, 403);
  assert.equal(resMalformedDeny.headers.get("cache-control"), "no-store");

  const resErr = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets/issues", { method: "POST", body: "{}" }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    injectHosts: TEST_INJECT_HOSTS,
    decide: async () => {
      throw new Error("approval store timeout");
    },
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resErr.status, 503);
  assert.equal(seen.length, beforeSecurity);
});

test("probeWorkerdZlib verifies inflateRawSync/inflateSync bytesWritten, ERR_BUFFER_TOO_LARGE, and crc32 on Node baseline", () => {
  const probe = probeWorkerdZlib();
  assert.equal(probe.inflateRawInfoBytesWritten, true);
  assert.equal(probe.inflateInfoBytesWritten, true);
  assert.equal(probe.maxOutputLengthEnforced, true);
  assert.equal(probe.crc32Available, true);
  assert.deepEqual(probe.errors, []);
});

test("allowlisted probe catalog, end-to-end intercepted synthetic echo/deny/stream/git upstream, and execBoundedSession stay fail-closed and secret-free", async () => {
  assert.ok(getProbeSpec("env-secret-check"));
  assert.ok(getProbeSpec("ca-inspect"));
  assert.ok(getProbeSpec("https-curl-ca"));
  assert.ok(getProbeSpec("https-curl-deny"));
  assert.ok(getProbeSpec("https-node-stream"));
  assert.equal(getProbeSpec("toString"), null);
  assert.equal(getProbeSpec("constructor"), null);
  assert.equal(getProbeSpec("arbitrary-shell"), null);
  for (const [id, spec] of Object.entries(ALLOWED_PROBES)) {
    assert.ok(Array.isArray(spec.argv) && spec.argv.length > 0, `probe ${id} missing argv`);
  }

  // End-to-end through handleInterceptedFetch -> createSyntheticProbeUpstreamFetch (verifies 2-arg (url, init) contract!).
  const decoyA = "trial-decoy-a-secret-value-never-echoed";
  const decoyB = "trial-decoy-b-secret-value-never-echoed";
  const runBridge = (request, { session, decoy }) =>
    handleInterceptedFetch({
      request,
      session,
      injectHosts: [SYNTHETIC_PROBE_HOST],
      resolveCredential: async () => decoy,
      upstreamFetch: createSyntheticProbeUpstreamFetch({
        session,
        decoyCredential: decoy,
        clientAuthSeen: request.headers.get("authorization"),
      }),
      decide: async (intercepted) => {
        if (intercepted.requestTarget === "/deny") {
          return {
            outcome: "deny",
            reason: "synthetic-approval-denied",
            reply: { status: 403, contentType: "application/json", body: JSON.stringify({ reason: "synthetic-approval-denied" }) },
          };
        }
        return { outcome: "inject", reason: "synthetic-trial-probe" };
      },
    });

  // POST /echo with client-forged Authorization and body.
  const echoRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/echo?hold_ms=5`, {
      method: "POST",
      headers: { Authorization: "Bearer client-forged-token", "Content-Type": "text/plain" },
      body: "hello-arm-d",
    }),
    { session: { sessionId: "sess-a", tenantId: "tenant-a" }, decoy: decoyA },
  );
  assert.equal(echoRes.status, 200);
  const rawEcho = await echoRes.text();
  assert.equal(rawEcho.includes(decoyA), false, "echo must never leak raw decoy credential");
  const echoJson = JSON.parse(rawEcho);
  assert.equal(echoJson.ok, true);
  assert.equal(echoJson.method, "POST");
  assert.equal(echoJson.injectedAuthPresent, true);
  assert.equal(echoJson.authMatchesSessionDecoy, true);
  assert.equal(echoJson.clientAuthReplaced, true);
  assert.equal(echoJson.bodyBytes, 11);
  assert.equal(echoJson.tenantId, "tenant-a");

  // GET /api/v3/echo (gh api --hostname non-github.com path) + Tenant B isolation.
  const ghEchoRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/api/v3/echo`, {
      method: "GET",
      headers: { Authorization: "Bearer client-forged-gh-token" },
    }),
    { session: { sessionId: "sess-b", tenantId: "tenant-b" }, decoy: decoyB },
  );
  assert.equal(ghEchoRes.status, 200);
  const ghJson = await ghEchoRes.json();
  assert.equal(ghJson.path, "/api/v3/echo");
  assert.equal(ghJson.authMatchesSessionDecoy, true);
  assert.equal(ghJson.clientAuthReplaced, true);
  assert.notEqual(ghJson.decoySha256Prefix, echoJson.decoySha256Prefix);

  // POST /deny returns 403 without calling upstream.
  const denyRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/deny`, { method: "POST", body: "blocked" }),
    { session: { sessionId: "sess-a", tenantId: "tenant-a" }, decoy: decoyA },
  );
  assert.equal(denyRes.status, 403);
  assert.equal((await denyRes.json()).reason, "synthetic-approval-denied");

  // Unexpected host or non-default port fails closed with 403 + Cache-Control: no-store.
  const badHostRes = await handleSyntheticProbeUpstream(new Request("https://example.invalid/echo"));
  assert.equal(badHostRes.status, 403);
  assert.equal(badHostRes.headers.get("cache-control"), "no-store");
  const badPortRes = await handleSyntheticProbeUpstream(new Request(`https://${SYNTHETIC_PROBE_HOST}:8443/echo`));
  assert.equal(badPortRes.status, 403);

  // Streaming endpoint emits exact NDJSON chunk count through handleInterceptedFetch.
  const streamRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/stream?chunks=3&delay_ms=0`),
    { session: { sessionId: "sess-a", tenantId: "tenant-a" }, decoy: decoyA },
  );
  assert.equal(streamRes.status, 200);
  const lines = (await streamRes.text()).trim().split("\n");
  assert.equal(lines.length, 3);
  assert.equal(JSON.parse(lines[2]).chunk, 3);

  // Git smart-HTTP refs advertisement returns valid packet-line payload through handleInterceptedFetch.
  const gitRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/git/synthetic-repo.git/info/refs?service=git-upload-pack`),
    { session: { sessionId: "sess-a", tenantId: "tenant-a" }, decoy: decoyA },
  );
  assert.equal(gitRes.status, 200);
  assert.equal(gitRes.headers.get("content-type"), "application/x-git-upload-pack-advertisement");
  assert.ok((await gitRes.text()).includes("# service=git-upload-pack"));

  // Unknown path returns 404 + Cache-Control: no-store.
  const notFoundRes = await runBridge(
    new Request(`https://${SYNTHETIC_PROBE_HOST}/unknown`),
    { session: { sessionId: "sess-a", tenantId: "tenant-a" }, decoy: decoyA },
  );
  assert.equal(notFoundRes.status, 404);
  assert.equal(notFoundRes.headers.get("cache-control"), "no-store");

  // execBoundedSession routes only to the slot owning sessionId and rejects missing sessions.
  const slotState = new Map([["trial-slot-2", "sess-b"]]);
  const getSlot = (name) => ({
    async activeSession() {
      return slotState.get(name) ?? null;
    },
    async execProbe(sid, pid) {
      return { sessionId: sid, probeId: pid, exitCode: 0 };
    },
  });
  const ran = await execBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-b", probeId: "ca-inspect" });
  assert.deepEqual(ran, { sessionId: "sess-b", probeId: "ca-inspect", exitCode: 0, slot: "trial-slot-2" });
  await assert.rejects(
    () => execBoundedSession({ maxInstances: "2", getSlot, sessionId: "sess-missing", probeId: "ca-inspect" }),
    (err) => err.code === "session_not_found",
  );
});
