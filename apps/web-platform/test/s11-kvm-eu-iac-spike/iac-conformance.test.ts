/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Guard 2: Bare-Metal IaC Conformance,
 * Stock Preflight, and Local `/dev/kvm` Substrate Probe Test Suite.
 *
 * Covers TS-2 and TS-3: Scaleway EM-B220E-NVMe canonical blueprint PASS, Hetzner Robot AX42
 * NO-GO on all 4 structural rule defects, >= 10 RED mutation rows (including vacuity floor,
 * second non-EU server/zone, Scaleway cloud_init replace_triggered_by trap, ADR-119 isLuks
 * inversion, doppler run leak, legacy R2 ID, comment-smuggled backend, missing xtrace exit 78,
 * weak LUKS cipher), non-canonical nl-ams-1 must-PASS, 4-class Scaleway stock preflight, and
 * 4-state DI local `/dev/kvm` probe.
 */
import fs from "node:fs";
import { describe, expect, it } from "vitest";
import {
  IAC_RULE_CHECKS,
  MIN_IAC_RULES_FLOOR,
  renderHetznerRobotDiagnosticBlueprint,
  renderScalewayBlueprint,
  runTerraformFmtCheck,
  validateBaremetalIacBlueprint,
  withSynthesizedBlueprintDir,
} from "./iac-prototype";
import { probeLocalKvmSubstrate, type KvmProbeFsDeps } from "./kvm-substrate-probe";
import { evaluateScalewayStockResponse } from "./stock-preflight";

const LEGACY_R2_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const R2_HOST_SUFFIX = ["r2", "cloudflarestorage", "com"].join(".");

describe("S11 Guard 2: Bare-Metal IaC Prototype & Conformance Validator", () => {
  it("Scaleway Elastic Metal EM-B220E-NVMe canonical blueprint passes all >= 12 rules and optional terraform fmt -check", () => {
    const files = renderScalewayBlueprint();
    const res = validateBaremetalIacBlueprint(files);
    expect(res.rulesEvaluated).toBeGreaterThanOrEqual(MIN_IAC_RULES_FLOOR);
    expect(res.violations).toEqual([]);
    expect(res.passed).toBe(true);
    expect(res.cloudInitCharLength).toBeGreaterThan(200);
    expect(res.cloudInitCharLength).toBeLessThanOrEqual(127_998);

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
      "cloud-init.yml.tftpl": base["cloud-init.yml.tftpl"].replace(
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

  it("Mutation 3 (RED): adding a second non-EU zone (us-east-1) or second baremetal resource missing replace_triggered_by fails", () => {
    const base = renderScalewayBlueprint();
    const badZone = {
      ...base,
      "variables.tf": base["variables.tf"].replace(
        '["fr-par-1", "fr-par-2", "nl-ams-1", "nl-ams-2", "pl-waw-2"]',
        '["fr-par-1", "us-east-1"]',
      ),
    };
    const zoneRes = validateBaremetalIacBlueprint(badZone);
    expect(zoneRes.passed).toBe(false);
    expect(zoneRes.violations.some((v) => v.includes("eu-pin-violation"))).toBe(true);

    const secondServer = {
      ...base,
      "baremetal.tf": `${base["baremetal.tf"]}\nresource "scaleway_baremetal_server" "second_unpinned" {\n  name = "second"\n  zone = var.scw_zone\n  offer = data.scaleway_baremetal_offer.kvm.offer_id\n  os = data.scaleway_baremetal_os.ubuntu.os_id\n  reinstall_on_config_changes = true\n}\n`,
    };
    const secondRes = validateBaremetalIacBlueprint(secondServer);
    expect(secondRes.passed).toBe(false);
    expect(
      secondRes.violations.some((v) => v.includes("immutable-redeploy-missing-replace-trigger")),
    ).toBe(true);
  });

  it("Mutation 4 (RED): keeping reinstall_on_config_changes = true while dropping replace_triggered_by fails", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "baremetal.tf": base["baremetal.tf"].replace(
        "replace_triggered_by = [terraform_data.cloud_init_hash]",
        "# dropped replace trigger",
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("immutable-redeploy-missing-replace-trigger"))).toBe(
      true,
    );
  });

  it("Mutation 5 (RED): dropping stock != empty precondition fails stock-precondition-missing", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "baremetal.tf": base["baremetal.tf"].replace(
        'condition     = data.scaleway_baremetal_offer.kvm.stock != "empty"',
        "condition     = true",
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("stock-precondition-missing"))).toBe(true);
  });

  it("Mutation 6 (RED): replacing doppler secrets get --plain with doppler run fails doppler-branch-inheritance-leak", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": base["cloud-init.yml.tftpl"].replace(
        'doppler secrets get KVM_LUKS_KEY --plain --project "$DOPPLER_PROJECT" --config "$DOPPLER_CONFIG"',
        'doppler run --project "$DOPPLER_PROJECT" --config "$DOPPLER_CONFIG" -- printenv KVM_LUKS_KEY',
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("doppler-branch-inheritance-leak"))).toBe(true);
  });

  it("Mutation 7 (RED): legacy R2 account ID or block comment inside backend s3 fails r2-backend-noncompliant", () => {
    const base = renderScalewayBlueprint();
    const legacyMut = {
      ...base,
      "main.tf": base["main.tf"].replace(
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
      "main.tf": base["main.tf"].replace(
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
      "baremetal.tf": `${base["baremetal.tf"]}\n# injected\nprovisioner "remote-exec" { inline = ["true"] }\n`,
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("ssh-provisioner-forbidden"))).toBe(true);
  });

  it("Mutation 9 (RED): removing xtrace exit 78 guard fails xtrace-guard-missing", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": base["cloud-init.yml.tftpl"].replace(
        'case "$-" in *x*) exit 78 ;; esac',
        "# xtrace removed",
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("xtrace-guard-missing"))).toBe(true);
  });

  it("Mutation 10 (RED): weakening LUKS key-size to 256 fails luks-cipher-weak", () => {
    const base = renderScalewayBlueprint();
    const mutated = {
      ...base,
      "cloud-init.yml.tftpl": base["cloud-init.yml.tftpl"].replace(
        "--key-size 512",
        "--key-size 256",
      ),
    };
    const res = validateBaremetalIacBlueprint(mutated);
    expect(res.passed).toBe(false);
    expect(res.violations.some((v) => v.includes("luks-cipher-weak"))).toBe(true);
  });

  it("Mutation 11 (PASS): non-canonical compliant Scaleway blueprint targeting nl-ams-1 passes all rules", () => {
    const alt = renderScalewayBlueprint({ zone: "nl-ams-1", mapperName: "kvm-scratch-eu" });
    const res = validateBaremetalIacBlueprint(alt);
    expect(res.passed).toBe(true);
    expect(res.violations).toEqual([]);
  });
});

describe("S11 Stock Preflight & Local /dev/kvm Probe", () => {
  const PINNED_API = "https://api.scaleway.com";
  const OFFER = "EM-B220E-NVMe";

  it("classifies Scaleway bare-metal stock responses across all 4 fail-closed error classes", () => {
    const availableBody = JSON.stringify({
      offers: [{ name: OFFER, stock: "available", subscription_period: "hourly" }],
    });
    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: availableBody,
      }).status,
    ).toBe("ORDERABLE");

    const lowBody = JSON.stringify({
      offers: [{ name: OFFER, stock: "low", subscription_period: "hourly" }],
    });
    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: lowBody,
      }).status,
    ).toBe("ORDERABLE");
    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "replace",
        httpStatus: 200,
        rawBody: lowBody,
      }),
    ).toMatchObject({ status: "LOW_STOCK_BLOCK_REPLACE", errorClass: "stock" });

    const emptyBody = JSON.stringify({
      offers: [{ name: OFFER, stock: "empty", subscription_period: "hourly" }],
    });
    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: emptyBody,
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "stock" });

    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "us-east-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: availableBody,
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "config" });

    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: "UNKNOWN-OFFER",
        action: "create",
        httpStatus: 200,
        rawBody: availableBody,
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "config" });

    expect(
      evaluateScalewayStockResponse({
        baseUrl: "https://evil.example.com",
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: availableBody,
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "malformed" });

    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 200,
        rawBody: "{not-json",
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "malformed" });

    expect(
      evaluateScalewayStockResponse({
        baseUrl: PINNED_API,
        zone: "fr-par-1",
        offer: OFFER,
        action: "create",
        httpStatus: 503,
        rawBody: null,
        transportErrorCode: "http_503",
      }),
    ).toMatchObject({ status: "BLOCKED", errorClass: "unreachable", code: "http_503" });
  });

  it("probes /dev/kvm deterministically across all 4 injected host states and degrades gracefully on CI", () => {
    const mkStat = (isChar: boolean) =>
      ({ isCharacterDevice: () => isChar }) as ReturnType<KvmProbeFsDeps["statSync"]>;

    const accessible = probeLocalKvmSubstrate({
      statSync: () => mkStat(true),
      accessSync: () => undefined,
      readFileSync: () => "processor\t: 0\nflags\t\t: fpu vme vmx sse\n",
      release: () => "7.3.11-test",
      arch: () => "x64",
    });
    expect(accessible).toMatchObject({
      status: "available",
      devKvmPresent: true,
      devKvmIsCharDevice: true,
      devKvmAccessible: true,
      cpuVirtFlag: "vmx",
      localSubstrateVerified: true,
      liveBaremetalBootVerified: false,
    });

    const eacces = probeLocalKvmSubstrate({
      statSync: () => mkStat(true),
      accessSync: () => {
        const err = new Error("denied") as NodeJS.ErrnoException;
        err.code = "EACCES";
        throw err;
      },
      readFileSync: () => "flags\t: svm\n",
      release: () => "6.12.0-test",
      arch: () => "x64",
    });
    expect(eacces).toMatchObject({
      status: "unavailable",
      devKvmPresent: true,
      devKvmAccessible: false,
      devKvmErrorCode: "EACCES",
      cpuVirtFlag: "svm",
      liveBaremetalBootVerified: false,
    });

    const spoof = probeLocalKvmSubstrate({
      statSync: () => mkStat(false),
      accessSync: () => undefined,
      readFileSync: () => "flags : vmx\n",
      release: () => "6.12.0-test",
      arch: () => "x64",
    });
    expect(spoof).toMatchObject({
      status: "unavailable",
      devKvmPresent: true,
      devKvmIsCharDevice: false,
      devKvmAccessible: false,
      liveBaremetalBootVerified: false,
    });

    const enoent = probeLocalKvmSubstrate({
      statSync: () => {
        const err = new Error("missing") as NodeJS.ErrnoException;
        err.code = "ENOENT";
        throw err;
      },
      accessSync: () => undefined,
      readFileSync: () => "flags : sse2\n",
      release: () => "6.8.0-ci",
      arch: () => "x64",
    });
    expect(enoent).toMatchObject({
      status: "unavailable",
      devKvmPresent: false,
      devKvmAccessible: false,
      devKvmErrorCode: "ENOENT",
      cpuVirtFlag: null,
      liveBaremetalBootVerified: false,
    });
  });
});
