// Node-only store checks, run by test/node-runtime.test.sh as `node --test` inside the pinned
// node:24 image (the production runtime). The bun suite covers the same store; this file pins
// the three behaviours whose shape is a runtime property of node:sqlite rather than of our code:
// conditional-UPDATE change counts, transaction rollback, and the value a missing row reads as.
import { strict as assert } from "node:assert";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

import { RunnerStore, type NewOpsRow } from "../src/store.ts";

const T0 = 1_797_595_200_000;

function open(): { store: RunnerStore; path: string; done: () => void } {
  const dir = mkdtempSync(join(tmpdir(), "factory-runner-node-store-"));
  const path = join(dir, "runner.sqlite");
  const opened = RunnerStore.open(path, T0);
  if (!opened.ok) throw new Error(`open failed: ${opened.reason}`);
  return {
    store: opened.store,
    path,
    done: () => {
      opened.store.close();
      rmSync(dir, { recursive: true, force: true });
    },
  };
}

const row: NewOpsRow = {
  opKey: "run-a:implement",
  executionEpoch: 1,
  stageAttempt: 1,
  runId: "run-a",
  stage: "implement",
  projectIdHash: "b".repeat(64),
  tenantIdHash: "a".repeat(64),
  deadlineMs: T0 + 600_000,
  createdMs: T0,
};

test("pragmas read back under Node 24", () => {
  const s = open();
  try {
    assert.deepEqual(s.store.readPragmas(), { journalMode: "wal", synchronous: 2, secureDelete: 1, tempStore: 2 });
  } finally {
    s.done();
  }
});

test("the conditional terminal UPDATE reports 0 changes on a completed row", () => {
  const s = open();
  try {
    s.store.transaction(() => s.store.insertRunning(row));
    const key = { opKey: row.opKey, executionEpoch: 1, stageAttempt: 1 };
    assert.equal(s.store.completeIfRunning(key, { outcome: "failed", reason: "timeout" }, T0 + 1), true);
    assert.equal(s.store.completeIfRunning(key, { outcome: "succeeded", headSha: "c".repeat(40) }, T0 + 2), false);
    assert.equal(s.store.getOps(key)?.reason, "timeout");
  } finally {
    s.done();
  }
});

test("a fault between the ops insert and the nonce insert rolls back both", () => {
  const s = open();
  try {
    assert.throws(() =>
      s.store.transaction(() => {
        s.store.insertRunning(row);
        throw new Error("fault");
      }),
    );
    s.store.transaction(() => {
      s.store.insertNonce("node-check-nonce-000000000000000001", T0, T0);
    });
    assert.throws(() =>
      s.store.transaction(() => {
        s.store.insertRunning(row);
        s.store.insertNonce("node-check-nonce-000000000000000001", T0, T0);
      }),
    );
    assert.deepEqual(s.store.counts(), { ops: 0, nonces: 1, erased: 0 });
  } finally {
    s.done();
  }
});

test("a missing row reads as undefined, which store.ts treats as missing", () => {
  const s = open();
  try {
    const raw = new DatabaseSync(s.path);
    const miss: unknown = raw.prepare("SELECT * FROM ops WHERE op_key = ?").get("absent");
    raw.close();
    assert.equal(miss, undefined);
    assert.equal(s.store.getOps({ opKey: "absent", executionEpoch: 1, stageAttempt: 1 }), undefined);
    assert.equal(s.store.erasedTenantExpiry("f".repeat(64)), undefined);
  } finally {
    s.done();
  }
});
