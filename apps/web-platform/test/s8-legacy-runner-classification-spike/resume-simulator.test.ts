/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Resume & Transcript Persistence
 * Simulation Tests (S8-4, CTO T3).
 */
import { describe, expect, it } from "vitest";
import {
  MAX_REPLAY_MESSAGE_CHARS,
  MAX_REPLAY_MESSAGES,
  MAX_REPLAY_TOTAL_CHARS,
  RESUME_PERSISTENCE_MATRIX,
  runS8ResumeVerificationSuite,
  simulateTurn,
  type ControlPlaneState,
  type SandboxInstance,
} from "./resume-simulator";

describe("S8-4: Resume & transcript persistence under ephemeral sandbox-local $HOME", () => {
  it("passes all deterministic scenarios across cc-dispatcher, support persona, and legacy agent-runner (incl. non-vacuous P0-1 latch)", () => {
    const res = runS8ResumeVerificationSuite();
    expect(res.controlPlaneProbeFailsOnSandboxHome).toBe(true);
    expect(res.warmContinuityPassed).toBe(true);
    expect(res.warmAssistantTailBlocked).toBe(true);
    expect(res.toolOrphanLatchEnforced).toBe(true);
    expect(res.toolOrphanLatchNegativeControlVerified).toBe(true);
    expect(res.ccRestartDbReplayPassed).toBe(true);
    expect(res.ccMidStreamStaleResumePassed).toBe(true);
    expect(res.supportColdStartReplayPassed).toBe(true);
    expect(res.legacyRestartCatchReplayPassed).toBe(true);
    expect(res.legacyWastedSpawnsOnRestart).toBe(1);
    expect(res.crossTenantLeakCount).toBe(0);
    expect(res.wedgedLoopCount).toBe(0);
    expect(res.prefill400Count).toBe(0);
    expect(res.allPassed).toBe(true);
  });

  it("enforces all three replay caps independently: MAX_REPLAY_MESSAGES (20), MAX_REPLAY_MESSAGE_CHARS (4,000), and MAX_REPLAY_TOTAL_CHARS (32,000)", () => {
    const makeFresh = (count: number, msgLen: number): { cp: ControlPlaneState; sb: SandboxInstance } => ({
      cp: {
        tenantId: "tenant-cap",
        conversationId: "conv-cap",
        persona: "command_center",
        sessionId: "dead-session-after-redeploy",
        toolOrphanResetPending: false,
        nextSessionSeq: 1,
        hostHomeTranscripts: new Map(),
        dbMessages: Array.from({ length: count }, (_, i) => ({
          id: `m-${i}`,
          role: i % 2 === 0 ? "user" : "assistant",
          text: "x".repeat(msgLen),
        })),
      },
      sb: {
        sandboxId: "sb-fresh-cap",
        tenantId: "tenant-cap",
        homeDir: "/run/soleur-sandboxes/sb-fresh-cap/home",
        transcripts: new Map(),
      },
    });

    // 1. MAX_REPLAY_MESSAGES cap (30 short messages of 50 chars -> capped at 20 messages / 1,000 chars)
    const capMsgs = makeFresh(30, 50);
    const outMsgs = simulateTurn({
      runner: "cc-dispatcher",
      probeLocation: "in-sandbox-local-home",
      cp: capMsgs.cp,
      sandbox: capMsgs.sb,
      userText: "continue",
    });
    expect(outMsgs.ok).toBe(true);
    expect(outMsgs.usedDbHistoryReplay).toBe(true);
    expect(outMsgs.replayedMessageCount).toBe(MAX_REPLAY_MESSAGES);
    expect(outMsgs.replayedTotalChars).toBe(MAX_REPLAY_MESSAGES * 50);

    // 2. MAX_REPLAY_MESSAGE_CHARS cap (5 oversized messages of 6,000 chars -> truncated to 4,000 each = 20,000 total)
    const capPerMsg = makeFresh(5, 6_000);
    const outPerMsg = simulateTurn({
      runner: "cc-dispatcher",
      probeLocation: "in-sandbox-local-home",
      cp: capPerMsg.cp,
      sandbox: capPerMsg.sb,
      userText: "continue",
    });
    expect(outPerMsg.ok).toBe(true);
    expect(outPerMsg.usedDbHistoryReplay).toBe(true);
    expect(outPerMsg.replayedMessageCount).toBe(5);
    expect(outPerMsg.replayedTotalChars).toBe(5 * MAX_REPLAY_MESSAGE_CHARS);

    // 3. MAX_REPLAY_TOTAL_CHARS cap (30 messages of 3,500 chars -> capped at 9 messages / 31,500 <= 32,000)
    const capTotal = makeFresh(30, 3_500);
    const outTotal = simulateTurn({
      runner: "cc-dispatcher",
      probeLocation: "in-sandbox-local-home",
      cp: capTotal.cp,
      sandbox: capTotal.sb,
      userText: "continue",
    });
    expect(outTotal.ok).toBe(true);
    expect(outTotal.usedDbHistoryReplay).toBe(true);
    expect(outTotal.replayedMessageCount).toBe(9);
    expect(outTotal.replayedTotalChars).toBeLessThanOrEqual(MAX_REPLAY_TOTAL_CHARS);
  });

  it("documents both Option A (Stage-1 default) and Option B (S10 deferred) trade-offs cleanly", () => {
    expect(RESUME_PERSISTENCE_MATRIX.length).toBe(2);
    expect(RESUME_PERSISTENCE_MATRIX[0].option).toBe("Option A (Stage-1 Default)");
    expect(RESUME_PERSISTENCE_MATRIX[1].option).toBe("Option B (Deferred to S10 #9865)");
  });
});
