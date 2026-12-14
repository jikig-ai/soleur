import { DEFAULT_AGENT_ENGINE_ID, type EngineDefinition } from "./agent-engine-contract";
import { createEngineRegistry } from "./agent-engine-registry";
import { CODEX_ENGINE_ID } from "./codex-code-adapter";
import { OPENCODE_ENGINE_ID } from "./opencode-code-adapter";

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
    authModes: ["managed", "api-key"],
    qualifications: [],
  } satisfies EngineDefinition,
  {
    // ADR-349: OpenCode starts synthetic-only and disabled for new/existing
    // runs. The recorded qualification is evidence-shaped only (synthetic
    // data class, gauntlet pending) — customer qualification requires the
    // Phase 5 per-route gates; the flag stays OFF meanwhile.
    id: OPENCODE_ENGINE_ID,
    version: "opencode-v1",
    transport: "local",
    enabledForNewRuns: false,
    enabledForExistingRuns: false,
    authModes: ["byok", "model1"],
    qualifications: [
      {
        authMode: "byok",
        adapterVersion: "opencode-v1",
        workflow: "exploration",
        dataClass: "synthetic",
        expiresAt: Number.MAX_SAFE_INTEGER,
        evidenceRef:
          "knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md",
        capabilities: { streaming: "supported", cancellation: "supported", continuation: "supported" },
      },
    ],
  } satisfies EngineDefinition,
]);

export function listReviewedEngineDefinitions(): EngineDefinition[] {
  return [DEFAULT_AGENT_ENGINE_ID, CODEX_ENGINE_ID, OPENCODE_ENGINE_ID].map((id) => reviewedEngineRegistry.get(id));
}
