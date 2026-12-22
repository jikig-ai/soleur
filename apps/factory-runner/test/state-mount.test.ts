import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, readdirSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { checkStateMount, sentinelPath, storePath } from "../src/state-mount.ts";
import { BlockingStageEngine, TENANT, envelope, isUnsigned, makeDirs, rawRequest, startTestRunner, waitFor, type TestRunner } from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

describe("D8 mount sentinel (FR-11)", () => {
  test("checkStateMount: a regular sentinel file is mounted; absent, a directory or a symlink is not", () => {
    const dirs = makeDirs({ sentinel: false });
    expect(checkStateMount(dirs.stateDir)).toBe("unmounted");
    mkdirSync(sentinelPath(dirs.stateDir));
    expect(checkStateMount(dirs.stateDir)).toBe("unmounted");
    rmSync(sentinelPath(dirs.stateDir), { recursive: true });
    writeFileSync(join(dirs.root, "elsewhere"), "x");
    symlinkSync(join(dirs.root, "elsewhere"), sentinelPath(dirs.stateDir));
    expect(checkStateMount(dirs.stateDir)).toBe("unmounted");
    rmSync(sentinelPath(dirs.stateDir));
    writeFileSync(sentinelPath(dirs.stateDir), "");
    expect(checkStateMount(dirs.stateDir)).toBe("mounted");
    dirs.cleanup();
  });

  test("DI-8: only ENOENT/ENOTDIR mean unmounted; any other lstat error is check_failed with its code", () => {
    const dirs = makeDirs({ sentinel: false });
    const file = join(dirs.root, "plain-file");
    writeFileSync(file, "x");
    const codes: string[] = [];
    expect(checkStateMount(file, (c) => codes.push(c))).toBe("unmounted"); // ENOTDIR
    const loop = join(dirs.root, "loop");
    symlinkSync(loop, loop);
    expect(checkStateMount(loop, (c) => codes.push(c))).toBe("check_failed"); // ELOOP
    expect(codes).toEqual(["ELOOP"]);
    dirs.cleanup();
  });

  test("DI-8: a transient sentinel error refuses that request but keeps the handle and running stages", async () => {
    active = await startTestRunner();
    const t = active;
    await t.post({ route: "dispatch", body: envelope() });
    const engine = t.engine as BlockingStageEngine;
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    const before = t.runner.store;
    const moved = `${t.dirs.stateDir}.moved`;
    renameSync(t.dirs.stateDir, moved);
    symlinkSync(t.dirs.stateDir, t.dirs.stateDir); // lstat(<stateDir>/.luks-mapper) is ELOOP
    const down = await t.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement" }) });
    rmSync(t.dirs.stateDir);
    renameSync(moved, t.dirs.stateDir);
    expect(down.answer.status).toBe(503);
    expect(down.answer.json).toEqual({ code: "state_store_unavailable" });
    expect(t.runner.store).toBe(before);
    expect(engine.isRunning("run-a:implement")).toBe(true);
    expect(t.logs.entries().filter((e) => e["reason"] === "state_mount_check_failed_eloop")).toHaveLength(1);
    expect(t.logs.entries().filter((e) => e["reason"] === "state_mount_lost")).toHaveLength(0);
    engine.release("run-a:implement");
    await waitFor(() => t.runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })?.state === "completed", "stage completed on the kept handle");
  });

  test("TS-10/DI-9: a persistent check_failed shows on /health as check_failed with its reason, keeps refusing, and logs sampled lines", async () => {
    active = await startTestRunner();
    const t = active;
    await t.post({ route: "dispatch", body: envelope() });
    const before = t.runner.store;
    const checkLines = (): string[] =>
      t.logs
        .entries()
        .map((e) => String(e["reason"] ?? ""))
        .filter((r) => r.startsWith("state_mount_check_failed_"));
    const moved = `${t.dirs.stateDir}.moved`;
    renameSync(t.dirs.stateDir, moved);
    symlinkSync(t.dirs.stateDir, t.dirs.stateDir); // ELOOP
    try {
      for (let i = 0; i < 25; i++) {
        const health = await rawRequest(t.port, { method: "GET", path: "/health" });
        expect(health.status).toBe(503);
        expect(health.json).toMatchObject({ status: "fail", store: "check_failed", store_reason: "state_mount_check_failed_eloop" });
      }
      const down = await t.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement" }) });
      expect(down.answer.status).toBe(503);
      expect(t.runner.store).toBe(before);
      // Run of 26 same-reason failures: the 1st and the 20th are logged.
      expect(checkLines()).toEqual(["state_mount_check_failed_eloop", "state_mount_check_failed_eloop"]);
    } finally {
      rmSync(t.dirs.stateDir);
      renameSync(moved, t.dirs.stateDir);
    }
    // TS-12/TD-17: under uid 0, CAP_DAC_OVERRIDE lets lstat pass a mode-000 directory, so the EACCES legs
    // below cannot provoke the error; they run only as a non-root user (CI runners are not root).
    if (process.getuid?.() === 0) return;
    // A reason change starts a new run and logs at once.
    chmodSync(t.dirs.stateDir, 0o000); // lstat of the sentinel is EACCES
    try {
      const health = await rawRequest(t.port, { method: "GET", path: "/health" });
      expect(health.json).toMatchObject({ store: "check_failed", store_reason: "state_mount_check_failed_eacces" });
    } finally {
      chmodSync(t.dirs.stateDir, 0o700);
    }
    expect(checkLines().at(-1)).toBe("state_mount_check_failed_eacces");
    expect(checkLines()).toHaveLength(3);
    // Recovery clears the label and the run: the next failure logs again.
    const up = await rawRequest(t.port, { method: "GET", path: "/health" });
    expect(up.json["store"]).toBe("mounted");
    expect(Object.keys(up.json)).not.toContain("store_reason");
    chmodSync(t.dirs.stateDir, 0o000);
    try {
      await rawRequest(t.port, { method: "GET", path: "/health" });
    } finally {
      chmodSync(t.dirs.stateDir, 0o700);
    }
    expect(checkLines()).toHaveLength(4);
  });

  test("no database is created when the sentinel is absent; every endpoint answers unsigned 503 state_store_unavailable and /health fails", async () => {
    const dirs = makeDirs({ sentinel: false });
    active = await startTestRunner({ dirs });
    const t = active;
    expect(existsSync(storePath(dirs.stateDir))).toBe(false);
    const hash = await tenantIdHash(TENANT);
    const answers = [
      await t.post({ route: "dispatch", body: envelope() }),
      await t.post({ route: "reconcile", body: { runId: "run-a", tenantIdHash: hash, stage: "implement", stageAttempt: 1, executionEpoch: 1, opKey: "run-a:implement" } }),
      await t.post({ route: "purge", body: { tenantIdHash: hash } }),
    ];
    for (const a of answers) {
      expect(a.answer.status).toBe(503);
      expect(a.answer.json).toEqual({ code: "state_store_unavailable" });
      expect(isUnsigned(a.answer)).toBe(true);
    }
    const health = await rawRequest(t.port, { method: "GET", path: "/health" });
    expect(health.status).toBe(503);
    expect(health.json).toMatchObject({ status: "fail", store: "unmounted", secrets: "loaded" });
    expect(readdirSync(dirs.stateDir)).toEqual([]);
    expect(t.logs.entries().filter((e) => e["event"] === "request_refused").map((e) => e["route"])).toEqual([
      "/v1/dispatch",
      "/v1/reconcile",
      "/v1/purge",
    ]);
    await t.stop();
    active = null;
    dirs.cleanup();
  });

  test("/health ok carries store, secrets, fresh_store, admission and workspace_tmpfs_used_pct and no identifiers", async () => {
    active = await startTestRunner();
    const t = active;
    await t.post({ route: "dispatch", body: envelope() });
    const health = await rawRequest(t.port, { method: "GET", path: "/health" });
    expect(health.status).toBe(200);
    expect(Object.keys(health.json).sort()).toEqual(["admission", "fresh_store", "secrets", "status", "store", "workspace_tmpfs_used_pct"]);
    expect(health.json).toMatchObject({ status: "ok", store: "mounted", secrets: "loaded", fresh_store: false, admission: "1/4" });
    expect(typeof health.json["workspace_tmpfs_used_pct"]).toBe("number");
    expect(health.bodyText.includes("run-a")).toBe(false);
  });

  test("the sentinel disappearing under a live process answers 503 again; its return restores service", async () => {
    active = await startTestRunner();
    const t = active;
    const before = t.runner.store;
    expect(before).not.toBeNull();
    rmSync(sentinelPath(t.dirs.stateDir));
    const down = await t.post({ route: "dispatch", body: envelope() });
    expect(down.answer.json).toEqual({ code: "state_store_unavailable" });
    // The stale handle is dropped, not kept for the sweeper or deliveries to write through.
    expect(t.runner.store).toBeNull();
    expect(t.logs.entries().filter((e) => e["reason"] === "state_mount_lost")).toHaveLength(1);
    expect((await rawRequest(t.port, { method: "GET", path: "/health" })).json["store"]).toBe("unmounted");
    writeFileSync(sentinelPath(t.dirs.stateDir), "");
    const up = await t.post({ route: "dispatch", body: envelope() });
    expect(up.answer.status).toBe(202);
    expect(t.runner.store).not.toBe(before);
  });

  test("a mounted state dir whose SQLite cannot open reports store open_failed", async () => {
    const dirs = makeDirs();
    mkdirSync(storePath(dirs.stateDir));
    active = await startTestRunner({ dirs });
    const health = await rawRequest(active.port, { method: "GET", path: "/health" });
    expect(health.status).toBe(503);
    expect(health.json["store"]).toBe("open_failed");
    const r = await active.post({ route: "dispatch", body: envelope() });
    expect(r.answer.json).toEqual({ code: "state_store_unavailable" });
    await active.stop();
    active = null;
    dirs.cleanup();
  });

  test("absent secrets: /health reports secrets missing and routes answer 503 state_store_unavailable", async () => {
    active = await startTestRunner({ secrets: null });
    const health = await rawRequest(active.port, { method: "GET", path: "/health" });
    expect(health.status).toBe(503);
    expect(health.json).toMatchObject({ secrets: "missing", store: "mounted" });
    const r = await active.post({ route: "dispatch", body: envelope() });
    expect(r.answer.json).toEqual({ code: "state_store_unavailable" });
  });

  test("absent secrets: a pending callback is never signed with an empty key; it stays pending with one named log line", async () => {
    active = await startTestRunner({ secrets: null });
    const t = active;
    await rawRequest(t.port, { method: "GET", path: "/health" });
    const store = t.runner.store!;
    const now = t.clock.now();
    const hash = "d".repeat(64);
    for (const opKey of ["run-a:implement", "run-b:implement"]) {
      const key = { opKey, executionEpoch: 1, stageAttempt: 1 };
      store.transaction(() =>
        store.insertRunning({ ...key, runId: opKey.split(":")[0]!, stage: "implement", projectIdHash: "e".repeat(64), tenantIdHash: hash, deadlineMs: now + 600_000, createdMs: now }),
      );
      store.transaction(() => store.completeIfRunning(store.getOps(key)!, { outcome: "failed", reason: "stage_error" }, now));
      t.runner.callbackDeliveries.enqueue({ ...key, tenantIdHash: hash });
    }
    await waitFor(() => t.runner.callbackDeliveries.size === 0, "deliveries settled");
    expect(t.transport.sent).toEqual([]);
    expect(store.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })?.callbackState).toBe("pending");
    const missing = t.logs.entries().filter((e) => e["reason"] === "callback_secret_missing");
    expect(missing).toEqual([expect.objectContaining({ event: "invariant_violation" })]);
  });
});
