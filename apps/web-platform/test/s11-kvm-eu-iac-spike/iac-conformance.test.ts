/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Guard 2: Bare-Metal IaC Conformance,
 * Stock Preflight, and Local `/dev/kvm` Substrate Probe Test Suite.
 *
 * Covers TS-2 and TS-3: Scaleway EM-B220E-NVMe canonical blueprint PASS, Hetzner Robot AX42
 * NO-GO on all 4 structural rule defects, isolated single-defect RED mutations for all 14
 * IaC rules + temp-dir traversal/cleanup + deterministic `terraform fmt` DI controls,
 * non-canonical `nl-ams-1` PASS, exhaustive 4-class Scaleway stock preflight with dual-period
 * hourly/monthly filtering, and deterministic DI local `/dev/kvm` probe cases.
 */
import fs from "node:fs";
import { describe, expect, it } from "vitest";
import {
  IAC_RULE_CHECKS,
  materializeBlueprintInTempDir,
  MIN_IAC_RULES_FLOOR,
  renderHetznerRobotDiagnosticBlueprint,
  renderScalewayBlueprint,
  runTerraformFmtCheck,
  SCALEWAY_CLOUD_INIT_MAX_CHARS,
  validateBaremetalIacBlueprint,
  withSynthesizedBlueprintDir,
  type SpawnFmtFn,
} from "./iac-prototype";
import { probeLocalKvmSubstrate, type KvmProbeFsDeps } from "./kvm-substrate-probe";
import {
  evaluateScalewayStockResponse,
  type ScalewayStockProbeInput,
} from "./stock-preflight";

const LEGACY_R2_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const R2_HOST_SUFFIX = ["r2", "cloudflarestorage", "com"].join(".");

function mustReplace(src: string, needle: string, replacement: string): string {
  const next = src.replace(needle, replacement);
  expect(next).not.toBe(src);
  return next;
}

describe("S11 Guard 2: Bare-Metal IaC Prototype & Conformance Validator", () => {
  it("Scaleway Elastic Metal EM-B220E-NVMe canonical blueprint passes all 14 rules and optional terraform fmt -check", () => {
    const files = renderScalewayBlueprint();
    const res = validateBaremetalIacBlueprint(files);
    expect(res.rulesEvaluated).toBeGreaterThanOrEqual(MIN_IAC_RULES_FLOOR);
    expect(res.violations).toEqual([]);
    expect(res.passed).toBe(true);
    expect(res.cloudInitCharLength).toBeGreaterThan(200);
    expect(res.cloudInitCharLength).toBeLessThanOrEqual(SCALEWAY_CLOUD_INIT_MAX_CHARS);

    let capturedDir = "";
    const fmtRes = withSynthesizedBlueprintDir(files, (dir) => {
      capturedDir = dir;
      expect(fs.existsSync(dir)).toBe(true);
      return runTerraformFmtCheck(dir);
    });
    expect(fs.existsSync(capturedDir)).toBe(false);
    expect(["pass", "skipped_no_terraform_binary"]).toContain(fmtRes.status);
  });

  it("Hetzner Robot AX42 diagnostic blueprint fails on all 4 structural IaC defects", () => {
    const robot = renderHetznerRobotDiagnosticBlueprint();
    expect(Object.keys(robot)).toContain("post-install-nocloud.sh");
    const res = validateBaremetalIacBlueprint(robot);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("ssh-provisioner-forbidden"))).toBe(true);
    expect(res.violations.some((v) => v.includes("no-official-registry-provider"))).toBe(true);
    expect(res.violations.some((v) => v.includes("no-native-cloud-init"))).toBe(true);
    expect(res.violations.some((v) => v.includes("non-atomic-replace-setup-fee"))).toBe(true);
  });

  it("Mutation 1 (RED): replacing blkid three-arm guard with isLuks inversion fails luks-isluks-inversion", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": mustReplace(
        base["cloud-init.yml.tftpl"],
        'DISK_TYPE="$(blkid -o value -s TYPE "$DEV" 2>/dev/null || true)"',
        'if ! cryptsetup isLuks "$DEV"; then cryptsetup luksFormat "$DEV"; fi',
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("luks-isluks-inversion"))).toBe(true);
  });

  it("Mutation 2 (RED): empty blueprint map and truncated checks array breach floor", () => {
    const emptyRes = validateBaremetalIacBlueprint({});
    expect(emptyRes.passed).toBe(false);
    expect(emptyRes.violations.some((v) => v.includes("blueprint-empty"))).toBe(true);

    const truncatedRes = validateBaremetalIacBlueprint(
      renderScalewayBlueprint(),
      IAC_RULE_CHECKS.slice(0, 3),
    );
    expect(truncatedRes.passed).toBe(false);
    expect(truncatedRes.violations.some((v) => v.includes("rule-floor-breach"))).toBe(true);
  });

  it("Mutation 3 (RED): non-EU zone in validation or hardcoded zone on server fails eu-pin-violation; second unpinned server fails replace_triggered_by", () => {
    const base = renderScalewayBlueprint();
    const badZone = {
      ...base,
      "variables.tf": mustReplace(
        base["variables.tf"],
        '["fr-par-1", "fr-par-2", "nl-ams-1", "nl-ams-2", "pl-waw-2"]',
        '["fr-par-1", "us-east-1"]',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(badZone).violations.some((v) => v.includes("eu-pin-violation")),
    ).toBe(true);

    const hardcodedNonEu = {
      ...base,
      "baremetal.tf": mustReplace(
        base["baremetal.tf"],
        '  zone                        = var.scw_zone',
        '  zone                        = "us-east-1"',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(hardcodedNonEu).violations.some((v) =>
        v.includes("eu-pin-violation"),
      ),
    ).toBe(true);

    const secondServer = {
      ...base,
      "baremetal.tf": `${base["baremetal.tf"]}\nresource "scaleway_baremetal_server" "second_unpinned" {\n  name = "second"\n  zone = var.scw_zone\n  offer = data.scaleway_baremetal_offer.kvm.offer_id\n  os = data.scaleway_baremetal_os.ubuntu.os_id\n  reinstall_on_config_changes = true\n}\n`,
    };
    expect(
      validateBaremetalIacBlueprint(secondServer).violations.some((v) =>
        v.includes("immutable-redeploy-missing-replace-trigger"),
      ),
    ).toBe(true);
  });

  it("Mutation 4 (RED): dropping replace_triggered_by while keeping reinstall_on_config_changes fails", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "baremetal.tf": mustReplace(
        base["baremetal.tf"],
        "replace_triggered_by = [terraform_data.cloud_init_hash]",
        "# dropped replace trigger",
      ),
    };
    expect(
      validateBaremetalIacBlueprint(mutated).violations.some((v) =>
        v.includes("immutable-redeploy-missing-replace-trigger"),
      ),
    ).toBe(true);
  });

  it("Mutation 5 (RED): dropping stock != empty precondition fails stock-precondition-missing", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "baremetal.tf": mustReplace(
        base["baremetal.tf"],
        'condition     = data.scaleway_baremetal_offer.kvm.stock != "empty"',
        "condition     = true",
      ),
    };
    expect(
      validateBaremetalIacBlueprint(mutated).violations.some((v) =>
        v.includes("stock-precondition-missing"),
      ),
    ).toBe(true);
  });

  it("Mutation 6 (RED): replacing doppler secrets get --plain with doppler run fails doppler-branch-inheritance-leak", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": mustReplace(
        base["cloud-init.yml.tftpl"],
        'doppler secrets get KVM_LUKS_KEY --plain --project "$DOPPLER_PROJECT" --config "$DOPPLER_CONFIG"',
        'doppler run --project "$DOPPLER_PROJECT" --config "$DOPPLER_CONFIG" -- printenv KVM_LUKS_KEY',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(mutated).violations.some((v) =>
        v.includes("doppler-branch-inheritance-leak"),
      ),
    ).toBe(true);
  });

  it("Mutation 7 (RED): legacy R2 account ID or block comment inside backend s3 fails r2-backend-noncompliant", () => {
    const base = renderScalewayBlueprint();
    const legacyMut = {
      ...base,
      "main.tf": mustReplace(
        base["main.tf"],
        `66d4f93f7397f196544e9fe84c3557c2.${R2_HOST_SUFFIX}`,
        `${LEGACY_R2_ID}.${R2_HOST_SUFFIX}`,
      ),
    };
    expect(
      validateBaremetalIacBlueprint(legacyMut).violations.some((v) =>
        v.includes("r2-backend-noncompliant"),
      ),
    ).toBe(true);

    const commentMut = {
      ...base,
      "main.tf": mustReplace(
        base["main.tf"],
        'bucket = "soleur-terraform-state"',
        '/* smuggled */ bucket = "soleur-terraform-state"',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(commentMut).violations.some((v) =>
        v.includes("r2-backend-noncompliant"),
      ),
    ).toBe(true);
  });

  it("Mutation 8 (RED): injecting provisioner remote-exec fails ssh-provisioner-forbidden", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "baremetal.tf": `${base["baremetal.tf"]}\nprovisioner "remote-exec" { inline = ["true"] }\n`,
    };
    expect(
      validateBaremetalIacBlueprint(mutated).violations.some((v) =>
        v.includes("ssh-provisioner-forbidden"),
      ),
    ).toBe(true);
  });

  it("Mutation 9 (RED): removing xtrace exit 78 guard or hiding it behind an inline # comment fails xtrace-guard-missing", () => {
    const base = renderScalewayBlueprint();
    const smuggled = {
      ...base,
      "cloud-init.yml.tftpl": mustReplace(
        base["cloud-init.yml.tftpl"],
        'case "$-" in *x*) exit 78 ;; esac',
        'echo ok # case "$-" in *x*) exit 78 ;; esac',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(smuggled).violations.some((v) =>
        v.includes("xtrace-guard-missing"),
      ),
    ).toBe(true);
  });

  it("Mutation 10 (RED): weakening LUKS key-size to 256 fails luks-cipher-weak", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": mustReplace(
        base["cloud-init.yml.tftpl"],
        "--key-size 512",
        "--key-size 256",
      ),
    };
    expect(
      validateBaremetalIacBlueprint(mutated).violations.some((v) => v.includes("luks-cipher-weak")),
    ).toBe(true);
  });

  it("Mutation 11 (RED): isolated single-defect mutations for provider-mint-secrets, boot-telemetry/PQC, official-provider, cloud-init cap, and monthly subscription_period", () => {
    const base = renderScalewayBlueprint();

    const badSecrets = {
      ...base,
      "luks.tf": mustReplace(
        base["luks.tf"],
        'access  = "read"',
        'access  = "read"\n  lifecycle { create_before_destroy = true }',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(badSecrets).violations.some((v) =>
        v.includes("provider-mint-secrets-violation"),
      ),
    ).toBe(true);

    const badTelemetry = {
      ...base,
      "cloud-init.yml.tftpl": base["cloud-init.yml.tftpl"].replaceAll(
        "mlkem768x25519-sha256",
        "curve25519-sha256-only",
      ),
    };
    expect(badTelemetry["cloud-init.yml.tftpl"]).not.toBe(base["cloud-init.yml.tftpl"]);
    expect(
      validateBaremetalIacBlueprint(badTelemetry).violations.some((v) =>
        v.includes("boot-telemetry-and-pqc-missing"),
      ),
    ).toBe(true);

    const badProvider = {
      ...base,
      "main.tf": mustReplace(
        base["main.tf"],
        'source  = "scaleway/scaleway"',
        'source  = "local/gen0sec/hetzner-robot"',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(badProvider).violations.some((v) =>
        v.includes("no-official-registry-provider"),
      ),
    ).toBe(true);

    const oversizedCloudInit = {
      ...base,
      "cloud-init.yml.tftpl": `${base["cloud-init.yml.tftpl"]}\n#${"x".repeat(SCALEWAY_CLOUD_INIT_MAX_CHARS)}`,
    };
    expect(
      validateBaremetalIacBlueprint(oversizedCloudInit).violations.some((v) =>
        v.includes("no-native-cloud-init"),
      ),
    ).toBe(true);

    const monthlySub = {
      ...base,
      "variables.tf": mustReplace(
        base["variables.tf"],
        'condition     = var.subscription_period == "hourly"',
        'condition     = var.subscription_period == "monthly"',
      ),
    };
    expect(
      validateBaremetalIacBlueprint(monthlySub).violations.some((v) =>
        v.includes("non-atomic-replace-setup-fee"),
      ),
    ).toBe(true);

    const unclosedHcl = {
      ...base,
      "baremetal.tf": `${base["baremetal.tf"]}\nresource "scaleway_baremetal_server" "broken" {\n  name = "oops"\n`,
    };
    expect(
      validateBaremetalIacBlueprint(unclosedHcl).violations.some((v) =>
        v.includes("hcl_unclosed_block"),
      ),
    ).toBe(true);
  });

  it("Mutation 12 (PASS): non-canonical compliant Scaleway blueprint targeting nl-ams-1 passes all rules", () => {
    const alt = renderScalewayBlueprint({ zone: "nl-ams-1", mapperName: "kvm-scratch-eu" });
    const res = validateBaremetalIacBlueprint(alt);
    expect(res.passed).toBe(true);
    expect(res.violations).toEqual([]);
  });

  it("rejects path-traversal blueprint entries, cleans temp dirs on throw, and handles deterministic terraform fmt DI states", () => {
    const badPath = ["..", "escape.tf"].join("/");
    expect(() => materializeBlueprintInTempDir({ [badPath]: "bad" })).toThrow(/traversal/i);
    expect(() => materializeBlueprintInTempDir({ "/etc/passwd": "bad" })).toThrow(/unsafe/i);

    let thrownDir = "";
    expect(() =>
      withSynthesizedBlueprintDir(renderScalewayBlueprint(), (dir) => {
        thrownDir = dir;
        throw new Error("boom");
      }),
    ).toThrow("boom");
    expect(fs.existsSync(thrownDir)).toBe(false);

    withSynthesizedBlueprintDir(renderScalewayBlueprint(), (dir) => {
      const enoentSpawn: SpawnFmtFn = () => {
        const err = new Error("missing") as NodeJS.ErrnoException;
        err.code = "ENOENT";
        return { pid: 0, output: [null, "", ""], status: null, signal: null, stdout: "", stderr: "", error: err };
      };
      expect(runTerraformFmtCheck(dir, enoentSpawn)).toEqual({
        status: "skipped_no_terraform_binary",
        exitCode: null,
        stderr: "",
      });

      const failSpawn: SpawnFmtFn = () => ({
        pid: 0,
        output: [null, "main.tf\n", "needs formatting"],
        status: 3,
        signal: null,
        stdout: "main.tf\n",
        stderr: "needs formatting",
      });
      expect(runTerraformFmtCheck(dir, failSpawn)).toMatchObject({
        status: "fail",
        exitCode: 3,
      });

      const sigSpawn: SpawnFmtFn = () => ({
        pid: 0,
        output: [null, "", ""],
        status: null,
        signal: "SIGKILL",
        stdout: "",
        stderr: "",
      });
      expect(runTerraformFmtCheck(dir, sigSpawn)).toMatchObject({
        status: "fail",
        exitCode: 1,
        stderr: "signal=SIGKILL",
      });
    });
  });
});

describe("S11 Stock Preflight & Local /dev/kvm Probe", () => {
  const PINNED_API = "https://api.scaleway.com";
  const OFFER = "EM-B220E-NVMe";
  const dualAvailable = JSON.stringify({
    offers: [
      { name: OFFER, stock: "available", subscription_period: "hourly" },
      { name: OFFER, stock: "available", subscription_period: "monthly" },
    ],
  });
  const dualLowHourly = JSON.stringify({
    offers: [
      { name: OFFER, stock: "low", subscription_period: "hourly" },
      { name: OFFER, stock: "available", subscription_period: "monthly" },
    ],
  });
  const monthlyOnly = JSON.stringify({
    offers: [{ name: OFFER, stock: "available", subscription_period: "monthly" }],
  });
  const emptyBody = JSON.stringify({
    offers: [{ name: OFFER, stock: "empty", subscription_period: "hourly" }],
  });
  const dupHourly = JSON.stringify({
    offers: [
      { name: OFFER, stock: "available", subscription_period: "hourly" },
      { name: OFFER, stock: "low", subscription_period: "hourly" },
    ],
  });

  const baseProbe = (overrides: Partial<ScalewayStockProbeInput>): ScalewayStockProbeInput => ({
    baseUrl: PINNED_API,
    zone: "fr-par-1",
    offer: OFFER,
    subscriptionPeriod: "hourly",
    action: "create",
    httpStatus: 200,
    rawBody: dualAvailable,
    ...overrides,
  });

  it.each([
    [
      "dual-period create available -> ORDERABLE",
      baseProbe({}),
      { status: "ORDERABLE", errorClass: null, code: "orderable_available", observedStock: "available" },
    ],
    [
      "dual-period replace available -> ORDERABLE",
      baseProbe({ action: "replace" }),
      { status: "ORDERABLE", errorClass: null, code: "orderable_available", observedStock: "available" },
    ],
    [
      "dual-period create low hourly -> ORDERABLE",
      baseProbe({ rawBody: dualLowHourly }),
      {
        status: "ORDERABLE",
        errorClass: null,
        code: "orderable_low_stock_create_only",
        observedStock: "low",
      },
    ],
    [
      "dual-period replace low hourly (even while monthly available) -> LOW_STOCK_BLOCK_REPLACE",
      baseProbe({ action: "replace", rawBody: dualLowHourly }),
      {
        status: "LOW_STOCK_BLOCK_REPLACE",
        errorClass: "stock",
        code: "low_stock_blocks_destroy_before_create_replace",
        observedStock: "low",
      },
    ],
    [
      "monthly-only payload fails hourly lookup -> config",
      baseProbe({ rawBody: monthlyOnly }),
      { status: "BLOCKED", errorClass: "config", code: "offer_not_found_in_zone", observedStock: null },
    ],
    [
      "empty stock -> stock",
      baseProbe({ rawBody: emptyBody }),
      { status: "BLOCKED", errorClass: "stock", code: "offer_stock_empty", observedStock: "empty" },
    ],
    [
      "duplicate hourly offers -> malformed",
      baseProbe({ rawBody: dupHourly }),
      { status: "BLOCKED", errorClass: "malformed", code: "duplicate_offer_match", observedStock: null },
    ],
    [
      "non-EU zone -> config",
      baseProbe({ zone: "us-east-1" }),
      { status: "BLOCKED", errorClass: "config", code: "non_eu_zone_rejected", observedStock: null },
    ],
    [
      "invalid offer syntax -> config",
      baseProbe({ offer: "../bad" }),
      { status: "BLOCKED", errorClass: "config", code: "invalid_offer_name", observedStock: null },
    ],
    [
      "unpinned host -> malformed",
      baseProbe({ baseUrl: "https://evil.example.com" }),
      { status: "BLOCKED", errorClass: "malformed", code: "unpinned_api_origin", observedStock: null },
    ],
    [
      "origin with path -> malformed",
      baseProbe({ baseUrl: "https://api.scaleway.com/v1" }),
      { status: "BLOCKED", errorClass: "malformed", code: "unpinned_api_origin", observedStock: null },
    ],
    [
      "origin with query -> malformed",
      baseProbe({ baseUrl: "https://api.scaleway.com?x=1" }),
      { status: "BLOCKED", errorClass: "malformed", code: "unpinned_api_origin", observedStock: null },
    ],
    [
      "origin with userinfo -> malformed",
      baseProbe({ baseUrl: "https://user@api.scaleway.com" }),
      { status: "BLOCKED", errorClass: "malformed", code: "unpinned_api_origin", observedStock: null },
    ],
    [
      "null rawBody -> malformed",
      baseProbe({ rawBody: null }),
      { status: "BLOCKED", errorClass: "malformed", code: "empty_response_body", observedStock: null },
    ],
    [
      "invalid JSON -> malformed",
      baseProbe({ rawBody: "{not-json" }),
      { status: "BLOCKED", errorClass: "malformed", code: "invalid_json_body", observedStock: null },
    ],
    [
      "schema mismatch -> malformed",
      baseProbe({ rawBody: JSON.stringify({ offers: [{ name: OFFER, stock: "bogus" }] }) }),
      { status: "BLOCKED", errorClass: "malformed", code: "schema_mismatch", observedStock: null },
    ],
    [
      "HTTP 503 -> unreachable",
      baseProbe({ httpStatus: 503, rawBody: null, transportErrorCode: "http_503" }),
      { status: "BLOCKED", errorClass: "unreachable", code: "http_503", observedStock: null },
    ],
    [
      "NaN httpStatus -> unreachable",
      baseProbe({ httpStatus: Number.NaN, rawBody: null }),
      { status: "BLOCKED", errorClass: "unreachable", code: "transport_unreachable", observedStock: null },
    ],
  ])("stock preflight: %s", (_label, probe, expected) => {
    expect(evaluateScalewayStockResponse(probe)).toMatchObject(expected);
  });

  const mkStat = (isChar: boolean) =>
    ({ isCharacterDevice: () => isChar }) as ReturnType<KvmProbeFsDeps["statSync"]>;

  it("local /dev/kvm probe: available char device with vmx flag", () => {
    expect(
      probeLocalKvmSubstrate({
        statSync: () => mkStat(true),
        accessSync: () => undefined,
        readFileSync: () => "processor\t: 0\nflags\t\t: fpu vme vmx sse\n",
        release: () => "7.3.11-test",
        arch: () => "x64",
      }),
    ).toMatchObject({
      status: "available",
      devKvmPresent: true,
      devKvmIsCharDevice: true,
      devKvmAccessible: true,
      cpuVirtFlag: "vmx",
      localSubstrateVerified: true,
      liveBaremetalBootVerified: false,
    });
  });

  it("local /dev/kvm probe: EACCES, non-char spoof, ENOENT, missing CPU flag, and readFileSync error degrade cleanly", () => {
    expect(
      probeLocalKvmSubstrate({
        statSync: () => mkStat(true),
        accessSync: () => {
          const err = new Error("denied") as NodeJS.ErrnoException;
          err.code = "EACCES";
          throw err;
        },
        readFileSync: () => "flags\t: svm\n",
        release: () => "6.12.0-test",
        arch: () => "x64",
      }),
    ).toMatchObject({
      status: "unavailable",
      devKvmPresent: true,
      devKvmAccessible: false,
      devKvmErrorCode: "EACCES",
      cpuVirtFlag: "svm",
      liveBaremetalBootVerified: false,
    });

    expect(
      probeLocalKvmSubstrate({
        statSync: () => mkStat(false),
        accessSync: () => undefined,
        readFileSync: () => "model name\t: vmx-fake-model\nflags\t: sse2\n",
        release: () => "6.12.0-test",
        arch: () => "x64",
      }),
    ).toMatchObject({
      status: "unavailable",
      devKvmPresent: true,
      devKvmIsCharDevice: false,
      devKvmAccessible: false,
      cpuVirtFlag: null,
      liveBaremetalBootVerified: false,
    });

    expect(
      probeLocalKvmSubstrate({
        statSync: () => {
          const err = new Error("missing") as NodeJS.ErrnoException;
          err.code = "ENOENT";
          throw err;
        },
        accessSync: () => undefined,
        readFileSync: () => {
          throw new Error("procfs_unreadable");
        },
        release: () => "6.8.0-ci",
        arch: () => "x64",
      }),
    ).toMatchObject({
      status: "unavailable",
      devKvmPresent: false,
      devKvmAccessible: false,
      devKvmErrorCode: "ENOENT",
      cpuVirtFlag: null,
      liveBaremetalBootVerified: false,
    });

    expect(
      probeLocalKvmSubstrate({
        statSync: () => {
          throw new Error("codeless_err");
        },
        accessSync: () => undefined,
        readFileSync: () => "flags : sse2\n",
        release: () => "6.8.0-ci",
        arch: () => "x64",
      }),
    ).toMatchObject({
      status: "unavailable",
      devKvmErrorCode: "UNKNOWN_ERR",
    });
  });
});
