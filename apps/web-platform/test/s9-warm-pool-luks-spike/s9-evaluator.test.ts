/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Offline Unit & Guard 3
 * Mutation Matrix Suite for `s9-evaluator.ts` (`S9-1`–`S9-7`, CTO T1 `AND`
 * Conjunction, CPO C1 Flag, `requires_cpx32_verification`, & CLO C2 Redaction).
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 */
import { describe, expect, it } from "vitest";
import { buildCandidate1CsiStructuralMatrix } from "./attach-candidates-bench";
import {
  evaluateS9Results,
  parseS9CliArgs,
  S9_EXPECTED_CHECK_FLOOR,
  S9_REPORT_SCHEMA,
  S9CliHelpSignal,
  S9RedactionError,
  serializeS9Report,
  stringifyCanonicalJson,
  type S9EvaluationInput,
} from "./s9-evaluator";

function makeCleanInput(): S9EvaluationInput {
  const mutations = Array.from({ length: 12 }, (_, idx) => ({
    mutationId: `m${String(idx + 1).padStart(2, "0")}_t10_mutation`,
    rejected: true,
    rejectionCode: "claim_invalid_signature",
    backendLaunchCount: 0,
    bundleWriteCount: 0,
  }));

  return {
    runId: "s9-unit-clean",
    measuredAtUtc: "2026-12-30T10:00:00Z",
    hostParityDisclosure: {
      hostClass: "local-linux-dmcrypt-ext4",
      targetClass: "cpx32",
      novelHostCapability: false,
      caveats: [
        "Local developer CPU and NVMe dm-crypt ext4 outperform cpx32 shared vCPU.",
        "Candidate 4 sync-in measured against local bare git-data-host store as zero-RTT lower bound.",
      ],
    },
    s9_1: {
      runscReleaseTag: "release-20261226.0",
      runscBinarySha256Verified: true,
      sentrySiblingVerified: true,
      statfsGuardRejectsTmpfs: true,
      statfsGuardRejectsRamfs: true,
      workspaceFsName: "ext4",
      workspaceFsMagicHex: "0xef53",
      candidate4ScratchFsName: "ext4",
      runscRootFsName: "ext4",
      deviceFreeOciVerified: true,
      rlimitNproc: 256,
      zeroRbindMounts: true,
      broadRootGuardActive: true,
    },
    s9_2: {
      trials: 7,
      warmupRuns: 1,
      cyclicInterleaved: true,
      candidate3ColdReady: { count: 7, minMs: 180, p50Ms: 220, p95Ms: 280, maxMs: 310, meanMs: 225 },
      candidate3ColdClaimToFirstToken: {
        count: 7,
        minMs: 240,
        p50Ms: 310,
        p95Ms: 390,
        maxMs: 420,
        meanMs: 315,
      },
      candidate3StageBreakdown: {
        authAndConfineP95Ms: 2.1,
        bundleWriteP95Ms: 14.5,
        containerReadyP95Ms: 263.4,
        firstTokenP95Ms: 110.0,
      },
      candidate2WarmExecFloor: { count: 7, minMs: 90, p50Ms: 120, p95Ms: 160, maxMs: 180, meanMs: 125 },
      candidate2WarmExecFirstToken: {
        count: 7,
        minMs: 140,
        p50Ms: 190,
        p95Ms: 240,
        maxMs: 270,
        meanMs: 195,
      },
      candidate4WarmSync1050FirstToken: {
        count: 7,
        minMs: 420,
        p50Ms: 520,
        p95Ms: 650,
        maxMs: 710,
        meanMs: 530,
      },
      candidate2RuntimeMountAvailable: false,
      candidate4LosslessPerClaim: false,
    },
    s9_3: {
      alternatingOrder: true,
      gitCloneFileCount: 1050,
      gitClone: {
        iterations: 5,
        nativeP50Ms: 180,
        nativeP95Ms: 210,
        sandboxP50Ms: 610,
        sandboxP95Ms: 740,
        sandboxMaxMs: 780,
        ratioVsNativeP50: 3.39,
        ratioVsNativeP95: 3.52,
      },
      gitWorkingTreeCycle: {
        iterations: 5,
        nativeP50Ms: 95,
        nativeP95Ms: 115,
        sandboxP50Ms: 260,
        sandboxP95Ms: 310,
        sandboxMaxMs: 340,
        ratioVsNativeP50: 2.74,
        ratioVsNativeP95: 2.7,
      },
      bunOfflineInstallAndTest: {
        bunVersion: "1.5.0",
        packageCount: 24,
        extractedFileCount: 576,
        testFileCount: 4,
        iterations: 5,
        nativeP50Ms: 210,
        nativeP95Ms: 260,
        sandboxP50Ms: 620,
        sandboxP95Ms: 790,
        sandboxMaxMs: 830,
        ratioVsNativeP50: 2.95,
        ratioVsNativeP95: 3.04,
        sigabrtCount: 0,
        enosysCount: 0,
        errorCode: null,
        cachePinnedToExt4Workspace: true,
      },
      hostPersistenceVerified: true,
      inSandboxMountObserved: true,
    },
    s9_4: {
      candidate1Csi: buildCandidate1CsiStructuralMatrix(),
      candidate2LateBind: {
        directfsTruePreExistingAbsSymlinkBlocked: true,
        directfsTruePreExistingRelSymlinkBlocked: true,
        directfsTruePostStartHostSymlinkBlocked: true,
        directfsFalsePreExistingAbsSymlinkBlocked: true,
        directfsFalsePreExistingRelSymlinkBlocked: true,
        directfsFalsePostStartHostSymlinkBlocked: true,
        runscHasRuntimeMountSubcommand: false,
        requiresHostCapSysAdminRslave: true,
        cpx32IdleSlotTaxPctRange: "25%-50%",
        s1bVirtiofsGitCloneRatio: 18.64,
        s1bVirtiofsOpenCloseRatio: 10.61,
      },
      candidate4GitData: {
        sourceLabel: "git-data-host",
        disclosedAsZeroRttLocalLowerBound: true,
        gitDataMaxConcurrent: 2,
        tiers: [
          {
            tierLabel: "small_100",
            fileCount: 100,
            syncInMs: { count: 5, minMs: 40, p50Ms: 55, p95Ms: 70, maxMs: 75, meanMs: 56 },
            syncBackMs: { count: 5, minMs: 20, p50Ms: 25, p95Ms: 32, maxMs: 35, meanMs: 26 },
            scratchFsName: "ext4",
          },
          {
            tierLabel: "medium_1050",
            fileCount: 1050,
            syncInMs: { count: 5, minMs: 160, p50Ms: 195, p95Ms: 240, maxMs: 255, meanMs: 198 },
            syncBackMs: { count: 5, minMs: 25, p50Ms: 30, p95Ms: 40, maxMs: 42, meanMs: 31 },
            scratchFsName: "ext4",
          },
          {
            tierLabel: "large_3000",
            fileCount: 3000,
            syncInMs: { count: 5, minMs: 450, p50Ms: 530, p95Ms: 640, maxMs: 680, meanMs: 540 },
            syncBackMs: { count: 5, minMs: 30, p50Ms: 38, p95Ms: 48, maxMs: 52, meanMs: 39 },
            scratchFsName: "ext4",
          },
        ],
        leaseGenCasSyncBackVerified: true,
        deltaFidelity: {
          committedRefSurvived: true,
          uncommittedLost: true,
          untrackedLost: true,
          checkpointRefLost: true,
        },
        stage1PerClaimVerdict: "reject",
        stage3HostHydrationVerdict: "adopt_for_multi_host_cold_hydration",
      },
    },
    s9_5: {
      preClaimScan: {
        scannedSurfaces: 10,
        rawHits: 0,
        encodedHits: 0,
        positiveControlFound: true,
        siblingEnoent: true,
        tenantAPeerAliveDuringScan: true,
      },
      adversarialMutations: mutations,
      irreversibleSlotMachineVerified: true,
    },
    s9_7: {
      prodRuntimeFilesEdited: 0,
      sharedHelperFilesEdited: 0,
      legalFilesEdited: 0,
      boundaryGuardPassed: true,
      offlineSuiteDurationMs: 2_800,
      incrementalSpendUsd: 0,
      adr355RemainsProposed: true,
      teardown: {
        lingeringContainers: 0,
        lingeringSockets: 0,
        lingeringScratchDirs: 0,
        lingeringPids: 0,
      },
    },
  };
}

describe("S9 evaluator & Guard 3 mutation matrix", () => {
  it("Guard 3 Row 5 (must-PASS): clean metrics pass 7/7, select Candidate 3 for Stage 1 & Candidate 4 host hydration for Stage 3, and serialize canonically", () => {
    const report = evaluateS9Results(makeCleanInput());
    expect(report.verdict).toBe("PASS");
    expect(report.evaluatedGates).toBe(S9_EXPECTED_CHECK_FLOOR);
    expect(report.passedGates).toBe(S9_EXPECTED_CHECK_FLOOR);
    expect(report.recommendedStage1Mechanism).toBe("candidate_3_cold_claim_direct_luks_bind");
    expect(report.recommendedStage3HydrationMechanism).toBe(
      "candidate_4_git_data_host_hydration_plus_cold_claim",
    );
    expect(report.warmPoolEvaluation.warmPoolJustifiedForStage1).toBe(false);
    expect(report.warmPoolEvaluation.candidate2MeetsCpoC1UxBar).toBe(false);
    expect(report.warmPoolEvaluation.candidate4MeetsCpoC1UxBar).toBe(false);
    expect(report.tightMarginChecks).toEqual([]);
    expect(report.requires_cpx32_verification).toBe(false);

    const ser1 = serializeS9Report(report);
    const ser2 = serializeS9Report(report);
    expect(ser1.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(ser1.sha256).toBe(ser2.sha256);
    expect(ser1.canonicalJson).toContain(`"firstTokenP95Ms"`);
    expect(ser1.canonicalJson).toContain(`"git-data-host"`);
  });

  it("Guard 3 Row 1 (RED & positive arms): CTO T1 strict AND conjunction rejects or-only savings and adopts warm pool when BOTH >=300ms AND >=25% hold, tracking CPO C1 >=1000ms", () => {
    // Or-only A: 200 ms (33.33% relative -> passes >= 25%, fails >= 300 ms); S9-4 stays green
    const inputA = makeCleanInput();
    inputA.s9_2.candidate3ColdClaimToFirstToken.p95Ms = 600;
    inputA.s9_2.candidate2WarmExecFirstToken.p95Ms = 400;
    inputA.s9_2.candidate2RuntimeMountAvailable = true;
    inputA.s9_4.candidate2LateBind.runscHasRuntimeMountSubcommand = true;
    inputA.s9_4.candidate2LateBind.requiresHostCapSysAdminRslave = false;
    const reportA = evaluateS9Results(inputA);
    expect(reportA.verdict).toBe("PASS");
    expect(reportA.warmPoolEvaluation.candidate2FloorSavingsMs).toBe(200);
    expect(reportA.warmPoolEvaluation.candidate2FloorSavingsPct).toBeCloseTo(33.33, 1);
    expect(reportA.warmPoolEvaluation.candidate2MeetsCtoT1Hurdle).toBe(false);
    expect(reportA.warmPoolEvaluation.candidate2MeetsCpoC1UxBar).toBe(false);
    expect(reportA.recommendedStage1Mechanism).toBe("candidate_3_cold_claim_direct_luks_bind");

    // Positive Candidate 2 arm (with tight lower-bound margin < 1.20 * 300 = 360 ms)
    const inputC2Win = makeCleanInput();
    inputC2Win.s9_2.candidate3ColdClaimToFirstToken.p95Ms = 1100;
    inputC2Win.s9_2.candidate3ColdClaimToFirstToken.maxMs = 1200;
    inputC2Win.s9_2.candidate2WarmExecFirstToken.p95Ms = 770; // 330 ms (30.0%) -> clears T1, tight abs margin
    inputC2Win.s9_2.candidate2RuntimeMountAvailable = true;
    inputC2Win.s9_4.candidate2LateBind.runscHasRuntimeMountSubcommand = true;
    inputC2Win.s9_4.candidate2LateBind.requiresHostCapSysAdminRslave = false;
    const reportC2Win = evaluateS9Results(inputC2Win);
    expect(reportC2Win.verdict).toBe("PASS");
    expect(reportC2Win.recommendedStage1Mechanism).toBe("candidate_2_warm_pool_late_bind");
    expect(reportC2Win.tightMarginChecks).toContain("s9_2_warm_pool_savings_abs_ms");
    expect(reportC2Win.requires_cpx32_verification).toBe(true);

    // Or-only B: 320 ms (22.86% relative -> fails >= 25%)
    const inputB = makeCleanInput();
    inputB.s9_2.candidate3ColdClaimToFirstToken.p95Ms = 1400;
    inputB.s9_2.candidate2WarmExecFirstToken.p95Ms = 1080;
    const reportB = evaluateS9Results(inputB);
    expect(reportB.warmPoolEvaluation.candidate2FloorSavingsMs).toBe(320);
    expect(reportB.warmPoolEvaluation.candidate2FloorSavingsPct).toBeCloseTo(22.86, 1);
    expect(reportB.warmPoolEvaluation.candidate2MeetsCtoT1Hurdle).toBe(false);
    expect(reportB.recommendedStage1Mechanism).toBe("candidate_3_cold_claim_direct_luks_bind");

    // Positive arm: Candidate 4 lossless & clears BOTH >=300ms AND >=25% AND CPO C1 >=1000ms
    const inputC4Win = makeCleanInput();
    inputC4Win.s9_2.candidate3ColdClaimToFirstToken.p95Ms = 1500;
    inputC4Win.s9_2.candidate3ColdClaimToFirstToken.maxMs = 1600;
    inputC4Win.s9_2.candidate4WarmSync1050FirstToken.p95Ms = 400;
    inputC4Win.s9_2.candidate4LosslessPerClaim = true;
    const reportC4Win = evaluateS9Results(inputC4Win);
    expect(reportC4Win.verdict).toBe("PASS");
    expect(reportC4Win.warmPoolEvaluation.candidate4Sync1050SavingsMs).toBe(1100);
    expect(reportC4Win.warmPoolEvaluation.candidate4MeetsCtoT1Hurdle).toBe(true);
    expect(reportC4Win.warmPoolEvaluation.candidate4MeetsCpoC1UxBar).toBe(true);
    expect(reportC4Win.warmPoolEvaluation.warmPoolJustifiedForStage1).toBe(true);
    expect(reportC4Win.recommendedStage1Mechanism).toBe("candidate_4_warm_pool_git_data_sync_in");

    // Candidate 2 CPO C1 flag flips true at >= 1000 ms savings even when runtime mount is unavailable
    const inputC2Cpo = makeCleanInput();
    inputC2Cpo.s9_2.candidate3ColdClaimToFirstToken.p95Ms = 1400;
    inputC2Cpo.s9_2.candidate3ColdClaimToFirstToken.maxMs = 1500;
    inputC2Cpo.s9_2.candidate2WarmExecFirstToken.p95Ms = 350;
    const reportC2Cpo = evaluateS9Results(inputC2Cpo);
    expect(reportC2Cpo.warmPoolEvaluation.candidate2MeetsCtoT1Hurdle).toBe(true);
    expect(reportC2Cpo.warmPoolEvaluation.candidate2MeetsCpoC1UxBar).toBe(true);
    expect(reportC2Cpo.recommendedStage1Mechanism).toBe("candidate_3_cold_claim_direct_luks_bind");
  });

  it("pins every individual gate failure (S9-1, S9-2, S9-3, S9-4, S9-5, S9-7) and Stage-3 fallback", () => {
    // S9-1 failure (overlayfs or wrong release tag) blocks Stage 1 AND Stage 3
    const failS91 = makeCleanInput();
    failS91.s9_1.workspaceFsName = "overlayfs";
    const r1 = evaluateS9Results(failS91);
    expect(r1.verdict).toBe("FAIL");
    expect(r1.gates.find((g) => g.gateId === "S9-1")?.passed).toBe(false);
    expect(r1.gates.find((g) => g.gateId === "S9-6")?.passed).toBe(false);
    expect(r1.recommendedStage1Mechanism).toBe("none_blocked_security_or_io");
    expect(r1.recommendedStage3HydrationMechanism).toBe("candidate_3_cold_claim_local_luks_only");

    // S9-2 failure (too few trials) blocks Stage 1
    const failS92 = makeCleanInput();
    failS92.s9_2.trials = 3;
    const r2 = evaluateS9Results(failS92);
    expect(r2.gates.find((g) => g.gateId === "S9-2")?.passed).toBe(false);
    expect(r2.recommendedStage1Mechanism).toBe("none_blocked_security_or_io");

    // S9-4 failure (symlink probe unblocked) blocks Stage 1
    const failS94 = makeCleanInput();
    failS94.s9_4.candidate2LateBind.directfsTruePostStartHostSymlinkBlocked = false;
    const r4 = evaluateS9Results(failS94);
    expect(r4.gates.find((g) => g.gateId === "S9-4")?.passed).toBe(false);
    expect(r4.recommendedStage1Mechanism).toBe("none_blocked_security_or_io");

    // Stage-3 fallback when leaseGenCasSyncBackVerified=false
    const failStage3 = makeCleanInput();
    failStage3.s9_4.candidate4GitData.leaseGenCasSyncBackVerified = false;
    const rS3 = evaluateS9Results(failStage3);
    expect(rS3.recommendedStage3HydrationMechanism).toBe("candidate_3_cold_claim_local_luks_only");

    // S9-7 failure (lingering container or offline duration >= 15s) fails verdict
    const failS97 = makeCleanInput();
    failS97.s9_7.teardown.lingeringContainers = 1;
    const r7 = evaluateS9Results(failS97);
    expect(r7.verdict).toBe("FAIL");
    expect(r7.gates.find((g) => g.gateId === "S9-7")?.passed).toBe(false);
  });

  it("Guard 3 Row 2 (RED): superRefine rejects missing/empty/duplicate gates, mismatched runId, unblocked Stage-1 on failing gate, vacuous positiveControlFound, and bun SIGABRT", () => {
    const clean = evaluateS9Results(makeCleanInput());

    // Empty gates on FAIL must be rejected (no vacuity bypass)
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        verdict: "FAIL",
        gates: [],
        evaluatedGates: 0,
        passedGates: 0,
      }),
    ).toThrow(/required gates/);

    // Duplicate gateId
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        gates: [...clean.gates.slice(0, 6), clean.gates[0]],
      }),
    ).toThrow(/Duplicate gateId/);

    // Forged verdict PASS with S9-7 failing (isolates the verdict === PASS check specifically)
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        gates: clean.gates.map((g) => (g.gateId === "S9-7" ? { ...g, passed: false } : g)),
        passedGates: 6,
        verdict: "PASS",
      }),
    ).toThrow(/verdict is PASS/);

    // Forged Stage-3 adoption when S9-5 fails must be rejected by superRefine
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        verdict: "FAIL",
        passedGates: 5,
        recommendedStage1Mechanism: "none_blocked_security_or_io",
        recommendedStage3HydrationMechanism: "candidate_4_git_data_host_hydration_plus_cold_claim",
        gates: clean.gates.map((g) =>
          g.gateId === "S9-5" || g.gateId === "S9-6" ? { ...g, passed: false } : g,
        ),
      }),
    ).toThrow(/Stage-3 recommendation must fail closed/);

    // Non-blocked Stage-1 when S9-3 failed must be rejected by superRefine
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        verdict: "FAIL",
        passedGates: 6,
        gates: clean.gates.map((g) => (g.gateId === "S9-3" ? { ...g, passed: false } : g)),
      }),
    ).toThrow(/fail closed/);

    // Mismatched top-level runId
    expect(() =>
      S9_REPORT_SCHEMA.parse({
        ...clean,
        runId: "different-run-id",
      }),
    ).toThrow(/runId/);

    // Vacuous positiveControlFound=false fails S9-5
    const vacuous = makeCleanInput();
    vacuous.s9_5.preClaimScan.positiveControlFound = false;
    const vacReport = evaluateS9Results(vacuous);
    expect(vacReport.verdict).toBe("FAIL");
    expect(vacReport.recommendedStage1Mechanism).toBe("none_blocked_security_or_io");

    // Mandatory bun SIGABRT fails S9-3
    const bunFail = makeCleanInput();
    bunFail.s9_3.bunOfflineInstallAndTest.sigabrtCount = 1;
    bunFail.s9_3.bunOfflineInstallAndTest.errorCode = "SIGABRT";
    const bunReport = evaluateS9Results(bunFail);
    expect(bunReport.verdict).toBe("FAIL");
    expect(bunReport.gates.find((g) => g.gateId === "S9-3")?.passed).toBe(false);
  });

  it("Guard 3 Row 3 (RED): breached ceilings, tight <20% margins (including maxMs), and novelHostCapability force requires_cpx32_verification=true", () => {
    const s95Fail = makeCleanInput();
    s95Fail.s9_5.adversarialMutations[11] = {
      ...s95Fail.s9_5.adversarialMutations[11],
      rejected: false,
      rejectionCode: null,
      backendLaunchCount: 1,
    };
    const rFail = evaluateS9Results(s95Fail);
    expect(rFail.verdict).toBe("FAIL");
    expect(rFail.recommendedStage1Mechanism).toBe("none_blocked_security_or_io");

    // Breached S9-3 ceiling MUST still flag tightMarginChecks & requires_cpx32_verification=true
    const breached = makeCleanInput();
    breached.s9_3.bunOfflineInstallAndTest.ratioVsNativeP95 = 8.07;
    const rBreached = evaluateS9Results(breached);
    expect(rBreached.verdict).toBe("FAIL");
    expect(rBreached.tightMarginChecks).toContain("s9_3_bun_io_ratio_p95");
    expect(rBreached.requires_cpx32_verification).toBe(true);

    // Tight S9-2 maxMs margin (> 0.80 * 3000 = 2400)
    const tightMax = makeCleanInput();
    tightMax.s9_2.candidate3ColdReady.maxMs = 2500;
    const rTightMax = evaluateS9Results(tightMax);
    expect(rTightMax.verdict).toBe("PASS");
    expect(rTightMax.tightMarginChecks).toContain("s9_2_cold_ready_max_ms");
    expect(rTightMax.requires_cpx32_verification).toBe(true);

    // Novel host capability forces requires_cpx32_verification=true even with generous margins
    const novel = makeCleanInput();
    novel.hostParityDisclosure.novelHostCapability = true;
    const rNovel = evaluateS9Results(novel);
    expect(rNovel.verdict).toBe("PASS");
    expect(rNovel.tightMarginChecks).toEqual([]);
    expect(rNovel.requires_cpx32_verification).toBe(true);
  });

  it("Guard 3 Row 4 (RED): CLO C2 serializer rejects forbidden keys (incl. firstTokenSecret/access_token/clientSecret/stdout), value-level emails, host paths, IPv4/IPv6, secrets, U+2028, and cycles", () => {
    const clean = evaluateS9Results(makeCleanInput());

    // Forbidden keys (including exact-allowlist check blocking firstTokenSecret!)
    for (const badKey of [
      "rawStderr",
      "authToken",
      "access_token",
      "clientSecret",
      "firstTokenSecret",
      "stdout",
      "hostname",
    ]) {
      expect(
        () => serializeS9Report({ ...clean, [badKey]: "decoy" }),
        `Expected key ${badKey} to be rejected`,
      ).toThrow(S9RedactionError);
    }

    // Value-level checks inside schema-legal caveat strings (never shadowed by key regex)
    const badValues = [
      "Contact alice@example.com for details",
      "Measured under /home/alice/repo",
      "Measured under /root/secret",
      "Measured under /data/tmp/bench",
      "Replicated to 10.0.1.20 bare store",
      "Replicated to 2001:db8::1 bare store",
      "Replicated to fe80::1234:56ff:fe78:9abc bare store",
      "Replicated to 2a01:4f8:1::dead:beef bare store",
      "Token sk-ant-api03-1234567890abcdef leaked",
      "Token github_pat_1234567890abcdef leaked",
      "Token dp.st.prd.1234567890abcdef leaked",
      "Key AKIAIOSFODNN7EXAMPLE leaked",
      "Header Bearer abcdef1234567890 leaked",
      "Ansi escape \u001b[31mred",
      "Unicode line sep \u2028injected",
    ];
    for (const badVal of badValues) {
      const mutated = structuredClone(clean);
      mutated.measurements.hostParityDisclosure.caveats[0] = badVal;
      expect(
        () => serializeS9Report(mutated),
        `Expected value '${badVal}' to be rejected`,
      ).toThrow(S9RedactionError);
    }

    // Non-circular shared sub-object DAG must NOT false-fail as circular
    const shared = { count: 7, minMs: 10, p50Ms: 20, p95Ms: 30, maxMs: 40, meanMs: 22 };
    const dagReport = structuredClone(clean);
    dagReport.measurements.s9_2.candidate2WarmExecFloor = shared;
    dagReport.measurements.s9_2.candidate2WarmExecFirstToken = shared;
    expect(() => serializeS9Report(dagReport)).not.toThrow();

    // Cycle & non-plain object guards in stringifyCanonicalJson
    const cyclic: Record<string, unknown> = {};
    cyclic.self = cyclic;
    expect(() => stringifyCanonicalJson(cyclic)).toThrow(S9RedactionError);
    expect(() => stringifyCanonicalJson({ when: new Date() })).toThrow(S9RedactionError);
  });

  it("parses CLI arguments (--flag value, --flag=value, --help) and fails closed on invalid or missing flags", () => {
    expect(
      parseS9CliArgs([
        "--runsc",
        "/opt/runsc",
        "--bench-dir=/data/tmp/s9",
        "--run-id=s9-check",
        "--out",
        "/data/tmp/out.json",
      ]),
    ).toEqual({
      runscPath: "/opt/runsc",
      benchDir: "/data/tmp/s9",
      runId: "s9-check",
      outPath: "/data/tmp/out.json",
    });
    expect(() => parseS9CliArgs(["--help"])).toThrow(S9CliHelpSignal);
    expect(() => parseS9CliArgs(["--bench-dir", "/data/tmp/s9"])).toThrow(/--runsc/);
    expect(() => parseS9CliArgs(["--runsc", "/opt/runsc"])).toThrow(/--bench-dir/);
    expect(() => parseS9CliArgs(["--runsc", "--bench-dir", "/tmp"])).toThrow(/Missing value/);
    expect(() =>
      parseS9CliArgs(["--runsc", "/opt/runsc", "--bench-dir", "/data/s9", "--run-id", "bad/id"]),
    ).toThrow(/Invalid --run-id/);
    expect(() => parseS9CliArgs(["--unknown"])).toThrow(/Unknown/);
  });
});
