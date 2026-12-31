/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Offline Unit & Guard 3 Tests:
 * Two-phase S2 evaluator anti-vacuity, fail-closed CLO C2 redaction & canonical
 * SHA-256 serializer, `systemd-scope.ts` builders/parsers, `runsc-pin.ts` guards,
 * `web1-posture-audit.ts`, and Phase-B `cpx32` preflight/CLI contract.
 */
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  buildS2OciConfig,
  buildS2RunscArgs,
  collectNodeExtraRoBinds,
  EXT4_SUPER_MAGIC,
  materializeS2OciBundle,
  validateOciConfigNoDevices,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluateS2Results,
  parseS2CliArgs,
  S2_EXIT_CODES,
  serializeS2ConformanceReport,
  stringifyCanonicalJson,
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
import { EXPECTED_DOCKER_TUPLE_POSTURE, ROOT_HELPER_RIGHTS, runWeb1PostureAudit } from "./web1-posture-audit";
import {
  runCpx32SubstratePreflight,
  runPersistentBridgeStreamingProbe,
  S2_BRIDGE_PROBE_SCHEMA_VERSION,
  serializeBridgeProbeReport,
} from "./run-s2-cpx32-conformance";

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
        ratioVsNativeP50: 1.0,
        ratioVsNativeP95: 1.0,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayNone: {
        p50Ms: 520,
        p95Ms: 620,
        maxMs: 680,
        ratioVsNativeP50: 4.33,
        ratioVsNativeP95: 4.13,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsFalseOverlayNone: {
        p50Ms: 3200,
        p95Ms: 3800,
        maxMs: 4100,
        ratioVsNativeP50: 26.67,
        ratioVsNativeP95: 25.33,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayRootSelf: {
        p50Ms: 540,
        p95Ms: 640,
        maxMs: 700,
        ratioVsNativeP50: 4.5,
        ratioVsNativeP95: 4.27,
        hostPersistedMarker: true,
        inSandboxMountObserved: true,
      },
      directfsTrueOverlayAllMemory: {
        p50Ms: 220,
        p95Ms: 260,
        maxMs: 290,
        ratioVsNativeP50: 1.83,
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
      verdict: "FAIL" as const,
      passedGates: 5,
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
      verdict: "FAIL" as const,
      passedGates: 5,
      gates: [
        { gate: "S2-1" as const, passed: false, reasons: [`leaked ${decoyTok}`] },
        ...clean.gates.slice(1),
      ],
    };
    expect(() => serializeS2ConformanceReport(withSecret)).toThrow(/anthropic_key/);

    // Control characters, IPv4 addresses, Doppler tokens, and AWS keys rejected fail-closed.
    for (const [label, payload] of [
      ["control_or_line_sep", "line1\nforged-json"],
      ["ipv4_address", "host 10.0.1.5 failed"],
      ["doppler_token", ["dp", "st", "prd", "abc12345"].join(".")],
      ["aws_access_key", `AKIA${"0".repeat(16)}`],
    ] as const) {
      const bad = {
        ...clean,
        verdict: "FAIL" as const,
        passedGates: 5,
        gates: [
          { gate: "S2-1" as const, passed: false, reasons: [payload] },
          ...clean.gates.slice(1),
        ],
      };
      expect(() => serializeS2ConformanceReport(bad), label).toThrow(new RegExp(label));
    }

    // Cross-field CTO T3 schema invariants: Phase-A cannot forge verdict="PASS", mismatched counts rejected.
    expect(() => serializeS2ConformanceReport({ ...clean, verdict: "PASS" })).toThrow();
    expect(() => serializeS2ConformanceReport({ ...clean, passedGates: 5 })).toThrow();
    expect(() =>
      serializeS2ConformanceReport({
        ...clean,
        gates: [...clean.gates.slice(0, 5), clean.gates[0]],
      }),
    ).toThrow(/Duplicate gate/);

    // Canonical SHA-256 determinism: reordered gates produce identical canonical JSON & SHA-256.
    const reversed = serializeS2ConformanceReport({
      ...clean,
      gates: [...clean.gates].reverse(),
    });
    expect(reversed.canonicalJson).toBe(serialized.canonicalJson);
    expect(reversed.sha256).toBe(serialized.sha256);

    // RAM-backed fsName rejected in S2-4 evaluation.
    const tmpfsA = makePassingPhaseA();
    const tmpfsReport = evaluateS2Results({
      runId: "s2-tmpfs-fail",
      phaseA: { ...tmpfsA, s2_4: { ...tmpfsA.s2_4, fsName: "tmpfs" } },
      phaseB: null,
    });
    expect(tmpfsReport.verdict).toBe("FAIL");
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
    expect(sliceArgs).toContain("MemoryHigh=infinity");
    expect(sliceArgs).toContain("MemorySwapMax=0");

    const scopeArgs = buildTransientScopeArgs({
      bus: "system",
      unitName: "soleur-sandbox-demo.scope",
      slice: "soleur-sandboxes.slice",
      caps: { memoryHighBytes: undefined },
      bindsToService: "soleur-runsc-supervisor.service",
      command: ["/usr/local/bin/runsc", "run", "demo"],
    });
    expect(scopeArgs).not.toContain("--collect");
    expect(scopeArgs.some((a) => a.startsWith("--property=MemoryHigh="))).toBe(false);
    expect(scopeArgs).toContain("--property=OOMPolicy=stop");
    expect(scopeArgs).toContain("--property=BindsTo=soleur-runsc-supervisor.service");

    const stage2 = computeStage2SliceCaps(32 * 1024 * 1024 * 1024);
    expect(stage2.memoryHighBytes).toBeNull();
    expect(stage2.memoryMaxBytes).toBeGreaterThan(20 * 1024 * 1024 * 1024);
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

  it("verifies pinned runsc + gvisor_sentry SHA-256 and rejects writable binaries, symlinks, namespace paths, duplicate RLIMIT_NPROC, rbind, and host /proc binds", () => {
    const dir = makeTempDir("s2-pin-");
    fs.chmodSync(dir, 0o755);
    const fakeBin = path.join(dir, "runsc");
    const sentryDir = path.join(dir, "gvisor-bin");
    fs.mkdirSync(sentryDir, { mode: 0o755 });
    const fakeSentry = path.join(sentryDir, "gvisor_sentry");
    fs.writeFileSync(fakeBin, "fake-runsc-binary", { mode: 0o755 });
    fs.writeFileSync(fakeSentry, "fake-sentry-binary", { mode: 0o755 });
    const binSha = createHash("sha256").update("fake-runsc-binary").digest("hex");
    const sentrySha = createHash("sha256").update("fake-sentry-binary").digest("hex");

    // Positive verification passes when both runsc & gvisor_sentry SHA-256 match and modes are non-writable.
    const verified = verifyInstalledRunscBinary({
      binaryPath: fakeBin,
      expectedBinarySha256: binSha,
      expectedSentrySha256: sentrySha,
      skipExecVersionCheck: true,
    });
    expect(verified.pinVerified).toBe(true);
    expect(verified.sentrySiblingVerified).toBe(true);

    // Mismatched gvisor_sentry SHA-256 fails closed.
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: fakeBin,
        expectedBinarySha256: binSha,
        expectedSentrySha256: "f".repeat(64),
        skipExecVersionCheck: true,
      }),
    ).toThrow(/gvisor_sentry/);

    // Symlink runsc binary rejected via O_NOFOLLOW.
    const symBin = path.join(dir, "runsc-link");
    fs.symlinkSync(fakeBin, symBin);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: symBin,
        expectedBinarySha256: binSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/non-symlink/);

    // Group/world-writable binary rejected.
    fs.chmodSync(fakeBin, 0o777);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: fakeBin,
        expectedBinarySha256: binSha,
        expectedSentrySha256: sentrySha,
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

    // Mutate to namespace path escape -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        linux: {
          ...goodCfg.linux,
          namespaces: goodCfg.linux.namespaces.map((ns) =>
            ns.type === "network" ? { type: "network", path: "/proc/1/ns/net" } : ns,
          ),
        },
      }),
    ).toThrow(/external namespace path/);

    // Mutate to duplicate RLIMIT_NPROC or soft > hard -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        process: {
          ...goodCfg.process,
          rlimits: [
            ...goodCfg.process.rlimits,
            { type: "RLIMIT_NPROC", hard: 256, soft: 256 },
          ],
        },
      }),
    ).toThrow(/exactly one RLIMIT_NPROC/);
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        process: {
          ...goodCfg.process,
          rlimits: [{ type: "RLIMIT_NPROC", hard: 128, soft: 256 }],
        },
      }),
    ).toThrow(/RLIMIT_NPROC/);

    // Mutate to rbind -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        mounts: [
          ...goodCfg.mounts,
          { destination: "/extra", type: "bind", source: "/data/extra", options: ["rbind", "ro", "nodev", "nosuid"] },
        ],
      }),
    ).toThrow(/rbind/);

    // Mutate to duplicate mount destination -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        mounts: [
          ...goodCfg.mounts,
          { destination: "/workspace", type: "bind", source: "/data/other", options: ["bind", "ro", "nodev", "nosuid"] },
        ],
      }),
    ).toThrow(/duplicate mount destination/);

    // Mutate to host /proc bind -> rejected.
    expect(() =>
      validateOciConfigNoDevices({
        ...goodCfg,
        mounts: [
          ...goodCfg.mounts,
          { destination: "/hostproc", type: "bind", source: "/proc/1", options: ["bind", "ro", "nodev", "nosuid"] },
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

    // collectNodeExtraRoBinds refuses broad shared roots ($HOME, $HOME/.local, /opt) and returns only the binary.
    expect(collectNodeExtraRoBinds("/home/alice/bin/node", "/home/alice")).toEqual([
      "/home/alice/bin/node",
    ]);
    expect(collectNodeExtraRoBinds("/home/alice/.local/bin/node", "/home/alice")).toEqual([
      "/home/alice/.local/bin/node",
    ]);
    expect(collectNodeExtraRoBinds("/opt/bin/node", "/home/alice")).toEqual(["/opt/bin/node"]);
    expect(
      collectNodeExtraRoBinds("/home/alice/.local/share/mise/installs/node/26.15.1/bin/node", "/home/alice"),
    ).toEqual(["/home/alice/.local/share/mise/installs/node/26.15.1"]);

    // materializeS2OciBundle positive control: real workspace succeeds and writes canonicalized bind source.
    const okBundleDir = makeTempDir("s2-bundle-ok-");
    const okWorkspace = path.join(makeTempDir("s2-bundle-ws-"), "ws1");
    fs.mkdirSync(okWorkspace, { recursive: true });
    const okCfg = buildS2OciConfig({
      args: ["/bin/true"],
      workspaceHostDir: okWorkspace,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => false,
    });
    const configPath = materializeS2OciBundle(okBundleDir, okCfg);
    expect(fs.existsSync(configPath)).toBe(true);
    expect(fs.readFileSync(configPath, "utf8")).toContain(fs.realpathSync(okWorkspace));

    // materializeS2OciBundle fails closed on missing bind source and dangling symlink bind source.
    const missingBundleDir = makeTempDir("s2-bundle-missing-");
    const missingCfg = buildS2OciConfig({
      args: ["/bin/true"],
      workspaceHostDir: path.join(missingBundleDir, "does-not-exist"),
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => false,
    });
    expect(() => materializeS2OciBundle(missingBundleDir, missingCfg)).toThrow(
      /bind source missing, dangling symlink, or unreadable/,
    );
    const danglingBundleDir = makeTempDir("s2-bundle-dangling-");
    const danglingSrc = path.join(danglingBundleDir, "dangling-ws");
    fs.symlinkSync(path.join(danglingBundleDir, "no-target"), danglingSrc);
    const danglingCfg = buildS2OciConfig({
      args: ["/bin/true"],
      workspaceHostDir: danglingSrc,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => false,
    });
    expect(() => materializeS2OciBundle(danglingBundleDir, danglingCfg)).toThrow(
      /bind source missing, dangling symlink, or unreadable/,
    );
  });

  it("audits real apps/web-platform/infra ADR-122 posture (posture=78e61dbd9b8a, 0 --cap-add) and fails on single-fault mutations from a passing fixture", () => {
    const audit = runWeb1PostureAudit();
    expect(audit.passed, audit.failureReasons.join("; ")).toBe(true);
    expect(audit.dockerTupleCheckPassed).toBe(true);
    expect(audit.dockerTupleCount).toBe(3);
    expect(audit.dockerTuplePostureHash).toBe(EXPECTED_DOCKER_TUPLE_POSTURE);
    expect(audit.capAddCountAcrossTuples).toBe(0);
    expect(audit.web1Image).toBe("ubuntu-24.04");
    expect(audit.web2Image).toBe("ubuntu-26.04");

    // Passing synthetic baseline fixture, then mutate one fault at a time.
    const makePassingFakeApp = (): string => {
      const fakeApp = makeTempDir("s2-infra-base-");
      const fakeInfra = path.join(fakeApp, "infra");
      fs.mkdirSync(path.join(fakeInfra, "lib"), { recursive: true });
      fs.writeFileSync(
        path.join(fakeInfra, "lib", "docker-run-tuple.py"),
        `print("docker-run-tuple:ok tuples=3 posture=${EXPECTED_DOCKER_TUPLE_POSTURE}")\n`,
        "utf8",
      );
      fs.writeFileSync(path.join(fakeInfra, "ci-deploy.sh"), "docker run app\n", "utf8");
      fs.writeFileSync(
        path.join(fakeInfra, "cloud-init.yml"),
        "systemctl enable --now bwrap-userns-sysctl.service\n",
        "utf8",
      );
      fs.writeFileSync(
        path.join(fakeInfra, "soleur-host-bootstrap.sh"),
        [
          "install -m 0644 seccomp.json /etc/docker/seccomp-profiles/soleur-bwrap.json",
          "install -m 0644 apparmor.profile /etc/apparmor.d/soleur-bwrap",
          "apparmor_parser -r /etc/apparmor.d/soleur-bwrap",
          "install -m 0644 userns.conf /etc/sysctl.d/99-bwrap-userns.conf",
          "install -m 0644 userns.service /etc/systemd/system/bwrap-userns-sysctl.service",
          "",
        ].join("\n"),
        "utf8",
      );
      const primaryHost = ["web", "1"].join("-");
      fs.writeFileSync(
        path.join(fakeInfra, "variables.tf"),
        `locals { servers = { "${primaryHost}" = { image = "ubuntu-24.04" }, "web-2" = { image = "ubuntu-26.04" } } }\n`,
        "utf8",
      );
      return fakeApp;
    };

    const baseApp = makePassingFakeApp();
    const baseAudit = runWeb1PostureAudit(baseApp);
    expect(baseAudit.passed, baseAudit.failureReasons.join("; ")).toBe(true);

    // Fault 1: injected --cap-add in ci-deploy.sh.
    const capApp = makePassingFakeApp();
    fs.writeFileSync(path.join(capApp, "infra", "ci-deploy.sh"), "docker run --cap-add SYS_ADMIN app\n", "utf8");
    const capAudit = runWeb1PostureAudit(capApp);
    expect(capAudit.passed).toBe(false);
    expect(capAudit.capAddCountAcrossTuples).toBe(1);
    expect(capAudit.failureReasons.some((r) => r.includes("--cap-add"))).toBe(true);

    // The root helpers of ci-deploy.sh pass with exactly their own rights; one more is a fault, in either of them.
    const helperApp = makePassingFakeApp();
    const helperRuns = ROOT_HELPER_RIGHTS.map((rights) => `docker run --rm ${rights}-u 0 app\n`);
    fs.writeFileSync(path.join(helperApp, "infra", "ci-deploy.sh"), helperRuns.join(""), "utf8");
    expect(runWeb1PostureAudit(helperApp).capAddCountAcrossTuples).toBe(0);
    for (const run of helperRuns) {
      fs.writeFileSync(path.join(helperApp, "infra", "ci-deploy.sh"), run.replace("-u 0", "--cap-add SYS_ADMIN -u 0"), "utf8");
      expect(runWeb1PostureAudit(helperApp).capAddCountAcrossTuples).toBe(1);
    }

    // Fault 2: comment-only AppArmor line in soleur-host-bootstrap.sh.
    const aaApp = makePassingFakeApp();
    const origBoot = fs.readFileSync(path.join(aaApp, "infra", "soleur-host-bootstrap.sh"), "utf8");
    fs.writeFileSync(
      path.join(aaApp, "infra", "soleur-host-bootstrap.sh"),
      origBoot.replace("install -m 0644 apparmor.profile /etc/apparmor.d/soleur-bwrap", "# /etc/apparmor.d/soleur-bwrap"),
      "utf8",
    );
    const aaAudit = runWeb1PostureAudit(aaApp);
    expect(aaAudit.passed).toBe(false);
    expect(aaAudit.bootstrapAppArmorDelivered).toBe(false);
    expect(aaAudit.failureReasons.some((r) => r.includes("apparmor-soleur-bwrap"))).toBe(true);
  });

  it("validates CLI args strictly, handles undefined in stringifyCanonicalJson, checks cpx32 preflight via DI, and runs real CUT_SHORT bridge probe + SHA-256", async () => {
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

    expect(() => parseS2CliArgs(["--unknown-flag=1"])).toThrow(/Unknown CLI flag/);
    expect(() => parseS2CliArgs(["--bogus"])).toThrow(/Unknown CLI flag/);
    expect(() => parseS2CliArgs(["--runsc="])).toThrow(/non-empty value/);
    expect(() => parseS2CliArgs(["--run-id=bad id with spaces"])).toThrow(/Invalid --run-id/);

    // stringifyCanonicalJson omits undefined object keys, maps undefined/sparse array elements to null, and throws on root undefined.
    const sparse = new Array<number | undefined>(3);
    sparse[0] = 1;
    sparse[2] = 3;
    expect(stringifyCanonicalJson({ b: 1, a: undefined, c: [1, undefined, 2], s: sparse })).toBe(
      '{"b":1,"c":[1,null,2],"s":[1,null,3]}',
    );
    expect(() => stringifyCanonicalJson(undefined)).toThrow(TypeError);

    // DI preflight positive control.
    const pfOk = await runCpx32SubstratePreflight(
      { runscPath: "/opt/runsc", claudeBin: "/opt/claude", bus: "system" },
      {
        verifyRunsc: () => ({
          binaryPath: "/opt/runsc",
          binarySha256: "a".repeat(64),
          releaseTag: "release-20261226.0",
          sentrySiblingVerified: true,
          pinVerified: true,
        }),
        checkExecutable: (p) => p === "/opt/claude" || p.endsWith("/socat"),
        resolveRealpath: (p) => p,
        pathEnv: "/usr/bin",
        checkSystemdBus: async () => true,
      },
    );
    expect(pfOk.ok).toBe(true);
    expect(pfOk.missing).toEqual([]);
    expect(pfOk.resolvedClaudeBin).toBe("/opt/claude");

    // DI preflight missing substrate fails closed (deterministic DI for all checks including socat).
    const pfFail = await runCpx32SubstratePreflight(
      { runscPath: "/nonexistent/runsc", claudeBin: "/nonexistent/claude", bus: "user" },
      {
        checkExecutable: () => false,
        pathEnv: "/usr/bin",
        checkSystemdBus: async () => false,
      },
    );
    expect(pfFail.ok).toBe(false);
    expect(pfFail.missing.some((m) => m.startsWith("runsc:"))).toBe(true);
    expect(pfFail.missing).toContain("claude-cli");
    expect(pfFail.missing).toContain("socat");
    expect(pfFail.missing).toContain("systemd-user-bus");

    // Real bridge probe + CUT_SHORT + canonical SHA-256 verification.
    const probeDir = makeTempDir("s2-cpx32-probe-");
    const probeRes = await runPersistentBridgeStreamingProbe({
      workDir: probeDir,
      turns: 2,
      deltasPerTurn: 10,
      chunkDelayMs: 0,
    });
    expect(probeRes.brokerSwapsVerified).toBe(true);
    expect(probeRes.measurement.cutShortResetVerified).toBe(true);
    expect(probeRes.measurement.droppedDeltas).toBe(0);

    const emptyReasons: string[] = [];
    const baseProbeReport = {
      schemaVersion: S2_BRIDGE_PROBE_SCHEMA_VERSION,
      runId: "s2-probe-unit",
      recordedAtUtc: "2026-12-29T12:00:00.000Z",
      bus: "user" as const,
      bindsToService: null,
      claudeBinPresent: false,
      brokerSwapsVerified: true,
      passed: true,
      failureReasons: emptyReasons,
      udsNativeArm: {
        ...probeRes.measurement,
        p50Ms: 1.0,
        incP95Ms: 2.0,
        brokeredP95Ms: 5.0,
      },
    };
    const ser = serializeBridgeProbeReport(baseProbeReport);
    expect(createHash("sha256").update(ser.canonicalJson, "utf8").digest("hex")).toBe(ser.sha256);

    // Negative cross-field invariants on S2_BRIDGE_PROBE_REPORT_SCHEMA.
    expect(() =>
      serializeBridgeProbeReport({
        ...baseProbeReport,
        passed: true,
        failureReasons: ["contradictory"],
      }),
    ).toThrow(/passed must equal/);
    expect(() =>
      serializeBridgeProbeReport({
        ...baseProbeReport,
        passed: true,
        udsNativeArm: { ...baseProbeReport.udsNativeArm, brokeredP95Ms: 99 },
      }),
    ).toThrow(/S2-8 latency bounds/);
    expect(() =>
      serializeBridgeProbeReport({
        ...baseProbeReport,
        passed: false,
        failureReasons: [""],
      }),
    ).toThrow();
  });
});
