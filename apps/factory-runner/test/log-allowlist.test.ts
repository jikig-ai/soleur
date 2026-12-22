import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { LOG_EVENTS, LOG_KEYS } from "../../factory-orchestrator/contract/runner-wire.ts";
import { LogAllowlistError, createLogger } from "../src/log.ts";
import {
  BlockingStageEngine,
  CALLBACK_SECRET,
  DISPATCH_SECRET,
  FakeClock,
  FakeTransport,
  NON_SYNTHETIC_TENANT,
  TENANT,
  captureLogs,
  envelope,
  makeDirs,
  startTestRunner,
  waitFor,
} from "./helpers.ts";

const RUNNER_ROOT = join(import.meta.dir, "..");
const SRC = join(RUNNER_ROOT, "src");
const CONTRACT = resolve(RUNNER_ROOT, "..", "factory-orchestrator", "contract");

function walk(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, out);
    else if (p.endsWith(".ts")) out.push(p);
  }
  return out;
}

function assertAllowlisted(lines: ReadonlyArray<string>, forbidden: ReadonlyArray<string>): void {
  const keys: ReadonlyArray<string> = LOG_KEYS;
  const events: ReadonlyArray<string> = LOG_EVENTS;
  for (const line of lines) {
    const parsed: unknown = JSON.parse(line);
    expect(typeof parsed === "object" && parsed !== null).toBe(true);
    const record: Record<string, unknown> = { ...(parsed as object) };
    for (const [k, v] of Object.entries(record)) {
      expect(keys.includes(k) ? k : `stray key ${k}`).toBe(k);
      expect(typeof v).toBe("string");
    }
    expect(events.includes(String(record["event"]))).toBe(true);
    for (const needle of forbidden) expect(line.toLowerCase().includes(needle.toLowerCase())).toBe(false);
  }
}

describe("Guard 2: D12 log field allowlist", () => {
  test("every driven path (routes, stage completion, callback delivery, sweeper, startup recovery) logs only allowlisted keys and never the raw tenant id or a secret", async () => {
    const inputs = { tenant: TENANT, secrets: [DISPATCH_SECRET, CALLBACK_SECRET] };
    // Harness self-check (mutation row 5): the synthetic secret and raw tenant id are really in the inputs.
    expect(JSON.stringify(envelope())).toContain(inputs.tenant);
    expect(inputs.secrets.every((s) => s.length >= 32)).toBe(true);

    const dirs = makeDirs();
    const clock = new FakeClock();
    const transport = new FakeTransport();
    const logs = captureLogs();
    const engine = new BlockingStageEngine();
    let fault = false;
    const t = await startTestRunner({
      dirs,
      clock,
      transport,
      logs,
      engine,
      extra: {
        faults: {
          afterOpsInsert: () => {
            if (fault) throw new Error("injected");
          },
        },
      },
    });
    const segments = new Map<string, string[]>();
    const segment = async (name: string, fn: () => Promise<void>): Promise<void> => {
      const start = logs.lines.length;
      await fn();
      segments.set(name, logs.lines.slice(start));
    };
    const hash = await tenantIdHash(TENANT);

    await segment("dispatch refusals", async () => {
      await t.post({ route: "dispatch", body: envelope({ tenantId: NON_SYNTHETIC_TENANT }) });
      await t.post({ route: "dispatch", body: envelope(), secret: CALLBACK_SECRET });
    });
    await segment("dispatch fault", async () => {
      fault = true;
      await t.post({ route: "dispatch", body: envelope() });
      fault = false;
    });
    await segment("stage completion and callback retry/rejection", async () => {
      transport.answers(503, 400);
      await t.post({ route: "dispatch", body: envelope() });
      await waitFor(() => engine.isRunning("run-a:implement"), "running");
      engine.release("run-a:implement");
      await waitFor(() => t.runner.callbackDeliveries.size === 0 && transport.sent.length === 2, "delivery done");
    });
    await segment("reconcile and purge refusals", async () => {
      const r = await t.post({
        route: "reconcile",
        body: { runId: "run-a", tenantIdHash: hash, stage: "implement", stageAttempt: 1, executionEpoch: 1, opKey: "run-a:implement" },
      });
      await t.post({ route: "reconcile", body: {}, nonce: r.nonce });
      await t.post({ route: "purge", body: { tenantIdHash: "not-a-hash" }, opKey: "purge:x" });
    });
    await segment("sweeper", async () => {
      await t.runner.sweepNow();
    });
    await segment("startup recovery", async () => {
      await t.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement", tenantId: "tenant-staging-zulu" }) });
      await waitFor(() => engine.isRunning("run-b:implement"), "run-b running");
      await t.stop();
      const again = await startTestRunner({ dirs, clock, transport, logs, fresh: true });
      await waitFor(() => again.runner.callbackDeliveries.size === 0, "recovery delivery");
      await again.stop();
    });
    dirs.cleanup();

    for (const [name, lines] of segments) {
      // Vacuity (mutation row 2): every driven path produced at least one line.
      expect(`${name}: ${lines.length > 0 ? "lines" : "no lines"}`).toBe(`${name}: lines`);
      assertAllowlisted(lines, [TENANT, "tenant-staging-zulu", NON_SYNTHETIC_TENANT, ...inputs.secrets, "project-a", "repo-a"]);
    }
    const seen = new Set(logs.entries().map((e) => e["event"]));
    for (const event of ["request_refused", "stage_completed", "callback_retry", "callback_rejected", "callback_abandoned", "sweeper_run", "invariant_violation"]) {
      expect(seen.has(event) ? event : `missing ${event}`).toBe(event);
    }
  });

  test("strict mode throws on a stray key; production mode drops it and emits log_field_dropped", () => {
    const strict = captureLogs();
    const loose: string[] = [];
    const prod = createLogger({ sink: (l) => loose.push(l), strict: false });
    const stray: Record<string, string> = { event: "sweeper_run", reason: "ok", tenantId: TENANT };
    expect(() => Reflect.apply(strict.log, undefined, [stray])).toThrow(LogAllowlistError);
    Reflect.apply(prod, undefined, [stray]);
    expect(loose.map((l) => JSON.parse(l))).toEqual([
      { level: "info", event: "sweeper_run", reason: "ok" },
      { level: "warn", event: "log_field_dropped", reason: "tenantId" },
    ]);
    // A second offending key after a compliant first line (mutation row 3) is still caught.
    const two: Record<string, string> = { event: "callback_retry", reason: "http_5xx", opKey: "k", body: "{}" };
    expect(() => Reflect.apply(strict.log, undefined, [two])).toThrow(LogAllowlistError);
    // Values with control characters are refused too.
    expect(() => strict.log({ event: "sweeper_run", reason: "a\nb" })).toThrow(LogAllowlistError);
    expect(() => Reflect.apply(strict.log, undefined, [{ event: "not_an_event" }])).toThrow(LogAllowlistError);
  });

  test("must-pass: a line with only event and route", () => {
    const logs = captureLogs();
    logs.log({ event: "request_refused", route: "/v1/dispatch" });
    expect(logs.entries()).toEqual([{ level: "warn", event: "request_refused", route: "/v1/dispatch" }]);
  });

  test("main.ts refuses an unreadable config with one allowlisted fatal line and exit 1 (no stack)", () => {
    const res = spawnSync(process.execPath, [join(SRC, "main.ts"), "--config=/nonexistent/factory-runner.conf"], {
      encoding: "utf8",
      env: { PATH: process.env["PATH"] ?? "" },
      timeout: 20_000,
    });
    expect(res.status).toBe(1);
    const lines = res.stdout.trim().split("\n");
    expect(lines.map((l) => JSON.parse(l))).toEqual([{ level: "error", event: "fatal", reason: "config_unreadable" }]);
    expect(res.stderr.includes("    at ")).toBe(false);
  });
});

describe("source scans", () => {
  const files = walk(SRC);

  test("no console.* or process.stdout/stderr write outside log.ts (mutation row 4)", () => {
    expect(files.length).toBeGreaterThan(15);
    for (const f of files) {
      if (f.endsWith(`${join("src", "log.ts")}`)) continue;
      const text = readFileSync(f, "utf8");
      expect(`${relative(RUNNER_ROOT, f)}: ${/\bconsole\.|process\.(stdout|stderr)\.write/.test(text)}`).toBe(`${relative(RUNNER_ROOT, f)}: false`);
    }
  });

  test("NFR-1 / FR-1: src imports only node:*, src-relative .ts files and ../../factory-orchestrator/contract/*.ts; never node:child_process", () => {
    const importRe = /(?:^|\n)\s*(?:import|export)\s[^;]*?from\s+["']([^"']+)["']|import\(\s*["']([^"']+)["']\s*\)/g;
    let count = 0;
    for (const f of files) {
      const text = readFileSync(f, "utf8");
      for (const m of text.matchAll(importRe)) {
        const spec = m[1] ?? m[2] ?? "";
        count += 1;
        if (spec.startsWith("node:")) {
          expect(spec === "node:child_process" ? `${f} imports child_process` : "ok").toBe("ok");
          continue;
        }
        expect(spec.endsWith(".ts") ? "ok" : `${relative(RUNNER_ROOT, f)}: ${spec}`).toBe("ok");
        const target = resolve(dirname(f), spec);
        const inSrc = target.startsWith(`${SRC}/`);
        const inContract = dirname(target) === CONTRACT;
        expect(inSrc || inContract ? "ok" : `${relative(RUNNER_ROOT, f)}: ${spec}`).toBe("ok");
        if (inContract) expect(existsSync(target)).toBe(true);
      }
      expect(/child_process/.test(text)).toBe(false);
    }
    expect(count).toBeGreaterThan(40);
  });

  test("NFR-1: package.json has no dependencies and the package has no lockfile", () => {
    const pkg: unknown = JSON.parse(readFileSync(join(RUNNER_ROOT, "package.json"), "utf8"));
    expect(typeof pkg === "object" && pkg !== null).toBe(true);
    const keys = Object.keys(pkg as object);
    for (const k of ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"]) expect(keys.includes(k)).toBe(false);
    for (const lock of ["bun.lock", "bun.lockb", "package-lock.json", "yarn.lock", "pnpm-lock.yaml"]) {
      expect(existsSync(join(RUNNER_ROOT, lock))).toBe(false);
    }
  });

  test("every runner *.test.ts imports ./no-network.ts on line 1 (repo-root runs ignore --preload)", () => {
    const testDir = join(RUNNER_ROOT, "test");
    const tests = readdirSync(testDir).filter((n) => n.endsWith(".test.ts"));
    expect(tests.length).toBeGreaterThanOrEqual(13);
    for (const name of tests) {
      const first = readFileSync(join(testDir, name), "utf8").split("\n")[0];
      expect(`${name}: ${first}`).toBe(`${name}: import "./no-network.ts";`);
    }
    expect(readFileSync(join(testDir, "helpers.ts"), "utf8").split("\n")[0]).toBe('import "./no-network.ts";');
  });
});
