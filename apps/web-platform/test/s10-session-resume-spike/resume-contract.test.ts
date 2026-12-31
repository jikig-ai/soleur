/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Guard 2: Cross-Tenant
 * Transcript / SessionStore Isolation, Four-Scenario Resume State Machine,
 * Approval-Gate Cancellation + ADR-309 Durability, & Two-Tier Deploy/Drain
 * Quiesce-Ordering Unit & Mutation Suite.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  ApprovalGateLifecycleManager,
  ControlPlaneResumeCoordinator,
  DeployDrainCoordinator,
  RemoteSessionStoreRpcBridge,
  ResumeContractError,
  SDK_STALE_RESUME_SESSION_ID,
  TenantScopedSessionStore,
  buildBoundedDbReplayPrompt,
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
  vi.useRealTimers();
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe("S10 Guard 2a: TenantScopedSessionStore & RemoteSessionStoreRpcBridge isolation", () => {
  it("positive controls: accepts valid 0700 CLAUDE_CONFIG_DIR, tenant-own RPC append/load/delete, idempotent uuid append, and summary/subkey cascade", async () => {
    const root = makeTempDir("s10-pos-");
    const wsA = path.join(root, "ws-a");
    const cfgA = path.join(root, "cfg-a");
    fs.mkdirSync(wsA, { mode: 0o755 });
    fs.mkdirSync(cfgA, { mode: 0o700 });

    const validated = validateTenantClaudeConfigDir({
      claudeConfigDir: cfgA,
      workspaceHostDir: wsA,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(validated).toBe(fs.realpathSync(cfgA));

    const store = new TenantScopedSessionStore();
    const tA = store.forTenant("tenant-a");

    // Empty append creates no phantom session bucket
    await tA.append({ projectKey: "-workspace", sessionId: "empty-sess" }, []);
    expect(await tA.listSessions?.("-workspace")).toEqual([]);

    // Duplicate uuid is deduplicated while non-uuid entries pass through
    await tA.append({ projectKey: "-workspace", sessionId: "s-idem" }, [
      { type: "user", uuid: "u-dup", message: { role: "user", content: "first" } },
      { type: "user", uuid: "u-dup", message: { role: "user", content: "duplicate" } },
      { type: "system", message: { text: "no-uuid-1" } },
      { type: "system", message: { text: "no-uuid-2" } },
    ]);
    const loaded = await tA.load({ projectKey: "-workspace", sessionId: "s-idem" });
    expect(loaded).toHaveLength(3);

    // Valid per-socket RPC round-trip on sockA; omitted-tenantId read on sockB sees null
    const bridge = new RemoteSessionStoreRpcBridge(store);
    const sockA = path.join(root, "a.sock");
    const sockB = path.join(root, "b.sock");
    await bridge.listenForTenant("tenant-a", sockA);
    await bridge.listenForTenant("tenant-b", sockB);
    try {
      const appendResp = await bridge.invokeRawRpcOverSocket(sockA, {
        op: "append",
        key: { projectKey: "-workspace", sessionId: "s-rpc" },
        entries: [{ type: "user", uuid: "rpc-1", message: { role: "user", content: "hello-a" } }],
      });
      expect(appendResp.ok).toBe(true);

      const loadOwn = await bridge.invokeRawRpcOverSocket(sockA, {
        op: "load",
        key: { projectKey: "-workspace", sessionId: "s-rpc" },
      });
      expect(loadOwn.ok).toBe(true);
      expect(Array.isArray(loadOwn.result)).toBe(true);
      expect(loadOwn.result).toHaveLength(1);

      const loadOther = await bridge.invokeRawRpcOverSocket(sockB, {
        op: "load",
        key: { projectKey: "-workspace", sessionId: "s-rpc" },
      });
      expect(loadOther.ok).toBe(true);
      expect(loadOther.result).toBeNull();
    } finally {
      await bridge.closeAll();
    }

    // deleteSession cascades all subagent subkeys and summaries
    await tA.append({ projectKey: "-workspace", sessionId: "s-del" }, [{ type: "user", uuid: "u1" }]);
    await tA.append(
      { projectKey: "-workspace", sessionId: "s-del", subpath: "subagents/a1" },
      [{ type: "user", uuid: "u2" }],
    );
    await tA.append(
      { projectKey: "-workspace", sessionId: "s-del", subpath: "subagents/a2" },
      [{ type: "user", uuid: "u3" }],
    );
    store.setSummaryForTenant("tenant-a", { projectKey: "-workspace", sessionId: "s-del" }, "summary-text");
    expect(await tA.listSubkeys?.({ projectKey: "-workspace", sessionId: "s-del" })).toHaveLength(2);
    expect(store.getSummaryForTenant("tenant-a", { projectKey: "-workspace", sessionId: "s-del" })).toBe(
      "summary-text",
    );

    await tA.delete?.({ projectKey: "-workspace", sessionId: "s-del" });
    expect(await tA.load({ projectKey: "-workspace", sessionId: "s-del" })).toBeNull();
    expect(await tA.listSubkeys?.({ projectKey: "-workspace", sessionId: "s-del" })).toEqual([]);
    expect(store.getSummaryForTenant("tenant-a", { projectKey: "-workspace", sessionId: "s-del" })).toBeNull();
    expect(store.countOrphanedSubkeys("tenant-a", "-workspace", "s-del")).toBe(0);
  });

  it("Guard 2 Mutation Row 1 (RED): rejects >= 10 distinct cross-tenant, RPC type-confusion, & traversal attacks with distinct error codes and 0 foreign bytes read", async () => {
    const root = makeTempDir("s10-iso-");
    const wsA = path.join(root, "ws-a");
    const cfgA = path.join(root, "cfg-a");
    fs.mkdirSync(wsA, { mode: 0o755 });
    fs.mkdirSync(cfgA, { mode: 0o700 });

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
    const sockB = path.join(root, "b-session-store.sock");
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

      // 1-4. Foreign sessionId via strict load, getSessionMessages, listSubkeys, deleteSession
      expect(await expectReject(() => store.loadStrictForTenant("tenant-b", { projectKey, sessionId }))).toBe(
        "cross_tenant_denied",
      );
      expect(await expectReject(() => store.getSessionMessagesForTenant("tenant-b", projectKey, sessionId))).toBe(
        "cross_tenant_denied",
      );
      expect(await expectReject(() => store.listSubkeysStrictForTenant("tenant-b", { projectKey, sessionId }))).toBe(
        "cross_tenant_denied",
      );
      expect(await expectReject(() => store.deleteStrictForTenant("tenant-b", { projectKey, sessionId }))).toBe(
        "cross_tenant_denied",
      );

      // 5. Client-spoofed tenantId over Tenant B's per-socket RPC bridge
      const spoofResp = await bridge.invokeRawRpcOverSocket(sockB, {
        op: "load",
        tenantId: "tenant-a",
        key: { projectKey, sessionId },
      });
      expect(spoofResp.ok).toBe(false);
      expect(spoofResp.errorCode).toBe("rpc_tenant_spoof_rejected");
      codes.add(spoofResp.errorCode ?? "");

      // 5b. Type-confusion [".."] traversal & malformed entries over raw RPC JSON
      const arrayTraversalResp = await bridge.invokeRawRpcOverSocket(sockB, {
        op: "load",
        key: { projectKey: [".."], sessionId: "sess-b" },
      });
      expect(arrayTraversalResp.ok).toBe(false);
      expect(arrayTraversalResp.errorCode).toBe("invalid_store_key");

      const nullEntryResp = await bridge.invokeRawRpcOverSocket(sockB, {
        op: "append",
        key: { projectKey, sessionId: "sess-null-entry" },
        entries: [{ type: "user", uuid: "ok-1" }, null],
      });
      expect(nullEntryResp.ok).toBe(false);
      expect(nullEntryResp.errorCode).toBe("invalid_store_key");
      expect(await tenantBAdapter.load({ projectKey, sessionId: "sess-null-entry" })).toBeNull();

      // 6-7. Path traversal in subpath & projectKey
      expect(
        await expectReject(() =>
          tenantBAdapter.load({ projectKey, sessionId: "sess-b", subpath: `${traversalHop}/etc/passwd` }),
        ),
      ).toBe("invalid_store_key");
      expect(
        await expectReject(() =>
          tenantBAdapter.load({ projectKey: `${traversalHop}/tenant-a`, sessionId: "sess-b" }),
        ),
      ).toBe("invalid_store_key");

      // 8. Symlinked & unreadable CLAUDE_CONFIG_DIR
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
      expect(
        await expectReject(() =>
          validateTenantClaudeConfigDir({
            claudeConfigDir: path.join(root, "missing-cfg"),
            workspaceHostDir: wsA,
            statfsTypeReader: () => EXT4_SUPER_MAGIC,
          }),
        ),
      ).toBe("config_dir_unreadable");

      // 9. CLAUDE_CONFIG_DIR inside workspace AND reverse (ancestor of workspace)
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

      const parentCfg = path.join(root, "parent-cfg");
      const childWs = path.join(parentCfg, "ws-child");
      fs.mkdirSync(parentCfg, { mode: 0o700 });
      fs.mkdirSync(childWs, { mode: 0o700 });
      expect(
        await expectReject(() =>
          validateTenantClaudeConfigDir({
            claudeConfigDir: parentCfg,
            workspaceHostDir: childWs,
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
      expect(await expectReject(() => store.probePrefillForTenant("tenant-b", { projectKey, sessionId }))).toBe(
        "cross_tenant_denied",
      );

      expect(codes.size).toBeGreaterThanOrEqual(6);
      expect(await tenantBAdapter.load({ projectKey, sessionId })).toBeNull();
    } finally {
      await bridge.closeAll();
    }
  });

  it("load() and listSubkeys() loadTimeoutMs fail closed deterministically under fake timers", async () => {
    vi.useFakeTimers();
    const store = new TenantScopedSessionStore();
    store.setSimulatedDelayMs("tenant-a", 120);

    const loadP = store
      .loadWithTimeout("tenant-a", { projectKey: "-workspace", sessionId: "s-1" }, 20)
      .catch((err: unknown) => err);
    await vi.advanceTimersByTimeAsync(25);
    const loadErr = await loadP;
    expect(loadErr).toBeInstanceOf(ResumeContractError);
    expect((loadErr as ResumeContractError).code).toBe("session_store_load_timeout");

    const subP = store
      .listSubkeysWithTimeout("tenant-a", { projectKey: "-workspace", sessionId: "s-1" }, 20)
      .catch((err: unknown) => err);
    await vi.advanceTimersByTimeAsync(25);
    const subErr = await subP;
    expect(subErr).toBeInstanceOf(ResumeContractError);
    expect((subErr as ResumeContractError).code).toBe("session_store_list_subkeys_timeout");
  });
});

describe("S10 Guard 2b: Transcript Tail Probe & ControlPlaneResumeCoordinator (P0-1 / UX-5 / UX-6)", () => {
  it("classifies missing/empty dirs, trailing-newline valid JSONL, truncated JSONL, metadata-only transcripts, multi-block assistant tool_use, and rejects symlinked JSONL", async () => {
    const root = makeTempDir("s10-tail-");
    const store = new TenantScopedSessionStore();
    const tenantA = store.forTenant("tenant-a");

    const missingDir = path.join(root, "node2-missing");
    const emptyDir = path.join(root, "node2-empty");
    fs.mkdirSync(emptyDir, { mode: 0o700 });
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-1", claudeConfigDir: missingDir })).toBe(
      "empty",
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-1", claudeConfigDir: emptyDir })).toBe(
      "empty",
    );

    const projDir = path.join(emptyDir, "projects", "-workspace");
    fs.mkdirSync(projDir, { recursive: true });
    fs.writeFileSync(
      path.join(projDir, "s-clean.jsonl"),
      `${JSON.stringify({ type: "user", uuid: "u1", message: { role: "user", content: "hi" } })}\n` +
        `${JSON.stringify({ type: "assistant", uuid: "a1", message: { role: "assistant", content: [{ type: "text", text: "ok" }] } })}\n` +
        `${JSON.stringify({ type: "result", uuid: "r1", subtype: "success" })}\n\n`,
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-clean", claudeConfigDir: emptyDir })).toBe(
      "clean",
    );

    fs.writeFileSync(
      path.join(projDir, "s-corrupt.jsonl"),
      `${JSON.stringify({ type: "user", uuid: "u1", message: { role: "user", content: "hi" } })}\n{"type":"assistant","uuid":"a1","messa`,
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-corrupt", claudeConfigDir: emptyDir })).toBe(
      "corrupt_jsonl",
    );

    // Symlinked JSONL file rejected via O_NOFOLLOW
    const targetSecret = path.join(root, "host-secret.txt");
    fs.writeFileSync(targetSecret, "secret\n");
    fs.symlinkSync(targetSecret, path.join(projDir, "s-sym.jsonl"));
    await expect(
      probeTranscriptTail({ dir: "/workspace", sessionId: "s-sym", claudeConfigDir: emptyDir }),
    ).rejects.toThrow(/config_dir_symlink/);

    // Metadata-only transcript classifies as "empty", never "clean"
    await tenantA.append(
      { projectKey: "-workspace", sessionId: "s-meta" },
      [{ type: "summary", uuid: "sum-1" }],
    );
    expect(await probeTranscriptTail({ dir: "/workspace", sessionId: "s-meta", sessionStore: tenantA })).toBe(
      "empty",
    );

    // Contiguous trailing assistant entries with tool_use followed by text still detect tool_use_orphan
    await tenantA.append({ projectKey: "-workspace", sessionId: "s-multi-assistant" }, [
      { type: "user", uuid: "u1", message: { role: "user", content: "run tool" } },
      {
        type: "assistant",
        uuid: "a1",
        message: { role: "assistant", content: [{ type: "tool_use", id: "tu-1", name: "Bash", input: {} }] },
      },
      {
        type: "assistant",
        uuid: "a2",
        message: { role: "assistant", content: [{ type: "text", text: "waiting" }] },
      },
    ]);
    expect(
      await probeTranscriptTail({ dir: "/workspace", sessionId: "s-multi-assistant", sessionStore: tenantA }),
    ).toBe("tool_use_orphan");
  });

  it("enforces Security P0-1 clean reset (no DB replay) on tool_use_orphan & durable latch across restart (even when sessionId is null) with dual clear points", async () => {
    const store = new TenantScopedSessionStore();
    const tenantA = store.forTenant("tenant-a");
    await tenantA.append({ projectKey: "-workspace", sessionId: "s-eager" }, [
      { type: "user", uuid: "u1", message: { role: "user", content: "run tool" } },
      {
        type: "assistant",
        uuid: "a1",
        message: { role: "assistant", content: [{ type: "tool_use", id: "tu-1", name: "Bash", input: {} }] },
      },
    ]);

    const durableLatchStore = new Map<string, boolean>();
    const coord1 = new ControlPlaneResumeCoordinator({ durableToolOrphanStore: durableLatchStore });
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
    expect(planOrphan.action).toBe("drop_resume_clean_reset");
    expect(planOrphan.reason).toBe("tool_use_orphan");
    expect(planOrphan.toolOrphanResetPending).toBe(true);
    expect(planOrphan.replayedPrompt).toBeNull();
    expect(planOrphan.contextResetNotice).toBe("CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN");
    expect(planOrphan.emitContextReset).toBe(true);

    // After control-plane restart with sessionId=null, latch STILL takes precedence over no_session_id
    const coord2 = new ControlPlaneResumeCoordinator({ durableToolOrphanStore: durableLatchStore });
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(true);
    const afterCrashNullSid = await coord2.prepareResume({
      conversationId: "conv-1",
      sessionId: null,
      dir: "/workspace",
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(afterCrashNullSid.action).toBe("drop_resume_clean_reset");
    expect(afterCrashNullSid.reason).toBe("tool_orphan_latch_active");
    expect(afterCrashNullSid.replayedPrompt).toBeNull();

    // Auth failure does NOT clear the latch; clean text turn end & sessionId capture both clear it
    coord2.onTextTurnEnd("conv-1", true);
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(true);
    coord2.onTextTurnEnd("conv-1", false);
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(false);

    coord2.armToolOrphanReset("conv-1");
    coord2.onSessionIdCaptured("conv-1", "s-fresh-2");
    expect(coord2.isToolOrphanResetPending("conv-1")).toBe(false);
  });

  it("enforces bounded DB replay (excludeMessageId + keeps newest turns over 32KB), UX-5/UX-6 context_reset honesty, mirror_error durability, stale-resume single retry, and ADR-068 AC8", async () => {
    const history = [
      { id: "m1", role: "user" as const, content: "Turn 1 hello" },
      { id: "m2", role: "assistant" as const, content: "Turn 1 reply" },
      { id: "m3", role: "user" as const, content: "Turn 2 follow-up" },
    ];
    const replay = buildBoundedDbReplayPrompt(history, "m3");
    expect(replay).toContain("Turn 1 hello");
    expect(replay).toContain("Turn 1 reply");
    expect(replay).not.toContain("Turn 2 follow-up");

    // Over 32KB budget: keeps newest messages and drops oldest
    const hugeHistory = Array.from({ length: 12 }, (_, idx) => ({
      id: `h-${idx}`,
      role: "user" as const,
      content: `MSG_${idx}_` + "x".repeat(3_500),
    }));
    const bounded = buildBoundedDbReplayPrompt(hugeHistory);
    expect(bounded).toContain("MSG_11_");
    expect(bounded).not.toContain("MSG_0_");

    const durableMirrorStore = new Set<string>();
    const coord = new ControlPlaneResumeCoordinator({ durableMirrorErrorStore: durableMirrorStore });

    // UX-6: brand-new empty conversation does NOT spam context_reset; drop-resume with prior history DOES
    const brandNew = await coord.prepareResume({
      conversationId: "conv-brand-new",
      sessionId: null,
      dir: "/workspace",
      persona: "command_center",
      dbHistory: [{ id: "only-current", role: "user", content: "first message" }],
      currentMessageId: "only-current",
    });
    expect(brandNew.emitContextReset).toBe(false);
    expect(brandNew.replayedPrompt).toBeNull();

    const dropWithPrior = await coord.prepareResume({
      conversationId: "conv-drop-prior",
      sessionId: null,
      dir: "/workspace",
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(dropWithPrior.emitContextReset).toBe(true);
    expect(dropWithPrior.replayedPrompt).toContain("Turn 1 hello");

    // UX-5: support persona suppresses context_reset even on drop-resume with prior history
    const supportPlan = await coord.prepareResume({
      conversationId: "conv-support",
      sessionId: null,
      dir: "/workspace",
      persona: "support",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(supportPlan.emitContextReset).toBe(false);

    // Clean transcript -> native_resume (no context_reset, no DB replay); corrupt_jsonl -> drop_resume_db_replay (0 wasted spawns)
    const root = makeTempDir("s10-coord-clean-corrupt-");
    const projDir = path.join(root, "projects", "-workspace");
    fs.mkdirSync(projDir, { recursive: true });
    fs.writeFileSync(
      path.join(projDir, "s-clean.jsonl"),
      `${JSON.stringify({ type: "user", uuid: "u1" })}\n${JSON.stringify({ type: "result", uuid: "r1" })}\n`,
    );
    fs.writeFileSync(path.join(projDir, "s-corrupt.jsonl"), '{"type":"assistant","partial');

    const cleanPlan = await coord.prepareResume({
      conversationId: "conv-clean",
      sessionId: "s-clean",
      dir: "/workspace",
      claudeConfigDir: root,
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(cleanPlan.action).toBe("native_resume");
    expect(cleanPlan.emitContextReset).toBe(false);
    expect(cleanPlan.replayedPrompt).toBeNull();

    const corruptPlan = await coord.prepareResume({
      conversationId: "conv-corrupt",
      sessionId: "s-corrupt",
      dir: "/workspace",
      claudeConfigDir: root,
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(corruptPlan.action).toBe("drop_resume_db_replay");
    expect(corruptPlan.reason).toBe("corrupt_jsonl");
    expect(corruptPlan.wastedSpawns).toBe(0);

    // Durable mirror_error survives coordinator restart
    coord.recordMirrorError("conv-mirror");
    const restarted = new ControlPlaneResumeCoordinator({ durableMirrorErrorStore: durableMirrorStore });
    const mirrorPlan = await restarted.prepareResume({
      conversationId: "conv-mirror",
      sessionId: "s-any",
      dir: "/workspace",
      persona: "command_center",
      dbHistory: history,
      currentMessageId: "m3",
    });
    expect(mirrorPlan.action).toBe("drop_resume_db_replay");
    expect(mirrorPlan.reason).toBe("mirror_error_degraded");

    // Stale resume single retry (#9538) + ADR-068 AC8 reconnect
    expect(restarted.handleStaleResumeError("conv-stale", SDK_STALE_RESUME_SESSION_ID, 0)).toEqual({
      shouldRetryFresh: true,
      staleResumeRetries: 1,
    });
    expect(restarted.handleStaleResumeError("conv-stale", SDK_STALE_RESUME_SESSION_ID, 1)).toEqual({
      shouldRetryFresh: false,
      staleResumeRetries: 1,
    });
    expect(restarted.handleStaleResumeError("conv-stale", "unrelated error", 0)).toEqual({
      shouldRetryFresh: false,
      staleResumeRetries: 0,
    });
    expect(restarted.handleWsAuthOkReconnect({ priorTurns: 2, resumed: true })).toEqual({
      emitGreeting: false,
      reattached: true,
    });
  });
});

describe("S10 Guard 2c: ApprovalGateLifecycleManager (Ephemeral Cancel + ADR-309 Invariants 2 & 3)", () => {
  it("aborts all 3 ephemeral gate AbortSignals with reason, cleans duplicate gateIds, and clears timers/grants", () => {
    const gates = new ApprovalGateLifecycleManager();
    const s1 = gates.registerEphemeralGate("gate-canUseTool", "canUseTool", 10_000);
    // Re-registering same gateId replaces previous timer cleanly without leaking
    const s1Replacement = gates.registerEphemeralGate("gate-canUseTool", "canUseTool", 10_000);
    const s2 = gates.registerEphemeralGate("gate-review", "review", 10_000);
    const s3 = gates.registerEphemeralGate("gate-autonomous", "autonomous_disclosure", 10_000);
    gates.grantExecutionToken("grant-1");

    const cancelRes = gates.cancelAllEphemeralOnCrash("SIGKILL");
    expect(cancelRes.cancelledCount).toBe(3);
    expect(cancelRes.expectedCount).toBe(3);
    expect(cancelRes.activeTimersCount).toBe(0);
    expect(cancelRes.leakedGrants).toBe(0);
    expect(s1.aborted).toBe(false);
    expect(s1Replacement.aborted).toBe(true);
    expect(s1Replacement.reason).toBe("SIGKILL");
    expect(s2.aborted).toBe(true);
    expect(s2.reason).toBe("SIGKILL");
    expect(s3.aborted).toBe(true);
    expect(s3.reason).toBe("SIGKILL");

    expect(() => gates.assertNoLeakedEphemeralGates({ ...cancelRes, cancelledCount: 2 })).toThrow(
      /approval_gate_leak/,
    );
    expect(() => scanForTenantCanary(["clean"], "CANARY_XYZ", false)).toThrow(/vacuous_canary_scan/);
  });

  it("enforces ADR-309 Invariants 2 & 3 (rejects pending/rejected/expired consumption; approves -> binds -> consumes once -> rejects replay)", () => {
    const gates = new ApprovalGateLifecycleManager();
    const now = 1_700_000_000_000;
    const durable = gates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-1",
      toolName: "gh_pr_merge",
      argsCanonical: '{"pr":15059}',
      ttlMs: 60_000,
      nowMs: now,
    });

    // Pending row MUST NOT be directly consumable without explicit Owner approval
    expect(gates.getDurableApprovalStatus(durable.requestId)).toBe("pending");
    expect(() =>
      gates.consumeDurableApproval({ ...durable, nowMs: now + 100 }),
    ).toThrow(/approval_not_approved/);

    // Explicit Owner approval enables binding-checked single-use consumption
    expect(gates.decideDurableApproval(durable.requestId, "approved", now + 200)).toBe("approved");

    // Mutated args / wrong tenant / expired rejected fail-closed
    expect(() =>
      gates.consumeDurableApproval({ ...durable, argsCanonical: '{"pr":99999}', nowMs: now + 300 }),
    ).toThrow(/approval_binding_mismatch/);
    expect(() =>
      gates.consumeDurableApproval({ ...durable, tenantId: "tenant-b", nowMs: now + 300 }),
    ).toThrow(/approval_binding_mismatch/);

    expect(gates.consumeDurableApproval({ ...durable, nowMs: now + 400 })).toBe("consumed");
    expect(() =>
      gates.consumeDurableApproval({ ...durable, nowMs: now + 500 }),
    ).toThrow(/approval_already_consumed/);

    // Expiry & Owner revoke transitions
    const expRow = gates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-exp",
      toolName: "deploy",
      argsCanonical: "{}",
      ttlMs: 1_000,
      nowMs: now,
    });
    gates.decideDurableApproval(expRow.requestId, "approved", now + 500);
    expect(() =>
      gates.consumeDurableApproval({ ...expRow, nowMs: now + 2_000 }),
    ).toThrow(/approval_expired/);
    expect(gates.getDurableApprovalStatus(expRow.requestId)).toBe("expired");

    const revRow = gates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-rev",
      toolName: "deploy",
      argsCanonical: "{}",
      ttlMs: 60_000,
      nowMs: now,
    });
    gates.decideDurableApproval(revRow.requestId, "approved", now + 100);
    gates.decideDurableApproval(revRow.requestId, "rejected", now + 200);
    expect(() =>
      gates.consumeDurableApproval({ ...revRow, nowMs: now + 300 }),
    ).toThrow(/approval_not_approved/);
    // Post-TTL call on already-rejected row preserves terminal 'rejected' status
    expect(() =>
      gates.consumeDurableApproval({ ...revRow, nowMs: now + 120_000 }),
    ).toThrow(/approval_not_approved/);
    expect(gates.getDurableApprovalStatus(revRow.requestId)).toBe("rejected");
  });
});

describe("S10 Guard 2d: Two-Tier DeployDrainCoordinator (Deterministic Deferred & Fake-Timer Ordering)", () => {
  it("enforces idle drain and active-window quiesce-before-replication barrier without wall-clock sleeps", async () => {
    const drainCoord = new DeployDrainCoordinator({ containerSigtermCeilingMs: 8_000 });

    const idleEvents: string[] = [];
    const idleRes = await drainCoord.drain({
      sessionState: "idle",
      graceMs: 1_500,
      onQuiesce: async () => {
        idleEvents.push("idle_quiesced");
      },
      onReplicateGitData: async () => {
        idleEvents.push("idle_replicated");
      },
    });
    expect(idleRes.outcome).toBe("drained");
    expect(idleRes.quiescedBeforeReplication).toBe(true);
    expect(idleRes.wsCloseCode).toBe(1001);
    expect(idleEvents).toEqual(["idle_quiesced", "idle_replicated"]);

    const events: string[] = [];
    const startedHandle: { resolve: () => void } = {
      resolve: () => {
        // assigned synchronously below
      },
    };
    const quiesceStarted = new Promise<void>((resolve) => {
      startedHandle.resolve = resolve;
    });
    const releaseHandle: { release: () => void } = {
      release: () => {
        // assigned synchronously below
      },
    };
    const quiesceGate = new Promise<void>((resolve) => {
      releaseHandle.release = resolve;
    });

    const activePromise = drainCoord.drain({
      sessionState: "active",
      graceMs: 1_500,
      onQuiesce: async () => {
        events.push("quiesce_started");
        startedHandle.resolve();
        await quiesceGate;
        events.push("executor_quiesced");
      },
      onReplicateGitData: async () => {
        events.push("git_data_replicate_started");
      },
    });

    await quiesceStarted;
    expect(events).toEqual(["quiesce_started"]);
    expect(() => drainCoord.assertCanStartReplication()).toThrow(/quiesce_order_violation/);
    releaseHandle.release();

    const activeRes = await activePromise;
    expect(activeRes.outcome).toBe("drained");
    expect(activeRes.quiescedBeforeReplication).toBe(true);
    expect(events).toEqual(["quiesce_started", "executor_quiesced", "git_data_replicate_started"]);
  });

  it("escalates stuck awaitingUser drain via onForceKill strictly before replication under fake timers and rethrows unexpected onQuiesce errors", async () => {
    vi.useFakeTimers();
    const drainCoord = new DeployDrainCoordinator({ containerSigtermCeilingMs: 8_000 });
    const stuckGates = new ApprovalGateLifecycleManager();
    const stuckSignal = stuckGates.registerEphemeralGate("stuck-1", "canUseTool", 10_000);
    const stuckDurable = stuckGates.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-stuck",
      toolName: "deploy",
      argsCanonical: '{"env":"prod"}',
    });

    const events: string[] = [];
    const stuckPromise = drainCoord.drain({
      sessionState: "awaitingUser",
      graceMs: 30,
      onQuiesce: () => {
        events.push("quiesce_started");
        return new Promise<void>(() => {
          // hangs past graceMs to trigger SIGKILL escalation
        });
      },
      onForceKill: async () => {
        expect(() => drainCoord.assertCanStartReplication()).toThrow(/quiesce_order_violation/);
        events.push("force_kill_completed");
      },
      onReplicateGitData: async () => {
        events.push("git_data_replicate_started");
      },
      approvalGateManager: stuckGates,
    });

    await vi.advanceTimersByTimeAsync(35);
    const stuckRes = await stuckPromise;
    expect(stuckRes.outcome).toBe("escalated_sigkill");
    expect(stuckRes.quiescedBeforeReplication).toBe(true);
    expect(stuckRes.ephemeralGatesCancelled).toBe(1);
    expect(stuckSignal.aborted).toBe(true);
    expect(stuckGates.getDurableApprovalStatus(stuckDurable.requestId)).toBe("pending");
    expect(events).toEqual(["quiesce_started", "force_kill_completed", "git_data_replicate_started"]);

    // Unexpected onQuiesce error must NOT be misclassified as escalated_sigkill or start replication
    let replicated = false;
    await expect(
      drainCoord.drain({
        sessionState: "active",
        graceMs: 100,
        onQuiesce: async () => {
          throw new Error("unexpected_quiesce_io_fault");
        },
        onReplicateGitData: async () => {
          replicated = true;
        },
      }),
    ).rejects.toThrow("unexpected_quiesce_io_fault");
    expect(replicated).toBe(false);
  });
});
