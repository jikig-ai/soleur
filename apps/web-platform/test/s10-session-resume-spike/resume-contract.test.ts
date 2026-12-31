/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Guard 2: Cross-Tenant
 * Transcript / SessionStore Isolation, Four-Scenario Resume State Machine,
 * Approval-Gate Cancellation + ADR-309 Durability, & Two-Tier Deploy/Drain
 * Quiesce-Ordering Unit & Mutation Suite.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  ApprovalGateLifecycleManager,
  ControlPlaneResumeCoordinator,
  DeployDrainCoordinator,
  RemoteSessionStoreRpcBridge,
  ResumeContractError,
  SDK_STALE_RESUME_SESSION_ID,
  TenantScopedSessionStore,
  probeTranscriptTail,
  scanForTenantCanary,
  validateTenantClaudeConfigDir,
} from "./resume-contract";
import { EXT4_SUPER_MAGIC } from "./runsc-pin";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe("S10 Guard 2: Cross-Tenant Isolation, Resume Contract, Approval Gates, & Deploy/Drain", () => {
  it("Guard 2 Mutation Row 1 (RED): rejects >= 10 distinct cross-tenant & traversal attacks with distinct error codes and 0 foreign bytes read", async () => {
    const root = makeTempDir("s10-iso-");
    const wsA = path.join(root, "ws-a");
    const cfgA = path.join(root, "cfg-a");
    const cfgB = path.join(root, "cfg-b");
    fs.mkdirSync(wsA, { mode: 0o755 });
    fs.mkdirSync(cfgA, { mode: 0o700 });
    fs.mkdirSync(cfgB, { mode: 0o700 });

    const store = new TenantScopedSessionStore();
    const tenantAAdapter = store.forTenant("tenant-a");
    const tenantBAdapter = store.forTenant("tenant-b");

    const sessionId = "sess-a-001";
    const projectKey = "-workspace";
    const secretCanary = "S10_TENANT_A_SECRET_CANARY_42";

    await tenantAAdapter.append(
      { projectKey, sessionId },
      [
        { type: "user", uuid: "u-1", message: { role: "user", content: secretCanary } },
        { type: "assistant", uuid: "a-1", message: { role: "assistant", content: "ack" } },
      ],
    );
    await tenantAAdapter.append(
      { projectKey, sessionId, subpath: "subagents/agent-1" },
      [{ type: "user", uuid: "sa-1", message: { role: "user", content: secretCanary } }],
    );

    const bridge = new RemoteSessionStoreRpcBridge(store);
    const sockDirA = path.join(root, "sock-a");
    const sockDirB = path.join(root, "sock-b");
    fs.mkdirSync(sockDirA, { mode: 0o700 });
    fs.mkdirSync(sockDirB, { mode: 0o700 });
    const sockA = path.join(sockDirA, "session-store.sock");
    const sockB = path.join(sockDirB, "session-store.sock");
    await bridge.listenForTenant("tenant-a", sockA);
    await bridge.listenForTenant("tenant-b", sockB);

    const traversalHop = Array.from({ length: 4 }, () => "..").join("/");

    try {
      const codes = new Set<string>();
      const expectReject = async (fn: () => Promise<unknown> | unknown): Promise<string> => {
        try {
          await fn();
          throw new Error("Expected attack to reject, but it succeeded");
        } catch (err) {
          expect(err).toBeInstanceOf(ResumeContractError);
          const code = (err as ResumeContractError).code;
          codes.add(code);
          return code;
        }
      };

      // 1. Foreign sessionId via SessionStore.load (strict lookup)
      expect(
        await expectReject(() => store.loadStrictForTenant("tenant-b", { projectKey, sessionId })),
      ).toBe("cross_tenant_denied");

      // 2. Foreign sessionId via getSessionMessages
      expect(
        await expectReject(() => store.getSessionMessagesForTenant("tenant-b", projectKey, sessionId)),
      ).toBe("cross_tenant_denied");

      // 3. Foreign sessionId via listSubkeys
      expect(
        await expectReject(() => store.listSubkeysStrictForTenant("tenant-b", { projectKey, sessionId })),
      ).toBe("cross_tenant_denied");

      // 4. Foreign sessionId via deleteSession
      expect(
        await expectReject(() => store.deleteStrictForTenant("tenant-b", { projectKey, sessionId })),
      ).toBe("cross_tenant_denied");

      // 5. Client-spoofed tenantId over Tenant B's per-socket RPC bridge
      const spoofResp = await bridge.invokeRawRpcOverSocket(sockB, {
        op: "load",
        tenantId: "tenant-a",
        key: { projectKey, sessionId },
      });
      expect(spoofResp.ok).toBe(false);
      expect(spoofResp.errorCode).toBe("rpc_tenant_spoof_rejected");
      codes.add(spoofResp.errorCode ?? "");

      // 6. Path traversal in subpath
      expect(
        await expectReject(() =>
          tenantBAdapter.load({ projectKey, sessionId: "sess-b", subpath: `${traversalHop}/etc/passwd` }),
        ),
      ).toBe("invalid_store_key");

      // 7. Path traversal in projectKey
      expect(
        await expectReject(() =>
          tenantBAdapter.load({ projectKey: `${traversalHop}/tenant-a`, sessionId: "sess-b" }),
        ),
      ).toBe("invalid_store_key");

      // 8. Symlinked CLAUDE_CONFIG_DIR
      const symCfg = path.join(root, "sym-cfg");
      fs.symlinkSync(cfgA, symCfg);
      expect(
        await expectReject(() =>
          validateTenantClaudeConfigDir({
            claudeConfigDir: symCfg,
            workspaceHostDir: wsA,
            statfsTypeReader: () => EXT4_SUPER_MAGIC,
          }),
        ),
      ).toBe("config_dir_symlink");

      // 9. CLAUDE_CONFIG_DIR placed inside git workspace tree
      const insideWs = path.join(wsA, ".claude-cfg");
      fs.mkdirSync(insideWs, { mode: 0o700 });
      expect(
        await expectReject(() =>
          validateTenantClaudeConfigDir({
            claudeConfigDir: insideWs,
            workspaceHostDir: wsA,
            statfsTypeReader: () => EXT4_SUPER_MAGIC,
          }),
        ),
      ).toBe("config_dir_inside_git_tree");

      // 10. Identical valid CLAUDE_CODE_PROJECT_DIR_NAME collision across tenants
      await tenantAAdapter.append(
        { projectKey: "shared-valid-project-name", sessionId: "sess-collision" },
        [{ type: "user", uuid: "c-1", message: { role: "user", content: secretCanary } }],
      );
      expect(
        await expectReject(() =>
          store.loadStrictForTenant("tenant-b", {
            projectKey: "shared-valid-project-name",
            sessionId: "sess-collision",
          }),
        ),
      ).toBe("cross_tenant_denied");

      // 11. Cross-tenant applyPrefillGuard read attempt
      expect(
        await expectReject(() =>
          store.probePrefillForTenant("tenant-b", { projectKey, sessionId }),
        ),
      ).toBe("cross_tenant_denied");

      // 12. load() and listSubkeys() loadTimeoutMs fail closed without hanging
      store.setSimulatedDelayMs("tenant-a", 120);
      expect(
        await expectReject(() =>
          store.loadWithTimeout("tenant-a", { projectKey, sessionId }, 20),
        ),
      ).toBe("session_store_load_timeout");
      expect(
        await expectReject(() =>
          store.listSubkeysWithTimeout("tenant-a", { projectKey, sessionId }, 20),
        ),
      ).toBe("session_store_list_subkeys_timeout");
      store.setSimulatedDelayMs("tenant-a", 0);

      // Verify distinct codes and zero foreign bytes leaked
      expect(codes.size).toBeGreaterThanOrEqual(6);
      const bLoaded = await tenantBAdapter.load({ projectKey, sessionId });
      expect(bLoaded).toBeNull();
    } finally {
      await bridge.closeAll();
    }
  });

  it("handles missing/empty Node-2 dirs, trailing-newline valid JSONL vs truncated JSONL, batched/eager SIGKILL, mirror_error, durable _toolOrphanResetPending with dual clear points, support persona, and ADR-068 AC8 reconnect", async () => {
    const root = makeTempDir("s10-resume-");
    const store = new TenantScopedSessionStore();
    const tenantA = store.forTenant("tenant-a");

    // Missing (ENOENT) and empty Node-2 CLAUDE_CONFIG_DIR both classify as "empty" (caller-rebuild)
    const missingDir = path.join(root, "node2-missing");
    const emptyDir = path.join(root, "node2-empty");
    fs.mkdirSync(emptyDir, { mode: 0o700 });
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-1", claudeConfigDir: missingDir })).toBe("empty");
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-1", claudeConfigDir: emptyDir })).toBe("empty");

    // Valid JSONL ending with trailing newline is "clean", NOT "corrupt_jsonl"
    const projDir = path.join(emptyDir, "projects", "-workspace");
    fs.mkdirSync(projDir, { recursive: true });
    const cleanFile = path.join(projDir, "s-clean.jsonl");
    fs.writeFileSync(
      cleanFile,
      `${JSON.stringify({ type: "user", uuid: "u1", message: { role: "user", content: "hi" } })}\n` +
        `${JSON.stringify({ type: "assistant", uuid: "a1", message: { role: "assistant", content: [{ type: "text", text: "ok" }] } })}\n` +
        `${JSON.stringify({ type: "result", uuid: "r1", subtype: "success" })}\n\n`,
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-clean", claudeConfigDir: emptyDir })).toBe("clean");

    // Truncated trailing JSONL from mid-write SIGKILL classifies as "corrupt_jsonl"
    const corruptFile = path.join(projDir, "s-corrupt.jsonl");
    fs.writeFileSync(
      corruptFile,
      `${JSON.stringify({ type: "user", uuid: "u1", message: { role: "user", content: "hi" } })}\n{"type":"assistant","uuid":"a1","messa`,
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-corrupt", claudeConfigDir: emptyDir })).toBe("corrupt_jsonl");

    // Eager-flushed assistant + tool_use tail in SessionStore is caught via { dir, sessionStore }
    await tenantA.append(
      { projectKey: "-workspace", sessionId: "s-eager" },
      [
        { type: "user", uuid: "u1", message: { role: "user", content: "run tool" } },
        {
          type: "assistant",
          uuid: "a1",
          message: { role: "assistant", content: [{ type: "tool_use", id: "tu-1", name: "Read", input: {} }] },
        },
      ],
    );
    expect(
      await probeTranscriptTail({ dir: "/workspace", sessionId: "s-eager", sessionStore: tenantA }),
    ).toBe("tool_use_orphan");

    // Durable _toolOrphanResetPending survives simulated control-plane restart & clears only on BOTH clear points
    const durableLatchStore = new Map<string, boolean>();
    const coord1 = new ControlPlaneResumeCoordinator({
      durableToolOrphanStore: durableLatchStore,
    });
    const history = [
      { id: "m1", role: "user" as const, content: "Turn 1 hello" },
      { id: "m2", role: "assistant" as const, content: "Turn 1 reply" },
      { id: "m3", role: "user" as const, content: "Turn 2 follow-up" },
    ];

    const planOrphan = await coord1.prepareResume({
      conversationId: "conv-1",
      sessionId: "s-eager",
      dir: "/workspace",
      sessionStore: tenantA,
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(planOrphan.action).toBe("drop_resume_db_replay");
    expect(planOrphan.reason).toBe("tool_use_orphan");
    expect(planOrphan.toolOrphanResetPending).toBe(true);
    expect(planOrphan.replayedPrompt).not.toContain("Turn 2 follow-up"); // excludeMessageId dedup

    // Simulate control-plane restart (brand-new coordinator sharing durableLatchStore)
    const coord2 = new ControlPlaneResumeCoordinator({
      durableToolOrphanStore: durableLatchStore,
    });
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(true);

    // Auth failure at turn end must NOT clear the latch
    coord2.onTextTurnEnd("conv-1", true);
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(true);

    // Valid onTextTurnEnd(!authFailure) clears the latch
    coord2.onTextTurnEnd("conv-1", false);
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(false);

    // Re-arm and verify second clear point: onSessionIdCaptured
    coord2.armToolOrphanReset("conv-1");
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(true);
    coord2.onSessionIdCaptured("conv-1", "s-fresh-2");
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(false);

    // Guard 2 Mutation Row 2b: mirror_error before SIGKILL forces fail-closed DB replay
    coord2.recordMirrorError("conv-mirror");
    const mirrorPlan = await coord2.prepareResume({
      conversationId: "conv-mirror",
      sessionId: "s-clean",
      dir: "/workspace",
      claudeConfigDir: emptyDir,
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(mirrorPlan.action).toBe("drop_resume_db_replay");
    expect(mirrorPlan.reason).toBe("mirror_error_degraded");

    // Pre-spawn corrupt_jsonl -> 0 wasted spawns; mid-stream SDK_STALE_RESUME_SESSION_ID -> single retry
    const preSpawnCorrupt = await coord2.prepareResume({
      conversationId: "conv-corrupt",
      sessionId: "s-corrupt",
      dir: "/workspace",
      claudeConfigDir: emptyDir,
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(preSpawnCorrupt.action).toBe("drop_resume_db_replay");
    expect(preSpawnCorrupt.wastedSpawns).toBe(0);

    const stale1 = coord2.handleStaleResumeError("conv-stale", SDK_STALE_RESUME_SESSION_ID, 0);
    expect(stale1.shouldRetryFresh).toBe(true);
    expect(stale1.staleResumeRetries).toBe(1);
    const stale2 = coord2.handleStaleResumeError("conv-stale", SDK_STALE_RESUME_SESSION_ID, 1);
    expect(stale2.shouldRetryFresh).toBe(false);

    // Support persona (ADR-113) suppresses context_reset; ADR-068 AC8 reconnect suppresses re-greeting
    const supportPlan = await coord2.prepareResume({
      conversationId: "conv-support",
      sessionId: "s-missing",
      dir: "/workspace",
      claudeConfigDir: missingDir,
      persona: "support",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(supportPlan.emitContextReset).toBe(false);
    expect(coord2.handleWsAuthOkReconnect({ priorTurns: 2, resumed: true })).toEqual({
      emitGreeting: false,
      reattached: true,
    });
  });

  it("Guard 2 Mutation Rows 2, 3, 4, & 5: enforces active-window quiesce-before-replication across 3 drain states, 3/3 ephemeral gate cancel <= 500ms + ADR-309 durability, and deleteSession subagent-subkey cascade", async () => {
    // 1. Approval gates: 3/3 ephemeral gates cancelled <= 500 ms (activeTimersCount === 0) + ADR-309 durable preservation
    const gates = new ApprovalGateLifecycleManager();
    gates.registerEphemeralGate("gate-canUseTool", "canUseTool", 10_000);
    gates.registerEphemeralGate("gate-review", "review", 10_000);
    gates.registerEphemeralGate("gate-autonomous", "autonomous_disclosure", 10_000);
    gates.grantExecutionToken("grant-1");

    const durable = gates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-1",
      toolName: "gh_pr_merge",
      argsCanonical: '{"pr":15059}',
    });

    const cancelRes = gates.cancelAllEphemeralOnCrash("SIGKILL");
    expect(cancelRes.cancelledCount).toBe(3);
    expect(cancelRes.expectedCount).toBe(3);
    expect(cancelRes.maxCancelMs).toBeLessThanOrEqual(500);
    expect(cancelRes.p95CancelMs).toBeLessThanOrEqual(100);
    expect(cancelRes.activeTimersCount).toBe(0);
    expect(cancelRes.leakedGrants).toBe(0);

    // Durable ADR-309 row remains pending without auto-execution
    expect(gates.getDurableApprovalStatus(durable.requestId)).toBe("pending");
    // Mutation Row 4: mutated args / wrong tenant / wrong conversation rejected
    expect(() =>
      gates.consumeDurableApproval({
        requestId: durable.requestId,
        tenantId: "tenant-a",
        conversationId: "conv-1",
        toolName: "gh_pr_merge",
        argsCanonical: '{"pr":99999}',
        hmacSignature: durable.hmacSignature,
      }),
    ).toThrow(/approval_binding_mismatch/);
    expect(() =>
      gates.consumeDurableApproval({
        requestId: durable.requestId,
        tenantId: "tenant-b",
        conversationId: "conv-1",
        toolName: "gh_pr_merge",
        argsCanonical: '{"pr":15059}',
        hmacSignature: durable.hmacSignature,
      }),
    ).toThrow(/approval_binding_mismatch/);

    // Byte-identical re-proposal consumes exactly once; replay rejected
    expect(
      gates.consumeDurableApproval({
        requestId: durable.requestId,
        tenantId: "tenant-a",
        conversationId: "conv-1",
        toolName: "gh_pr_merge",
        argsCanonical: '{"pr":15059}',
        hmacSignature: durable.hmacSignature,
      }),
    ).toBe("consumed");
    expect(() =>
      gates.consumeDurableApproval({
        requestId: durable.requestId,
        tenantId: "tenant-a",
        conversationId: "conv-1",
        toolName: "gh_pr_merge",
        argsCanonical: '{"pr":15059}',
        hmacSignature: durable.hmacSignature,
      }),
    ).toThrow(/approval_already_consumed/);

    // Mutation Row 3a: simulated leaked gate detected fail-closed
    expect(() => gates.assertNoLeakedEphemeralGates({ ...cancelRes, cancelledCount: 2 })).toThrow(
      /approval_gate_leak/,
    );

    // Mutation Row 3b: deleteSession cascades all subagent subkeys and summaries
    const store = new TenantScopedSessionStore();
    const tA = store.forTenant("tenant-a");
    await tA.append({ projectKey: "-workspace", sessionId: "s-del" }, [{ type: "user", uuid: "u1" }]);
    await tA.append(
      { projectKey: "-workspace", sessionId: "s-del", subpath: "subagents/a1" },
      [{ type: "user", uuid: "u2" }],
    );
    await tA.append(
      { projectKey: "-workspace", sessionId: "s-del", subpath: "subagents/a2" },
      [{ type: "user", uuid: "u3" }],
    );
    expect(await tA.listSubkeys?.({ projectKey: "-workspace", sessionId: "s-del" })).toHaveLength(2);
    await tA.delete?.({ projectKey: "-workspace", sessionId: "s-del" });
    expect(await tA.load({ projectKey: "-workspace", sessionId: "s-del" })).toBeNull();
    expect(await tA.listSubkeys?.({ projectKey: "-workspace", sessionId: "s-del" })).toEqual([]);
    expect(store.countOrphanedSubkeys("tenant-a", "-workspace", "s-del")).toBe(0);

    // Mutation Row 4b: vacuous canary scanner (positiveControlFound: false) fails closed
    expect(() => scanForTenantCanary(["clean"], "CANARY_XYZ", false)).toThrow(/vacuous_canary_scan/);

    // 2. Two-Tier Deploy/Drain across all 3 states + active-window quiesce-before-replication assertion
    const drainCoord = new DeployDrainCoordinator({ containerSigtermCeilingMs: 8_000 });
    expect(drainCoord.containerSigtermCeilingMs).toBe(8_000);

    // State 1: idle -> immediate drained exit
    const idleRes = await drainCoord.drain({
      sessionState: "idle",
      graceMs: 1_500,
      onQuiesce: async () => {
        // immediate quiesce for idle session
      },
      onReplicateGitData: async () => {
        // replication runs after quiesce
      },
    });
    expect(idleRes.outcome).toBe("drained");
    expect(idleRes.quiescedBeforeReplication).toBe(true);
    expect(idleRes.wsCloseCode).toBe(1001);

    // State 2: active within graceMs -> active-window assertion proves replication cannot start while quiesce pending
    const events: string[] = [];
    const quiesceHandle: { release: () => void } = {
      release: () => {
        // assigned synchronously by Promise executor below
      },
    };
    const quiesceGate = new Promise<void>((resolve) => {
      quiesceHandle.release = resolve;
    });

    const activePromise = drainCoord.drain({
      sessionState: "active",
      graceMs: 1_500,
      onQuiesce: async () => {
        events.push("quiesce_started");
        await quiesceGate;
        events.push("executor_quiesced");
      },
      onReplicateGitData: async () => {
        events.push("git_data_replicate_started");
      },
    });

    await new Promise((r) => setTimeout(r, 15));
    // While quiesceGate is unresolved, replication MUST NOT have started AND premature start throws
    expect(events).toEqual(["quiesce_started"]);
    expect(() => drainCoord.assertCanStartReplication()).toThrow(/quiesce_order_violation/);
    quiesceHandle.release();

    const activeRes = await activePromise;
    expect(activeRes.outcome).toBe("drained");
    expect(activeRes.quiescedBeforeReplication).toBe(true);
    expect(events).toEqual(["quiesce_started", "executor_quiesced", "git_data_replicate_started"]);

    // State 3: stuck / awaitingUser exceeding graceMs -> escalates SIGTERM -> SIGKILL + cancels ephemeral gates
    const stuckGates = new ApprovalGateLifecycleManager();
    stuckGates.registerEphemeralGate("stuck-1", "canUseTool", 10_000);
    const stuckDurable = stuckGates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-stuck",
      toolName: "deploy",
      argsCanonical: '{"env":"prod"}',
    });

    const stuckRes = await drainCoord.drain({
      sessionState: "awaitingUser",
      graceMs: 30,
      onQuiesce: async () => {
        await new Promise((r) => setTimeout(r, 200));
      },
      onReplicateGitData: async () => {
        // runs only after forced SIGKILL quiesce
      },
      approvalGateManager: stuckGates,
    });
    expect(stuckRes.outcome).toBe("escalated_sigkill");
    expect(stuckRes.quiescedBeforeReplication).toBe(true);
    expect(stuckRes.ephemeralGatesCancelled).toBe(1);
    expect(stuckGates.getDurableApprovalStatus(stuckDurable.requestId)).toBe("pending");
  });
});
