import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { handleInterceptedFetch, probeWorkerdZlib } from "../src/egress-adapter.mjs";
import { verifyTrialClean } from "../src/inventory.mjs";
import { assertTrialSpendWithinCap } from "../src/spend-guard.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const wranglerPath = resolve(here, "../wrangler.jsonc");

function parseJsonc(raw) {
  const stripped = raw.replace(/^\s*\/\/.*$/gm, "");
  return JSON.parse(stripped);
}

test("spend-guard enforces #9859 USD 50 / 336h / 2-instance cap", () => {
  const ok = assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 2, trialDurationHours: 336 });
  assert.equal(ok.withinCap, true);
  assert.ok(ok.totalUsd <= 50.0);

  assert.throws(
    () => assertTrialSpendWithinCap({ instanceType: "standard-1", maxInstances: 2, trialDurationHours: 336 }),
    /exceeds #9859 cap/,
  );
  assert.throws(
    () => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 3, trialDurationHours: 24 }),
    /maxInstances/,
  );
  assert.throws(
    () => assertTrialSpendWithinCap({ instanceType: "basic", maxInstances: 1, trialDurationHours: 337 }),
    /trialDurationHours/,
  );
});

test("wrangler.jsonc upholds CLO zero-public-route and non-logging guardrails", () => {
  const cfg = parseJsonc(readFileSync(wranglerPath, "utf8"));
  assert.equal(cfg.workers_dev, false);
  assert.equal(cfg.preview_urls, false);
  assert.equal(cfg.routes, undefined);
  assert.equal(cfg.r2_buckets, undefined);
  assert.equal(cfg.logpush, undefined);
  assert.equal(cfg.observability?.logs?.invocation_logs, false);
  assert.equal(cfg.containers?.length, 1);
  assert.ok(cfg.containers[0].max_instances <= 2);
  assert.equal(cfg.containers[0].ssh?.enabled, false);
});

test("inventory verifier paginates, fails closed on unknown state, and confirms zero orphans", async () => {
  const accountId = "66d4f93f7397f196544e9fe84c3557c2";
  const appId = "a".repeat(32);
  const inst1 = "1".repeat(64);
  const inst2 = "2".repeat(64);

  const mockClean = async (url) => {
    if (url.endsWith("/applications")) {
      return Response.json({
        success: true,
        result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
        result_info: {},
      });
    }
    return Response.json({
      success: true,
      result: [{ id: inst1, application_id: appId, status: { state: "stopped" } }],
      result_info: {},
    });
  };
  const clean = await verifyTrialClean({ accountId, token: "tok", prefix: "soleur-cf-sandbox-trial" }, mockClean);
  assert.equal(clean.clean, true);
  assert.equal(clean.activeCount, 0);

  const mockUnknownState = async (url) => {
    if (url.endsWith("/applications")) {
      return Response.json({
        success: true,
        result: [{ id: appId, name: "soleur-cf-sandbox-trial-trialsandbox" }],
        result_info: {},
      });
    }
    return Response.json({
      success: true,
      result: [{ id: inst2, application_id: appId, status: { state: "starting" } }],
      result_info: {},
    });
  };
  await assert.rejects(
    () => verifyTrialClean({ accountId, token: "tok", prefix: "soleur-cf-sandbox-trial" }, mockUnknownState),
    /cleanup_incomplete/,
  );
});

test("egress adapter enforces C1/C3/C5: inject-only Authorization, stripHeaders, two-tenant isolation, fail-closed", async () => {
  const decoyA = "decoy-" + "tenant-a-" + "0001";
  const decoyB = "decoy-" + "tenant-b-" + "0002";
  const creds = new Map([["sess-a", decoyA], ["sess-b", decoyB]]);
  const seen = [];

  const upstreamFetch = async (url, init) => {
    seen.push({ url, headers: Object.fromEntries(init.headers.entries()), body: init.body });
    return new Response("ok", { status: 200 });
  };

  // Inject to allowlisted host replaces Authorization and strips stripHeaders.
  const reqA = new Request("https://api.github.com/repos/acme/widgets", {
    method: "GET",
    headers: { Authorization: "Bearer stand-in", "X-Strip-Me": "secret" },
  });
  const resA = await handleInterceptedFetch({
    request: reqA,
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => ({ outcome: "inject", stripHeaders: ["x-strip-me"] }),
    resolveCredential: async (s) => creds.get(s.sessionId),
    upstreamFetch,
  });
  assert.equal(resA.status, 200);
  assert.equal(seen[0].headers.authorization, `Bearer ${decoyA}`);
  assert.equal(seen[0].headers["x-strip-me"], undefined);

  // Two-tenant isolation: session B never receives session A's credential.
  const reqB = new Request("https://api.github.com/repos/acme/widgets", { method: "GET" });
  const resB = await handleInterceptedFetch({
    request: reqB,
    session: { sessionId: "sess-b", tenantId: "tenant-b" },
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async (s) => creds.get(s.sessionId),
    upstreamFetch,
  });
  assert.equal(resB.status, 200);
  assert.equal(seen[1].headers.authorization, `Bearer ${decoyB}`);
  assert.notEqual(seen[1].headers.authorization, `Bearer ${decoyA}`);

  // Non-inject host refuses inject verdict fail-closed.
  const resBadHost = await handleInterceptedFetch({
    request: new Request("https://example.invalid/exfil", { method: "POST", body: "x" }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => ({ outcome: "inject" }),
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resBadHost.status, 403);

  // Broker failure fails closed (503) without calling upstream.
  const before = seen.length;
  const resErr = await handleInterceptedFetch({
    request: new Request("https://api.github.com/repos/acme/widgets/issues", { method: "POST", body: "{}" }),
    session: { sessionId: "sess-a", tenantId: "tenant-a" },
    decide: async () => {
      throw new Error("approval store timeout");
    },
    resolveCredential: async () => decoyA,
    upstreamFetch,
  });
  assert.equal(resErr.status, 503);
  assert.equal(seen.length, before);
});

test("probeWorkerdZlib verifies gzip/inflate bytesWritten and crc32 on Node baseline", () => {
  const probe = probeWorkerdZlib();
  assert.equal(probe.gzipInfoBytesWritten, true);
  assert.equal(probe.inflateInfoBytesWritten, true);
  assert.equal(probe.crc32Available, true);
  assert.deepEqual(probe.errors, []);
});
