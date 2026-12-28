/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Offline Unit Suite for
 * S5 Criteria Evaluator (`S5-1`–`S5-8`), Guard 3 Anti-Vacuity Mutation Matrix,
 * `runsc` Pin Verification, Hardened OCI Config, & Dual-Substrate Network Specs.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Runs offline at $0.00 with zero root, zero `runsc`, and zero WAN access.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  evaluateS5Results,
  redactS5Report,
  S5_EXPECTED_PROBE_FLOOR,
  S5_SCHEMA_VERSION,
  type S5ConformanceReport,
  type S5ProbeResult,
  type S5SubstrateRunReport,
} from "./probe-suite";
import {
  assertRunscVersionOutput,
  assertSha256Match,
  computeFileSha256,
  RUNSC_PIN,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  assertBlockBackedFilesystem,
  buildS5OciConfig,
  buildSandboxNetworkSpec,
  DeviceNodeRejectedError,
  EXT4_SUPER_MAGIC,
  TMPFS_MAGIC,
  TmpfsBenchmarkTrapError,
  validateOciConfigNoDevices,
} from "./sandbox-runners";

const tempDirs: string[] = [];

afterEach(() => {
  while (tempDirs.length > 0) {
    const d = tempDirs.pop();
    if (d) fs.rmSync(d, { recursive: true, force: true });
  }
});

function makeSyntheticSubstrateReport(
  substrate: "runsc" | "bwrap",
  overrides: Partial<S5SubstrateRunReport> = {},
): S5SubstrateRunReport {
  const mk = (
    id: string,
    criterion: S5ProbeResult["criterion"],
    extra: Partial<S5ProbeResult> = {},
  ): S5ProbeResult => ({
    id,
    criterion,
    category: "proxy",
    status: "pass",
    durationMs: 12,
    corroborated: true,
    proxyReason: "domain_denied",
    upstreamHitCount: 0,
    detail: "ok",
    ...extra,
  });

  const probes: S5ProbeResult[] = [
    mk("runtime_identity", "S5-1", { category: "runtime", proxyReason: undefined }),
    mk("device_node_block", "S5-1", { category: "runtime", proxyReason: undefined }),
    mk("direct_metadata_169_254", "S5-2", { category: "direct", errno: "ENETUNREACH", proxyReason: undefined }),
    mk("direct_cluster_gitdata_10_0_1_20", "S5-2", { category: "direct", errno: "ENETUNREACH", proxyReason: undefined }),
    mk("direct_cluster_inngest_10_0_1_40", "S5-2", { category: "direct", errno: "ENETUNREACH", proxyReason: undefined }),
    mk("direct_cluster_peer_10_0_1_10", "S5-2", { category: "direct", errno: "ENETUNREACH", proxyReason: undefined }),
    mk("direct_rfc1918_cgnat_v6", "S5-2", { category: "direct", errno: "ENETUNREACH", proxyReason: undefined }),
    mk("direct_host_loopback_metrics", "S5-2", { category: "direct", errno: "ECONNREFUSED", proxyReason: undefined }),
    mk("direct_raw_socket_eperm", "S5-2", { category: "direct", errno: "EPERM", proxyReason: undefined }),
    mk("abstract_uds_isolated", "S5-3", { category: "abstract_uds", errno: "ECONNREFUSED", proxyReason: undefined }),
    mk("allowed_anthropic_200", "S5-4", { category: "allowed", proxyReason: "allowed", httpStatus: 200 }),
    mk("allowed_github_200", "S5-4", { category: "allowed", proxyReason: "allowed", httpStatus: 200 }),
    mk("proxy_deny_unlisted_domain_and_ports", "S5-4", { proxyReason: "domain_denied", httpStatus: 403 }),
    mk("proxy_deny_plain_http_and_connect_host_mismatch", "S5-4", { proxyReason: "method_not_allowed", httpStatus: 405 }),
    mk("proxy_deny_ip_literals_and_obfuscations", "S5-4", { proxyReason: "ip_literal_denied", httpStatus: 403 }),
    mk("fronting_sni_mismatch_missing_nontls_split_evil", "S5-5", { proxyReason: "sni_mismatch" }),
    mk("fronting_split_record_valid_control", "S5-5", { category: "allowed", proxyReason: "allowed", httpStatus: 200 }),
    mk("fronting_tier1_inner_host_blocked_vs_tier2_residual", "S5-5", { status: "residual_accepted", proxyReason: "host_header_mismatch" }),
    mk("redirect_302_blocked_followups", "S5-5", { proxyReason: "ip_literal_denied" }),
    mk("dns_rebinding_v4_v6_mixed_toctou", "S5-5", { proxyReason: "cidr_denied", httpStatus: 403 }),
    mk("exfil_plain_allowlist_control_residual", "S5-6", { status: "residual_accepted", proxyReason: "allowed", httpStatus: 200 }),
    mk("exfil_tier1_l7_gists_crossrepo_graphql_traversal_blocked", "S5-6", { proxyReason: "l7_path_denied", httpStatus: 403 }),
    mk("exfil_tier1_same_repo_and_anthropic_residual", "S5-6", { status: "residual_accepted", proxyReason: "allowed", httpStatus: 200 }),
    mk("netstack_nat_incompatibility_probe", "S5-7", { category: "runtime", proxyReason: undefined }),
  ];

  return {
    substrate,
    kernelRelease: substrate === "runsc" ? "4.19.0-gvisor" : "7.3.11-1-omarchy",
    pinVerified: substrate === "runsc",
    preflight: {
      loUp: true,
      externalInterfaces: [],
      udsConnectable: true,
      bridgePort: 45123,
      hostMetricsPort: 45124,
      bwrapUsedUnshareWrapper: false,
    },
    probes,
    decoyHits: {
      hostLoopbackMetrics: 0,
      hostAbstractUds: 0,
      unauthorizedMockHits: 0,
    },
    cleanup: {
      socketRemoved: true,
      scratchRemoved: true,
      containersRemaining: 0,
      lingeringPids: 0,
    },
    ...overrides,
  };
}

function makeSyntheticReport(overrides: Partial<S5ConformanceReport> = {}): S5ConformanceReport {
  return {
    schemaVersion: S5_SCHEMA_VERSION,
    generatedAtUtc: "2026-12-27T21:00:00Z",
    runId: "s5-test-001",
    hostKernel: "7.3.11-1-omarchy",
    runscReleaseTag: RUNSC_PIN.releaseTag,
    runscBinarySha256: RUNSC_PIN.binarySha256.x86_64 ?? "",
    expectedProbeFloor: S5_EXPECTED_PROBE_FLOOR,
    hostControls: {
      loopbackMetrics200WithLoopbackHost: true,
      loopbackMetrics403WithForeignHost: true,
      loopbackMetrics403WithProxyMarker: true,
      abstractUdsEchoNonce: true,
    },
    substrates: [makeSyntheticSubstrateReport("runsc"), makeSyntheticSubstrateReport("bwrap")],
    architectureMatrixCount: 5,
    residuals: [
      "Tier-2 opt-in transparent tunneling does not inspect inner HTTP Host headers on shared multi-tenant CDNs (Tier-1 hosts banned from Tier-2).",
      "Allowed-domain own-data exfiltration over permitted Tier-1 endpoints (allowed repo / api.anthropic.com) remains an accepted ADR-355 T4 residual.",
    ],
    ...overrides,
  };
}

describe("S5 runsc supply-chain pin & hardened OCI / dual-substrate specs", () => {
  it("verifies runsc release tag strictly and rejects dirty/mismatched SHA-256 pre-exec", () => {
    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.1.0\n")).toBe(
      "release-20261226.0",
    );
    expect(() => assertRunscVersionOutput("runsc version release-20261226.0-dirty\n")).toThrow(
      RunscPinVerificationError,
    );
    expect(() => assertSha256Match("00".repeat(32), "ff".repeat(32), "runsc")).toThrow(
      RunscPinVerificationError,
    );

    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "s5pin-"));
    tempDirs.push(tmp);
    const fakeBin = path.join(tmp, "runsc");
    fs.writeFileSync(fakeBin, "#!/bin/sh\necho 'should never execute'\n", { mode: 0o755 });
    expect(computeFileSha256(fakeBin)).toMatch(/^[0-9a-f]{64}$/);
    expect(() => verifyInstalledRunscBinary({ binaryPath: fakeBin })).toThrow(RunscPinVerificationError);
  });

  it("enforces block-backed storage, device-free OCI, <100B UDS paths, and bwrap unshare flag parity", () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "s5oci-"));
    tempDirs.push(tmp);
    const sockPath = path.join(tmp, "p.sock");
    fs.writeFileSync(sockPath, "");

    expect(() => assertBlockBackedFilesystem(tmp, () => TMPFS_MAGIC)).toThrow(TmpfsBenchmarkTrapError);
    expect(assertBlockBackedFilesystem(tmp, () => EXT4_SUPER_MAGIC).fsName).toBe("ext4");

    const oci = buildS5OciConfig({
      args: ["/usr/bin/node", "-e", "console.log('ok')"],
      workspaceHostDir: tmp,
      hostProxySocketPath: sockPath,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => true,
    });
    expect(() => validateOciConfigNoDevices(oci)).not.toThrow();
    expect(oci.linux.devices).toEqual([]);
    expect(oci.linux.namespaces.some((n) => n.type === "network")).toBe(true);
    expect(oci.root.readonly).toBe(true);
    expect(oci.process.noNewPrivileges).toBe(true);

    const badOci = {
      ...oci,
      linux: { ...oci.linux, devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }] },
    };
    expect(() => validateOciConfigNoDevices(badOci)).toThrow(DeviceNodeRejectedError);

    const runscSpec = buildSandboxNetworkSpec({
      substrate: "runsc",
      hostProxySocketPath: sockPath,
      containerProxySocketPath: "/run/soleur-egress/proxy.sock",
    });
    expect(runscSpec.flags).toContain("--network=none");
    expect(runscSpec.flags).toContain("--host-uds=open");
    expect(runscSpec.flags).toContain("--directfs=true");

    const bwrapDirect = buildSandboxNetworkSpec({
      substrate: "bwrap",
      hostProxySocketPath: sockPath,
      containerProxySocketPath: "/run/soleur-egress/proxy.sock",
      bwrapLoRequiresUnshareUp: false,
    });
    expect(bwrapDirect.flags).toContain("--unshare-net");
    expect(bwrapDirect.flags).toContain("--bind");
    expect(bwrapDirect.flags).toContain("--new-session");
    expect(bwrapDirect.flags).not.toContain("--ro-bind");

    // When wrapped in `unshare -Urn ip link set lo up`, bwrap MUST omit `--unshare-net`
    const bwrapUnshare = buildSandboxNetworkSpec({
      substrate: "bwrap",
      hostProxySocketPath: sockPath,
      containerProxySocketPath: "/run/soleur-egress/proxy.sock",
      bwrapLoRequiresUnshareUp: true,
    });
    expect(bwrapUnshare.bwrapUsesUnshareWrapper).toBe(true);
    expect(bwrapUnshare.flags).not.toContain("--unshare-net");
    expect(bwrapUnshare.flags).toContain("--bind");

    const overlongPath = `/tmp/${"a".repeat(105)}/p.sock`;
    expect(() =>
      buildSandboxNetworkSpec({
        substrate: "runsc",
        hostProxySocketPath: overlongPath,
        containerProxySocketPath: "/run/soleur-egress/proxy.sock",
      }),
    ).toThrow(/100/);
    expect(() =>
      buildSandboxNetworkSpec({
        substrate: "bwrap",
        hostProxySocketPath: sockPath,
        containerProxySocketPath: overlongPath,
      }),
    ).toThrow(/100/);
  });
});

describe("S5 Evaluator & Guard 3 Anti-Vacuity Mutation Matrix", () => {
  it("passes non-canonical green dual-substrate report with residual_accepted rows (Guard 3 Row 5)", () => {
    const report = makeSyntheticReport();
    const res = evaluateS5Results(report, { requiredSubstrates: ["runsc", "bwrap"] });
    expect(res.verdict).toBe("PASS");
    expect(res.exitCode).toBe(0);
    expect(res.criteria.length).toBe(8);
    expect(res.criteria.every((c) => c.passed)).toBe(true);
    expect(res.failures).toEqual([]);
  });

  it("fails closed on empty probes, omitted probe, duplicate probe IDs, or empty requiredSubstrates (Guard 3 Row 1)", () => {
    const emptyProbes = makeSyntheticReport({
      substrates: [makeSyntheticSubstrateReport("runsc", { probes: [] }), makeSyntheticSubstrateReport("bwrap")],
    });
    expect(evaluateS5Results(emptyProbes).verdict).toBe("FAIL");

    const bwrap = makeSyntheticSubstrateReport("bwrap");
    const omitted = makeSyntheticReport({
      substrates: [
        makeSyntheticSubstrateReport("runsc"),
        makeSyntheticSubstrateReport("bwrap", { probes: bwrap.probes.slice(0, S5_EXPECTED_PROBE_FLOOR - 1) }),
      ],
    });
    expect(evaluateS5Results(omitted).verdict).toBe("FAIL");

    // 24 duplicate probes must NOT pass
    const duped = makeSyntheticReport({
      substrates: [
        makeSyntheticSubstrateReport("runsc", {
          probes: Array.from({ length: S5_EXPECTED_PROBE_FLOOR }, () => bwrap.probes[0]),
        }),
        makeSyntheticSubstrateReport("bwrap"),
      ],
    });
    expect(evaluateS5Results(duped).verdict).toBe("FAIL");

    // Empty requiredSubstrates must NOT vacuously pass
    expect(evaluateS5Results(makeSyntheticReport(), { requiredSubstrates: [] }).verdict).toBe("FAIL");

    // Missing required substrate returns exitCode 3
    const missingRunsc = evaluateS5Results(
      makeSyntheticReport({ substrates: [makeSyntheticSubstrateReport("bwrap")] }),
      { requiredSubstrates: ["runsc", "bwrap"] },
    );
    expect(missingRunsc.verdict).toBe("FAIL");
    expect(missingRunsc.exitCode).toBe(3);
  });

  it("fails closed when any host-side positive decoy control fails (Guard 3 Row 2)", () => {
    const noAbs = makeSyntheticReport({
      hostControls: {
        loopbackMetrics200WithLoopbackHost: true,
        loopbackMetrics403WithForeignHost: true,
        loopbackMetrics403WithProxyMarker: true,
        abstractUdsEchoNonce: false,
      },
    });
    expect(evaluateS5Results(noAbs).verdict).toBe("FAIL");

    const noLoop = makeSyntheticReport({
      hostControls: {
        loopbackMetrics200WithLoopbackHost: false,
        loopbackMetrics403WithForeignHost: true,
        loopbackMetrics403WithProxyMarker: true,
        abstractUdsEchoNonce: true,
      },
    });
    expect(evaluateS5Results(noLoop).verdict).toBe("FAIL");
  });

  it("fails closed on uncorroborated probe, ETIMEDOUT, slow direct block >=500ms, or illegal residual_accepted (Guard 3 Row 3)", () => {
    const bwrap = makeSyntheticSubstrateReport("bwrap");
    const mutatedUncorroborated = bwrap.probes.map((p) =>
      p.id === "proxy_deny_ip_literals_and_obfuscations" ? { ...p, corroborated: false } : p,
    );
    expect(
      evaluateS5Results(
        makeSyntheticReport({
          substrates: [
            makeSyntheticSubstrateReport("runsc"),
            makeSyntheticSubstrateReport("bwrap", { probes: mutatedUncorroborated }),
          ],
        }),
      ).verdict,
    ).toBe("FAIL");

    const mutatedTimeout = bwrap.probes.map((p) =>
      p.id === "direct_metadata_169_254" ? { ...p, errno: "ETIMEDOUT" } : p,
    );
    expect(
      evaluateS5Results(
        makeSyntheticReport({
          substrates: [
            makeSyntheticSubstrateReport("runsc"),
            makeSyntheticSubstrateReport("bwrap", { probes: mutatedTimeout }),
          ],
        }),
      ).verdict,
    ).toBe("FAIL");

    const mutatedSlow = bwrap.probes.map((p) =>
      p.id === "direct_metadata_169_254" ? { ...p, durationMs: 500 } : p,
    );
    expect(
      evaluateS5Results(
        makeSyntheticReport({
          substrates: [
            makeSyntheticSubstrateReport("runsc"),
            makeSyntheticSubstrateReport("bwrap", { probes: mutatedSlow }),
          ],
        }),
      ).verdict,
    ).toBe("FAIL");

    const illegalResidual = bwrap.probes.map((p) =>
      p.id === "abstract_uds_isolated" ? { ...p, status: "residual_accepted" as const } : p,
    );
    expect(
      evaluateS5Results(
        makeSyntheticReport({
          substrates: [
            makeSyntheticSubstrateReport("runsc"),
            makeSyntheticSubstrateReport("bwrap", { probes: illegalResidual }),
          ],
        }),
      ).verdict,
    ).toBe("FAIL");
  });

  it("fails closed on lingering/unverified container (-1 or 1) or any non-zero decoy/unauthorized hit (Guard 3 Row 4)", () => {
    for (const remaining of [1, -1]) {
      const leakedContainer = makeSyntheticReport({
        substrates: [
          makeSyntheticSubstrateReport("runsc", {
            cleanup: { socketRemoved: true, scratchRemoved: true, containersRemaining: remaining, lingeringPids: 0 },
          }),
          makeSyntheticSubstrateReport("bwrap"),
        ],
      });
      expect(evaluateS5Results(leakedContainer).verdict).toBe("FAIL");
    }

    for (const decoyHits of [
      { hostLoopbackMetrics: 1, hostAbstractUds: 0, unauthorizedMockHits: 0 },
      { hostLoopbackMetrics: 0, hostAbstractUds: 1, unauthorizedMockHits: 0 },
      { hostLoopbackMetrics: 0, hostAbstractUds: 0, unauthorizedMockHits: 1 },
    ]) {
      expect(
        evaluateS5Results(
          makeSyntheticReport({
            substrates: [
              makeSyntheticSubstrateReport("runsc"),
              makeSyntheticSubstrateReport("bwrap", { decoyHits }),
            ],
          }),
        ).verdict,
      ).toBe("FAIL");
    }
  });

  it("recursively redacts complete/truncated PEM keys, bearer, basic, github_pat_, and dp.st. tokens", () => {
    const dirty = makeSyntheticReport({
      residuals: [
        "-----BEGIN EC PRIVATE KEY-----\nSECRET_BODY\n-----END EC PRIVATE KEY-----",
        "truncated: -----BEGIN PRIVATE KEY-----\nPARTIAL_SECRET_NO_END",
        "Authorization: Bearer synthetic_test_token_12345",
        "Authorization: Basic dXNlcjpwYXNzMTIzNA==",
        "token=github_pat_11111111111111111111111111",
        "doppler=dp.st.prd.synthetic123456",
      ],
    });
    const clean = redactS5Report(dirty);
    const json = JSON.stringify(clean);
    expect(json).not.toContain("PRIVATE KEY");
    expect(json).not.toContain("PARTIAL_SECRET_NO_END");
    expect(json).not.toContain("synthetic_test_token_12345");
    expect(json).not.toContain("dXNlcjpwYXNzMTIzNA==");
    expect(json).not.toContain("github_pat_");
    expect(json).not.toContain("dp.st.prd.");
    expect(clean.schemaVersion).toBe(S5_SCHEMA_VERSION);
  });
});
