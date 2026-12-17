import type { EngineAdapter } from "./agent-engine-contract";
import { createClaudeCodeAdapter, type ClaudeCodeAdapterTransport } from "./claude-code-adapter";
import { createCodexAuthBoundary, createCodexCodeAdapter, type CodexAuthProvider, type CodexCodeAdapterTransport } from "./codex-code-adapter";
import { OPENCODE_ENGINE_ID, opencodeError } from "./opencode-route-config";
import type { EngineAdapterFactory } from "./agent-engine-adapter-factory";

export function composeReviewedEngineFactories(options: {
  /** Additive registrations for reviewed engines beyond the built-in adapters. */
  additionalFactories?: Readonly<Record<string, EngineAdapterFactory>>;
  claudeTransport?: ClaudeCodeAdapterTransport;
  codexTransport?: CodexCodeAdapterTransport;
  codexAuth?: CodexAuthProvider;
  createClaude?: (transport: ClaudeCodeAdapterTransport) => EngineAdapter;
  createCodex?: (transport: CodexCodeAdapterTransport, auth: ReturnType<typeof createCodexAuthBoundary>) => EngineAdapter;
}): Partial<Record<string, EngineAdapterFactory>> {
  // #14225 PATH-12: the shared composition helper owns one key-name guard
  // and constructs no OpenCode branch. OpenCode factory registration lives
  // only in opencode-web-runtime.ts after its resolver/verdict gates; a
  // smuggled `opencode` key from any internal caller refuses before spread.
  if (
    options.additionalFactories &&
    Object.prototype.hasOwnProperty.call(options.additionalFactories, OPENCODE_ENGINE_ID)
  ) {
    throw opencodeError(
      "Reviewed composition forbids a caller-supplied opencode factory",
      "opencode_test_seam_forbidden",
    );
  }
  const factories: Partial<Record<string, EngineAdapterFactory>> = { ...options.additionalFactories };
  if (options.claudeTransport) {
    const create = options.createClaude ?? createClaudeCodeAdapter;
    factories["claude-code"] = () => create(options.claudeTransport!);
  }
  if (options.codexTransport && options.codexAuth) {
    const create = options.createCodex ?? createCodexCodeAdapter;
    factories.codex = () => create(options.codexTransport!, createCodexAuthBoundary(options.codexAuth!));
  }
  return factories;
}
