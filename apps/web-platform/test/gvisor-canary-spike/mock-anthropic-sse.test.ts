/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Offline Unit Suite for
 * Synthetic Anthropic Messages SSE Mock Server, Fixtures, Memory Accounting,
 * & CTO T1/T2/T3 Threshold Evaluator.
 *
 * Always-on, 100% offline, zero `runsc` binary dependency, finishes in < 3 s.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import zlib from "node:zlib";
import { describe, expect, it } from "vitest";
import { startMockAnthropicSseServer, SYNTHETIC_DECOY_API_KEY } from "./mock-anthropic-sse";
import { accumulateTreeMemory, parseProcStatusMemoryKiB } from "./runsc-runner";
import {
  buildSyntheticTgz,
  computeLatencySummary,
  createOfflineNpmFixture,
  createRepresentativeBareGitFixture,
  evaluateS1aAmendedResults,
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

      // Simulate claude stream-json emitting stream_event deltas + end-of-turn assistant summary.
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

  it("rejects non-decoy x-api-key (403) and oversized bodies > 1 MiB (413)", async () => {
    const srv = await startMockAnthropicSseServer("streaming_delta", {
      deltaCount: 2,
      deltaIntervalMs: 0,
    });
    try {
      const realKeyAttempt = await fetch(`${srv.baseUrl}/v1/messages`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": "sk-ant-not-the-decoy-key",
        },
        body: JSON.stringify({ model: "claude-sonnet-4-6", messages: [] }),
      });
      expect(realKeyAttempt.status).toBe(403);

      const hugeBody = "x".repeat(1024 * 1024 + 64);
      const tooBig = await fetch(`${srv.baseUrl}/v1/messages`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": SYNTHETIC_DECOY_API_KEY,
        },
        body: hugeBody,
      });
      expect(tooBig.status).toBe(413);
    } finally {
      await srv.close();
    }
  });

  it("closes promptly (< 500 ms) without deadlocking when a client is mid-stream", async () => {
    const srv = await startMockAnthropicSseServer("streaming_delta", {
      deltaCount: 20,
      deltaIntervalMs: 250,
    });
    const controller = new AbortController();
    const fetchPromise = fetch(`${srv.baseUrl}/v1/messages`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-api-key": SYNTHETIC_DECOY_API_KEY,
      },
      body: JSON.stringify({ model: "claude-sonnet-4-6", stream: true, messages: [] }),
      signal: controller.signal,
    }).catch(() => null);

    // Wait briefly so the server enters the paced delta loop, then close server mid-stream.
    await new Promise((r) => setTimeout(r, 40));
    const t0 = Date.now();
    await srv.close();
    const closeElapsedMs = Date.now() - t0;
    controller.abort();
    await fetchPromise;
    expect(closeElapsedMs).toBeLessThan(500);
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

describe("S1a fixtures, memory accumulator, & CTO T1/T2/T3 threshold evaluator", () => {
  it("parses /proc/<pid>/status and accumulates systrap stub memory order-independently without memfd double-counting", () => {
    const sentryStatus =
      "Name:\tgvisor_sentry\nPPid:\t100\nVmHWM:\t  131072 kB\nVmRSS:\t  100000 kB\nRssAnon:\t  10000 kB\nRssFile:\t   2000 kB\nRssShmem:\t  88000 kB\n";
    const stubStatus =
      "Name:\tgvisor_sentry\nPPid:\t101\nVmHWM:\t  120000 kB\nVmRSS:\t   92000 kB\nRssAnon:\t   1000 kB\nRssFile:\t   5000 kB\nRssShmem:\t  86000 kB\n";
    const goferStatus =
      "Name:\trunsc-gofer\nPPid:\t100\nVmHWM:\t   20000 kB\nVmRSS:\t   15000 kB\nRssAnon:\t   7000 kB\nRssFile:\t   8000 kB\nRssShmem:\t      0 kB\n";

    expect(parseProcStatusMemoryKiB(sentryStatus)).toEqual({
      name: "gvisor_sentry",
      rssKiB: 100000,
      hwmKiB: 131072,
      rssAnonKiB: 10000,
      rssFileKiB: 2000,
      rssShmemKiB: 88000,
    });

    const statusCache = new Map<number, string>([
      [101, sentryStatus],
      [102, stubStatus],
      [103, goferStatus],
    ]);
    const exeKeys = new Map<number, string>([
      [101, "/usr/local/bin/runsc"],
      [102, "/usr/local/bin/runsc"],
      [103, "/usr/local/bin/runsc-gofer"],
    ]);

    // PID 999 missing from statusCache must not increment processCount.
    const fwd = accumulateTreeMemory([101, 102, 103, 999], statusCache, exeKeys);
    const rev = accumulateTreeMemory([103, 102, 101, 999], statusCache, exeKeys);
    expect(fwd).toEqual(rev);
    expect(fwd.processCount).toBe(3);
    // sum(RssAnon) = 10000 + 1000 + 7000 = 18000
    // sum(max RssFile per exe) = max(2000, 5000) + 8000 = 13000
    // max(RssShmem) = max(88000, 86000, 0) = 88000
    // effectiveMemKiB = 18000 + 13000 + 88000 = 119000
    expect(fwd.effectiveMemKiB).toBe(119000);
    expect(fwd.totalRssKiB).toBe(207000);
  });

  it("builds valid ustar tarballs, enforces 100-byte name limit, and builds offline git & npm fixtures", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-fix-unit-"));
    try {
      const content = "module.exports = 42;\n";
      const tgz = buildSyntheticTgz([{ name: "package/index.js", content }]);
      const tar = zlib.gunzipSync(tgz);
      expect(tar.subarray(257, 262).toString("ascii")).toBe("ustar");
      expect(tar.subarray(0, 16).toString("utf8")).toBe("package/index.js");
      expect(tar.subarray(512, 512 + content.length).toString("utf8")).toBe(content);

      // Verify POSIX ustar header checksum matches stored octal checksum.
      const storedOctal = tar.subarray(148, 154).toString("ascii").trim();
      let recomputed = 0;
      for (let i = 0; i < 512; i += 1) {
        recomputed += i >= 148 && i < 156 ? 0x20 : tar[i];
      }
      expect(Number.parseInt(storedOctal, 8)).toBe(recomputed);

      // > 100 UTF-8 byte entry name must fail closed with RangeError.
      expect(() =>
        buildSyntheticTgz([{ name: `package/${"a".repeat(95)}.js`, content: "x" }]),
      ).toThrow(RangeError);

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

  it("evaluates CTO T1/T2/T3 pass, Flip Fact F2 triggers, tight-margin warnings, gofer eligibility, and sample-count floors", () => {
    const summary = computeLatencySummary([10, 20, 30, 40, 50, 60, 70, 80, 90, 100]);
    expect(summary.p50Ms).toBe(50);
    expect(summary.p95Ms).toBe(100);

    const passVerdict = evaluateS1aResults(makePassingInputs());
    expect(passVerdict.overallPassed).toBe(true);
    expect(passVerdict.flipFactF2Fired).toBe(false);
    expect(passVerdict.goferDefaultEligible).toBe(true);
    expect(passVerdict.tightMarginCriteria).toEqual([]);

    // File-I/O breach (S1a-4 > 10x) -> FAIL + Flip Fact F2 FIRES + gofer ineligible when slow
    const ioFail = makePassingInputs();
    const f2Verdict = evaluateS1aResults({
      ...ioFail,
      s1a4OpenCloseIo: {
        ...ioFail.s1a4OpenCloseIo,
        runscDirectfs: { count: 5, minMs: 1400, p50Ms: 1500, p95Ms: 1600, maxMs: 1700, meanMs: 1520 },
        runscGofer: { count: 5, minMs: 2400, p50Ms: 2500, p95Ms: 2600, maxMs: 2700, meanMs: 2520 },
      },
    });
    expect(f2Verdict.overallPassed).toBe(false);
    expect(f2Verdict.flipFactF2Fired).toBe(true);
    expect(f2Verdict.goferDefaultEligible).toBe(false);

    // S1a-9 syscall compat breach -> FAIL + Flip Fact F2 FIRES
    const s1a9Fail = evaluateS1aResults({
      ...makePassingInputs(),
      s1a9SyscallCompat: { isGvisorKernel: true, unhandledEnosysCount: 1, allWorkloadsPassed: true },
    });
    expect(s1a9Fail.overallPassed).toBe(false);
    expect(s1a9Fail.flipFactF2Fired).toBe(true);

    // S1a-10 security pin fail -> hard FAIL, non-F2
    const s1a10Fail = evaluateS1aResults({
      ...makePassingInputs(),
      s1a10SecurityPin: { ...makePassingInputs().s1a10SecurityPin, sha256Verified: false },
    });
    expect(s1a10Fail.overallPassed).toBe(false);
    expect(s1a10Fail.flipFactF2Fired).toBe(false);

    // Non-F2 memory breach (S1a-7 peak > 512 MiB or zero bare memory) -> FAIL, non-F2
    const memFail = evaluateS1aResults({
      ...makePassingInputs(),
      s1a7Memory: { ...makePassingInputs().s1a7Memory, runscPeakMiB: 600 },
    });
    expect(memFail.overallPassed).toBe(false);
    expect(memFail.flipFactF2Fired).toBe(false);

    const zeroMemFail = evaluateS1aResults({
      ...makePassingInputs(),
      s1a7Memory: { ...makePassingInputs().s1a7Memory, barePeakMiB: 0 },
    });
    expect(zeroMemFail.criteria.find((c) => c.id === "S1a-7")?.passed).toBe(false);

    // Bare sample count below floor (S1a-2 bare.count < 5) must fail S1a-2
    const bareFloorFail = evaluateS1aResults({
      ...makePassingInputs(),
      s1a2GitClone: {
        ...makePassingInputs().s1a2GitClone,
        bare: { count: 2, minMs: 200, p50Ms: 250, p95Ms: 300, maxMs: 310, meanMs: 255 },
      },
    });
    expect(bareFloorFail.criteria.find((c) => c.id === "S1a-2")?.passed).toBe(false);

    // Tight margin (< 20% headroom on S1a-1 p95 = 1300 ms <= 1500 ms) flags tightMarginCriteria
    const tightVerdict = evaluateS1aResults({
      ...makePassingInputs(),
      s1a1ColdStart: {
        ...makePassingInputs().s1a1ColdStart,
        runscDirectfs: { count: 10, minMs: 1100, p50Ms: 1200, p95Ms: 1300, maxMs: 1400, meanMs: 1210 },
      },
    });
    expect(tightVerdict.overallPassed).toBe(true);
    expect(tightVerdict.tightMarginCriteria).toContain("S1a-1");
  });

  it("evaluates CTO R1 amended S1a thresholds while preserving historical evaluateS1aResults FAIL verdict", () => {
    // Recorded 2026-12-26 S1a measurements (verbatim from s1a-gvisor-canary-spike-results.md §2)
    const recordedS1a: S1aMeasuredInputs = {
      ...makePassingInputs(),
      s1a2GitClone: {
        bare: { count: 5, minMs: 70.0, p50Ms: 70.0, p95Ms: 182.9, maxMs: 182.9, meanMs: 109.0 },
        runscDirectfs: { count: 5, minMs: 865.7, p50Ms: 865.7, p95Ms: 976.2, maxMs: 976.2, meanMs: 881.3 },
        runscGofer: { count: 5, minMs: 2912.6, p50Ms: 2912.6, p95Ms: 5213.9, maxMs: 5213.9, meanMs: 3253.1 },
      },
      s1a6StreamingDelta: {
        bare: { count: 250, minMs: 0, p50Ms: 1.0, p95Ms: 5.0, maxMs: 38.0, meanMs: 1.69 },
        runscDirectfs: { count: 250, minMs: 1.0, p50Ms: 2.0, p95Ms: 39.0, maxMs: 74.0, meanMs: 7.78 },
      },
    };

    // Historical evaluator MUST still record FAIL (8/10) with Flip Fact F2 fired
    const historical = evaluateS1aResults(recordedS1a);
    expect(historical.overallPassed).toBe(false);
    expect(historical.flipFactF2Fired).toBe(true);
    expect(historical.criteria.filter((c) => c.passed).length).toBe(8);

    // CTO R1 amended evaluator marks the identical recorded measurements PASS (10/10)
    // and keeps --directfs=false permanently ineligible
    const amended = evaluateS1aAmendedResults(recordedS1a);
    expect(amended.overallPassed).toBe(true);
    expect(amended.flipFactF2Fired).toBe(false);
    expect(amended.directfsFalseEligible).toBe(false);
    expect(amended.criteria.filter((c) => c.passed).length).toBe(10);

    // Amended S1a-2 rejects ratio > 6.0x OR p95 > 2,000 ms
    const gitRatioBreach = evaluateS1aAmendedResults({
      ...recordedS1a,
      s1a2GitClone: {
        ...recordedS1a.s1a2GitClone,
        runscDirectfs: { count: 5, minMs: 1000, p50Ms: 1100, p95Ms: 1150, maxMs: 1200, meanMs: 1090 },
      },
    });
    expect(gitRatioBreach.overallPassed).toBe(false);
    expect(gitRatioBreach.criteria.find((c) => c.id === "S1a-2")?.passed).toBe(false);

    const gitAbsBreach = evaluateS1aAmendedResults({
      ...recordedS1a,
      s1a2GitClone: {
        bare: { count: 5, minMs: 400, p50Ms: 450, p95Ms: 500, maxMs: 510, meanMs: 450 },
        runscDirectfs: { count: 5, minMs: 1900, p50Ms: 2050, p95Ms: 2100, maxMs: 2200, meanMs: 2040 },
        runscGofer: recordedS1a.s1a2GitClone.runscGofer,
      },
    });
    expect(gitAbsBreach.overallPassed).toBe(false);
    expect(gitAbsBreach.criteria.find((c) => c.id === "S1a-2")?.passed).toBe(false);

    // Amended S1a-6 rejects p50 > 5 ms, total p95 > 50 ms, OR delta p95 > 40 ms
    const p50Breach = evaluateS1aAmendedResults({
      ...recordedS1a,
      s1a6StreamingDelta: {
        bare: recordedS1a.s1a6StreamingDelta.bare,
        runscDirectfs: { count: 250, minMs: 2, p50Ms: 6, p95Ms: 39, maxMs: 50, meanMs: 10 },
      },
    });
    expect(p50Breach.criteria.find((c) => c.id === "S1a-6")?.passed).toBe(false);

    const deltaBreach = evaluateS1aAmendedResults({
      ...recordedS1a,
      s1a6StreamingDelta: {
        bare: recordedS1a.s1a6StreamingDelta.bare,
        runscDirectfs: { count: 250, minMs: 1, p50Ms: 2, p95Ms: 46, maxMs: 60, meanMs: 8 },
      },
    });
    expect(deltaBreach.criteria.find((c) => c.id === "S1a-6")?.passed).toBe(false);

    const totalBreach = evaluateS1aAmendedResults({
      ...recordedS1a,
      s1a6StreamingDelta: {
        bare: { count: 250, minMs: 5, p50Ms: 10, p95Ms: 20, maxMs: 30, meanMs: 11 },
        runscDirectfs: { count: 250, minMs: 1, p50Ms: 2, p95Ms: 51, maxMs: 65, meanMs: 10 },
      },
    });
    expect(totalBreach.criteria.find((c) => c.id === "S1a-6")?.passed).toBe(false);
  });
});
