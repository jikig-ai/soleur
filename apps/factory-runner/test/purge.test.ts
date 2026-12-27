import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { RUNNER_WIRE_TABLE, parsePurgeReply } from "../../factory-orchestrator/contract/runner-wire.ts";
import { ERASED_TENANT_RETENTION_MS } from "../src/store.ts";
import type { StageEngine, StageEngineInput, StageEngineResult } from "../src/engine/stage-engine.ts";
import { workspaceDirFor, workspaceNameFor } from "../src/stage-runner.ts";
import {
  BlockingStageEngine,
  TENANT,
  TENANT_B,
  envelope,
  flush,
  isUnsigned,
  startTestRunner,
  verifySigned,
  waitFor,
  type TestRunner,
} from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

async function boot(options: Parameters<typeof startTestRunner>[0] = {}): Promise<TestRunner> {
  active = await startTestRunner(options);
  return active;
}

function blocking(t: TestRunner): BlockingStageEngine {
  if (!(t.engine instanceof BlockingStageEngine)) throw new Error("expected BlockingStageEngine");
  return t.engine;
}

describe("purge (FR-12, D10, F19)", () => {
  test("a tenant with no ops gets a signed 200 and an erased_tenants row; parsePurgeReply accepts it", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(r.answer.status).toBe(200);
    expect(await verifySigned(r, t.clock.now())).toBe(true);
    expect(r.answer.json).toEqual({ status: 200, opKey: `purge:${hash}`, tenantIdHash: hash, erasedOps: 0, workspacesDeleted: 0 });
    expect(parsePurgeReply(r.answer.json, { tenantIdHash: hash }).ok).toBe(true);
    expect(t.runner.store!.erasedTenantExpiry(hash)).toBe(t.clock.now() + ERASED_TENANT_RETENTION_MS);
  });

  test("purge derives the canonical opKey from the body when the binding headers are absent", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash }, omitBindingHeaders: true });
    expect(r.answer.status).toBe(200);
    expect(await verifySigned(r, t.clock.now())).toBe(true);
  });

  test("a purge whose signed opKey is not purge:<body hash> is unsigned 400 invalid_envelope and writes nothing", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    const other = await tenantIdHash(TENANT_B);
    const before = t.runner.store!.counts();
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash }, opKey: `purge:${other}` });
    expect(r.answer.status).toBe(400);
    expect(isUnsigned(r.answer)).toBe(true);
    expect(t.runner.store!.counts()).toEqual(before);
  });

  test("purge is exempt from nonce_store_fresh (D6)", async () => {
    const t = await boot({ fresh: true });
    const hash = await tenantIdHash(TENANT);
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(r.answer.status).toBe(200);
    const d = await t.post({ route: "dispatch", body: envelope() });
    expect(d.answer.json["code"]).toBe("nonce_store_fresh");
  });

  test("F19: a retry keeps the first expiry; only an expired, unswept row is renewed", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    await t.post({ route: "purge", body: { tenantIdHash: hash } });
    const first = t.runner.store!.erasedTenantExpiry(hash);
    t.clock.advance(60_000);
    await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(t.runner.store!.erasedTenantExpiry(hash)).toBe(first);
    t.clock.advance(ERASED_TENANT_RETENTION_MS);
    const renewed = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(renewed.answer.status).toBe(200);
    expect(t.runner.store!.erasedTenantExpiry(hash)).toBe(t.clock.now() + ERASED_TENANT_RETENTION_MS);
  });

  test("a stage purged mid-run leaves zero rows, zero workspace directories and zero callbacks for that hash", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    await t.post({ route: "dispatch", body: envelope() });
    await t.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement", tenantId: TENANT_B }) });
    await waitFor(() => blocking(t).isRunning("run-a:implement") && blocking(t).isRunning("run-b:implement"), "both running");
    const dirA = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(existsSync(dirA)).toBe(true);
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(r.answer.status).toBe(200);
    expect(r.answer.json).toMatchObject({ erasedOps: 1, workspacesDeleted: 1 });
    expect(blocking(t).aborted).toEqual(["run-a:implement"]);
    expect(existsSync(dirA)).toBe(false);
    expect(t.runner.store!.runningForTenant(hash)).toEqual([]);
    expect(t.runner.store!.counts().ops).toBe(1);
    await flush(10);
    expect(t.transport.sent.filter((s) => s.body["tenantIdHash"] === hash)).toEqual([]);
    // The other tenant is untouched.
    expect(blocking(t).isRunning("run-b:implement")).toBe(true);
    expect(readdirSync(t.dirs.workspaceRoot)).toEqual([workspaceNameFor({ opKey: "run-b:implement", executionEpoch: 1, stageAttempt: 1 })]);
    // Dispatch and reconcile for the erased tenant now answer 410.
    const d = await t.post({ route: "dispatch", body: envelope({ stageAttempt: 2 }) });
    expect(d.answer.status).toBe(410);
  });

  test("DI-2: an engine that outlives the settle bound and rewrites its workspace loses it in its own finally", async () => {
    // Ignores its abort signal until released, then writes a loose object like git-objects.ts.
    const stubborn = new (class implements StageEngine {
      readonly name = "stubborn";
      input: StageEngineInput | null = null;
      release: (() => void) | null = null;
      run(input: StageEngineInput): Promise<StageEngineResult> {
        this.input = input;
        return new Promise<StageEngineResult>((resolve) => {
          this.release = () => {
            mkdirSync(join(input.workspaceDir, "objects", "ab"), { recursive: true });
            writeFileSync(join(input.workspaceDir, "objects", "ab", "cd"), "x");
            resolve({ headSha: "a".repeat(40) });
          };
        });
      }
    })();
    const t = await boot({ engine: stubborn, extra: { purgeSettleMs: 1 } });
    const hash = await tenantIdHash(TENANT);
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => stubborn.input !== null, "running");
    const dir = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(existsSync(dir)).toBe(true);
    const purge = t.post({ route: "purge", body: { tenantIdHash: hash } });
    // The abort and the settle timer are armed in the same tick.
    await waitFor(() => stubborn.input!.signal.aborted, "purge aborted the stage");
    t.clock.advance(1);
    const r = await purge;
    expect(r.answer.json).toMatchObject({ erasedOps: 1, workspacesDeleted: 1 });
    expect(existsSync(dir)).toBe(false);
    stubborn.release!();
    await waitFor(() => !existsSync(dir) && t.runner.stageRunner.size === 0, "late engine's workspace removed by its finally");
  });

  test("purge aborts a pending callback delivery of the hash (no send after purge)", async () => {
    const t = await boot();
    t.transport.answers(503, 503, 503);
    const hash = await tenantIdHash(TENANT);
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    blocking(t).release("run-a:implement");
    await waitFor(() => t.transport.sent.length >= 1, "first send");
    const r = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(r.answer.json["erasedOps"]).toBe(1);
    const sentAtPurge = t.transport.sent.length;
    await flush(20);
    expect(t.transport.sent.length).toBe(sentAtPurge);
    expect(t.runner.callbackDeliveries.size).toBe(0);
  });

  test("FR-5: purge 200 is signed; 400/401 refusals are unsigned", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    const ok = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    const replay = await t.post({ route: "purge", body: { tenantIdHash: hash }, nonce: ok.nonce });
    const bad = await t.post({ route: "purge", body: { tenantIdHash: "XYZ" }, opKey: "purge:XYZ" });
    expect(replay.answer.json).toEqual({ code: "nonce_replay" });
    expect(bad.answer.json).toEqual({ code: "invalid_envelope" });
    const signedness = new Map<string, boolean>([
      ["200:null", await verifySigned(ok, t.clock.now())],
      ["401:nonce_replay", await verifySigned(replay, t.clock.now())],
      ["400:invalid_envelope", await verifySigned(bad, t.clock.now())],
    ]);
    for (const row of RUNNER_WIRE_TABLE.purge) {
      const key = `${row.status}:${row.code}`;
      if (signedness.has(key)) expect(`${key}=${String(signedness.get(key))}`).toBe(`${key}=${String(row.signed)}`);
    }
    expect(isUnsigned(replay.answer) && isUnsigned(bad.answer)).toBe(true);
  });
});
