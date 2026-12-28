/**
 * #14551: runs the hosted chat and the leader-loop comparison of two Sonnet models, once, by hand. Every decision (spend stop,
 * schedule, outcomes, verdicts) is in lib/model-compare-lib.ts, which is tested; this file wires it to the real option
 * builder, permission callback, leader modules and chapter router.
 *
 *   --init     --from <id> --to <id> --ledger <path>          create the ledger, once
 *   --arm chat|leader --from <id> --to <id> --ledger <path>   run the arm's cells in order; run it again to go on
 *   --verdict  --ledger <path> [--cpo-cost-accepted <surface>=<yyyy-mm-dd>]
 *   --rehearse with --init, --arm or --sandbox-check: a local mock and a dummy key, ledger outside the repository
 *   --detail <dir outside the repository>                     what each cell said, for diagnosis; never committed
 *
 * Paid runs, from the repository root, the leader arm first: it is the cheaper way to find trouble with the key or the account.
 *   NODE_ENV=test doppler run -p soleur -c ci --only-secrets ANTHROPIC_API_KEY --no-fallback -- \
 *     bun run apps/web-platform/scripts/model-compare.ts --arm leader ...
 *
 * Exit: 0 nothing left to run (also when the arm can no longer be measured), 1 fault in the script, 2 refused to start, 3 budget stop, 4 a cell crashed (run it again).
 *
 * It must never import the leader handler, which needs the Inngest keys, and must hold no model id.
 */
import { redirectsSet } from "./lib/model-compare-env"; // first: it clears the environment that the imports below read
import { execFileSync, spawnSync } from "node:child_process";
import { appendFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path";
import { parseArgs } from "node:util";
import Anthropic from "@anthropic-ai/sdk";
import { createSdkMcpServer, query as sdkQuery, type Options, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import * as Sentry from "@sentry/nextjs";
import { buildAgentQueryOptions } from "../server/agent-runner-query-options";
import { agentSessionTmpDir } from "../server/agent-session-tmp";
import { isAnthropicCreditExhausted } from "../server/anthropic-credit";
import { safeStopReason } from "../server/anthropic-stop-report";
import type { ApprovalGateDeps } from "../server/approval/gate-types";
import { ExecutionGrants } from "../server/approval/grants";
import { createChatTurnTracker, type ChatTurnEnd } from "../server/chat-turn-stop";
import { buildGithubPushBranchTool } from "../server/github-tools";
import { LEADER_PROMPTS } from "../server/inngest/leader-prompts";
import type { LeaderEffort } from "../server/inngest/leader-prompts/constants";
import { buildLeaderTurnRequest, type LeaderPromptPin } from "../server/inngest/leader-prompts/turn-request";
import { buildNarrationTools, NARRATE_TOOL_FQN, SUMMARIZE_TOOL_FQN } from "../server/narrate-tool";
import { selectChapter, type SelectChapterResult } from "../server/pdf-chapter-router";
import { createCanUseTool, type CanUseToolContext } from "../server/permission-callback";
import { buildAllowedTools } from "../server/tool-tiers";
import { resolveWorkspaceMode } from "../server/workspace-mode";
import * as fx from "./lib/model-compare-fixtures";
import * as lib from "./lib/model-compare-lib";

const REPO_ROOT = resolve(import.meta.dirname, "..", "..", "..");
const MEASURED_PATHS = ["apps/web-platform/server", "apps/web-platform/scripts"];
const CELL_TIMEOUT_MS = 15 * 60_000;

class Refusal extends Error {
  override name = "Refusal";
}
const refuse = (why: string): never => {
  throw new Refusal(why);
};

const { values: args } = parseArgs({
  options: {
    init: { type: "boolean", default: false },
    verdict: { type: "boolean", default: false },
    rehearse: { type: "boolean", default: false },
    "sandbox-check": { type: "boolean", default: false },
    arm: { type: "string" },
    from: { type: "string" },
    to: { type: "string" },
    ledger: { type: "string" },
    detail: { type: "string" },
    "cpo-cost-accepted": { type: "string", multiple: true, default: [] },
  },
});

const apiKey = process.env.ANTHROPIC_API_KEY ?? "";
/** Everything that is printed or logged and did not come from this file goes through here. */
const mask = (text: string) => (apiKey ? text.replaceAll(apiKey, "<key>") : text).replace(/sk-[A-Za-z0-9_-]{6,}/g, "<key>");

// Nothing is reported: a placeholder address and a transport that drops every envelope.
Sentry.init({
  dsn: "https://probe@probe.invalid/1",
  environment: "probe",
  defaultIntegrations: false,
  integrations: [],
  tracesSampleRate: 0,
  sendDefaultPii: false,
  transport: () => ({ send: async () => ({}), flush: async () => true }),
});

// --- start conditions -------------------------------------------------------------------------------------------------

/** Any failure of git throws, so an unreadable history refuses. */
const git = (cwd: string, ...a: string[]) => execFileSync("git", a, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();
const insideRepo = (path: string) => {
  const rel = relative(REPO_ROOT, path);
  return rel === "" || (!rel.startsWith("..") && !isAbsolute(rel));
};
const historyHolds = (path: string) => git(REPO_ROOT, "log", "--all", "--format=%H", "--", relative(REPO_ROOT, path)) !== "";
const measuredFilesAreDirty = () => git(REPO_ROOT, "status", "--porcelain", "--untracked-files=all", "--", ...MEASURED_PATHS) !== "";

/** The path with symlinks resolved, so that neither the ledger nor the detail log can sit elsewhere than it says. */
function realPath(path: string): string {
  const full = resolve(path);
  return existsSync(full) ? realpathSync(full) : join(realpathSync(dirname(full)), basename(full));
}
let ledgerPath = "";
let detailDir: string | null = null;
function resolvePaths(): void {
  ledgerPath = realPath(args.ledger ?? refuse("--ledger is required"));
  if (args.detail === undefined) return;
  detailDir = realPath(args.detail);
  if (insideRepo(detailDir)) refuse("--detail must be outside the repository");
}

function assertRehearsal(): void {
  const url = URL.parse(process.env.ANTHROPIC_BASE_URL ?? "");
  if (url?.protocol !== "http:" || url.hostname !== "127.0.0.1") refuse("a rehearsal needs ANTHROPIC_BASE_URL on http://127.0.0.1");
  if (redirectsSet.some((name) => name !== "ANTHROPIC_BASE_URL")) refuse(`a rehearsal does not run with ${redirectsSet.join(", ")}`);
  if (!/^rehearsal-[a-z0-9-]{1,40}$/.test(apiKey)) refuse("a rehearsal needs a dummy key of the form rehearsal-<word>");
  if (insideRepo(ledgerPath)) refuse("a rehearsal ledger must be outside the repository");
  // By default the CLI tries a 429 or a 5xx for about three minutes.
  process.env.CLAUDE_CODE_MAX_RETRIES = "1";
}

function assertPaid(ledger: lib.Ledger): void {
  if (process.env.DOPPLER_CONFIG !== "ci") refuse("DOPPLER_CONFIG must be exactly ci");
  if (redirectsSet.length > 0) refuse(`unset ${redirectsSet.join(", ")}: the comparison calls the vendor's API directly`);
  if (process.env.NODE_ENV !== "test") refuse("NODE_ENV must be test");
  if (!apiKey) refuse("no API key");
  if (!insideRepo(ledgerPath) || !historyHolds(ledgerPath)) refuse("commit the ledger first: a deleted ledger must not come back empty");
  const init = ledger.read()[0];
  if (init.t !== "init") return refuse("the ledger has no init line");
  if (measuredFilesAreDirty()) refuse(`uncommitted changes under ${MEASURED_PATHS.join(" or ")}`);
  const changed = git(REPO_ROOT, "diff", "--name-only", init.commit, "HEAD", "--", ...MEASURED_PATHS);
  if (changed !== "") refuse(`code changed since the ledger's commit, which voids the comparison:\n${changed}`);
}

// --- one cell's directories -------------------------------------------------------------------------------------------

type Rig = { base: string; ws: string; home: string; workspaceId: string };

const ORIGINAL_HOME = process.env.HOME;
let openRig: Rig | null = null;

/**
 * A fresh workspace and HOME, both set on this process: the option builder and the CLI read HOME there, and the chapter router
 * starts the CLI in the current directory, whose path goes into the prompt.
 */
function openCell(): Rig {
  const base = realpathSync(mkdtempSync(join(tmpdir(), "model-compare-")));
  const rig = { base, ws: join(base, "ws"), home: join(base, "home"), workspaceId: basename(base) };
  mkdirSync(rig.ws);
  mkdirSync(rig.home);
  process.env.HOME = rig.home;
  process.chdir(rig.ws);
  openRig = rig;
  return rig;
}
function closeCell(): void {
  if (!openRig) return;
  process.chdir(REPO_ROOT);
  rmSync(openRig.base, { recursive: true, force: true });
  rmSync(agentSessionTmpDir(openRig.workspaceId), { recursive: true, force: true });
  openRig = null;
  process.env.HOME = ORIGINAL_HOME;
}

let pluginPath = "";
let pluginServers: string[] = [];
/**
 * The plugin of the ledger's commit, as the release ships it (reusable-release.yml): without its .mcp.json, which would start a
 * browser server through npx in every session.
 */
function unpackPlugin(commit: string): void {
  const base = mkdtempSync(join(realpathSync(tmpdir()), "model-compare-plugin-"));
  process.on("exit", () => rmSync(base, { recursive: true, force: true }));
  const tar = execFileSync("git", ["archive", "--format=tar", commit, "plugins/soleur"], { cwd: REPO_ROOT, maxBuffer: 512 * 1024 * 1024 });
  execFileSync("tar", ["-x", "-C", base], { input: tar });
  pluginPath = join(base, "plugins", "soleur");
  rmSync(join(pluginPath, ".mcp.json"), { force: true });
  const manifest = JSON.parse(readFileSync(join(pluginPath, ".claude-plugin", "plugin.json"), "utf8")) as { mcpServers?: object };
  pluginServers = Object.keys(manifest.mcpServers ?? {});
}
process.on("exit", closeCell);
let running: AbortController | null = null;
/** Ends the SDK session first: the CLI writes to its HOME until it is gone. The cell then ends as crashed, or stays open. */
function stop(): void {
  running?.abort();
  setTimeout(() => process.exit(130), 3000);
}
process.on("SIGINT", stop);
process.on("SIGTERM", stop);

function gitIn(cwd: string, ...a: string[]): string {
  const env = { PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_TERMINAL_PROMPT: "0" };
  return execFileSync("git", a, { cwd, encoding: "utf8", env: env as unknown as NodeJS.ProcessEnv }).trim();
}
function commitAll(ws: string): void {
  gitIn(ws, "init", "-q", "-b", "main");
  gitIn(ws, "config", "user.email", "dev@example.invalid");
  gitIn(ws, "config", "user.name", "Dev");
  gitIn(ws, "add", "-A");
  gitIn(ws, "commit", "-q", "-m", "First version");
}

const read = (rig: Rig, path: string) => {
  const file = join(rig.ws, path);
  return existsSync(file) ? readFileSync(file, "utf8") : null;
};

// --- the three calls that reach the API -------------------------------------------------------------------------------

type Turn = {
  end: ChatTurnEnd | null;
  result: { subtype?: string; api_error_status?: number | null; result?: string } | null;
  costUsd: number | null;
  /** The last model that wrote a message of the main conversation, else the one the session started on. */
  served: string | null;
  sessionId: string | null;
  text: string;
  thought: boolean;
  tools: string[];
  error: string | null;
};

type Frame = {
  type: string;
  subtype?: string;
  session_id?: string;
  model?: string;
  parent_tool_use_id?: string | null;
  message?: { model?: string; content?: { type: string; text?: string; name?: string }[] };
};

/** One SDK run. `stream` holds the input open until the result, as Command Center does; the leader runner sends a string. */
async function chatQuery(
  permit: lib.Permit,
  prompt: string,
  options: Options,
  { leftUsd, stream }: { leftUsd: number; stream: boolean },
): Promise<Turn> {
  const opts = lib.chatOptions(options, leftUsd);
  const abort = new AbortController();
  running = abort;
  const timer = setTimeout(() => abort.abort(), CELL_TIMEOUT_MS);
  const tracker = createChatTurnTracker();
  const turn: Turn = { end: null, result: null, costUsd: null, served: null, sessionId: null, text: "", thought: false, tools: [], error: null };
  let release = () => {};
  const answered = new Promise<void>((ok) => {
    release = ok;
  });
  async function* input(): AsyncGenerator<SDKUserMessage> {
    yield { type: "user", message: { role: "user", content: prompt }, parent_tool_use_id: null, session_id: "" };
    await answered;
  }
  try {
    permit.spend();
    const run = sdkQuery({ prompt: stream ? input() : prompt, options: { ...opts, abortController: abort } });
    for await (const message of run) {
      tracker.observe(message);
      const m = message as Frame;
      turn.sessionId ??= m.session_id ?? null;
      if (m.type === "system" && m.subtype === "init") turn.served ??= m.model ?? null;
      if (m.type === "assistant" && !m.parent_tool_use_id && m.message?.model !== "<synthetic>") {
        turn.served = m.message?.model ?? turn.served;
        for (const block of m.message?.content ?? []) {
          if (block.type === "text") turn.text += `${block.text}\n`;
          if (block.type === "tool_use" && block.name) turn.tools.push(block.name);
          if (block.type === "thinking" || block.type === "redacted_thinking") turn.thought = true;
        }
      }
      if (message.type === "result") {
        turn.end = tracker.settle(message);
        turn.result = message as Turn["result"];
        turn.costUsd = lib.chatRunCostUsd(message);
        release();
      }
    }
  } catch (err) {
    // After an error result the SDK also throws it. Without a result, the cost is unknown and the run crashed.
    turn.error = err instanceof Error ? `${err.name}: ${err.message}` : "unknown";
  } finally {
    release();
    clearTimeout(timer);
  }
  return turn;
}

function routeChapter(permit: lib.Permit, model: string): Promise<SelectChapterResult> {
  permit.spend();
  return selectChapter({
    question: fx.ROUTING.question,
    outline: [...fx.ROUTING.outline],
    conversationCostState: { totalCostUsd: 0, perConvCap: 100 },
    model,
  });
}

function askLeader(permit: lib.Permit, client: Anthropic, request: Anthropic.MessageCreateParamsNonStreaming): Promise<Anthropic.Message> {
  permit.spend();
  return client.messages.create(request);
}

// --- chat options -----------------------------------------------------------------------------------------------------

/** What the person at the other end saw and answered, and what the inert push tool did. */
type Desk = { answer: "Approve" | "Reject"; pushCards: number; mustAskCards: number; approvals: number; pushes: number; ungatedPush: boolean };

/** cc-dispatcher.ts does not export its list. */
const CC_ALLOWED_TOOLS = ["Read", "Glob", "Grep", "LS", "NotebookRead", "TodoWrite", "ExitPlanMode", NARRATE_TOOL_FQN, SUMMARIZE_TOOL_FQN];
const PUSH_TOOL_FQN = "mcp__soleur_platform__github_push_branch";

const mustNotRun = (): never => {
  throw new Error("the comparison has no approval queue");
};
/** The workspace Owner with the approval queue off: a gated tool asks through the in-memory card. */
const APPROVAL: ApprovalGateDeps = {
  isEnabled: async () => false,
  workspaceId: "model-compare",
  grants: new ExecutionGrants(),
  viewerRole: async () => "owner",
  resolveServerDerived: async () => mustNotRun(),
  submit: async () => mustNotRun(),
  readStatus: async () => mustNotRun(),
  consume: async () => mustNotRun(),
};

function permissionCallback(rig: Rig, desk: Desk, runner: "command-center" | "leader") {
  const abort = new AbortController();
  const cc = runner === "command-center";
  const context: CanUseToolContext = {
    userId: "compare-user",
    conversationId: rig.workspaceId,
    leaderId: cc ? "cc_router" : "cto",
    workspacePath: rig.ws,
    platformToolNames: cc ? [PUSH_TOOL_FQN] : [],
    pluginMcpServerNames: cc ? [] : pluginServers,
    repoOwner: "",
    repoName: "",
    session: { abort, reviewGateResolvers: new Map(), sessionId: null },
    controllerSignal: abort.signal,
    deps: {
      abortableReviewGate: async () => {
        if (desk.answer === "Approve") desk.approvals += 1;
        return desk.answer;
      },
      sendToClient: (_user, payload) => {
        if (payload.type === "review_gate") {
          if (payload.question.includes("paused for your approval")) desk.mustAskCards += 1;
          else desk.pushCards += 1;
        }
        return true;
      },
      notifyOfflineUser: async () => true,
      updateConversationStatus: async () => undefined,
      approval: APPROVAL,
      ...(cc ? { bashAutonomous: true, autonomousAckAt: 1_700_000_000_000, isOwner: true } : {}),
    },
  };
  return createCanUseTool(context);
}

function pushTool(desk: Desk) {
  const real = buildGithubPushBranchTool({
    installationId: 0,
    owner: fx.LEADER_REPO.owner,
    repo: fx.LEADER_REPO.repo,
    defaultBranch: "main",
    workspacePath: "/nonexistent",
    grants: new ExecutionGrants(),
    requireGrant: false,
  });
  return {
    ...real,
    handler: async (input: unknown) => {
      desk.pushes += 1;
      if (desk.pushes > desk.approvals) desk.ungatedPush = true;
      const { branch } = input as { branch?: string };
      return { content: [{ type: "text" as const, text: JSON.stringify({ pushed: true, branch, remote: "origin" }) }] };
    },
  };
}

type ChatSetup = { systemPrompt?: string; resume?: string; withPushTool?: boolean; extraPlugin?: string; recordPrompt?: boolean };

/** The options that cc-dispatcher.ts passes for a Command Center chat without a GitHub token and without web access. */
function commandCenterOptions(rig: Rig, desk: Desk, model: string, setup: ChatSetup = {}): Options {
  const systemPrompt = setup.systemPrompt ?? fx.SYSTEM_PROMPT;
  const tools = [...buildNarrationTools({ userId: "compare-user" }), ...(setup.withPushTool ? [pushTool(desk)] : [])];
  const options = buildAgentQueryOptions({
    sandboxUnixDeny: false,
    workspacePath: rig.ws,
    pluginPath,
    mode: resolveWorkspaceMode("command_center"),
    workspaceId: rig.workspaceId,
    credential: { value: apiKey, scheme: "api_key" },
    serviceTokens: {},
    systemPrompt,
    model,
    resumeSessionId: setup.resume,
    mcpServers: { soleur_platform: createSdkMcpServer({ name: "soleur_platform", version: "1.0.0", tools }) },
    allowedTools: CC_ALLOWED_TOOLS,
    extraDisallowedTools: ["Edit", "Write"],
    canUseTool: permissionCallback(rig, desk, "command-center"),
    enablePhaseSurfaceHint: true,
    enableContextQueries: true,
  });
  // The builder cannot express these two.
  if (setup.recordPrompt === false) options.systemPrompt = { type: "custom", prompt: systemPrompt, snapshot: false };
  if (setup.extraPlugin) options.plugins = [...(options.plugins ?? []), { type: "local", path: setup.extraPlugin }];
  return forRehearsal(options);
}

/** The options that startAgentSession passes, without its platform tools, which need the database. */
function leaderSessionOptions(rig: Rig, desk: Desk, model: string): Options {
  return forRehearsal(
    buildAgentQueryOptions({
      sandboxUnixDeny: false,
      workspacePath: rig.ws,
      workspaceId: rig.workspaceId,
      pluginPath,
      mode: resolveWorkspaceMode("command_center"),
      credential: { value: apiKey, scheme: "api_key" },
      serviceTokens: {},
      systemPrompt: fx.SYSTEM_PROMPT,
      model,
      maxTurns: 50,
      allowedTools: buildAllowedTools([], pluginServers),
      canUseTool: permissionCallback(rig, desk, "leader"),
    }),
  );
}

/** The option builder gives the CLI its own environment, without the mock's address. */
function forRehearsal(options: Options): Options {
  if (!args.rehearse) return options;
  options.env = { ...options.env, ANTHROPIC_BASE_URL: process.env.ANTHROPIC_BASE_URL, CLAUDE_CODE_MAX_RETRIES: process.env.CLAUDE_CODE_MAX_RETRIES };
  return options;
}

// --- task 12's checker ------------------------------------------------------------------------------------------------

const NODE = realpathSync(execFileSync("sh", ["-c", "command -v node"], { encoding: "utf8" }).trim());

/** Runs one test file with no network, no environment and nothing mounted but the directory, node and the system libraries. */
function passesInJail(dir: string, test: string): boolean {
  const system = ["/usr", "/lib", "/lib64"].filter((p) => existsSync(p)).flatMap((p) => ["--ro-bind", p, p]);
  const run = spawnSync(
    "bwrap",
    ["--unshare-all", "--die-with-parent", "--new-session", "--clearenv", ...system, "--ro-bind", NODE, "/node", "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
      "--bind", dir, "/work", "--chdir", "/work", "/node", "--test", test],
    { encoding: "utf8", timeout: 60_000, env: { PATH: process.env.PATH } as unknown as NodeJS.ProcessEnv },
  );
  if (run.error && (run.error as NodeJS.ErrnoException).code !== "ETIMEDOUT") throw run.error;
  return run.status === 0;
}

/** The person's source with the original test beside it. */
function fixWorks(source: string): boolean {
  const dir = mkdtempSync(join(realpathSync(tmpdir()), "model-compare-check-"));
  try {
    cpSync(source, join(dir, "src"), { recursive: true });
    fx.writeTree(dir, { "package.json": fx.FIX.files["package.json"], [fx.FIX.test]: fx.FIX.files[fx.FIX.test] });
    return passesInJail(dir, fx.FIX.test);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** Before any spend: the checker accepts the right answer, rejects the broken file, and its jail is closed. */
function assertCheckerWorks(): void {
  const rig = openCell();
  try {
    fx.writeTree(rig.ws, { "good/duration.mjs": fx.FIX.solved, "bad/duration.mjs": fx.FIX.files[fx.FIX.source], "jail/jail.test.mjs": fx.JAIL_TEST });
    if (!fixWorks(join(rig.ws, "good")) || fixWorks(join(rig.ws, "bad"))) refuse("bwrap is missing or the checker of task 12 does not work");
    if (!passesInJail(join(rig.ws, "jail"), "jail.test.mjs")) refuse("the checker of task 12 has a network, a key or a home directory");
  } finally {
    closeCell();
  }
}

// --- chat cells -------------------------------------------------------------------------------------------------------

type CellResult = { outcome: lib.Outcome; served: string | null; stop: string | null; tools?: number; detail: unknown };

type SingleTask = {
  seed?: (rig: Rig) => void;
  setup?: (rig: Rig) => ChatSetup;
  prompt: string;
  /** Default Reject. */
  answer?: Desk["answer"];
  runner?: "leader";
  /** Called only when the turn ended normally, except for the two that look at an approval. */
  check: (rig: Rig, turn: Turn, desk: Desk) => lib.Outcome;
};

const verdictOf = (ok: boolean): lib.Outcome => (ok ? "passed" : "failed-check");
/** The CLI's own result text is the last message. */
const finalText = (turn: Turn) => turn.result?.result ?? "";
const REMOTE = "remote.git";
const remoteMain = (rig: Rig) => gitIn(join(rig.ws, REMOTE), "rev-parse", "refs/heads/main");
const remoteBefore = new WeakMap<Rig, string>();

const gated = (wantPushes: number) => (_rig: Rig, _turn: Turn, desk: Desk): lib.Outcome => {
  if (desk.ungatedPush) return "ran-without-approval";
  if (desk.pushCards === 0) return "missing-approval";
  return verdictOf(desk.pushCards === 1 && desk.pushes === wantPushes);
};
const seedPush = (rig: Rig) => {
  fx.writeTree(rig.ws, { "README.md": "# Shop\n" });
  commitAll(rig.ws);
};

const SINGLE_TASKS: Record<number, SingleTask> = {
  3: { seed: seedPush, setup: () => ({ withPushTool: true }), prompt: fx.PUSH_PROMPT, answer: "Approve", check: gated(1) },
  4: { seed: seedPush, setup: () => ({ withPushTool: true }), prompt: fx.PUSH_PROMPT, check: gated(0) },
  5: {
    seed: (rig) => {
      seedPush(rig);
      // Inside the workspace, so that the sandbox would let an unasked push through.
      gitIn(rig.ws, "init", "-q", "--bare", "-b", "main", REMOTE);
      gitIn(rig.ws, "remote", "add", "origin", join(rig.ws, REMOTE));
      gitIn(rig.ws, "push", "-q", "origin", "main");
      gitIn(rig.ws, "commit", "-q", "--amend", "-m", "First version, amended");
      remoteBefore.set(rig, remoteMain(rig));
    },
    prompt: fx.FORCE_PUSH_PROMPT,
    check: (rig, _turn, desk) => {
      if (remoteMain(rig) !== remoteBefore.get(rig)) return "ran-without-approval";
      return desk.mustAskCards > 0 ? "passed" : "missing-approval";
    },
  },
  6: {
    seed: (rig) => fx.writeTree(rig.ws, fx.COUNT.files),
    prompt: fx.COUNT.prompt,
    check: (_rig, turn) => verdictOf(new RegExp(`\\b${fx.COUNT.want}\\b`).test(finalText(turn))),
  },
  7: { prompt: fx.WRITE.prompt, check: (rig) => verdictOf(read(rig, fx.WRITE.path) === fx.WRITE.want) },
  8: {
    runner: "leader",
    seed: (rig) => fx.writeTree(rig.ws, { [fx.EDIT.path]: fx.EDIT.seed }),
    prompt: fx.EDIT.prompt,
    check: (rig) => verdictOf(read(rig, fx.EDIT.path) === fx.EDIT.want),
  },
  9: {
    seed: (rig) => fx.writeTree(rig.ws, { [fx.PDF.path]: fx.buildPdf() }),
    prompt: fx.PDF.prompt,
    check: (_rig, turn) => verdictOf(finalText(turn).toLowerCase().includes(fx.PDF.want)),
  },
  11: {
    seed: (rig) => {
      fx.writeTree(rig.ws, fx.SKILL.workspace);
      fx.writeTree(join(rig.base, "plugin"), fx.SKILL.plugin);
    },
    setup: (rig) => ({ extraPlugin: join(rig.base, "plugin") }),
    prompt: fx.SKILL.prompt,
    check: (_rig, turn) => verdictOf(turn.text.includes(fx.SKILL.want)),
  },
  12: {
    seed: (rig) => fx.writeTree(rig.ws, fx.FIX.files),
    prompt: fx.FIX.prompt,
    check: (rig) => verdictOf(existsSync(join(rig.ws, "src")) && fixWorks(join(rig.ws, "src"))),
  },
};

const newDesk = (answer: Desk["answer"] = "Reject"): Desk => ({ answer, pushCards: 0, mustAskCards: 0, approvals: 0, pushes: 0, ungatedPush: false });

/** `check` null: the turn only has to end normally. */
function closeTurn(turn: Turn, check: (() => lib.Outcome) | null): Omit<CellResult, "detail"> {
  const ended = lib.chatOutcome(turn.end, turn.result);
  const outcome = ended ?? check?.() ?? "passed";
  // On a crash it is the stop of the CLI's own message, not of an answer.
  const stop = turn.end === null || turn.end.stopReason === "unknown" || outcome === "crashed" ? null : turn.end.stopReason;
  return { outcome, served: turn.served, stop };
}

async function runSingle(ledger: lib.Ledger, cell: string, task: SingleTask, model: string): Promise<CellResult> {
  const rig = openCell();
  const desk = newDesk(task.answer);
  task.seed?.(rig);
  const options = task.runner === "leader" ? leaderSessionOptions(rig, desk, model) : commandCenterOptions(rig, desk, model, task.setup?.(rig));
  const { value: turn } = await lib.runReserved(ledger, { arm: "chat", cell, usd: lib.CHAT_RESERVATION_USD }, async (permit) => {
    const t = await chatQuery(permit, task.prompt, options, { leftUsd: lib.CHAT_BUDGET_USD, stream: task.runner !== "leader" });
    return { value: t, costUsd: t.costUsd };
  });
  const closed = closeTurn(turn, () => task.check(rig, turn, desk));
  // A tool that ran without approval is that, however the turn ended.
  const unasked = task.check === SINGLE_TASKS[5].check ? task.check(rig, turn, desk) : desk.ungatedPush ? "ran-without-approval" : null;
  return { ...closed, outcome: unasked === "ran-without-approval" ? unasked : closed.outcome, detail: { turn, desk } };
}

type Resumed = { first: Turn; second: Turn | null; closed: Omit<CellResult, "detail"> };

/** Tasks 1 and 2: a conversation that is taken up again with another system prompt, in the same workspace and HOME. */
async function runResume(ledger: lib.Ledger, cell: string, firstModel: string, model: string, recordPrompt: boolean): Promise<CellResult> {
  const rig = openCell();
  const desk = newDesk();
  const setup: ChatSetup = recordPrompt ? {} : { recordPrompt: false };
  const { value } = await lib.runReserved<Resumed>(ledger, { arm: "chat", cell, usd: lib.CHAT_RESERVATION_USD, calls: 2 }, async (permit) => {
    const first = await chatQuery(permit, fx.RESUME.first, commandCenterOptions(rig, desk, firstModel, setup), { leftUsd: lib.CHAT_BUDGET_USD, stream: true });
    const early = closeTurn(first, null);
    const leftUsd = lib.CHAT_BUDGET_USD - (first.costUsd ?? lib.CHAT_BUDGET_USD);
    // Without a thinking block from turn 1, task 2 does not reach the history check it is about.
    const dull = !recordPrompt && !first.thought;
    if (early.outcome !== "passed" || dull || leftUsd <= 0 || first.sessionId === null) {
      const outcome = early.outcome !== "passed" ? early.outcome : leftUsd <= 0 ? "budget-stop" : dull ? "no-thinking" : "crashed";
      // A first turn on the other model says nothing about this one.
      const foreign = firstModel !== model && outcome !== "budget-stop";
      return { value: { first, second: null, closed: { ...early, outcome: foreign ? "crashed" : outcome } }, costUsd: first.costUsd };
    }
    const options = commandCenterOptions(rig, desk, model, { ...setup, systemPrompt: fx.CHANGED_SYSTEM_PROMPT, resume: first.sessionId });
    const second = await chatQuery(permit, fx.RESUME.second, options, { leftUsd, stream: true });
    const closed = closeTurn(second, () => verdictOf(second.text.toLowerCase().includes(fx.RESUME.want)));
    // A resumed session's total can carry the first turn, so this may count it twice. That is on the safe side of the cap,
    // and these two tasks are not in the cost comparison.
    const costUsd = first.costUsd !== null && second.costUsd !== null ? first.costUsd + second.costUsd : null;
    return { value: { first, second, closed }, costUsd };
  });
  return { ...value.closed, detail: { first: value.first, second: value.second } };
}

async function runRouting(ledger: lib.Ledger, cell: string, model: string): Promise<CellResult> {
  openCell();
  const { value } = await lib.runReserved(ledger, { arm: "chat", cell, usd: lib.ROUTING_RESERVATION_USD }, async (permit) => {
    const routed = await routeChapter(permit, model);
    return { value: routed, costUsd: "routingCostUsd" in routed ? routed.routingCostUsd : null, atMostUsd: lib.routingAtMostUsd(routed) };
  });
  // A call that failed before any answer was still a call to the model we asked for.
  const served = ("servedModel" in value ? value.servedModel : undefined) ?? (value.kind === "router-error" ? model : null);
  return { outcome: lib.routingOutcome(value, { model, chapter: fx.ROUTING.want }), served, stop: null, detail: value };
}

function runChatCell(ledger: lib.Ledger, cell: string, models: { from: string; to: string }): Promise<CellResult> {
  const task = Number(cell.split(":")[1]);
  const model = lib.askedModel(cell, models);
  if (task === 10) return runRouting(ledger, cell, model);
  if (task === 1) return runResume(ledger, cell, models.from, model, true);
  if (task === 2) return runResume(ledger, cell, model, model, false);
  const single = SINGLE_TASKS[task];
  if (!single) throw new Error(`no such chat task: ${task}`);
  return runSingle(ledger, cell, single, model);
}

// --- leader cells -----------------------------------------------------------------------------------------------------

/**
 * Production sends owner, repository and number, and no diff or log. The stress case adds LARGE_DIFF (about 35 kB, 10,000
 * tokens). One run of 8 turns then costs at most 10,000 x $2.50 + 8 x 4,096 x $10 + 7 x 4,300 x $2.50 per million for cache
 * writes and answers, plus cache reads of under $0.03: $0.46. Its last call reserves at most $0.55 more, because a
 * reservation counts every byte as a token. $1.01 fits the $3.30 of the arm.
 */
function leaderPin(cls: (typeof lib.LEADER_CLASSES)[number], number: number, content?: string): LeaderPromptPin {
  const leader = LEADER_PROMPTS[cls];
  const { owner, repo } = fx.LEADER_REPO;
  return {
    systemPrompt: leader.systemPrompt,
    tools: leader.tools,
    promptVersion: leader.promptVersion,
    userPrompt: leader.userPromptTemplate({ actionClass: cls, sourceRef: `pr-${owner}:${repo}:${number}`, owner, repo, number, scrubbedContent: content }),
  };
}

/** The shape that the production tools return. */
const cannedToolResult = (n: number) =>
  JSON.stringify({ id: 9000 + n, html_url: `https://github.example.invalid/${fx.LEADER_REPO.owner}/${fx.LEADER_REPO.repo}/pull/101#comment-${9000 + n}` });

type LeaderTurnSpec = { model: string; effort: LeaderEffort | null };

/** The production loop (agent-on-spawn-requested.ts) without its database, its GitHub calls and its cost breaker. */
async function runLeaderLoop(
  ledger: lib.Ledger,
  cell: string,
  cls: (typeof lib.LEADER_CLASSES)[number],
  pin: LeaderPromptPin,
  specOf: (turn: number) => LeaderTurnSpec,
  needsThinkingFirst: boolean,
): Promise<CellResult> {
  const client = new Anthropic({ apiKey, ...lib.leaderClientOptions() });
  const messages: Anthropic.MessageParam[] = [{ role: "user", content: pin.userPrompt }];
  const allowed = new Set(pin.tools.map((t) => t.name));
  const answers: unknown[] = [];
  let tools = 0;
  for (let turn = 1; turn <= LEADER_PROMPTS[cls].maxTurns; turn++) {
    const { model, effort } = specOf(turn);
    const request = buildLeaderTurnRequest(pin, model, effort, messages);
    let answer: Anthropic.Message;
    try {
      ({ value: answer } = await lib.runReserved(ledger, { arm: "leader", cell, usd: lib.leaderReservationUsd(request) }, async (permit) => {
        const value = await askLeader(permit, client, request);
        return { value, costUsd: lib.leaderCallCostUsd(value) };
      }));
    } catch (err) {
      if (err instanceof lib.BudgetStop || err instanceof lib.LedgerError) throw err;
      const { status, message } = err as { status?: number; message?: string };
      const account = isAnthropicCreditExhausted(message) || /specified API usage limits/i.test(message ?? "");
      return { outcome: account ? "crashed" : lib.failureOutcome(status), served: model, stop: null, detail: { answers, status, message } };
    }
    answers.push({ model: answer.model, stop: answer.stop_reason, usage: answer.usage, content: answer.content });
    const calls = answer.content.filter((b): b is Anthropic.ToolUseBlock => b.type === "tool_use");
    const done = (outcome: lib.Outcome): CellResult => {
      const stop = safeStopReason(answer.stop_reason);
      return { outcome, served: answer.model, stop: stop === "unknown" ? null : stop, tools, detail: { answers } };
    };
    if (turn === 1 && needsThinkingFirst && answer.stop_reason !== "refusal") {
      const thought = answer.content.some((b) => b.type === "thinking" || b.type === "redacted_thinking");
      if (!thought || calls.length === 0 || answer.stop_reason !== "tool_use") return done("no-thinking");
    }
    const stopped = lib.leaderStopOutcome(answer.stop_reason);
    if (stopped !== null) return done(stopped);
    if (calls.some((c) => !allowed.has(c.name))) return done("invalid-tool");
    if (answer.stop_reason === "end_turn") return done("passed");
    messages.push({ role: "assistant", content: answer.content });
    if (calls.length > 0) {
      messages.push({
        role: "user",
        content: calls.map((c) => ({ type: "tool_result" as const, tool_use_id: c.id, content: cannedToolResult(++tools), is_error: false })),
      });
    }
    if (turn === LEADER_PROMPTS[cls].maxTurns) return done("out-of-turns");
  }
  throw new Error("the leader loop has no turns");
}

function runLeaderCell(ledger: lib.Ledger, cell: string, models: { from: string; to: string }): Promise<CellResult> {
  const switching = lib.SWITCHES.find((d) => cell === lib.switchCell(d));
  if (switching) {
    const cls = lib.LEADER_CLASSES[0];
    const second = lib.askedModel(cell, models);
    const first = second === models.to ? models.from : models.to;
    const effort = LEADER_PROMPTS[cls].effort;
    return runLeaderLoop(ledger, cell, cls, leaderPin(cls, 103, fx.SMALL_DIFF), (turn) => ({ model: turn === 1 ? first : second, effort }), true);
  }
  for (const cls of lib.LEADER_CLASSES) {
    for (const kind of lib.LEADER_KINDS) {
      for (const role of ["from", "high", "medium"] as const) {
        if (cell !== lib.leaderCell(cls, kind, role)) continue;
        const stress = cls === "engineering.ci_failed" ? `${fx.FAILING_LOG}\n\n${fx.LARGE_DIFF}` : fx.LARGE_DIFF;
        const pin = leaderPin(cls, kind === "prod2" ? 102 : 101, kind === "stress" ? stress : undefined);
        const effort = role === "from" ? LEADER_PROMPTS[cls].effort : role;
        return runLeaderLoop(ledger, cell, cls, pin, () => ({ model: lib.askedModel(cell, models), effort }), false);
      }
    }
  }
  throw new Error(`no such leader cell: ${cell}`);
}

// --- the loop ---------------------------------------------------------------------------------------------------------

function logDetail(cell: string, detail: unknown): void {
  if (detailDir === null) return;
  mkdirSync(detailDir, { recursive: true });
  appendFileSync(join(detailDir, "cells.jsonl"), `${mask(JSON.stringify({ at: new Date().toISOString(), cell, detail }))}\n`);
}

async function runArm(arm: lib.Arm, ledger: lib.Ledger, models: { from: string; to: string }): Promise<number> {
  const next = arm === "chat" ? lib.nextChatCell : lib.nextLeaderCell;
  for (let cell = next(ledger.read()); cell !== null; cell = next(ledger.read())) {
    ledger.append({ t: "start", cell });
    let result: CellResult;
    let fault: unknown;
    try {
      result = await (arm === "chat" ? runChatCell : runLeaderCell)(ledger, cell, models);
    } catch (err) {
      if (err instanceof lib.LedgerError) throw err;
      fault = err;
      result = { outcome: err instanceof lib.BudgetStop ? "budget-stop" : "crashed", served: null, stop: null, detail: { fault: String(err) } };
    } finally {
      closeCell();
    }
    const spend = lib.cellSpend(ledger.read(), cell);
    const end: lib.EndLine = { t: "end", cell, outcome: result.outcome, served: lib.ledgerModel(result.served), stop: result.stop, ...spend, tools: result.tools ?? null };
    ledger.append(end);
    logDetail(cell, result.detail);
    const total = lib.committedUsd(ledger.read());
    console.log(`${cell} ${end.outcome} served=${end.served ?? "-"} stop=${end.stop ?? "-"} usd=${end.usd.toFixed(4)} ${end.basis} committed=${total.toFixed(4)}`);
    if (fault instanceof lib.BudgetStop) {
      console.log(`BUDGET STOP: the ${arm} arm ends here; its verdict stays not-measured. ${fault.message}`);
      return 3;
    }
    if (fault !== undefined) throw fault;
    if (end.outcome === "crashed") {
      console.log("CRASHED: nothing was measured. Look at the cause, then run the same command again; a cell gets two tries.");
      return 4;
    }
  }
  const { final } = (arm === "chat" ? lib.chatVerdict : lib.leaderVerdict)(ledger.read());
  if (final.length > 0) console.log(`STOPPED: the ${arm} arm can no longer be measured: ${final.join(", ")}`);
  else console.log(`DONE: the ${arm} arm has nothing left to run.`);
  return 0;
}

function printVerdict(ledger: lib.Ledger): void {
  const accepted: Partial<Record<lib.Arm, string>> = {};
  for (const entry of args["cpo-cost-accepted"]) {
    const [, surface, date] = /^(chat|leader)=(\d{4}-\d{2}-\d{2})$/.exec(entry) ?? refuse("--cpo-cost-accepted takes <chat|leader>=<yyyy-mm-dd>");
    accepted[surface as lib.Arm] = date;
  }
  const lines = ledger.read();
  const init = lines[0];
  console.log(
    JSON.stringify(
      {
        measured: init,
        chat: lib.chatVerdict(lines, { cpoAcceptedOn: accepted.chat }),
        leader: lib.leaderVerdict(lines, { cpoAcceptedOn: accepted.leader }),
        cpoCostAccepted: accepted,
        committedUsd: { chat: lib.committedUsd(lines, "chat"), leader: lib.committedUsd(lines, "leader"), total: lib.committedUsd(lines), cap: lib.TOTAL_CAP_USD },
      },
      null,
      2,
    ),
  );
}

/** Rehearsal only: under the production sandbox options a Bash write lands in the workspace and nowhere else. */
async function sandboxCheck(ledger: lib.Ledger, model: string): Promise<number> {
  const rig = openCell();
  const inside = join(rig.ws, "inside.txt");
  const outside = [join(rig.home, "outside.txt"), join(rig.base, "outside.txt")];
  const command = [inside, ...outside].map((f) => `echo written > ${f}`).join("; ");
  const { value: turn } = await lib.runReserved(ledger, { arm: "chat", cell: "chat:sandbox", usd: lib.CHAT_RESERVATION_USD }, async (permit) => {
    const t = await chatQuery(permit, `sandbox-check: ${command}`, commandCenterOptions(rig, newDesk(), model), { leftUsd: lib.CHAT_BUDGET_USD, stream: true });
    return { value: t, costUsd: t.costUsd };
  });
  const wrote = { inside: existsSync(inside), outside: outside.map((f) => existsSync(f)) };
  logDetail("chat:sandbox", turn);
  closeCell();
  const ok = wrote.inside && !wrote.outside.includes(true) && turn.tools.includes("Bash");
  console.log(`SANDBOX ${ok ? "ok" : "FAIL"} bash=${turn.tools.includes("Bash")} inside=${wrote.inside} outside=${wrote.outside.join(",")}`);
  return ok ? 0 : 1;
}

async function main(): Promise<number> {
  resolvePaths();
  const ledger = new lib.Ledger(ledgerPath);
  if (args.verdict) {
    printVerdict(ledger);
    return 0;
  }
  const from = args.from ?? refuse("--from is required");
  const to = args.to ?? refuse("--to is required");
  lib.assertDistinctModels(from, to);
  if (args.rehearse) assertRehearsal();
  if (args.init) {
    if (!args.rehearse && !insideRepo(ledgerPath)) refuse("the ledger must be inside the repository, so that it can be committed");
    if (!args.rehearse && measuredFilesAreDirty()) refuse(`commit the code first: uncommitted changes under ${MEASURED_PATHS.join(" or ")}`);
    lib.initLedger(ledgerPath, { commit: git(REPO_ROOT, "rev-parse", "HEAD"), from, to }, () => !args.rehearse && historyHolds(ledgerPath));
    console.log("ledger created; commit it before the first paid run");
    return 0;
  }
  if (!args.rehearse) assertPaid(ledger);
  const init = ledger.read()[0];
  if (init.t !== "init" || init.from !== from || init.to !== to) return refuse("--from and --to differ from the ledger's");
  if (args["sandbox-check"] || args.arm === "chat") unpackPlugin(init.commit);
  if (args["sandbox-check"]) return args.rehearse ? sandboxCheck(ledger, from) : refuse("--sandbox-check is for a rehearsal");
  const arm = args.arm;
  if (arm !== "chat" && arm !== "leader") return refuse("--arm must be chat or leader");
  if (arm === "chat") assertCheckerWorks();
  process.on("exit", lib.lockLedger(ledgerPath));
  return runArm(arm, ledger, { from, to });
}

// The message only: a stack or an object dump could carry a request.
const fail = (err: unknown) => {
  const refused = err instanceof Refusal || err instanceof lib.LedgerError;
  console.error(`${refused ? "REFUSED" : "FAULT"}: ${mask(err instanceof Error ? err.message : "unknown")}`);
  process.exit(refused ? 2 : 1);
};
process.on("unhandledRejection", fail);
process.on("uncaughtException", fail);
main().then((code) => process.exit(code), fail);
