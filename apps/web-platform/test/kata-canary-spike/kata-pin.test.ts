/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Guard 2: Kata 4.5.0 Supply-Chain
 * Pre-Exec Open-FD SHA-256 Pin, Strict Allowlist `virtiofsd` Confinement, & Cloud Hypervisor
 * Host-Device Rejection Guard (5-row Mutation Matrix + review regression cases, always-on offline).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero KVM dependency.
 */
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterAll, describe, expect, it } from "vitest";
import {
  KATA_PIN,
  KataPinVerificationError,
  normalizeKataArch,
  validateClhArgs,
  validateVirtiofsdArgs,
  verifyOpenFileSha256,
} from "./kata-pin";
import { buildClhArgs, buildVirtiofsdArgs } from "./kata-runner";

const scratchRoot = fs.mkdtempSync(path.join(os.tmpdir(), "s1b-kata-pin-test-"));

afterAll(() => {
  fs.rmSync(scratchRoot, { recursive: true, force: true });
});

describe("S1b Guard 2 — Kata 4.5.0 SHA-256 Pin, virtiofsd Confinement, & CLH Host-Device Rejection", () => {
  it("pins official Kata Containers 4.5.0 past 3.31.0 / commit 555b7738fe2f with 64-char SHA-256 digests", () => {
    expect(KATA_PIN.releaseTag).toBe("4.5.0");
    expect(KATA_PIN.upstreamMinVersion).toBe("3.31.0");
    expect(KATA_PIN.guestKernelRelease).toBe("6.18.62");
    expect(KATA_PIN.virtiofsdAlignCommit).toBe("555b7738fe2f699af6d57712cf75330f012b4e3b");
    expect(KATA_PIN.commitsAheadOfCommit).toBeGreaterThan(2000);
    expect(KATA_PIN.archiveSha256).toMatch(/^[a-f0-9]{64}$/);
    for (const bin of Object.values(KATA_PIN.binaries)) {
      expect(bin.sha256).toMatch(/^[a-f0-9]{64}$/);
    }
    expect(normalizeKataArch("x64")).toBe("amd64");
    expect(() => normalizeKataArch("mips")).toThrow(KataPinVerificationError);
  });

  it("Mutation Row 1 (RED): rejects 1-byte tampered binary and invalid digest format via open-fd SHA-256 check", () => {
    const fixtureFile = path.join(scratchRoot, "fake-clh.bin");
    const original = Buffer.from("kata-4.5.0-cloud-hypervisor-payload");
    fs.writeFileSync(fixtureFile, original);
    const expectedSha = createHash("sha256").update(original).digest("hex");

    expect(verifyOpenFileSha256(fixtureFile, expectedSha)).toBe(expectedSha);

    // Invalid hex digest format rejected fail-closed
    expect(() => verifyOpenFileSha256(fixtureFile, "not-a-sha256")).toThrow(
      KataPinVerificationError,
    );

    // Flip 1 byte in the payload
    const tampered = Buffer.from(original);
    tampered[0] ^= 0x01;
    fs.writeFileSync(fixtureFile, tampered);

    expect(() => verifyOpenFileSha256(fixtureFile, expectedSha)).toThrow(KataPinVerificationError);
  });

  it("Mutation Row 2 (RED): rejects unconfined virtiofsd args, -o compat flags, =false overrides, and sensitive host paths", () => {
    const baseValid = [
      "--shared-dir",
      "/data/s1b-bench/ws",
      "--socket-path",
      "/data/s1b-bench/vfs.sock",
      "--sandbox=namespace",
      "--seccomp=kill",
      "--cache=auto",
      "--announce-submounts",
    ];
    expect(() => validateVirtiofsdArgs(baseValid)).not.toThrow();

    // --sandbox=none
    expect(() =>
      validateVirtiofsdArgs(baseValid.map((a) => (a === "--sandbox=namespace" ? "--sandbox=none" : a))),
    ).toThrow(/sandbox=namespace/);

    // --seccomp=none
    expect(() =>
      validateVirtiofsdArgs(baseValid.map((a) => (a === "--seccomp=kill" ? "--seccomp=none" : a))),
    ).toThrow(/seccomp=kill/);

    // missing --announce-submounts or --announce-submounts=false
    expect(() =>
      validateVirtiofsdArgs(baseValid.filter((a) => a !== "--announce-submounts")),
    ).toThrow(/announce-submounts/);
    expect(() =>
      validateVirtiofsdArgs(
        baseValid.map((a) => (a === "--announce-submounts" ? "--announce-submounts=false" : a)),
      ),
    ).toThrow(/must not carry an =value/);

    // legacy -o compat flag bypass attempt
    expect(() => validateVirtiofsdArgs([...baseValid, "-o", "sandbox=none"])).toThrow(
      /short flag or positional token/,
    );

    // non-allowlisted flag (--modcaps)
    expect(() => validateVirtiofsdArgs([...baseValid, "--modcaps", "+sys_admin"])).toThrow(
      /non-allowlisted flag/,
    );

    // sensitive host paths and traversal
    for (const badPath of ["/", "/dev", "/etc", "/root", "/data/s1b/../etc"]) {
      expect(() =>
        validateVirtiofsdArgs(baseValid.map((a) => (a === "/data/s1b-bench/ws" ? badPath : a))),
      ).toThrow(KataPinVerificationError);
    }
  });

  it("Mutation Row 3 (RED): rejects host PCI/VFIO/vDPA, variadic --disk, duplicate comma keys, --api-socket, and spoofed --kernel", () => {
    const validClh = buildClhArgs({
      vmlinuxPath: "/opt/kata/share/kata-containers/vmlinux-6.18.62-216",
      runtimeRootfsImagePath: "/data/s1b/runtime-rootfs.ext4",
      workspaceMode: "virtiofs",
      virtiofsSocketPath: "/data/s1b/vfs.sock",
      vsockSocketPath: "/data/s1b/vsock.sock",
      cid: 10,
      vcpus: 2,
      memoryMiB: 1024,
    });
    expect(() => validateClhArgs(validClh)).not.toThrow();

    // Inject PCI device passthrough, vDPA, or --api-socket
    expect(() =>
      validateClhArgs([...validClh, "--device", "path=/sys/bus/pci/devices/0000:00:02.0"]),
    ).toThrow(/non-allowlisted flag/);
    expect(() => validateClhArgs([...validClh, "--vdpa", "path=/dev/vhost-vdpa-0"])).toThrow(
      /non-allowlisted flag/,
    );
    expect(() => validateClhArgs([...validClh, "--api-socket", "/data/s1b/api.sock"])).toThrow(
      /non-allowlisted flag/,
    );

    // Variadic multi-argument --disk positional bypass attempt
    const diskIdx = validClh.indexOf("--disk");
    const withVariadicDisk = [
      ...validClh.slice(0, diskIdx + 2),
      "path=/dev/nvme0n1,readonly=off,image_type=raw",
      ...validClh.slice(diskIdx + 2),
    ];
    expect(() => validateClhArgs(withVariadicDisk)).toThrow(/positional token/);

    // Duplicate path= key inside --disk
    expect(() =>
      validateClhArgs([
        ...validClh,
        "--disk",
        "path=/data/s1b/ok.ext4,path=/dev/nvme0n1,readonly=off,image_type=raw",
      ]),
    ).toThrow(/duplicate key/);

    // Host /dev/nvme0n1 disk
    expect(() =>
      validateClhArgs([...validClh, "--disk", "path=/dev/nvme0n1,readonly=off,image_type=raw"]),
    ).toThrow(/refuses sensitive host/);

    // Duplicate shared=on,shared=off in --memory
    expect(() =>
      validateClhArgs(
        validClh.map((a) => (a.includes("shared=on") ? "size=1024M,shared=on,shared=off" : a)),
      ),
    ).toThrow(/duplicate key/);

    // Missing shared=on when --fs is attached
    expect(() =>
      validateClhArgs(
        validClh.map((a) => (a.includes("shared=on") ? "size=1024M,shared=off" : a)),
      ),
    ).toThrow(/shared=on/);

    // Spoofed --kernel basename
    expect(() =>
      validateClhArgs(
        validClh.map((a) =>
          a.endsWith("vmlinux-6.18.62-216") ? "/data/evil-vmlinux-6.18.62-216" : a,
        ),
      ),
    ).toThrow(/basename must be vmlinux-6.18.62-216/);

    // Host file write via --serial file=...
    expect(() =>
      validateClhArgs(validClh.map((a) => (a === "tty" ? "file=/data/s1b/out.log" : a))),
    ).toThrow(/--serial must be tty/);

    // --cmdline suffix override (rw / init=/bin/sh)
    expect(() =>
      validateClhArgs(validClh.map((a) => (a.includes("init=/sbin/kata-init") ? `${a} rw init=/bin/sh` : a))),
    ).toThrow(/disallowed or duplicate token/);

    // Duplicate --cpus boot key
    expect(() =>
      validateClhArgs(validClh.map((a) => (a === "boot=2" ? "boot=2,boot=64" : a))),
    ).toThrow(/duplicate key/);

    // Primary rootfs disks[0] writable (readonly=off) even if a second disk is readonly=on
    expect(() =>
      validateClhArgs([
        ...validClh.map((a) => (a.includes("readonly=on") ? a.replace("readonly=on", "readonly=off") : a)),
        "--disk",
        "path=/data/s1b/extra.ext4,readonly=on,image_type=raw",
      ]),
    ).toThrow(/disks\[0\]/);
  });

  it("Mutation Row 4 (RED): rejects symlinks and non-regular files (directories) before hashing", () => {
    const realFile = path.join(scratchRoot, "real-bin");
    const linkFile = path.join(scratchRoot, "symlink-bin");
    const subDir = path.join(scratchRoot, "dir-not-file");
    fs.writeFileSync(realFile, "hello");
    fs.symlinkSync(realFile, linkFile);
    fs.mkdirSync(subDir, { recursive: true });
    const sha = createHash("sha256").update("hello").digest("hex");

    expect(() => verifyOpenFileSha256(linkFile, sha)).toThrow(KataPinVerificationError);
    expect(() => verifyOpenFileSha256(subDir, sha)).toThrow(KataPinVerificationError);
  });

  it("Mutation Row 5 (non-canonical must-PASS): accepts hardened virtiofsd + CLH args and pinned regular file", () => {
    const regularFile = path.join(scratchRoot, "verified-artifact.bin");
    const body = Buffer.from("verified-kata-artifact-bytes");
    fs.writeFileSync(regularFile, body);
    const sha = createHash("sha256").update(body).digest("hex");

    expect(verifyOpenFileSha256(regularFile, sha)).toBe(sha);

    const vfsArgs = buildVirtiofsdArgs({
      sharedDir: "/data/s1b-bench/ws-tenant",
      socketPath: "/data/s1b-bench/vfs-12.sock",
    });
    expect(() => validateVirtiofsdArgs(vfsArgs)).not.toThrow();

    const clhBlkArgs = buildClhArgs({
      vmlinuxPath: "/opt/kata/share/kata-containers/vmlinux-6.18.62-216",
      runtimeRootfsImagePath: "/data/s1b/runtime-rootfs.ext4",
      workspaceMode: "blk",
      workspaceBlkImagePath: "/data/s1b/ws-blk.ext4",
      vsockSocketPath: "/data/s1b/vsock-12.sock",
      cid: 12,
      vcpus: 2,
      memoryMiB: 1024,
    });
    expect(() => validateClhArgs(clhBlkArgs)).not.toThrow();
  });
});
