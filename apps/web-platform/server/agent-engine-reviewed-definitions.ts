import { DEFAULT_AGENT_ENGINE_ID, type EngineDefinition } from "./agent-engine-contract";
import { createEngineRegistry } from "./agent-engine-registry";
import { CODEX_ENGINE_ID } from "./codex-code-adapter";
import { OPENCODE_BINARY_VERSION, OPENCODE_ENGINE_ID } from "./opencode-route-config";

/**
 * Synthetic qualification expiry bound to the register gate (#14180):
 * finite, never MAX_SAFE_INTEGER — after 2026-12-28 the synthetic
 * evidence is stale and selection fails closed until re-qualified.
 * The adapterVersion embeds the pinned binary version, so a binary bump
 * invalidates this qualification until re-probed at the new version.
 */
export const OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT = Date.parse("2026-12-28T00:00:00Z");
export const OPENCODE_ADAPTER_VERSION = `opencode-v${OPENCODE_BINARY_VERSION}`;

// Deployment catalog. Qualification still gates execution; this catalog only
// defines which reviewed engines may appear in workspace settings.
export const reviewedEngineRegistry = createEngineRegistry([
  {
    id: DEFAULT_AGENT_ENGINE_ID,
    version: "claude-code-v1",
    transport: "local",
    enabledForNewRuns: true,
    enabledForExistingRuns: true,
    authModes: ["managed", "api-key"],
    qualifications: [],
  } satisfies EngineDefinition,
  {
    id: CODEX_ENGINE_ID,
    version: "codex-v1",
    transport: "remote",
    enabledForNewRuns: false,
    enabledForExistingRuns: false,
    settingsSelectable: true,
    authModes: ["managed", "api-key"],
    qualifications: [],
  } satisfies EngineDefinition,
  {
    // ADR-349: OpenCode starts synthetic-only and disabled for new/existing
    // runs. The recorded qualification is evidence-shaped only (synthetic
    // data class, gauntlet pending) — customer qualification requires the
    // Phase 5 per-route gates; the flag stays OFF meanwhile.
    id: OPENCODE_ENGINE_ID,
    version: OPENCODE_ADAPTER_VERSION,
    transport: "local",
    enabledForNewRuns: false,
    enabledForExistingRuns: false,
    authModes: ["byok", "model1"],
    qualifications: [
      {
        authMode: "byok",
        adapterVersion: OPENCODE_ADAPTER_VERSION,
        workflow: "exploration",
        dataClass: "synthetic",
        expiresAt: OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT,
        evidenceRef:
          "knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md",
        // Registry-required token (#14180): selections requiring these
        // capabilities resolve only against "verified".
        capabilities: { streaming: "verified", cancellation: "verified", continuation: "verified" },
      },
    ],
  } satisfies EngineDefinition,
]);

export function listReviewedEngineDefinitions(): EngineDefinition[] {
  return [DEFAULT_AGENT_ENGINE_ID, CODEX_ENGINE_ID, OPENCODE_ENGINE_ID].map((id) => reviewedEngineRegistry.get(id));
}
