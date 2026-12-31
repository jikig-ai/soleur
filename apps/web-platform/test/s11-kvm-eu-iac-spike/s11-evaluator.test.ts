/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Deterministic Evaluator, CLO C2 Redaction,
 * Fail-Closed S11-7 Unpark Gate, and Cross-Host SHA-256 Stability Tests.
 */
import { describe, expect, it } from "vitest";
import { S11_CANDIDATE_MATRIX } from "./candidate-matrix";
import {
  renderHetznerRobotDiagnosticBlueprint,
  renderScalewayBlueprint,
  validateBaremetalIacBlueprint,
} from "./iac-prototype";
import {
  assertNoPiiOrSecretsRecursive,
  evaluateS11Spike,
  redactS11Payload,
  S11_EXPECTED_GATE_COUNT,
  S11_SCHEMA_VERSION,
  S11_VERDICT_CODE,
  serializeS11Report,
  type S11EvaluationInput,
} from "./s11-evaluator";
import { evaluateScalewayStockResponse } from "./stock-preflight";

function buildBaselineInput(
  overrides: Partial<S11EvaluationInput> = {},
): S11EvaluationInput {
  const scalewayValidation = validateBaremetalIacBlueprint(renderScalewayBlueprint());
  const robotValidation = validateBaremetalIacBlueprint(renderHetznerRobotDiagnosticBlueprint());
  const stockChecksPassed =
    evaluateScalewayStockResponse({
      baseUrl: "https://api.scaleway.com",
      zone: "fr-par-1",
      offer: "EM-B220E-NVMe",
      action: "replace",
      httpStatus: 200,
      rawBody: JSON.stringify({
        offers: [{ name: "EM-B220E-NVMe", stock: "low", subscription_period: "hourly" }],
      }),
    }).status === "LOW_STOCK_BLOCK_REPLACE";

  return {
    candidates: S11_CANDIDATE_MATRIX,
    scalewayBlueprintValidation: scalewayValidation,
    robotBlueprintValidation: robotValidation,
    stockPreflightVerified: stockChecksPassed,
    incrementalSpendUsd: 0,
    prodOrInfraOrLegalFilesEdited: 0,
    adr355RemainsProposed: true,
    liveBaremetalBootVerified: false,
    armCUnparkBlocked: true,
    environmentReceipt: {
      localKvmProbe: {
        status: "available",
        devKvmPresent: true,
        devKvmIsCharDevice: true,
        devKvmAccessible: true,
        devKvmErrorCode: null,
        cpuVirtFlag: "vmx",
        kernelRelease: "7.3.11-test",
        hostArch: "x64",
        localSubstrateVerified: true,
        liveBaremetalBootVerified: false,
      },
      terraformFmtCheck: { status: "pass", exitCode: 0, stderr: "" },
      generatedAt: "2026-12-31T21:00:00.000Z",
    },
    ...overrides,
  };
}

describe("S11 Evaluator & CLO C2 Redaction", () => {
  it("evaluates all 7 locked S11-1..S11-7 gates cleanly to NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A", () => {
    const report = evaluateS11Spike(buildBaselineInput());
    expect(report.schemaVersion).toBe(S11_SCHEMA_VERSION);
    expect(report.verdict).toBe("PASS");
    expect(report.architectureVerdict).toBe(S11_VERDICT_CODE);
    expect(report.evaluatedGates).toBe(S11_EXPECTED_GATE_COUNT);
    expect(report.passedGates).toBe(S11_EXPECTED_GATE_COUNT);
    expect(report.disclosed_as).toBe("not-publicly-claimed");
    expect(report.liveBaremetalBootVerified).toBe(false);
    expect(report.armCUnparkBlocked).toBe(true);

    const artifact = serializeS11Report(report);
    expect(artifact.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(artifact.verdictLine).toContain(`S11_VERDICT=${S11_VERDICT_CODE}`);
    expect(artifact.verdictLine).toContain(`S11_SHA256=${artifact.sha256}`);
    expect(artifact.verdictLine).toContain("PASSED=7/7");
  });

  it("produces an identical SHA-256 across different host environments (environmentReceipt excluded from hash)", () => {
    const laptop = serializeS11Report(evaluateS11Spike(buildBaselineInput()));
    const ciRunner = serializeS11Report(
      evaluateS11Spike(
        buildBaselineInput({
          environmentReceipt: {
            localKvmProbe: {
              status: "unavailable",
              devKvmPresent: false,
              devKvmIsCharDevice: false,
              devKvmAccessible: false,
              devKvmErrorCode: "ENOENT",
              cpuVirtFlag: null,
              kernelRelease: "6.8.0-1015-azure",
              hostArch: "x64",
              localSubstrateVerified: false,
              liveBaremetalBootVerified: false,
            },
            terraformFmtCheck: { status: "skipped_no_terraform_binary", exitCode: null, stderr: "" },
            generatedAt: "2027-01-01T00:00:00.000Z",
          },
        }),
      ),
    );
    expect(laptop.sha256).toBe(ciRunner.sha256);
    expect(ciRunner.report.passedGates).toBe(S11_EXPECTED_GATE_COUNT);
  });

  it("fails closed on S11-7 if input forges liveBaremetalBootVerified=true at $0 or clears armCUnparkBlocked", () => {
    const forgedBoot = evaluateS11Spike(
      buildBaselineInput({ liveBaremetalBootVerified: true, incrementalSpendUsd: 0 }),
    );
    expect(forgedBoot.verdict).toBe("FAIL");
    expect(forgedBoot.gates.find((g) => g.gateId === "S11-7")?.passed).toBe(false);

    const unlockedArmC = evaluateS11Spike(
      buildBaselineInput({ liveBaremetalBootVerified: false, armCUnparkBlocked: false }),
    );
    expect(unlockedArmC.verdict).toBe("FAIL");
    expect(unlockedArmC.gates.find((g) => g.gateId === "S11-7")?.passed).toBe(false);
  });

  it("CLO C2 redaction scrubs planted secrets/PII/paths/IPs while preserving ISO-8601 & 64-hex SHA-256", () => {
    const validSha = "a".repeat(64);
    const dirty = {
      nested: [
        {
          email: "founder@example.com",
          ip4: "10.0.1.25",
          ip6: "2001:db8::1",
          homePath: "/home/alice/.ssh/id_ed25519",
          scw: "SCW_SECRET_KEY=11111111-2222-3333-4444-555555555555",
          pem: "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----",
          timestamp: "2026-12-31T21:00:00.000Z",
          digest: validSha,
        },
      ],
    };

    // Positive control: unredacted payload MUST throw in assertNoPiiOrSecretsRecursive.
    expect(() => assertNoPiiOrSecretsRecursive(dirty)).toThrow();

    // Redacted payload MUST pass assertNoPiiOrSecretsRecursive and keep timestamp + SHA-256.
    const clean = redactS11Payload(dirty);
    expect(() => assertNoPiiOrSecretsRecursive(clean)).not.toThrow();
    expect(clean.nested[0].email).not.toContain("founder@example.com");
    expect(clean.nested[0].ip4).not.toContain("10.0.1.25");
    expect(clean.nested[0].ip6).not.toContain("2001:db8::1");
    expect(clean.nested[0].homePath).not.toContain("/home/alice");
    expect(clean.nested[0].scw).not.toContain("11111111-2222");
    expect(clean.nested[0].pem).not.toContain("BEGIN PRIVATE KEY");
    expect(clean.nested[0].timestamp).toBe("2026-12-31T21:00:00.000Z");
    expect(clean.nested[0].digest).toBe(validSha);
  });
});
