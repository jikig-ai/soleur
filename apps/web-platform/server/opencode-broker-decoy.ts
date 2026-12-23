/**
 * Deterministic, network-free synthetic validation port for Stage-1 PR B (W01).
 *
 * Boundary rules (CTO T43 / Guard 1 / #14404):
 * - PR B MUST NOT create `server/opencode-inference-broker.ts` or perform any
 *   live OpenRouter/Mistral HTTP requests (`#14491`/D10).
 * - Synthetic qualification fixtures import this decoy directly.
 * - Validation failure or rejection NEVER falls back to direct `validateToken`.
 * - Validation success NEVER issues inference authority (`inferenceAuthorized: false`).
 */

export const OPENCODE_DECOY_PORT_ID = "opencode.broker.decoy.pr-b.v1" as const;

/** Non-secret synthetic token prefix accepted by the PR B decoy port. */
export const OPENCODE_DECOY_VALID_PREFIX = "decoy-openrouter-valid-" as const;

export type OpencodeDecoyFailureCode =
  | "decoy_provider_unsupported"
  | "decoy_tenant_invalid"
  | "decoy_candidate_invalid"
  | "decoy_grant_scope_invalid"
  | "decoy_token_invalid"
  | "decoy_token_rejected"
  | "decoy_broker_unavailable";

export interface OpencodeDecoyValidationInput {
  readonly providerId: "openrouter";
  readonly tenantId: string;
  readonly candidateId: string;
  readonly token: string;
  readonly grantScope: "credential_validation";
}

export type OpencodeDecoyValidationResult =
  | {
      readonly ok: true;
      readonly portId: typeof OPENCODE_DECOY_PORT_ID;
      readonly providerId: "openrouter";
      readonly candidateId: string;
      readonly synthetic: true;
      readonly inferenceAuthorized: false;
      readonly attempts: 1;
    }
  | {
      readonly ok: false;
      readonly portId: typeof OPENCODE_DECOY_PORT_ID;
      readonly synthetic: true;
      readonly code: OpencodeDecoyFailureCode;
      readonly fallbackAttempted: false;
    };

export interface OpencodeBrokerDecoyPort {
  readonly portId: typeof OPENCODE_DECOY_PORT_ID;
  validateCredential(input: OpencodeDecoyValidationInput): Promise<OpencodeDecoyValidationResult>;
}

function reject(code: OpencodeDecoyFailureCode): OpencodeDecoyValidationResult {
  return {
    ok: false,
    portId: OPENCODE_DECOY_PORT_ID,
    synthetic: true,
    code,
    fallbackAttempted: false,
  };
}

/**
 * Deterministic, network-free credential validation for PR B synthetic fixtures.
 * Never makes network calls, never persists ciphertext, never falls back to
 * `validateToken`, and never grants inference authority.
 */
export async function validateOpencodeCredentialDecoy(
  input: OpencodeDecoyValidationInput,
): Promise<OpencodeDecoyValidationResult> {
  if (!input || typeof input !== "object") {
    return reject("decoy_token_invalid");
  }
  if (input.providerId !== "openrouter") {
    return reject("decoy_provider_unsupported");
  }
  if (typeof input.tenantId !== "string" || input.tenantId.trim().length === 0) {
    return reject("decoy_tenant_invalid");
  }
  if (typeof input.candidateId !== "string" || input.candidateId.trim().length === 0) {
    return reject("decoy_candidate_invalid");
  }
  if (input.grantScope !== "credential_validation") {
    return reject("decoy_grant_scope_invalid");
  }
  if (typeof input.token !== "string" || input.token.trim().length === 0) {
    return reject("decoy_token_invalid");
  }
  const trimmed = input.token.trim();
  if (!trimmed.startsWith(OPENCODE_DECOY_VALID_PREFIX) || trimmed.length <= OPENCODE_DECOY_VALID_PREFIX.length) {
    return reject("decoy_token_rejected");
  }
  return {
    ok: true,
    portId: OPENCODE_DECOY_PORT_ID,
    providerId: "openrouter",
    candidateId: input.candidateId.trim(),
    synthetic: true,
    inferenceAuthorized: false,
    attempts: 1,
  };
}

export function createOpencodeBrokerDecoyPort(options: {
  readonly simulateFailureCode?: OpencodeDecoyFailureCode;
} = {}): OpencodeBrokerDecoyPort {
  return Object.freeze({
    portId: OPENCODE_DECOY_PORT_ID,
    validateCredential: async (input: OpencodeDecoyValidationInput) => {
      if (options.simulateFailureCode) {
        return reject(options.simulateFailureCode);
      }
      return validateOpencodeCredentialDecoy(input);
    },
  });
}
