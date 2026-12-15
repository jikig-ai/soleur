import type { EngineAdapter } from "./agent-engine-contract";
import { createClaudeCodeAdapter, type ClaudeCodeAdapterTransport } from "./claude-code-adapter";
import { createCodexAuthBoundary, createCodexCodeAdapter, type CodexAuthProvider, type CodexCodeAdapterTransport } from "./codex-code-adapter";
import { createOpencodeAuthBoundary, createOpencodeCodeAdapter, type OpencodeAuthProvider, type OpencodeCodeAdapterTransport } from "./opencode-code-adapter";
import {
  isOpencodeRouteVerdict,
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
  // #14228 FIX-2: composition is engine-agnostic — the smuggled-opencode
  // refusal lives solely in the OpenCode runtime guard
  // (`assertNoSmuggledOpencodeFactory`), which asserts before composing on
  // every OpenCode path. PATH-12 composition ownership stays tracked in
  // #14225; no OpenCode policy throws from this shared module.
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
