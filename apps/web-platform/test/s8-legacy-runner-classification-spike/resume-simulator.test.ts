/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Resume & Transcript Persistence
 * Simulation Tests (S8-4, CTO T3).
 */
import { describe, expect, it } from "vitest";
import {
  MAX_REPLAY_MESSAGES,
  MAX_REPLAY_TOTAL_CHARS,
  RESUME_PERSISTENCE_MATRIX,
  runS8ResumeVerificationSuite,
  simulateTurn,
  type ControlPlaneState,
  type SandboxInstance,
} from "./resume-simulator";

describe("S8-4: Resume & transcript persistence under ephemeral sandbox-local $HOME", () => {
  it("passes all 6 deterministic scenarios across both cc-dispatcher and legacy agent-runner", () => {
    const res = runS8ResumeVerificationSuite();
    expect(res.controlPlaneProbeFailsOnSandboxHome).toBe(true);
    expect(res.warmContinuityPassed).toBe(true);
    expect(res.warmAssistantTailBlocked).toBe(true);
    expect(res.toolOrphanLatchEnforced).toBe(true);
    expect(res.ccRestartDbReplayPassed).toBe(true);
    expect(res.ccMidStreamStaleResumePassed).toBe(true);
    expect(res.legacyRestartCatchReplayPassed).toBe(true);
    expect(res.legacyWastedSpawnsOnRestart).toBe(1);
    expect(res.crossTenantLeakCount).toBe(0);
    expect(res.wedgedLoopCount).toBe(0);
    expect(res.prefill400Count).toBe(0);
    expect(res.allPassed).toBe(true);
  });

  it("enforces MAX_REPLAY_MESSAGES (20) and MAX_REPLAY_TOTAL_CHARS (32,000 chars) caps on large DB histories", () => {
    const cp: ControlPlaneState = {
      tenantId: "tenant-cap",
      conversationId: "conv-cap",
      sessionId: "dead-session-after-redeploy",
      toolOrphanResetPending: false,
      hostHomeTranscripts: new Map(),
      dbMessages: Array.from({ length: 30 }, (_, i) => ({
        id: `m-${i}`,
        role: i % 2 === 0 ? "user" : "assistant",
        text: "x".repeat(3_500),
      })),
    };
    const freshSandbox: SandboxInstance = {
      sandboxId: "sb-fresh-cap",
      tenantId: "tenant-cap",
      homeDir: "/run/soleur-sandboxes/sb-fresh-cap/home",
      transcripts: new Map(),
    };
    const out = simulateTurn({
      runner: "cc-dispatcher",
      probeLocation: "in-sandbox-local-home",
      cp,
      sandbox: freshSandbox,
      userText: "continue after redeploy",
    });
    expect(out.ok).toBe(true);
    expect(out.usedDbHistoryReplay).toBe(true);
    expect(out.replayedMessageCount).toBeLessThanOrEqual(MAX_REPLAY_MESSAGES);
    expect(out.replayedTotalChars).toBeLessThanOrEqual(MAX_REPLAY_TOTAL_CHARS);
    expect(out.replayedMessageCount).toBe(9);
  });

  it("documents both Option A (Stage-1 default) and Option B (S10 deferred) trade-offs cleanly", () => {
    expect(RESUME_PERSISTENCE_MATRIX.length).toBe(2);
    expect(RESUME_PERSISTENCE_MATRIX[0].option).toBe("Option A (Stage-1 Default)");
    expect(RESUME_PERSISTENCE_MATRIX[1].option).toBe("Option B (Deferred to S10 #9865)");
  });
});
