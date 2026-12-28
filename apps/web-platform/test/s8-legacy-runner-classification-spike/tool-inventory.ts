/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Automated AST Tool-Family Inventory,
 * Transitive Secret-Custody Closure Analyzer, and In-Process Residual Exposure Scanner.
 *
 * Pure read-only AST analysis over `apps/web-platform/` using `typescript` and
 * `test/approval/source-scan.ts`. Zero runtime imports from `server/` or `lib/`.
 */
import ts from "typescript";
import {
  APP_ROOT,
  codeTree,
  diskReader,
  moduleEdges,
  resolveModuleFile,
  type ModuleEdge,
  type SourceReader,
} from "../approval/source-scan";

export type ToolPlacement = "in-executor" | "rpc-proxy" | "left-out";
export type RunnerSurface = "legacy" | "cc" | "both" | "blocked" | "plugin-http";
export type RemoteFsDisposition =
  | "none"
  | "shared-luks-stage1-gitdata-stage3"
  | "shared-luks-stage1-host-daemon-stage3"
  | "n/a";

export type SensitiveCapability =
  | "service_role"
  | "tenant_jwt"
  | "github_app"
  | "approval_grants"
  | "byok"
  | "inngest"
  | "outbound_email"
  | "dsar_or_delete"
  | "workspace_resolver"
  | "shared_embedder"
  | "plausible_byok"
  | "node_fs_or_exec";

export interface DiscoveredToolDef {
  readonly toolName: string;
  readonly fqn: string;
  readonly file: string;
  readonly line: number;
  readonly builderFn: string | null;
}

export interface DiscoveredTierEntry {
  readonly fqn: string;
  readonly shortName: string;
  readonly tier: string;
  readonly line: number;
}

export interface ToolFamilySpec {
  readonly familyId: string;
  readonly entryFiles: readonly string[];
  readonly builderNames: readonly string[];
  readonly toolNames: readonly string[];
  readonly surface: RunnerSurface;
  readonly placement: ToolPlacement;
  readonly remoteFsDisposition: RemoteFsDisposition;
  readonly rationale: string;
  readonly stageTarget: string;
}

export interface FamilyClosureReport {
  readonly familyId: string;
  readonly placement: ToolPlacement;
  readonly surface: RunnerSurface;
  readonly remoteFsDisposition: RemoteFsDisposition;
  readonly entryFiles: readonly string[];
  readonly transitiveFileCount: number;
  readonly directServiceRoleAllowlisted: boolean;
  readonly sensitiveCapabilities: readonly SensitiveCapability[];
  readonly unresolvedEdges: readonly string[];
  readonly discoveredTools: readonly DiscoveredToolDef[];
  readonly wiredInToolTierMap: readonly string[];
  readonly unwiredTools: readonly string[];
}

export interface RunnerWiringFacts {
  readonly agentRunnerLineCount: number;
  readonly agentRunnerReadsPluginMcpServers: boolean;
  readonly agentRunnerPluginMcpLine: number | null;
  readonly ccDispatcherPinsEmptyPluginMcp: boolean;
  readonly ccDispatcherEmptyPluginMcpLine: number | null;
  readonly agentRunnerPushesConversationsLookupOnly: boolean;
  readonly ccRouterTier3Denylist: readonly string[];
  readonly serviceRoleAllowlistCount: number;
}

export interface InProcessResidualCaller {
  readonly file: string;
  readonly line: number;
  readonly mechanism:
    | "claude-agent-sdk-query"
    | "claude-agent-sdk-session-messages"
    | "anthropic-sdk-direct"
    | "cron-claude-cli-spawn";
  readonly stage1Exposed: boolean;
  readonly remediationStage: "Stage 1" | "Stage 2" | "Stage 3";
  readonly notes: string;
}

export interface S8InventoryReport {
  readonly discoveredTools: readonly DiscoveredToolDef[];
  readonly tierEntries: readonly DiscoveredTierEntry[];
  readonly familyReports: readonly FamilyClosureReport[];
  readonly unclassifiedTools: readonly string[];
  readonly phantomSpecTools: readonly string[];
  readonly unmappedTierTools: readonly string[];
  readonly runnerWiring: RunnerWiringFacts;
  readonly residuals: readonly InProcessResidualCaller[];
  readonly pluginHttpMcpServers: readonly string[];
}

const CLAUDE_SDK_PKG = "@anthropic-ai/claude-agent-sdk";
const ANTHROPIC_SDK_PKG = "@anthropic-ai/sdk";

/** External HTTP MCP servers declared in `plugins/soleur/.claude-plugin/plugin.json:21-38`. */
export const KNOWN_PLUGIN_HTTP_MCP_SERVERS: readonly string[] = [
  "context7",
  "cloudflare",
  "vercel",
  "stripe",
];

/** Canonical S8 classification table covering 100% of MCP tool families across legacy & cc runners. */
export const TOOL_FAMILY_SPECS: readonly ToolFamilySpec[] = [
  {
    familyId: "narrate",
    entryFiles: ["server/narrate-tool.ts"],
    builderNames: ["buildNarrationTools"],
    toolNames: ["narrate", "summarize"],
    surface: "cc",
    placement: "in-executor",
    remoteFsDisposition: "none",
    rationale:
      "Pure 1-file leaf validating/capping text and returning ack; real DB write (`insertTurnSummary`) and WS emit run on control plane in `cc-dispatcher.ts` `emitNarration` via `onToolUse`.",
    stageTarget: "Stage 1 (in-executor; control plane observes `sdk_message` tool_use)",
  },
  {
    familyId: "github-cc-push",
    entryFiles: ["server/cc-github-push.ts"],
    builderNames: ["resolveCcGithubPushRegistration", "buildGithubPushBranchTool"],
    toolNames: ["github_push_branch"],
    surface: "both",
    placement: "rpc-proxy",
    remoteFsDisposition: "shared-luks-stage1-gitdata-stage3",
    rationale:
      "Closes over GitHub App installation token (`github-app.ts`), `ExecutionGrants` (`approval/grants.ts`), `audit-writer` (`getServiceClient`), and local git push (`workspacePath`); superseded long-term by S3/ADR-325 hop-side credential broker.",
    stageTarget: "Stage 1 (`tool_rpc` on shared LUKS); Stage 3 (git-data or S3 broker)",
  },
  {
    familyId: "github-read",
    entryFiles: ["server/cc-github-read.ts"],
    builderNames: ["resolveCcGithubReadRegistration", "buildGithubReadTools"],
    toolNames: [
      "github_list_pull_requests",
      "github_read_ci_status",
      "github_read_issue",
      "github_read_issue_comments",
      "github_read_pr",
      "github_list_pr_comments",
    ],
    surface: "both",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Closes over GitHub App installation token (`github-app.ts`), per-call tenant DB revalidation (`tenant.ts`), and `github/audit-writer.ts` (`getServiceClient`). Zero workspace filesystem reads.",
    stageTarget: "Stage 1 (`tool_rpc`)",
  },
  {
    familyId: "github-legacy-extra",
    entryFiles: ["server/github-tools.ts"],
    builderNames: ["buildGithubTools"],
    toolNames: [
      "create_pull_request",
      "create_issue",
      "github_read_workflow_logs",
      "github_trigger_workflow",
    ],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Legacy-only GitHub write/CI-log tools closing over GitHub App installation token, `workflowRateLimiter`, `ExecutionGrants`, and `github/audit-writer.ts` (`getServiceClient`).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "c4-concierge",
    entryFiles: ["server/c4-concierge-tools.ts"],
    builderNames: ["buildC4ConciergeTools"],
    toolNames: ["edit_c4_diagram"],
    surface: "cc",
    placement: "rpc-proxy",
    remoteFsDisposition: "shared-luks-stage1-gitdata-stage3",
    rationale:
      "Dynamically imports `c4-writer.ts` (GitHub Contents API + installation token + `audit-writer` `getServiceClient` + workspace write) and fires control-plane WS `onDiagramSaved` callback.",
    stageTarget: "Stage 1 (`tool_rpc` on shared LUKS); Stage 3 (GitHub Contents + git-data sync)",
  },
  {
    familyId: "kb-semantic",
    entryFiles: ["server/kb-semantic-service.ts"],
    builderNames: ["buildKbSemanticConciergeTools"],
    toolNames: ["kb_semantic_search"],
    surface: "cc",
    placement: "rpc-proxy",
    remoteFsDisposition: "shared-luks-stage1-host-daemon-stage3",
    rationale:
      "Uses `globalThis`-anchored ~211 MiB ONNX embedder singleton (`kb-semantic-service.ts`) and cross-bundle Art. 17 `isWorkspaceBeingReaped` barrier; embedding inside each sandbox would blow the 512 MiB peak RAM ceiling.",
    stageTarget: "Stage 1 (`tool_rpc` on shared LUKS); Stage 3 (host-level embedder daemon or git-data mount)",
  },
  {
    familyId: "crm",
    entryFiles: ["server/crm/crm-tools.ts"],
    builderNames: ["buildCrmTools"],
    toolNames: [
      "crm_contact_list",
      "crm_contact_get",
      "crm_note_list",
      "crm_stage_transitions_list",
      "crm_contact_upsert",
      "crm_note_append",
      "crm_contact_set_stage",
    ],
    surface: "both",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Closes over `userId` and `getFreshTenantClient` (`lib/supabase/tenant.ts` -> `service.ts` + `SUPABASE_JWT_SECRET`). Pure DB RPCs.",
    stageTarget: "Stage 1 (`tool_rpc` for `crmLead` cc chats); Stage 3 (legacy)",
  },
  {
    familyId: "kb-share",
    entryFiles: ["server/kb-share-tools.ts"],
    builderNames: ["buildKbShareTools"],
    toolNames: ["kb_share_create", "kb_share_list", "kb_share_revoke", "kb_share_preview"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "shared-luks-stage1-gitdata-stage3",
    rationale:
      "Receives direct `serviceClient: supabase()` from `agent-runner.ts`, closes over `ExecutionGrants`, `workspace-resolver`, and reads `kbRoot` (`workspacePath/knowledge-base`).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc` + git-data/host read)",
  },
  {
    familyId: "conversations-lookup",
    entryFiles: ["server/conversations-tools.ts"],
    builderNames: ["buildConversationsTools"],
    toolNames: ["conversations_lookup"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Wired read tool in `agent-runner.ts` `platformToolNames` and `TOOL_TIER_MAP`; closes over `userId`, `getFreshTenantClient`, and `workspace-resolver` (`service.ts`).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "conversations-unwired-siblings",
    entryFiles: ["server/conversations-tools.ts"],
    builderNames: ["buildConversationsTools"],
    toolNames: [
      "conversations_list",
      "conversation_archive",
      "conversation_unarchive",
      "conversation_update_status",
    ],
    surface: "legacy",
    placement: "left-out",
    remoteFsDisposition: "none",
    rationale:
      "Defined inside `buildConversationsTools` and spread into `agent-runner.ts` `platformTools`, but deliberately omitted from `platformToolNames` and `TOOL_TIER_MAP` (blocked by `canUseTool` deny-default); keep left-out and clean up dead registrations in Stage 3.",
    stageTarget: "Stage 3 (remove dead registrations unless explicitly promoted)",
  },
  {
    familyId: "email-triage",
    entryFiles: ["server/email-triage-tools.ts"],
    builderNames: ["buildEmailTriageTools"],
    toolNames: [
      "email_triage_list",
      "email_triage_get",
      "email_send",
      "email_reply",
      "email_suppress",
    ],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Closes over `userId`, `getFreshTenantClient`, and the statutory outbound email compliance chokepoint (`server/email-triage/outbound.ts`, provider credentials, suppression ledger).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "inbox",
    entryFiles: ["server/inbox-tools.ts"],
    builderNames: ["buildInboxTools"],
    toolNames: ["inbox_list"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Closes over `userId` and `getFreshTenantClient` (`lib/supabase/tenant.ts` -> `service.ts`) via `inbox-sources.ts`.",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "routines",
    entryFiles: ["server/routines-tools.ts"],
    builderNames: ["buildRoutineTools"],
    toolNames: ["routines_list", "routine_runs_list", "routine_run"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Directly imports `getServiceClient()` (`routines-tools.ts:10`), `getFreshTenantClient`, `workspace-resolver`, and `inngest` event dispatch (`INNGEST_EVENT_KEY`).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "workstream",
    entryFiles: ["server/workstream/workstream-tools.ts"],
    builderNames: ["buildWorkstreamTools"],
    toolNames: [
      "workstream_issues_list",
      "workstream_issue_options",
      "workstream_issue_create",
      "workstream_issue_set_status",
      "workstream_issue_update_title",
      "workstream_issue_update_fields",
      "workstream_issue_close",
    ],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Closes over `userId`, `mutate-workstream-issue.ts` (direct `createServiceClient()`), `github-app.ts` installation token, and `workspace-resolver`.",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "auth-status",
    entryFiles: ["server/auth-status-tools.ts"],
    builderNames: ["buildAuthStatusTools"],
    toolNames: ["auth_revocation_status"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Calls `getMyRevocationStatus(userId)` via `lib/supabase/tenant.ts` (`service.ts` + `SUPABASE_JWT_SECRET`).",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "account",
    entryFiles: ["server/account-tools.ts"],
    builderNames: ["buildAccountTools"],
    toolNames: ["account_export_enqueue", "account_delete_initiate"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Art. 15/20 DSAR export (`dsar-export.ts`) and Art. 17 account deletion (`account-delete.ts` + `ADR-338` erasure ledger), both direct `createServiceClient()` callers; must remain strictly control-plane-only.",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`; never in executor)",
  },
  {
    familyId: "workspace-settings",
    entryFiles: ["server/workspace-settings-tools.ts"],
    builderNames: ["buildWorkspaceSettingsTools"],
    toolNames: ["workspace_get_autonomous", "workspace_set_autonomous"],
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Controls approval-bypass posture (`bash_autonomous`); closes over `ExecutionGrants`, `getFreshTenantClient`, and `workspace-resolver`.",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "plausible",
    entryFiles: ["server/plausible-tools.ts"],
    builderNames: ["buildPlausibleTools"],
    toolNames: ["plausible_create_site", "plausible_add_goal", "plausible_get_stats"],
    surface: "legacy",
    placement: "left-out",
    remoteFsDisposition: "none",
    rationale:
      "Closes over account-wide decrypted BYOK `PLAUSIBLE_API_KEY` (`agent-runner.ts`) and is permanently excluded from cc-router via `CC_ROUTER_TIER3_DENYLIST` (`tool-tiers.ts`); raw key must never enter executor (ADR-355 T7).",
    stageTarget: "Left out of executor (Stage 3: control-plane `tool_rpc` or S3 egress hop only if retained)",
  },
  {
    familyId: "credential-vend-sentinel",
    entryFiles: ["server/tool-tiers.ts"],
    builderNames: [],
    toolNames: ["credential_vend"],
    surface: "blocked",
    placement: "left-out",
    remoteFsDisposition: "n/a",
    rationale:
      "Permanently `blocked` sentinel in `TOOL_TIER_MAP` (`tool-tiers.ts:208`); replaced by `ADR-325` / S3 `#9845` hop-side credential injection.",
    stageTarget: "Permanently blocked / excluded",
  },
  {
    familyId: "plugin-http-mcp-servers",
    entryFiles: ["server/agent-runner.ts"],
    builderNames: [],
    toolNames: [],
    surface: "plugin-http",
    placement: "left-out",
    remoteFsDisposition: "n/a",
    rationale:
      "External HTTP MCP servers (`context7`, `cloudflare`, `vercel`, `stripe` in `plugins/soleur/.claude-plugin/plugin.json:21-38`) are excluded from cc-dispatcher (`pluginMcpServerNames: []`) and cannot be dialed from `--network=none` sandboxes (S5 `#9847`).",
    stageTarget: "Left out of Stage-1 sandbox (requires explicit S5 egress allowlist if ever re-enabled)",
  },
];

function lineOfOffset(sf: ts.SourceFile, pos: number): number {
  return sf.getLineAndCharacterOfPosition(pos).line + 1;
}

function collectTopLevelStringConstants(sf: ts.SourceFile): Map<string, string> {
  const out = new Map<string, string>();
  const visit = (node: ts.Node): void => {
    if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name) && node.initializer) {
      let init: ts.Expression = node.initializer;
      while (ts.isAsExpression(init) || ts.isSatisfiesExpression(init) || ts.isParenthesizedExpression(init)) {
        init = init.expression;
      }
      if (ts.isStringLiteral(init) || ts.isNoSubstitutionTemplateLiteral(init)) {
        out.set(node.name.text, init.text);
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return out;
}

function enclosingFunctionName(node: ts.Node): string | null {
  let cur: ts.Node | undefined = node.parent;
  while (cur) {
    if (ts.isFunctionDeclaration(cur) && cur.name) return cur.name.text;
    if (ts.isVariableDeclaration(cur) && ts.isIdentifier(cur.name) && cur.initializer && (ts.isArrowFunction(cur.initializer) || ts.isFunctionExpression(cur.initializer))) {
      return cur.name.text;
    }
    cur = cur.parent;
  }
  return null;
}

function importsToolFromClaudeSdk(sf: ts.SourceFile): Set<string> {
  const localNames = new Set<string>();
  for (const stmt of sf.statements) {
    if (!ts.isImportDeclaration(stmt) || stmt.importClause?.isTypeOnly) continue;
    if (!ts.isStringLiteral(stmt.moduleSpecifier) || stmt.moduleSpecifier.text !== CLAUDE_SDK_PKG) continue;
    const bindings = stmt.importClause?.namedBindings;
    if (bindings && ts.isNamedImports(bindings)) {
      for (const el of bindings.elements) {
        if (el.isTypeOnly) continue;
        const imported = el.propertyName ? el.propertyName.text : el.name.text;
        if (imported === "tool") localNames.add(el.name.text);
      }
    }
  }
  return localNames;
}

/** Discover every SDK `tool(...)` call recursively under `apps/web-platform/server/`. */
export function discoverSdkToolDefinitions(read: SourceReader = diskReader): DiscoveredToolDef[] {
  const serverFiles = codeTree(APP_ROOT, "server").filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"));
  const defs: DiscoveredToolDef[] = [];

  for (const file of serverFiles) {
    const src = read(file);
    if (!src || !src.includes(CLAUDE_SDK_PKG)) continue;
    const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
    const toolIdentifiers = importsToolFromClaudeSdk(sf);
    if (toolIdentifiers.size === 0) continue;
    const constants = collectTopLevelStringConstants(sf);

    const visit = (node: ts.Node): void => {
      if (
        ts.isCallExpression(node) &&
        ts.isIdentifier(node.expression) &&
        toolIdentifiers.has(node.expression.text) &&
        node.arguments.length >= 2
      ) {
        const firstArg = node.arguments[0];
        let toolName: string | null = null;
        if (ts.isStringLiteral(firstArg) || ts.isNoSubstitutionTemplateLiteral(firstArg)) {
          toolName = firstArg.text;
        } else if (ts.isIdentifier(firstArg) && constants.has(firstArg.text)) {
          toolName = constants.get(firstArg.text) ?? null;
        }
        if (toolName) {
          defs.push({
            toolName,
            fqn: `mcp__soleur_platform__${toolName}`,
            file,
            line: lineOfOffset(sf, node.getStart(sf)),
            builderFn: enclosingFunctionName(node),
          });
        }
      }
      ts.forEachChild(node, visit);
    };
    visit(sf);
  }
  return defs.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
}

/** Parse `server/tool-tiers.ts` for all `mcp__soleur_platform__*` entries and `CC_ROUTER_TIER3_DENYLIST`. */
export function discoverToolTierRegistry(read: SourceReader = diskReader): {
  readonly entries: readonly DiscoveredTierEntry[];
  readonly ccRouterTier3Denylist: readonly string[];
} {
  const file = "server/tool-tiers.ts";
  const src = read(file) ?? "";
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
  const entries: DiscoveredTierEntry[] = [];
  const denylist: string[] = [];

  const visit = (node: ts.Node): void => {
    if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name)) {
      if (node.name.text === "TOOL_TIER_MAP" && node.initializer && ts.isObjectLiteralExpression(node.initializer)) {
        for (const prop of node.initializer.properties) {
          if (!ts.isPropertyAssignment(prop)) continue;
          const key = ts.isStringLiteral(prop.name) ? prop.name.text : null;
          const val = ts.isStringLiteral(prop.initializer) ? prop.initializer.text : null;
          if (key && val && key.startsWith("mcp__soleur_platform__")) {
            entries.push({
              fqn: key,
              shortName: key.slice("mcp__soleur_platform__".length),
              tier: val,
              line: lineOfOffset(sf, prop.getStart(sf)),
            });
          }
        }
      } else if (node.name.text === "CC_ROUTER_TIER3_DENYLIST" && node.initializer) {
        const walkStrings = (n: ts.Node): void => {
          if (ts.isStringLiteral(n) && n.text.startsWith("mcp__soleur_platform__")) {
            denylist.push(n.text);
          }
          ts.forEachChild(n, walkStrings);
        };
        walkStrings(node.initializer);
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);

  return { entries, ccRouterTier3Denylist: denylist };
}

/** Load paths from `apps/web-platform/.service-role-allowlist` normalized to app-relative paths. */
export function loadServiceRoleAllowlist(read: SourceReader = diskReader): Set<string> {
  const raw = read(".service-role-allowlist") ?? "";
  const out = new Set<string>();
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const normalized = trimmed.startsWith("apps/web-platform/")
      ? trimmed.slice("apps/web-platform/".length)
      : trimmed;
    out.add(normalized);
  }
  return out;
}

function classifyCapabilities(
  closureFiles: readonly string[],
  getEdges: (file: string) => readonly ModuleEdge[],
): SensitiveCapability[] {
  const caps = new Set<SensitiveCapability>();
  for (const f of closureFiles) {
    if (f === "lib/supabase/service.ts" || f === "lib/supabase/server.ts") caps.add("service_role");
    if (f === "lib/supabase/tenant.ts") caps.add("tenant_jwt");
    if (f === "server/github-app.ts" || f === "server/github-api.ts") caps.add("github_app");
    if (f === "server/approval/grants.ts") caps.add("approval_grants");
    if (f.startsWith("server/byok")) caps.add("byok");
    if (f === "server/inngest/client.ts") caps.add("inngest");
    if (f === "server/email-triage/outbound.ts") caps.add("outbound_email");
    if (f === "server/dsar-export.ts" || f === "server/account-delete.ts") caps.add("dsar_or_delete");
    if (f === "server/workspace-resolver.ts") caps.add("workspace_resolver");
    if (f === "server/kb-semantic-service.ts") caps.add("shared_embedder");
    if (f === "server/service-tools.ts") caps.add("plausible_byok");
    for (const edge of getEdges(f)) {
      if (!edge.runtime || edge.spec === null) continue;
      if (
        edge.spec === "fs" ||
        edge.spec === "node:fs" ||
        edge.spec === "node:fs/promises" ||
        edge.spec === "fs/promises" ||
        edge.spec === "child_process" ||
        edge.spec === "node:child_process"
      ) {
        caps.add("node_fs_or_exec");
      }
    }
  }
  return [...caps].sort();
}

function cachedRuntimeClosure(
  entries: readonly string[],
  read: SourceReader,
  getEdges: (file: string) => readonly ModuleEdge[],
): { readonly files: string[]; readonly unresolved: string[] } {
  const seen = new Set<string>();
  const unresolved: string[] = [];
  const queue = [...entries];
  while (queue.length > 0) {
    const file = queue.shift() as string;
    if (seen.has(file)) continue;
    seen.add(file);
    if (read(file) === undefined) {
      unresolved.push(`${file}: unreadable`);
      continue;
    }
    for (const e of getEdges(file)) {
      if (!e.runtime) continue;
      if (e.spec === null) {
        unresolved.push(`${file}: computed import specifier`);
        continue;
      }
      if (e.glob && /[*?[{!]/.test(e.spec)) {
        unresolved.push(`${file}: glob ${e.spec}`);
        continue;
      }
      const target = resolveModuleFile(file, e.spec, read);
      if (target === null) continue;
      if (target === undefined) {
        unresolved.push(`${file}: unresolved ${e.spec}`);
        continue;
      }
      if (!seen.has(target)) queue.push(target);
    }
  }
  return { files: [...seen].sort(), unresolved };
}

function inspectRunnerWiring(
  read: SourceReader,
  ccRouterTier3Denylist: readonly string[],
  allowlist: ReadonlySet<string>,
): RunnerWiringFacts {
  const agentRunnerSrc = read("server/agent-runner.ts") ?? "";
  const agentRunnerLines = agentRunnerSrc.split(/\r?\n/);
  const pluginMcpIdx = agentRunnerLines.findIndex((l) => l.includes("pluginJson.mcpServers"));

  const ccSrc = read("server/cc-dispatcher.ts") ?? "";
  const ccLines = ccSrc.split(/\r?\n/);
  const emptyPluginIdx = ccLines.findIndex((l) => /pluginMcpServerNames\s*:\s*\[\s*\]/.test(l));

  const convPushes = agentRunnerLines.filter(
    (l) => l.includes("platformToolNames.push") && l.includes("conversation"),
  );
  const agentRunnerPushesConversationsLookupOnly =
    convPushes.length === 1 && convPushes[0].includes("mcp__soleur_platform__conversations_lookup");

  return {
    agentRunnerLineCount: agentRunnerLines.length,
    agentRunnerReadsPluginMcpServers: pluginMcpIdx >= 0,
    agentRunnerPluginMcpLine: pluginMcpIdx >= 0 ? pluginMcpIdx + 1 : null,
    ccDispatcherPinsEmptyPluginMcp: emptyPluginIdx >= 0,
    ccDispatcherEmptyPluginMcpLine: emptyPluginIdx >= 0 ? emptyPluginIdx + 1 : null,
    agentRunnerPushesConversationsLookupOnly,
    ccRouterTier3Denylist,
    serviceRoleAllowlistCount: allowlist.size,
  };
}

/** Discover every in-process SDK / CLI caller outside the Stage-1 cc-dispatcher main query path. */
export function discoverInProcessResiduals(read: SourceReader = diskReader): InProcessResidualCaller[] {
  const serverFiles = codeTree(APP_ROOT, "server").filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"));
  const residuals: InProcessResidualCaller[] = [];

  for (const file of serverFiles) {
    const src = read(file);
    if (
      !src ||
      (!src.includes(CLAUDE_SDK_PKG) &&
        !src.includes(ANTHROPIC_SDK_PKG) &&
        !src.includes("_cron-claude-eval-substrate"))
    ) {
      continue;
    }
    const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);

    for (const stmt of sf.statements) {
      if (!ts.isImportDeclaration(stmt) || stmt.importClause?.isTypeOnly) continue;
      if (!ts.isStringLiteral(stmt.moduleSpecifier)) continue;
      const spec = stmt.moduleSpecifier.text;
      const line = lineOfOffset(sf, stmt.getStart(sf));

      if (spec === CLAUDE_SDK_PKG) {
        const bindings = stmt.importClause?.namedBindings;
        const importedNames = new Set<string>();
        if (bindings && ts.isNamedImports(bindings)) {
          for (const el of bindings.elements) {
            if (!el.isTypeOnly) {
              importedNames.add(el.propertyName ? el.propertyName.text : el.name.text);
            }
          }
        }
        if (importedNames.has("query") && file !== "server/cc-dispatcher.ts") {
          if (file === "server/agent-runner.ts") {
            residuals.push({
              file,
              line,
              mechanism: "claude-agent-sdk-query",
              stage1Exposed: true,
              remediationStage: "Stage 3",
              notes:
                "Legacy domain-leader runner still receives `active_workflow IS NULL` rows from `server/ws-handler.ts:2838`; retains in-process SDK loop + service-role/BYOK heap exposure until Stage 3 migration or retirement.",
            });
          } else if (file === "server/pdf-chapter-router.ts") {
            residuals.push({
              file,
              line,
              mechanism: "claude-agent-sdk-query",
              stage1Exposed: true,
              remediationStage: "Stage 1",
              notes:
                "Chapter-routing helper invokes in-process `query()` inside `runWithByokLease` (invoked by both `agent-runner.ts` and `cc-dispatcher.ts`); must migrate to control-plane model-relay HTTP or executor RPC before claiming zero in-process SDK turns.",
            });
          } else {
            residuals.push({
              file,
              line,
              mechanism: "claude-agent-sdk-query",
              stage1Exposed: true,
              remediationStage: "Stage 3",
              notes: "Additional runtime `query()` importer detected by AST scan.",
            });
          }
        }
        if (importedNames.has("getSessionMessages")) {
          residuals.push({
            file,
            line,
            mechanism: "claude-agent-sdk-session-messages",
            stage1Exposed: true,
            remediationStage: "Stage 1",
            notes:
              "Reads host-local `$HOME/.claude/projects` on the control plane; under sandbox-local `$HOME` returns `[]` and must move/scope inside executor for warm-sandbox turns (CTO T3).",
          });
        }
      } else if (spec === ANTHROPIC_SDK_PKG) {
        residuals.push({
          file,
          line,
          mechanism: "anthropic-sdk-direct",
          stage1Exposed: true,
          remediationStage: "Stage 2",
          notes:
            file === "server/email-triage/summarize.ts"
              ? "Direct Anthropic SDK summarization call in email-triage pipeline (no shell/bwrap sandbox; runs in control-plane process)."
              : "Direct Anthropic SDK API call inside Inngest worker (no shell/bwrap sandbox, direct BYOK lease in control-plane process).",
        });
      } else if (
        spec.endsWith("_cron-claude-eval-substrate") &&
        file.startsWith("server/inngest/functions/") &&
        !file.includes("/_cron-")
      ) {
        residuals.push({
          file,
          line,
          mechanism: "cron-claude-cli-spawn",
          stage1Exposed: true,
          remediationStage: "Stage 2",
          notes:
            "Scheduled/event Inngest function spawning host-process `claude` CLI via `_cron-claude-eval-substrate.ts`; scheduled for Stage 2 executor-host migration after `ADR-243` reconciliation.",
        });
      }
    }
  }

  return residuals.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
}

/** Run the full live AST S8 inventory over `apps/web-platform/`. */
export function runS8Inventory(baseRead: SourceReader = diskReader): S8InventoryReport {
  const cache = new Map<string, string | undefined>();
  const read: SourceReader = (file) => {
    if (cache.has(file)) return cache.get(file);
    const val = baseRead(file);
    cache.set(file, val);
    return val;
  };
  const discoveredTools = discoverSdkToolDefinitions(read);
  const { entries: tierEntries, ccRouterTier3Denylist } = discoverToolTierRegistry(read);
  const allowlist = loadServiceRoleAllowlist(read);
  const runnerWiring = inspectRunnerWiring(read, ccRouterTier3Denylist, allowlist);
  const residuals = discoverInProcessResiduals(read);

  const discoveredByShort = new Map<string, DiscoveredToolDef>();
  for (const d of discoveredTools) discoveredByShort.set(d.toolName, d);

  const tierByShort = new Map<string, DiscoveredTierEntry>();
  for (const t of tierEntries) tierByShort.set(t.shortName, t);

  const claimedShortNames = new Set<string>();
  const familyReports: FamilyClosureReport[] = [];

  const edgeCache = new Map<string, readonly ModuleEdge[]>();
  const getEdges = (file: string): readonly ModuleEdge[] => {
    const existing = edgeCache.get(file);
    if (existing !== undefined) return existing;
    const src = read(file);
    const parsed = src ? moduleEdges(src, file) : [];
    edgeCache.set(file, parsed);
    return parsed;
  };

  for (const spec of TOOL_FAMILY_SPECS) {
    for (const name of spec.toolNames) claimedShortNames.add(name);
    const cl =
      spec.surface === "blocked" || spec.surface === "plugin-http"
        ? { files: [...spec.entryFiles], unresolved: [] }
        : cachedRuntimeClosure(spec.entryFiles, read, getEdges);

    const caps =
      spec.surface === "blocked" || spec.surface === "plugin-http"
        ? []
        : classifyCapabilities(cl.files, getEdges);

    const familyDiscovered: DiscoveredToolDef[] = [];
    const wiredInTier: string[] = [];
    const unwired: string[] = [];

    for (const name of spec.toolNames) {
      const def = discoveredByShort.get(name);
      if (def) familyDiscovered.push(def);
      if (tierByShort.has(name)) wiredInTier.push(name);
      else unwired.push(name);
    }

    familyReports.push({
      familyId: spec.familyId,
      placement: spec.placement,
      surface: spec.surface,
      remoteFsDisposition: spec.remoteFsDisposition,
      entryFiles: spec.entryFiles,
      transitiveFileCount: cl.files.length,
      directServiceRoleAllowlisted: spec.entryFiles.some((f) => allowlist.has(f)),
      sensitiveCapabilities: caps,
      unresolvedEdges: cl.unresolved,
      discoveredTools: familyDiscovered,
      wiredInToolTierMap: wiredInTier,
      unwiredTools: unwired,
    });
  }

  const unclassifiedTools = discoveredTools
    .map((d) => d.toolName)
    .filter((name) => !claimedShortNames.has(name));

  const phantomSpecTools = TOOL_FAMILY_SPECS.filter(
    (s) => s.surface !== "blocked" && s.surface !== "plugin-http",
  )
    .flatMap((s) => s.toolNames)
    .filter((name) => !discoveredByShort.has(name));

  const unmappedTierTools = tierEntries
    .map((t) => t.shortName)
    .filter((name) => !claimedShortNames.has(name));

  return {
    discoveredTools,
    tierEntries,
    familyReports,
    unclassifiedTools,
    phantomSpecTools,
    unmappedTierTools,
    runnerWiring,
    residuals,
    pluginHttpMcpServers: KNOWN_PLUGIN_HTTP_MCP_SERVERS,
  };
}
