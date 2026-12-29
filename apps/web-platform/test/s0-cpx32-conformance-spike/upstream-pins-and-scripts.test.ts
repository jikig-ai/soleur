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

    // Sync-check gVisor SHA-256 constants in run-cpx32-bundled.mjs too
    const runnerSrc = fs.readFileSync(path.join(SPIKE_DIR, "run-cpx32-bundled.mjs"), "utf8");
    expect(runnerSrc).toContain(UPSTREAM_PINS.gvisorArchiveX86_64.sha256);
    expect(runnerSrc).toContain(UPSTREAM_PINS.runscBinaryX86_64.sha256);
    expect(runnerSrc).toContain(UPSTREAM_PINS.containerdShimRunscV1X86_64.sha256);
    expect(runnerSrc).toContain(UPSTREAM_PINS.gvisorSentryX86_64.sha256);
    expect(runnerSrc).toContain('"--scope"');
    expect(runnerSrc).not.toContain('"--wait"');
  });

  it("evaluateLiveStages fails closed on threshold breach and canonical digest skips undefined", async () => {
    const mod = (await import("./run-cpx32-bundled.mjs")) as {
      computeCanonicalStagesSha256: (m: Record<string, unknown>) => string;
      evaluateLiveStages: (s: Record<string, unknown>) => {
        overallPassed: boolean;
        selectedArm: string;
        failedGates: string[];
      };
    };
    const passingStages = {
      baseline: { status: "ok", nativeGitCloneP95Ms: 250 },
      arm_a_s2: {
        status: "ok",
        coldStartP95Ms: 220,
        coldStartMaxMs: 400,
        runscGitCloneP95Ms: 900,
        hostPersistenceVerified: true,
        s0OcClean: true,
        oom256mCleanKill: true,
        streamingUdsNative: {
          deltasMeasured: 250,
          drops: 0,
          p50Ms: 2.1,
          incrementalP95Ms: 4.0,
          brokeredP95Ms: 14.0,
          cutShortRstPropagated: true,
          sampleMemoryDisabled: true,
        },
      },
      s5_nftables: { status: "ok" },
      s6_parity: {
        status: "ok",
        canaryLeaks: 0,
        positiveControlFound: true,
        deviceNodesBlocked: true,
      },
      arm_b_k3s: { status: "ok", bringupSeconds: 120, idleControlPlaneRssMiB: 900 },
    };
    const okEval = mod.evaluateLiveStages(passingStages);
    expect(okEval.overallPassed).toBe(true);
    expect(okEval.selectedArm).toBe("arm_a_bespoke_runsc");
    expect(okEval.failedGates).toEqual([]);

    const slowEval = mod.evaluateLiveStages({
      ...passingStages,
      arm_a_s2: {
        ...passingStages.arm_a_s2,
        coldStartP95Ms: 2000,
        streamingUdsNative: { ...passingStages.arm_a_s2.streamingUdsNative, incrementalP95Ms: 19 },
      },
    });
    expect(slowEval.overallPassed).toBe(false);
    expect(slowEval.selectedArm).toBe("none");
    expect(slowEval.failedGates).toContain("cold_start_p95_exceeds_1500ms");
    expect(slowEval.failedGates).toContain("s2_8_streaming_threshold_failed");

    expect(mod.computeCanonicalStagesSha256({ a: 1, b: undefined })).toBe(
      mod.computeCanonicalStagesSha256({ a: 1 }),
    );
  });
});
