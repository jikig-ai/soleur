import { describe, expect, it } from "vitest";
import {
  EXACT_IMAGE_PROBE_SCHEMA_VERSION,
  REQUIRED_GAP_IDS,
  buildDockerExecArgs,
  buildDockerRunArgs,
  buildExactImageProbeReport,
  classifyProbeResult,
  renderExactImageProbeMarkdown,
  type ExactImageProbeInput,
  type ExactImageProbeResult,
} from "../scripts/opencode-exact-image-probe.mjs";

function makeCompliantProbes(
  overrides: Partial<Record<(typeof REQUIRED_GAP_IDS)[number], ExactImageProbeResult>> = {},
): ExactImageProbeResult[] {
  const defaults: Record<(typeof REQUIRED_GAP_IDS)[number], ExactImageProbeResult> = {
    G1: classifyProbeResult({
      id: "G1",
      mode: "affirmative",
      exitCode: 0,
      stdout: "opencode 2.5.1",
      stderr: "",
      expectedSignature: "2.5.1",
      positiveControlPassed: true,
      detail: "opencode binary runs under single-level bwrap",
    }),
    G2: classifyProbeResult({
      id: "G2",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "No such file or directory",
      expectedSignature: "No such file or directory",
      positiveControlPassed: true,
      detail: "sibling tenant workspace absent inside mountns",
    }),
    G3: classifyProbeResult({
      id: "G3",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "uds-connected-uid-1001-no-peercred-check",
      stderr: "",
      expectedSignature: "uds-connected-uid-1001",
      positiveControlPassed: true,
      detail: "soleur-broker UID 1002 UDS accessible to UID 1001; SO_PEERCRED absent in sidecar",
    }),
    G4: classifyProbeResult({
      id: "G4",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "ENETUNREACH",
      expectedSignature: "ENETUNREACH",
      positiveControlPassed: true,
      detail: "loopback unreachable under --unshare-net; positive control reached 127.0.0.1",
    }),
    G5: classifyProbeResult({
      id: "G5",
      mode: "affirmative",
      exitCode: 0,
      stdout: "config-probed",
      stderr: "",
      expectedSignature: "config-probed",
      positiveControlPassed: true,
      detail: "opencode v2.5.1 config and plugin loading probed",
    }),
    G6: classifyProbeResult({
      id: "G6",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "bwrap: setting up uid map: Operation not permitted",
      expectedSignature: "Operation not permitted",
      positiveControlPassed: true,
      detail: "nested userns denied with EPERM under shim seccomp BPF",
    }),
    G7: classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "datadir-writable-and-ptrace-allowed",
      stderr: "",
      expectedSignature: "datadir-writable",
      positiveControlPassed: true,
      detail: "roots.dataDir writable and ptrace/process_vm_readv allowed in seccomp-bwrap.json",
    }),
  };

  return REQUIRED_GAP_IDS.map((id) => overrides[id] ?? defaults[id]);
}

describe("opencode-exact-image-probe (Guard 2 anti-vacuity & report contract)", () => {
  it("exports schema version and all 7 required gap IDs", () => {
    expect(EXACT_IMAGE_PROBE_SCHEMA_VERSION).toBe("opencode.exact-image-probe.v1");
    expect(REQUIRED_GAP_IDS).toEqual(["G1", "G2", "G3", "G4", "G5", "G6", "G7"]);
  });

  it("Guard 2 Row 1: refuses bare non-zero setup error without expected refusal signature", () => {
    const input: ExactImageProbeInput = {
      id: "G6",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "bwrap: execvp failed: No such file or directory",
      expectedSignature: "Operation not permitted",
      positiveControlPassed: true,
      detail: "simulated setup error",
    };
    const res = classifyProbeResult(input);
    expect(res.status).toBe("fail");
    expect(res.reason).toBe("missing_refusal_signature");
  });

  it("Guard 2 Row 2: refuses expected_gap when positive control fails or setup errored", () => {
    const failedControl = classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "datadir-writable",
      stderr: "",
      expectedSignature: "datadir-writable",
      positiveControlPassed: false,
      detail: "control broken",
    });
    expect(failedControl.status).toBe("fail");
    expect(failedControl.reason).toBe("positive_control_failed");

    const setupError = classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 127,
      stdout: "",
      stderr: "ENOENT: command not found",
      expectedSignature: "datadir-writable",
      positiveControlPassed: true,
      detail: "binary missing",
    });
    expect(setupError.status).toBe("fail");
    expect(setupError.reason).toBe("missing_gap_signature");
  });

  it("Guard 2 Row 2b: refuses affirmative G5 probe on non-zero exit or missing signature", () => {
    const failedAffirmative = classifyProbeResult({
      id: "G5",
      mode: "affirmative",
      exitCode: 1,
      stdout: "",
      stderr: "invalid config",
      expectedSignature: "config-probed",
      positiveControlPassed: true,
      detail: "affirmative probe failed",
    });
    expect(failedAffirmative.status).toBe("fail");
    expect(failedAffirmative.reason).toBe("affirmative_nonzero_exit");
  });

  it("Guard 2 Row 3: rejects report missing G7 after compliant G1-G6 entries", () => {
    const partial = makeCompliantProbes().filter((p) => p.id !== "G7");
    const report = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:0000000000000000000000000000000000000000000000000000000000000000",
      headSha: "abcdef123456",
      hostPosture: {
        kernel: "Linux 7.3.10-test",
        bwrapVersion: "bubblewrap 0.11.0",
        opencodeVersion: "2.5.1",
        apparmorPosture: "unavailable_local_host",
        yamaPtraceScope: "1",
        seccompProfile: "apps/web-platform/infra/seccomp-bwrap.json",
      },
      probes: partial,
    });
    expect(report.allGapsAccounted).toBe(false);
    expect(report.missingGaps).toEqual(["G7"]);
    expect(report.exitCode).toBe(1);
  });

  it("Guard 2 Row 4 (must-PASS non-canonical): accepts honest expected_gap on G3/G7 with exitCode 0 and isolationQualified false", () => {
    const report = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:1111111111111111111111111111111111111111111111111111111111111111",
      headSha: "abcdef123456",
      hostPosture: {
        kernel: "Linux 7.3.10-test",
        bwrapVersion: "bubblewrap 0.11.0",
        opencodeVersion: "2.5.1",
        apparmorPosture: "unavailable_local_host",
        yamaPtraceScope: "1",
        seccompProfile: "apps/web-platform/infra/seccomp-bwrap.json",
      },
      probes: makeCompliantProbes(),
    });
    expect(report.schemaValid).toBe(true);
    expect(report.allGapsAccounted).toBe(true);
    expect(report.unexpectedFails).toBe(0);
    expect(report.expectedGaps).toEqual(["G3", "G7"]);
    expect(report.isolationQualified).toBe(false);
    expect(report.exitCode).toBe(0);
  });

  it("Guard 2 Row 5: builds hardened docker run/exec args with --network=none, seccomp, and stripped env", () => {
    const runArgs = buildDockerRunArgs({
      containerName: "opencode-probe-test-123",
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      seccompPath: "/abs/seccomp-bwrap.json",
    });
    expect(runArgs).toContain("--network=none");
    expect(runArgs).toContain("--init");
    expect(runArgs).toContain("seccomp=/abs/seccomp-bwrap.json");
    expect(runArgs).toContain("1001:1001");
    expect(runArgs).toContain("core=0");

    const execArgs = buildDockerExecArgs({
      containerName: "opencode-probe-test-123",
      user: "1002:1002",
      command: ["id", "-u"],
    });
    expect(execArgs).toEqual([
      "exec",
      "-u",
      "1002:1002",
      "opencode-probe-test-123",
      "id",
      "-u",
    ]);
  });

  it("renders deterministic markdown table from probe report without manual transcription", () => {
    const probes = makeCompliantProbes({
      G1: classifyProbeResult({
        id: "G1",
        mode: "expected_gap",
        exitCode: 134,
        stdout: "tmpfs_proc_exec_failed",
        stderr: "Bun v1.4.4\nLinux Kernel | glibc",
        expectedSignature: "tmpfs_proc_exec_failed",
        positiveControlPassed: true,
        detail: "line1\nline2 | pipe",
      }),
    });
    const report = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:2222222222222222222222222222222222222222222222222222222222222222",
      headSha: "abcdef123456",
      hostPosture: {
        kernel: "Linux 7.3.10-test",
        bwrapVersion: "bubblewrap 0.11.0",
        opencodeVersion: "2.5.1",
        apparmorPosture: "unavailable_local_host",
        yamaPtraceScope: "1",
        seccompProfile: "apps/web-platform/infra/seccomp-bwrap.json",
      },
      probes,
    });
    const md = renderExactImageProbeMarkdown(report);
    expect(md).toContain("opencode.exact-image-probe.v1");
    expect(md).toContain("| `G1` |");
    expect(md).toContain("line1 line2 \\| pipe");
    expect(md).toContain("| `G7` |");
    expect(md).toContain("unavailable_local_host");
    expect(md).toContain("isolationQualified: false");
  });
});
