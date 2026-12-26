import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  EXACT_IMAGE_PROBE_SCHEMA_VERSION,
  REQUIRED_GAP_IDS,
  buildDockerExecArgs,
  buildDockerRunArgs,
  buildExactImageProbeReport,
  classifyProbeResult,
  findAllowedSeccompSyscalls,
  isSafeImageRef,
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
      stderr: "/tmp/t-b/secret.txt: No such file or directory",
      expectedSignature: "/tmp/t-b/secret.txt: No such file or directory",
      positiveControlPassed: true,
      detail: "sibling tenant workspace absent inside mountns",
    }),
    G3: classifyProbeResult({
      id: "G3",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "BROKER_UDS_OK",
      stderr: "",
      expectedSignature: "BROKER_UDS_OK",
      positiveControlPassed: true,
      detail: "soleur-broker UID 1002 UDS accessible to UID 1001; SO_PEERCRED absent in sidecar",
    }),
    G4: classifyProbeResult({
      id: "G4",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "ECONNREFUSED",
      expectedSignature: "ECONNREFUSED",
      positiveControlPassed: true,
      detail: "loopback unreachable under --unshare-net; positive control reached 127.0.0.1",
    }),
    G5: classifyProbeResult({
      id: "G5",
      mode: "affirmative",
      exitCode: 0,
      stdout: "opencode run --standalone",
      stderr: "",
      expectedSignature: "--standalone",
      positiveControlPassed: true,
      detail: "opencode v2.5.1 CLI and packed plugin verified",
    }),
    G6: classifyProbeResult({
      id: "G6",
      mode: "refusal",
      exitCode: 1,
      stdout: "",
      stderr: "unshare: unshare failed: Operation not permitted",
      expectedSignature: "Operation not permitted",
      positiveControlPassed: true,
      detail: "nested userns denied with EPERM under shim seccomp BPF",
    }),
    G7: classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "G7_DATADIR_WRITABLE",
      stderr: "",
      expectedSignature: "G7_DATADIR_WRITABLE",
      positiveControlPassed: true,
      detail: "roots.dataDir writable and seccomp-bwrap.json allows ptrace/process_vm_readv",
    }),
  };

  return REQUIRED_GAP_IDS.map((id) => overrides[id] ?? defaults[id]);
}

describe("opencode-exact-image-probe (Guard 2 anti-vacuity & report contract)", () => {
  it("exports schema version and all 7 required gap IDs", () => {
    expect(EXACT_IMAGE_PROBE_SCHEMA_VERSION).toBe("opencode.exact-image-probe.v1");
    expect(REQUIRED_GAP_IDS).toEqual(["G1", "G2", "G3", "G4", "G5", "G6", "G7"]);
  });

  it("Guard 2 Row 1: refuses bare non-zero setup error, exitCode 0, null exitCode, empty signature, and unknown mode", () => {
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
    expect(classifyProbeResult(input)).toMatchObject({ status: "fail", reason: "missing_refusal_signature" });

    expect(
      classifyProbeResult({ ...input, exitCode: 0, stderr: "Operation not permitted" }),
    ).toMatchObject({ status: "fail", reason: "refusal_exited_zero" });

    expect(
      classifyProbeResult({ ...input, exitCode: null, stderr: "Operation not permitted" }),
    ).toMatchObject({ status: "fail", reason: "missing_exit_code" });

    expect(
      classifyProbeResult({ ...input, expectedSignature: "" }),
    ).toMatchObject({ status: "fail", reason: "missing_refusal_signature" });

    expect(
      classifyProbeResult({
        ...input,
        mode: "typo_mode" as unknown as ExactImageProbeInput["mode"],
        stderr: "Operation not permitted",
      }),
    ).toMatchObject({ status: "fail", reason: "unknown_mode" });
  });

  it("Guard 2 Row 2: refuses expected_gap when positive control fails, exitCode is null, or signature missing", () => {
    const failedControl = classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 0,
      stdout: "G7_DATADIR_WRITABLE",
      stderr: "",
      expectedSignature: "G7_DATADIR_WRITABLE",
      positiveControlPassed: false,
      detail: "control broken",
    });
    expect(failedControl).toMatchObject({ status: "fail", reason: "positive_control_failed" });

    const nullExit = classifyProbeResult({
      id: "G1",
      mode: "expected_gap",
      exitCode: null,
      stdout: "",
      stderr: "Bun v1.4.4",
      expectedSignature: "Bun v",
      positiveControlPassed: true,
      detail: "killed by host timeout",
    });
    expect(nullExit).toMatchObject({ status: "fail", reason: "missing_exit_code" });

    const setupError = classifyProbeResult({
      id: "G7",
      mode: "expected_gap",
      exitCode: 127,
      stdout: "",
      stderr: "ENOENT: command not found",
      expectedSignature: "G7_DATADIR_WRITABLE",
      positiveControlPassed: true,
      detail: "binary missing",
    });
    expect(setupError).toMatchObject({ status: "fail", reason: "missing_gap_signature" });
  });

  it("Guard 2 Row 2b: refuses affirmative G5 probe on non-zero exit or missing signature", () => {
    expect(
      classifyProbeResult({
        id: "G5",
        mode: "affirmative",
        exitCode: 1,
        stdout: "",
        stderr: "invalid config",
        expectedSignature: "--standalone",
        positiveControlPassed: true,
        detail: "affirmative probe failed",
      }),
    ).toMatchObject({ status: "fail", reason: "affirmative_nonzero_exit" });

    expect(
      classifyProbeResult({
        id: "G5",
        mode: "affirmative",
        exitCode: 0,
        stdout: "opencode run",
        stderr: "",
        expectedSignature: "--standalone",
        positiveControlPassed: true,
        detail: "missing flag",
      }),
    ).toMatchObject({ status: "fail", reason: "missing_affirmative_signature" });
  });

  it("Guard 2 Row 3: rejects report missing G7, duplicate gaps, or unknown headSha", () => {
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

    const unknownHead = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:0000000000000000000000000000000000000000000000000000000000000000",
      headSha: "unknown",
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
    expect(unknownHead.schemaValid).toBe(false);
    expect(unknownHead.exitCode).toBe(1);
  });

  it("Guard 2 Row 4 (must-PASS non-canonical): accepts honest expected_gap on G3/G7 and qualifies isolation only when zero gaps + soleur-bwrap", () => {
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

    const fullyQualified = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:1111111111111111111111111111111111111111111111111111111111111111",
      headSha: "abcdef123456",
      hostPosture: {
        kernel: "Linux 7.3.10-test",
        bwrapVersion: "bubblewrap 0.11.0",
        opencodeVersion: "2.5.1",
        apparmorPosture: "soleur-bwrap",
        yamaPtraceScope: "1",
        seccompProfile: "apps/web-platform/infra/seccomp-bwrap.json",
      },
      probes: makeCompliantProbes({
        G3: classifyProbeResult({
          id: "G3",
          mode: "refusal",
          exitCode: 1,
          stdout: "",
          stderr: "PEERCRED_DENIED",
          expectedSignature: "PEERCRED_DENIED",
          positiveControlPassed: true,
          detail: "peercred enforced",
        }),
        G7: classifyProbeResult({
          id: "G7",
          mode: "refusal",
          exitCode: 1,
          stdout: "",
          stderr: "EPERM",
          expectedSignature: "EPERM",
          positiveControlPassed: true,
          detail: "ptrace denied",
        }),
      }),
    });
    expect(fullyQualified.isolationQualified).toBe(true);
    expect(fullyQualified.exitCode).toBe(0);
  });

  it("Guard 2 Row 5: builds hardened docker run/exec args, validates imageRef, and inspects seccomp-bwrap.json", () => {
    expect(isSafeImageRef("--privileged")).toBe(false);
    expect(() =>
      buildDockerRunArgs({
        containerName: "opencode-probe-test-123",
        imageRef: "--privileged",
        seccompPath: "/abs/seccomp-bwrap.json",
      }),
    ).toThrow(/Unsafe imageRef/);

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
      env: { OPENCODE_DISABLE_MODELS_FETCH: "1" },
      command: ["id", "-u"],
    });
    expect(execArgs).toEqual([
      "exec",
      "-u",
      "1002:1002",
      "-e",
      "OPENCODE_DISABLE_MODELS_FETCH=1",
      "opencode-probe-test-123",
      "id",
      "-u",
    ]);

    const seccompPath = path.join(__dirname, "..", "infra", "seccomp-bwrap.json");
    const allowed = findAllowedSeccompSyscalls(seccompPath, ["ptrace", "process_vm_readv"]);
    expect(allowed).toEqual(["ptrace", "process_vm_readv"]);
  });

  it("renders deterministic markdown table with escaped newlines, backticks, and pipes", () => {
    const probes = makeCompliantProbes({
      G1: classifyProbeResult({
        id: "G1",
        mode: "expected_gap",
        exitCode: 134,
        stdout: "",
        stderr: "Bun v1.4.4\nLinux Kernel | glibc",
        expectedSignature: "Bun v",
        positiveControlPassed: true,
        detail: "line1\nline2 | pipe",
      }),
    });
    const report = buildExactImageProbeReport({
      imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
      imageDigest: "sha256:2222222222222222222222222222222222222222222222222222222222222222",
      headSha: "abcdef123456",
      hostPosture: {
        kernel: "Linux 7.3.10`test\nextra",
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
    expect(md).toContain("`Linux 7.3.10'test extra`");
    expect(md).toContain("| `G1` |");
    expect(md).toContain("line1 line2 \\| pipe");
    expect(md).toContain("| `G7` |");
    expect(md).toContain("unavailable_local_host");
    expect(md).toContain("isolationQualified: false");
  });
});
