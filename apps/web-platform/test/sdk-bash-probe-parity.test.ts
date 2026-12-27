// #10453 — the deploy-time SDK Bash smoke's probe (infra/lib/sdk-bash-probe.mjs) runs inside the production image, which
// has no TypeScript sources, so it carries a LITERAL sandbox config and a literal seccomp-selector path. This suite pins
// both to what the production builders emit, and unit-tests the probe's own verdict function.
//
// Guard 4 of the plan (knowledge-base/project/plans/archive/20261019-203025-2026-10-19-fix-sandbox-incident-followups-plan.md):
//   (a) smokeSandboxConfig() deep-equals buildAgentSandboxConfig() for the no-egress shape; a failure prints the diff and
//       the exact line to change in the probe, so the test is a prompt rather than a puzzle;
//   (b) the BASE selector path stays pinned to today's value (the shim default), and the smoke tuple runs with the
//       unixdeny selector, equal to what buildAgentEnv emits for a no-egress session with the runtime flag ON (so a variant
//       that breaks Bash start is reported on the deploy that carries it, BEFORE the flag is ever turned on);
//   (c) the verdict table classifies every known outcome, including "Bash dispatched but no nonce" and "dispatched and hung".
//
// The egress shape is exercised pre-merge by the real-SDK egress arm (sandbox-wrapped-command-runtime.test.ts), not by the
// deploy smoke (recorded as out of scope in the plan).

import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

import { buildAgentEnv } from "@/server/agent-env";
import {
  buildAgentSandboxConfig,
  peerMessagingSocketDirs,
  probeAgentSandboxHardening,
  sessionTranscriptDirs,
} from "@/server/agent-runner-sandbox-config";
import { AGENT_SESSION_TMP_ROOT } from "@/server/agent-session-tmp";
import * as probe from "../infra/lib/sdk-bash-probe.mjs";
import { USERNS_DENY_ARGV } from "../scripts/sandbox-canary.mjs";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PROBE_REL = "apps/web-platform/infra/lib/sdk-bash-probe.mjs";
const read = (...p: string[]): string => readFileSync(join(APP_ROOT, ...p), "utf8");

// ---- (a) config parity --------------------------------------------------------------------------------------------

/** Every leaf path at which two JSON-ish values differ (arrays compare by index: deny-list order is the builder's). */
function diffPaths(a: unknown, b: unknown, path = "$"): string[] {
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b)) return [`${path}: probe=${JSON.stringify(a)} builder=${JSON.stringify(b)}`];
    const out: string[] = [];
    for (let i = 0; i < Math.max(a.length, b.length); i++) out.push(...diffPaths(a[i], b[i], `${path}[${i}]`));
    return out;
  }
  if (a && b && typeof a === "object" && typeof b === "object") {
    const keys = new Set([...Object.keys(a as object), ...Object.keys(b as object)]);
    return [...keys].flatMap((k) => diffPaths((a as Record<string, unknown>)[k], (b as Record<string, unknown>)[k], `${path}.${k}`));
  }
  return Object.is(a, b) ? [] : [`${path}: probe=${JSON.stringify(a)} builder=${JSON.stringify(b)}`];
}

function parityMessage(diffs: string[]): string {
  return (
    `${PROBE_REL} smokeSandboxConfig() has drifted from buildAgentSandboxConfig() (server/agent-runner-sandbox-config.ts):\n  ` +
    `${diffs.join("\n  ")}\nFIX: edit the literal returned by smokeSandboxConfig() in ${PROBE_REL} so each path above equals the ` +
    "builder value, keeping the builder's order for arrays. The probe is plain ESM baked into the image; it cannot import the builder."
  );
}

describe("the smoke probe's literal sandbox config tracks buildAgentSandboxConfig (no-egress shape)", () => {
  let home: string;
  let workspace: string;
  const savedEnvNames = ["HOME", "WORKSPACES_ROOT", "WORKTREE_ROOT", "C4_RENDER_STAGING_ROOT", "EGRESS_TOKEN_DIR", "XDG_RUNTIME_DIR", "CLAUDE_CODE_TMPDIR", "TMPDIR", "CLAUDE_CONFIG_DIR", "GOOGLE_APPLICATION_CREDENTIALS"];

  beforeAll(() => {
    home = realpathSync(mkdtempSync(join(tmpdir(), "sdk-probe-parity-home-")));
    workspace = join(home, "scratch-workspace");
    mkdirSync(workspace, { recursive: true });
    // The container env the probe models: a real HOME and none of the overrides the builder consults.
    for (const n of savedEnvNames) vi.stubEnv(n, undefined as unknown as string);
    vi.stubEnv("HOME", home);
  });
  afterAll(() => {
    vi.unstubAllEnvs();
    rmSync(home, { recursive: true, force: true });
  });

  const probeConfig = () => probe.smokeSandboxConfig({ workspace, uid: process.getuid!(), home });

  it("deep-equals the builder output, printing the diff and the exact fix on drift", () => {
    const builder = buildAgentSandboxConfig(workspace);
    const diffs = diffPaths(probeConfig(), builder);
    expect(diffs, parityMessage(diffs)).toEqual([]);
  });

  it("the masked dirs equal the production derivations for this container env (uid and HOME)", () => {
    const uid = process.getuid!();
    expect(probe.maskedDirs(uid, home)).toEqual(["/tmp/cc-socks", `/tmp/cc-socks-${uid}`, `${home}/.claude/projects`]);
    const builder = buildAgentSandboxConfig(workspace) as { filesystem: { denyRead: string[] } };
    expect(builder.filesystem.denyRead).toEqual(expect.arrayContaining(probe.maskedDirs(uid, home)));
  });

  // Guard 2 (#10455 PR-B): the set the runtime probe CREATES equals, as a SET, the set the production builder pre-creates under the
  // default container env. Built from the builder's own helpers, called directly (no exported chokepoint); equality, not arrayContaining.
  const sameSet = (a: string[], b: string[]): boolean => a.length === new Set(a).size && b.length === new Set(b).size && a.length === b.length && a.every((x) => b.includes(x));
  const builderPrecreateSet = (uid: number, h: string): string[] => {
    // the controlled env: HOME fixed, every override unset
    const env = { HOME: h } as Record<string, string | undefined>;
    return [...new Set([...peerMessagingSocketDirs(env, uid), ...sessionTranscriptDirs(env), AGENT_SESSION_TMP_ROOT])];
  };

  it("Guard 2: precreateDirs(uid, home) equals the builder's pre-create set (exactly 4 members), for two different uids and HOMEs", () => {
    for (const [uid, h] of [[process.getuid!(), home], [4242, "/home/other"]] as const) {
      const builderSet = builderPrecreateSet(uid, h);
      expect(builderSet, "floor: the controlled-env derivation must yield exactly the 4 default dirs").toHaveLength(4);
      const probeSet = probe.precreateDirs(uid, h);
      expect([...probeSet].sort(), `probe=${JSON.stringify(probeSet)} builder=${JSON.stringify(builderSet)}`).toEqual([...builderSet].sort());
      expect(sameSet(probeSet, builderSet)).toBe(true);
    }
  });

  it("Guard 2: SESSION_TMP_ROOT is pinned to AGENT_SESSION_TMP_ROOT, and the builder's denyRead carries every member of the probe's create set", () => {
    expect(probe.SESSION_TMP_ROOT).toBe(AGENT_SESSION_TMP_ROOT);
    const uid = process.getuid!();
    const builder = buildAgentSandboxConfig(workspace) as { filesystem: { denyRead: string[] } };
    expect(builder.filesystem.denyRead).toEqual(expect.arrayContaining(probe.precreateDirs(uid, home)));
  });

  it("HARNESS control (Guard 2 row 7): the set comparison rejects a superset, a subset and a duplicate, so it is not arrayContaining", () => {
    const uid = process.getuid!();
    const builderSet = builderPrecreateSet(uid, home);
    expect(sameSet([...probe.precreateDirs(uid, home), "/tmp/extra"], builderSet)).toBe(false);
    expect(sameSet(probe.precreateDirs(uid, home).slice(1), builderSet)).toBe(false);
    expect(sameSet([...probe.precreateDirs(uid, home).slice(1), "/tmp/cc-socks"], [...builderSet.slice(1), builderSet[1]])).toBe(false);
    expect(sameSet(probe.precreateDirs(uid, home), builderSet)).toBe(true);
    // and the floor row's input: an empty derivation is not "equal to an empty probe set"
    expect(builderSet.length).toBeGreaterThan(0);
  });

  it("HARNESS must-PASS: a config differing from the canonical only by key order is still equal", () => {
    const canonical = probeConfig() as Record<string, unknown>;
    const reordered = Object.fromEntries(Object.entries(canonical).reverse());
    expect(diffPaths(reordered, buildAgentSandboxConfig(workspace))).toEqual([]);
  });

  it("HARNESS control: the diff helper does detect a drifted entry (the parity row above is not vacuous)", () => {
    const drifted = probeConfig() as { network: Record<string, unknown> };
    delete drifted.network.allowAllUnixSockets;
    expect(diffPaths(drifted, buildAgentSandboxConfig(workspace))).toEqual(["$.network.allowAllUnixSockets: probe=undefined builder=true"]);
  });
});

// ---- (b) selector pin ---------------------------------------------------------------------------------------------

describe("the smoke probe's seccomp selector path equals what the production env selects today", () => {
  it("is the base artifact: the shim default, the hardening self-probe default, the Dockerfile COPY", () => {
    const selected = probe.SMOKE_SELECTOR_PATHS.base;
    expect(selected).toBe("/app/infra/bwrap-userns-clone3-deny.bpf"); // today's value, never edited by the variant work
    const shim = read("infra", "bwrap-shim", "bwrap");
    expect(shim).toContain(`BPF=\${SOLEUR_BWRAP_SECCOMP_BPF:-${selected}}`);
    // The server-side default (what probeAgentSandboxHardening certifies when nothing overrides the selector).
    vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF", undefined as unknown as string);
    try {
      expect(probeAgentSandboxHardening({}).bpfPath).toBe(selected);
      // buildAgentEnv passes no override today: an absent ambient value stays absent, so the shim default (the base
      // artifact) is what every production session runs under.
      const env = buildAgentEnv({ value: "decoy", scheme: "api_key" }, undefined, { pluginPath: "/app/shared/plugins/soleur" });
      expect(env.SOLEUR_BWRAP_SECCOMP_BPF).toBeUndefined();
    } finally {
      vi.unstubAllEnvs();
    }
    const dockerfile = read("Dockerfile");
    expect(dockerfile).toContain(`COPY --from=builder /app/infra/bwrap-userns-clone3-deny.bpf .${selected.replace("/app", "")}`);
  });

  it("the smoke tuple runs with the unixdeny selector: equal to buildAgentEnv for a no-egress session with the flag ON, baked in the image, certified by the self-probe", () => {
    const selected = probe.smokeSelectorPath();
    expect(selected).toBe(probe.SMOKE_SELECTOR_PATHS.unixdeny);
    expect(selected).toBe("/app/infra/bwrap-userns-clone3-unixdeny.bpf");
    vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF", undefined as unknown as string);
    vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF_UNIXDENY", undefined as unknown as string);
    try {
      const env = buildAgentEnv({ value: "decoy", scheme: "api_key" }, undefined, {
        pluginPath: "/app/shared/plugins/soleur",
        sandboxUnixDeny: true,
      });
      expect(env.SOLEUR_BWRAP_SECCOMP_BPF).toBe(selected);
      // an EGRESS session with the flag ON does not get it
      const egress = buildAgentEnv({ value: "decoy", scheme: "api_key" }, undefined, {
        pluginPath: "/app/shared/plugins/soleur",
        ghToken: "ghs_decoy",
        sandboxUnixDeny: true,
      });
      expect(egress.SOLEUR_BWRAP_SECCOMP_BPF).toBeUndefined();
      expect(probeAgentSandboxHardening({}).unixdenyPath).toBe(selected);
    } finally {
      vi.unstubAllEnvs();
    }
    expect(read("Dockerfile")).toContain(
      `COPY --from=builder /app/infra/bwrap-userns-clone3-unixdeny.bpf .${selected.replace("/app", "")}`,
    );
    expect(read(".dockerignore")).toMatch(/^!infra\/bwrap-userns-clone3-unixdeny\.bpf$/m);
    expect(read("infra", "lib", "sdk-bash-probe.mjs")).toContain("smokeSelectorPath");
  });

  it("an ambient override reaches the SDK child through buildAgentEnv unchanged (the incident-time override the smoke must not mask)", () => {
    vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF", "/tmp/override.bpf");
    try {
      const env = buildAgentEnv({ value: "decoy", scheme: "api_key" }, undefined, { pluginPath: "/app/shared/plugins/soleur" });
      expect(env.SOLEUR_BWRAP_SECCOMP_BPF).toBe("/tmp/override.bpf");
    } finally {
      vi.unstubAllEnvs();
    }
  });
});

// ---- image bake + deploy wiring parity ----------------------------------------------------------------------------

describe("the probe is baked into the image and ci-deploy.sh execs the baked path", () => {
  const dockerfile = read("Dockerfile");
  const dockerignore = read(".dockerignore");
  const deploy = read("infra", "ci-deploy.sh");

  it("Dockerfile COPY, .dockerignore bang and the ci-deploy.sh default agree on /app/infra/lib/sdk-bash-probe.mjs", () => {
    expect(dockerfile).toMatch(/^COPY --from=builder \/app\/infra\/lib\/sdk-bash-probe\.mjs \.\/infra\/lib\/sdk-bash-probe\.mjs$/m);
    expect(dockerignore).toMatch(/^!infra\/lib\/sdk-bash-probe\.mjs$/m);
    expect(deploy).toContain('SDK_BASH_SMOKE_PROBE="${SDK_BASH_SMOKE_PROBE:-/app/infra/lib/sdk-bash-probe.mjs}"');
  });

  it("the dispatched marker: the probe prints it beside state.dispatched (smoke mode only) and the host's 124 arm reads the same literal", () => {
    const src = read("infra", "lib", "sdk-bash-probe.mjs");
    const MARKER = "SDK_BASH_DISPATCHED";
    // printed right after the assignment, gated on the smoke-only `announce` flag so the docker suite's default mode stays one-line
    // once per run: the second Bash call must not print it again
    expect(src).toMatch(/if \(!state\.dispatched\) \{\n[^}]*state\.dispatched = true;/);
    expect(src).toMatch(/state\.dispatched = true;\n\s*if \(state\.announce\) console\.log\("SDK_BASH_DISPATCHED"\);/);
    expect(src).toMatch(/const state = \{ dispatched: false, announce: true \};/);
    // the 124 arm reads the identical literal, and the result parse ignores it (it is anchored on `SDK_BASH_RESULT `). The rc/marker
    // mapping moved out of run_sdk_bash_smoke into the sourced lib shared with the runtime synthetic (ADR-079 "Addendum — 2026-10-22 (#10455 b)"),
    // so the contract is the function plus the lib it calls.
    const smokeFn = deploy.slice(deploy.indexOf("run_sdk_bash_smoke() {")) + read("infra", "sdk-bash-verdict.sh");
    expect(deploy).toContain("sdk_bash_map_result");
    expect(smokeFn).toContain(`SDK_BASH_DISPATCHED`);
    expect(smokeFn).toContain("grep -a '^SDK_BASH_RESULT '");
    expect(smokeFn).toContain("host_timeout_before_dispatch");
    expect(MARKER).not.toMatch(/^SDK_BASH_RESULT /);
  });

  it("the bang is an exact path (no directory bang that would re-include siblings)", () => {
    expect(dockerignore).not.toMatch(/^!infra\/lib\/?$/m);
    expect(dockerignore).not.toMatch(/^!infra\/lib\/\*/m);
  });
});

// ---- (c) verdict table --------------------------------------------------------------------------------------------

const NONCE = "0123456789abcdef0123456789abcdef";
const NONCE_2 = "00112233445566778899aabbccddeeff";
const OTHER_NONCE = "fedcba9876543210fedcba9876543210";
// What `tr 0-9a-f a-f0-9` makes of each nonce, written out by hand (independent of the probe's transformNonce): 0->a ... 5->f, 6->0 ... 9->3, a->4 ... f->9.
const EXECUTED = "abcdef0123456789abcdef0123456789";
const EXECUTED_2 = "aabbccddeeff00112233445566778899";
const HELPER_EPERM = "apply-seccomp: unshare(CLONE_NEWUSER): Operation not permitted";
const FULL = probe.SMOKE_COVERAGE_FULL;
const REPLAY = probe.SMOKE_COVERAGE_REPLAY_ONLY;

/** The evidence line a hardened call prints, field by field (written out here, not built by the probe). */
const HARDENED = { userns_rc: 1, refused: 1, procdir: 1, pids: 0 };
/** What the same command prints when the system bwrap ran it: nested userns works and the container's processes are listed. */
const NO_USERNS_DENY = { ...HARDENED, userns_rc: 0, refused: 0 };
const PIDS_VISIBLE = { ...HARDENED, pids: 7 };
const evidence = (executed: string, f: Record<string, number> = HARDENED): string =>
  `SDK_SHIM_${executed} ${Object.entries(f).map(([k, v]) => `${k}=${v}`).join(" ")}`;
const ok = (executed: string, f?: Record<string, number>) => ({ isError: false, content: `SDK_SMOKE_${executed}\n${evidence(executed, f)}\n` });
const CALL_1 = ok(EXECUTED);
const CALL_2 = ok(EXECUTED_2);
const observe = (o: Record<string, unknown>) => ({ nonces: [NONCE, NONCE_2], dispatched: true, coverage: FULL, ...o });
const first = (content: string, isError = false) => observe({ toolResults: [{ isError, content }, CALL_2] });

interface Row {
  name: string;
  obs: Record<string, unknown>;
  verdict: string;
  reason: RegExp;
  coverage?: string;
}

const ROWS: Row[] = [
  { name: "pass: both results carry their own nonce and hardened evidence, full coverage", obs: observe({ toolResults: [CALL_1, CALL_2] }), verdict: "pass", reason: /^ok evidence=in_sandbox$/, coverage: FULL },
  { name: "failed: the #10445 helper EPERM line in an error result", obs: first(HELPER_EPERM, true), verdict: "sdk_bash_smoke_failed", reason: /apply-seccomp: unshare\(CLONE_NEWUSER\)/, coverage: REPLAY },
  { name: "failed: dispatched, clean (non-error) result WITHOUT the nonce (Bash ran nothing we can verify)", obs: first(""), verdict: "sdk_bash_smoke_failed", reason: /^no_nonce/ },
  { name: "failed: dispatched, unknown error wording without any sandbox signature (signature-independent)", obs: first("the widget exploded", true), verdict: "sdk_bash_smoke_failed", reason: /widget exploded/ },
  { name: "failed: dispatched and hung past the internal cap", obs: observe({ timedOut: true }), verdict: "sdk_bash_smoke_failed", reason: /^hung_after_dispatch$/ },
  { name: "failed: the first call passed and the second hung", obs: observe({ toolResults: [CALL_1], timedOut: true }), verdict: "sdk_bash_smoke_failed", reason: /^hung_after_dispatch$/ },
  { name: "failed: dispatched, the SDK threw a non-sandbox error", obs: observe({ thrown: "Error: stream closed" }), verdict: "sdk_bash_smoke_failed", reason: /^dispatched_then_error/ },
  { name: "infra: dispatched, the SDK's child died to the OOM killer (exited with code 137): a host memory event, never a /fail page", obs: observe({ thrown: "Error: Claude Code process exited with code 137" }), verdict: "smoke_infra_error", reason: /^cli_child_killed/ },
  { name: "infra: dispatched, the SDK's child got SIGTERM (a container stop or a deploy signal)", obs: observe({ thrown: "Error: Claude Code process terminated by signal SIGTERM" }), verdict: "smoke_infra_error", reason: /^cli_child_killed/ },
  { name: "infra: the SDK's child was killed before Bash was dispatched too (code 143)", obs: observe({ dispatched: false, thrown: "Error: Claude Code process exited with code 143" }), verdict: "smoke_infra_error", reason: /^cli_child_killed/ },
  { name: "failed: dispatched, the SDK's child exited with code 1 (an ordinary failure, not a kill) stays a failure", obs: observe({ thrown: "Error: Claude Code process exited with code 1" }), verdict: "sdk_bash_smoke_failed", reason: /^dispatched_then_error/ },
  { name: "failed: dispatched, no tool_result at all", obs: observe({}), verdict: "sdk_bash_smoke_failed", reason: /^dispatched_no_tool_result$/ },
  { name: "failed: only the first call returned", obs: observe({ toolResults: [CALL_1] }), verdict: "sdk_bash_smoke_failed", reason: /^dispatched_no_tool_result$/ },
  { name: "failed: the SDK threw 'sandbox required but unavailable' before Bash was dispatched (a sandbox that cannot start is the incident)", obs: observe({ dispatched: false, thrown: "Error: sandbox required but unavailable" }), verdict: "sdk_bash_smoke_failed", reason: /sandbox required but unavailable/ },
  { name: "failed: nonce present but the result is error-flagged (a failing command cannot certify)", obs: first(`${CALL_1.content}boom`, true), verdict: "sdk_bash_smoke_failed", reason: /./ },
  { name: "A8: failed: a clean result that only QUOTES the command text does not pass", obs: first(`$ ${probe.smokeCallCommand(NONCE)}\nSDK_SMOKE_${NONCE}`), verdict: "sdk_bash_smoke_failed", reason: /SDK_SMOKE_|unshare/ },
  { name: "A8: failed: another run's executed output (a different nonce) does not pass", obs: first(ok(probe.transformNonce(OTHER_NONCE)).content), verdict: "sdk_bash_smoke_failed", reason: /^no_nonce/ },
  { name: "failed: the second result repeats the first call's output (each call needs its own nonce)", obs: observe({ toolResults: [CALL_1, CALL_1] }), verdict: "sdk_bash_smoke_failed", reason: /^no_nonce/ },
  { name: "A8: failed: the pre-transform spelling (SDK_SMOKE_<raw nonce>) is no longer a pass", obs: first(`SDK_SMOKE_${NONCE}\n`), verdict: "sdk_bash_smoke_failed", reason: /^no_nonce/ },
  { name: "infra: Bash never dispatched, non-signature SDK error before dispatch", obs: observe({ dispatched: false, thrown: "Error: spawn ENOENT" }), verdict: "smoke_infra_error", reason: /^sdk_error_before_dispatch/ },
  { name: "infra: Bash never dispatched, nothing happened", obs: observe({ dispatched: false }), verdict: "smoke_infra_error", reason: /^bash_not_dispatched$/ },
  { name: "infra: hung before Bash was dispatched", obs: observe({ dispatched: false, timedOut: true }), verdict: "smoke_infra_error", reason: /^hung_before_dispatch$/ },
  { name: "infra: the probe's own precondition failed (SDK module missing)", obs: { infraError: "sdk_module_unavailable: Cannot find package" }, verdict: "smoke_infra_error", reason: /^sdk_module_unavailable/ },
  { name: "infra: fewer than two nonces, or the same one twice, cannot certify two calls", obs: observe({ nonces: [NONCE, NONCE], toolResults: [CALL_1, CALL_1] }), verdict: "smoke_infra_error", reason: /^nonces_not_distinct$/ },
  { name: "HOLD: a pass-shaped result with replay_only coverage is smoke_infra_error (never moves the soak counter)", obs: observe({ toolResults: [CALL_1, CALL_2], coverage: REPLAY }), verdict: "smoke_infra_error", reason: /^coverage_replay_only$/, coverage: REPLAY },
  { name: "unknown coverage string is treated as replay_only", obs: observe({ toolResults: [CALL_1, CALL_2], coverage: "whatever" }), verdict: "smoke_infra_error", reason: /^coverage_replay_only$/, coverage: REPLAY },
  // Shim evidence. Each field flips the verdict on its own, in either call, and a bypass never claims the shim tuple.
  { name: "bypass: nested userns allowed in the first call", obs: observe({ toolResults: [ok(EXECUTED, NO_USERNS_DENY), CALL_2] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=0 proc_pid_count=0$/, coverage: REPLAY },
  { name: "bypass: pid directories visible in the first call", obs: observe({ toolResults: [ok(EXECUTED, PIDS_VISIBLE), CALL_2] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=1 proc_pid_count=7$/, coverage: REPLAY },
  { name: "bypass: the first call is hardened and the second is not", obs: observe({ toolResults: [CALL_1, ok(EXECUTED_2, { ...NO_USERNS_DENY, pids: 3 })] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=0 proc_pid_count=3$/, coverage: REPLAY },
  { name: "bypass outranks the replay_only hold", obs: observe({ toolResults: [ok(EXECUTED, NO_USERNS_DENY), CALL_2], coverage: REPLAY }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed / },
  { name: "bypass outranks a second call that hung", obs: observe({ toolResults: [ok(EXECUTED, PIDS_VISIBLE)], timedOut: true }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed / },
  { name: "bypass outranks an error result in the second call", obs: observe({ toolResults: [ok(EXECUTED, NO_USERNS_DENY), { isError: true, content: "the widget exploded" }] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=0 proc_pid_count=0$/, coverage: REPLAY },
  { name: "bypass outranks an error result in the first call", obs: observe({ toolResults: [{ isError: true, content: HELPER_EPERM }, ok(EXECUTED_2, PIDS_VISIBLE)] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=1 proc_pid_count=7$/, coverage: REPLAY },
  { name: "bypass: an error-flagged call that still printed its own evidence counts", obs: observe({ toolResults: [{ isError: true, content: ok(EXECUTED, PIDS_VISIBLE).content }, CALL_2] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=1 proc_pid_count=7$/ },
  { name: "bypass: a clean result with open evidence but no nonce line still counts", obs: first(`${evidence(EXECUTED, PIDS_VISIBLE)}\n`), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=1 proc_pid_count=7$/, coverage: REPLAY },
  { name: "bypass on one field while the other could not be measured", obs: observe({ toolResults: [ok(EXECUTED, { ...PIDS_VISIBLE, userns_rc: 127, refused: 0 }), CALL_2] }), verdict: "sdk_bash_smoke_failed", reason: /^shim_bypassed userns_denied=unknown proc_pid_count=7$/ },
  { name: "missing evidence: the nonce came back without an evidence line", obs: first(`SDK_SMOKE_${EXECUTED}\n`), verdict: "smoke_infra_error", reason: /^shim_evidence_missing/, coverage: REPLAY },
  { name: "missing evidence: the evidence line belongs to another call", obs: first(`SDK_SMOKE_${EXECUTED}\n${evidence(EXECUTED_2)}\n`), verdict: "smoke_infra_error", reason: /^shim_evidence_missing/ },
  { name: "missing evidence: no unshare binary (rc 127, no EPERM) proves nothing about the filter", obs: observe({ toolResults: [ok(EXECUTED, { ...HARDENED, userns_rc: 127, refused: 0 }), CALL_2] }), verdict: "smoke_infra_error", reason: /^shim_evidence_missing call=1 fields=userns$/ },
  { name: "missing evidence: no /proc directory at all is not an empty /proc", obs: observe({ toolResults: [CALL_1, ok(EXECUTED_2, { ...HARDENED, procdir: 0 })] }), verdict: "smoke_infra_error", reason: /^shim_evidence_missing call=2 fields=proc$/ },
];

describe("smokeVerdict classifies every known outcome", () => {
  // Anti-vacuity floor: the table must not be emptied (a verdict suite that runs zero rows passes).
  it("runs at least the floor of rows", () => {
    expect(ROWS.length).toBeGreaterThanOrEqual(40);
  });

  for (const row of ROWS) {
    it(row.name, () => {
      const v = probe.smokeVerdict(row.obs);
      expect(v.reason).toMatch(row.reason);
      expect(v.verdict).toBe(row.verdict);
      if (row.coverage) expect(v.coverage).toBe(row.coverage);
    });
  }

  it("the reason is print-safe and length-capped (it rides journald and Sentry)", () => {
    const v = probe.smokeVerdict(first(`bad\u0000line\u001b[31m${"x".repeat(500)}`, true));
    expect(v.reason).toMatch(/^[\x20-\x7e]*$/);
    expect(v.reason.length).toBeLessThanOrEqual(170);
  });

  it("never echoes anything that looks like the decoy credential into the reason of a pass", () => {
    const v = probe.smokeVerdict(observe({ toolResults: [CALL_1, CALL_2] }));
    expect(v.verdict).toBe("pass");
    expect(JSON.stringify(v)).not.toContain(probe.SMOKE_DECOY_API_KEY);
  });
});

describe("a bypassed shim travels from the probe to the host as a failure", () => {
  const bypass = () =>
    probe.smokeVerdict(observe({ toolResults: [CALL_1, ok(EXECUTED_2, { ...NO_USERNS_DENY, pids: 7 })] }));
  const mapResult = (v: unknown) => {
    const r = spawnSync(
      "bash",
      ["-c", 'set -euo pipefail; . "$1"; sdk_bash_map_result 0 "$2" "" 150; printf "%s\\n" "$SBV_VERDICT" "$SBV_REASON" "$SBV_COVERAGE"', "map", join(APP_ROOT, "infra", "sdk-bash-verdict.sh"), `SDK_BASH_DISPATCHED\nSDK_BASH_RESULT ${JSON.stringify(v)}`],
      { encoding: "utf8" },
    );
    expect(r.stderr).toBe("");
    return r.stdout.trimEnd().split("\n");
  };

  it("sdk_bash_map_result keeps the verdict and both fields, and passes the evidence of a good run through", () => {
    expect(mapResult(bypass())).toEqual(["sdk_bash_smoke_failed", "shim_bypassed userns_denied=0 proc_pid_count=7", REPLAY]);
    expect(mapResult(probe.smokeVerdict(observe({ toolResults: [CALL_1, CALL_2] })))).toEqual(["pass", "ok evidence=in_sandbox", FULL]);
  });

  it("the deploy and synthetic shell suites replay exactly the line the probe prints", () => {
    const line = JSON.stringify(bypass());
    expect(read("infra", "ci-deploy-test-03-sdk-bash-smoke-state.sh")).toContain(`'SDK_BASH_RESULT ${line}'`);
    expect(read("infra", "web-bash-synthetic.test.sh")).toContain(`MOCK_RESULT='${line}'`);
  });
});

describe("A8: the smoke command's output differs from its text", () => {
  it("transformNonce matches the hand-written expectation and changes every digit", () => {
    expect(probe.transformNonce(NONCE)).toBe(EXECUTED);
    expect(probe.transformNonce(NONCE_2)).toBe(EXECUTED_2);
    expect(probe.smokeExpectedOutput(NONCE)).toBe(`SDK_SMOKE_${EXECUTED}`);
    for (let i = 0; i < NONCE.length; i++) expect(EXECUTED[i]).not.toBe(NONCE[i]);
  });

  it("the command text never contains the output it is verified against", () => {
    const cmd = probe.smokeCallCommand(NONCE);
    expect(cmd).toContain(NONCE); // the raw nonce is the printf argument...
    expect(cmd).not.toContain(EXECUTED); // ...and the transformed value only exists after execution
    expect(cmd).not.toContain(`SDK_SMOKE_${NONCE}`);
    expect(cmd).not.toContain(`SDK_SHIM_${NONCE}`);
  });

  it("runs the canary's own nested-userns command, not a copy", () => {
    const cmd = probe.smokeCallCommand(NONCE);
    expect(USERNS_DENY_ARGV).toEqual(["/usr/bin/unshare", "-U", "/usr/bin/true"]);
    for (const arg of USERNS_DENY_ARGV) expect(cmd).toContain(`'${arg}'`);
  });

  it("really executing it outside any sandbox prints the nonce and one evidence line, and the pid directories read as a bypass", () => {
    const r = spawnSync("sh", ["-c", probe.smokeCallCommand(NONCE)], { encoding: "utf8" });
    expect(r.status).toBe(0);
    const lines = r.stdout.trimEnd().split("\n");
    expect(lines).toHaveLength(2);
    expect(lines[0]).toBe(probe.smokeExpectedOutput(NONCE));
    expect(lines[1]).toMatch(new RegExp(`^SDK_SHIM_${EXECUTED} userns_rc=\\d+ refused=[01] procdir=1 pids=[1-9]\\d*$`));
    const v = probe.smokeVerdict(first(r.stdout));
    expect(v).toMatchObject({ verdict: "sdk_bash_smoke_failed" });
    expect(v.reason).toMatch(/^shim_bypassed userns_denied=(0|1|unknown) proc_pid_count=[1-9]\d*$/);
  });
});

describe("coverage names the pinned artifact; the shim is proved by the evidence, never by a PATH lookup", () => {
  it("full only with a sock_filter-sized artifact at the pinned (unixdeny) path; the base path alone is not the smoke tuple", () => {
    const pinned = probe.smokeSelectorPath();
    expect(probe.smokeCoverage({ filter: true, bpfPath: probe.SMOKE_SELECTOR_PATHS.base })).toBe(REPLAY);
    expect(probe.smokeCoverage({ filter: true, bpfPath: pinned })).toBe(FULL);
    expect(probe.smokeCoverage({ filter: false, bpfPath: pinned })).toBe(REPLAY);
    expect(probe.smokeCoverage({ filter: true, bpfPath: "/tmp/other.bpf" })).toBe(REPLAY);
  });

  it("filterUsable reads the artifact's size and never throws", () => {
    expect(probe.filterUsable(join(APP_ROOT, "infra", "bwrap-userns-clone3-deny.bpf"))).toBe(true);
    expect(probe.filterUsable("/nonexistent/x.bpf")).toBe(false);
  });

  it("the SDK child's PATH cannot reach the shim, so only the admin settings file can select it", () => {
    expect(probe.SMOKE_CHILD_PATH.split(":")).toEqual(["/usr/bin", "/bin"]);
    expect(read("Dockerfile")).toMatch(/^COPY .* \/app\/infra\/bwrap-shim\/bwrap \/usr\/local\/bin\/bwrap$/m);
    const src = read("infra", "lib", "sdk-bash-probe.mjs");
    const smoke = src.slice(src.indexOf("async function runSmoke()"));
    expect(smoke).toMatch(/\.\.\.process\.env,\n\s*PATH: SMOKE_CHILD_PATH,/);
    expect(src).not.toContain("measureShimAndFilter");
  });
});
