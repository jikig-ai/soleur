import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync } from "node:fs";

import { CALLBACK_DEADLINE_GRACE_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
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
