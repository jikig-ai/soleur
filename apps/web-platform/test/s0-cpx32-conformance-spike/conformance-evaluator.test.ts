/**
 * Offline unit tests for conformance-evaluator.ts and uds-bridge.cjs (Ref #9844, #9859, ADR-355).
 * Runs in < 2 s with zero root/WAN/cloud dependencies.
 */
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  evaluateBundledConformanceReport,
  type BundledConformanceReport,
} from "./conformance-evaluator";

function makePassingReport(): BundledConformanceReport {
  return {
    schemaVersion: "s0.cpx32.bundled.v1",
    runId: "1234567890",
    repoCommitSha: "a".repeat(40),
    preK3sOrderingVerified: true,
    s2PhaseB: {
      systemBusScopeVerified: true,
      memoryHighIsMax: true,
      memoryMaxBytes: 1024 * 1024 * 1024,
      memorySwapMaxZero: true,
      tasksMax: 256,
      dualForkBombContained: true,
      oom256mCleanKill: true,
      bindsToKillAllZeroSurvivingPids: true,
      s0OcEnvelopeMode: "synthetic_s0_oc_rss_envelope",
      s0OcPeakRssMiB: 460.2,
      s0OcSteadyRssMiB: 309.4,
      s0OcOomEvents: 0,
      s0OcSwapBytes: 0,
      nativeGitCloneP50Ms: 180,
      nativeGitCloneP95Ms: 260,
      runscGitCloneP50Ms: 780,
      runscGitCloneP95Ms: 1050,
      hostPersistenceVerified: true,
      concurrentCompleted: 4,
      concurrentOoms: 0,
      concurrentLeaks: 0,
      concurrentDegradationRatio: 1.45,
      streamingSocat: {
        transport: "socat",
        deltasMeasured: 250,
        drops: 0,
        p50Ms: 4.5,
        brokeredP95Ms: 44.0,
        incrementalP95Ms: 16.0,
        cutShortRstPropagated: true,
        sampleMemoryDisabled: true,
      },
      streamingUdsNative: {
        transport: "uds-native",
        deltasMeasured: 250,
        drops: 0,
        p50Ms: 2.1,
        brokeredP95Ms: 14.5,
        incrementalP95Ms: 4.2,
        cutShortRstPropagated: true,
        sampleMemoryDisabled: true,
      },
    },
    s5Nftables: {
      tableCreatedAndFlushed: true,
      blockedImds: true,
      blockedRfc1918: true,
      blockedIpv6LinkLocal: true,
      hostAllowlistedOutputOk: true,
    },
    s6Parity: {
      stage0PreLuksCpx32Parity: true,
      innerBwrapDisabled: true,
      canaryLeaks: 0,
      positiveControlFound: true,
      deviceNodesBlocked: true,
      gitTraversalBlocked: true,
      lingeringResources: 0,
    },
    s0ArmA: {
      arm: "arm_a_bespoke_runsc",
      bringupSeconds: 42,
      coldStartP95Ms: 230,
      coldStartMaxMs: 310,
      orchestrationDeltaMs: 118,
      gitCloneP50Ms: 780,
      gitCloneP95Ms: 1050,
      gitClonePersistenceVerified: true,
      streaming: {
        transport: "uds-native",
        deltasMeasured: 250,
        drops: 0,
        p50Ms: 2.1,
        brokeredP95Ms: 14.5,
        incrementalP95Ms: 4.2,
        cutShortRstPropagated: true,
        sampleMemoryDisabled: true,
      },
      idleControlPlaneRssMiB: 28,
      steadySessionRssMiB: 320,
      concurrentCompleted: 4,
      concurrentOoms: 0,
      concurrentLeaks: 0,
      concurrentDegradationRatio: 1.45,
      zeroSshCompatible: true,
      luksCompatible: true,
      monthlyComputeEur: 29.99,
      estimatedOpsHoursPerMonth: 2.0,
    },
    s0ArmB: {
      arm: "arm_b_k3s_agent_sandbox_gvisor",
      bringupSeconds: 145,
      coldStartP95Ms: 3800,
      coldStartMaxMs: 5200,
      warmPoolP95Ms: 480,
      warmPoolMaxMs: 850,
      gitCloneP50Ms: 820,
      gitCloneP95Ms: 1120,
      gitClonePersistenceVerified: true,
      streaming: {
        transport: "uds-native",
        deltasMeasured: 250,
        drops: 0,
        p50Ms: 2.8,
        brokeredP95Ms: 18.0,
        incrementalP95Ms: 6.1,
        cutShortRstPropagated: true,
        sampleMemoryDisabled: true,
      },
      idleControlPlaneRssMiB: 950,
      steadySessionRssMiB: 360,
      concurrentCompleted: 4,
      concurrentOoms: 0,
      concurrentLeaks: 0,
      concurrentDegradationRatio: 1.65,
      zeroSshCompatible: true,
      luksCompatible: true,
      monthlyComputeEur: 29.99,
      estimatedOpsHoursPerMonth: 3.0,
    },
  };
}

describe("Stage-0 S2/S0 bundled conformance evaluator", () => {
  it("selects Arm A when both arms pass and Arm B lacks >=15% 12m TCO advantage, reporting 8g & 32g densities", () => {
    const res = evaluateBundledConformanceReport(makePassingReport());
    expect(res.overallPassed).toBe(true);
    expect(res.s2_7.passed).toBe(true);
    expect(res.s2_8.passed).toBe(true);
    expect(res.s5.passed).toBe(true);
    expect(res.s6.passed).toBe(true);
    expect(res.armA.allPassed).toBe(true);
    expect(res.armB.allPassed).toBe(true);
    expect(res.selectedArm).toBe("arm_a_bespoke_runsc");
    expect(res.armA.maxSessions8g).toBeGreaterThan(res.armB.maxSessions8g);
    expect(res.armA.maxSessions32g).toBeGreaterThan(res.armB.maxSessions32g);
  });

  it("selects Arm B only when it passes all gates, has >=4 sessions/8g, and achieves >=15% lower 12m TCO", () => {
    const report = makePassingReport();
    const cheaperArmB: BundledConformanceReport = {
      ...report,
      s0ArmA: { ...report.s0ArmA, estimatedOpsHoursPerMonth: 4.0 },
      s0ArmB: { ...report.s0ArmB, estimatedOpsHoursPerMonth: 1.0 },
    };
    const res = evaluateBundledConformanceReport(cheaperArmB);
    expect(res.overallPassed).toBe(true);
    expect(res.selectedArm).toBe("arm_b_k3s_agent_sandbox_gvisor");
  });

  it("disqualifies Arm B when idle control-plane RSS exceeds 2,048 MiB on 8 GiB cpx32", () => {
    const report = makePassingReport();
    const bloatedArmB: BundledConformanceReport = {
      ...report,
      s0ArmB: { ...report.s0ArmB, idleControlPlaneRssMiB: 2200 },
    };
    const res = evaluateBundledConformanceReport(bloatedArmB);
    expect(res.armB.allPassed).toBe(false);
    expect(res.selectedArm).toBe("arm_a_bespoke_runsc");
  });

  it("fails S2-8 when UDS-native bridge exceeds CTO T5 incremental p95 > 15 ms or misses CUT_SHORT RST", () => {
    const report = makePassingReport();
    const slowStream: BundledConformanceReport = {
      ...report,
      s2PhaseB: {
        ...report.s2PhaseB,
        streamingUdsNative: {
          ...report.s2PhaseB.streamingUdsNative,
          incrementalP95Ms: 18.5,
          cutShortRstPropagated: false,
        },
      },
    };
    const res = evaluateBundledConformanceReport(slowStream);
    expect(res.s2_8.passed).toBe(false);
    expect(res.overallPassed).toBe(false);
  });

  it("fails S2-7 if pre-k3s ordering is violated or memoryHighIsMax is false", () => {
    const report = makePassingReport();
    const badOrder: BundledConformanceReport = {
      ...report,
      preK3sOrderingVerified: false,
      s2PhaseB: { ...report.s2PhaseB, memoryHighIsMax: false },
    };
    const res = evaluateBundledConformanceReport(badOrder);
    expect(res.s2_7.passed).toBe(false);
    expect(res.s2_7.reasons).toContain("pre_k3s_ordering_not_verified");
    expect(res.s2_7.reasons).toContain("memory_high_not_max");
  });

  it("fails S2-7 if S0-OC RSS envelope falls below 460.2 MiB peak / 309.4 MiB steady floor", () => {
    const report = makePassingReport();
    const vacuousRss: BundledConformanceReport = {
      ...report,
      s2PhaseB: {
        ...report.s2PhaseB,
        s0OcPeakRssMiB: 1,
        s0OcSteadyRssMiB: 1,
      },
    };
    const res = evaluateBundledConformanceReport(vacuousRss);
    expect(res.s2_7.passed).toBe(false);
    expect(res.s2_7.reasons.some((r) => r.startsWith("s0_oc_peak_below_envelope="))).toBe(true);
    expect(res.s2_7.reasons.some((r) => r.startsWith("s0_oc_steady_below_envelope="))).toBe(true);
    expect(res.overallPassed).toBe(false);
  });

  it("rejects swapped s0ArmA and s0ArmB arm identifiers at Zod schema validation", () => {
    const report = makePassingReport();
    const swapped = {
      ...report,
      s0ArmA: { ...report.s0ArmA, arm: "arm_b_k3s_agent_sandbox_gvisor" },
      s0ArmB: { ...report.s0ArmB, arm: "arm_a_bespoke_runsc" },
    } as unknown as BundledConformanceReport;
    expect(() => evaluateBundledConformanceReport(swapped)).toThrow();
  });
});

describe("uds-bridge.cjs streaming & CUT_SHORT TCP RST fidelity", () => {
  it("streams SSE chunks, propagates CUT_SHORT RST, releases upstream on mid-stream disconnect, returns 502 on down upstream, and closes cleanly under active connections", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s0-uds-bridge-"));
    const sockPath = path.join(tmpDir, "model.sock");
    type BridgeFactory = (opts: { socketPath: string; listenPort?: number }) => {
      start: () => Promise<{ host: string; port: number }>;
      close: () => Promise<void>;
    };
    const bridgeMod = (await import("./uds-bridge.cjs")) as {
      createUdsStreamingBridge?: BridgeFactory;
      default?: { createUdsStreamingBridge?: BridgeFactory };
    };
    const createUdsStreamingBridge =
      bridgeMod.createUdsStreamingBridge ?? bridgeMod.default?.createUdsStreamingBridge;
    if (!createUdsStreamingBridge) {
      throw new Error("createUdsStreamingBridge export missing from uds-bridge.cjs");
    }

    let midStreamUpstreamClosed = false;
    let resolveMidStreamClosed: (() => void) | null = null;
    const midStreamClosedPromise = new Promise<void>((r) => {
      resolveMidStreamClosed = r;
    });

    const upstream = http.createServer((req, res) => {
      if (req.url === "/cut-short") {
        res.writeHead(200, { "content-type": "text/event-stream" });
        res.write("data: chunk-1\n\n");
        setTimeout(() => {
          res.socket?.destroy();
        }, 15);
        return;
      }
      if (req.url === "/slow-stream") {
        res.writeHead(200, { "content-type": "text/event-stream" });
        res.write("data: tick-0\n\n");
        res.on("close", () => {
          midStreamUpstreamClosed = true;
          resolveMidStreamClosed?.();
        });
        return;
      }
      if (req.url === "/hold-open") {
        res.writeHead(200, { "content-type": "text/event-stream" });
        res.write("data: open\n\n");
        return;
      }
      res.writeHead(200, { "content-type": "text/event-stream" });
      res.write("data: delta-1\n\n");
      res.write("data: delta-2\n\n");
      res.end();
    });

    await new Promise<void>((resolve) => upstream.listen(sockPath, resolve));
    const bridge = createUdsStreamingBridge({ socketPath: sockPath, listenPort: 0 });
    const { host, port } = await bridge.start();

    try {
      // 1. Clean SSE streaming turn (with explicit req error handler)
      const body = await new Promise<string>((resolve, reject) => {
        const req = http.get({ host, port, path: "/stream" }, (res) => {
          let buf = "";
          res.on("data", (d) => {
            buf += String(d);
          });
          res.on("end", () => resolve(buf));
          res.on("error", reject);
        });
        req.on("error", reject);
      });
      expect(body).toContain("data: delta-1");
      expect(body).toContain("data: delta-2");

      // 2. Real CUT_SHORT premature upstream socket destroy -> downstream reset/aborted
      const cutShortOutcome = await new Promise<"aborted_or_reset" | "clean_end">((resolve) => {
        const req = http.get({ host, port, path: "/cut-short" }, (res) => {
          res.on("data", () => {});
          res.on("aborted", () => resolve("aborted_or_reset"));
          res.on("error", () => resolve("aborted_or_reset"));
          res.on("end", () => resolve("clean_end"));
        });
        req.on("error", () => resolve("aborted_or_reset"));
      });
      expect(cutShortOutcome).toBe("aborted_or_reset");

      // 3. Mid-stream GET client disconnect releases upstream request promptly
      await new Promise<void>((resolve, reject) => {
        const req = http.get({ host, port, path: "/slow-stream" }, (res) => {
          res.once("data", () => {
            req.destroy();
            resolve();
          });
        });
        req.on("error", (err) => {
          if ((err as NodeJS.ErrnoException).code === "ECONNRESET") resolve();
          else reject(err);
        });
      });
      await Promise.race([
        midStreamClosedPromise,
        new Promise<never>((_, reject) =>
          setTimeout(() => reject(new Error("upstream did not close after client disconnect")), 1500),
        ),
      ]);
      expect(midStreamUpstreamClosed).toBe(true);

      // 4. Bounded close() under active streaming connection
      const activeReq = http.get({ host, port, path: "/hold-open" }, (res) => {
        res.on("data", () => {});
        res.on("error", () => {});
      });
      activeReq.on("error", () => {});
      await new Promise((r) => setTimeout(r, 30));
      const tClose = Date.now();
      await bridge.close();
      expect(Date.now() - tClose).toBeLessThan(1500);
      activeReq.destroy();

      // 5. Upstream down returns HTTP 502
      const deadBridge = createUdsStreamingBridge({
        socketPath: path.join(tmpDir, "missing.sock"),
        listenPort: 0,
      });
      const deadAddr = await deadBridge.start();
      try {
        const status = await new Promise<number>((resolve, reject) => {
          const req = http.get({ host: deadAddr.host, port: deadAddr.port, path: "/stream" }, (res) => {
            res.resume();
            resolve(res.statusCode ?? 0);
          });
          req.on("error", reject);
        });
        expect(status).toBe(502);
      } finally {
        await deadBridge.close();
      }
    } finally {
      await new Promise<void>((resolve) => upstream.close(() => resolve()));
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});
