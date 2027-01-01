/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Live AST Inventory, Transitive Secret-Custody
 * Classification, & In-Process Residual Exposure Tests (S8-1, S8-2, S8-5).
 */
import { beforeAll, describe, expect, it } from "vitest";
import { diskReader, overlay } from "../approval/source-scan";
import {
  discoverInProcessResiduals,
  KNOWN_PLUGIN_HTTP_MCP_SERVERS,
  runS8Inventory,
  type S8InventoryReport,
  TOOL_FAMILY_SPECS,
} from "./tool-inventory";

describe("S8-1, S8-2, S8-5: Live AST MCP tool-family classification & residual exposure inventory", () => {
  let report: S8InventoryReport;

  beforeAll(() => {
    report = runS8Inventory();
  });

  it("S8-1: discovers 100% of SDK MCP tool() definitions, TOOL_TIER_MAP entries, and runner wiring with zero drift", () => {
    expect(report.discoveredTools.length).toBeGreaterThanOrEqual(50);
    expect(report.tierEntries.length).toBeGreaterThanOrEqual(50);
    expect(report.unresolvedToolCalls).toEqual([]);
    expect(report.duplicateTools).toEqual([]);
    expect(report.unclassifiedTools).toEqual([]);
    expect(report.phantomSpecTools).toEqual([]);
    expect(report.unmappedTierTools).toEqual([]);

    // Explicit AST-verified accounting of the 4 defined-but-unwired conversations-tools.ts siblings
    expect(report.runnerWiring.agentRunnerLineCount).toBeGreaterThan(3_000);
    expect(report.runnerWiring.agentRunnerSpreadsConversationsTools).toBe(true);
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

    // Runner wiring parity: legacy reads pluginJson.mcpServers; cc pins [] & wires soleurPlatformToolsForTests
    expect(report.runnerWiring.agentRunnerReadsPluginMcpServers).toBe(true);
    expect(report.runnerWiring.ccDispatcherPinsEmptyPluginMcp).toBe(true);
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("buildNarrationTools");
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("buildCrmTools");
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("c4Tools");
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("approvalTools");
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("readTools");
    expect(report.runnerWiring.ccSoleurPlatformToolsBuilders).toContain("kbSemanticTools");
    expect(report.pluginHttpMcpServers).toEqual(KNOWN_PLUGIN_HTTP_MCP_SERVERS);
  });

  it("S8-1: one name may have two definitions only where a family names each file (#14893)", () => {
    const fileOf = (id: string) => report.familyReports.find((f) => f.familyId === id)?.discoveredTools.find((d) => d.toolName === "create_pull_request")?.file;
    expect(fileOf("github-cc-pull-request")).toBe("server/web-pull-request-tool.ts");
    expect(fileOf("github-legacy-extra")).toBe("server/github-tools.ts");
    const again = '\nexport const again = tool("create_pull_request", "x", {}, async () => ({ content: [] }));\n';
    for (const file of ["server/web-pull-request-tool.ts", "server/workspace-settings-tools.ts"]) {
      expect(runS8Inventory(overlay({ [file]: diskReader(file) + again })).duplicateTools, file).toEqual(["create_pull_request"]);
    }
  }, 60_000);

  it("S8-2: proves narrate-tool.ts is the sole pure in-executor family and every rpc-proxy/left-out family is accurately evidenced", () => {
    const inExecutor = report.familyReports.filter((f) => f.placement === "in-executor");
    expect(inExecutor.map((f) => f.familyId)).toEqual(["narrate"]);
    expect(inExecutor[0].transitiveFileCount).toBe(1);
    expect(inExecutor[0].sensitiveCapabilities).toEqual([]);
    expect(inExecutor[0].unresolvedEdges).toEqual([]);

    const rpcProxy = report.familyReports.filter((f) => f.placement === "rpc-proxy");
    expect(rpcProxy.length).toBeGreaterThanOrEqual(14);
    for (const fam of rpcProxy) {
      expect(
        fam.sensitiveCapabilities.length,
        `${fam.familyId} must have verified privileged closure evidence`,
      ).toBeGreaterThan(0);
    }

    const byId = new Map(report.familyReports.map((f) => [f.familyId, f]));

    // CC-only github_list_pull_requests vs 5 shared both-surface github-read tools
    expect(byId.get("github-cc-list-prs")?.surface).toBe("cc");
    expect(byId.get("github-cc-list-prs")?.discoveredTools.map((d) => d.toolName)).toEqual([
      "github_list_pull_requests",
    ]);
    expect(byId.get("github-read")?.surface).toBe("both");
    expect(byId.get("github-read")?.discoveredTools.length).toBe(5);

    // Stage-1 vs Stage-3 remote-FS & cross-host dispositions
    expect(byId.get("kb-semantic")?.sensitiveCapabilities).toContain("shared_embedder");
    expect(byId.get("kb-semantic")?.remoteFsDisposition).toBe("shared-luks-stage1-host-daemon-stage3");
    expect(byId.get("github-cc-push")?.sensitiveCapabilities).toContain("approval_grants");
    expect(byId.get("github-cc-push")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("c4-concierge")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("kb-share")?.remoteFsDisposition).toBe("shared-luks-stage1-gitdata-stage3");
    expect(byId.get("account")?.remoteFsDisposition).toBe("multi-host-gitdata-and-adr338-stage3-abort");
    expect(byId.get("account")?.sensitiveCapabilities).toContain("dsar_or_delete");
    expect(byId.get("account")?.sensitiveCapabilities).toContain("service_role");
    expect(byId.get("routines")?.sensitiveCapabilities).toContain("service_role");
    expect(byId.get("routines")?.sensitiveCapabilities).toContain("inngest");
    expect(byId.get("email-triage")?.sensitiveCapabilities).toContain("outbound_email");
    expect(byId.get("email-triage")?.approvalRequiredTools.length).toBeGreaterThan(0);

    // Demonstrate WHY .service-role-allowlist alone is insufficient for a second bundle:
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

    // Left-out surfaces & synthetic non-allowlist check
    expect(byId.get("plausible")?.placement).toBe("left-out");
    expect(byId.get("plausible")?.sensitiveCapabilities).toContain("plausible_byok");
    expect(report.runnerWiring.ccRouterTier3Denylist).toEqual([
      "mcp__soleur_platform__plausible_create_site",
      "mcp__soleur_platform__plausible_add_goal",
      "mcp__soleur_platform__plausible_get_stats",
    ]);
    expect(byId.get("credential-vend-sentinel")?.placement).toBe("left-out");
    expect(byId.get("plugin-http-mcp-servers")?.placement).toBe("left-out");
    expect(byId.get("plugin-http-mcp-servers")?.directServiceRoleAllowlisted).toBe(false);
  });

  it("S8-5: enumerates every genuine in-process SDK/CLI caller and excludes non-CLI workspace helpers", () => {
    const residualFiles = new Set(report.residuals.map((r) => r.file));
    expect(residualFiles.has("server/agent-runner.ts")).toBe(true);
    expect(residualFiles.has("server/pdf-chapter-router.ts")).toBe(true);
    expect(residualFiles.has("server/agent-prefill-guard.ts")).toBe(true);
    expect(residualFiles.has("server/email-triage/summarize.ts")).toBe(true);
    expect(residualFiles.has("server/inngest/functions/agent-on-spawn-requested.ts")).toBe(true);

    // `cron-skill-freshness.ts` imports only setupEphemeralWorkspace / teardownEphemeralWorkspace (zero CLI/SDK calls)
    expect(residualFiles.has("server/inngest/functions/cron-skill-freshness.ts")).toBe(false);

    const cronResiduals = report.residuals.filter((r) => r.mechanism === "cron-claude-cli-spawn");
    expect(cronResiduals.length).toBeGreaterThanOrEqual(15);

    for (const r of report.residuals) {
      expect(r.line).toBeGreaterThan(0);
      expect(["Stage 1", "Stage 2", "Stage 3"]).toContain(r.remediationStage);
    }

    expect(TOOL_FAMILY_SPECS.length).toBe(22);

    // Regression check: inline type-only `@anthropic-ai/sdk` import is NOT misclassified as a runtime residual,
    // while dynamic `import(...)` and runtime re-exports of either SDK ARE caught with accurate line numbers.
    const claudePkg = ["@anthropic-ai", "claude-agent-sdk"].join("/");
    const anthropicPkg = ["@anthropic-ai", "sdk"].join("/");
    const syntheticRead = overlay({
      "server/__s8_inline_type_only.ts": `import { type MessageParam } from "${anthropicPkg}";\nexport type T = MessageParam;\n`,
      "server/__s8_dynamic_claude.ts": `export async function f() {\n  return import("${claudePkg}");\n}\n`,
      "server/__s8_reexport_claude.ts": `export { query } from "${claudePkg}";\n`,
    });
    const syntheticResiduals = discoverInProcessResiduals(syntheticRead, [
      "server/__s8_inline_type_only.ts",
      "server/__s8_dynamic_claude.ts",
      "server/__s8_reexport_claude.ts",
    ]);
    expect(syntheticResiduals.some((r) => r.file === "server/__s8_inline_type_only.ts")).toBe(false);
    expect(
      syntheticResiduals.find((r) => r.file === "server/__s8_dynamic_claude.ts"),
    ).toMatchObject({ line: 2, mechanism: "claude-agent-sdk-query" });
    expect(
      syntheticResiduals.find((r) => r.file === "server/__s8_reexport_claude.ts"),
    ).toMatchObject({ line: 1, mechanism: "claude-agent-sdk-query" });
  });
});
