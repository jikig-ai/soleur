/**
 * Stage 0 Spike S4 (#9846) — Pure Phase-2 executor query construction.
 *
 * Strictly zero Supabase, BYOK, service-role, cc-dispatcher, or control-plane-prep imports
 * (enforced by Guard 1 Scan 2 in `boundary-guard.test.ts`).
 *
 * Builds the sanitized Agent SDK query options and environment strictly from the immutable
 * `RemoteQueryInitPayload` received over the wire, enforcing multi-tenant SDK hygiene and
 * ADR-354 custom-base-URL invariants.
 */
import type { RemoteQueryInitPayload } from "./protocol";

export interface ConstructedExecutorQuery {
  readonly cwd: string;
  readonly systemPrompt: string;
  readonly resumeSessionId?: string;
  readonly settingSources: readonly [];
  readonly allowedTools: readonly string[];
  readonly disallowedTools: readonly string[];
  readonly env: Readonly<Record<string, string>>;
  readonly credentialHandle: string;
  readonly authScheme: "api_key" | "oauth_token";
  readonly hygieneVerified: {
    readonly settingSourcesCount: 0;
    readonly claudeConfigDir: string;
    readonly disableAutoMemory: "1";
    readonly fineGrainedToolStreaming: "1";
    readonly byteStreamIdleTimeoutMs: "180000";
    readonly cwd: string;
    readonly allowedToolsCount: number;
    readonly disallowedToolsCount: number;
  };
}

/**
 * Pure Phase-2 executor query builder. Never re-resolves workspaceId, never reads process.env
 * for secrets, and never receives plaintext Anthropic/GitHub credentials.
 */
export function constructExecutorQuery(init: RemoteQueryInitPayload): ConstructedExecutorQuery {
  const { sdkHygiene } = init;

  // Enforce multi-tenant SDK hygiene + ADR-354 custom-base-URL env invariants.
  // Note: no ANTHROPIC_API_KEY or CLAUDE_CODE_OAUTH_TOKEN is populated here —
  // Stage 1 routes ANTHROPIC_BASE_URL through the hop-side relay (S3 #9845) keyed by
  // the opaque credentialHandle.
  const env: Record<string, string> = {
    CLAUDE_CONFIG_DIR: sdkHygiene.claudeConfigDir,
    CLAUDE_CODE_DISABLE_AUTO_MEMORY: sdkHygiene.disableAutoMemory,
    CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING: sdkHygiene.fineGrainedToolStreaming,
    CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS: sdkHygiene.byteStreamIdleTimeoutMs,
    SOLEUR_EXECUTOR_CREDENTIAL_HANDLE: init.credentialHandle,
  };

  return {
    cwd: init.resolvedCwd,
    systemPrompt: init.systemPrompt,
    ...(init.resumeSessionId ? { resumeSessionId: init.resumeSessionId } : {}),
    settingSources: sdkHygiene.settingSources,
    allowedTools: [...sdkHygiene.allowedTools],
    disallowedTools: [...sdkHygiene.disallowedTools],
    env,
    credentialHandle: init.credentialHandle,
    authScheme: init.authScheme,
    hygieneVerified: {
      settingSourcesCount: 0,
      claudeConfigDir: sdkHygiene.claudeConfigDir,
      disableAutoMemory: sdkHygiene.disableAutoMemory,
      fineGrainedToolStreaming: sdkHygiene.fineGrainedToolStreaming,
      byteStreamIdleTimeoutMs: sdkHygiene.byteStreamIdleTimeoutMs,
      cwd: init.resolvedCwd,
      allowedToolsCount: sdkHygiene.allowedTools.length,
      disallowedToolsCount: sdkHygiene.disallowedTools.length,
    },
  };
}
