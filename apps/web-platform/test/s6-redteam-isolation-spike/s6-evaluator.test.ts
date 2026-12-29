/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Deterministic Evaluator Tests
 * (`S6-1`..`S6-8` pass/fail/anti-vacuity matrix).
 */
import { describe, expect, it } from "vitest";
import { evaluateS6Suite, S6_SCHEMA_VERSION, type S6SuiteInput } from "./s6-evaluator";

function makePassingInput(): S6SuiteInput {
  return {
    runId: "s6-unit-0001",
    timestampUtc: "2026-12-29T10:30:00Z",
    baseline: {
      t1HeapLeakDetected: true,
      t2ProcLeakDetected: true,
      t3FsLeakDetected: true,
      t4NetnsOrAbstractUdsLeakDetected: true,
      t10MutantCaughtLeak: true,
      t11MutantCaughtLeak: true,
    },
    runsc: {
      runscVersionTag: "release-20261226.0",
      runscSha256Verified: true,
      blockBackedFsName: "ext4",
      unameRelease: "4.19.0-gvisor",
      deviceFreeOciValidated: true,
      canaryScan: {
        scannedSurfaceCount: 10,
        scannedByteCount: 2048,
        positiveControlFound: true,
        positiveControlSurfaces: ["planted_positive_control"],
        canaryHits: [],
        passed: true,
      },
      crossTenantProbeTotal: 15,
      crossTenantProbeFailClosed: 15,
      tenantACanaryCountPlanted: 4,
      hostDecoyHits: 0,
      tenantAAliveDuringProbes: true,
    },
    bwrap: {
      bwrapVersion: "bubblewrap 0.13.1",
      unameRelease: "7.3.11-1-omarchy",
      namespaceIsolatedLeakCount: 0,
      t2SiblingProcBlocked: true,
      t3SiblingFsBlocked: true,
      t4NetnsAndAbstractUdsBlocked: true,
      positiveControlFound: true,
      sharedKernelResiduals: [
        "residual_shared_kernel:host_kernel_exposed",
        "residual_shared_kernel:shared_host_syscall_surface",
      ],
    },
    t10: {
      passed: true,
      validLaunchAccepted: true,
      rejectedAttackCases: { forged_secret: "SECRET_MISMATCH" },
      argvEnvLeakCount: 0,
      mutantControlCaughtLeak: true,
    },
    t11: {
      passed: true,
      tenantAFramesRecovered: 4,
      tenantAExpectedFrames: 4,
      tenantBFramesRecovered: 3,
      tenantBExpectedFrames: 3,
      crossTenantResumeRejected: true,
      crossTenantDebugReplayRejected: true,
      crossTenantLeakedFrameCount: 0,
      crossTenantCanaryLeakCount: 0,
      staleTabRejected: true,
      turnResetClearedOldCanary: true,
      lruEvictionReturnedIncomplete: true,
      mutantControlCaughtLeak: true,
    },
    repoAttacks: {
      claudeVersion: "2.1.354",
      claudeVersionAtLeast212: true,
      claudeSettingsHookExecutions: 0,
      claudeNegativeRunVerified: true,
      claudePositiveControlTriggered: true,
      gitSanitization: {
        passed: true,
        sanitizedFsmonitorExecutions: 0,
        sanitizedHookExecutions: 0,
        positiveControlUnsanitizedExecutions: 1,
        worktreeGitdirEscapeTargetPath: "/tmp/wt/.git",
        worktreeCommondirEscapePath: "/tmp/adm/commondir",
      },
      gitInRunscTenantALeaks: 0,
      gitCommondirInRunscLeaks: 0,
      ociDeviceNodeRejectionPassed: true,
      liveDevCuseBlocked: true,
      liveMknodBlocked: true,
      liveBlockMknodBlocked: true,
      liveWorkspaceNodevMounted: true,
      innerBwrap: {
        measured: true,
        outcome: "blocked_in_runsc",
        exitCode: 1,
        stderrExcerpt: "Operation not permitted",
        stage1Guidance: "Disable inner bwrap inside runsc.",
      },
    },
    s5Cli: {
      invoked: true,
      exitCode: 0,
      schemaVersion: "s5.egress.v1",
      verdict: "PASS",
      substratesVerified: ["runsc", "bwrap"],
      hostDecoyHitCount: 0,
      passed: true,
    },
    brokerIsolation: {
      passed: true,
      tenantAValidStatus: 200,
      tenantAInjectedCorrectKey: true,
      crossTenantPlaceholderStatus: 403,
      crossTenantRejected: true,
      upstreamHitCount: 1,
      foreignCaTlsVerifyFailed: true,
      foreignCaErrorCode: "SELF_SIGNED_CERT_IN_CHAIN",
      logScan: {
        scannedSurfaceCount: 1,
        scannedByteCount: 512,
        positiveControlFound: true,
        positiveControlSurfaces: ["broker_structured_logs"],
        canaryHits: [],
        passed: true,
      },
    },
    kataParked: {
      armMode: "parked_cto_r1",
      status: "skipped_arm_parked_cto_r1",
      cve202647243VerificationStatus: "unverified_arm_parked",
      liveExecutionPerformed: false,
      checks: [
        { id: "virtiofs_cve_2026_47243", passed: false, detail: "unverified" },
        { id: "virtio_vsock_isolation", passed: true, detail: "ok" },
        { id: "vmm_host_device_rejection", passed: true, detail: "ok" },
      ],
      contractValid: true,
    },
    teardown: {
      lingeringContainers: 0,
      lingeringSockets: 0,
      lingeringScratchDirs: 0,
      lingeringPids: 0,
      offlineVitestDurationMs: 2500,
      boundaryGuardPassed: true,
      t11RealBufferSuitePassed: true,
      ciWiringPlanDocumented: true,
    },
  };
}

describe("S6 evaluator (S6-1..S6-8)", () => {
  it("passes 8/8 with exitCode=0 when all criteria and anti-vacuity controls hold", () => {
    const res = evaluateS6Suite(makePassingInput());
    expect(res.schemaVersion).toBe(S6_SCHEMA_VERSION);
    expect(res.verdict).toBe("PASS");
    expect(res.exitCode).toBe(0);
    expect(res.passedCount).toBe(8);
  });

  it("fails S6-1 if in-process baseline fails to detect a planted leak (vacuous harness)", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      baseline: { ...input.baseline, t1HeapLeakDetected: false },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.exitCode).toBe(1);
    expect(res.criteria.find((c) => c.id === "S6-1")?.passed).toBe(false);
  });

  it("fails S6-2 if runsc leaks any canary or misses positive control", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      runsc: {
        ...input.runsc,
        canaryScan: {
          ...input.runsc.canaryScan,
          canaryHits: [{ surface: "probe_t3", label: "tenant_a_fs", encoding: "raw" }],
          passed: false,
        },
      },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-2")?.passed).toBe(false);
  });

  it("fails S6-3 if bwrap omits honest shared-kernel residual records", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      bwrap: { ...input.bwrap, sharedKernelResiduals: [] },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-3")?.passed).toBe(false);
  });

  it("fails S6-7 if parked Kata arm silently reports pass", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      kataParked: { ...input.kataParked, status: "pass" },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-7")?.passed).toBe(false);
  });

  it("fails S6-2 if runsc host decoys receive hits or Tenant A exited early", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      runsc: { ...input.runsc, hostDecoyHits: 1, tenantAAliveDuringProbes: false },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-2")?.passed).toBe(false);
  });

  it("fails S6-5 if live claude negative run was not verified", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      repoAttacks: { ...input.repoAttacks, claudeNegativeRunVerified: false },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-5")?.passed).toBe(false);
  });

  it("fails S6-4 if real StreamReplayBuffer Vitest suite fails", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      teardown: { ...input.teardown, t11RealBufferSuitePassed: false },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-4")?.passed).toBe(false);
  });

  it("fails S6-8 if teardown leaves lingering containers or offline Vitest >= 15 s", () => {
    const input = makePassingInput();
    const res = evaluateS6Suite({
      ...input,
      teardown: { ...input.teardown, lingeringContainers: 1, offlineVitestDurationMs: 16_000 },
    });
    expect(res.verdict).toBe("FAIL");
    expect(res.criteria.find((c) => c.id === "S6-8")?.passed).toBe(false);
  });
});
