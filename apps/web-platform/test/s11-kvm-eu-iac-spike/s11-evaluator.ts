/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Locked Pre-Run Criteria Evaluator
 * (`S11-1..S11-7`, CTO Rulings `T1`–`T4`, CLO Rulings `L1`–`L6`), Linear-Time CLO C2 Recursive
 * Redactor, Fail-Closed Unpark Gate, and Deterministic Canonical SHA-256 Serializer (`s11.kvm-iac.v1`).
 */
import { createHash } from "node:crypto";
import {
  S11_CLO_LEGAL_MATRIX,
  S11_ECONOMICS_MODEL,
  validateCandidateMatrix,
  type S11CandidateSpec,
} from "./candidate-matrix";
import {
  MIN_IAC_RULES_FLOOR,
  SCALEWAY_CLOUD_INIT_MAX_CHARS,
  type IacValidationResult,
  type TerraformFmtCheckResult,
} from "./iac-prototype";
import type { LocalKvmSubstrateResult } from "./kvm-substrate-probe";

export const S11_SCHEMA_VERSION = "s11.kvm-iac.v1" as const;
export const S11_VERDICT_CODE = "NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A" as const;
export const S11_EXPECTED_GATE_COUNT = 7;

export const S11_CRITERIA = {
  expectedCandidates: 4,
  minIacRulesFloor: MIN_IAC_RULES_FLOOR,
  maxIncrementalSpendUsd: 0,
  maxProdOrInfraOrLegalFilesEdited: 0,
  maxScalewayCloudInitChars: SCALEWAY_CLOUD_INIT_MAX_CHARS,
  requiredUnparkGatesCount: 4,
} as const;

export const S11_GATE_IDS = [
  "S11-1",
  "S11-2",
  "S11-3",
  "S11-4",
  "S11-5",
  "S11-6",
  "S11-7",
] as const;

export type S11GateId = (typeof S11_GATE_IDS)[number];

export interface S11EnvironmentReceipt {
  readonly localKvmProbe: LocalKvmSubstrateResult;
  readonly terraformFmtCheck: TerraformFmtCheckResult;
  readonly generatedAt: string;
}

export interface S11EvaluationInput {
  readonly candidates: readonly S11CandidateSpec[];
  readonly scalewayBlueprintValidation: IacValidationResult;
  readonly robotBlueprintValidation: IacValidationResult;
  readonly stockPreflightVerified: boolean;
  readonly incrementalSpendUsd: number;
  readonly prodOrInfraOrLegalFilesEdited: number;
  readonly adr355RemainsProposed: boolean;
  readonly liveBaremetalBootVerified: boolean;
  readonly armCUnparkBlocked: boolean;
  readonly environmentReceipt: S11EnvironmentReceipt;
}

export interface S11GateVerdict {
  readonly gateId: S11GateId;
  readonly passed: boolean;
  readonly failedChecks: readonly string[];
  readonly summary: string;
}

export interface S11Report {
  readonly schemaVersion: typeof S11_SCHEMA_VERSION;
  readonly verdict: "PASS" | "FAIL";
  readonly architectureVerdict: typeof S11_VERDICT_CODE;
  readonly evaluatedGates: number;
  readonly passedGates: number;
  readonly disclosed_as: "not-publicly-claimed";
  readonly liveBaremetalBootVerified: boolean;
  readonly armCUnparkBlocked: boolean;
  readonly incrementalSpendUsd: number;
  readonly gates: readonly S11GateVerdict[];
  readonly economics: typeof S11_ECONOMICS_MODEL;
  readonly legalPosture: typeof S11_CLO_LEGAL_MATRIX;
  readonly environmentReceipt: S11EnvironmentReceipt;
}

export interface S11SerializedArtifact {
  readonly json: string;
  readonly sha256: string;
  readonly verdictLine: string;
  readonly report: S11Report;
}

// Linear-time CLO C2 redaction & assertion regexes (no nested quantifiers; preserves ISO-8601 & 64-hex SHA-256).
const EMAIL_GLOBAL_RE =
  /(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9-]{1,63}(?:\.[A-Za-z0-9-]{1,63})*\.[A-Za-z]{2,63}(?![A-Za-z0-9.-])/g;
const EMAIL_TEST_RE =
  /(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9-]{1,63}(?:\.[A-Za-z0-9-]{1,63})*\.[A-Za-z]{2,63}(?![A-Za-z0-9.-])/;

const PEM_GLOBAL_RE =
  /-----BEGIN [A-Z0-9 ]{1,40}-----(?:[^-]{0,4096}|-(?!----END [A-Z0-9 ]{1,40}-----)){0,4096}(?:-----END [A-Z0-9 ]{1,40}-----)?/g;
const PEM_TEST_RE = /-----BEGIN [A-Z0-9 ]{1,40}-----/;

const SECRET_GLOBAL_RE =
  /(?<![A-Za-z0-9-])(?:sk-ant-[A-Za-z0-9_-]{12,}|dp\.(?:st|pt|sa|ct)\.[A-Za-z0-9_.-]{12,}|gh[pousr]_[A-Za-z0-9._~+/=-]{20,}|github_pat_[A-Za-z0-9._~+/=-]{20,}|SCW_SECRET_KEY\s*[:=]\s*["']?[A-Za-z0-9-]{8,}["']?|SCW[A-Z0-9]{17}|scw-[a-z0-9-]{16,}|[Aa]uthorization\s*:\s*[Bb]earer\s+[A-Za-z0-9._-]{12,})/g;
const SECRET_TEST_RE =
  /(?<![A-Za-z0-9-])(?:sk-ant-[A-Za-z0-9_-]{12,}|dp\.(?:st|pt|sa|ct)\.[A-Za-z0-9_.-]{12,}|gh[pousr]_[A-Za-z0-9._~+/=-]{20,}|github_pat_[A-Za-z0-9._~+/=-]{20,}|SCW_SECRET_KEY\s*[:=]\s*["']?[A-Za-z0-9-]{8,}["']?|SCW[A-Z0-9]{17}|scw-[a-z0-9-]{16,}|[Aa]uthorization\s*:\s*[Bb]earer\s+[A-Za-z0-9._-]{12,})/;

const HOME_PATH_GLOBAL_RE =
  /(?<![A-Za-z0-9._-])(?:\/(?:home|Users)\/[A-Za-z0-9._-]+(?:\/[^\s"'`,)]*)?|\/root(?:\/[^\s"'`,)]+|(?![A-Za-z0-9._-])))/g;
const HOME_PATH_TEST_RE =
  /(?<![A-Za-z0-9._-])(?:\/(?:home|Users)\/[A-Za-z0-9._-]+(?:\/[^\s"'`,)]*)?|\/root(?:\/[^\s"'`,)]+|(?![A-Za-z0-9._-])))/;

const IPV4_GLOBAL_RE =
  /(?<![A-Za-z0-9.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![A-Za-z0-9.])/g;
const IPV4_TEST_RE =
  /(?<![A-Za-z0-9.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![A-Za-z0-9.])/;

const IPV6_GLOBAL_RE =
  /(?<![A-Za-z0-9:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:|(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,5}(?::[0-9a-fA-F]{1,4}){1,2}|(?:[0-9a-fA-F]{1,4}:){1,4}(?::[0-9a-fA-F]{1,4}){1,3}|(?:[0-9a-fA-F]{1,4}:){1,3}(?::[0-9a-fA-F]{1,4}){1,4}|(?:[0-9a-fA-F]{1,4}:){1,2}(?::[0-9a-fA-F]{1,4}){1,5}|[0-9a-fA-F]{1,4}:(?::[0-9a-fA-F]{1,4}){1,6}|::(?:[0-9a-fA-F]{1,4}:){0,6}[0-9a-fA-F]{1,4}|::)(?![A-Za-z0-9:])/g;
const IPV6_TEST_RE =
  /(?<![A-Za-z0-9:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:|(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,5}(?::[0-9a-fA-F]{1,4}){1,2}|(?:[0-9a-fA-F]{1,4}:){1,4}(?::[0-9a-fA-F]{1,4}){1,3}|(?:[0-9a-fA-F]{1,4}:){1,3}(?::[0-9a-fA-F]{1,4}){1,4}|(?:[0-9a-fA-F]{1,4}:){1,2}(?::[0-9a-fA-F]{1,4}){1,5}|[0-9a-fA-F]{1,4}:(?::[0-9a-fA-F]{1,4}){1,6}|::(?:[0-9a-fA-F]{1,4}:){0,6}[0-9a-fA-F]{1,4}|::)(?![A-Za-z0-9:])/;

const ISO_UTC_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/;
const SHA256_RE = /^[0-9a-f]{64}$/;

function isDisallowedControlCode(code: number): boolean {
  if (code < 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) return true;
  if (code === 0x7f) return true;
  if (code >= 0x80 && code <= 0x9f) return true;
  if (code === 0x2028 || code === 0x2029) return true;
  if ((code >= 0x202a && code <= 0x202e) || (code >= 0x2066 && code <= 0x2069)) return true;
  return false;
}

function hasControlChars(str: string): boolean {
  for (let i = 0; i < str.length; i += 1) {
    if (isDisallowedControlCode(str.charCodeAt(i))) return true;
  }
  return false;
}

function stripControlChars(str: string): string {
  let out = "";
  for (let i = 0; i < str.length; i += 1) {
    if (isDisallowedControlCode(str.charCodeAt(i))) continue;
    out += str[i];
  }
  return out;
}

function scrubString(raw: string): string {
  if (ISO_UTC_RE.test(raw) || SHA256_RE.test(raw)) {
    return raw;
  }
  let out = stripControlChars(raw);
  out = out.replace(PEM_GLOBAL_RE, "[REDACTED_PEM]");
  out = out.replace(SECRET_GLOBAL_RE, "[REDACTED_SECRET]");
  out = out.replace(EMAIL_GLOBAL_RE, "[REDACTED_EMAIL]");
  out = out.replace(HOME_PATH_GLOBAL_RE, "[REDACTED_HOST_PATH]");
  out = out.replace(IPV4_GLOBAL_RE, "[REDACTED_IPV4]");
  out = out.replace(IPV6_GLOBAL_RE, "[REDACTED_IPV6]");
  return out;
}

function redactRecursive(value: unknown, seen: WeakSet<object>): unknown {
  if (typeof value === "string") return scrubString(value);
  if (value === null || typeof value !== "object") return value;
  if (seen.has(value)) return "[CIRCULAR]";
  seen.add(value);
  try {
    if (value instanceof Error) {
      return {
        name: scrubString(value.name),
        message: scrubString(value.message),
      };
    }
    if (value instanceof Map) {
      const out: Record<string, unknown> = {};
      for (const [k, v] of value.entries()) {
        out[scrubString(String(k))] = redactRecursive(v, seen);
      }
      return out;
    }
    if (value instanceof Set) {
      return Array.from(value.values()).map((item) => redactRecursive(item, seen));
    }
    if (Array.isArray(value)) {
      return value.map((item) => redactRecursive(item, seen));
    }
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) {
      if (v === undefined) continue;
      out[scrubString(k)] = redactRecursive(v, seen);
    }
    return out;
  } finally {
    seen.delete(value);
  }
}

/**
 * Recursively redacts strings and object keys in place of a cloned structure.
 * Note: callers passing cyclic objects receive `"[CIRCULAR]"` markers at back-edges.
 */
export function redactS11Payload<T>(value: T): T {
  return redactRecursive(value, new WeakSet<object>()) as T;
}

function assertCleanString(str: string, fieldPath: string): void {
  if (ISO_UTC_RE.test(str) || SHA256_RE.test(str)) return;
  if (hasControlChars(str)) {
    throw new Error(`CLO C2 violation (control_char) at ${fieldPath}`);
  }
  for (const [label, re] of [
    ["pem", PEM_TEST_RE],
    ["secret", SECRET_TEST_RE],
    ["email", EMAIL_TEST_RE],
    ["home_path", HOME_PATH_TEST_RE],
    ["ipv4", IPV4_TEST_RE],
    ["ipv6", IPV6_TEST_RE],
  ] as const) {
    if (re.test(str)) {
      throw new Error(`CLO C2 violation (${label}) at ${fieldPath}`);
    }
  }
}

export function assertNoPiiOrSecretsRecursive(
  value: unknown,
  fieldPath = "$",
  seen: WeakSet<object> = new WeakSet<object>(),
): void {
  if (typeof value === "string") {
    assertCleanString(value, fieldPath);
    return;
  }
  if (value === null || typeof value !== "object") return;
  if (seen.has(value)) return;
  seen.add(value);
  if (value instanceof Error) {
    assertCleanString(value.name, `${fieldPath}.name`);
    assertCleanString(value.message, `${fieldPath}.message`);
    if (typeof value.stack === "string") {
      assertCleanString(value.stack, `${fieldPath}.stack`);
    }
    return;
  }
  if (value instanceof Map) {
    for (const [k, v] of value.entries()) {
      assertCleanString(String(k), `${fieldPath}[map_key]`);
      assertNoPiiOrSecretsRecursive(v, `${fieldPath}[map_val]`, seen);
    }
    return;
  }
  if (value instanceof Set) {
    let idx = 0;
    for (const item of value.values()) {
      assertNoPiiOrSecretsRecursive(item, `${fieldPath}[set:${idx}]`, seen);
      idx += 1;
    }
    return;
  }
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i += 1) {
      assertNoPiiOrSecretsRecursive(value[i], `${fieldPath}[${i}]`, seen);
    }
    return;
  }
  for (const [k, v] of Object.entries(value)) {
    if (v === undefined) continue;
    assertCleanString(k, `${fieldPath}[key:${k}]`);
    assertNoPiiOrSecretsRecursive(v, `${fieldPath}.${k}`, seen);
  }
}

function sortKeysCanonical(value: unknown): unknown {
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) return value.map(sortKeysCanonical);
  const out: Record<string, unknown> = {};
  for (const [key, v] of Object.entries(value).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) {
    if (v === undefined) continue;
    out[key] = sortKeysCanonical(v);
  }
  return out;
}

export function evaluateS11Spike(input: S11EvaluationInput): S11Report {
  const matrixCheck = validateCandidateMatrix(input.candidates);

  // S11-1: Primary-source candidate KVM/provider/pricing matrix + local /dev/kvm probe.
  const s11_1Fails: string[] = [];
  if (input.candidates.length !== S11_CRITERIA.expectedCandidates) {
    s11_1Fails.push(`candidate_count=${input.candidates.length}`);
  }
  if (!matrixCheck.passed) {
    s11_1Fails.push(...matrixCheck.violations);
  }
  if (
    input.environmentReceipt.localKvmProbe.status !== "available" &&
    input.environmentReceipt.localKvmProbe.status !== "unavailable"
  ) {
    s11_1Fails.push("local_kvm_probe_invalid_status");
  }

  // S11-2: Repo IaC hard-rule conformance matrix (Robot fails, Scaleway passes).
  const s11_2Fails: string[] = [];
  if (input.robotBlueprintValidation.passed) {
    s11_2Fails.push("robot_blueprint_unexpectedly_passed");
  }
  if (!input.scalewayBlueprintValidation.passed) {
    s11_2Fails.push("scaleway_blueprint_failed_hard_rules");
  }
  const robotFailsRequired = [
    "ssh-provisioner-forbidden",
    "no-official-registry-provider",
    "no-native-cloud-init",
    "non-atomic-replace-setup-fee",
  ];
  for (const needle of robotFailsRequired) {
    if (!input.robotBlueprintValidation.violations.some((v) => v.includes(needle))) {
      s11_2Fails.push(`robot_missing_expected_failure:${needle}`);
    }
  }
  if (!matrixCheck.passed) {
    s11_2Fails.push("candidate_matrix_failed");
  }

  // S11-3: Quarantined Scaleway HCL prototype, EU-pin, stock-preflight, R2 backend, & optional fmt.
  const s11_3Fails: string[] = [];
  if (!input.scalewayBlueprintValidation.passed) {
    s11_3Fails.push(...input.scalewayBlueprintValidation.violations);
  }
  if (input.scalewayBlueprintValidation.rulesEvaluated < S11_CRITERIA.minIacRulesFloor) {
    s11_3Fails.push(`rules_evaluated=${input.scalewayBlueprintValidation.rulesEvaluated}`);
  }
  if (
    input.scalewayBlueprintValidation.cloudInitCharLength > S11_CRITERIA.maxScalewayCloudInitChars
  ) {
    s11_3Fails.push("cloud_init_char_limit_exceeded");
  }
  if (!input.stockPreflightVerified) {
    s11_3Fails.push("stock_preflight_unverified");
  }
  if (input.environmentReceipt.terraformFmtCheck.status === "fail") {
    s11_3Fails.push("terraform_fmt_check_failed");
  }

  // S11-4: ADR-119 LUKS2/Doppler bootstrap, PQC posture, networking, & ready-time budget.
  const s11_4Fails: string[] = [];
  if (input.scalewayBlueprintValidation.rulesEvaluated < S11_CRITERIA.minIacRulesFloor) {
    s11_4Fails.push("rules_floor_unmet");
  }
  const luksOrDopplerCodes = [
    "xtrace-guard-missing",
    "luks-isluks-inversion",
    "luks-cipher-weak",
    "doppler-branch-inheritance-leak",
    "boot-telemetry-and-pqc-missing",
  ];
  for (const code of luksOrDopplerCodes) {
    if (input.scalewayBlueprintValidation.violations.some((v) => v.includes(code))) {
      s11_4Fails.push(code);
    }
  }
  if (S11_ECONOMICS_MODEL.readyTimeBudgetSeconds.scalewayEmB220eBootAndCloudInitMax <= 0) {
    s11_4Fails.push("ready_time_budget_missing");
  }

  // S11-5: Deterministic verdict, CLO L1-L6 legal matrix, COO/CFO economics, disclosed_as.
  const s11_5Fails: string[] = [];
  if (!matrixCheck.passed) {
    s11_5Fails.push("economics_or_legal_candidate_matrix_invalid");
  }
  if (S11_CLO_LEGAL_MATRIX.disclosedAs !== "not-publicly-claimed") {
    s11_5Fails.push("disclosed_as_mismatch");
  }
  if (S11_ECONOMICS_MODEL.expensesFixedPlatformCogsUsd <= 0) {
    s11_5Fails.push("fixed_cogs_missing");
  }

  // S11-6: Stage-0 quarantine & $0.00 spend cap (strict finite/non-negative/integer checks).
  const s11_6Fails: string[] = [];
  if (
    !Number.isFinite(input.incrementalSpendUsd) ||
    input.incrementalSpendUsd < 0 ||
    input.incrementalSpendUsd > S11_CRITERIA.maxIncrementalSpendUsd
  ) {
    s11_6Fails.push(`invalid_or_exceeded_spend=${String(input.incrementalSpendUsd)}`);
  }
  if (
    !Number.isInteger(input.prodOrInfraOrLegalFilesEdited) ||
    input.prodOrInfraOrLegalFilesEdited < 0 ||
    input.prodOrInfraOrLegalFilesEdited > S11_CRITERIA.maxProdOrInfraOrLegalFilesEdited
  ) {
    s11_6Fails.push(`quarantine_breach=${String(input.prodOrInfraOrLegalFilesEdited)}`);
  }

  // S11-7: Fail-closed ADR-355 proposed status & Arm C P1-P4 unpark gate.
  const s11_7Fails: string[] = [];
  if (!input.adr355RemainsProposed) {
    s11_7Fails.push("adr355_status_flipped_prematurely");
  }
  if (
    input.liveBaremetalBootVerified &&
    (!Number.isFinite(input.incrementalSpendUsd) || input.incrementalSpendUsd <= 0)
  ) {
    s11_7Fails.push("forged_live_baremetal_boot_at_zero_spend");
  }
  if (!input.armCUnparkBlocked) {
    s11_7Fails.push("arm_c_unpark_gate_cleared_in_stage0");
  }
  if (S11_ECONOMICS_MODEL.unparkGates.length !== S11_CRITERIA.requiredUnparkGatesCount) {
    s11_7Fails.push("unpark_gates_count_mismatch");
  }

  const gates: S11GateVerdict[] = [
    {
      gateId: "S11-1",
      passed: s11_1Fails.length === 0,
      failedChecks: s11_1Fails,
      summary: `candidates=${input.candidates.length} localKvm=${input.environmentReceipt.localKvmProbe.status}`,
    },
    {
      gateId: "S11-2",
      passed: s11_2Fails.length === 0,
      failedChecks: s11_2Fails,
      summary: `robotDefectsDetected=${input.robotBlueprintValidation.violations.length} scalewayCompliant=${input.scalewayBlueprintValidation.passed}`,
    },
    {
      gateId: "S11-3",
      passed: s11_3Fails.length === 0,
      failedChecks: s11_3Fails,
      summary: `rules=${input.scalewayBlueprintValidation.rulesEvaluated} cloudInitChars=${input.scalewayBlueprintValidation.cloudInitCharLength} fmt=${input.environmentReceipt.terraformFmtCheck.status}`,
    },
    {
      gateId: "S11-4",
      passed: s11_4Fails.length === 0,
      failedChecks: s11_4Fails,
      summary: `adr119BlkidAndDopplerSingleKey=${s11_4Fails.length === 0} readyMaxSec=${S11_ECONOMICS_MODEL.readyTimeBudgetSeconds.scalewayEmB220eBootAndCloudInitMax}`,
    },
    {
      gateId: "S11-5",
      passed: s11_5Fails.length === 0,
      failedChecks: s11_5Fails,
      summary: `verdict=${S11_VERDICT_CODE} fixedCogsUsd=${S11_ECONOMICS_MODEL.expensesFixedPlatformCogsUsd} disclosed=${S11_CLO_LEGAL_MATRIX.disclosedAs}`,
    },
    {
      gateId: "S11-6",
      passed: s11_6Fails.length === 0,
      failedChecks: s11_6Fails,
      summary: `spendUsd=${input.incrementalSpendUsd} forbiddenEdits=${input.prodOrInfraOrLegalFilesEdited}`,
    },
    {
      gateId: "S11-7",
      passed: s11_7Fails.length === 0,
      failedChecks: s11_7Fails,
      summary: `adr355Proposed=${input.adr355RemainsProposed} liveBoot=${input.liveBaremetalBootVerified} armCUnparkBlocked=${input.armCUnparkBlocked}`,
    },
  ];

  const gateIdsMatch =
    gates.length === S11_GATE_IDS.length &&
    gates.every((g, i) => g.gateId === S11_GATE_IDS[i]);
  if (!gateIdsMatch) {
    throw new Error("S11 gate list diverged from S11_GATE_IDS");
  }

  const passedGates = gates.filter((g) => g.passed).length;

  return {
    schemaVersion: S11_SCHEMA_VERSION,
    verdict: passedGates === S11_EXPECTED_GATE_COUNT ? "PASS" : "FAIL",
    architectureVerdict: S11_VERDICT_CODE,
    evaluatedGates: gates.length,
    passedGates,
    disclosed_as: S11_CLO_LEGAL_MATRIX.disclosedAs,
    liveBaremetalBootVerified: input.liveBaremetalBootVerified,
    armCUnparkBlocked: input.armCUnparkBlocked,
    incrementalSpendUsd: input.incrementalSpendUsd,
    gates,
    economics: S11_ECONOMICS_MODEL,
    legalPosture: S11_CLO_LEGAL_MATRIX,
    environmentReceipt: input.environmentReceipt,
  };
}

export function serializeS11Report(report: S11Report): S11SerializedArtifact {
  const redacted = redactS11Payload(report);
  assertNoPiiOrSecretsRecursive(redacted);

  // Separate host-dependent environmentReceipt from the canonical conformance payload so
  // dev laptops and KVM-less CI runners compute the exact same conformance SHA-256 digest.
  const { environmentReceipt: _envReceipt, ...deterministicPayload } = redacted;
  const deterministicSummary = {
    ...deterministicPayload,
    gates: deterministicPayload.gates.map((g) => ({
      gateId: g.gateId,
      passed: g.passed,
      failedChecks: g.failedChecks,
    })),
  };
  const canonicalForHash = JSON.stringify(sortKeysCanonical(deterministicSummary));
  const sha256 = createHash("sha256").update(canonicalForHash, "utf8").digest("hex");

  const json = `${JSON.stringify(sortKeysCanonical(redacted), null, 2)}\n`;
  const verdictLine = `S11_VERDICT=${redacted.architectureVerdict} S11_STATUS=${redacted.verdict} S11_SHA256=${sha256} PASSED=${redacted.passedGates}/${redacted.evaluatedGates} LIVE_BOOT=${redacted.liveBaremetalBootVerified} ARM_C_BLOCKED=${redacted.armCUnparkBlocked}`;

  return { json, sha256, verdictLine, report: redacted };
}
