/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Read-Only Local `/dev/kvm` & CPU
 * Virtualization Substrate Probe.
 *
 * Uses `stat.isCharacterDevice()` + `accessSync("/dev/kvm", R_OK | W_OK)` and parses
 * `/proc/cpuinfo` strictly on `^flags\s*:` lines for `\b(vmx|svm)\b`. Degrades cleanly
 * to `status: "unavailable"` on KVM-less CI runners (`ENOENT`/`EACCES`), never invokes
 * privileged commands, and hard-codes `liveBaremetalBootVerified: false`.
 */
import fs from "node:fs";
import os from "node:os";

export interface KvmProbeFsDeps {
  readonly statSync: (targetPath: string) => { isCharacterDevice(): boolean };
  readonly accessSync: (targetPath: string, mode?: number) => void;
  readonly readFileSync: (targetPath: string, encoding: BufferEncoding) => string;
  readonly release: () => string;
  readonly arch: () => string;
}

export interface LocalKvmSubstrateResult {
  readonly status: "available" | "unavailable";
  readonly devKvmPresent: boolean;
  readonly devKvmIsCharDevice: boolean;
  readonly devKvmAccessible: boolean;
  readonly devKvmErrorCode: string | null;
  readonly cpuVirtFlag: "vmx" | "svm" | null;
  readonly kernelRelease: string;
  readonly hostArch: string;
  readonly localSubstrateVerified: boolean;
  readonly liveBaremetalBootVerified: false;
}

const DEFAULT_FS_DEPS: KvmProbeFsDeps = {
  statSync: (p) => fs.statSync(p),
  accessSync: (p, mode) => fs.accessSync(p, mode),
  readFileSync: (p, encoding) => fs.readFileSync(p, encoding),
  release: () => os.release(),
  arch: () => os.arch(),
};

function extractErrnoCode(err: unknown): string {
  if (typeof err === "object" && err !== null && "code" in err) {
    const code = (err as { code?: unknown }).code;
    if (typeof code === "string" && /^[A-Z0-9_]{1,32}$/.test(code)) {
      return code;
    }
  }
  return "UNKNOWN_ERR";
}

function detectCpuVirtFlag(readFileSync: KvmProbeFsDeps["readFileSync"]): "vmx" | "svm" | null {
  try {
    const cpuinfo = readFileSync("/proc/cpuinfo", "utf8");
    for (const line of cpuinfo.split(/\r?\n/)) {
      if (!/^flags\s*:/i.test(line)) continue;
      const match = /\b(vmx|svm)\b/.exec(line);
      if (match?.[1] === "vmx" || match?.[1] === "svm") {
        return match[1];
      }
    }
  } catch {
    return null;
  }
  return null;
}

export function probeLocalKvmSubstrate(
  overrides: Partial<KvmProbeFsDeps> = {},
): LocalKvmSubstrateResult {
  const deps: KvmProbeFsDeps = { ...DEFAULT_FS_DEPS, ...overrides };
  const cpuVirtFlag = detectCpuVirtFlag(deps.readFileSync);

  let devKvmPresent = false;
  let devKvmIsCharDevice = false;
  let devKvmAccessible = false;
  let devKvmErrorCode: string | null = null;

  try {
    const stat = deps.statSync("/dev/kvm");
    devKvmPresent = true;
    devKvmIsCharDevice = stat.isCharacterDevice();
    if (!devKvmIsCharDevice) {
      devKvmErrorCode = "NOT_CHAR_DEVICE";
    }
  } catch (err) {
    devKvmErrorCode = extractErrnoCode(err);
  }

  if (devKvmPresent && devKvmIsCharDevice) {
    try {
      deps.accessSync("/dev/kvm", fs.constants.R_OK | fs.constants.W_OK);
      devKvmAccessible = true;
    } catch (err) {
      devKvmErrorCode = extractErrnoCode(err);
    }
  }

  const localSubstrateVerified = devKvmIsCharDevice && devKvmAccessible && cpuVirtFlag !== null;

  return {
    status: localSubstrateVerified ? "available" : "unavailable",
    devKvmPresent,
    devKvmIsCharDevice,
    devKvmAccessible,
    devKvmErrorCode,
    cpuVirtFlag,
    kernelRelease: deps.release(),
    hostArch: deps.arch(),
    localSubstrateVerified,
    liveBaremetalBootVerified: false,
  };
}
