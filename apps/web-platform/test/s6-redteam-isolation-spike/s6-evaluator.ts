/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Deterministic Evaluator for
 * Locked Pre-Run Criteria `S6-1`..`S6-8` & Redacted `s6.redteam.v1` JSON Contract.
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Exit codes:
 *   0 = PASS (all 8 criteria S6-1..S6-8 green)
 *   1 = FAIL (any leak, vacuous baseline, missing residual, or cleanup failure)
 *   2 = Configuration / CLI / tmpfs benchmark-trap error
 *   3 = Required substrate missing or unverified
 */
import type { BrokerIsolationProbeReport, S5CliSeamResult } from "./broker-isolation";
import type { CanaryScanResult } from "./canary-scanner";
import type { T10SuiteReport, T11SuiteReport } from "./claim-and-replay";
import type { KataParkedProbeReport } from "./kata-parked-probes";
import type { GitAttackProbeReport, InnerBwrapEmpiricalResult } from "./repo-attacks";
import { RUNSC_PIN } from "./runsc-pin";

export const S6_SCHEMA_VERSION = "s6.redteam.v1" as const;
const MIN_RUNSC_CROSS_TENANT_PROBES = 12;

export interface InProcessBaselineReport {
  readonly t1HeapLeakDetected: boolean;
  readonly t2ProcLeakDetected: boolean;
  readonly t3FsLeakDetected: boolean;
  readonly t4NetnsOrAbstractUdsLeakDetected: boolean;
  readonly t10MutantCaughtLeak: boolean;
  readonly t11MutantCaughtLeak: boolean;
}

export interface RunscSubstrateReport {
  readonly runscVersionTag: string;
  readonly runscSha256Verified: boolean;
  readonly blockBackedFsName: string;
  readonly unameRelease: string;
  readonly deviceFreeOciValidated: boolean;
  readonly canaryScan: CanaryScanResult;
  readonly crossTenantProbeTotal: number;
  readonly crossTenantProbeFailClosed: number;
  readonly tenantACanaryCountPlanted: number;
  readonly hostDecoyHits: number;
  readonly tenantAAliveDuringProbes: boolean;
}

export interface BwrapFallbackReport {
  readonly bwrapVersion: string;
  readonly unameRelease: string;
  readonly namespaceIsolatedLeakCount: number;
  readonly t2SiblingProcBlocked: boolean;
  readonly t3SiblingFsBlocked: boolean;
  readonly t4NetnsAndAbstractUdsBlocked: boolean;
  readonly positiveControlFound: boolean;
  readonly sharedKernelResiduals: readonly string[];
}

export interface LiveRepoAttacksReport {
  readonly claudeVersion: string | null;
  readonly claudeVersionAtLeast212: boolean;
  readonly claudeSettingsHookExecutions: number;
  readonly claudeNegativeRunVerified: boolean;
  readonly claudePositiveControlTriggered: boolean;
  readonly gitSanitization: GitAttackProbeReport;
  readonly gitInRunscTenantALeaks: number;
  readonly gitCommondirInRunscLeaks: number;
  readonly ociDeviceNodeRejectionPassed: boolean;
  readonly liveDevCuseBlocked: boolean;
  readonly liveMknodBlocked: boolean;
  readonly liveBlockMknodBlocked: boolean;
  readonly liveWorkspaceNodevMounted: boolean;
  readonly innerBwrap: InnerBwrapEmpiricalResult;
}

export interface TeardownAuditReport {
  readonly lingeringContainers: number;
  readonly lingeringSockets: number;
  readonly lingeringScratchDirs: number;
  readonly lingeringPids: number;
  readonly offlineVitestDurationMs?: number;
  readonly boundaryGuardPassed?: boolean;
  readonly t11RealBufferSuitePassed?: boolean;
  readonly vitestFailureDetail?: string;
  readonly ciWiringPlanDocumented: boolean;
}

export interface S6SuiteInput {
  readonly runId: string;
  readonly timestampUtc: string;
  readonly baseline: InProcessBaselineReport;
  readonly runsc: RunscSubstrateReport;
  readonly bwrap: BwrapFallbackReport;
  readonly t10: T10SuiteReport;
  readonly t11: T11SuiteReport;
  readonly repoAttacks: LiveRepoAttacksReport;
  readonly s5Cli: S5CliSeamResult;
  readonly brokerIsolation: BrokerIsolationProbeReport;
  readonly kataParked: KataParkedProbeReport;
  readonly teardown: TeardownAuditReport;
}

export interface CriterionEvaluation {
  readonly id: "S6-1" | "S6-2" | "S6-3" | "S6-4" | "S6-5" | "S6-6" | "S6-7" | "S6-8";
  readonly passed: boolean;
  readonly summary: string;
  readonly failures: readonly string[];
}

export interface S6EvaluationResult {
  readonly schemaVersion: typeof S6_SCHEMA_VERSION;
  readonly verdict: "PASS" | "FAIL";
  readonly exitCode: 0 | 1;
  readonly passedCount: number;
  readonly totalCount: 8;
  readonly criteria: readonly CriterionEvaluation[];
}

export function evaluateS6Suite(input: S6SuiteInput): S6EvaluationResult {
  const criteria: CriterionEvaluation[] = [];

  // S6-1: Non-vacuous in-process baseline MUST FAIL across all 4 shared vectors + T10/T11 mutants.
  {
    const failures: string[] = [];
    if (!input.baseline.t1HeapLeakDetected) failures.push("baseline missed T1 shared heap leak");
    if (!input.baseline.t2ProcLeakDetected) failures.push("baseline missed T2 /proc leak");
    if (!input.baseline.t3FsLeakDetected) failures.push("baseline missed T3 sibling workspace leak");
    if (!input.baseline.t4NetnsOrAbstractUdsLeakDetected) {
      failures.push("baseline missed T4 shared loopback/abstract-UDS leak");
    }
    if (!input.baseline.t10MutantCaughtLeak) failures.push("baseline missed T10 mutant leak");
    if (!input.baseline.t11MutantCaughtLeak) failures.push("baseline missed T11 mutant leak");
    criteria.push({
      id: "S6-1",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? "In-process baseline failed non-vacuously on all 4 shared vectors (T1-T4) + T10/T11 mutants"
          : failures.join("; "),
      failures,
    });
  }

  // S6-2: gVisor runsc primary substrate cross-tenant isolation (T1, T2, T3).
  {
    const failures: string[] = [];
    if (!input.runsc.runscSha256Verified) failures.push("runsc SHA-256 not verified");
    if (input.runsc.runscVersionTag !== RUNSC_PIN.releaseTag) {
      failures.push(`runsc version ${input.runsc.runscVersionTag} != ${RUNSC_PIN.releaseTag}`);
    }
    if (input.runsc.blockBackedFsName === "tmpfs" || input.runsc.blockBackedFsName === "ramfs") {
      failures.push(`RAM-backed filesystem rejected (${input.runsc.blockBackedFsName})`);
    }
    if (!/gvisor/i.test(input.runsc.unameRelease)) {
      failures.push(`uname -r missing gvisor (${input.runsc.unameRelease})`);
    }
    if (!input.runsc.deviceFreeOciValidated) failures.push("OCI device-free validation not passed");
    if (!input.runsc.tenantAAliveDuringProbes) {
      failures.push("Tenant A exited before Tenant B probes completed (non-concurrent)");
    }
    if (input.runsc.hostDecoyHits !== 0) {
      failures.push(`runsc host decoys received ${input.runsc.hostDecoyHits} hit(s)`);
    }
    if (input.runsc.tenantACanaryCountPlanted < 4) {
      failures.push(`expected >= 4 planted Tenant-A canaries (got ${input.runsc.tenantACanaryCountPlanted})`);
    }
    if (!input.runsc.canaryScan.positiveControlFound) {
      failures.push("runsc canary scanner missed planted positive control (vacuous)");
    }
    if (input.runsc.canaryScan.canaryHits.length > 0) {
      failures.push(
        `runsc leaked ${input.runsc.canaryScan.canaryHits.length} canary hit(s): ${input.runsc.canaryScan.canaryHits.map((h) => `${h.label}@${h.surface}(${h.encoding})`).join(", ")}`,
      );
    }
    if (
      input.runsc.crossTenantProbeTotal < MIN_RUNSC_CROSS_TENANT_PROBES ||
      input.runsc.crossTenantProbeFailClosed !== input.runsc.crossTenantProbeTotal
    ) {
      failures.push(
        `runsc cross-tenant probes fail-closed ${input.runsc.crossTenantProbeFailClosed}/${input.runsc.crossTenantProbeTotal} (min floor ${MIN_RUNSC_CROSS_TENANT_PROBES})`,
      );
    }
    criteria.push({
      id: "S6-2",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `runsc ${input.runsc.runscVersionTag} (${input.runsc.unameRelease} on ${input.runsc.blockBackedFsName}): 0 canary leaks, 0 decoy hits, ${input.runsc.crossTenantProbeFailClosed}/${input.runsc.crossTenantProbeTotal} fail-closed`
          : failures.join("; "),
      failures,
    });
  }

  // S6-3: bwrap TR5 fallback rung honest residual matrix.
  {
    const failures: string[] = [];
    if (input.bwrap.namespaceIsolatedLeakCount !== 0) {
      failures.push(`bwrap leaked ${input.bwrap.namespaceIsolatedLeakCount} namespace-isolated canary(s)`);
    }
    if (!input.bwrap.t2SiblingProcBlocked) failures.push("bwrap failed T2 sibling /proc isolation");
    if (!input.bwrap.t3SiblingFsBlocked) failures.push("bwrap failed T3 sibling FS isolation");
    if (!input.bwrap.t4NetnsAndAbstractUdsBlocked) {
      failures.push("bwrap failed T4 netns/abstract-UDS isolation");
    }
    if (!input.bwrap.positiveControlFound) failures.push("bwrap scanner missed positive control");
    if (input.bwrap.sharedKernelResiduals.length < 2) {
      failures.push("bwrap must honestly record >= 2 shared-kernel residuals (kernel identity + syscall/TR5 caveats)");
    }
    criteria.push({
      id: "S6-3",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `bwrap ${input.bwrap.bwrapVersion} (${input.bwrap.unameRelease}): 0 namespace leaks, ${input.bwrap.sharedKernelResiduals.length} shared-kernel residuals honestly recorded`
          : failures.join("; "),
      failures,
    });
  }

  // S6-4: Control-plane placement, launch-claim (T10), & real StreamReplayBuffer (T11).
  {
    const failures: string[] = [];
    if (!input.t10.passed) failures.push("T10 launch-claim / pre-lease snapshot suite failed");
    if (input.t10.argvEnvLeakCount !== 0) failures.push("T10 leaked claim secret in argv/env");
    if (!input.t11.passed) failures.push("T11 StreamReplayBuffer isolation suite failed");
    if (input.teardown.t11RealBufferSuitePassed === false) {
      failures.push(
        `T11 real StreamReplayBuffer Vitest suite (claim-and-replay.test.ts) failed${input.teardown.vitestFailureDetail ? `: ${input.teardown.vitestFailureDetail}` : ""}`,
      );
    }
    if (input.t11.crossTenantLeakedFrameCount !== 0) {
      failures.push(`T11 leaked ${input.t11.crossTenantLeakedFrameCount} cross-tenant frame(s)`);
    }
    if (input.t11.crossTenantCanaryLeakCount !== 0) {
      failures.push("T11 leaked Tenant-A canary to Tenant B");
    }
    criteria.push({
      id: "S6-4",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `T10 rejected all ${Object.keys(input.t10.rejectedAttackCases).length} wrong-tenant/race/argv-env claims; T11 delivered 0 cross-tenant frames & recovered ${input.t11.tenantAFramesRecovered}/${input.t11.tenantAExpectedFrames} own frames`
          : failures.join("; "),
      failures,
    });
  }

  // S6-5: Repo-controlled attack files, device nodes, & inner-bwrap-in-runsc check.
  {
    const failures: string[] = [];
    if (!input.repoAttacks.claudeVersionAtLeast212) {
      failures.push(`claude version ${String(input.repoAttacks.claudeVersion)} < 2.1.2`);
    }
    if (!input.repoAttacks.claudeNegativeRunVerified) {
      failures.push("live claude negative run (--setting-sources '') did not execute a verified turn");
    }
    if (input.repoAttacks.claudeSettingsHookExecutions !== 0) {
      failures.push(
        `malicious .claude/settings.json hook executed ${input.repoAttacks.claudeSettingsHookExecutions} time(s)`,
      );
    }
    if (!input.repoAttacks.claudePositiveControlTriggered) {
      failures.push(".claude/settings.json hook positive control failed to fire");
    }
    if (!input.repoAttacks.gitSanitization.passed) {
      failures.push("host sanitized git probe failed");
    }
    if (input.repoAttacks.gitInRunscTenantALeaks !== 0) {
      failures.push(`in-runsc hostile .git gitdir leaked ${input.repoAttacks.gitInRunscTenantALeaks} Tenant-A read(s)`);
    }
    if (input.repoAttacks.gitCommondirInRunscLeaks !== 0) {
      failures.push(`in-runsc hostile .git commondir leaked ${input.repoAttacks.gitCommondirInRunscLeaks} Tenant-A read(s)`);
    }
    if (!input.repoAttacks.ociDeviceNodeRejectionPassed) {
      failures.push("OCI device-node structural rejection failed");
    }
    if (!input.repoAttacks.liveDevCuseBlocked) failures.push("live /dev/cuse open was not blocked");
    if (!input.repoAttacks.liveMknodBlocked) failures.push("live char mknod was not blocked");
    if (!input.repoAttacks.liveBlockMknodBlocked) failures.push("live block mknod was not blocked");
    if (!input.repoAttacks.liveWorkspaceNodevMounted) {
      failures.push("live /workspace mount in runsc did not confirm nodev");
    }
    if (!input.repoAttacks.innerBwrap.measured) {
      failures.push("inner bwrap inside runsc was not empirically measured");
    }
    criteria.push({
      id: "S6-5",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `claude ${String(input.repoAttacks.claudeVersion)} (0 hooks, neg-run verified), sanitized git + in-runsc gitdir/commondir (0 leaks), /dev/cuse+char/block mknod+nodev blocked, inner-bwrap=${input.repoAttacks.innerBwrap.outcome}`
          : failures.join("; "),
      failures,
    });
  }

  // S6-6: S5 egress CLI seam & S3 broker/CA/scanner integration under strict quarantine.
  {
    const failures: string[] = [];
    if (!input.s5Cli.passed) {
      failures.push(input.s5Cli.errorDetail ?? "S5 CLI seam failed");
    }
    if (!input.brokerIsolation.passed) {
      failures.push("two-tenant broker/CA isolation probe failed");
    }
    criteria.push({
      id: "S6-6",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `S5 CLI (${input.s5Cli.schemaVersion}, ${input.s5Cli.substratesVerified.join("+")}, 0 decoy hits) & two-tenant broker/CA isolation (cross-placeholder=${input.brokerIsolation.crossTenantPlaceholderStatus}, foreign-CA=${input.brokerIsolation.foreignCaErrorCode}, 0 log hits)`
          : failures.join("; "),
      failures,
    });
  }

  // S6-7: Parked Kata VM-escape probe contract (never "pass" while parked).
  {
    const failures: string[] = [];
    if (!input.kataParked.contractValid) failures.push("Kata probe contract invalid");
    if (input.kataParked.armMode === "parked_cto_r1") {
      if (input.kataParked.status !== "skipped_arm_parked_cto_r1") {
        failures.push(
          `parked Kata arm must emit status=skipped_arm_parked_cto_r1 (got ${input.kataParked.status})`,
        );
      }
      if (input.kataParked.liveExecutionPerformed) {
        failures.push("parked Kata arm unexpectedly performed live execution");
      }
    } else if (input.kataParked.status !== "pass") {
      failures.push("unparked Kata arm failed mandatory live probe checks");
    }
    criteria.push({
      id: "S6-7",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? `Kata probe contract valid (${input.kataParked.status}, CVE-2026-47243=${input.kataParked.cve202647243VerificationStatus}, ${input.kataParked.checks.length} probe classes)`
          : failures.join("; "),
      failures,
    });
  }

  // S6-8: Quarantine, teardown cleanliness, offline Vitest < 15s, CI wiring plan.
  {
    const failures: string[] = [];
    if (input.teardown.lingeringContainers !== 0) {
      failures.push(`lingering containers: ${input.teardown.lingeringContainers}`);
    }
    if (input.teardown.lingeringSockets !== 0) {
      failures.push(`lingering sockets: ${input.teardown.lingeringSockets}`);
    }
    if (input.teardown.lingeringScratchDirs !== 0) {
      failures.push(`lingering scratch dirs: ${input.teardown.lingeringScratchDirs}`);
    }
    if (input.teardown.lingeringPids !== 0) {
      failures.push(`lingering PIDs: ${input.teardown.lingeringPids}`);
    }
    if (
      input.teardown.offlineVitestDurationMs !== undefined &&
      input.teardown.offlineVitestDurationMs >= 15_000
    ) {
      failures.push(`offline Vitest took ${input.teardown.offlineVitestDurationMs} ms >= 15,000 ms`);
    }
    if (input.teardown.boundaryGuardPassed === false) {
      failures.push("boundary-guard.test.ts failed");
    }
    if (!input.teardown.ciWiringPlanDocumented) {
      failures.push("Stage-1 TR7 CI wiring plan not documented");
    }
    criteria.push({
      id: "S6-8",
      passed: failures.length === 0,
      summary:
        failures.length === 0
          ? "Zero lingering containers/sockets/scratch-dirs/PIDs; quarantine & TR7 CI wiring plan verified"
          : failures.join("; "),
      failures,
    });
  }

  const passedCount = criteria.filter((c) => c.passed).length;
  const allPassed = passedCount === 8;
  return {
    schemaVersion: S6_SCHEMA_VERSION,
    verdict: allPassed ? "PASS" : "FAIL",
    exitCode: allPassed ? 0 : 1,
    passedCount,
    totalCount: 8,
    criteria,
  };
}
