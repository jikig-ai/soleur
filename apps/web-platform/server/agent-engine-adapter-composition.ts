import type { EngineAdapter } from "./agent-engine-contract";
import { createClaudeCodeAdapter, type ClaudeCodeAdapterTransport } from "./claude-code-adapter";
import { createCodexAuthBoundary, createCodexCodeAdapter, type CodexAuthProvider, type CodexCodeAdapterTransport } from "./codex-code-adapter";
import { createOpencodeAuthBoundary, createOpencodeCodeAdapter, type OpencodeAuthProvider, type OpencodeCodeAdapterTransport } from "./opencode-code-adapter";
import type { EngineAdapterFactory } from "./agent-engine-adapter-factory";

export function composeReviewedEngineFactories(options: {
  /** Additive registrations for reviewed engines beyond the built-in adapters. */
  additionalFactories?: Readonly<Record<string, EngineAdapterFactory>>;
  claudeTransport?: ClaudeCodeAdapterTransport;
  codexTransport?: CodexCodeAdapterTransport;
  codexAuth?: CodexAuthProvider;
  opencodeTransport?: OpencodeCodeAdapterTransport;
  opencodeAuth?: OpencodeAuthProvider;
  /** Resolver-enable gate (#14176): the opencode factory registers ONLY
   *  when the route resolver yielded an enabled route (and the cohort
   *  flag is on) — transport+auth possession alone never suffices. */
  opencodeEnabled?: boolean;
  createClaude?: (transport: ClaudeCodeAdapterTransport) => EngineAdapter;
  createCodex?: (transport: CodexCodeAdapterTransport, auth: ReturnType<typeof createCodexAuthBoundary>) => EngineAdapter;
  createOpencode?: (transport: OpencodeCodeAdapterTransport, auth: ReturnType<typeof createOpencodeAuthBoundary>) => EngineAdapter;
}): Partial<Record<string, EngineAdapterFactory>> {
  const factories: Partial<Record<string, EngineAdapterFactory>> = { ...options.additionalFactories };
  if (options.claudeTransport) {
    const create = options.createClaude ?? createClaudeCodeAdapter;
    factories["claude-code"] = () => create(options.claudeTransport!);
  }
  if (options.codexTransport && options.codexAuth) {
    const create = options.createCodex ?? createCodexCodeAdapter;
    factories.codex = () => create(options.codexTransport!, createCodexAuthBoundary(options.codexAuth!));
  }
  if (options.opencodeTransport && options.opencodeAuth && options.opencodeEnabled === true) {
    const create = options.createOpencode ?? createOpencodeCodeAdapter;
    factories.opencode = () => create(options.opencodeTransport!, createOpencodeAuthBoundary(options.opencodeAuth!));
  }
  return factories;
}
