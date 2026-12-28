/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Pure Evaluator for Locked Pre-Run Criteria S8-1..S8-6.
 */
import type { S8InventoryReport } from "./tool-inventory";
import type { S8ResumeSuiteResult } from "./resume-simulator";

export interface S8GateInput {
  readonly inventory: S8InventoryReport;
  readonly secondBundlePositiveOk: boolean;
  readonly secondBundleMutationPassCount: number;
  readonly secondBundleUnresolvedCount: number;
  readonly resume: S8ResumeSuiteResult;
  readonly quarantinePassed: boolean;
  readonly offlineDurationMs: number;
  readonly productionFilesMutated: number;
  readonly legalFilesMutated: number;
}

export interface S8CriterionVerdict {
  readonly id: "S8-1" | "S8-2" | "S8-3" | "S8-4" | "S8-5" | "S8-6";
  readonly pass: boolean;
  readonly summary: string;
}

export interface S8EvaluationReport {
  readonly schemaVersion: "s8.classification.v1";
  readonly verdict: "PASS" | "FAIL";
  readonly passedCount: number;
  readonly totalCount: 6;
  readonly criteria: readonly S8CriterionVerdict[];
}

export const MIN_DISCOVERED_TOOLS_FLOOR = 50;
export const MIN_SECOND_BUNDLE_MUTATIONS_FLOOR = 6;
export const MAX_OFFLINE_DURATION_MS = 10_000;

const REQUIRED_NON_NONE_REMOTE_FS_FAMILIES = [
  "github-cc-push",
  "c4-concierge",
  "kb-share",
  "kb-semantic",
  "account",
] as const;

export function evaluateS8Criteria(input: S8GateInput): S8EvaluationReport {
  const { inventory, resume } = input;

  // S8-1: Exhaustive AST tool-family inventory & drift parity
  const convUnwiredFamily = inventory.familyReports.find(
    (f) => f.familyId === "conversations-unwired-siblings",
  );
  const convUnwiredCount = convUnwiredFamily?.unwiredTools.length ?? 0;
  const s81Pass =
    inventory.discoveredTools.length >= MIN_DISCOVERED_TOOLS_FLOOR &&
    inventory.tierEntries.length >= MIN_DISCOVERED_TOOLS_FLOOR &&
    inventory.unresolvedToolCalls.length === 0 &&
    inventory.duplicateTools.length === 0 &&
    inventory.unclassifiedTools.length === 0 &&
    inventory.phantomSpecTools.length === 0 &&
    inventory.unmappedTierTools.length === 0 &&
    inventory.discoveredTools.every((d) => d.line > 0) &&
    inventory.tierEntries.every((t) => t.line > 0) &&
    inventory.runnerWiring.agentRunnerReadsPluginMcpServers &&
    inventory.runnerWiring.agentRunnerSpreadsConversationsTools &&
    inventory.runnerWiring.agentRunnerPushesConversationsLookupOnly &&
    inventory.runnerWiring.ccDispatcherPinsEmptyPluginMcp &&
    inventory.runnerWiring.ccSoleurPlatformToolsBuilders.length >= 4 &&
    (convUnwiredFamily?.discoveredTools.length ?? 0) === 4 &&
    convUnwiredCount === 4 &&
    inventory.pluginHttpMcpServers.length === 4;

  // S8-2: Transitive import-closure & secret-custody proof
  const byId = new Map(inventory.familyReports.map((f) => [f.familyId, f]));
  const inExecutorFamilies = inventory.familyReports.filter((f) => f.placement === "in-executor");
  const inExecutorAllPure =
    inExecutorFamilies.length === 1 &&
    inExecutorFamilies[0].familyId === "narrate" &&
    inExecutorFamilies[0].sensitiveCapabilities.length === 0 &&
    inExecutorFamilies[0].unresolvedEdges.length === 0;
  const rpcProxyFamilies = inventory.familyReports.filter((f) => f.placement === "rpc-proxy");
  const rpcProxyAllEvidenced =
    rpcProxyFamilies.length >= 14 &&
    rpcProxyFamilies.every((f) => f.sensitiveCapabilities.length > 0);
  const remoteFsDispositionsComplete = REQUIRED_NON_NONE_REMOTE_FS_FAMILIES.every((id) => {
    const fam = byId.get(id);
    return fam !== undefined && fam.remoteFsDisposition !== "none" && fam.remoteFsDisposition !== "n/a";
  });
  const credentialVendBlocked = inventory.tierEntries.some(
    (t) => t.shortName === "credential_vend" && t.tier === "blocked",
  );
  const leftOutIds = new Set(
    inventory.familyReports.filter((f) => f.placement === "left-out").map((f) => f.familyId),
  );
  const leftOutComplete =
    leftOutIds.has("plausible") &&
    leftOutIds.has("credential-vend-sentinel") &&
    leftOutIds.has("plugin-http-mcp-servers") &&
    leftOutIds.has("conversations-unwired-siblings") &&
    credentialVendBlocked &&
    inventory.runnerWiring.ccRouterTier3Denylist.length >= 3 &&
    inventory.runnerWiring.ccDispatcherPinsEmptyPluginMcp;
  const s82Pass =
    inExecutorAllPure &&
    rpcProxyAllEvidenced &&
    remoteFsDispositionsComplete &&
    leftOutComplete;

  // S8-3: Transitive second-bundle import-boundary gate & >= 6 negative mutation rows + unresolved===0
  const s83Pass =
    input.secondBundlePositiveOk &&
    input.secondBundleMutationPassCount >= MIN_SECOND_BUNDLE_MUTATIONS_FLOOR &&
    input.secondBundleUnresolvedCount === 0;

  // S8-4: Resume & transcript persistence simulation (cc, support, legacy)
  const s84Pass =
    resume.allPassed &&
    resume.crossTenantLeakCount === 0 &&
    resume.wedgedLoopCount === 0 &&
    resume.prefill400Count === 0;

  // S8-5: Complete in-process residual exposure inventory + verified file:line + zero legal file mutations
  const residualFiles = new Set(inventory.residuals.map((r) => r.file));
  const hasCronResidual = inventory.residuals.some((r) => r.mechanism === "cron-claude-cli-spawn");
  const s85Pass =
    residualFiles.has("server/agent-runner.ts") &&
    residualFiles.has("server/pdf-chapter-router.ts") &&
    residualFiles.has("server/agent-prefill-guard.ts") &&
    residualFiles.has("server/inngest/functions/agent-on-spawn-requested.ts") &&
    hasCronResidual &&
    inventory.residuals.every((r) => r.line > 0) &&
    input.legalFilesMutated === 0;

  // S8-6: Quarantine, CI determinism (< 10 s), & zero production mutation
  const s86Pass =
    input.quarantinePassed &&
    input.offlineDurationMs >= 0 &&
    input.offlineDurationMs < MAX_OFFLINE_DURATION_MS &&
    input.productionFilesMutated === 0 &&
    input.legalFilesMutated === 0;

  const criteria: S8CriterionVerdict[] = [
    {
      id: "S8-1",
      pass: s81Pass,
      summary: `discovered=${inventory.discoveredTools.length} tools, tierMap=${inventory.tierEntries.length}, unclassified=${inventory.unclassifiedTools.length}, phantom=${inventory.phantomSpecTools.length}, unmappedTier=${inventory.unmappedTierTools.length}, convUnwired=${convUnwiredCount}`,
    },
    {
      id: "S8-2",
      pass: s82Pass,
      summary: `inExecutor=${inExecutorFamilies.length} (pure=${inExecutorAllPure}), rpcProxy=${rpcProxyFamilies.length} (allEvidenced=${rpcProxyAllEvidenced}, remoteFs=${remoteFsDispositionsComplete}), leftOut=${leftOutIds.size} (complete=${leftOutComplete})`,
    },
    {
      id: "S8-3",
      pass: s83Pass,
      summary: `positiveOk=${input.secondBundlePositiveOk}, mutations=${input.secondBundleMutationPassCount}/${MIN_SECOND_BUNDLE_MUTATIONS_FLOOR}, unresolved=${input.secondBundleUnresolvedCount}`,
    },
    {
      id: "S8-4",
      pass: s84Pass,
      summary: `allPassed=${resume.allPassed}, leaks=${resume.crossTenantLeakCount}, wedged=${resume.wedgedLoopCount}, prefill400=${resume.prefill400Count}, legacyWastedSpawns=${resume.legacyWastedSpawnsOnRestart}`,
    },
    {
      id: "S8-5",
      pass: s85Pass,
      summary: `residuals=${inventory.residuals.length} (agent-runner, pdf-chapter-router, agent-prefill-guard, agent-on-spawn-requested, email-triage/summarize, crons), legalMutated=${input.legalFilesMutated}`,
    },
    {
      id: "S8-6",
      pass: s86Pass,
      summary: `quarantine=${input.quarantinePassed}, durationMs=${input.offlineDurationMs}, prodMutated=${input.productionFilesMutated}, legalMutated=${input.legalFilesMutated}`,
    },
  ];

  const passedCount = criteria.filter((c) => c.pass).length;
  return {
    schemaVersion: "s8.classification.v1",
    verdict: passedCount === 6 ? "PASS" : "FAIL",
    passedCount,
    totalCount: 6,
    criteria,
  };
}
