/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Offline Unit Suite for
 * Synthetic Anthropic Messages SSE Mock Server, Fixtures, & CTO T1 Threshold Evaluator.
 *
 * Always-on, 100% offline, zero `runsc` binary dependency, finishes in < 3 s.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { startMockAnthropicSseServer, SYNTHETIC_DECOY_API_KEY } from "./mock-anthropic-sse";
import { parseProcStatusMemoryKiB, parseSmapsRollupPssKiB } from "./runsc-runner";
import {
  buildSyntheticTgz,
  computeLatencySummary,
  createOfflineNpmFixture,
  createRepresentativeBareGitFixture,
  evaluateS1aResults,
  extractDeltaLatenciesFromStreamLine,
  type S1aMeasuredInputs,
} from "./workloads";

function makePassingInputs(): S1aMeasuredInputs {
  return {
    s1a1ColdStart: {
      bare: { count: 10, minMs: 80, p50Ms: 100, p95Ms: 120, maxMs: 140, meanMs: 102 },
      runscDirectfs: { count: 10, minMs: 420, p50Ms: 500, p95Ms: 650, maxMs: 780, meanMs: 510 },
    },
    s1a2GitClone: {
      bare: { count: 5, minMs: 200, p50Ms: 250, p95Ms: 300, maxMs: 310, meanMs: 255 },
      runscDirectfs: { count: 5, minMs: 500, p50Ms: 650, p95Ms: 800, maxMs: 840, meanMs: 660 },
      runscGofer: { count: 5, minMs: 800, p50Ms: 950, p95Ms: 1100, maxMs: 1150, meanMs: 960 },
    },
    s1a3NpmInstall: {
      bare: { count: 5, minMs: 500, p50Ms: 600, p95Ms: 700, maxMs: 720, meanMs: 610 },
      runscDirectfs: { count: 5, minMs: 1200, p50Ms: 1500, p95Ms: 1800, maxMs: 1900, meanMs: 1520 },
      runscGofer: { count: 5, minMs: 2100, p50Ms: 2500, p95Ms: 2900, maxMs: 3000, meanMs: 2550 },
    },
    s1a4OpenCloseIo: {
      bare: { count: 5, minMs: 90, p50Ms: 110, p95Ms: 130, maxMs: 140, meanMs: 112 },
      runscDirectfs: { count: 5, minMs: 350, p50Ms: 420, p95Ms: 520, maxMs: 550, meanMs: 430 },
      runscGofer: { count: 5, minMs: 750, p50Ms: 900, p95Ms: 1050, maxMs: 1100, meanMs: 910 },
    },
    s1a5ToolRoundtrip: {
      bare: { count: 10, minMs: 120, p50Ms: 150, p95Ms: 180, maxMs: 200, meanMs: 155 },
      runscDirectfs: { count: 10, minMs: 190, p50Ms: 240, p95Ms: 290, maxMs: 320, meanMs: 245 },
    },
    s1a6StreamingDelta: {
      bare: { count: 250, minMs: 0, p50Ms: 1, p95Ms: 3, maxMs: 6, meanMs: 1.4 },
      runscDirectfs: { count: 250, minMs: 1, p50Ms: 3, p95Ms: 8, maxMs: 14, meanMs: 3.5 },
    },
    s1a7Memory: {
      bareSteadyMiB: 120,
      barePeakMiB: 160,
      runscSteadyMiB: 185,
      runscPeakMiB: 260,
    },
    s1a8Concurrent: {
      concurrency: 4,
      completed: 4,
      crashes: 0,
      crossSandboxLeaks: 0,
      singleSandboxP95Ms: 1400,
      concurrentP95Ms: 2100,
    },
    s1a9SyscallCompat: {
      isGvisorKernel: true,
      unhandledEnosysCount: 0,
      allWorkloadsPassed: true,
    },
    s1a10SecurityPin: {
      sha256Verified: true,
      ociDevicesStripped: true,
      cuseOpenBlocked: true,
      mknodBlocked: true,
      forbiddenDevEntriesCount: 0,
    },
  };
}

describe("S1a synthetic Anthropic Messages SSE mock server", () => {
  it("streams 50 paced deltas with monotonic emission timestamps and rejects non-allowlisted paths (404)", async () => {
    const srv = await startMockAnthropicSseServer("streaming_delta", {
      deltaCount: 50,
      deltaIntervalMs: 1,
    });
    try {
      const notAllowed = await fetch(`${srv.baseUrl}/v1/unknown`, { method: "POST" });
      expect(notAllowed.status).toBe(404);

      const resp = await fetch(`${srv.baseUrl}/v1/messages`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": SYNTHETIC_DECOY_API_KEY,
        },
        body: JSON.stringify({
          model: "claude-sonnet-4-6",
          stream: true,
          messages: [{ role: "user", content: "hello" }],
        }),
      });
      expect(resp.status).toBe(200);
      const body = await resp.text();
      expect(srv.getEmissions().length).toBe(50);

      // Simulate claude stream-json emitting stream_event deltas + end-of-turn assistant/result summaries.
      const streamLines = srv.getEmissions().map((e) =>
        JSON.stringify({
          type: "stream_event",
          event: { type: "content_block_delta", delta: { type: "text_delta", text: e.token } },
        }),
      );
      const summaryLine = JSON.stringify({
        type: "assistant",
        message: { content: [{ type: "text", text: srv.getEmissions().map((e) => e.token).join("") }] },
      });
      const now = Date.now();
      const latencies = [
        ...streamLines.flatMap((line) => extractDeltaLatenciesFromStreamLine(line, now)),
        ...extractDeltaLatenciesFromStreamLine(summaryLine, now),
      ];
      expect(body).toContain("content_block_delta");
      expect(latencies.length).toBe(50);
      expect(latencies.every((v) => v >= 0 && v < 10_000)).toBe(true);
    } finally {
      await srv.close();
    }
  });

  it("drives deterministic tool_use -> tool_result round-trips and records server-side latency", async () => {
    const srv = await startMockAnthropicSseServer("tool_roundtrip", {
      toolCommand: "echo S1A_OK",
    });
    try {
      const turn1 = await fetch(`${srv.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          model: "claude-sonnet-4-6",
          stream: true,
          messages: [{ role: "user", content: "run probe" }],
        }),
      });
      const turn1Body = await turn1.text();
      expect(turn1Body).toContain('"type":"tool_use"');
      expect(turn1Body).toContain("echo S1A_OK");

      const turn2 = await fetch(`${srv.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          model: "claude-sonnet-4-6",
          stream: true,
          messages: [
            { role: "user", content: "run probe" },
            {
              role: "user",
              content: [{ type: "tool_result", tool_use_id: "toolu_s1a_1", content: "S1A_OK" }],
            },
          ],
        }),
      });
      const turn2Body = await turn2.text();
      expect(turn2Body).toContain("S1A_TOOL_TURN_COMPLETE");

      const records = srv.getToolRoundtrips();
      expect(records.length).toBe(1);
      expect(records[0].toolResultReceivedAtMs).not.toBeNull();
      expect(records[0].toolResultSnippet).toBe("S1A_OK");
    } finally {
      await srv.close();
    }
  });
});

describe("S1a fixtures, memory parser, & CTO T1/T2/T3 threshold evaluator", () => {
  it("parses Linux /proc/<pid>/status VmRSS/VmHWM/RssAnon/RssShmem and smaps_rollup Pss cleanly", () => {
    const sample =
      "Name:\tgvisor_sentry\nPPid:\t1234\nVmHWM:\t  131072 kB\nVmRSS:\t   98304 kB\nRssAnon:\t  10000 kB\nRssFile:\t   2000 kB\nRssShmem:\t  86304 kB\n";
    expect(parseProcStatusMemoryKiB(sample)).toEqual({
      name: "gvisor_sentry",
      rssKiB: 98304,
      hwmKiB: 131072,
      rssAnonKiB: 10000,
      rssFileKiB: 2000,
      rssShmemKiB: 86304,
    });
    const rollup = "Rss:\t  140000 kB\nPss:\t   68347 kB\nShared_Dirty:\t63004 kB\n";
    expect(parseSmapsRollupPssKiB(rollup)).toBe(68347);
  });

  it("builds deterministic offline git & npm fixtures", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-fix-unit-"));
    try {
      const tgz = buildSyntheticTgz([{ name: "package/index.js", content: "module.exports = 1;\n" }]);
      expect(tgz.length).toBeGreaterThan(32);

      const npmFix = createOfflineNpmFixture(scratch, 20, 25);
      expect(npmFix.packageCount).toBe(20);
      expect(npmFix.totalFiles).toBe(500);
      expect(fs.existsSync(path.join(npmFix.fixtureDir, "package.json"))).toBe(true);

      const gitFix = createRepresentativeBareGitFixture(scratch, 30);
      expect(fs.existsSync(path.join(gitFix.bareRepoDir, "HEAD"))).toBe(true);
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
  });

  it("computes percentiles and evaluates CTO T1/T2/T3 pass, Flip Fact F2 trigger, and non-F2 failure accurately", () => {
    const summary = computeLatencySummary([10, 20, 30, 40, 50, 60, 70, 80, 90, 100]);
    expect(summary.p50Ms).toBe(50);
    expect(summary.p95Ms).toBe(100);

    const passVerdict = evaluateS1aResults(makePassingInputs());
    expect(passVerdict.overallPassed).toBe(true);
    expect(passVerdict.flipFactF2Fired).toBe(false);
    expect(passVerdict.goferDefaultEligible).toBe(true);

    // File-I/O breach (S1a-4 > 10x) -> FAIL + Flip Fact F2 FIRES
    const ioFail = makePassingInputs();
    const f2Verdict = evaluateS1aResults({
      ...ioFail,
      s1a4OpenCloseIo: {
        ...ioFail.s1a4OpenCloseIo,
        runscDirectfs: { count: 5, minMs: 1400, p50Ms: 1500, p95Ms: 1600, maxMs: 1700, meanMs: 1520 },
      },
    });
    expect(f2Verdict.overallPassed).toBe(false);
    expect(f2Verdict.flipFactF2Fired).toBe(true);

    // Non-F2 memory breach (S1a-7 peak > 512 MiB) -> FAIL, Flip Fact F2 does NOT fire
    const memFail = makePassingInputs();
    const nonF2Verdict = evaluateS1aResults({
      ...memFail,
      s1a7Memory: { ...memFail.s1a7Memory, runscPeakMiB: 600 },
    });
    expect(nonF2Verdict.overallPassed).toBe(false);
    expect(nonF2Verdict.flipFactF2Fired).toBe(false);
  });
});
