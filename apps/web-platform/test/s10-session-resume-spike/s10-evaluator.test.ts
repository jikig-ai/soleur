/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Guard 3: Pre-Run
 * Threshold Evaluator, Two-Stage Resume Selection, Tight-Margin Parity Flag,
 * & CLO C2 Redacted Canonical Serializer Unit & Mutation Suite.
 */
import { describe, expect, it } from "vitest";
import {
  evaluateS10Results,
  S10_DEFAULT_HOST_PARITY_CAVEATS,
  S10_EXPECTED_CHECK_FLOOR,
  S10_REPORT_SCHEMA,
  S10_SCHEMA_VERSION,
  S10_THRESHOLDS,
  S10RedactionError,
  serializeS10Report,
  type S10EvaluationInput,
} from "./s10-evaluator";

function makePassingInput(overrides: Partial<S10EvaluationInput> = {}): S10EvaluationInput {
  const latFast = { count: 5, minMs: 400, p50Ms: 620, p95Ms: 900, maxMs: 1_100, meanMs: 650 };
  const latMat = { count: 5, minMs: 12, p50Ms: 25, p95Ms: 48, maxMs: 65, meanMs: 29 };
  const latStale = { count: 5, minMs: 900, p50Ms: 1_300, p95Ms: 1_800, maxMs: 2_100, meanMs: 1_350 };

  return {
    runId: "s10-unit-pass",
    measuredAtUtc: "2026-12-31T10:00:00Z",
    hostParityDisclosure: {
      hostClass: "local-linux-x86_64-dm-crypt-ext4",
      targetClass: "cpx32",
      novelHostCapability: false,
      hostLoadAvgBefore: 2.15,
      hostLoadAvgAfter: 2.4,
      caveats: [...S10_DEFAULT_HOST_PARITY_CAVEATS],
    },
    s10_1: {
      runscReleaseTag: "release-20261226.0",
      runscBinarySha256Verified: true,
      helperSiblingVerified: true,
      statfsGuardRejectsTmpfs: true,
      statfsGuardRejectsRamfs: true,
      workspaceFsName: "ext4",
      workspaceFsMagicHex: "0xef53",
      claudeConfigFsName: "ext4",
      runscRootFsName: "ext4",
      deviceFreeOciVerified: true,
      rlimitNproc: 256,
      zeroRbindMounts: true,
      rootlessCreateBanned: true,
      sdkVersion: "0.3.354",
      cliVersionBefore: "2.1.354",
      cliVersionAfter: "2.1.358",
      sdkSessionStoreVerifiedLive: true,
      wanCallsMade: 0,
      hostHomeClaudeBleedDetected: false,
    },
    s10_2: {
      trialsPerScenario: 5,
      warmupRuns: 1,
      cyclicInterleaved: true,
      podDelete: {
        mechASuccesses: 5,
        mechBSuccesses: 5,
        mechCSuccesses: 5,
        duplicatedTurns: 0,
        lostTurns: 0,
        prefill400Count: 0,
      },
      nodeMove: {
        mechASuccesses: 5,
        mechBNativeSuccesses: 0,
        mechBFallbackSuccesses: 5,
        mechBMissingDirFallbackVerified: true,
        mechBEmptyDirFallbackVerified: true,
        mechBWastedSpawns: 0,
        mechCSuccesses: 5,
        canonicalProjectKey: "-workspace",
        duplicatedTurns: 0,
        lostTurns: 0,
        prefill400Count: 0,
      },
      executorRedeploy: {
        compatibleVersionMechBSuccesses: 5,
        compatibleVersionMechCSuccesses: 5,
        drainIdleVerified: true,
        drainActiveWithinGraceVerified: true,
        drainStuckEscalationVerified: true,
        drainExitMsP95: 45,
        quiesceBeforeReplicationVerified: true,
        preSpawnCorruptJsonlWastedSpawns: 0,
        midStreamStaleResumeSuccesses: 5,
        midStreamStaleResumeRetriesPerTrial: 1,
        wedgedRetryLoops: 0,
        duplicatedTurns: 0,
        lostTurns: 0,
        prefill400Count: 0,
      },
      midTurnSigkill: {
        crashDetectedCount: 5,
        cleanEofMisclassifications: 0,
        batchedFlushTested: true,
        batchedFlushLostInFlightFramesObserved: true,
        eagerFlushTested: true,
        eagerFlushPersistedToolUseTailObserved: true,
        mirrorErrorBeforeSigkillFallbackVerified: true,
        truncatedJsonlDetectedCount: 5,
        prefillGuardCaughtAllTails: true,
        prefill400Count: 0,
        durableToolOrphanLatchRestartVerified: true,
        dualClearPointsVerified: true,
        supportPersonaContextResetSuppressed: true,
        adr068Ac8ReconnectNoReGreeting: true,
      },
    },
    s10_3: {
      mechBNativeResume: latFast,
      mechCNativeResume: latFast,
      mechCMaterializationDelta: latMat,
      mechADropResumeFallback: latFast,
      staleResumeSingleRetry: latStale,
      phaseBreakdownP95Ms: {
        sandboxSpawnMs: 180,
        sessionStoreLoadMs: 18,
        materializeMs: 30,
        cliToFirstTokenMs: 672,
      },
      loadTimeoutFailClosedVerified: true,
      listSubkeysTimeoutFailClosedVerified: true,
    },
    s10_4: {
      pendingGatesTestedPerCrash: 3,
      cancelledGatesCount: 15,
      expectedGatesCount: 15,
      cancelP95Ms: 8.5,
      cancelMaxMs: 22.0,
      activeTimersCount: 0,
      leakedExecutionGrants: 0,
      durableAdr309PendingAfterCrash: true,
      durableAdr309AutoExecuted: false,
      durableAdr309SingleUseConsumed: true,
      durableAdr309MutatedArgsRejected: true,
      durableAdr309WrongTenantRejected: true,
      durableAdr309ReplayRejected: true,
    },
    s10_5: {
      concurrentTwoTenantLiveVerified: true,
      canaryScan: {
        scannedSurfaces: 12,
        rawHits: 0,
        encodedHits: 0,
        positiveControlFound: true,
      },
      adversarialMutations: Array.from({ length: 10 }, (_, idx) => ({
        mutationId: `s10_m${idx + 1}`,
        rejected: true,
        rejectionCode: `code_${idx + 1}`,
      })),
      identicalProjectDirNameCollisionRejected: true,
      deleteSessionSubkeyCascadeVerified: true,
      orphanedSubkeysAfterDelete: 0,
    },
    s10_6: {
      mechanismDMatrix: {
        status: "structural_disqualifier_unrun_k3s_suspended",
        fabricatedTimersPresent: false,
        s9CsiDisqualifiersCited: true,
        k3sArmBUnprovisionedUnderZeroSpend: true,
      },
      physicalWritePathsDisclosed: [
        {
          mechanism: "mechanism_a",
          writeSurface: "<ephemeral-tmp-dir>",
          storageClass: "ephemeral-tmpfs",
          survivesPodDelete: false,
        },
        {
          mechanism: "mechanism_b",
          writeSurface: "<dm-crypt-ext4-bench-dir>/claude-config",
          storageClass: "dm-crypt-ext4-luks",
          survivesPodDelete: true,
        },
        {
          mechanism: "mechanism_c",
          writeSurface: "<ephemeral-tmp-dir>/claude-resume-materialized + remote-session-store-rpc",
          storageClass: "ephemeral-tmpfs-plus-remote-rpc",
          survivesPodDelete: true,
        },
      ],
      twoTierDeployDrainCodified: true,
      opencodeWalOutOfScopeDocumented: true,
      encryptionPostureDisclosedAs: "not-publicly-claimed",
      alphaGraduationCleared: false,
      cloStage23Cleared: false,
    },
    s10_7: {
      prodRuntimeFilesEdited: 0,
      realSdkCensusFileEdited: 1,
      otherSharedHelperFilesEdited: 0,
      legalFilesEdited: 0,
      boundaryGuardPassed: true,
      offlineSuiteDurationMs: 3_200,
      incrementalSpendUsd: 0,
      adr355RemainsProposed: true,
      teardown: {
        lingeringContainers: 0,
        lingeringSockets: 0,
        lingeringScratchDirs: 0,
        lingeringPids: 0,
      },
    },
    ...overrides,
  };
}

describe("S10 Guard 3: Pre-Run Thresholds, Two-Stage Selection, & CLO C2 Redaction", () => {
  it("Mutation Row 5 (non-canonical must-PASS): evaluates S10-1..S10-7 PASS with CTO T2 two-stage selection, shared DAG unwind, and deterministic SHA-256", () => {
    expect(S10_EXPECTED_CHECK_FLOOR).toBe(7);
    for (const c of S10_DEFAULT_HOST_PARITY_CAVEATS) {
      expect(c.length).toBeLessThanOrEqual(240);
    }

    const input = makePassingInput();
    const report = evaluateS10Results(input);
    expect(report.schemaVersion).toBe(S10_SCHEMA_VERSION);
    expect(report.verdict).toBe("PASS");
    expect(report.passedGates).toBe(7);
    expect(report.recommendedStage1Mechanism).toBe("mechanism_a_ephemeral_home_plus_db_replay");
    expect(report.recommendedStage23UpgradeMechanism).toBe("mechanism_c_session_store_rpc_gated");
    expect(report.requires_cpx32_verification).toBe(false);
    expect(report.tightMarginChecks).toEqual([]);

    // Verify shared DAG object survives both redactor and canonicalizer (try/finally WeakSet unwind)
    const sharedLat = { count: 5, minMs: 400, p50Ms: 600, p95Ms: 850, maxMs: 1_000, meanMs: 620 };
    const dagReport = evaluateS10Results(
      makePassingInput({
        s10_3: {
          ...input.s10_3,
          mechBNativeResume: sharedLat,
          mechCNativeResume: sharedLat,
          mechADropResumeFallback: sharedLat,
        },
      }),
    );
    const s1 = serializeS10Report(dagReport);
    // Construct a clone with reversed top-level key insertion order to prove canonical key sorting
    const reversedEntries = Object.entries(dagReport).reverse();
    const permutedReport = Object.fromEntries(reversedEntries);
    const s2 = serializeS10Report(permutedReport);
    expect(s1.sha256).toBe(s2.sha256);
    expect(s1.canonicalJson).toBe(s2.canonicalJson);
    expect(s1.sha256).toMatch(/^[0-9a-f]{64}$/);
  });

  it("Mutation Row 1 (RED): latency breach (both p95Ms and maxMs), missing eager flush, prefill 400, duplicated turn, identical CLI version, or S10-4/S10-5/S10-7 failures fail closed", () => {
    const base = makePassingInput();
    const breachedNative = evaluateS10Results({
      ...base,
      s10_3: {
        ...base.s10_3,
        mechCNativeResume: {
          ...base.s10_3.mechCNativeResume,
          p95Ms: S10_THRESHOLDS.s10_3.maxNativeResumeP95Ms + 1,
          maxMs: S10_THRESHOLDS.s10_3.maxNativeResumeP95Ms + 100,
        },
      },
    });
    expect(breachedNative.verdict).toBe("FAIL");
    expect(breachedNative.tightMarginChecks).toContain("s10_3_mech_c_native_resume_p95_ms");
    expect(breachedNative.requires_cpx32_verification).toBe(true);
    expect(breachedNative.gates.find((g) => g.gateId === "S10-3")?.failedChecks).toContain(
      "mechCNativeResume.p95Ms",
    );

    // maxMs-only tight pass AND outright maxMs breach must populate tightMarginChecks (CTO T6 parity)
    const tightMaxOnly = evaluateS10Results({
      ...base,
      s10_3: {
        ...base.s10_3,
        mechCNativeResume: { count: 20, minMs: 400, p50Ms: 600, p95Ms: 900, maxMs: 3_500, meanMs: 700 },
      },
    });
    expect(tightMaxOnly.verdict).toBe("PASS");
    expect(tightMaxOnly.tightMarginChecks).toContain("s10_3_mech_c_native_resume_max_ms");
    expect(tightMaxOnly.requires_cpx32_verification).toBe(true);

    const breachedMaxOnly = evaluateS10Results({
      ...base,
      s10_3: {
        ...base.s10_3,
        mechCNativeResume: { count: 20, minMs: 400, p50Ms: 600, p95Ms: 900, maxMs: 4_500, meanMs: 700 },
      },
    });
    expect(breachedMaxOnly.verdict).toBe("FAIL");
    expect(breachedMaxOnly.tightMarginChecks).toContain("s10_3_mech_c_native_resume_max_ms");
    expect(breachedMaxOnly.requires_cpx32_verification).toBe(true);

    const breachedMat = evaluateS10Results({
      ...base,
      s10_3: {
        ...base.s10_3,
        mechCMaterializationDelta: {
          ...base.s10_3.mechCMaterializationDelta,
          p95Ms: S10_THRESHOLDS.s10_3.maxMaterializationDeltaP95Ms + 1,
          maxMs: S10_THRESHOLDS.s10_3.maxMaterializationDeltaP95Ms + 10,
        },
      },
    });
    expect(breachedMat.verdict).toBe("FAIL");
    expect(breachedMat.tightMarginChecks).toContain("s10_3_mech_c_materialization_p95_ms");
    expect(breachedMat.requires_cpx32_verification).toBe(true);

    // Identical CLI version fails S10-1
    const sameCli = evaluateS10Results({
      ...base,
      s10_1: { ...base.s10_1, cliVersionAfter: base.s10_1.cliVersionBefore },
    });
    expect(sameCli.verdict).toBe("FAIL");
    expect(sameCli.gates.find((g) => g.gateId === "S10-1")?.failedChecks).toContain("cliVersionUpgradeDistinct");

    // Failing S10-5 switches recommendedStage1Mechanism to none_blocked_security_or_resume
    const failedS5 = evaluateS10Results({
      ...base,
      s10_5: { ...base.s10_5, orphanedSubkeysAfterDelete: 1 },
    });
    expect(failedS5.verdict).toBe("FAIL");
    expect(failedS5.recommendedStage1Mechanism).toBe("none_blocked_security_or_resume");

    // S10-4 activeTimersCount > 0 and S10-7 prodRuntimeFilesEdited > 0 fail closed
    expect(evaluateS10Results({ ...base, s10_4: { ...base.s10_4, activeTimersCount: 1 } }).verdict).toBe("FAIL");
    expect(evaluateS10Results({ ...base, s10_7: { ...base.s10_7, prodRuntimeFilesEdited: 1 } }).verdict).toBe("FAIL");

    expect(
      evaluateS10Results({
        ...base,
        s10_2: { ...base.s10_2, midTurnSigkill: { ...base.s10_2.midTurnSigkill, eagerFlushTested: false } },
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS10Results({
        ...base,
        s10_2: { ...base.s10_2, midTurnSigkill: { ...base.s10_2.midTurnSigkill, prefill400Count: 1 } },
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS10Results({
        ...base,
        s10_2: { ...base.s10_2, podDelete: { ...base.s10_2.podDelete, duplicatedTurns: 1 } },
      }).verdict,
    ).toBe("FAIL");
  });

  it("Mutation Row 2 (RED): omitted/duplicate gate, forged PASS verdict, non-monotonic latency, duplicate mutation/write-path, vacuous scanner, or orphaned subkey fails closed", () => {
    const base = makePassingInput();
    const report = evaluateS10Results(base);

    // Contradictory passed=false with empty failedChecks fails S10_GATE_VERDICT_SCHEMA
    expect(() =>
      S10_REPORT_SCHEMA.parse({
        ...report,
        gates: report.gates.map((g) => (g.gateId === "S10-5" ? { ...g, passed: false } : g)),
        verdict: "FAIL",
        passedGates: 6,
        recommendedStage1Mechanism: "none_blocked_security_or_resume",
      }),
    ).toThrow(/contradicts failedChecks/);

    // Forged PASS verdict with a failing gate fails superRefine
    expect(() =>
      S10_REPORT_SCHEMA.parse({
        ...report,
        gates: report.gates.map((g) =>
          g.gateId === "S10-5" ? { ...g, passed: false, failedChecks: ["canaryScan.rawHits"] } : g,
        ),
        verdict: "PASS",
      }),
    ).toThrow(/passedGates|disagrees/);

    // Duplicate gate ID fails superRefine
    expect(() =>
      S10_REPORT_SCHEMA.parse({
        ...report,
        gates: [report.gates[0], report.gates[0], ...report.gates.slice(2)],
      }),
    ).toThrow(/duplicate gateId/);

    // Omitted gate below floor fails schema
    expect(() =>
      S10_REPORT_SCHEMA.parse({
        ...report,
        gates: report.gates.slice(0, 6),
        evaluatedGates: 6,
        passedGates: 6,
      }),
    ).toThrow(/Too small|>=7/);

    // Non-monotonic latency quantiles fail schema
    expect(() =>
      evaluateS10Results({
        ...base,
        s10_3: {
          ...base.s10_3,
          mechCNativeResume: { count: 5, minMs: 900, p50Ms: 600, p95Ms: 800, maxMs: 700, meanMs: 650 },
        },
      }),
    ).toThrow(/minMs <= p50Ms <= p95Ms <= maxMs/);

    // Duplicate mutationId in s10_5 fails schema
    expect(() =>
      evaluateS10Results({
        ...base,
        s10_5: {
          ...base.s10_5,
          adversarialMutations: [
            base.s10_5.adversarialMutations[0],
            base.s10_5.adversarialMutations[0],
            ...base.s10_5.adversarialMutations.slice(2),
          ],
        },
      }),
    ).toThrow(/duplicate mutationId/);

    // Duplicate mechanism in physicalWritePathsDisclosed fails schema
    expect(() =>
      evaluateS10Results({
        ...base,
        s10_6: {
          ...base.s10_6,
          physicalWritePathsDisclosed: [
            base.s10_6.physicalWritePathsDisclosed[0],
            base.s10_6.physicalWritePathsDisclosed[0],
            base.s10_6.physicalWritePathsDisclosed[2],
          ],
        },
      }),
    ).toThrow(/all 3 distinct mechanisms/);

    // Vacuous canary scanner fails S10-5
    expect(
      evaluateS10Results({
        ...base,
        s10_5: { ...base.s10_5, canaryScan: { ...base.s10_5.canaryScan, positiveControlFound: false } },
      }).verdict,
    ).toBe("FAIL");
  });

  it("Mutation Row 3 (RED): tight latency margin (< 20% headroom) forces requires_cpx32_verification=true and Stage-1 stays Mechanism A", () => {
    const base = makePassingInput();
    const tight = evaluateS10Results({
      ...base,
      s10_3: {
        ...base.s10_3,
        mechCNativeResume: { ...base.s10_3.mechCNativeResume, p95Ms: 2_200, maxMs: 2_500 },
      },
    });
    expect(tight.verdict).toBe("PASS");
    expect(tight.tightMarginChecks).toContain("s10_3_mech_c_native_resume_p95_ms");
    expect(tight.requires_cpx32_verification).toBe(true);
    expect(tight.recommendedStage1Mechanism).toBe("mechanism_a_ephemeral_home_plus_db_replay");

    // Forging requires_cpx32_verification=false when tightMarginChecks is non-empty fails superRefine
    expect(() =>
      S10_REPORT_SCHEMA.parse({
        ...tight,
        requires_cpx32_verification: false,
      }),
    ).toThrow(/requires_cpx32_verification/);
  });

  it("Mutation Row 4 (RED): CLO C2 serializer rejects unknown keys, forbidden keys, circular refs, host paths, IPv4, IPv6, tokens, emails, control chars, and non-not-publicly-claimed posture", () => {
    const report = evaluateS10Results(makePassingInput());

    // Forbidden key caught by CLO C2 redactor
    expect(() => serializeS10Report({ ...report, rawStderr: "oops" })).toThrow(S10RedactionError);

    // Benign unknown key caught specifically by z.strictObject (NOT by redactor)
    expect(() => serializeS10Report({ ...report, extraField: "ok" })).toThrow(/Unrecognized key/);

    // Circular reference rejected fail-closed
    const circular: Record<string, unknown> = { ...report };
    circular.selfLoop = circular;
    expect(() => serializeS10Report(circular)).toThrow(S10RedactionError);

    // Sensitive literal in object key rejected fail-closed
    expect(() =>
      serializeS10Report({ ...report, "founder@example.com": "val" }),
    ).toThrow(S10RedactionError);

    // Forbidden values inside caveats (paths, IPv4/IPv6, secrets, credentialed URI, email, control char)
    const badValues = [
      "/home/alice/repo",
      "/data/tmp/s10-bench",
      "/var/log/syslog",
      "10.0.1.20",
      "fe80::1234:56ff:fe78:9abc",
      "2001:0db8:85a3:0000:0000:8a2e:0370:7334",
      "sk-ant-api03-secretvalue1234567890",
      "sk_test_1234567890abcdef",
      "postgres://user:pass123@db.internal:5432/app",
      "founder@example.com",
      "bad\u001bcontrol",
    ];
    for (const bad of badValues) {
      const mutated = {
        ...report,
        measurements: {
          ...report.measurements,
          hostParityDisclosure: {
            ...report.measurements.hostParityDisclosure,
            caveats: [bad, S10_DEFAULT_HOST_PARITY_CAVEATS[1]],
          },
        },
      };
      expect(() => serializeS10Report(mutated)).toThrow(S10RedactionError);
    }

    // Non-not-publicly-claimed posture
    expect(() =>
      serializeS10Report({
        ...report,
        measurements: {
          ...report.measurements,
          s10_6: { ...report.measurements.s10_6, encryptionPostureDisclosedAs: "public" },
        },
      }),
    ).toThrow(/not-publicly-claimed/);
  });
});
