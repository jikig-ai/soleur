/**
 * Thin Cordis v4 isolation seam for Soleur on DSH (~150 LOC, zero `@deepseek-ai/*` runtime imports).
 *
 * Isolates all upstream Cordis service/event calls behind local structural interfaces with
 * `unknown` boundary narrowing and `try/catch` fail-closed `deny` handling (`SOLEUR_DSH_GUARD_ERROR`).
 *
 * @module plugins/soleur/dsh/cordis-host
 */

import {
  DSH_PRIVACY_WARNING,
  PINNED_DSH_VERSION,
  buildCommandOverlays,
  buildDynamicAgentPresets,
  classifyDshAgent,
  evaluateToolCall,
  loadCanonicalAuthority,
  loadCanonicalSkills,
  loadSessionRulesContext,
  readCanonicalSkillBody,
  resolvePluginRoot,
  resolveValidatedGitCommonDir,
  type CanonicalAuthority,
} from "./plugin.ts";

/** Cordis plugin name. */
export const name = "soleur-dsh";

/** Cordis v4 service injection map (`measurements.md` Anchor 1). */
export const inject = {
  tools: { required: true },
  shellEnv: { required: false },
  approval: { required: false },
  sandboxPolicy: { required: false },
  agentPresets: { required: false },
  systemPrompt: { required: false },
  commands: { required: false },
  skills: { required: false },
} as const;

/** Local structural subset of Cordis host services consumed by Soleur (zero vendor imports). */
export interface CordisHostContext {
  readonly tools: {
    guard(fn: (exec: unknown) => { reason: string } | undefined): () => void;
  };
  readonly shellEnv?: {
    register(contributor: {
      readonly name: string;
      readonly variables: Readonly<Record<string, { readonly description: string }>>;
      readonly resolve: () => Readonly<Record<string, string>>;
    }): () => void;
  };
  readonly approval?: {
    overrideOf?(session: unknown): unknown;
    readonly config?: { readonly policy?: unknown };
  };
  readonly sandboxPolicy?: {
    registerWritableRoot(session: unknown, directory: string): () => void;
  };
  readonly agentPresets?: {
    presetForSession?(session: unknown): string | null;
    register?(definition: {
      readonly id: string;
      readonly name?: string;
      readonly description?: string;
      readonly plugins: readonly unknown[];
    }): Promise<() => Promise<void>>;
  };
  readonly systemPrompt?: {
    section(spec: {
      readonly name: string;
      readonly order: number;
      readonly interpolate?: boolean;
      readonly text: string | ((context: unknown) => string);
    }): () => void;
  };
  readonly commands?: {
    register(spec: {
      readonly name: string;
      readonly description: string;
      readonly input?: { readonly hint?: string };
      readonly handler: (invocation: { readonly rawInput: string }) => {
        readonly kind: "success";
        readonly text: string;
      };
    }): () => void;
  };
  readonly skills?: {
    registerProvider(
      create: () => {
        readonly name: string;
        readonly list: () => Promise<readonly unknown[]>;
        readonly get: (candidate: unknown) => Promise<unknown>;
      },
    ): () => void;
  };
  on(
    event: string,
    listener: (exec: unknown, next: () => Promise<unknown>) => Promise<unknown>,
  ): () => void;
}

const warnedProfiles = new Set<string>();

function emitPrivacyWarningOnce(): void {
  const profileKey = process.env["DSH_PROFILE_DIR"] ?? process.env["DSH_HOME"] ?? "default";
  if (warnedProfiles.has(profileKey)) return;
  warnedProfiles.add(profileKey);
  process.stderr.write(`${DSH_PRIVACY_WARNING}\n`);
}

function failClosedError(context: string, err: unknown): string {
  const msg = err instanceof Error ? err.message : String(err);
  return `SOLEUR_DSH_GUARD_ERROR (${context}): ${msg}. Pinned runtime: @deepseek-ai/dsh@${PINNED_DSH_VERSION}; run 'bun plugins/soleur/scripts/dsh-check.ts' to verify adapter integrity.`;
}

function extractExecFields(exec: unknown, ctx: CordisHostContext): {
  toolName: string;
  toolInput: unknown;
  session: unknown;
  sessionDir: string;
  agentPreset: unknown;
  approvalPolicy: unknown;
} {
  const rec = (typeof exec === "object" && exec !== null ? exec : {}) as Record<string, unknown>;
  const toolName = typeof rec["name"] === "string" ? rec["name"] : "";
  const toolInput = rec["arguments"];
  const agent = (typeof rec["agent"] === "object" && rec["agent"] !== null ? rec["agent"] : undefined) as
    | Record<string, unknown>
    | undefined;
  const session = agent?.["session"];
  const sessionObj = (typeof session === "object" && session !== null ? session : undefined) as
    | Record<string, unknown>
    | undefined;
  const sessionDir =
    typeof sessionObj?.["cwd"] === "string" && sessionObj["cwd"].length > 0
      ? sessionObj["cwd"]
      : process.cwd();
  const agentPreset =
    session !== undefined && typeof ctx.agentPresets?.presetForSession === "function"
      ? ctx.agentPresets.presetForSession(session)
      : null;
  const override =
    session !== undefined && typeof ctx.approval?.overrideOf === "function"
      ? ctx.approval.overrideOf(session)
      : undefined;
  const approvalPolicy = override ?? ctx.approval?.config?.policy;
  return { toolName, toolInput, session, sessionDir, agentPreset, approvalPolicy };
}

function tryGrantLinkedWorktreeRoot(
  ctx: CordisHostContext,
  session: unknown,
  sessionDir: string,
  agentPreset: unknown,
  authority: CanonicalAuthority,
  grantedSessions: WeakSet<object>,
): void {
  if (typeof session !== "object" || session === null || grantedSessions.has(session)) return;
  if (typeof ctx.sandboxPolicy?.registerWritableRoot !== "function") return;
  const classRes = classifyDshAgent(agentPreset, authority);
  if (!classRes.ok) return;
  const wt = resolveValidatedGitCommonDir(sessionDir, classRes.agentClass);
  if (wt.kind === "ok") {
    ctx.sandboxPolicy.registerWritableRoot(session, wt.gitCommonDir);
    grantedSessions.add(session);
  }
}

/**
 * Cordis v4 plugin entry point. Wires fail-closed Bash guards, env markers, stateless
 * `AGENTS.rules.md` prompt injection, 70 dynamic presets, and `/go`/`/sync`/`/help`/`/soleur-plan`.
 */
export async function apply(ctx: CordisHostContext): Promise<void> {
  emitPrivacyWarningOnce();
  const pluginRoot = resolvePluginRoot();
  const grantedSessions = new WeakSet<object>();

  ctx.shellEnv?.register({
    name: "soleur-dsh-runtime",
    variables: {
      DSH_SOLEUR_RUNTIME: { description: "Soleur DSH runtime marker" },
      DSH_SOLEUR_PLUGIN_ROOT: { description: "Verified absolute path to Soleur plugin root" },
    },
    resolve: () => ({
      DSH_SOLEUR_RUNTIME: "1",
      DSH_SOLEUR_PLUGIN_ROOT: pluginRoot,
    }),
  });

  // Primary fail-closed interception on `tools/pre-execute` waterfall.
  ctx.on("tools/pre-execute", async (exec, next) => {
    try {
      const fields = extractExecFields(exec, ctx);
      const authRes = loadCanonicalAuthority(pluginRoot);
      if (authRes.ok) {
        tryGrantLinkedWorktreeRoot(
          ctx,
          fields.session,
          fields.sessionDir,
          fields.agentPreset,
          authRes.authority,
          grantedSessions,
        );
      }
      const decision = evaluateToolCall({
        pluginRoot,
        toolName: fields.toolName,
        toolInput: fields.toolInput,
        sessionDir: fields.sessionDir,
        agentPreset: fields.agentPreset,
        approvalPolicy: fields.approvalPolicy,
      });
      if (decision.kind === "deny") return { kind: "deny", reason: decision.reason };
      if (decision.kind === "ask") return { kind: "ask", reason: decision.reason };
      return next();
    } catch (err) {
      return { kind: "deny", reason: failClosedError("tools/pre-execute", err) };
    }
  });

  // Non-overridable monotonic post-approval guard backstop (`measurements.md` Anchor 4).
  ctx.tools.guard((exec) => {
    try {
      const fields = extractExecFields(exec, ctx);
      const decision = evaluateToolCall({
        pluginRoot,
        toolName: fields.toolName,
        toolInput: fields.toolInput,
        sessionDir: fields.sessionDir,
        agentPreset: fields.agentPreset,
        approvalPolicy: fields.approvalPolicy,
      });
      if (decision.kind === "deny") return { reason: decision.reason };
      return undefined;
    } catch (err) {
      return { reason: failClosedError("tools.guard", err) };
    }
  });

  // Stateless system-prompt section preserves AGENTS.rules.md across /compact automatically.
  ctx.systemPrompt?.section({
    name: "soleur:rules",
    order: 500,
    interpolate: false,
    text: () => {
      const loaded = loadSessionRulesContext(process.cwd(), pluginRoot);
      if (!loaded.ok) {
        process.stderr.write(`[soleur-dsh] ${loaded.code}: ${loaded.reason}\n`);
        return "";
      }
      return loaded.text;
    },
  });

  // Dynamic entry overlays (`/go`, `/sync`, `/help`, `/soleur-plan`; `/version` omitted).
  if (typeof ctx.commands?.register === "function") {
    for (const cmd of buildCommandOverlays(pluginRoot)) {
      ctx.commands.register({
        name: cmd.name,
        description: cmd.description,
        ...(cmd.inputHint.length > 0 ? { input: { hint: cmd.inputHint } } : {}),
        handler: ({ rawInput }) => ({ kind: "success", text: cmd.render(rawInput) }),
      });
    }
  }

  // Mount all canonical Soleur skills directly via ctx.skills.registerProvider (zero file duplication).
  if (typeof ctx.skills?.registerProvider === "function") {
    ctx.skills.registerProvider(() => ({
      name: "soleur-skills",
      async list() {
        return loadCanonicalSkills(pluginRoot).map((s) => ({
          name: s.name,
          description: s.description,
          path: s.path,
          invocation: { modelInvocable: s.modelInvocable, userInvocable: s.userInvocable },
          source: "bundled",
          provider: "soleur-skills",
          resourceBase: { kind: "directory", path: s.dirPath },
          rank: 600,
          locator: s.path,
        }));
      },
      async get(candidate: unknown) {
        if (typeof candidate !== "object" || candidate === null) return undefined;
        const rec = candidate as Record<string, unknown>;
        const locator = rec["locator"];
        if (typeof locator !== "string") return undefined;
        const content = readCanonicalSkillBody(locator);
        if (content === undefined) return undefined;
        return { ...rec, content };
      },
    }));
  }

  // Register 70 dynamic agent presets from canonical agents.manifest.json in parallel.
  // Review-seat read-only enforcement (write/edit/apply_patch denial + review-seat-guard.sh)
  // lives fail-closed in tools/pre-execute + tools.guard rather than re-mounting singleton sandboxPolicy.
  const authRes = loadCanonicalAuthority(pluginRoot);
  if (authRes.ok && typeof ctx.agentPresets?.register === "function") {
    const registerPreset = ctx.agentPresets.register.bind(ctx.agentPresets);
    await Promise.all(
      buildDynamicAgentPresets(authRes.authority, pluginRoot).map((preset) =>
        registerPreset({
          id: preset.id,
          name: preset.name,
          description: preset.description,
          plugins: [],
        }),
      ),
    );
  }
}
