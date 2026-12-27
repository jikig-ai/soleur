import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

import { projectIdHash, tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import {
  ConstraintViolationError,
  NonceReplayError,
  RunnerStore,
  StoreInvariantError,
  TransactionMisuseError,
  decodeOpsRow,
  type NewOpsRow,
} from "../src/store.ts";
import { storePath } from "../src/state-mount.ts";
import {
  BlockingStageEngine,
  FakeClock,
  FakeTransport,
  T0,
  TENANT,
  captureLogs,
  envelope,
  makeDirs,
  startTestRunner,
  waitFor,
} from "./helpers.ts";

const H = "a".repeat(64);
const P = "b".repeat(64);
const cleanups: Array<() => void> = [];
afterEach(() => {
  while (cleanups.length > 0) cleanups.pop()?.();
});

function openStore(): { store: RunnerStore; path: string } {
  const dirs = makeDirs();
  cleanups.push(dirs.cleanup);
  const path = storePath(dirs.stateDir);
  const opened = RunnerStore.open(path, T0);
  if (!opened.ok) throw new Error(`open failed: ${opened.reason}`);
  cleanups.push(() => opened.store.close());
  return { store: opened.store, path };
}

function row(overrides: Partial<NewOpsRow> = {}): NewOpsRow {
  return {
    opKey: "run-a:implement",
    executionEpoch: 1,
    stageAttempt: 1,
    runId: "run-a",
    stage: "implement",
    projectIdHash: P,
    tenantIdHash: H,
    deadlineMs: T0 + 600_000,
    createdMs: T0,
    ...overrides,
  };
}

describe("open and bootstrap (D7)", () => {
  test("pragmas are read back: WAL, synchronous FULL, secure_delete ON, temp_store MEMORY", () => {
    const { store } = openStore();
    expect(store.readPragmas()).toEqual({ journalMode: "wal", synchronous: 2, secureDelete: 1, tempStore: 2 });
  });

  test("a fresh store gets user_version 1 and meta.created_at; a reopen keeps created_at", () => {
    const { store, path } = openStore();
    expect(store.createdAtMs).toBe(T0);
    store.close();
    cleanups.pop();
    const raw = new DatabaseSync(path);
    expect(raw.prepare("PRAGMA user_version").get()).toEqual({ user_version: 1 });
    raw.close();
    const again = RunnerStore.open(path, T0 + 1_000_000);
    expect(again.ok && again.store.createdAtMs).toBe(T0);
    if (again.ok) again.store.close();
  });

  test("an unknown user_version and a missing created_at are refused (never read as an old store)", () => {
    const { store, path } = openStore();
    store.close();
    cleanups.pop();
    const raw = new DatabaseSync(path);
    raw.exec("DELETE FROM meta");
    raw.close();
    expect(RunnerStore.open(path, T0)).toEqual({ ok: false, reason: "created_at_missing" });
    const raw2 = new DatabaseSync(path);
    raw2.exec("PRAGMA user_version = 7");
    raw2.close();
    expect(RunnerStore.open(path, T0)).toEqual({ ok: false, reason: "unknown_user_version" });
  });
});

describe("transaction helper", () => {
  test("rolls back on throw and rethrows", () => {
    const { store } = openStore();
    expect(() =>
      store.transaction(() => {
        store.insertRunning(row());
        throw new Error("boom");
      }),
    ).toThrow("boom");
    expect(store.counts().ops).toBe(0);
  });

  test("refuses an async callback (a thenable result) and rolls back its synchronous writes", () => {
    const { store } = openStore();
    expect(() =>
      store.transaction(async () => {
        store.insertRunning(row());
      }),
    ).toThrow(TransactionMisuseError);
    expect(store.counts().ops).toBe(0);
  });

  test("refuses a nested call", () => {
    const { store } = openStore();
    expect(() => store.transaction(() => store.transaction(() => 1))).toThrow(TransactionMisuseError);
    expect(store.transaction(() => 2)).toBe(2);
  });

  test("FR-7 at store level: a fault between the ops insert and the nonce insert rolls back both", () => {
    const { store } = openStore();
    expect(() =>
      store.transaction(() => {
        store.insertRunning(row());
        throw new Error("fault");
      }),
    ).toThrow("fault");
    expect(store.counts()).toEqual({ ops: 0, nonces: 0, erased: 0 });
  });
});

describe("schema constraints (D7, FR-14)", () => {
  function raw(path: string): DatabaseSync {
    const db = new DatabaseSync(path);
    cleanups.push(() => db.close());
    return db;
  }
  const insert =
    "INSERT INTO ops (op_key, execution_epoch, stage_attempt, run_id, stage, project_id_hash, tenant_id_hash, state, outcome, reason, head_sha, callback_state, deadline_ms, created_ms, completed_ms) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)";
  const base = ["k", 1, 1, "r", "s", P, H] as const;

  test.each([
    ["completed with NULL completed_ms", [...base, "completed", "failed", "stage_error", null, "pending", 1, 1, null]],
    ["succeeded without head_sha", [...base, "completed", "succeeded", null, null, "pending", 1, 1, 1]],
    ["succeeded with a reason", [...base, "completed", "succeeded", "timeout", "c".repeat(40), "pending", 1, 1, 1]],
    ["running with an outcome", [...base, "running", "failed", null, null, "none", 1, 1, null]],
    ["running with callback_state pending", [...base, "running", null, null, null, "pending", 1, 1, null]],
    ["completed with callback_state none", [...base, "completed", "failed", null, null, "none", 1, 1, 1]],
    ["an unknown reason", [...base, "completed", "failed", "purge_aborted", null, "pending", 1, 1, 1]],
    ["an uppercase tenant hash", ["k", 1, 1, "r", "s", P, "A".repeat(64), "running", null, null, null, "none", 1, 1, null]],
    ["stage_attempt 0", ["k", 1, 0, "r", "s", P, H, "running", null, null, null, "none", 1, 1, null]],
  ])("rejects %s", (_name, values) => {
    const { path } = openStore();
    const db = raw(path);
    expect(() => db.prepare(insert).run(...(values as Array<string | number | null>))).toThrow(/constraint failed/);
  });

  test("unique partial indexes: one running row per opKey and per (runId, stage)", () => {
    const { store } = openStore();
    store.transaction(() => store.insertRunning(row()));
    expect(() => store.transaction(() => store.insertRunning(row({ stageAttempt: 2 })))).toThrow(ConstraintViolationError);
    expect(() => store.transaction(() => store.insertRunning(row({ opKey: "other:op", executionEpoch: 1 })))).toThrow(ConstraintViolationError);
  });

  test("a duplicate nonce maps to NonceReplayError; a short nonce is a constraint violation", () => {
    const { store } = openStore();
    store.transaction(() => store.insertNonce("nonce-0000000000000001", T0, T0));
    expect(() => store.transaction(() => store.insertNonce("nonce-0000000000000001", T0, T0))).toThrow(NonceReplayError);
    expect(() => store.transaction(() => store.insertNonce("short", T0, T0))).toThrow(ConstraintViolationError);
  });
});

describe("completeIfRunning and callback states", () => {
  test("writes exactly once; a completed or missing row reports 0 changes", () => {
    const { store } = openStore();
    store.transaction(() => store.insertRunning(row()));
    const key = { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 };
    expect(store.completeIfRunning(key, { outcome: "failed", reason: "timeout" }, T0 + 1)).toBe(true);
    expect(store.completeIfRunning(key, { outcome: "succeeded", headSha: "c".repeat(40) }, T0 + 2)).toBe(false);
    expect(store.getOps(key)).toMatchObject({ state: "completed", outcome: "failed", reason: "timeout", completedMs: T0 + 1, callbackState: "pending" });
    expect(store.completeIfRunning({ ...key, stageAttempt: 9 }, { outcome: "failed", reason: "timeout" }, T0)).toBe(false);
    expect(store.settleCallback(key, "delivered")).toBe(true);
    expect(store.settleCallback(key, "abandoned")).toBe(false);
    expect(store.requeueCallback(key)).toBe(true);
    expect(store.getOps(key)?.callbackState).toBe("pending");
  });

  test("decodeOpsRow refuses a malformed row instead of casting", () => {
    expect(() => decodeOpsRow({ op_key: "k" })).toThrow(StoreInvariantError);
    expect(() => decodeOpsRow(null)).toThrow(StoreInvariantError);
  });
});

describe("source scan: no upsert against ops (plan Request invariants)", () => {
  test("no INSERT OR REPLACE / REPLACE INTO anywhere, and every ON CONFLICT ... DO UPDATE targets erased_tenants", () => {
    const srcDir = join(import.meta.dir, "..", "src");
    const files: string[] = [];
    const walk = (dir: string): void => {
      for (const name of readdirSync(dir)) {
        const p = join(dir, name);
        if (statSync(p).isDirectory()) walk(p);
        else if (p.endsWith(".ts")) files.push(p);
      }
    };
    walk(srcDir);
    expect(files.length).toBeGreaterThan(10);
    let doUpdates = 0;
    for (const f of files) {
      const text = readFileSync(f, "utf8");
      expect(/INSERT\s+OR\s+REPLACE|REPLACE\s+INTO/i.test(text)).toBe(false);
      for (const m of text.matchAll(/INSERT\s+INTO\s+(\w+)[^"`]*?ON\s+CONFLICT[^"`]*?DO\s+UPDATE/gi)) {
        doUpdates += 1;
        expect(m[1]).toBe("erased_tenants");
      }
      expect(/ON\s+CONFLICT[^"`]*DO\s+UPDATE/i.test(text) && !/INSERT\s+INTO\s+erased_tenants/i.test(text)).toBe(false);
    }
    expect(doUpdates).toBe(1);
  });
});

describe("FR-25: no raw tenant or project id anywhere the runner writes", () => {
  test("after dispatch, completion, restart recovery and re-send: store values, op_key/run_id, log lines and callback bodies hold only hashes", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const transport = new FakeTransport();
    const logs = captureLogs();
    const engine1 = new BlockingStageEngine();
    const first = await startTestRunner({ dirs, clock, transport, logs, engine: engine1 });
    await first.post({ route: "dispatch", body: envelope() });
    await first.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement" }) });
    await waitFor(() => engine1.isRunning("run-a:implement") && engine1.isRunning("run-b:implement"), "running");
    engine1.release("run-a:implement");
    await waitFor(() => transport.sent.length === 1, "completion callback");
    // Simulate a crash with run-b still running: drop the in-process stage without a terminal write.
    const store1 = first.runner.store!;
    expect(store1.countRunning()).toBe(1);
    await first.stop();
    const engine2 = new BlockingStageEngine();
    const second = await startTestRunner({ dirs, clock, transport, logs, engine: engine2, fresh: true });
    await waitFor(() => transport.sent.length >= 2, "restart callback");
    const dup = await second.post({ route: "dispatch", body: envelope() });
    expect(dup.answer.json["code"]).toBe("duplicate_in_flight");
    await waitFor(() => transport.sent.length >= 3, "re-send");

    const rawTenant = TENANT.toLowerCase();
    const rawProject = "project-a";
    const store = second.runner.store!;
    const values = store.dumpAllTextValues();
    expect(values.length).toBeGreaterThan(10);
    for (const v of values) {
      expect(v.toLowerCase().includes(rawTenant)).toBe(false);
      expect(v.includes(rawProject)).toBe(false);
    }
    const rows = [...store.rowsForOpKey("run-a:implement"), ...store.rowsForOpKey("run-b:implement")];
    expect(rows.length).toBe(2);
    for (const r of rows) {
      expect(r.tenantIdHash).toBe(await tenantIdHash(TENANT));
      expect(r.projectIdHash).toBe(await projectIdHash(rawProject));
      expect(r.opKey.toLowerCase().includes(rawTenant)).toBe(false);
      expect(r.runId.toLowerCase().includes(rawTenant)).toBe(false);
    }
    expect(store.getOps({ opKey: "run-b:implement", executionEpoch: 1, stageAttempt: 1 })?.reason).toBe("runner_restart_aborted");
    expect(logs.lines.length).toBeGreaterThan(3);
    for (const line of logs.lines) {
      expect(line.toLowerCase().includes(rawTenant)).toBe(false);
      expect(line.includes(rawProject)).toBe(false);
      expect(line.includes("repo-a")).toBe(false);
    }
    expect(transport.sent.length).toBeGreaterThanOrEqual(3);
    for (const s of transport.sent) {
      expect(s.bodyText.toLowerCase().includes(rawTenant)).toBe(false);
      expect(s.bodyText.includes(rawProject)).toBe(false);
      expect(s.bodyText.includes("repo-a")).toBe(false);
    }
    await second.stop();
  });
});
