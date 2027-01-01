/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Deterministic Evaluator, CLO C2 Redaction,
 * Candidate Matrix Validation, Fail-Closed Gates S11-1..S11-7, CLI Runner, and Cross-Host
 * SHA-256 Stability Tests.
 */
import { describe, expect, it } from "vitest";
import { S11_CANDIDATE_MATRIX, validateCandidateMatrix } from "./candidate-matrix";
import {
  renderHetznerRobotDiagnosticBlueprint,
  renderScalewayBlueprint,
  validateBaremetalIacBlueprint,
} from "./iac-prototype";
import { runS11Offline } from "./run-s11-offline";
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
      subscriptionPeriod: "hourly",
      action: "replace",
      httpStatus: 200,
      rawBody: JSON.stringify({
        offers: [
          { name: "EM-B220E-NVMe", stock: "low", subscription_period: "hourly" },
          { name: "EM-B220E-NVMe", stock: "available", subscription_period: "monthly" },
        ],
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

describe("S11 Evaluator, Candidate Matrix & Offline Runner", () => {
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

  it("runS11Offline() returns PASS 7/7 with deterministic SHA-256 matching direct evaluation", () => {
    const cliArtifact = runS11Offline();
    const directArtifact = serializeS11Report(evaluateS11Spike(buildBaselineInput()));
    expect(cliArtifact.report.verdict).toBe("PASS");
    expect(cliArtifact.report.passedGates).toBe(S11_EXPECTED_GATE_COUNT);
    expect(cliArtifact.sha256).toBe(directArtifact.sha256);
  });

  it("produces an identical SHA-256 across host environments and a distinct SHA-256 when a hashed gate flips", () => {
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

    const mutated = serializeS11Report(
      evaluateS11Spike(buildBaselineInput({ stockPreflightVerified: false })),
    );
    expect(mutated.sha256).not.toBe(laptop.sha256);
  });

  it("validateCandidateMatrix catches duplicate IDs, missing candidates, wrong verdicts, and economics drift", () => {
    expect(validateCandidateMatrix(S11_CANDIDATE_MATRIX).passed).toBe(true);

    const dup = validateCandidateMatrix([...S11_CANDIDATE_MATRIX, S11_CANDIDATE_MATRIX[0]]);
    expect(dup.passed).toBe(false);
    expect(dup.violations.some((v) => v.includes("candidate_duplicate"))).toBe(true);

    const missing = validateCandidateMatrix(S11_CANDIDATE_MATRIX.slice(0, 3));
    expect(missing.passed).toBe(false);
    expect(missing.violations.some((v) => v.includes("candidate_missing"))).toBe(true);

    const driftedPricing = S11_CANDIDATE_MATRIX.map((c) =>
      c.id === "hetzner-cloud-cpx32" ? { ...c, monthlyNetEur: 999.0 } : c,
    );
    expect(
      validateCandidateMatrix(driftedPricing).violations.some((v) =>
        v.includes("hetzner_cloud_economics_drift"),
      ),
    ).toBe(true);

    const badRobotVerdict = S11_CANDIDATE_MATRIX.map((c) =>
      c.id === "hetzner-robot-ax42"
        ? { ...c, verdict: "CONDITIONAL_GO_PARKED_ARM_C" as const }
        : c,
    );
    expect(
      validateCandidateMatrix(badRobotVerdict).violations.some((v) =>
        v.includes("robot_verdict_must_be_no_go"),
      ),
    ).toBe(true);
  });

  it.each([
    [
      "S11-2 fails if Robot diagnostic blueprint passes",
      {
        robotBlueprintValidation: {
          passed: true,
          rulesEvaluated: 14,
          violations: [],
          cloudInitCharLength: 0,
        },
      },
      "S11-2",
    ],
    [
      "S11-3 fails when stockPreflightVerified=false",
      { stockPreflightVerified: false },
      "S11-3",
    ],
    [
      "S11-4 fails when rulesEvaluated < 12",
      {
        scalewayBlueprintValidation: {
          passed: true,
          rulesEvaluated: 11,
          violations: [],
          cloudInitCharLength: 500,
        },
      },
      "S11-4",
    ],
    [
      "S11-6 fails on NaN incrementalSpendUsd",
      { incrementalSpendUsd: Number.NaN },
      "S11-6",
    ],
    [
      "S11-6 fails on negative incrementalSpendUsd",
      { incrementalSpendUsd: -1 },
      "S11-6",
    ],
    [
      "S11-6 fails on forbidden file edits > 0",
      { prodOrInfraOrLegalFilesEdited: 1 },
      "S11-6",
    ],
    [
      "S11-7 fails if adr355RemainsProposed=false",
      { adr355RemainsProposed: false },
      "S11-7",
    ],
    [
      "S11-7 fails if liveBaremetalBootVerified=true at $0",
      { liveBaremetalBootVerified: true, incrementalSpendUsd: 0 },
      "S11-7",
    ],
    [
      "S11-7 fails if armCUnparkBlocked=false while !liveBaremetalBootVerified",
      { liveBaremetalBootVerified: false, armCUnparkBlocked: false },
      "S11-7",
    ],
  ] as ReadonlyArray<readonly [string, Partial<S11EvaluationInput>, string]>)(
    "fail-closed gate: %s",
    (_name, overrides, expectedGateId) => {
      const report = evaluateS11Spike(buildBaselineInput(overrides));
      expect(report.verdict).toBe("FAIL");
      expect(report.gates.find((g) => g.gateId === expectedGateId)?.passed).toBe(false);
    },
  );
});

describe("S11 CLO C2 Redaction & Assertion Positive Controls", () => {
  it.each([
    ["email", "founder@example.com", "email", "[REDACTED_EMAIL]"],
    ["ipv4", "10.0.1.25", "ipv4", "[REDACTED_IPV4]"],
    ["ipv6 compressed", "2001:db8::1", "ipv6", "[REDACTED_IPV6]"],
    ["ipv6 link-local", "fe80::1:2:3:4", "ipv6", "[REDACTED_IPV6]"],
    ["ipv6 unspecified", "addr=:: end", "ipv6", "[REDACTED_IPV6]"],
    ["home path with subpath", "/home/alice/.ssh/id_ed25519", "home_path", "[REDACTED_HOST_PATH]"],
    ["bare home path", "dir=/home/alice", "home_path", "[REDACTED_HOST_PATH]"],
    ["root path", "key=/root/.ssh/id_ed25519", "home_path", "[REDACTED_HOST_PATH]"],
    [
      "SCW_SECRET_KEY",
      "SCW_SECRET_KEY=11111111-2222-3333-4444-555555555555",
      "secret",
      "[REDACTED_SECRET]",
    ],
    ["Scaleway access key", "SCW0123456789ABCDEFG", "secret", "[REDACTED_SECRET]"],
    ["Doppler personal token", "dp.pt.abcdefghijklm12345", "secret", "[REDACTED_SECRET]"],
    ["GitHub fine-grained PAT", "github_pat_0123456789abcdefghijkl", "secret", "[REDACTED_SECRET]"],
    ["Bearer header", "Authorization: Bearer abcdef1234567890", "secret", "[REDACTED_SECRET]"],
    ["PEM block", "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----", "pem", "[REDACTED_PEM]"],
    ["truncated PEM header", "-----BEGIN RSA PRIVATE KEY-----\nabc", "pem", "[REDACTED_PEM]"],
    ["ASCII BEL control char", "bad\u0007bell", "control_char", "badbell"],
    ["Unicode bidi override", "safe\u202eevil", "control_char", "safeevil"],
  ])("detects and redacts %s", (_name, dirty, expectedLabel, expectedMarker) => {
    expect(() => assertNoPiiOrSecretsRecursive({ field: dirty })).toThrow(
      `CLO C2 violation (${expectedLabel})`,
    );
    const cleaned = redactS11Payload({ field: dirty });
    expect(() => assertNoPiiOrSecretsRecursive(cleaned)).not.toThrow();
    expect(cleaned.field).toContain(expectedMarker);
  });

  it("detects and redacts secrets/PII inside object keys, preserves ISO-8601 & SHA-256, survives cycles, and runs linear-time against ReDoS", () => {
    const validSha = "a".repeat(64);
    const dirtyObj: Record<string, unknown> = {
      "founder@example.com": "value",
      timestamp: "2026-12-31T21:00:00.000Z",
      digest: validSha,
    };
    expect(() => assertNoPiiOrSecretsRecursive(dirtyObj)).toThrow(/CLO C2 violation \(email\)/);
    const cleanObj = redactS11Payload(dirtyObj);
    expect(() => assertNoPiiOrSecretsRecursive(cleanObj)).not.toThrow();
    expect(Object.keys(cleanObj)).toContain("[REDACTED_EMAIL]");
    expect(cleanObj.timestamp).toBe("2026-12-31T21:00:00.000Z");
    expect(cleanObj.digest).toBe(validSha);

    const cyclic: Record<string, unknown> = { label: "ok" };
    cyclic.self = cyclic;
    expect(() => assertNoPiiOrSecretsRecursive(cyclic)).not.toThrow();
    expect(redactS11Payload(cyclic).self).toBe("[CIRCULAR]");

    const redosInput = `${".a".repeat(20_000)}@invalid`;
    const started = performance.now();
    const out = redactS11Payload(redosInput);
    const elapsedMs = performance.now() - started;
    expect(out).toBe(redosInput);
    expect(elapsedMs).toBeLessThan(100);

    const leakyReport = evaluateS11Spike(
      buildBaselineInput({
        environmentReceipt: {
          localKvmProbe: {
            status: "unavailable",
            devKvmPresent: false,
            devKvmIsCharDevice: false,
            devKvmAccessible: false,
            devKvmErrorCode: "ENOENT",
            cpuVirtFlag: null,
            kernelRelease: "6.8.0-ci",
            hostArch: "x64",
            localSubstrateVerified: false,
            liveBaremetalBootVerified: false,
          },
          terraformFmtCheck: {
            status: "fail",
            exitCode: 1,
            stderr: "error in /home/alice/main.tf from 10.0.1.25",
          },
          generatedAt: "2026-12-31T21:00:00.000Z",
        },
      }),
    );
    const serialized = serializeS11Report(leakyReport);
    expect(serialized.json).not.toContain("/home/alice");
    expect(serialized.json).not.toContain("10.0.1.25");
    expect(serialized.json).toContain("[REDACTED_HOST_PATH]");
    expect(serialized.json).toContain("[REDACTED_IPV4]");
  });
});
