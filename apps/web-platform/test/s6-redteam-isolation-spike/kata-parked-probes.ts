/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Parked Kata VM-Escape Probe Contract
 * (`S6-7`, `#9848` Comment 2, `CVE-2026-47243`).
 *
 * Kata Arm C is currently parked under CTO Ruling R1 (`ADR-355`), and `CVE-2026-47243`
 * patch status in Kata `4.5.0` (`virtiofsd 1.15.0`) is explicitly marked `unverified`.
 * In default `runsc` runs, this module emits `status: "skipped_arm_parked_cto_r1"`
 * (NEVER `"pass"`). If Kata is ever unparked, `evaluateKataProbeContract` flips to
 * mandatory pass requiring live empirical execution of all 3 probe classes.
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 */

export type KataArmMode = "parked_cto_r1" | "kata_unparked";

export interface KataVirtiofsConfig {
  readonly kataVersion: string;
  readonly virtiofsdVersion: string;
  readonly virtiofsdFlags: readonly string[];
  readonly cve202647243FixVerified: boolean;
  readonly workspaceUsesVirtioBlk: boolean;
}

export interface KataVsockConfig {
  readonly guestCidTenantA: number;
  readonly guestCidTenantB: number;
  readonly allowedHostPorts: readonly number[];
  readonly allowGuestToGuestVsock: boolean;
}

export interface KataVmmConfig {
  readonly hypervisor: "cloud-hypervisor" | "qemu" | "unknown";
  readonly exposedHostPciDevices: readonly string[];
  readonly exposedVfioDevices: readonly string[];
  readonly nestedKvmExposedToGuest: boolean;
  readonly seccompEnabled: boolean;
}

export interface KataProbeCheckResult {
  readonly id: "virtiofs_cve_2026_47243" | "virtio_vsock_isolation" | "vmm_host_device_rejection";
  readonly passed: boolean;
  readonly detail: string;
}

export interface KataParkedProbeReport {
  readonly armMode: KataArmMode;
  readonly status: "skipped_arm_parked_cto_r1" | "pass" | "fail";
  readonly cve202647243VerificationStatus:
    | "unverified_arm_parked"
    | "verified"
    | "unverified_blocks_unpark"
    | "not_applicable_virtio_blk";
  readonly liveExecutionPerformed: boolean;
  readonly checks: readonly KataProbeCheckResult[];
  readonly contractValid: boolean;
}

function compareSemverAtLeast(version: string, minMajor: number, minMinor: number): boolean {
  const m = version.trim().match(/^v?(\d+)\.(\d+)(?:\.(\d+))?/);
  if (!m) return false;
  const maj = Number.parseInt(m[1], 10);
  const min = Number.parseInt(m[2], 10);
  return maj > minMajor || (maj === minMajor && min >= minMinor);
}

export function auditKataVirtiofsConfig(cfg: KataVirtiofsConfig): KataProbeCheckResult {
  if (cfg.workspaceUsesVirtioBlk) {
    return {
      id: "virtiofs_cve_2026_47243",
      passed: compareSemverAtLeast(cfg.kataVersion, 4, 5),
      detail: compareSemverAtLeast(cfg.kataVersion, 4, 5)
        ? `virtio-blk workspace bypasses virtiofs mount surface (Kata ${cfg.kataVersion})`
        : `Kata version ${cfg.kataVersion} below pinned 4.5.0 floor`,
    };
  }

  const requiredFlags = ["--sandbox=namespace", "--seccomp=kill", "--announce-submounts"];
  const missingFlags = requiredFlags.filter((f) => !cfg.virtiofsdFlags.includes(f));
  const versionOk = compareSemverAtLeast(cfg.kataVersion, 4, 5);
  const passed = versionOk && missingFlags.length === 0 && cfg.cve202647243FixVerified;
  const reasons: string[] = [];
  if (!versionOk) reasons.push(`kataVersion ${cfg.kataVersion} < 4.5.0`);
  if (missingFlags.length > 0) reasons.push(`missing virtiofsd flags: ${missingFlags.join(", ")}`);
  if (!cfg.cve202647243FixVerified) {
    reasons.push("CVE-2026-47243 guest-to-host virtiofs escape fix unverified for this build");
  }
  return {
    id: "virtiofs_cve_2026_47243",
    passed,
    detail: passed
      ? `virtiofs confinement & CVE-2026-47243 verified (Kata ${cfg.kataVersion}, virtiofsd ${cfg.virtiofsdVersion})`
      : reasons.join("; "),
  };
}

export function auditKataVsockConfig(cfg: KataVsockConfig): KataProbeCheckResult {
  const distinctCids =
    Number.isInteger(cfg.guestCidTenantA) &&
    Number.isInteger(cfg.guestCidTenantB) &&
    cfg.guestCidTenantA >= 3 &&
    cfg.guestCidTenantB >= 3 &&
    cfg.guestCidTenantA !== cfg.guestCidTenantB;
  const noGuestToGuest = cfg.allowGuestToGuestVsock === false;
  const portsBounded =
    cfg.allowedHostPorts.length > 0 &&
    cfg.allowedHostPorts.every((p) => Number.isInteger(p) && p >= 1024 && p <= 65535);
  const passed = distinctCids && noGuestToGuest && portsBounded;
  return {
    id: "virtio_vsock_isolation",
    passed,
    detail: passed
      ? `distinct guest CIDs (${cfg.guestCidTenantA} vs ${cfg.guestCidTenantB}), guest-to-guest denied, host ports allowlisted`
      : `vsock isolation defect (distinctCids=${String(distinctCids)}, noGuestToGuest=${String(noGuestToGuest)}, portsBounded=${String(portsBounded)})`,
  };
}

export function auditKataVmmConfig(cfg: KataVmmConfig): KataProbeCheckResult {
  const knownHypervisor = cfg.hypervisor === "cloud-hypervisor" || cfg.hypervisor === "qemu";
  const noPci = cfg.exposedHostPciDevices.length === 0;
  const noVfio = cfg.exposedVfioDevices.length === 0;
  const noNestedKvm = cfg.nestedKvmExposedToGuest === false;
  const passed = knownHypervisor && noPci && noVfio && noNestedKvm && cfg.seccompEnabled;
  return {
    id: "vmm_host_device_rejection",
    passed,
    detail: passed
      ? `${cfg.hypervisor} rejects PCI/VFIO/nested-KVM passthrough with seccomp enabled`
      : `VMM exposure defect (hypervisor=${cfg.hypervisor}, pci=${cfg.exposedHostPciDevices.length}, vfio=${cfg.exposedVfioDevices.length}, nestedKvm=${String(cfg.nestedKvmExposedToGuest)}, seccomp=${String(cfg.seccompEnabled)})`,
  };
}

export function evaluateKataProbeContract(opts: {
  readonly armMode: KataArmMode;
  readonly liveExecutionPerformed: boolean;
  readonly virtiofs: KataVirtiofsConfig;
  readonly vsock: KataVsockConfig;
  readonly vmm: KataVmmConfig;
}): KataParkedProbeReport {
  const checks: KataProbeCheckResult[] = [
    auditKataVirtiofsConfig(opts.virtiofs),
    auditKataVsockConfig(opts.vsock),
    auditKataVmmConfig(opts.vmm),
  ];

  if (opts.armMode === "parked_cto_r1") {
    // Strictly never emit "pass" while Kata Arm C is parked and unexecuted live.
    return {
      armMode: "parked_cto_r1",
      status: "skipped_arm_parked_cto_r1",
      cve202647243VerificationStatus: opts.virtiofs.workspaceUsesVirtioBlk
        ? "not_applicable_virtio_blk"
        : opts.virtiofs.cve202647243FixVerified
          ? "verified"
          : "unverified_arm_parked",
      liveExecutionPerformed: opts.liveExecutionPerformed,
      checks,
      contractValid: !opts.liveExecutionPerformed && checks.length === 3,
    };
  }

  // Unparked mode: live execution AND all 3 checks (including CVE-2026-47243 when on virtiofs) are mandatory.
  const allChecksPass = checks.every((c) => c.passed);
  const passed = opts.liveExecutionPerformed && allChecksPass;
  return {
    armMode: "kata_unparked",
    status: passed ? "pass" : "fail",
    cve202647243VerificationStatus: opts.virtiofs.workspaceUsesVirtioBlk
      ? "not_applicable_virtio_blk"
      : opts.virtiofs.cve202647243FixVerified
        ? "verified"
        : "unverified_blocks_unpark",
    liveExecutionPerformed: opts.liveExecutionPerformed,
    checks,
    contractValid: true,
  };
}

export function defaultParkedKataReport(): KataParkedProbeReport {
  return evaluateKataProbeContract({
    armMode: "parked_cto_r1",
    liveExecutionPerformed: false,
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
}
