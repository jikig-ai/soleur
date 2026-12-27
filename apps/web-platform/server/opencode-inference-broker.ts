import {
  isAllowedProviderOperation,
  type OpencodeAllowedProviderOperation,
  type OpencodeBrokerErrorCode,
} from "./opencode-broker-contract";

/**
 * Wiring-only composition root for `opencode.broker.v1` (CTO ARCH-04 / ARCH-05).
 *
 * Created ONCE in Stage-2 PR C with zero independent validation, decryption,
 * cap, retry, or transport logic. Exports the exact six broker functions.
 */
export interface OpencodeInferenceBrokerDeps {
  validate(input: {
    rawKey: string;
    credentialId: string;
    credentialVersion: number;
    grantId: string;
  }): Promise<
    | { readonly ok: true; readonly keyFingerprintSha256: string }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  reserve(input: {
    attemptId: string;
    operationIdempotencyKey: string;
    estimatedMicroUsd: number;
  }): Promise<
    | { readonly ok: true; readonly reservationId: string }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  execute(input: {
    attemptId: string;
    reservationId: string;
    expectedModel: string;
    capabilityToken: string;
  }): Promise<
    | {
        readonly ok: true;
        readonly attemptId: string;
        readonly responseModel: string;
        readonly upstreamAttempts: number;
      }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  settle(input: {
    reservationId: string;
    attemptId: string;
    actualMicroUsd: number | null;
  }): Promise<
    | { readonly ok: true; readonly status: "SETTLED" | "UNKNOWN_EXPOSURE" }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  readAttempt(input: {
    attemptId: string;
  }): Promise<
    | { readonly ok: true; readonly attemptId: string; readonly status: string }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  providerOp(input: {
    operation: OpencodeAllowedProviderOperation;
    attemptId: string;
    credentialId: string;
    credentialVersion: number;
  }): Promise<
    | { readonly ok: true; readonly status: "confirmed" | "partial" | "unknown" }
    | { readonly ok: false; readonly code: OpencodeBrokerErrorCode }
  >;
  onAuthAcquire?: () => void;
}

export function createOpencodeInferenceBroker(
  deps: OpencodeInferenceBrokerDeps,
) {
  return {
    validateOpencodeCredential(
      input: Parameters<OpencodeInferenceBrokerDeps["validate"]>[0],
    ) {
      return deps.validate(input);
    },

    reserveOpencodeRequest(
      input: Parameters<OpencodeInferenceBrokerDeps["reserve"]>[0],
    ) {
      return deps.reserve(input);
    },

    async executeOpencodeRequest(
      input: Parameters<OpencodeInferenceBrokerDeps["execute"]>[0],
    ) {
      const result = await deps.execute(input);
      if (!result.ok) return result;
      // ARCH-01 / UI-03: attempts > 1 is unconditionally a forbidden retry mismatch.
      if (result.upstreamAttempts !== 1) {
        return {
          ok: false as const,
          code: "forbidden_retry_attempt" as const,
        };
      }
      if (result.responseModel !== input.expectedModel) {
        return {
          ok: false as const,
          code: "model_substitution_denied" as const,
        };
      }
      return result;
    },

    settleOpencodeRequest(
      input: Parameters<OpencodeInferenceBrokerDeps["settle"]>[0],
    ) {
      return deps.settle(input);
    },

    readOpencodeAttempt(
      input: Parameters<OpencodeInferenceBrokerDeps["readAttempt"]>[0],
    ) {
      return deps.readAttempt(input);
    },

    async executeOpencodeProviderOperation(input: {
      operation: string;
      attemptId: string;
      credentialId: string;
      credentialVersion: number;
    }) {
      // ARCH-04: refuse excluded credential-bearing operations BEFORE auth.acquire,
      // decryption, reservation, or provider I/O.
      if (!isAllowedProviderOperation(input.operation)) {
        return {
          ok: false as const,
          code: "credential_lifecycle_required" as const,
        };
      }
      deps.onAuthAcquire?.();
      return deps.providerOp({
        operation: input.operation,
        attemptId: input.attemptId,
        credentialId: input.credentialId,
        credentialVersion: input.credentialVersion,
      });
    },
  };
}
