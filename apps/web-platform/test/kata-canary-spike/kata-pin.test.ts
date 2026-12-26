/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Guard 2: Kata 4.5.0 Supply-Chain
 * Pre-Exec Open-FD SHA-256 Pin, `virtiofsd` Confinement, & Cloud Hypervisor Host-Device
 * Rejection Guard (5-row Mutation Matrix, always-on offline).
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
    expect(KATA_PIN.virtiofsdAlignCommit).toBe("555b7738fe2f699af6d57712cf75330f012b4e3b");
    expect(KATA_PIN.commitsAheadOfCommit).toBeGreaterThan(2000);
    expect(KATA_PIN.archiveSha256).toMatch(/^[a-f0-9]{64}$/);
    for (const bin of Object.values(KATA_PIN.binaries)) {
      expect(bin.sha256).toMatch(/^[a-f0-9]{64}$/);
    }
    expect(normalizeKataArch("x64")).toBe("amd64");
    expect(() => normalizeKataArch("mips")).toThrow(KataPinVerificationError);
  });

  it("Mutation Row 1 (RED): rejects 1-byte tampered binary via open-fd SHA-256 check", () => {
    const fixtureFile = path.join(scratchRoot, "fake-clh.bin");
    const original = Buffer.from("kata-4.5.0-cloud-hypervisor-payload");
    fs.writeFileSync(fixtureFile, original);
    const expectedSha = createHash("sha256").update(original).digest("hex");

    expect(verifyOpenFileSha256(fixtureFile, expectedSha)).toBe(expectedSha);

    // Flip 1 byte in the payload
    const tampered = Buffer.from(original);
    tampered[0] ^= 0x01;
    fs.writeFileSync(fixtureFile, tampered);

    expect(() => verifyOpenFileSha256(fixtureFile, expectedSha)).toThrow(KataPinVerificationError);
  });

  it("Mutation Row 2 (RED): rejects unconfined virtiofsd args (--sandbox=none, --seccomp=none, missing --announce-submounts, or root /)", () => {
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

    // missing --announce-submounts
    expect(() =>
      validateVirtiofsdArgs(baseValid.filter((a) => a !== "--announce-submounts")),
    ).toThrow(/announce-submounts/);

    // --shared-dir /
    expect(() =>
      validateVirtiofsdArgs(baseValid.map((a) => (a === "/data/s1b-bench/ws" ? "/" : a))),
    ).toThrow(/sensitive host/);

    // --shared-dir /dev
    expect(() =>
      validateVirtiofsdArgs(baseValid.map((a) => (a === "/data/s1b-bench/ws" ? "/dev" : a))),
    ).toThrow(/sensitive host/);
  });

  it("Mutation Row 3 (RED): rejects host PCI/VFIO/vDPA or host /dev/* disk passthrough in Cloud Hypervisor argv", () => {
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

    // Inject PCI device passthrough
    expect(() =>
      validateClhArgs([...validClh, "--device", "path=/sys/bus/pci/devices/0000:00:02.0"]),
    ).toThrow(/forbidden host-device passthrough/);

    // Inject vDPA passthrough
    expect(() => validateClhArgs([...validClh, "--vdpa", "path=/dev/vhost-vdpa-0"])).toThrow(
      /forbidden host-device passthrough/,
    );

    // Inject host /dev/nvme0n1 disk
    expect(() =>
      validateClhArgs([...validClh, "--disk", "path=/dev/nvme0n1,readonly=off"]),
    ).toThrow(/refuses host device/);

    // Missing shared=on when --fs is attached
    expect(() =>
      validateClhArgs(
        validClh.map((a) => (a.includes("shared=on") ? "size=1024M,shared=off" : a)),
      ),
    ).toThrow(/shared=on/);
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
