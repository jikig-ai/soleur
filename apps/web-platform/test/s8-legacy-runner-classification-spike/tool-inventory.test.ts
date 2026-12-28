/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Live AST Inventory, Transitive Secret-Custody
 * Classification, & In-Process Residual Exposure Tests (S8-1, S8-2, S8-5).
 */
import { describe, expect, it } from "vitest";
import {
  KNOWN_PLUGIN_HTTP_MCP_SERVERS,
  runS8Inventory,
  TOOL_FAMILY_SPECS,
} from "./tool-inventory";

describe("S8-1, S8-2, S8-5: Live AST MCP tool-family classification & residual exposure inventory", () => {
  const report = runS8Inventory();

  it("S8-1: discovers 100% of SDK MCP tool() definitions and TOOL_TIER_MAP entries with zero drift", () => {
    expect(report.discoveredTools.length).toBeGreaterThanOrEqual(50);
    expect(report.tierEntries.length).toBeGreaterThanOrEqual(50);
    expect(report.unclassifiedTools).toEqual([]);
    expect(report.phantomSpecTools).toEqual([]);
    expect(report.unmappedTierTools).toEqual([]);

    // Explicit accounting of the 4 defined-but-unwired conversations-tools.ts siblings
    expect(report.runnerWiring.agentRunnerPushesConversationsLookupOnly).toBe(true);
    const convUnwired = report.familyReports.find(
      (f) => f.familyId === "conversations-unwired-siblings",
    );
    expect(convUnwired).toBeDefined();
    expect(convUnwired?.placement).toBe("left-out");
    expect(convUnwired?.discoveredTools.map((d) => d.toolName).sort()).toEqual([
      "conversation_archive",
      "conversation_unarchive",
      "conversation_update_status",
      "conversations_list",
    ]);
    expect([...(convUnwired?.unwiredTools ?? [])].sort()).toEqual([
      "conversation_archive",
      "conversation_unarchive",
      "conversation_update_status",
      "conversations_list",
    ]);

    // External plugin.json HTTP MCPs: legacy reads pluginJson.mcpServers; cc pins []
    expect(report.runnerWiring.agentRunnerReadsPluginMcpServers).toBe(true);
    expect(report.runnerWiring.ccDispatcherPinsEmptyPluginMcp).toBe(true);
    expect(KNOWN_PLUGIN_HTTP_MCP_SERVERS).toEqual([
      "context7",
      "cloudflare",
      "vercel",
      "stripe",
    ]);
  });

  it("S8-2: proves narrate-tool.ts is the sole pure in-executor family and every rpc-proxy family has privileged closure evidence", () => {
    const inExecutor = report.familyReports.filter((f) => f.placement === "in-executor");
    expect(inExecutor.map((f) => f.familyId)).toEqual(["narrate"]);
    expect(inExecutor[0].transitiveFileCount).toBe(1);
    expect(inExecutor[0].sensitiveCapabilities).toEqual([]);
    expect(inExecutor[0].unresolvedEdges).toEqual([]);

    // Every rpc-proxy family must exhibit verified privileged transitive closure
    const rpcProxy = report.familyReports.filter((f) => f.placement === "rpc-proxy");
    expect(rpcProxy.length).toBeGreaterThanOrEqual(13);
    for (const fam of rpcProxy) {
      expect(
        fam.sensitiveCapabilities.length,
        `${fam.familyId} must have verified privileged closure evidence`,
      ).toBeGreaterThan(0);
    }

    // Specific security-critical custody invariants
    const byId = new Map(report.familyReports.map((f) => [f.familyId, f]));
    expect(byId.get("kb-semantic")?.sensitiveCapabilities).toContain("shared_embedder");
    expect(byId.get("kb-semantic")?.remoteFsDisposition).toBe("shared-luks-stage1-host-daemon-stage3");
    expect(byId.get("github-cc-push")?.sensitiveCapabilities).toContain("approval_grants");
    expect(byId.get("github-cc-push")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("c4-concierge")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("kb-share")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("account")?.sensitiveCapabilities).toContain("dsar_or_delete");
    expect(byId.get("account")?.sensitiveCapabilities).toContain("service_role");
    expect(byId.get("routines")?.sensitiveCapabilities).toContain("service_role");
    expect(byId.get("routines")?.sensitiveCapabilities).toContain("inngest");
    expect(byId.get("email-triage")?.sensitiveCapabilities).toContain("outbound_email");

    // Demonstrate WHY .service-role-allowlist alone is insufficient for a second bundle:
    // families like crm, email-triage, inbox, auth-status, workspace-settings, and conversations-lookup
    // are NOT in .service-role-allowlist directly, yet transitively reach lib/supabase/service.ts.
    for (const transitiveOnly of [
      "crm",
      "email-triage",
      "inbox",
      "auth-status",
      "workspace-settings",
      "conversations-lookup",
    ]) {
      const fam = byId.get(transitiveOnly);
      expect(fam?.directServiceRoleAllowlisted).toBe(false);
      expect(fam?.sensitiveCapabilities).toContain("service_role");
      expect(fam?.sensitiveCapabilities).toContain("tenant_jwt");
    }

    // Left-out surfaces verified
    expect(byId.get("plausible")?.placement).toBe("left-out");
    expect(byId.get("plausible")?.sensitiveCapabilities).toContain("plausible_byok");
    expect(report.runnerWiring.ccRouterTier3Denylist).toEqual([
      "mcp__soleur_platform__plausible_create_site",
      "mcp__soleur_platform__plausible_add_goal",
      "mcp__soleur_platform__plausible_get_stats",
    ]);
    expect(byId.get("credential-vend-sentinel")?.placement).toBe("left-out");
    expect(byId.get("plugin-http-mcp-servers")?.placement).toBe("left-out");
  });

  it("S8-5: enumerates every remaining in-process SDK/CLI caller with verified file:line citations", () => {
    const residualFiles = new Set(report.residuals.map((r) => r.file));
    expect(residualFiles.has("server/agent-runner.ts")).toBe(true);
    expect(residualFiles.has("server/pdf-chapter-router.ts")).toBe(true);
    expect(residualFiles.has("server/agent-prefill-guard.ts")).toBe(true);
    expect(residualFiles.has("server/inngest/functions/agent-on-spawn-requested.ts")).toBe(true);

    const cronResiduals = report.residuals.filter((r) => r.mechanism === "cron-claude-cli-spawn");
    expect(cronResiduals.length).toBeGreaterThanOrEqual(4);

    // Every residual has a real positive line number and remediation stage
    for (const r of report.residuals) {
      expect(r.line).toBeGreaterThan(0);
      expect(["Stage 1", "Stage 2", "Stage 3"]).toContain(r.remediationStage);
    }

    // Sanity check: spec table covers all families cleanly
    expect(TOOL_FAMILY_SPECS.length).toBe(20);
  });
});
