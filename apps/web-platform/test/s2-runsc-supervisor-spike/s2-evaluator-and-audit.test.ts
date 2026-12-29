/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Offline Unit & Guard 3 Tests:
 * Two-phase S2 evaluator anti-vacuity, fail-closed CLO C2 redaction & canonical
 * SHA-256 serializer, `systemd-scope.ts` builders/parsers, `runsc-pin.ts` guards,
 * `web1-posture-audit.ts`, and Phase-B `cpx32` preflight/CLI contract.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  buildS2OciConfig,
  buildS2RunscArgs,
  EXT4_SUPER_MAGIC,
  validateOciConfigNoDevices,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluateS2Results,
  parseS2CliArgs,
  S2_EXIT_CODES,
  serializeS2ConformanceReport,
  type S2PhaseAMeasurements,
  type S2PhaseBMeasurements,
} from "./s2-evaluator";
import {
  buildSliceSetPropertyArgs,
  buildTransientScopeArgs,
  computeStage2SliceCaps,
  DEFAULT_LOCAL_SLICE,
  parseCgroupEventsMap,
  parseProcCgroupV2Path,
  parseSystemctlKeyValues,
} from "./systemd-scope";
import { EXPECTED_DOCKER_TUPLE_POSTURE, runWeb1PostureAudit } from "./web1-posture-audit";
import { runCpx32SubstratePreflight } from "./run-s2-cpx32-conformance";

const tmpRoots: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tmpRoots.push(dir);
  return dir;
}

afterEach(() => {
  while (tmpRoots.length > 0) {
    const dir = tmpRoots.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

function makePassingPhaseA(): S2PhaseAMeasurements {
  return {
    s2_1: {
      authRejectionsPassed: true,
      authRejectionCasesPassed: 8,
      authRejectionCasesTotal: 8,
      trials: 10,
      bareRunscReadyP95Ms: 280,
      supervisedReadyP95Ms: 410,
      supervisedReadyMaxMs: 620,
      orchestrationDeltaP95Ms: 130,
      stageBreakdownP95Ms: { authMs: 3.2, stateFsyncMs: 1.8, launchMs: 125.0 },
    },
    s2_2: {
      cgroupV2ReadbackVerified: true,
      userControlDirUnchanged: true,
      guestRlimitNprocBlocked: true,
      guestPidsPeak: 64,
      hostCgroupPidsMaxBlocked: true,
      hostPidsMaxEventsDelta: 2,
      oomResultObserved: "oom-kill",
      sliceOomKillDelta: 1,
      swapCurrentBytes: 0,
      watchdogTimedOut: false,
      lingeringScopesAfterExit: 0,
    },
    s2_3: {
      parentDeathReapP95Ms: 210,
      parentDeathReapMaxMs: 350,
      orphanedPidsAfterParentKill: 0,
      orphanedContainersAfterParentKill: 0,
      orphanedScopesAfterParentKill: 0,
      crashReconcileElapsedMs: 480,
      orphansAfterCrashReconcile: 0,
      phantomLaunchingCleaned: true,
      livePeerPreserved: true,
      postReconcileReapMs: 240,
      reapTargetsScopeAndContainer: true,
    },
    s2_4: {
      fsName: "ext4",
      fsMagicHex: "0xef53",
      statfsGuardRejectsTmpfs: true,
      siblingWorkspaceEnoent: true,
      bindIndirectionRejectedBeforeLaunch: true,
      fileCount: 1_050,
      iterations: 5,
      nativeBind: {
        p50Ms: 120,
        p95Ms: 150,
        maxMs: 165,
        ratioVsNativeP95: 1.0,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayNone: {
        p50Ms: 520,
        p95Ms: 620,
        maxMs: 680,
        ratioVsNativeP95: 4.13,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsFalseOverlayNone: {
        p50Ms: 3200,
        p95Ms: 3800,
        maxMs: 4100,
        ratioVsNativeP95: 25.33,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayRootSelf: {
        p50Ms: 540,
        p95Ms: 640,
        maxMs: 700,
        ratioVsNativeP95: 4.27,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayAllMemory: {
        p50Ms: 220,
        p95Ms: 260,
        maxMs: 290,
        ratioVsNativeP95: 1.73,
        hostPersistedMarker: false,
        inSandboxMountObserved: true,
      },
    },
    s2_5: {
      dockerTupleCheckPassed: true,
      dockerTupleCount: 3,
      dockerTuplePostureHash: EXPECTED_DOCKER_TUPLE_POSTURE,
      capAddCountAcrossTuples: 0,
      bootstrapControlsDelivered: true,
      web1Image: "ubuntu-24.04",
      web2Image: "ubuntu-26.04",
    },
    s2_6: {
      prodRuntimeFilesEdited: 0,
      boundaryGuardPassed: true,
      offlineSuiteDurationMs: 2_800,
      adr355RemainsProposed: true,
    },
  };
}

function makePassingPhaseB(): S2PhaseBMeasurements {
  return {
    s2_7: {
      hostClass: "cpx32",
      osVersion: "ubuntu-26.04",
      systemBusScopesVerified: true,
      bindsToKillAllSurvivingPids: 0,
      postRestartStaleRunscDirs: 0,
      ubuntuUsernsRestrictVerified: true,
      s1a2GitCloneRatio: 4.5,
      s1a2GitCloneP95Ms: 920,
      s1a6DirectStreamP50Ms: 3.1,
      s1a6DirectStreamP95Ms: 26.0,
      s1a6DirectStreamDeltaMs: 14.0,
      s1a8ConcurrentCompleted: 4,
      s1a8ConcurrentTotal: 4,
      s1a8CrashesOrOomsOrLeaks: 0,
      s1a8SlowdownRatio: 1.65,
    },
    s2_8: {
      socat: {
        bridgeKind: "socat",
        turnsCompleted: 5,
        totalDeltas: 250,
        droppedDeltas: 0,
        p50Ms: 4.2,
        directP95Ms: 28,
        brokeredP95Ms: 49,
        incP95Ms: 21,
        sampleMemory: false,
        cutShortResetVerified: true,
      },
      udsNative: {
        bridgeKind: "uds-native",
        turnsCompleted: 5,
        totalDeltas: 250,
        droppedDeltas: 0,
        p50Ms: 3.0,
        directP95Ms: 26,
        brokeredP95Ms: 34,
        incP95Ms: 8,
        sampleMemory: false,
        cutShortResetVerified: true,
      },
    },
  };
}

describe("S2 Guard 3 — Two-Phase Evaluator Anti-Vacuity & Fail-Closed CLO C2 Redaction", () => {
  it("Mutation Row 1 (RED): Phase-A 6/6 with phaseB=null returns PHASE-A PASS (never overall PASS)", () => {
    const report = evaluateS2Results({
      runId: "s2-phase-a-test",
      phaseA: makePassingPhaseA(),
      phaseB: null,
    });
    expect(report.verdict).toBe("PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)");
    expect(report.verdict).not.toBe("PASS");
    expect(report.passedGates).toBe(6);
    expect(report.evaluatedGates).toBe(6);
  });

  it("Mutation Row 2 (RED): fails on raised floor, missing readback, or premature live-peer kill", () => {
    const raised = evaluateS2Results({
      runId: "s2-floor-breach",
      phaseA: makePassingPhaseA(),
      phaseB: null,
      expectedFloorOverride: 7,
    });
    expect(raised.verdict).toBe("FAIL");

    const noReadback = makePassingPhaseA();
    const rNoRb = evaluateS2Results({
      runId: "s2-no-rb",
      phaseA: { ...noReadback, s2_2: { ...noReadback.s2_2, cgroupV2ReadbackVerified: false } },
      phaseB: null,
    });
    expect(rNoRb.verdict).toBe("FAIL");

    const killedLive = makePassingPhaseA();
    const rKilled = evaluateS2Results({
      runId: "s2-killed-live",
      phaseA: { ...killedLive, s2_3: { ...killedLive.s2_3, livePeerPreserved: false } },
      phaseB: null,
    });
    expect(rKilled.verdict).toBe("FAIL");
  });

  it("Mutation Row 3 (RED): fails when both S2-8 bridges breach or sampleMemory=true", () => {
    const pb = makePassingPhaseB();
    const bothBreach = evaluateS2Results({
      runId: "s2-both-breach",
      phaseA: makePassingPhaseA(),
      phaseB: {
        ...pb,
        s2_8: {
          ...pb.s2_8,
          udsNative: { ...pb.s2_8.udsNative, brokeredP95Ms: 54, incP95Ms: 18 },
        },
      },
    });
    expect(bothBreach.verdict).toBe("FAIL");

    const memSampled = evaluateS2Results({
      runId: "s2-mem-sampled",
      phaseA: makePassingPhaseA(),
      phaseB: {
        ...pb,
        s2_8: {
          ...pb.s2_8,
          udsNative: { ...pb.s2_8.udsNative, sampleMemory: true },
        },
      },
    });
    expect(memSampled.verdict).toBe("FAIL");
  });

  it("Mutation Row 4 (RED): serializeS2ConformanceReport fails closed on unknown keys, OS username paths, and decoy secrets", () => {
    const clean = evaluateS2Results({
      runId: "s2-clean-redaction",
      phaseA: makePassingPhaseA(),
      phaseB: null,
    });
    const serialized = serializeS2ConformanceReport(clean);
    expect(serialized.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(serialized.canonicalJson).toContain('"schemaVersion":"s2.conformance.v1"');

    // Unknown key rejected by z.strictObject.
    expect(() =>
      serializeS2ConformanceReport({ ...clean, rawStderr: "oops" }),
    ).toThrow();

    // OS home path injected inside a valid string field rejected by recursive walker.
    const withHomePath = {
      ...clean,
      gates: [
        { gate: "S2-1" as const, passed: false, reasons: ["failed at /home/alice/work"] },
        ...clean.gates.slice(1),
      ],
    };
    expect(() => serializeS2ConformanceReport(withHomePath)).toThrow(/linux_home_path/);

    // Decoy Anthropic key constructed dynamically rejected fail-closed.
    const decoyTok = ["sk", "ant", "decoy", "9999"].join("-");
    const withSecret = {
      ...clean,
      gates: [
        { gate: "S2-1" as const, passed: false, reasons: [`leaked ${decoyTok}`] },
        ...clean.gates.slice(1),
      ],
    };
    expect(() => serializeS2ConformanceReport(withSecret)).toThrow(/anthropic_key/);
  });

  it("Mutation Row 5 (Non-canonical must-PASS): passes S2-1..S2-8 when socat breaches but uds-native passes, locking persistentBridgeMandatory=true", () => {
    const report = evaluateS2Results({
      runId: "s2-cpx32-uds-native-win",
      phaseA: makePassingPhaseA(),
      phaseB: makePassingPhaseB(),
    });
    expect(report.verdict).toBe("PASS");
    expect(report.selectedBridge).toBe("uds-native");
    expect(report.persistentBridgeMandatory).toBe(true);
    expect(report.passedGates).toBe(8);
  });
});

describe("S2 Phase 3 — systemd-scope builders, runsc-pin guards, ADR-122 audit, & CLI contract", () => {
  it("always emits --runtime on slice set-property, omits --collect on transient scope, and parses cgroup v2 files", () => {
    const sliceArgs = buildSliceSetPropertyArgs({
      bus: "user",
      slice: DEFAULT_LOCAL_SLICE,
    });
    expect(sliceArgs).toContain("--runtime");
    expect(sliceArgs).toContain("--user");
    expect(sliceArgs).toContain("MemorySwapMax=0");

    const scopeArgs = buildTransientScopeArgs({
      bus: "system",
      unitName: "soleur-sandbox-demo.scope",
      slice: "soleur-sandboxes.slice",
      bindsToService: "soleur-runsc-supervisor.service",
      command: ["/usr/local/bin/runsc", "run", "demo"],
    });
    expect(scopeArgs).not.toContain("--collect");
    expect(scopeArgs.some((a) => a.startsWith("--property=MemoryHigh="))).toBe(false);
    expect(scopeArgs).toContain("--property=OOMPolicy=stop");
    expect(scopeArgs).toContain("--property=BindsTo=soleur-runsc-supervisor.service");

    const stage2 = computeStage2SliceCaps(32 * 1024 * 1024 * 1024);
    expect(stage2.memoryHighBytes).toBeGreaterThan(20 * 1024 * 1024 * 1024);
    expect(stage2.memorySwapMaxBytes).toBe(0);

    expect(parseProcCgroupV2Path("0::/user.slice/soleur-s2-sandboxes.slice/a.scope\n")).toBe(
      "/user.slice/soleur-s2-sandboxes.slice/a.scope",
    );
    expect(parseSystemctlKeyValues("Result=oom-kill\nActiveState=failed\n")).toEqual({
      Result: "oom-kill",
      ActiveState: "failed",
    });
    expect(parseCgroupEventsMap("oom 1\noom_kill 2\n")).toEqual({ oom: 1, oom_kill: 2 });
  });

  it("rejects group/world-writable runsc binary, rbind mounts, host /proc binds, and missing RLIMIT_NPROC", () => {
    const dir = makeTempDir("s2-pin-");
    const fakeBin = path.join(dir, "runsc");
    fs.writeFileSync(fakeBin, "fake-binary", { mode: 0o777 });
    fs.chmodSync(fakeBin, 0o777);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: fakeBin,
        expectedBinarySha256: "0".repeat(64),
        skipExecVersionCheck: true,
      }),
    ).toThrow(/group\/world-writable/);

    const goodCfg = buildS2OciConfig({
      args: ["/bin/true"],
      workspaceHostDir: "/data/tenants/t1/ws1",
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => false,
    });
    expect(() => validateOciConfigNoDevices(goodCfg)).not.toThrow();

    // Mutate to rbind -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        mounts: [
          ...goodCfg.mounts,
          { destination: "/extra", type: "bind", source: "/data/extra", options: ["rbind", "ro", "nodev"] },
        ],
      }),
    ).toThrow(/rbind/);

    // Mutate to host /proc bind -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        mounts: [
          ...goodCfg.mounts,
          { destination: "/hostproc", type: "bind", source: "/proc/1", options: ["bind", "ro", "nodev"] },
        ],
      }),
    ).toThrow(/forbidden/);

    // Mutate to drop RLIMIT_NPROC -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        process: {
          ...goodCfg.process,
          rlimits: [{ type: "RLIMIT_NOFILE", hard: 4096, soft: 4096 }],
        },
      }),
    ).toThrow(/RLIMIT_NPROC/);

    // Global flags precede subcommand.
    const args = buildS2RunscArgs({
      rootDir: "/data/root",
      subcommand: "run",
      subcommandArgs: ["--bundle", "/data/b", "cid"],
    });
    expect(args.indexOf("--network=none")).toBeLessThan(args.indexOf("run"));
    expect(args.indexOf("--host-uds=open")).toBeLessThan(args.indexOf("run"));
  });

  it("audits real apps/web-platform/infra ADR-122 posture (posture=78e61dbd9b8a, 0 --cap-add)", () => {
    const audit = runWeb1PostureAudit();
    expect(audit.passed, audit.failureReasons.join("; ")).toBe(true);
    expect(audit.dockerTupleCheckPassed).toBe(true);
    expect(audit.dockerTupleCount).toBe(3);
    expect(audit.dockerTuplePostureHash).toBe(EXPECTED_DOCKER_TUPLE_POSTURE);
    expect(audit.capAddCountAcrossTuples).toBe(0);
    expect(audit.web1Image).toBe("ubuntu-24.04");
    expect(audit.web2Image).toBe("ubuntu-26.04");
  });

  it("parses CLI args and reports exit-3 substrate missing cleanly in cpx32 preflight", async () => {
    const parsed = parseS2CliArgs([
      "--runsc=/opt/runsc",
      "--bench-dir",
      "/data/bench",
      "--run-id=s2-test-1",
      "--bus=system",
      "--binds-to-service=soleur-runsc-supervisor.service",
    ]);
    expect(parsed.runscPath).toBe("/opt/runsc");
    expect(parsed.benchDir).toBe("/data/bench");
    expect(parsed.bus).toBe("system");
    expect(parsed.bindsToService).toBe("soleur-runsc-supervisor.service");
    expect(S2_EXIT_CODES.SUBSTRATE_UNAVAILABLE).toBe(3);

    const pf = await runCpx32SubstratePreflight({
      runscPath: "/nonexistent/runsc",
      claudeBin: "/nonexistent/claude",
      bus: "user",
    });
    expect(pf.ok).toBe(false);
    expect(pf.missing.some((m) => m.startsWith("runsc:"))).toBe(true);
  });
});
