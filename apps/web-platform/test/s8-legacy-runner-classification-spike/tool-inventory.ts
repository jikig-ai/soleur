/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Automated AST Tool-Family Inventory,
 * Transitive Secret-Custody Closure Analyzer, and In-Process Residual Exposure Scanner.
 *
 * Pure read-only AST analysis strictly inside `apps/web-platform/` (`APP_ROOT`) using
 * `typescript` and `test/approval/source-scan.ts`. Zero runtime imports from `server/` or `lib/`.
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
  | "multi-host-gitdata-and-adr338-stage3-abort"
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
  /** Set on every family of a name that is defined more than once: the file of this family's own definitions. */
  readonly definitionFile?: string;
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
  readonly toolTiers: Readonly<Record<string, string>>;
  readonly approvalRequiredTools: readonly string[];
  readonly wiredInToolTierMap: readonly string[];
  readonly unwiredTools: readonly string[];
}

export interface RunnerWiringFacts {
  readonly agentRunnerLineCount: number;
  readonly agentRunnerReadsPluginMcpServers: boolean;
  readonly agentRunnerPluginMcpLine: number | null;
  readonly agentRunnerSpreadsConversationsTools: boolean;
  readonly agentRunnerPushesConversationsLookupOnly: boolean;
  readonly ccDispatcherPinsEmptyPluginMcp: boolean;
  readonly ccDispatcherEmptyPluginMcpLine: number | null;
  readonly ccSoleurPlatformToolsBuilders: readonly string[];
  readonly ccRouterTier3Denylist: readonly string[];
  readonly approvalRequiredTools: readonly string[];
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
  readonly unresolvedToolCalls: readonly string[];
  readonly duplicateTools: readonly string[];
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

/**
 * External HTTP MCP servers pinned from `plugins/soleur/.claude-plugin/plugin.json:21-38`.
 * Kept as a pinned constant here so `test/s8-legacy-runner-classification-spike/` stays strictly
 * app-local under `apps/web-platform/` (`test/repo-wide-containment.test.ts` depth-2 invariant).
 */
export const KNOWN_PLUGIN_HTTP_MCP_SERVERS: readonly string[] = Object.freeze([
  "context7",
  "cloudflare",
  "vercel",
  "stripe",
]);

const CLAUDE_SDK_SESSION_EXPORTS = new Set([
  "query",
  "startup",
  "prewarm",
  "unstable_v2_createSession",
]);

const CRON_CLI_SPAWN_EXPORTS = new Set(["spawnClaudeEval", "spawnSimple"]);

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
      "Pure 1-file leaf validating/capping text and returning ack; real DB write (`insertTurnSummary`) and WS emit run on control plane in `cc-dispatcher.ts` `emitNarration` via `onToolUse` (pre-approved via `CC_PATH_ALLOWED_TOOLS` across command_center and support; requires hybrid single `soleur_platform` server co-hosting in Stage 1).",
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
      "Closes over GitHub App installation token (`github-app.ts`), `ExecutionGrants` (`approval/grants.ts`), tenant DB revalidation (`cc-github-push.ts` -> `lib/supabase/tenant.ts`), and local git push (`workspacePath`); superseded long-term by S3/ADR-325 hop-side credential broker.",
    stageTarget: "Stage 1 (`tool_rpc` on shared LUKS); Stage 3 (git-data or S3 broker)",
  },
  {
    familyId: "github-cc-list-prs",
    entryFiles: ["server/cc-github-read.ts"],
    builderNames: ["resolveCcGithubReadRegistration", "buildGithubReadTools"],
    toolNames: ["github_list_pull_requests"],
    surface: "cc",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "CC-only read tool (`buildGithubTools` in `server/github-tools.ts` omits it on legacy `agent-runner.ts`, while `buildGithubReadTools` registers it on `cc-dispatcher.ts` for public repos); closes over GitHub App installation token (`github-app.ts`/`github-api.ts`) and per-call revalidation.",
    stageTarget: "Stage 1 (`tool_rpc`)",
  },
  {
    familyId: "github-read",
    entryFiles: ["server/cc-github-read.ts"],
    builderNames: ["resolveCcGithubReadRegistration", "buildGithubReadTools"],
    toolNames: [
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
      "Five shared GitHub read tools wired on both `agent-runner.ts` (`buildGithubTools`) and `cc-dispatcher.ts` (`resolveCcGithubReadRegistration`); close over GitHub App installation token (`github-app.ts`/`github-api.ts`) and per-call tenant DB revalidation in `cc-dispatcher.ts`.",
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
    definitionFile: "server/github-tools.ts",
    surface: "legacy",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "Legacy-only GitHub write/CI-log tools closing over GitHub App installation token (`github-app.ts`/`github-api.ts`), `workflowRateLimiter`, and `ExecutionGrants`.",
    stageTarget: "Stage 3 (legacy-runner migration via `tool_rpc`)",
  },
  {
    familyId: "github-cc-pull-request",
    entryFiles: ["server/web-pull-request-tool.ts"],
    builderNames: ["buildWebPullRequestTool"],
    toolNames: ["create_pull_request"],
    definitionFile: "server/web-pull-request-tool.ts",
    surface: "cc",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "The web conversations' own `create_pull_request` (#14893, flag `merge-tool`), registered beside the push tool by `cc-github-push.ts`; closes over a GitHub App installation token scoped to one repository, `ExecutionGrants`, and the connection check of `cc-dispatcher.ts`.",
    stageTarget: "Stage 1 (`tool_rpc`)",
  },
  {
    familyId: "github-cc-merge",
    entryFiles: ["server/github-merge.ts"],
    builderNames: ["buildWebMergeTool"],
    toolNames: ["github_merge_pull_request"],
    surface: "cc",
    placement: "rpc-proxy",
    remoteFsDisposition: "none",
    rationale:
      "The merge tool of web conversations (#14893, flag `merge-tool`, credential broker admitted), registered beside the push tool by `cc-github-push.ts`; closes over GitHub App installation tokens scoped to one repository, `ExecutionGrants`, the connection check of `cc-dispatcher.ts` and the member count of `approval/gate.ts`.",
    stageTarget: "Stage 1 (`tool_rpc`)",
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
      "Dynamically imports `c4-writer.ts` (GitHub Contents API + installation token + workspace write) and fires control-plane WS `onDiagramSaved` callback.",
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
      "Closes over `userId` and `getFreshTenantClient` (`lib/supabase/tenant.ts` -> `service.ts` + `SUPABASE_JWT_SECRET`). Pure DB RPCs (conditional on `crmLead: true` on cc-path; unconditional on legacy).",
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
      "Closes over `userId`, `getFreshTenantClient`, and the statutory outbound email compliance chokepoint (`server/email-triage/outbound.ts`, provider credentials, suppression ledger); write verbs are also in `APPROVAL_REQUIRED_TOOLS`.",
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
    remoteFsDisposition: "multi-host-gitdata-and-adr338-stage3-abort",
    rationale:
      "Art. 15/20 DSAR export (`dsar-export.ts` -> `dsar-workspace-source.ts`, already git-data-aware) and Art. 17 account deletion (`account-delete.ts` -> `ADR-338` erasure ledger + local `abortAllUserSessions`/`drainBeforeReap`), both direct `createServiceClient()` callers; must stay strictly control-plane-only and wire remote-executor session abort/drain in Stage 3.",
    stageTarget: "Stage 3 (control-plane `tool_rpc` + remote-executor abort/drain hook)",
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
      "Closes over account-wide decrypted BYOK `PLAUSIBLE_API_KEY` (`agent-runner.ts`) and is permanently excluded from cc-router via `CC_ROUTER_TIER3_DENYLIST` (`tool-tiers.ts`); raw key must never enter executor (ADR-355 T7). Stage-3 legacy migration must proxy via control-plane `tool_rpc` or explicitly deprecate.",
    stageTarget: "Left out of executor (Stage 3: control-plane `tool_rpc` vs explicit deprecation)",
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
    entryFiles: [],
    builderNames: [],
    toolNames: [],
    surface: "plugin-http",
    placement: "left-out",
    remoteFsDisposition: "n/a",
    rationale:
      "External HTTP MCP servers (`context7`, `cloudflare`, `vercel`, `stripe` in `plugins/soleur/.claude-plugin/plugin.json:21-38`) are read in `agent-runner.ts:1285`, pinned empty in `cc-dispatcher.ts:4568` (`pluginMcpServerNames: []`), and unreachable from `--network=none` sandboxes (S5 `#9847`; verify `--strict-mcp-config` or plugin-view stripping in Stage 1).",
    stageTarget: "Left out of Stage-1 sandbox (requires explicit S5 egress allowlist if ever re-enabled)",
  },
];

function lineOfOffset(sf: ts.SourceFile, pos: number): number {
  return sf.getLineAndCharacterOfPosition(pos).line + 1;
}

function unwrapExpression(expr: ts.Expression): ts.Expression {
  let cur = expr;
  while (
    ts.isAsExpression(cur) ||
    ts.isSatisfiesExpression(cur) ||
    ts.isParenthesizedExpression(cur) ||
    ts.isNonNullExpression(cur)
  ) {
    cur = cur.expression;
  }
  if (
    ts.isCallExpression(cur) &&
    ts.isPropertyAccessExpression(cur.expression) &&
    ts.isIdentifier(cur.expression.expression) &&
    cur.expression.expression.text === "Object" &&
    cur.expression.name.text === "freeze" &&
    cur.arguments.length >= 1
  ) {
    return unwrapExpression(cur.arguments[0]);
  }
  return cur;
}

/** Collect strictly top-level `const NAME = "literal"` bindings (never nested `let`/`var`/`const`). */
function collectTopLevelStringConstants(sf: ts.SourceFile): Map<string, string> {
  const out = new Map<string, string>();
  for (const stmt of sf.statements) {
    if (!ts.isVariableStatement(stmt)) continue;
    if ((stmt.declarationList.flags & ts.NodeFlags.Const) === 0) continue;
    for (const decl of stmt.declarationList.declarations) {
      if (!ts.isIdentifier(decl.name) || !decl.initializer) continue;
      const init = unwrapExpression(decl.initializer);
      if (ts.isStringLiteral(init) || ts.isNoSubstitutionTemplateLiteral(init)) {
        out.set(decl.name.text, init.text);
      }
    }
  }
  return out;
}

function enclosingFunctionName(node: ts.Node): string | null {
  let cur: ts.Node | undefined = node.parent;
  while (cur) {
    if (ts.isFunctionDeclaration(cur) && cur.name) return cur.name.text;
    if (
      ts.isVariableDeclaration(cur) &&
      ts.isIdentifier(cur.name) &&
      cur.initializer &&
      (ts.isArrowFunction(cur.initializer) || ts.isFunctionExpression(cur.initializer))
    ) {
      return cur.name.text;
    }
    cur = cur.parent;
  }
  return null;
}

function importsToolFromClaudeSdk(sf: ts.SourceFile): {
  readonly directNames: Set<string>;
  readonly namespaceNames: Set<string>;
} {
  const directNames = new Set<string>();
  const namespaceNames = new Set<string>();
  for (const stmt of sf.statements) {
    if (!ts.isImportDeclaration(stmt) || stmt.importClause?.isTypeOnly) continue;
    if (!ts.isStringLiteral(stmt.moduleSpecifier)) continue;
    const spec = stmt.moduleSpecifier.text;
    if (spec !== CLAUDE_SDK_PKG && !spec.startsWith(`${CLAUDE_SDK_PKG}/`)) continue;
    const bindings = stmt.importClause?.namedBindings;
    if (!bindings) continue;
    if (ts.isNamespaceImport(bindings)) {
      namespaceNames.add(bindings.name.text);
    } else if (ts.isNamedImports(bindings)) {
      for (const el of bindings.elements) {
        if (el.isTypeOnly) continue;
        const imported = el.propertyName ? el.propertyName.text : el.name.text;
        if (imported === "tool") directNames.add(el.name.text);
      }
    }
  }
  return { directNames, namespaceNames };
}

function isRuntimeCodeFile(file: string): boolean {
  return /\.(?:[cm]?ts|tsx|[cm]?js|jsx)$/.test(file) && !/\.test\.[cm]?[jt]sx?$/.test(file);
}

const parsedAstCache = new Map<string, { readonly src: string; readonly sf: ts.SourceFile }>();

function parseTsCached(file: string, src: string): ts.SourceFile {
  const existing = parsedAstCache.get(file);
  if (existing && existing.src === src) return existing.sf;
  const kind = file.endsWith(".tsx") || file.endsWith(".jsx") ? ts.ScriptKind.TSX : ts.ScriptKind.TS;
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, kind);
  parsedAstCache.set(file, { src, sf });
  return sf;
}

/** Discover every SDK `tool(...)` call recursively under `apps/web-platform/server/` (fail-closed on unresolved names). */
export function discoverSdkToolDefinitions(
  read: SourceReader = diskReader,
  prelistedServerFiles?: readonly string[],
): {
  readonly defs: readonly DiscoveredToolDef[];
  readonly unresolvedToolCalls: readonly string[];
} {
  const serverFiles = prelistedServerFiles ?? codeTree(APP_ROOT, "server").filter(isRuntimeCodeFile);
  const defs: DiscoveredToolDef[] = [];
  const unresolvedToolCalls: string[] = [];

  for (const file of serverFiles) {
    const src = read(file);
    if (!src || !src.includes(CLAUDE_SDK_PKG) || !/\btool\b/.test(src)) continue;
    const sf = parseTsCached(file, src);
    const { directNames, namespaceNames } = importsToolFromClaudeSdk(sf);
    if (directNames.size === 0 && namespaceNames.size === 0) continue;
    const constants = collectTopLevelStringConstants(sf);

    const visit = (node: ts.Node): void => {
      if (ts.isCallExpression(node) && node.arguments.length >= 2) {
        const isDirect =
          ts.isIdentifier(node.expression) && directNames.has(node.expression.text);
        const isNamespaced =
          ts.isPropertyAccessExpression(node.expression) &&
          ts.isIdentifier(node.expression.expression) &&
          namespaceNames.has(node.expression.expression.text) &&
          node.expression.name.text === "tool";

        if (isDirect || isNamespaced) {
          const firstArg = unwrapExpression(node.arguments[0]);
          let toolName: string | null = null;
          if (ts.isStringLiteral(firstArg) || ts.isNoSubstitutionTemplateLiteral(firstArg)) {
            toolName = firstArg.text;
          } else if (ts.isIdentifier(firstArg) && constants.has(firstArg.text)) {
            toolName = constants.get(firstArg.text) ?? null;
          }
          const line = lineOfOffset(sf, node.getStart(sf));
          if (toolName) {
            defs.push({
              toolName,
              fqn: `mcp__soleur_platform__${toolName}`,
              file,
              line,
              builderFn: enclosingFunctionName(node),
            });
          } else {
            unresolvedToolCalls.push(`${file}:${line}`);
          }
        }
      }
      ts.forEachChild(node, visit);
    };
    visit(sf);
  }
  return {
    defs: defs.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line),
    unresolvedToolCalls,
  };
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
    if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name) && node.initializer) {
      if (node.name.text === "TOOL_TIER_MAP") {
        const init = unwrapExpression(node.initializer);
        if (ts.isObjectLiteralExpression(init)) {
          for (const prop of init.properties) {
            if (!ts.isPropertyAssignment(prop)) continue;
            const key =
              ts.isStringLiteral(prop.name) || ts.isNoSubstitutionTemplateLiteral(prop.name)
                ? prop.name.text
                : null;
            const valExpr = unwrapExpression(prop.initializer);
            const val =
              ts.isStringLiteral(valExpr) || ts.isNoSubstitutionTemplateLiteral(valExpr)
                ? valExpr.text
                : null;
            if (key && val && key.startsWith("mcp__soleur_platform__")) {
              entries.push({
                fqn: key,
                shortName: key.slice("mcp__soleur_platform__".length),
                tier: val,
                line: lineOfOffset(sf, prop.getStart(sf)),
              });
            }
          }
        }
      } else if (node.name.text === "CC_ROUTER_TIER3_DENYLIST") {
        const walkStrings = (n: ts.Node): void => {
          if (
            (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) &&
            n.text.startsWith("mcp__soleur_platform__")
          ) {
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

function evalStaticStringExpr(
  expr: ts.Expression,
  constants: ReadonlyMap<string, string>,
): string | null {
  const u = unwrapExpression(expr);
  if (ts.isStringLiteral(u) || ts.isNoSubstitutionTemplateLiteral(u)) return u.text;
  if (ts.isIdentifier(u)) return constants.get(u.text) ?? null;
  if (ts.isTemplateExpression(u)) {
    let out = u.head.text;
    for (const span of u.templateSpans) {
      const val = evalStaticStringExpr(span.expression, constants);
      if (val === null) return null;
      out += val + span.literal.text;
    }
    return out;
  }
  return null;
}

/** Parse `server/approval/tools.ts` for `APPROVAL_REQUIRED_TOOLS` (including spread `APPROVAL_TOOL_CALL_TOOLS` and `CREDENTIAL_VEND_TOOL`). */
export function discoverApprovalRequiredTools(read: SourceReader = diskReader): string[] {
  const file = "server/approval/tools.ts";
  const src = read(file) ?? "";
  if (!src) return [];
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
  const constants = collectTopLevelStringConstants(sf);
  const arrays = new Map<string, string[]>();

  // First pass: resolve top-level string constants (including template literals like `${P}credential_vend`)
  // and top-level string arrays like `APPROVAL_TOOL_CALL_TOOLS`.
  for (const stmt of sf.statements) {
    if (!ts.isVariableStatement(stmt)) continue;
    for (const decl of stmt.declarationList.declarations) {
      if (!ts.isIdentifier(decl.name) || !decl.initializer) continue;
      const init = unwrapExpression(decl.initializer);
      const strVal = evalStaticStringExpr(init, constants);
      if (strVal !== null) {
        constants.set(decl.name.text, strVal);
      } else if (ts.isArrayLiteralExpression(init)) {
        const items: string[] = [];
        for (const el of init.elements) {
          if (ts.isSpreadElement(el) && ts.isIdentifier(el.expression)) {
            const spreadItems = arrays.get(el.expression.text);
            if (spreadItems) items.push(...spreadItems);
          } else if (ts.isExpression(el)) {
            const itemStr = evalStaticStringExpr(el, constants);
            if (itemStr !== null) items.push(itemStr);
          }
        }
        arrays.set(decl.name.text, items);
      }
    }
  }

  const found = new Set<string>();
  const requiredItems = arrays.get("APPROVAL_REQUIRED_TOOLS") ?? [];
  for (const raw of requiredItems) {
    if (raw.startsWith("mcp__soleur_platform__")) {
      found.add(raw.slice("mcp__soleur_platform__".length));
    }
  }
  return [...found].sort();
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
  approvalRequiredTools: readonly string[],
  allowlist: ReadonlySet<string>,
): RunnerWiringFacts {
  const agentRunnerSrc = read("server/agent-runner.ts") ?? "";
  const agentRunnerLines = agentRunnerSrc.replace(/\r?\n$/, "").split(/\r?\n/);

  // AST-inspect `pluginJson.mcpServers`, `platformTools.push(...conversationsTools)`,
  // and every `platformToolNames.push(...)` arg in one pass (avoids `stripComments` overhead).
  const agentSf = parseTsCached("server/agent-runner.ts", agentRunnerSrc);
  let agentRunnerPluginMcpLine: number | null = null;
  let agentRunnerSpreadsConversationsTools = false;
  const pushedConversationNames: string[] = [];
  const visitAgent = (node: ts.Node): void => {
    if (
      agentRunnerPluginMcpLine === null &&
      ts.isPropertyAccessExpression(node) &&
      ts.isIdentifier(node.expression) &&
      node.expression.text === "pluginJson" &&
      node.name.text === "mcpServers"
    ) {
      agentRunnerPluginMcpLine = lineOfOffset(agentSf, node.getStart(agentSf));
    }
    if (
      ts.isCallExpression(node) &&
      ts.isPropertyAccessExpression(node.expression) &&
      ts.isIdentifier(node.expression.expression) &&
      node.expression.name.text === "push"
    ) {
      const targetName = node.expression.expression.text;
      if (targetName === "platformTools") {
        for (const arg of node.arguments) {
          if (
            ts.isSpreadElement(arg) &&
            ts.isIdentifier(arg.expression) &&
            arg.expression.text === "conversationsTools"
          ) {
            agentRunnerSpreadsConversationsTools = true;
          }
        }
      } else if (targetName === "platformToolNames") {
        for (const arg of node.arguments) {
          const u = unwrapExpression(arg);
          if (
            (ts.isStringLiteral(u) || ts.isNoSubstitutionTemplateLiteral(u)) &&
            u.text.includes("conversation")
          ) {
            pushedConversationNames.push(u.text);
          }
        }
      }
    }
    ts.forEachChild(node, visitAgent);
  };
  visitAgent(agentSf);

  const ccSrc = read("server/cc-dispatcher.ts") ?? "";

  // AST-inspect `pluginMcpServerNames: []` and `soleurPlatformToolsForTests` in `server/cc-dispatcher.ts`
  const ccSf = parseTsCached("server/cc-dispatcher.ts", ccSrc);
  let ccDispatcherEmptyPluginMcpLine: number | null = null;
  const ccSoleurPlatformToolsBuilders: string[] = [];
  const visitCc = (node: ts.Node): void => {
    if (
      ccDispatcherEmptyPluginMcpLine === null &&
      ts.isPropertyAssignment(node) &&
      ts.isIdentifier(node.name) &&
      node.name.text === "pluginMcpServerNames"
    ) {
      const init = unwrapExpression(node.initializer);
      if (ts.isArrayLiteralExpression(init) && init.elements.length === 0) {
        ccDispatcherEmptyPluginMcpLine = lineOfOffset(ccSf, node.getStart(ccSf));
      }
    }
    if (
      ts.isFunctionDeclaration(node) &&
      node.name?.text === "soleurPlatformToolsForTests" &&
      node.body
    ) {
      const collectCalls = (n: ts.Node): void => {
        if (ts.isCallExpression(n) && ts.isIdentifier(n.expression)) {
          ccSoleurPlatformToolsBuilders.push(n.expression.text);
        } else if (ts.isPropertyAccessExpression(n) && ts.isIdentifier(n.expression) && n.expression.text === "args") {
          const prop = n.name.text;
          if (prop.endsWith("Tools")) ccSoleurPlatformToolsBuilders.push(prop);
        }
        ts.forEachChild(n, collectCalls);
      };
      collectCalls(node.body);
    }
    ts.forEachChild(node, visitCc);
  };
  visitCc(ccSf);

  return {
    agentRunnerLineCount: agentRunnerLines.length,
    agentRunnerReadsPluginMcpServers: agentRunnerPluginMcpLine !== null,
    agentRunnerPluginMcpLine,
    agentRunnerSpreadsConversationsTools,
    agentRunnerPushesConversationsLookupOnly:
      pushedConversationNames.length === 1 &&
      pushedConversationNames[0] === "mcp__soleur_platform__conversations_lookup",
    ccDispatcherPinsEmptyPluginMcp: ccDispatcherEmptyPluginMcpLine !== null,
    ccDispatcherEmptyPluginMcpLine,
    ccSoleurPlatformToolsBuilders: [...new Set(ccSoleurPlatformToolsBuilders)].sort(),
    ccRouterTier3Denylist,
    approvalRequiredTools,
    serviceRoleAllowlistCount: allowlist.size,
  };
}

function hasAnyRuntimeBinding(stmt: ts.ImportDeclaration): boolean {
  const clause = stmt.importClause;
  if (!clause) return true; // side-effect import
  if (clause.isTypeOnly) return false;
  if (clause.name) return true; // default import
  const bindings = clause.namedBindings;
  if (!bindings) return false;
  if (ts.isNamespaceImport(bindings)) return true;
  return bindings.elements.some((el) => !el.isTypeOnly);
}

function matchesPackage(spec: string, pkg: string): boolean {
  return spec === pkg || spec.startsWith(`${pkg}/`);
}

function isCronSubstrateSpec(spec: string): boolean {
  const stripped = spec.replace(/\.(?:[cm]?ts|[cm]?js)$/, "");
  return stripped.endsWith("_cron-claude-eval-substrate");
}

/**
 * Discover every in-process SDK / CLI caller across `server/`, `lib/`, and `app/` outside the
 * Stage-1 `cc-dispatcher.ts` main turn. Inspects exact imported bindings so workspace-only
 * helpers (e.g. `cron-skill-freshness.ts`) and inline type-only imports are never misclassified.
 */
export function discoverInProcessResiduals(
  read: SourceReader = diskReader,
  prelistedServerFiles?: readonly string[],
): InProcessResidualCaller[] {
  const serverFiles = prelistedServerFiles ?? codeTree(APP_ROOT, "server").filter(isRuntimeCodeFile);
  const scanFiles = [
    ...serverFiles,
    ...["lib", "app"].flatMap((dir) => codeTree(APP_ROOT, dir)).filter(isRuntimeCodeFile),
  ];
  const residuals: InProcessResidualCaller[] = [];
  const seenKey = new Set<string>();

  const pushResidual = (r: InProcessResidualCaller): void => {
    const key = `${r.file}:${r.mechanism}`;
    if (seenKey.has(key)) return;
    seenKey.add(key);
    residuals.push(r);
  };

  for (const file of scanFiles) {
    const src = read(file);
    if (
      !src ||
      (!src.includes(CLAUDE_SDK_PKG) &&
        !src.includes(ANTHROPIC_SDK_PKG) &&
        !src.includes("_cron-claude-eval-substrate"))
    ) {
      continue;
    }
    const sf = parseTsCached(file, src);

    for (const stmt of sf.statements) {
      if (ts.isImportDeclaration(stmt) && ts.isStringLiteral(stmt.moduleSpecifier)) {
        if (!hasAnyRuntimeBinding(stmt)) continue;
        const spec = stmt.moduleSpecifier.text;
        const line = lineOfOffset(sf, stmt.getStart(sf));
        const bindings = stmt.importClause?.namedBindings;
        const isNamespace = Boolean(bindings && ts.isNamespaceImport(bindings));
        const importedNames = new Set<string>();
        if (bindings && ts.isNamedImports(bindings)) {
          for (const el of bindings.elements) {
            if (!el.isTypeOnly) {
              importedNames.add(el.propertyName ? el.propertyName.text : el.name.text);
            }
          }
        }

        if (matchesPackage(spec, CLAUDE_SDK_PKG)) {
          const importsSessionStart =
            isNamespace || [...importedNames].some((n) => CLAUDE_SDK_SESSION_EXPORTS.has(n));
          if (importsSessionStart && file !== "server/cc-dispatcher.ts") {
            if (file === "server/agent-runner.ts") {
              pushResidual({
                file,
                line,
                mechanism: "claude-agent-sdk-query",
                stage1Exposed: true,
                remediationStage: "Stage 3",
                notes:
                  "Legacy domain-leader runner still receives `active_workflow IS NULL` rows from `server/ws-handler.ts:2838-2937`; retains in-process SDK loop + service-role/BYOK heap exposure until Stage 3 migration or retirement.",
              });
            } else if (file === "server/pdf-chapter-router.ts") {
              pushResidual({
                file,
                line,
                mechanism: "claude-agent-sdk-query",
                stage1Exposed: true,
                remediationStage: "Stage 1",
                notes:
                  "Chapter-routing helper invokes in-process `query()` inside `runWithByokLease` (invoked by both `agent-runner.ts` and `cc-dispatcher.ts`); must migrate to control-plane model-relay HTTP or executor RPC before claiming zero in-process SDK turns.",
              });
            } else {
              pushResidual({
                file,
                line,
                mechanism: "claude-agent-sdk-query",
                stage1Exposed: true,
                remediationStage: "Stage 3",
                notes: "Additional runtime SDK session-starting importer detected by AST scan.",
              });
            }
          }
          if (importedNames.has("getSessionMessages")) {
            pushResidual({
              file,
              line,
              mechanism: "claude-agent-sdk-session-messages",
              stage1Exposed: true,
              remediationStage: "Stage 1",
              notes:
                "Reads host-local `$HOME/.claude/projects` on the control plane; under sandbox-local `$HOME` returns `[]` and must move/scope inside executor or short-circuit to `#13389` DB replay (CTO T3).",
            });
          }
        } else if (matchesPackage(spec, ANTHROPIC_SDK_PKG)) {
          pushResidual({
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
          isCronSubstrateSpec(spec) &&
          !file.includes("/_cron-") &&
          (isNamespace || [...importedNames].some((n) => CRON_CLI_SPAWN_EXPORTS.has(n)))
        ) {
          pushResidual({
            file,
            line,
            mechanism: "cron-claude-cli-spawn",
            stage1Exposed: true,
            remediationStage: "Stage 2",
            notes:
              "Scheduled/event Inngest function spawning host-process `claude` CLI via `_cron-claude-eval-substrate.ts`; scheduled for Stage 2 executor-host migration after `ADR-243` reconciliation.",
          });
        }
      } else if (
        ts.isExportDeclaration(stmt) &&
        !stmt.isTypeOnly &&
        stmt.moduleSpecifier &&
        ts.isStringLiteral(stmt.moduleSpecifier)
      ) {
        const clause = stmt.exportClause;
        const hasRuntimeExport =
          !clause ||
          ts.isNamespaceExport(clause) ||
          clause.elements.some((el) => !el.isTypeOnly);
        if (!hasRuntimeExport) continue;
        const spec = stmt.moduleSpecifier.text;
        const line = lineOfOffset(sf, stmt.getStart(sf));
        if (matchesPackage(spec, ANTHROPIC_SDK_PKG)) {
          pushResidual({
            file,
            line,
            mechanism: "anthropic-sdk-direct",
            stage1Exposed: true,
            remediationStage: "Stage 2",
            notes: "Runtime re-export of `@anthropic-ai/sdk`.",
          });
        } else if (matchesPackage(spec, CLAUDE_SDK_PKG) && file !== "server/cc-dispatcher.ts") {
          const exportedNames = new Set<string>();
          const isWildcard = !clause || ts.isNamespaceExport(clause);
          if (clause && ts.isNamedExports(clause)) {
            for (const el of clause.elements) {
              if (!el.isTypeOnly) {
                exportedNames.add(el.propertyName ? el.propertyName.text : el.name.text);
              }
            }
          }
          if (isWildcard || [...exportedNames].some((n) => CLAUDE_SDK_SESSION_EXPORTS.has(n))) {
            pushResidual({
              file,
              line,
              mechanism: "claude-agent-sdk-query",
              stage1Exposed: true,
              remediationStage: "Stage 3",
              notes: "Runtime re-export of `@anthropic-ai/claude-agent-sdk` session-starting API.",
            });
          }
          if (exportedNames.has("getSessionMessages")) {
            pushResidual({
              file,
              line,
              mechanism: "claude-agent-sdk-session-messages",
              stage1Exposed: true,
              remediationStage: "Stage 1",
              notes: "Runtime re-export of `getSessionMessages` from `@anthropic-ai/claude-agent-sdk`.",
            });
          }
        }
      }
    }

    // Walk AST for dynamic `import(...)`, `require(...)`, and `import x = require(...)` of either SDK
    // (never re-scanning `ImportDeclaration`s already filtered by `hasAnyRuntimeBinding`).
    const recordDynamicLoad = (spec: string, node: ts.Node): void => {
      const line = lineOfOffset(sf, node.getStart(sf));
      if (matchesPackage(spec, ANTHROPIC_SDK_PKG)) {
        pushResidual({
          file,
          line,
          mechanism: "anthropic-sdk-direct",
          stage1Exposed: true,
          remediationStage: "Stage 2",
          notes: "Dynamic/require runtime load of `@anthropic-ai/sdk`.",
        });
      } else if (matchesPackage(spec, CLAUDE_SDK_PKG) && file !== "server/cc-dispatcher.ts") {
        pushResidual({
          file,
          line,
          mechanism: "claude-agent-sdk-query",
          stage1Exposed: true,
          remediationStage: "Stage 3",
          notes: "Dynamic/require runtime load of `@anthropic-ai/claude-agent-sdk`.",
        });
      }
    };

    const visitDynamic = (node: ts.Node): void => {
      if (ts.isCallExpression(node) && node.arguments.length >= 1) {
        const isDynImport = node.expression.kind === ts.SyntaxKind.ImportKeyword;
        const isRequireCall = ts.isIdentifier(node.expression) && node.expression.text === "require";
        if (isDynImport || isRequireCall) {
          const arg = unwrapExpression(node.arguments[0]);
          if (ts.isStringLiteral(arg) || ts.isNoSubstitutionTemplateLiteral(arg)) {
            recordDynamicLoad(arg.text, node);
          }
        }
      } else if (
        ts.isImportEqualsDeclaration(node) &&
        !node.isTypeOnly &&
        ts.isExternalModuleReference(node.moduleReference) &&
        ts.isStringLiteral(node.moduleReference.expression)
      ) {
        recordDynamicLoad(node.moduleReference.expression.text, node);
      }
      ts.forEachChild(node, visitDynamic);
    };
    visitDynamic(sf);
  }

  return residuals.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
}

/** Run the full live AST S8 inventory over `apps/web-platform/`. */
export function runS8Inventory(
  baseRead: SourceReader = diskReader,
  opts?: { readonly pluginHttpMcpServers?: readonly string[] },
): S8InventoryReport {
  const cache = new Map<string, string | undefined>();
  const read: SourceReader = (file) => {
    if (cache.has(file)) return cache.get(file);
    const val = baseRead(file);
    cache.set(file, val);
    return val;
  };
  const serverFiles = codeTree(APP_ROOT, "server").filter(isRuntimeCodeFile);
  const { defs: discoveredTools, unresolvedToolCalls } = discoverSdkToolDefinitions(read, serverFiles);
  const { entries: tierEntries, ccRouterTier3Denylist } = discoverToolTierRegistry(read);
  const approvalRequiredTools = discoverApprovalRequiredTools(read);
  const approvalRequiredSet = new Set(approvalRequiredTools);
  const allowlist = loadServiceRoleAllowlist(read);
  const runnerWiring = inspectRunnerWiring(
    read,
    ccRouterTier3Denylist,
    approvalRequiredTools,
    allowlist,
  );
  const residuals = discoverInProcessResiduals(read, serverFiles);

  // A name may be defined twice only where each definition belongs to a family that names its file. Any other second one is a duplicate.
  const definedIn = (name: string) => TOOL_FAMILY_SPECS.filter((s) => s.toolNames.includes(name)).map((s) => s.definitionFile);
  const discoveredByShort = new Map<string, DiscoveredToolDef[]>();
  const duplicateTools: string[] = [];
  for (const d of discoveredTools) {
    const others = discoveredByShort.get(d.toolName) ?? [];
    const separate = others.every((o) => o.file !== d.file && definedIn(d.toolName).includes(o.file)) && definedIn(d.toolName).includes(d.file);
    if (others.length > 0 && !separate) duplicateTools.push(d.toolName);
    discoveredByShort.set(d.toolName, [...others, d]);
  }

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
    const isSynthetic = spec.surface === "blocked" || spec.surface === "plugin-http";
    const cl = isSynthetic
      ? { files: [...spec.entryFiles], unresolved: [] }
      : cachedRuntimeClosure(spec.entryFiles, read, getEdges);

    const caps = isSynthetic ? [] : classifyCapabilities(cl.files, getEdges);

    const familyDiscovered: DiscoveredToolDef[] = [];
    const wiredInTier: string[] = [];
    const unwired: string[] = [];
    const toolTiersMap = new Map<string, string>();
    const familyApprovalRequired: string[] = [];

    for (const name of spec.toolNames) {
      const def = discoveredByShort.get(name)?.find((d) => spec.definitionFile === undefined || d.file === spec.definitionFile);
      if (def) familyDiscovered.push(def);
      const tierEntry = tierByShort.get(name);
      if (tierEntry) {
        wiredInTier.push(name);
        toolTiersMap.set(name, tierEntry.tier);
      } else {
        unwired.push(name);
      }
      if (approvalRequiredSet.has(name)) familyApprovalRequired.push(name);
    }

    familyReports.push({
      familyId: spec.familyId,
      placement: spec.placement,
      surface: spec.surface,
      remoteFsDisposition: spec.remoteFsDisposition,
      entryFiles: spec.entryFiles,
      transitiveFileCount: cl.files.length,
      directServiceRoleAllowlisted: isSynthetic
        ? false
        : spec.entryFiles.some((f) => allowlist.has(f)),
      sensitiveCapabilities: caps,
      unresolvedEdges: cl.unresolved,
      discoveredTools: familyDiscovered,
      toolTiers: Object.fromEntries(toolTiersMap),
      approvalRequiredTools: familyApprovalRequired,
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
    .flatMap((s) => s.toolNames.filter((name) => !discoveredByShort.get(name)?.some((d) => s.definitionFile === undefined || d.file === s.definitionFile)));

  const unmappedTierTools = tierEntries
    .map((t) => t.shortName)
    .filter((name) => !claimedShortNames.has(name));

  return {
    discoveredTools,
    unresolvedToolCalls,
    duplicateTools,
    tierEntries,
    familyReports,
    unclassifiedTools,
    phantomSpecTools,
    unmappedTierTools,
    runnerWiring,
    residuals,
    pluginHttpMcpServers: opts?.pluginHttpMcpServers ?? KNOWN_PLUGIN_HTTP_MCP_SERVERS,
  };
}
