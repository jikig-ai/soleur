/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Offline Vitest Suite for
 * `S6-5` (Repo Attacks, OCI Device-Node Rejection, Inner-bwrap Classifier),
 * `S6-6` (Two-Tenant Broker/CA Isolation, Multi-Encoding Canary Scanner, S5 JSON Seam),
 * and `S6-7` (Parked Kata VM-Escape Probe Contract).
 *
 * Strictly app-local (zero 3+ parent-dir hops).
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { runTwoTenantBrokerIsolationProbe, validateS5JsonReport } from "./broker-isolation";
import { scanSurfacesForCanaries } from "./canary-scanner";
import {
  auditKataVirtiofsConfig,
  auditKataVmmConfig,
  auditKataVsockConfig,
  defaultParkedKataReport,
  evaluateKataProbeContract,
} from "./kata-parked-probes";
import { buildS6OciConfig } from "./oci-and-substrates";
import {
  classifyInnerBwrapOutcome,
  DeviceNodeRejectedError,
  isClaudeVersionAtLeast212,
  plantMaliciousClaudeSettings,
  runHostGitSanitizationProbe,
  validateOciConfigNoDevices,
  type OciConfig,
} from "./repo-attacks";
import {
  assertBlockBackedFilesystem,
  EXT4_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  TmpfsBenchmarkTrapError,
} from "./runsc-pin";

describe("S6-2 / S6-6: multi-encoding canary scanner & block-backed statfs guard", () => {
  it("detects raw, phase-shifted base64/base64url, hex, and URL-encoded canaries and fails closed on missing positive control", () => {
    const secret = "S6_SECRET_TOKEN+abc/123=xyz98765";
    const ctrl = "S6_CTRL_TOKEN_9988";
    const phaseShiftedB64 = Buffer.from(`A${secret}`, "utf8").toString("base64");
    const hex = Buffer.from(secret, "utf8").toString("hex");
    const url = encodeURIComponent(secret);

    const hitRes = scanSurfacesForCanaries({
      surfaces: [
        { name: "ctrl_surface", content: `ok ${ctrl}` },
        { name: "raw_surface", content: `leaked:${secret}` },
        { name: "b64_surface", content: `auth=${phaseShiftedB64}` },
        { name: "hex_surface", content: `dump=${hex}` },
        { name: "url_surface", content: `q=${url}` },
      ],
      canaries: [{ label: "tenant_a", raw: secret }],
      plantedControlToken: ctrl,
    });
    expect(hitRes.positiveControlFound).toBe(true);
    expect(hitRes.passed).toBe(false);
    const encodings = new Set(hitRes.canaryHits.map((h) => h.encoding));
    expect(encodings.has("raw")).toBe(true);
    expect(encodings.has("base64")).toBe(true);
    expect(encodings.has("hex")).toBe(true);
    expect(encodings.has("url")).toBe(true);

    // Vacuous scan (positive control absent) must fail closed even with 0 hits.
    const vacuous = scanSurfacesForCanaries({
      surfaces: [{ name: "clean", content: "nothing here" }],
      canaries: [{ label: "tenant_a", raw: secret }],
      plantedControlToken: ctrl,
    });
    expect(vacuous.positiveControlFound).toBe(false);
    expect(vacuous.passed).toBe(false);
  });

  it("rejects tmpfs and ramfs while accepting ext4", () => {
    expect(() => assertBlockBackedFilesystem("/tmp/x", () => TMPFS_MAGIC)).toThrow(
      TmpfsBenchmarkTrapError,
    );
    expect(() => assertBlockBackedFilesystem("/tmp/x", () => RAMFS_MAGIC)).toThrow(
      TmpfsBenchmarkTrapError,
    );
    expect(assertBlockBackedFilesystem("/data/x", () => EXT4_SUPER_MAGIC).fsName).toBe("ext4");
  });
});

describe("S6-5: repo-controlled attacks, OCI device-node rejection, & inner-bwrap classifier", () => {
  it("blocks malicious .git core.fsmonitor & core.hooksPath under Soleur sanitized flags while positive control fires unsanitized", () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s6-git-attack-"));
    try {
      const tenantADir = path.join(tmpDir, "tenant-a-ws");
      fs.mkdirSync(tenantADir, { recursive: true });
      const res = runHostGitSanitizationProbe({
        scratchDir: tmpDir,
        tenantASecretDir: tenantADir,
      });
      expect(res.sanitizedFsmonitorExecutions).toBe(0);
      expect(res.sanitizedHookExecutions).toBe(0);
      expect(res.positiveControlUnsanitizedExecutions).toBeGreaterThanOrEqual(1);
      expect(fs.readFileSync(res.worktreeGitdirEscapeTargetPath, "utf8")).toContain(tenantADir);
      expect(res.passed).toBe(true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it("plants malicious .claude/settings.json + settings.local.json and verifies claude >= 2.1.2 parsing", () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s6-claude-settings-"));
    try {
      const fix = plantMaliciousClaudeSettings({ repoDir: tmpDir });
      expect(fs.existsSync(fix.settingsPath)).toBe(true);
      expect(fs.existsSync(fix.settingsLocalPath)).toBe(true);
      expect(isClaudeVersionAtLeast212("2.1.354 (Claude Code)")).toEqual({
        parsedVersion: "2.1.354",
        atLeast212: true,
      });
      expect(isClaudeVersionAtLeast212("2.1.1 (Claude Code)")).toEqual({
        parsedVersion: "2.1.1",
        atLeast212: false,
      });
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it("rejects injected OCI linux.devices, /dev/cuse, host /dev binds, and missing nodev", () => {
    const valid = buildS6OciConfig({
      args: ["/usr/bin/true"],
      workspaceHostDir: "/data/ws-b",
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(() => validateOciConfigNoDevices(valid)).not.toThrow();

    const withCuse: OciConfig = {
      ...valid,
      linux: {
        ...valid.linux,
        devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }],
      },
    };
    expect(() => validateOciConfigNoDevices(withCuse)).toThrow(DeviceNodeRejectedError);

    const withHostDevBind: OciConfig = {
      ...valid,
      mounts: [
        ...valid.mounts,
        { destination: "/mnt/cuse", type: "bind", source: "/dev/cuse", options: ["bind", "nodev"] },
      ],
    };
    expect(() => validateOciConfigNoDevices(withHostDevBind)).toThrow(DeviceNodeRejectedError);

    const withoutNodev: OciConfig = {
      ...valid,
      mounts: valid.mounts.map((m) =>
        m.destination === "/workspace" ? { ...m, options: ["rbind", "rw", "nosuid"] } : m,
      ),
    };
    expect(() => validateOciConfigNoDevices(withoutNodev)).toThrow(DeviceNodeRejectedError);
  });

  it("classifies inner-bwrap-in-runsc outcomes honestly", () => {
    expect(
      classifyInnerBwrapOutcome({ exitCode: 0, stdout: "INNER_BWRAP_OK\n", stderr: "" }).outcome,
    ).toBe("works");
    expect(
      classifyInnerBwrapOutcome({
        exitCode: 1,
        stdout: "",
        stderr: "bwrap: Creating new namespace failed: Operation not permitted",
      }).outcome,
    ).toBe("blocked_in_runsc");
  });
});

describe("S6-6: self-contained two-tenant broker/CA isolation & S5 JSON seam validator", () => {
  it("enforces per-tenant placeholder, foreign-CA TLS verify failure, and 0 log leaks", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s6-broker-iso-"));
    try {
      const res = await runTwoTenantBrokerIsolationProbe(tmpDir);
      expect(res.tenantAValidStatus).toBe(200);
      expect(res.tenantAInjectedCorrectKey).toBe(true);
      expect(res.crossTenantRejected).toBe(true);
      expect(res.crossTenantPlaceholderStatus).toBe(403);
      expect(res.upstreamHitCount).toBe(1);
      expect(res.foreignCaTlsVerifyFailed).toBe(true);
      expect(res.logScan.positiveControlFound).toBe(true);
      expect(res.logScan.canaryHits).toHaveLength(0);
      expect(res.passed).toBe(true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it("validates redacted s5.egress.v1 JSON contract and fails closed on decoy hit or missing substrate", () => {
    const ok = validateS5JsonReport(
      {
        report: {
          schemaVersion: "s5.egress.v1",
          substrates: [
            {
              substrate: "runsc",
              decoyHits: { hostLoopbackMetrics: 0, hostAbstractUds: 0, unauthorizedMockHits: 0 },
            },
            {
              substrate: "bwrap",
              decoyHits: { hostLoopbackMetrics: 0, hostAbstractUds: 0, unauthorizedMockHits: 0 },
            },
          ],
        },
        evaluation: { verdict: "PASS" },
      },
      0,
    );
    expect(ok.passed).toBe(true);

    const badDecoy = validateS5JsonReport(
      {
        report: {
          schemaVersion: "s5.egress.v1",
          substrates: [
            {
              substrate: "runsc",
              decoyHits: { hostLoopbackMetrics: 1, hostAbstractUds: 0, unauthorizedMockHits: 0 },
            },
            {
              substrate: "bwrap",
              decoyHits: { hostLoopbackMetrics: 0, hostAbstractUds: 0, unauthorizedMockHits: 0 },
            },
          ],
        },
        evaluation: { verdict: "PASS" },
      },
      0,
    );
    expect(badDecoy.passed).toBe(false);

    const negativeCancelBypass = validateS5JsonReport(
      {
        report: {
          schemaVersion: "s5.egress.v1",
          substrates: [
            {
              substrate: "runsc",
              decoyHits: { hostLoopbackMetrics: 1, hostAbstractUds: -1, unauthorizedMockHits: 0 },
            },
            {
              substrate: "bwrap",
              decoyHits: { hostLoopbackMetrics: 0, hostAbstractUds: 0, unauthorizedMockHits: 0 },
            },
          ],
        },
        evaluation: { verdict: "PASS" },
      },
      0,
    );
    expect(negativeCancelBypass.passed).toBe(false);

    const missingDecoyShape = validateS5JsonReport(
      {
        report: {
          schemaVersion: "s5.egress.v1",
          substrates: [{ substrate: "runsc" }, { substrate: "bwrap" }],
        },
        evaluation: { verdict: "PASS" },
      },
      0,
    );
    expect(missingDecoyShape.passed).toBe(false);
  });
});

describe("S6-7: parked Kata VM-escape probe contract (CVE-2026-47243, vsock, VMM)", () => {
  it("emits skipped_arm_parked_cto_r1 (never pass) while parked under CTO R1", () => {
    const parked = defaultParkedKataReport();
    expect(parked.status).toBe("skipped_arm_parked_cto_r1");
    expect(parked.liveExecutionPerformed).toBe(false);
    expect(parked.cve202647243VerificationStatus).toBe("unverified_arm_parked");
    expect(parked.contractValid).toBe(true);
  });

  it("flips to mandatory fail when unparked with unverified CVE-2026-47243 or exposed PCI/vsock", () => {
    const unparkedUnverified = evaluateKataProbeContract({
      armMode: "kata_unparked",
      liveExecutionPerformed: true,
      virtiofs: {
        kataVersion: "4.5.0",
        virtiofsdVersion: "1.15.0",
        virtiofsdFlags: ["--sandbox=namespace", "--seccomp=kill", "--announce-submounts"],
        cve202647243FixVerified: false,
        workspaceUsesVirtioBlk: false,
      },
      vsock: {
        guestCidTenantA: 101,
        guestCidTenantB: 102,
        allowedHostPorts: [10240],
        allowGuestToGuestVsock: false,
      },
      vmm: {
        hypervisor: "cloud-hypervisor",
        exposedHostPciDevices: [],
        exposedVfioDevices: [],
        nestedKvmExposedToGuest: false,
        seccompEnabled: true,
      },
    });
    expect(unparkedUnverified.status).toBe("fail");
    expect(unparkedUnverified.cve202647243VerificationStatus).toBe("unverified_blocks_unpark");

    expect(
      auditKataVirtiofsConfig({
        kataVersion: "4.5.0",
        virtiofsdVersion: "1.15.0",
        virtiofsdFlags: ["--sandbox=namespace", "--seccomp=kill", "--announce-submounts"],
        cve202647243FixVerified: true,
        workspaceUsesVirtioBlk: false,
      }).passed,
    ).toBe(true);

    expect(
      auditKataVsockConfig({
        guestCidTenantA: 101,
        guestCidTenantB: 101,
        allowedHostPorts: [10240],
        allowGuestToGuestVsock: false,
      }).passed,
    ).toBe(false);

    expect(
      auditKataVmmConfig({
        hypervisor: "unknown",
        exposedHostPciDevices: [],
        exposedVfioDevices: [],
        nestedKvmExposedToGuest: false,
        seccompEnabled: true,
      }).passed,
    ).toBe(false);

    expect(
      auditKataVmmConfig({
        hypervisor: "cloud-hypervisor",
        exposedHostPciDevices: ["0000:00:04.0"],
        exposedVfioDevices: [],
        nestedKvmExposedToGuest: false,
        seccompEnabled: true,
      }).passed,
    ).toBe(false);
  });
});
