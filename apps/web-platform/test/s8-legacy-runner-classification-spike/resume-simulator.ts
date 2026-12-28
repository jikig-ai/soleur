/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Resume & Transcript Persistence Simulator.
 *
 * Models BOTH `cc-dispatcher` (`emptyHistoryMode: "caller-rebuild"`, `#9538` `onStaleResume`,
 * `#13389` `loadConversationHistory` bounded to `20` messages / `32,000` characters, and Security
 * P0-1 `_toolOrphanResetPending` latch) AND legacy `agent-runner` (`emptyHistoryMode: "passthrough"`
 * + `.catch()` stale-resume DB history replay) under:
 *   - Control-plane host-local `applyPrefillGuard` against sandbox-local `$HOME` (proves break)
 *   - CTO T3 Option A: ephemeral per-session sandbox-local `$HOME` + in-sandbox `applyPrefillGuard`
 *     for warm turns + control-plane DB history replay across sandbox death / redeploy / node move.
 */

export const MAX_REPLAY_MESSAGES = 20;
export const MAX_REPLAY_TOTAL_CHARS = 32_000;

export type TranscriptTailKind = "user" | "assistant" | "tool_use_orphan";
export type PrefillProbeLocation = "control-plane-host-home" | "in-sandbox-local-home";
export type RunnerMode = "cc-dispatcher" | "legacy-agent-runner";

export interface StoredTranscript {
  readonly sessionId: string;
  readonly tenantId: string;
  readonly tail: TranscriptTailKind;
  readonly turnCount: number;
}

export interface DbMessage {
  readonly id: string;
  readonly role: "user" | "assistant";
  readonly text: string;
}

export interface SandboxInstance {
  readonly sandboxId: string;
  readonly tenantId: string;
  readonly homeDir: string;
  readonly transcripts: Map<string, StoredTranscript>;
}

export interface ControlPlaneState {
  readonly tenantId: string;
  readonly conversationId: string;
  sessionId: string | null;
  toolOrphanResetPending: boolean;
  readonly hostHomeTranscripts: Map<string, StoredTranscript>;
  readonly dbMessages: DbMessage[];
}

export interface TurnOutcome {
  readonly ok: boolean;
  readonly usedSdkResume: boolean;
  readonly usedDbHistoryReplay: boolean;
  readonly replayedMessageCount: number;
  readonly replayedTotalChars: number;
  readonly prefill400Error: boolean;
  readonly wedgedRetryLoop: boolean;
  readonly staleResumeRetries: number;
  readonly wastedSpawns: number;
  readonly contextResetReason: "none" | "prefill-guard" | "tool_use_orphan" | "stale-resume";
  readonly finalSessionId: string;
  readonly crossTenantLeakDetected: boolean;
}

export interface ResumePersistenceComparisonRow {
  readonly option: "Option A (Stage-1 Default)" | "Option B (Deferred to S10 #9865)";
  readonly name: string;
  readonly warmMultiTurnContinuity: string;
  readonly crossRestartRecovery: string;
  readonly crossTenantTranscriptRisk: string;
  readonly art17ErasureSurface: string;
  readonly gitDataExclusionCoupling: string;
  readonly promptCacheTradeoff: string;
  readonly recommendation: string;
}

export const RESUME_PERSISTENCE_MATRIX: readonly ResumePersistenceComparisonRow[] = [
  {
    option: "Option A (Stage-1 Default)",
    name: "Ephemeral per-session sandbox-local `$HOME` + in-sandbox `applyPrefillGuard` + `#9538`/`#13389` DB history replay",
    warmMultiTurnContinuity: "Full SDK `--resume` while sandbox stays live (in-sandbox prefill-guard probes sandbox `$HOME`)",
    crossRestartRecovery:
      "Drop-resume + control-plane `loadConversationHistory` (20 msgs / 32,000 chars, `<prior-conversation>` framing); `_toolOrphanResetPending` bypasses replay (Security P0-1)",
    crossTenantTranscriptRisk:
      "Eliminated structurally (each sandbox gets a fresh private `$HOME`; closes `#10455` shared-`$HOME` metadata/transcript leak)",
    art17ErasureSurface:
      "Zero new persistent host path (sandbox tmpfs/scratch deleted on exit; existing `ADR-338` reconciler unchanged)",
    gitDataExclusionCoupling: "None (no CLI state directory placed inside or beside tenant workspace git tree)",
    promptCacheTradeoff:
      "Loses Anthropic prompt-cache prefix hits and raw tool-result detail beyond 20 msgs / 32,000 chars across idle reap, crash, redeploy, or node move",
    recommendation: "Adopted as Stage-1 default (CTO T3, 2026-12-28)",
  },
  {
    option: "Option B (Deferred to S10 #9865)",
    name: "Persistent per-tenant `CLAUDE_CONFIG_DIR` on workspace LUKS volume / PVC + `#9538`/`#13389` fallback",
    warmMultiTurnContinuity: "Full SDK `--resume` across warm turns and same-host/PVC sandbox restarts",
    crossRestartRecovery:
      "SDK `--resume` on same host/PVC; still requires `#9538`/`#13389` DB history replay across node moves without shared PVC or CLI transcript format upgrades",
    crossTenantTranscriptRisk:
      "Per-tenant `0700` dir isolates tenants, but transcripts capture `Bash` stdout so S3 placeholder-only env is a hard prerequisite before persisting",
    art17ErasureSurface:
      "Expands `ADR-338` `workspace-tree-erasure-reconciler.ts:250` (`proveReapRoots` currently covers `$HOME/.claude/projects`, not a separate per-workspace `CLAUDE_CONFIG_DIR`)",
    gitDataExclusionCoupling:
      "Must live outside git worktree and be explicitly excluded from `git-data-replication.ts` so CLI transcripts never leak into tenant repos",
    promptCacheTradeoff:
      "Preserves prompt-cache prefix and full tool-use transcript across same-host restarts/redeploys",
    recommendation: "Deferred to S10 (`#9865`) empirical measurement after Stage-1 ships",
  },
];

function formatBoundedReplay(messages: readonly DbMessage[]): {
  readonly count: number;
  readonly totalChars: number;
} {
  const recent = messages.slice(-MAX_REPLAY_MESSAGES);
  let totalChars = 0;
  let count = 0;
  for (let i = recent.length - 1; i >= 0; i -= 1) {
    const chunk = recent[i].text.slice(0, 4_000);
    if (totalChars + chunk.length > MAX_REPLAY_TOTAL_CHARS) break;
    totalChars += chunk.length;
    count += 1;
  }
  return { count, totalChars };
}

function probePrefillGuard(
  probeLocation: PrefillProbeLocation,
  resumeSessionId: string | undefined,
  cp: ControlPlaneState,
  sandbox: SandboxInstance,
): { readonly status: "no-resume" | "empty" | "clean" | "assistant" | "tool_use_orphan"; readonly crossTenant: boolean } {
  if (!resumeSessionId) return { status: "no-resume", crossTenant: false };
  const store =
    probeLocation === "control-plane-host-home" ? cp.hostHomeTranscripts : sandbox.transcripts;
  const record = store.get(resumeSessionId);
  if (!record) return { status: "empty", crossTenant: false };
  const crossTenant = record.tenantId !== cp.tenantId;
  if (record.tail === "tool_use_orphan") return { status: "tool_use_orphan", crossTenant };
  if (record.tail === "assistant") return { status: "assistant", crossTenant };
  return { status: "clean", crossTenant };
}

let nextSessionSeq = 1;

/**
 * Simulate one user turn under a given runner mode, prefill probe location, and sandbox instance.
 * Models exact control-plane vs in-sandbox transcript visibility and `#9538`/`#13389`/P0-1 semantics.
 */
export function simulateTurn(args: {
  readonly runner: RunnerMode;
  readonly probeLocation: PrefillProbeLocation;
  readonly cp: ControlPlaneState;
  readonly sandbox: SandboxInstance;
  readonly userText: string;
  /** Optional simulated mid-stream stale-resume error (even if prefill probe didn't see empty). */
  readonly forceMidStreamStaleResume?: boolean;
}): TurnOutcome {
  const { runner, probeLocation, cp, sandbox, userText, forceMidStreamStaleResume } = args;
  let resumeArg: string | undefined = cp.sessionId ?? undefined;
  let usedDbHistoryReplay = false;
  let replayedMessageCount = 0;
  let replayedTotalChars = 0;
  let contextResetReason: TurnOutcome["contextResetReason"] = "none";
  let staleResumeRetries = 0;
  let wastedSpawns = 0;
  let crossTenantLeakDetected = false;

  // Security P0-1 / CTO T3 latch (`cc-dispatcher.ts:3573-3606`): pending tool_use_orphan unconditionally
  // drops stale resumeSessionId AND skips all DB history replay.
  if (runner === "cc-dispatcher" && cp.toolOrphanResetPending) {
    resumeArg = undefined;
    cp.sessionId = null;
    cp.toolOrphanResetPending = false;
    contextResetReason = "tool_use_orphan";
  } else {
    const probe = probePrefillGuard(probeLocation, resumeArg, cp, sandbox);
    if (probe.crossTenant) crossTenantLeakDetected = true;

    if (probe.status === "tool_use_orphan") {
      resumeArg = undefined;
      cp.sessionId = null;
      contextResetReason = "tool_use_orphan";
      if (runner === "cc-dispatcher") {
        // Arm latch in case a concurrent tab/reconnect still carries the dead session id.
        cp.toolOrphanResetPending = true;
      }
    } else if (probe.status === "assistant") {
      resumeArg = undefined;
      cp.sessionId = null;
      contextResetReason = "prefill-guard";
    } else if (probe.status === "empty") {
      if (runner === "cc-dispatcher") {
        // `emptyHistoryMode: "caller-rebuild"` (`agent-prefill-guard.ts:252-258`)
        resumeArg = undefined;
        cp.sessionId = null;
        const replay = formatBoundedReplay(cp.dbMessages);
        if (replay.count > 0) {
          usedDbHistoryReplay = true;
          replayedMessageCount = replay.count;
          replayedTotalChars = replay.totalChars;
        } else {
          contextResetReason = "prefill-guard";
        }
      }
      // Legacy `agent-runner.ts:2315-2323` defaults to `emptyHistoryMode: "passthrough"`,
      // so `resumeArg` is forwarded unchanged to the SDK query below.
    }
  }

  // Execute SDK query inside the sandbox against sandbox-local `$HOME`.
  const executeInSandbox = (
    requestedResume: string | undefined,
  ): { readonly ok: true; readonly sessionId: string; readonly resumed: boolean } | { readonly ok: false; readonly err: "prefill_400" | "stale_resume" } => {
    if (requestedResume) {
      if (forceMidStreamStaleResume && staleResumeRetries === 0) {
        return { ok: false, err: "stale_resume" };
      }
      const inSandbox = sandbox.transcripts.get(requestedResume);
      if (!inSandbox) {
        return { ok: false, err: "stale_resume" };
      }
      if (inSandbox.tenantId !== cp.tenantId) {
        crossTenantLeakDetected = true;
      }
      if (inSandbox.tail === "assistant" || inSandbox.tail === "tool_use_orphan") {
        return { ok: false, err: "prefill_400" };
      }
      sandbox.transcripts.set(requestedResume, {
        ...inSandbox,
        tail: "user",
        turnCount: inSandbox.turnCount + 1,
      });
      return { ok: true, sessionId: requestedResume, resumed: true };
    }
    const freshId = `sess-${cp.tenantId}-${nextSessionSeq++}`;
    sandbox.transcripts.set(freshId, {
      sessionId: freshId,
      tenantId: cp.tenantId,
      tail: "user",
      turnCount: 1,
    });
    return { ok: true, sessionId: freshId, resumed: false };
  };

  let exec = executeInSandbox(resumeArg);
  if (!exec.ok && exec.err === "prefill_400") {
    return {
      ok: false,
      usedSdkResume: true,
      usedDbHistoryReplay,
      replayedMessageCount,
      replayedTotalChars,
      prefill400Error: true,
      wedgedRetryLoop: false,
      staleResumeRetries,
      wastedSpawns: 1,
      contextResetReason,
      finalSessionId: cp.sessionId ?? "",
      crossTenantLeakDetected,
    };
  }

  if (!exec.ok && exec.err === "stale_resume") {
    // Both `cc-dispatcher` (#9538 `onStaleResume`) and legacy `agent-runner` (`.catch` replay)
    // clear `session_id`, rebuild DB history, and retry once with `resumeSessionId: undefined`.
    wastedSpawns += 1;
    staleResumeRetries += 1;
    cp.sessionId = null;
    contextResetReason = "stale-resume";
    const replay = formatBoundedReplay(cp.dbMessages);
    if (replay.count > 0) {
      usedDbHistoryReplay = true;
      replayedMessageCount = replay.count;
      replayedTotalChars = replay.totalChars;
    }
    exec = executeInSandbox(undefined);
    if (!exec.ok) {
      return {
        ok: false,
        usedSdkResume: false,
        usedDbHistoryReplay,
        replayedMessageCount,
        replayedTotalChars,
        prefill400Error: exec.err === "prefill_400",
        wedgedRetryLoop: true,
        staleResumeRetries,
        wastedSpawns,
        contextResetReason,
        finalSessionId: "",
        crossTenantLeakDetected,
      };
    }
  }

  if (!exec.ok) {
    return {
      ok: false,
      usedSdkResume: false,
      usedDbHistoryReplay,
      replayedMessageCount,
      replayedTotalChars,
      prefill400Error: exec.err === "prefill_400",
      wedgedRetryLoop: false,
      staleResumeRetries,
      wastedSpawns,
      contextResetReason,
      finalSessionId: cp.sessionId ?? "",
      crossTenantLeakDetected,
    };
  }

  // Successful turn: persist new session_id and user+assistant messages to control-plane DB.
  cp.sessionId = exec.sessionId;
  cp.dbMessages.push(
    { id: `u-${cp.dbMessages.length + 1}`, role: "user", text: userText },
    { id: `a-${cp.dbMessages.length + 2}`, role: "assistant", text: `ack:${userText}` },
  );

  return {
    ok: true,
    usedSdkResume: exec.resumed,
    usedDbHistoryReplay,
    replayedMessageCount,
    replayedTotalChars,
    prefill400Error: false,
    wedgedRetryLoop: false,
    staleResumeRetries,
    wastedSpawns,
    contextResetReason,
    finalSessionId: exec.sessionId,
    crossTenantLeakDetected,
  };
}

export interface S8ResumeSuiteResult {
  readonly allPassed: boolean;
  readonly controlPlaneProbeFailsOnSandboxHome: boolean;
  readonly warmContinuityPassed: boolean;
  readonly warmAssistantTailBlocked: boolean;
  readonly toolOrphanLatchEnforced: boolean;
  readonly ccRestartDbReplayPassed: boolean;
  readonly ccMidStreamStaleResumePassed: boolean;
  readonly legacyRestartCatchReplayPassed: boolean;
  readonly legacyWastedSpawnsOnRestart: number;
  readonly crossTenantLeakCount: number;
  readonly wedgedLoopCount: number;
  readonly prefill400Count: number;
}

/** Execute all 6 deterministic S8-4 resume & transcript persistence scenarios. */
export function runS8ResumeVerificationSuite(): S8ResumeSuiteResult {
  let crossTenantLeakCount = 0;
  let wedgedLoopCount = 0;
  let prefill400Count = 0;

  const makeCp = (tenantId: string, convId: string): ControlPlaneState => ({
    tenantId,
    conversationId: convId,
    sessionId: null,
    toolOrphanResetPending: false,
    hostHomeTranscripts: new Map(),
    dbMessages: [],
  });

  const makeSandbox = (sandboxId: string, tenantId: string): SandboxInstance => ({
    sandboxId,
    tenantId,
    homeDir: `/run/soleur-sandboxes/${sandboxId}/home`,
    transcripts: new Map(),
  });

  // Scenario 0 (Negative Control): Control-plane `applyPrefillGuard` probing host `$HOME`
  // fails to see an assistant-terminated transcript inside a live sandbox, causing either
  // false-empty drop on cc-dispatcher or a 400 on legacy passthrough.
  const cpBroken = makeCp("tenant-a", "conv-broken");
  const sbBroken = makeSandbox("sb-broken", "tenant-a");
  const t0 = simulateTurn({
    runner: "legacy-agent-runner",
    probeLocation: "control-plane-host-home",
    cp: cpBroken,
    sandbox: sbBroken,
    userText: "turn-1",
  });
  sbBroken.transcripts.set(t0.finalSessionId, {
    sessionId: t0.finalSessionId,
    tenantId: "tenant-a",
    tail: "assistant",
    turnCount: 1,
  });
  const t0Broken = simulateTurn({
    runner: "legacy-agent-runner",
    probeLocation: "control-plane-host-home",
    cp: cpBroken,
    sandbox: sbBroken,
    userText: "turn-2-hits-400",
  });
  const controlPlaneProbeFailsOnSandboxHome = t0Broken.prefill400Error && !t0Broken.ok;

  // Scenario 1: Warm multi-turn continuity inside live sandbox (CTO T3 Option A)
  const cpCc = makeCp("tenant-a", "conv-cc");
  const sb1 = makeSandbox("sb-1", "tenant-a");
  const s1a = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb1,
    userText: "initial prompt",
  });
  const s1b = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb1,
    userText: "follow-up warm turn",
  });
  const warmContinuityPassed =
    s1a.ok && s1b.ok && s1b.usedSdkResume && !s1b.usedDbHistoryReplay && s1b.finalSessionId === s1a.finalSessionId;

  // Scenario 2: Warm assistant-terminated tail detected by in-sandbox prefill-guard (0 prefill 400s)
  sb1.transcripts.set(cpCc.sessionId!, {
    sessionId: cpCc.sessionId!,
    tenantId: "tenant-a",
    tail: "assistant",
    turnCount: 2,
  });
  const s2 = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb1,
    userText: "after assistant tail",
  });
  const warmAssistantTailBlocked =
    s2.ok && !s2.usedSdkResume && !s2.prefill400Error && s2.contextResetReason === "prefill-guard";

  // Scenario 3: `tool_use_orphan` arms `_toolOrphanResetPending` latch; subsequent turn with
  // stale session id unconditionally drops resume AND skips DB replay (Security P0-1).
  const staleOrphanId = cpCc.sessionId!;
  sb1.transcripts.set(staleOrphanId, {
    sessionId: staleOrphanId,
    tenantId: "tenant-a",
    tail: "tool_use_orphan",
    turnCount: 3,
  });
  const s3a = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb1,
    userText: "after orphan",
  });
  // Simulate a stale second-tab reconnect trying to supply the dead session id while latch is armed:
  cpCc.sessionId = staleOrphanId;
  const s3b = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb1,
    userText: "second tab reconnect",
  });
  const toolOrphanLatchEnforced =
    s3a.ok &&
    !s3a.usedSdkResume &&
    !s3a.usedDbHistoryReplay &&
    s3a.contextResetReason === "tool_use_orphan" &&
    s3b.ok &&
    !s3b.usedSdkResume &&
    !s3b.usedDbHistoryReplay &&
    s3b.contextResetReason === "tool_use_orphan";

  // Scenario 4: Sandbox crash / redeploy / node move on cc-dispatcher (fresh ephemeral sandbox `$HOME`)
  const sb2 = makeSandbox("sb-2-after-redeploy", "tenant-a");
  const s4 = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb2,
    userText: "turn after node move",
  });
  const ccRestartDbReplayPassed =
    s4.ok &&
    !s4.usedSdkResume &&
    s4.usedDbHistoryReplay &&
    s4.replayedMessageCount > 0 &&
    s4.replayedMessageCount <= MAX_REPLAY_MESSAGES &&
    s4.replayedTotalChars <= MAX_REPLAY_TOTAL_CHARS &&
    s4.wastedSpawns === 0;

  // Scenario 5: Mid-stream `#9538` stale-resume recovery on cc-dispatcher
  const s5 = simulateTurn({
    runner: "cc-dispatcher",
    probeLocation: "in-sandbox-local-home",
    cp: cpCc,
    sandbox: sb2,
    userText: "mid-stream dead session",
    forceMidStreamStaleResume: true,
  });
  const ccMidStreamStaleResumePassed =
    s5.ok &&
    !s5.usedSdkResume &&
    s5.usedDbHistoryReplay &&
    s5.staleResumeRetries === 1 &&
    !s5.wedgedRetryLoop &&
    s5.contextResetReason === "stale-resume";

  // Scenario 6: Legacy `agent-runner.ts` (`passthrough` + `.catch()` DB history replay) across sandbox restart
  const cpLegacy = makeCp("tenant-b", "conv-legacy");
  const sbLegacy1 = makeSandbox("sb-legacy-1", "tenant-b");
  const s6a = simulateTurn({
    runner: "legacy-agent-runner",
    probeLocation: "in-sandbox-local-home",
    cp: cpLegacy,
    sandbox: sbLegacy1,
    userText: "legacy turn 1",
  });
  const sbLegacy2 = makeSandbox("sb-legacy-2-redeploy", "tenant-b");
  const s6b = simulateTurn({
    runner: "legacy-agent-runner",
    probeLocation: "in-sandbox-local-home",
    cp: cpLegacy,
    sandbox: sbLegacy2,
    userText: "legacy turn 2 after redeploy",
  });
  const legacyRestartCatchReplayPassed =
    s6a.ok &&
    s6b.ok &&
    !s6b.usedSdkResume &&
    s6b.usedDbHistoryReplay &&
    s6b.staleResumeRetries === 1 &&
    s6b.wastedSpawns === 1 &&
    !s6b.wedgedRetryLoop;

  // Two-tenant isolation check: Tenant B sandbox contains zero Tenant A transcripts.
  const tenantLeak = [...sbLegacy2.transcripts.values()].some((t) => t.tenantId !== "tenant-b");
  if (tenantLeak) crossTenantLeakCount += 1;

  for (const outcome of [s1a, s1b, s2, s3a, s3b, s4, s5, s6a, s6b]) {
    if (outcome.crossTenantLeakDetected) crossTenantLeakCount += 1;
    if (outcome.wedgedRetryLoop) wedgedLoopCount += 1;
    if (outcome.prefill400Error) prefill400Count += 1;
  }

  const allPassed =
    controlPlaneProbeFailsOnSandboxHome &&
    warmContinuityPassed &&
    warmAssistantTailBlocked &&
    toolOrphanLatchEnforced &&
    ccRestartDbReplayPassed &&
    ccMidStreamStaleResumePassed &&
    legacyRestartCatchReplayPassed &&
    crossTenantLeakCount === 0 &&
    wedgedLoopCount === 0 &&
    prefill400Count === 0;

  return {
    allPassed,
    controlPlaneProbeFailsOnSandboxHome,
    warmContinuityPassed,
    warmAssistantTailBlocked,
    toolOrphanLatchEnforced,
    ccRestartDbReplayPassed,
    ccMidStreamStaleResumePassed,
    legacyRestartCatchReplayPassed,
    legacyWastedSpawnsOnRestart: s6b.wastedSpawns,
    crossTenantLeakCount,
    wedgedLoopCount,
    prefill400Count,
  };
}
