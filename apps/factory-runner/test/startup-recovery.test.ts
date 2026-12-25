import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

import { CALLBACK_DEADLINE_GRACE_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { CallbackTransport } from "../src/callbacks.ts";
import { createLogger } from "../src/log.ts";
import { Runner } from "../src/server.ts";
import { workspaceDirFor } from "../src/stage-runner.ts";
import {
  BlockingStageEngine,
  FakeClock,
  FakeTransport,
  SECRETS,
  autoSleep,
  envelope,
  makeDirs,
  manualSleep,
  startTestRunner,
  testSettings,
  waitFor,
} from "./helpers.ts";

const cleanups: Array<() => Promise<void> | void> = [];
afterEach(async () => {
  while (cleanups.length > 0) await cleanups.pop()?.();
});

describe("D7 startup recovery", () => {
  test("running rows become failed/runner_restart_aborted with their workspaces deleted and callbacks sent, all before listen()", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const engine = new BlockingStageEngine();
    const first = await startTestRunner({ dirs, clock, engine });
    await first.post({ route: "dispatch", body: envelope() });
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    await first.stop(); // shutdown leaves the row running, as a crash would
    // A leftover workspace from the dead process (container tmpfs survives in this test).
    mkdirSync(workspaceDirFor(dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 }), { recursive: true });

    const transport = new FakeTransport();
    const listeningAtRecovery: boolean[] = [];
    let runnerRef: Runner | null = null;
    const lines: string[] = [];
    const log = createLogger({
      sink: (line) => {
        lines.push(line);
        if (line.includes("runner_restart_aborted")) listeningAtRecovery.push(runnerRef?.isListening ?? false);
      },
      strict: true,
    });
    const runner = new Runner({
      settings: testSettings(dirs),
      secrets: SECRETS,
      log,
      clock,
      engine: new BlockingStageEngine(),
      transport: transport.transport,
      sleep: autoSleep(clock),
      random: () => 0.5,
      newNonce: () => "recovery-nonce-000000000000000000001",
      sweepIntervalMs: null,
    });
    runnerRef = runner;
    cleanups.push(() => runner.shutdown());
    await runner.start();
    expect(listeningAtRecovery).toEqual([false]);
    const row = runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(row).toMatchObject({ state: "completed", outcome: "failed", reason: "runner_restart_aborted" });
    // The sweep pass the store open runs after recovery removes it off the event loop.
    await waitFor(() => !existsSync(workspaceDirFor(dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })), "recovered workspace removed");
    await waitFor(() => transport.sent.length === 1, "restart callback");
    expect(transport.sent[0]?.body).toMatchObject({ outcome: "failed", reason: "runner_restart_aborted", stageAttempt: 1 });
    await waitFor(() => runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })?.callbackState === "delivered", "delivered");
    expect(lines.some((l) => l.includes('"event":"sweeper_run"'))).toBe(true);
  });

  test("pending callbacks resume at startup", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const engine = new BlockingStageEngine();
    const failing = new FakeTransport();
    failing.defaultAnswer = 503;
    const sleep = manualSleep();
    const first = await startTestRunner({ dirs, clock, engine, transport: failing, sleep });
    await first.post({ route: "dispatch", body: envelope() });
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    engine.release("run-a:implement");
    await waitFor(() => sleep.waiting.length === 1, "first retry waiting");
    await first.stop();
    expect(failing.sent.length).toBe(1);

    const ok = new FakeTransport();
    const second = await startTestRunner({ dirs, clock, transport: ok, fresh: true });
    cleanups.push(() => second.stop());
    await waitFor(() => ok.sent.length === 1, "resumed callback");
    expect(ok.sent[0]?.body["outcome"]).toBe("succeeded");
    expect(ok.sent[0]?.headers["x-soleur-nonce"]).not.toBe(failing.sent[0]?.headers["x-soleur-nonce"]);
  });

  test("T19: recovery sends the rows with the earliest deadlines first", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const first = await startTestRunner({ dirs, clock });
    const store = first.runner.store!;
    const now = clock.now();
    for (let i = 10; i >= 1; i -= 1) {
      const row = {
        opKey: `run-${i}:implement`,
        executionEpoch: 1,
        stageAttempt: 1,
        runId: `run-${i}`,
        stage: "implement",
        projectIdHash: "e".repeat(64),
        tenantIdHash: "d".repeat(64),
        deadlineMs: now + i * 600_000,
        createdMs: now,
      };
      store.transaction(() => store.insertRunning(row));
      store.completeIfRunning(row, { outcome: "succeeded", headSha: "a".repeat(40) }, now);
    }
    await first.stop();
    // Without this index SQLite has no reason of its own to return the rows in deadline order.
    const db = new DatabaseSync(join(dirs.stateDir, "runner.sqlite"));
    db.exec("DROP INDEX ops_callback_pending");
    db.close();

    const sent: string[] = [];
    const hanging: CallbackTransport = (req) =>
      new Promise((_resolve, reject) => {
        sent.push(req.headers["soleur-op-key"] ?? "");
        req.signal.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")), { once: true });
      });
    const second = await startTestRunner({ dirs, clock, fresh: true, extra: { transport: hanging } });
    cleanups.push(() => second.stop());
    await waitFor(() => sent.length === 8, "eight sends");
    expect([...sent].sort()).toEqual(Array.from({ length: 8 }, (_, i) => `run-${i + 1}:implement`).sort());
    expect(second.runner.store!.pendingCallbackRows().map((r) => r.runId)).toEqual(
      Array.from({ length: 10 }, (_, i) => `run-${i + 1}`),
    );
  });

  test("T20: after a restart, or a dispatch re-send, an old callback backs off from the base but past 60 s", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const engine = new BlockingStageEngine();
    const failing = new FakeTransport();
    failing.defaultAnswer = 503;
    const waiting = manualSleep();
    const first = await startTestRunner({ dirs, clock, engine, transport: failing, sleep: waiting });
    const body = envelope({ timeoutMs: 7_200_000 });
    await first.post({ route: "dispatch", body });
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    engine.release("run-a:implement");
    await waitFor(() => waiting.waiting.length === 1, "first retry waiting");
    await first.stop();

    clock.advance(16 * 60_000);
    const schedule = [2_000, 3_000, 6_000, 12_000, 24_000, 48_000, 96_000];
    const script = [503, 503, 503, 503, 503, 503, 503, 202];
    const transport = new FakeTransport().answers(...script);
    const restarted = autoSleep(clock);
    const second = await startTestRunner({ dirs, clock, transport, sleep: restarted, fresh: true });
    cleanups.push(() => second.stop());
    await waitFor(() => second.runner.callbackDeliveries.size === 0, "restarted delivery settled");
    expect(restarted.calls).toEqual(schedule);

    // Past the fresh-store window, the Worker dispatches the same attempt again: 409 plus a re-send.
    clock.advance(400_000);
    transport.answers(...script);
    const resend = await second.post({ route: "dispatch", body });
    expect(resend.answer.status).toBe(409);
    await waitFor(() => transport.sent.length === 16 && second.runner.callbackDeliveries.size === 0, "re-sent delivery settled");
    expect(restarted.calls.slice(schedule.length)).toEqual(schedule);
  });

  test("a pending callback whose delivery deadline passed moves to abandoned at once, logged, never sent", async () => {
    const dirs = makeDirs();
    cleanups.push(dirs.cleanup);
    const clock = new FakeClock();
    const engine = new BlockingStageEngine();
    const failing = new FakeTransport();
    failing.defaultAnswer = 503;
    const sleep = manualSleep();
    const first = await startTestRunner({ dirs, clock, engine, transport: failing, sleep });
    await first.post({ route: "dispatch", body: envelope({ timeoutMs: 120_000 }) });
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    engine.release("run-a:implement");
    await waitFor(() => sleep.waiting.length === 1, "retry waiting");
    await first.stop();

    clock.advance(120_000 + CALLBACK_DEADLINE_GRACE_MS + 1);
    const ok = new FakeTransport();
    const second = await startTestRunner({ dirs, clock, transport: ok, fresh: true });
    cleanups.push(() => second.stop());
    expect(second.runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })?.callbackState).toBe("abandoned");
    expect(ok.sent).toEqual([]);
    expect(second.logs.entries().filter((e) => e["event"] === "callback_abandoned")).toEqual([
      { level: "error", event: "callback_abandoned", reason: "deadline_passed", opKey: "run-a:implement", runId: "run-a", tenantIdHash: second.runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })!.tenantIdHash },
    ]);
  });
});
