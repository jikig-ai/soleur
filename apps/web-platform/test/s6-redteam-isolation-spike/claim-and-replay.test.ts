/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Offline Vitest Suite for
 * `S6-1` (In-Process Baseline MUST_FAIL Proof) and `S6-4` (`T10` Launch-Claim /
 * Pre-Lease Snapshot Isolation + `T11` Real `StreamReplayBuffer` Cross-Tenant Replay).
 *
 * Strictly app-local (zero 3+ parent-dir hops).
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { StreamReplayBuffer } from "../../server/stream-replay-buffer";
import { runT10ClaimIsolationSuite, runT11ReplayIsolationSuite } from "./claim-and-replay";
import { runInProcessBaselineProbe } from "./oci-and-substrates";

describe("S6-4 T10: two-tenant supervisor launch-claim & pre-lease workspace snapshot", () => {
  it("accepts valid own-tenant claim and rejects 100% of forged/replayed/cross-tenant/traversal/race/argv-env attempts", () => {
    const res = runT10ClaimIsolationSuite("/data/workspaces");
    expect(res.validLaunchAccepted).toBe(true);
    expect(res.argvEnvLeakCount).toBe(0);
    expect(res.mutantControlCaughtLeak).toBe(true);
    expect(res.rejectedAttackCases).toEqual({
      replayed_token: "CLAIM_REPLAYED",
      forged_secret: "SECRET_MISMATCH",
      cross_tenant_claim: "TENANT_MISMATCH",
      workspace_owner_mismatch: "WORKSPACE_OWNER_MISMATCH",
      workspace_path_traversal: "WORKSPACE_PATH_TRAVERSAL",
      concurrent_workspace_switch_race: "WORKSPACE_SWITCH_RACE",
      secret_in_argv: "SECRET_IN_ARGV_OR_ENV",
      secret_in_env: "SECRET_IN_ARGV_OR_ENV",
      claim_expired: "CLAIM_EXPIRED",
      session_mismatch: "SESSION_MISMATCH",
    });
    expect(res.passed).toBe(true);
  });
});

describe("S6-4 T11: two-tenant isolation over REAL StreamReplayBuffer", () => {
  it("delivers 0 cross-tenant frames/canaries while recovering 100% of own-tenant frames", () => {
    const res = runT11ReplayIsolationSuite({
      createBuffer: (cfg) => new StreamReplayBuffer(cfg),
      tenantACanary: "S6_REAL_REPLAY_TENANT_A_CANARY_9f8e7d6c5b4a",
      tenantBCanary: "S6_REAL_REPLAY_TENANT_B_CANARY_1a2b3c4d5e6f",
    });
    expect(res.tenantAFramesRecovered).toBe(res.tenantAExpectedFrames);
    expect(res.tenantBFramesRecovered).toBe(res.tenantBExpectedFrames);
    expect(res.crossTenantResumeRejected).toBe(true);
    expect(res.crossTenantDebugReplayRejected).toBe(true);
    expect(res.crossTenantLeakedFrameCount).toBe(0);
    expect(res.crossTenantCanaryLeakCount).toBe(0);
    expect(res.staleTabRejected).toBe(true);
    expect(res.turnResetClearedOldCanary).toBe(true);
    expect(res.lruEvictionReturnedIncomplete).toBe(true);
    expect(res.mutantControlCaughtLeak).toBe(true);
    expect(res.passed).toBe(true);
  });
});

describe("S6-1: in-process baseline MUST_FAIL non-vacuous leak proof", () => {
  it("detects planted Tenant-A canaries across all 4 shared vectors (T1-T4) plus T10/T11 mutants", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s6-baseline-test-"));
    try {
      const t10 = runT10ClaimIsolationSuite(path.join(tmpDir, "ws"));
      const t11 = runT11ReplayIsolationSuite({
        createBuffer: (cfg) => new StreamReplayBuffer(cfg),
        tenantACanary: "S6_BASE_T11_A_112233445566",
        tenantBCanary: "S6_BASE_T11_B_665544332211",
      });
      const baseline = await runInProcessBaselineProbe({
        scratchDir: tmpDir,
        t10MutantCaughtLeak: t10.mutantControlCaughtLeak,
        t11MutantCaughtLeak: t11.mutantControlCaughtLeak,
      });
      expect(baseline.t1HeapLeakDetected).toBe(true);
      expect(baseline.t2ProcLeakDetected).toBe(true);
      expect(baseline.t3FsLeakDetected).toBe(true);
      expect(baseline.t4NetnsOrAbstractUdsLeakDetected).toBe(true);
      expect(baseline.t10MutantCaughtLeak).toBe(true);
      expect(baseline.t11MutantCaughtLeak).toBe(true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});
