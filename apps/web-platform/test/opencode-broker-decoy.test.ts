import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import * as tokenValidators from "@/server/token-validators";
import {
  OPENCODE_DECOY_PORT_ID,
  OPENCODE_DECOY_VALID_PREFIX,
  createOpencodeBrokerDecoyPort,
  validateOpencodeCredentialDecoy,
  type OpencodeDecoyValidationInput,
} from "@/server/opencode-broker-decoy";

describe("opencode-broker-decoy (Stage-1 PR B W01 synthetic validation port)", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  const validInput = (over: Partial<OpencodeDecoyValidationInput> = {}): OpencodeDecoyValidationInput => ({
    providerId: "openrouter",
    tenantId: "tenant-synthetic-openrouter-01",
    candidateId: "cand-synthetic-001",
    token: `${OPENCODE_DECOY_VALID_PREFIX}synthetic-001`,
    grantScope: "credential_validation",
    ...over,
  });

  it("validates deterministic synthetic decoy credentials with zero network calls and zero direct validateToken calls", async () => {
    const fetchSpy = vi.fn(() => {
      throw new Error("network forbidden in PR B decoy port");
    });
    vi.stubGlobal("fetch", fetchSpy);
    const validateTokenSpy = vi.spyOn(tokenValidators, "validateToken");

    const result = await validateOpencodeCredentialDecoy(validInput());
    expect(result).toEqual({
      ok: true,
      portId: OPENCODE_DECOY_PORT_ID,
      providerId: "openrouter",
      candidateId: "cand-synthetic-001",
      synthetic: true,
      inferenceAuthorized: false,
      attempts: 1,
    });
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(validateTokenSpy).not.toHaveBeenCalled();
  });

  it("rejects non-decoy, malformed, empty, wrong-provider, or wrong-scope inputs fail-closed without fallback", async () => {
    const fetchSpy = vi.fn(() => {
      throw new Error("network forbidden in PR B decoy port");
    });
    vi.stubGlobal("fetch", fetchSpy);
    const validateTokenSpy = vi.spyOn(tokenValidators, "validateToken");

    const cases: [string, Partial<OpencodeDecoyValidationInput>, string][] = [
      ["empty token", { token: "   " }, "decoy_token_invalid"],
      ["non-decoy token", { token: "not-a-decoy-value-001" }, "decoy_token_rejected"],
      ["wrong provider", { providerId: "openai" as "openrouter" }, "decoy_provider_unsupported"],
      ["missing validation grant", { grantScope: "inference" as "credential_validation" }, "decoy_grant_scope_invalid"],
      ["missing candidate id", { candidateId: "" }, "decoy_candidate_invalid"],
      ["missing tenant id", { tenantId: "" }, "decoy_tenant_invalid"],
    ];

    for (const [label, patch, expectedCode] of cases) {
      const res = await validateOpencodeCredentialDecoy(validInput(patch));
      expect(res, label).toMatchObject({
        ok: false,
        portId: OPENCODE_DECOY_PORT_ID,
        synthetic: true,
        code: expectedCode,
        fallbackAttempted: false,
      });
    }
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(validateTokenSpy).not.toHaveBeenCalled();
  });

  it("factory port delegates in default mode and never invokes direct validateToken on rejection or simulated failure", async () => {
    const validateTokenSpy = vi.spyOn(tokenValidators, "validateToken");
    const defaultPort = createOpencodeBrokerDecoyPort();
    expect(await defaultPort.validateCredential(validInput())).toEqual({
      ok: true,
      portId: OPENCODE_DECOY_PORT_ID,
      providerId: "openrouter",
      candidateId: "cand-synthetic-001",
      synthetic: true,
      inferenceAuthorized: false,
      attempts: 1,
    });
    expect(await defaultPort.validateCredential(validInput({ token: "bad-token" }))).toEqual({
      ok: false,
      portId: OPENCODE_DECOY_PORT_ID,
      synthetic: true,
      code: "decoy_token_rejected",
      fallbackAttempted: false,
    });

    const failingPort = createOpencodeBrokerDecoyPort({
      simulateFailureCode: "decoy_broker_unavailable",
    });
    expect(await failingPort.validateCredential(validInput())).toEqual({
      ok: false,
      portId: OPENCODE_DECOY_PORT_ID,
      synthetic: true,
      code: "decoy_broker_unavailable",
      fallbackAttempted: false,
    });
    expect(validateTokenSpy).not.toHaveBeenCalled();
  });

  it("Stage-2 PR C boundary: decoy remains isolated from broker composition root and token-validators, and token-validators.ts stays unchanged for openrouter", () => {
    const serverDir = join(__dirname, "..", "server");
    expect(existsSync(join(serverDir, "opencode-inference-broker.ts"))).toBe(true);
    const decoySrc = readFileSync(join(serverDir, "opencode-broker-decoy.ts"), "utf8");
    const decoyCode = decoySrc.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");
    expect(decoyCode).not.toMatch(/token-validators|validateToken|opencode-inference-broker|\bfetch\s*\(/);
    const validatorsSrc = readFileSync(join(serverDir, "token-validators.ts"), "utf8");
    expect(validatorsSrc).not.toMatch(/\bopenrouter\b/i);
  });
});
