import type { EngineAdapter } from "./agent-engine-contract";
import { createClaudeCodeAdapter, type ClaudeCodeAdapterTransport } from "./claude-code-adapter";
import { createCodexAuthBoundary, createCodexCodeAdapter, type CodexAuthProvider, type CodexCodeAdapterTransport } from "./codex-code-adapter";
import { createOpencodeAuthBoundary, createOpencodeCodeAdapter, type OpencodeAuthProvider, type OpencodeCodeAdapterTransport } from "./opencode-code-adapter";
import {
  OPENCODE_ENGINE_ID,
  isOpencodeRouteVerdict,
  opencodeError,
  type OpencodeRouteVerdict,
} from "./opencode-route-config";
import type { EngineAdapterFactory } from "./agent-engine-adapter-factory";

export function composeReviewedEngineFactories(options: {
  /** Additive registrations for reviewed engines beyond the built-in adapters. */
  additionalFactories?: Readonly<Record<string, EngineAdapterFactory>>;
  claudeTransport?: ClaudeCodeAdapterTransport;
  codexTransport?: CodexCodeAdapterTransport;
  codexAuth?: CodexAuthProvider;
  opencodeTransport?: OpencodeCodeAdapterTransport;
  opencodeAuth?: OpencodeAuthProvider;
  /** Branded resolver verdict (#14182): the opencode factory registers ONLY
   *  when handed a resolver-minted verdict — a plain boolean (or a forged
   *  look-alike) never suffices; transport+auth possession alone never does. */
  opencodeVerdict?: OpencodeRouteVerdict;
  createClaude?: (transport: ClaudeCodeAdapterTransport) => EngineAdapter;
  createCodex?: (transport: CodexCodeAdapterTransport, auth: ReturnType<typeof createCodexAuthBoundary>) => EngineAdapter;
  createOpencode?: (transport: OpencodeCodeAdapterTransport, auth: ReturnType<typeof createOpencodeAuthBoundary>) => EngineAdapter;
}): Partial<Record<string, EngineAdapterFactory>> {
  // #14225 chokepoint: the OpenCode runtime constructs `opencode` itself
  // (verdict-gated below); an additionalFactories opencode key is refused
  // for every caller, codex-web-runtime included.
  if (options.additionalFactories && OPENCODE_ENGINE_ID in options.additionalFactories) {
    throw opencodeError(
      "composition forbids a caller-supplied opencode factory",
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
  if (options.opencodeTransport && options.opencodeAuth && isOpencodeRouteVerdict(options.opencodeVerdict)) {
    const create = options.createOpencode ?? createOpencodeCodeAdapter;
    factories.opencode = () => create(options.opencodeTransport!, createOpencodeAuthBoundary(options.opencodeAuth!));
  }
  return factories;
}
