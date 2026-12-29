/**
 * Offline unit tests for upstream SHA-256 supply-chain pins, bash scripts, and
 * bundled 5-stage runner self-check (Ref #9844, #9859, ADR-355).
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { isValidPinnedSha256, UPSTREAM_PINS } from "./upstream-pins";

const SPIKE_DIR = path.resolve(__dirname);
const REPO_ROOT = path.resolve(SPIKE_DIR, "../../../..");

describe("Stage-0 upstream supply-chain pins and bundled scripts", () => {
  it("pins non-placeholder 64-hex SHA-256 digests for all upstream artifacts", () => {
    const entries = Object.values(UPSTREAM_PINS);
    expect(entries.length).toBeGreaterThanOrEqual(6);
    for (const pin of entries) {
      expect(isValidPinnedSha256(pin.sha256)).toBe(true);
      const parsed = new URL(pin.downloadUrl);
      expect(parsed.protocol).toBe("https:");
      expect(parsed.hostname).toBe("github.com");
    }
    expect(isValidPinnedSha256("0".repeat(64))).toBe(false);
    expect(isValidPinnedSha256("a".repeat(64))).toBe(false);
    expect(isValidPinnedSha256("not-a-digest")).toBe(false);
  });

  it("keeps arm-b-k3s-setup.sh SHA-256 constants in exact sync with upstream-pins.ts and free of piped shell installs", () => {
    const setupPath = path.join(SPIKE_DIR, "arm-b-k3s-setup.sh");
    const setupSrc = fs.readFileSync(setupPath, "utf8");
    expect(setupSrc).toMatch(
      new RegExp(`^readonly GVISOR_ARCHIVE_SHA256="${UPSTREAM_PINS.gvisorArchiveX86_64.sha256}"$`, "m"),
    );
    expect(setupSrc).toMatch(
      new RegExp(`^readonly RUNSC_SHA256="${UPSTREAM_PINS.runscBinaryX86_64.sha256}"$`, "m"),
    );
    expect(setupSrc).toMatch(
      new RegExp(`^readonly SHIM_SHA256="${UPSTREAM_PINS.containerdShimRunscV1X86_64.sha256}"$`, "m"),
    );
    expect(setupSrc).toMatch(
      new RegExp(`^readonly GVISOR_KERNEL_BIN_SHA256="${UPSTREAM_PINS.gvisorSentryX86_64.sha256}"$`, "m"),
    );
    expect(setupSrc).toMatch(
      new RegExp(`^readonly K3S_SHA256="${UPSTREAM_PINS.k3sBinaryAmd64.sha256}"$`, "m"),
    );
    expect(setupSrc).toMatch(
      new RegExp(`^readonly AGENT_SANDBOX_SHA256="${UPSTREAM_PINS.agentSandboxManifestYaml.sha256}"$`, "m"),
    );
    expect(setupSrc).not.toMatch(/curl[^|]*\|\s*(?:ba)?sh/);

    // bash -n on both shell scripts
    execFileSync("bash", ["-n", setupPath], { stdio: "pipe" });
    execFileSync("bash", ["-n", path.join(SPIKE_DIR, "s5-nftables-probe.sh")], { stdio: "pipe" });
  });

  it("keeps infra/stage0-cpx32-conformance/cloud-init.sh under 8 KiB and free of piped shell installs", () => {
    const ciPath = path.join(REPO_ROOT, "infra/stage0-cpx32-conformance/cloud-init.sh");
    const ciBytes = fs.readFileSync(ciPath);
    expect(ciBytes.byteLength).toBeGreaterThan(0);
    expect(ciBytes.byteLength).toBeLessThan(8192);
    expect(ciBytes.toString("utf8")).not.toMatch(/curl[^|]*\|\s*(?:ba)?sh/);
  });

  it("passes run-cpx32-bundled.mjs --self-check in deterministic pre-k3s stage order", () => {
    const out = execFileSync(
      "node",
      [path.join(SPIKE_DIR, "run-cpx32-bundled.mjs"), "--self-check"],
      { encoding: "utf8" },
    );
    const parsed = JSON.parse(out) as {
      ok: boolean;
      stageOrder: string[];
      preK3sOrderingVerified: boolean;
      s5DryRun: string;
      armBDryRun: string;
    };
    expect(parsed.ok).toBe(true);
    expect(parsed.preK3sOrderingVerified).toBe(true);
    expect(parsed.stageOrder).toEqual([
      "baseline",
      "arm_a_s2",
      "s5_nftables",
      "s6_parity",
      "arm_b_k3s",
    ]);
    expect(parsed.s5DryRun).toContain("soleur_stage0_egress_out");
    expect(parsed.armBDryRun).toContain(UPSTREAM_PINS.k3sBinaryAmd64.sha256);
  });
});
