/**
 * Thin Cordis v4 isolation seam for Soleur on DSH (zero `@deepseek-ai/*` runtime imports).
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

function extractSessionCwd(session: unknown): string | undefined {
  if (typeof session !== "object" || session === null) return undefined;
  const rec = session as Record<string, unknown>;
  if (typeof rec["cwd"] === "string" && rec["cwd"].length > 0) return rec["cwd"];
  const header = rec["header"];
  if (typeof header === "object" && header !== null) {
    const hRec = header as Record<string, unknown>;
    if (typeof hRec["cwd"] === "string" && hRec["cwd"].length > 0) return hRec["cwd"];
  }
  return undefined;
}

function extractExecFields(exec: unknown, ctx: CordisHostContext): {
  toolName: string;
  toolInput: unknown;
  session: unknown;
  sessionDir: string;
  agentPreset: unknown;
  approvalPolicy: unknown;
} {
  if (typeof exec !== "object" || exec === null || Array.isArray(exec)) {
    throw new Error("malformed exec payload (expected object)");
  }
  const rec = exec as Record<string, unknown>;
  const rawName = rec["name"];
  if (typeof rawName !== "string" || rawName.trim().length === 0) {
    throw new Error("missing or non-string exec.name");
  }
  const toolInput = rec["arguments"];
  const agent = (typeof rec["agent"] === "object" && rec["agent"] !== null ? rec["agent"] : undefined) as
    | Record<string, unknown>
    | undefined;
  const session = agent?.["session"];
  const sessionDir = extractSessionCwd(session) ?? process.cwd();

  // Fail closed if session or presetForSession is absent: only a genuine
  // `ctx.agentPresets.presetForSession(session) === null` classifies as headless main.
  let agentPreset: unknown;
  if (session !== undefined && typeof ctx.agentPresets?.presetForSession === "function") {
    agentPreset = ctx.agentPresets.presetForSession(session);
  } else {
    agentPreset = undefined;
  }

  const override =
    session !== undefined && typeof ctx.approval?.overrideOf === "function"
      ? ctx.approval.overrideOf(session)
      : undefined;
  const approvalPolicy = override ?? ctx.approval?.config?.policy;
  return { toolName: rawName, toolInput, session, sessionDir, agentPreset, approvalPolicy };
}

function syncLinkedWorktreeGrant(
  ctx: CordisHostContext,
  session: unknown,
  sessionDir: string,
  agentPreset: unknown,
  authority: CanonicalAuthority,
  grantedDisposers: WeakMap<object, () => void>,
  checkedSessions: WeakMap<object, "ok" | "absent" | "denied">,
): void {
  if (typeof session !== "object" || session === null) return;

  const classRes = classifyDshAgent(agentPreset, authority);
  // Immediately revoke any prior writable-root grant if session switched to review or unclassified.
  if (!classRes.ok || classRes.agentClass === "review") {
    const existingDispose = grantedDisposers.get(session);
    if (existingDispose) {
      existingDispose();
      grantedDisposers.delete(session);
      checkedSessions.delete(session);
    }
    return;
  }

  if (checkedSessions.has(session)) return;
  if (typeof ctx.sandboxPolicy?.registerWritableRoot !== "function") return;

  const wt = resolveValidatedGitCommonDir(sessionDir, classRes.agentClass);
  if (wt.kind === "ok") {
    const dispose = ctx.sandboxPolicy.registerWritableRoot(session, wt.gitCommonDir);
    grantedDisposers.set(session, dispose);
    checkedSessions.set(session, "ok");
  } else if (wt.kind === "absent") {
    checkedSessions.set(session, "absent");
  } else {
    checkedSessions.set(session, "denied");
    process.stderr.write(`[soleur-dsh] ${wt.code}: ${wt.reason}\n`);
  }
}

/**
 * Cordis v4 plugin entry point. Attaches fail-closed guards FIRST, then isolates optional
 * Cordis services (`shellEnv`, `systemPrompt`, `commands`, `skills`, `agentPresets`).
 */
export async function apply(ctx: CordisHostContext): Promise<void> {
  emitPrivacyWarningOnce();
  const pluginRoot = resolvePluginRoot();
  const grantedDisposers = new WeakMap<object, () => void>();
  const checkedSessions = new WeakMap<object, "ok" | "absent" | "denied">();
  const seenByPreExecute = new WeakSet<object>();

  // 1. Attach primary fail-closed interception FIRST before any optional service registration.
  ctx.on("tools/pre-execute", async (exec, next) => {
    try {
      if (typeof exec === "object" && exec !== null) {
        seenByPreExecute.add(exec);
      }
      const fields = extractExecFields(exec, ctx);
      const authRes = loadCanonicalAuthority(pluginRoot);
      if (!authRes.ok) {
        return { kind: "deny", reason: `${authRes.code}: ${authRes.reason}` };
      }
      syncLinkedWorktreeGrant(
        ctx,
        fields.session,
        fields.sessionDir,
        fields.agentPreset,
        authRes.authority,
        grantedDisposers,
        checkedSessions,
      );
      const decision = evaluateToolCall({
        pluginRoot,
        toolName: fields.toolName,
        toolInput: fields.toolInput,
        sessionDir: fields.sessionDir,
        agentPreset: fields.agentPreset,
        approvalPolicy: fields.approvalPolicy,
        authority: authRes.authority,
      });
      if (decision.kind === "deny") return { kind: "deny", reason: decision.reason };
      if (decision.kind === "ask") return { kind: "ask", reason: decision.reason };
      return next();
    } catch (err) {
      return { kind: "deny", reason: failClosedError("tools/pre-execute", err) };
    }
  });

  // 2. Attach non-overridable monotonic post-approval guard backstop (`measurements.md` Anchor 4).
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
      // If another plugin short-circuited tools/pre-execute without calling next(), block ask verdicts.
      if (
        decision.kind === "ask" &&
        (typeof exec !== "object" || exec === null || !seenByPreExecute.has(exec))
      ) {
        return { reason: `SOLEUR_DSH_GUARD_ERROR (tools.guard): ${decision.reason} bypassed tools/pre-execute` };
      }
      return undefined;
    } catch (err) {
      return { reason: failClosedError("tools.guard", err) };
    }
  });

  // 3. Optional Cordis service registrations — each isolated in its own try/catch so upstream
  // schema drift in an optional service can never abort Guard 1 enforcement.
  try {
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
  } catch (err) {
    process.stderr.write(`[soleur-dsh] shellEnv.register failed: ${err instanceof Error ? err.message : String(err)}\n`);
  }

  try {
    ctx.systemPrompt?.section({
      name: "soleur:rules",
      order: 500,
      interpolate: false,
      text: (assembleContext: unknown) => {
        const ctxRec =
          typeof assembleContext === "object" && assembleContext !== null
            ? (assembleContext as Record<string, unknown>)
            : undefined;
        const workspaceDir = extractSessionCwd(ctxRec?.["session"]) ?? process.cwd();
        const loaded = loadSessionRulesContext(workspaceDir, pluginRoot);
        if (!loaded.ok) {
          process.stderr.write(`[soleur-dsh] ${loaded.code}: ${loaded.reason}\n`);
          return "";
        }
        return loaded.text;
      },
    });
  } catch (err) {
    process.stderr.write(`[soleur-dsh] systemPrompt.section failed: ${err instanceof Error ? err.message : String(err)}\n`);
  }

  try {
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
  } catch (err) {
    process.stderr.write(`[soleur-dsh] commands.register failed: ${err instanceof Error ? err.message : String(err)}\n`);
  }

  try {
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
          const content = readCanonicalSkillBody(pluginRoot, locator);
          if (content === undefined) return undefined;
          return { ...rec, content };
        },
      }));
    }
  } catch (err) {
    process.stderr.write(`[soleur-dsh] skills.registerProvider failed: ${err instanceof Error ? err.message : String(err)}\n`);
  }

  try {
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
  } catch (err) {
    process.stderr.write(`[soleur-dsh] agentPresets.register failed: ${err instanceof Error ? err.message : String(err)}\n`);
  }
}
