#!/usr/bin/env node
// Faithful sandbox canary — #5875 item 1 / ADR-079.
//
// One payload, two ends of a single faithfulness pipeline (ADR-079 hybrid):
//
//   --capture  (creds-gated, only in the throwaway container started by
//              scripts/sandbox-canary-verify-in-image.sh): there
//              scripts/lib/in-image-bwrap-recorder.sh has removed the real
//              bwrap and written an admin file (/etc/claude-code/
//              managed-settings.json) that names a recorder as the CLI's sandbox
//              binary; a bwrap on PATH is not used. `captureRecorder()` checks
//              this before a model turn. Then import the REAL
//              `buildAgentSandboxConfig`, feed that exact options object into the
//              SDK `query()`, run one no-op Bash op per session (one without web
//              access, one with) and write two fixtures:
//              infra/sandbox-canary-argv.json (the SETUP argv that --replay runs)
//              and infra/sandbox-captured-calls.json (every sandbox call of both
//              sessions, read by tests only). Re-capture on any change of the SDK
//              version or the sandbox config.
//
//   --verify   (CI, same container): re-capture and byte-diff against both
//              committed fixtures; non-zero on drift (forces the dev to commit
//              the refresh).
//
//   --replay   (DEFAULT, deploy-time, PR2): read the committed fixture and run
//              `bwrap <captured-setup-argv> -- true` INSIDE the running canary
//              container (this file is baked into the image; ci-deploy.sh calls
//              `docker exec <canary> node /app/scripts/sandbox-canary.mjs`).
//              Creds-free, network-free, deterministic — never reaches query().
//              The replayed argv IS the SDK's captured argv, so it is faithful
//              by construction (cannot repeat #5849's false-green); and because
//              the argv is never hand-authored and non-EPERM failures classify
//              as canary_infra_error, it cannot repeat #4932's false-rollback.
//
// The deploy-time verdict is written to deploy-state by ci-deploy.sh (surfaced
// on /hooks/deploy-status) and a Sentry event fires on a faithful FAIL — never
// journald-only (hr-no-ssh-fallback-in-runbooks).

import { spawnSync } from "node:child_process";
import {
  closeSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const DEFAULT_FIXTURE_URL = new URL(
  "../infra/sandbox-canary-argv.json",
  import.meta.url,
);
// Every sandbox call of one captured session, read by tests only (production replays DEFAULT_FIXTURE_URL and never this file).
const CAPTURED_CALLS_URL = new URL("../infra/sandbox-captured-calls.json", import.meta.url);
const DEFAULT_OUTER_FIXTURE_URL = new URL(
  "../infra/agent-outer-wrap-argv.json",
  import.meta.url,
);
// The SHARED realized-isolation payload run inside the outer wrap — the same
// assertion set the founder check (tenant-isolation-probe.sh) and the test
// suite use, so the canary cannot drift green while the deployed guard
// regresses (#5863 T3.2). Passed to `bash -s` on stdin: nothing under
// /app/scripts is bound inside the wrap.
const INNER_PROBE_URL = new URL(
  "./tenant-isolation-inner-probe.sh",
  import.meta.url,
);

// ---------------------------------------------------------------------------
// Pure, LLM-free logic (the plan's "no LLM in the assertion path"). Exported
// for apps/web-platform/test/sandbox-canary.test.ts.
// ---------------------------------------------------------------------------

/**
 * Shared classifier arms for BOTH replays — spawn errors, bwrap's own
 * refusal/EPERM stderr signatures, and the generic-exit tail. Kept in ONE
 * place so a new reason never lands on only one arm (the inner/outer
 * classifiers re-spelled these verbatim until review flagged the drift).
 *
 * Exit-code classification is the false-rollback guard (#4941): ONLY a bwrap
 * "Operation not permitted" (EPERM — the #5873 seccomp/userns-denial shape) is
 * `sandbox_broken`; a missing binary, OOM, or any other non-zero exit is
 * `canary_infra_error` (non-blocking — never rolls back).
 *
 * @returns {{verdict: string, reason: string} | null} a verdict when the
 *   shared arms decide, else null (arm-specific logic continues).
 */
function classifyShared({ bwrapExitCode, bwrapStderr = "", spawnErrorCode }) {
  if (spawnErrorCode === "ENOENT") {
    return { verdict: "canary_infra_error", reason: "bwrap_spawn_enoent" };
  }
  if (spawnErrorCode) {
    return {
      verdict: "canary_infra_error",
      reason: `bwrap_spawn_${String(spawnErrorCode).toLowerCase()}`,
    };
  }
  if (bwrapExitCode !== 0) {
    // #8752: our own shim's refusal marker (exit 65, `bwrap-shim:` on stderr)
    // is a deterministic deployed-hardening defect, not the flake class
    // `canary_infra_error` exists to absorb — escalate it as sandbox_broken.
    if (/bwrap-shim:/.test(bwrapStderr)) {
      // #10032: ~10 distinct shim refusal classes all land on the same reason
      // — carry the first `bwrap-shim:` line as `detail` so the no-SSH
      // surfaces (deploy-state, Sentry extra) can tell them apart without
      // the stderr stream (which classifyShared owns and drops).
      const detail =
        bwrapStderr.match(/bwrap-shim: ([^\n]+)/)?.[1]?.slice(0, 200) ?? "";
      return {
        verdict: "sandbox_broken",
        reason: "bwrap_shim_refused",
        ...(detail ? { detail: `bwrap-shim: ${detail}` } : {}),
      };
    }
    // bwrap merges its userns/seccomp stderr into this stream; the EPERM
    // phrase is the load-bearing signature (Phase-0 spike; matches the
    // seccomp `unshare` denial that took down the Concierge sandbox for all
    // tenants under SDK 0.3.x).
    if (/operation not permitted/i.test(bwrapStderr)) {
      return {
        verdict: "sandbox_broken",
        reason: "bwrap_operation_not_permitted",
      };
    }
    return {
      verdict: "canary_infra_error",
      reason: `bwrap_exit_${bwrapExitCode ?? "null"}`,
    };
  }
  return null;
}

/**
 * Map a replayed bwrap outcome to a canary verdict.
 *
 * @param {{ bwrapExitCode?: number | null, bwrapStderr?: string, spawnErrorCode?: string }} [args]
 * @returns {{ verdict: "pass" | "sandbox_broken" | "canary_infra_error", reason: string }}
 */
export function classifyReplayVerdict({
  bwrapExitCode,
  bwrapStderr = "",
  spawnErrorCode,
} = {}) {
  const shared = classifyShared({ bwrapExitCode, bwrapStderr, spawnErrorCode });
  if (shared) return shared;
  return { verdict: "pass", reason: "ok" };
}

/**
 * Validate a captured-argv fixture. Returns a normalized shape or throws.
 * The `{status:"uncaptured"}` sentinel is the dark-launch default: until PR3's
 * CI capture populates the real SDK argv, the replay records an infra-error
 * verdict rather than replaying a hand-authored argv (the #4932 trap).
 */
export function validateFixture(obj) {
  if (!obj || typeof obj !== "object") {
    throw new Error("sandbox-canary: fixture is not an object");
  }
  if (obj.status === "uncaptured") {
    return { status: "uncaptured", sdkVersion: obj.sdkVersion ?? null };
  }
  const argv = obj.bwrapSetupArgv;
  if (!Array.isArray(argv)) {
    throw new Error("sandbox-canary: bwrapSetupArgv must be an array");
  }
  if (argv.length === 0) {
    // An empty argv would let `bwrap -- true` succeed trivially — a new
    // empty-green class (CTO constraint #6). Reject it.
    throw new Error("sandbox-canary: bwrapSetupArgv is empty (empty-green guard)");
  }
  if (!argv.every((t) => typeof t === "string")) {
    throw new Error("sandbox-canary: bwrapSetupArgv must be all strings");
  }
  const prepDirs = Array.isArray(obj.prepDirs)
    ? obj.prepDirs.filter((d) => typeof d === "string")
    : [];
  return {
    status: "captured",
    // `canonical-bwrap-v1` argv carries ${CANARY_*} placeholders that
    // runReplay substitutes to real container paths before the bwrap spawn
    // (ADR-079 amendment / CTO Option A). Absent → a legacy verbatim fixture
    // (no placeholders), replayed as-is.
    schema: typeof obj.schema === "string" ? obj.schema : null,
    bwrapSetupArgv: argv,
    prepDirs,
    sdkVersion: obj.sdkVersion ?? null,
  };
}

/**
 * Build the replay invocation: the captured SETUP argv followed by the `-- true`
 * no-op command. The seccomp-gated syscalls (the split unshare + mounts) all run
 * in bwrap SETUP before it execs the command, so `true` exercises the profile
 * identically to the SDK's real command — same discipline as the legacy probe.
 * We store/replay SETUP argv only and NEVER a captured command token.
 *
 * SECURITY BOUNDARY: the integrity of `bwrapSetupArgv` is enforced by the fixture
 * TRUST PATH — it is committed to the repo, baked into the image at build time
 * (Dockerfile COPY), and re-captured + byte-diffed (`--verify`) on every SDK/config
 * change; it is only ever populated by `--capture` driving the real SDK (which
 * emits `-`-prefixed setup options). The two checks below are cheap SANITY FILTERS,
 * NOT the security boundary: bwrap treats the first non-option token as the start of
 * the COMMAND (no `--` needed), so a hostile fixture could inject a command that
 * these structural checks cannot fully exclude (a `--bind SRC DEST` legitimately
 * carries non-dash value tokens). Do not lean on them as an authorization boundary.
 */
export function buildBwrapInvocation(fixture) {
  const argv = fixture.bwrapSetupArgv;
  if (argv.includes("--")) {
    throw new Error(
      "sandbox-canary: setup argv must not contain a '--' separator; replay appends its own no-op command",
    );
  }
  // A real bwrap SETUP argv always begins with an option (`--new-session`,
  // `--unshare-*`, …), never a bare command — cheapest filter for the obvious
  // "command in argv[0]" injection shape.
  if (!argv[0].startsWith("-")) {
    throw new Error(
      `sandbox-canary: setup argv must begin with a bwrap option, got '${argv[0]}'`,
    );
  }
  return { cmd: "bwrap", args: [...argv, "--", "true"] };
}

// ---------------------------------------------------------------------------
// #8752 — derived hardening probes (deploy-time).
//
// The replayed spawn resolves `bwrap` via PATH — inside the runner image that
// is infra/bwrap-shim/bwrap, the file the Claude CLI is made to start by the
// admin settings (server/agent-shim-enforcement.ts). A `pass` on the main replay only proves the sandbox BUILDS; these
// probes measure the hardening inside it, failing with distinct
// `sandbox_broken` reasons (soak reset + Sentry page, like the main verdict):
//
//   nested_userns_deny — `unshare -U` inside MUST EPERM (the filter denies
//     clone/unshare carrying CLONE_NEWUSER). Exit 0 = the filter never
//     installed → `userns_filter_bypass`.
//   fork_survives — a forked child inside MUST run; the over-broad control.
//     (`unshare -m` CANNOT discriminate here — the payload runs
//     capability-free (bwrap zeroes the capset before exec), so a nested
//     CLONE_NEWNS needs a CAP_SYS_ADMIN it does not hold: EPERM on every
//     kernel, measured 2026-10-06 / bwrap 0.12. A real fork is the
//     blanket-clone-deny tripwire.)
//   proc_mask — /proc inside MUST be an empty tmpfs with no /proc/<pid> entries (#10032: the
//     shim drops every procfs mount at /proc — including the vendor tail
//     `--bind /proc /proc` — so the denyRead `--tmpfs /proc` is the realized
//     mask: an empty, mountless /proc carrying only the apply-seccomp
//     re-home mounts under self/fd/). Asserts NO `/proc/<pid>` directory
//     entries exist — a bound host procfs, a pidns-scoped fresh procfs, or
//     any real procfs all land as `proc_mask_defeated` (sandbox_broken),
//     not infra. The self-view half from the #9723-era probe
//     (`/proc/self/environ`) is gone BY DESIGN under tmpfs — do not re-add
//     it; the multicall fd path is re-homed as a mount, not resolved
//     through procfs.
//   fd_census — procfs-free fd enumeration (dup-test every fd 3..255; the
//     realized mask takes /proc/self/fd away) MUST stay within
//     `3 + #(fd-valued argv options)` — stdio 0-2, plus any fd the SETUP argv
//     itself references (none today; the vocabulary below stays in step with
//     the shim's preserve-set). Larger = an inherited fd leaked into the
//     sandbox → `fd_hygiene_bypass`. Each fd is probed by a redirect in a
//     subshell — no /proc dependency — so the census keeps discriminating
//     under the mask.
//   unixdeny_filter / base_af_unix_control (#10455 a) — BOTH seccomp artifacts are
//     verified at deploy time: under the variant (SOLEUR_BWRAP_SECCOMP_BPF_UNIXDENY,
//     default the baked /app/infra path) socket(AF_UNIX) MUST be EPERM
//     (`unixdeny_filter_bypass` otherwise; `unixdeny_artifact_unusable` when the
//     shim refuses the file), and under the base artifact it MUST still work
//     (`base_denies_af_unix`: egress sessions' proxy bridges depend on it).
//   args_fd_transport — the SDK's real spawn shape: setup argv rides
//     `--args <fd>` NUL-separated on a pipe the shim consumes and re-emits
//     on a fresh fd (the #9723 mask splice needs the content). Replay that
//     shape with the fd carrying the same setup argv so a regression in the
//     read/re-emit path lands HERE — not on every session's first Bash call
//     (pre-merge tests cover `--args` against a stub; nothing else covers it
//     at deploy time).
// ---------------------------------------------------------------------------

// bwrap options whose FIRST argument is an fd NUMBER — the complete
// fd-valued vocabulary in bwrap(1), kept in step with the shim's
// preserve-set (infra/bwrap-shim/bwrap); sandbox-canary-regression.test.sh
// §D4 asserts the two lists identical. Two-arg forms (`--file`,
// `--bind-data`, `--ro-bind-data`, `--bind-fd`, `--ro-bind-fd`, `--userns2`)
// preserve only arg1 — the fd.
const BWRAP_FD_VALUED_OPTS = new Set([
  "--args",
  "--seccomp",
  "--add-seccomp-fd",
  "--sync-fd",
  "--info-fd",
  "--json-status-fd",
  "--block-fd",
  "--userns-block-fd",
  "--userns",
  "--userns2",
  "--pidns",
  "--file",
  "--bind-data",
  "--ro-bind-data",
  "--bind-fd",
  "--ro-bind-fd",
]);

/** Count fd-valued options in a setup argv (the census' argv-driven slack). */
export function countFdValuedOptions(setupArgv) {
  return setupArgv.filter((t) => BWRAP_FD_VALUED_OPTS.has(t)).length;
}

/**
 * Classify the `unshare -U` inside-the-sandbox probe. Returns a verdict or
 * null (probe passed — the filter denied the nested namespace).
 *
 * @param {{ status?: number | null, stderr?: string, errorCode?: string }} res
 */
export function classifyUsernsDenyProbe({ status, stderr = "", errorCode } = {}) {
  if (errorCode) {
    return {
      verdict: "canary_infra_error",
      reason: `userns_probe_spawn_${String(errorCode).toLowerCase()}`,
      probe: "nested_userns_deny",
    };
  }
  if (status === 0) {
    return { verdict: "sandbox_broken", reason: "userns_filter_bypass", probe: "nested_userns_deny" };
  }
  // The denial must surface as the payload's own EPERM — anything else means
  // the probe never exercised the filter (expected-fail inversion).
  if (!/operation not permitted/i.test(stderr)) {
    return {
      verdict: "canary_infra_error",
      reason: `userns_probe_exit_${status ?? "null"}`,
      probe: "nested_userns_deny",
    };
  }
  return null;
}

/**
 * Classify the fork-survival over-broad control. Returns a verdict or null.
 * Discrimination: a SIGNAL kill (`status: null`, incl. the 15s spawn timeout
 * or a container OOM) or a `bwrap:`/`execvp` setup-side line is infra — only
 * a clean non-zero payload exit is an over-broad filter.
 *
 * @param {{ status?: number | null, stderr?: string, errorCode?: string }} res
 */
export function classifyForkProbe({ status, stderr = "", errorCode } = {}) {
  if (errorCode) {
    return {
      verdict: "canary_infra_error",
      reason: `fork_probe_spawn_${String(errorCode).toLowerCase()}`,
      probe: "fork_survives",
    };
  }
  if (status === null || /(^|\n)bwrap:|execvp |No such file/.test(`${stderr}`)) {
    return {
      verdict: "canary_infra_error",
      reason: `fork_probe_exit_${status === null ? "null" : status}`,
      probe: "fork_survives",
    };
  }
  if (status !== 0) {
    return { verdict: "sandbox_broken", reason: "userns_filter_overbroad", probe: "fork_survives" };
  }
  return null;
}

/** stdio 0-2 baseline for the fd census — exported so tests pin the impl
 *  constant rather than re-deriving the formula. */
export const FD_CENSUS_BASELINE = 3;

/**
 * Classify the in-sandbox fd census against `fdLimit`. Returns a verdict or
 * null.
 *
 * @param {{ status?: number | null, stdout?: string, errorCode?: string }} res
 * @param {number} fdLimit
 */
export function classifyFdCensusProbe({ status, stdout = "", errorCode } = {}, fdLimit) {
  if (errorCode) {
    return {
      verdict: "canary_infra_error",
      reason: `fd_census_spawn_${String(errorCode).toLowerCase()}`,
      probe: "fd_census",
    };
  }
  if (status !== 0) {
    return {
      verdict: "canary_infra_error",
      reason: `fd_census_exit_${status ?? "null"}`,
      probe: "fd_census",
    };
  }
  const n = Number(stdout.trim());
  // Lower bound too: the enumerator reports 3 even if every probe fails, so
  // n < 3 means the output was never produced by it (a vacuous pass).
  if (!Number.isInteger(n) || n < 3) {
    return { verdict: "canary_infra_error", reason: "fd_census_unparseable", probe: "fd_census" };
  }
  if (n > fdLimit) {
    return { verdict: "sandbox_broken", reason: "fd_hygiene_bypass", probe: "fd_census" };
  }
  return null;
}

/**
 * Classify the /proc mask probe. Returns a verdict or null (masked).
 * Discrimination mirrors the fork probe: a signal kill or a bwrap/exec setup
 * line is infra; a clean non-zero payload exit means real procfs was visible
 * in-sandbox — the vendor tail bind defeated the mask (#9723).
 *
 * @param {{ status?: number | null, stderr?: string, errorCode?: string }} res
 */
export function classifyProcMaskProbe({ status, stderr = "", errorCode } = {}) {
  if (errorCode) {
    return {
      verdict: "canary_infra_error",
      reason: `proc_mask_spawn_${String(errorCode).toLowerCase()}`,
      probe: "proc_mask",
    };
  }
  if (status === null || /(^|\n)bwrap:|execvp |No such file/.test(`${stderr}`)) {
    return {
      verdict: "canary_infra_error",
      reason: `proc_mask_exit_${status === null ? "null" : status}`,
      probe: "proc_mask",
    };
  }
  if (status !== 0) {
    // The probe failed: a /proc/<pid> directory entry was visible — the mask
    // is defeated by ANY real procfs (host-bound tail bind, a fresh --proc,
    // or a leaked root bind). The reason name keys on the defect class this
    // probe exists to catch; stderr carries the probe's detail if the
    // mechanism was different.
    return { verdict: "sandbox_broken", reason: "proc_mask_defeated", probe: "proc_mask" };
  }
  return null;
}

// #10455 (a) - the AF_UNIX-deny variant (second seccomp artifact, selected per no-egress session). The probes spawn the
// SAME connect() under each artifact: node's net.connect to a path that does not exist reports ENOENT when the AF_UNIX
// socket was created (and the connect failed) and EPERM when socket() itself was denied, so the one program discriminates
// "the filter is live" from "the filter never installed" without needing a listener.
const AF_UNIX_PROBE_JS =
  "const c=require('net').connect('/canary-af-unix-probe.sock');" +
  "c.on('error',e=>{console.log(e.code);process.exit(0)});" +
  "c.on('connect',()=>{console.log('CONNECTED');process.exit(0)});" +
  "setTimeout(()=>{console.log('TIMEOUT');process.exit(0)},5000)";

/** Baked path of the variant in the runner image; SOLEUR_BWRAP_SECCOMP_BPF_UNIXDENY overrides it (dev, tests). */
const UNIXDENY_ARTIFACT_DEFAULT = "/app/infra/bwrap-userns-clone3-unixdeny.bpf";

function afUnixProbeInfra(probe, reason, extra = {}) {
  return { verdict: "canary_infra_error", reason, probe, ...extra };
}

/**
 * Classify the probe run under the VARIANT artifact: socket(AF_UNIX) MUST be denied (EPERM). Returns a verdict or null.
 *
 * @param {{ status?: number | null, stdout?: string, stderr?: string, errorCode?: string }} res
 */
export function classifyUnixdenyFilterProbe({ status, stdout = "", stderr = "", errorCode } = {}) {
  const probe = "unixdeny_filter";
  if (errorCode) return afUnixProbeInfra(probe, `unixdeny_probe_spawn_${String(errorCode).toLowerCase()}`);
  // Our own shim refused the spawn (absent / unreadable / unopenable variant artifact): the image cannot start a
  // no-egress session once the flag is on.
  if (/(^|\n)bwrap-shim:/.test(stderr)) {
    return { verdict: "sandbox_broken", reason: "unixdeny_artifact_unusable", probe };
  }
  const out = stdout.trim();
  if (status === 0 && out === "EPERM") return null;
  if (status === 0 && out === "ENOENT") return { verdict: "sandbox_broken", reason: "unixdeny_filter_bypass", probe };
  return afUnixProbeInfra(probe, `unixdeny_probe_${status === null || status === undefined ? "null" : `exit_${status}`}_${out.slice(0, 12) || "empty"}`);
}

/**
 * Classify the probe run under the BASE artifact: socket(AF_UNIX) MUST still work (ENOENT = created, connect failed).
 * Returns a verdict or null. A base that denies AF_UNIX breaks every egress session's in-sandbox proxy bridge.
 *
 * @param {{ status?: number | null, stdout?: string, stderr?: string, errorCode?: string }} res
 */
export function classifyBaseAfUnixControlProbe({ status, stdout = "", stderr = "", errorCode } = {}) {
  const probe = "base_af_unix_control";
  if (errorCode) return afUnixProbeInfra(probe, `base_af_unix_spawn_${String(errorCode).toLowerCase()}`);
  if (/(^|\n)bwrap-shim:/.test(stderr)) {
    return { verdict: "sandbox_broken", reason: "base_artifact_unusable", probe };
  }
  const out = stdout.trim();
  if (status === 0 && out === "ENOENT") return null;
  if (status === 0 && out === "EPERM") return { verdict: "sandbox_broken", reason: "base_denies_af_unix", probe };
  return afUnixProbeInfra(probe, `base_af_unix_${status === null || status === undefined ? "null" : `exit_${status}`}_${out.slice(0, 12) || "empty"}`);
}

// The procfs-free fd enumerator: dup-test every fd 3..255 in a subshell — an
// open fd accepts `<&` (read) or `>&` (write); a closed one fails both.
// Stdio 0-2 are assumed present (the n<3 lower bound in the classifier stays
// the "census read nothing" tripwire) so a weird stdin posture cannot flake.
// No external binaries — /bin/sh builtins only, safe under the masked /proc.
// Bounds: 255 covers every fd the SDK spawn shape can hand down (well under
// RLIMIT_NOFILE); an O_PATH fd fails both arms and reads as closed — an
// under-count (toward ok), never a false leak verdict, and argv-referenced
// fds above the bound still widen the classifier's fdLimit via
// countFdValuedOptions.
const FD_ENUM_SCRIPT =
  "n=3; fd=3; " +
  "while [ $fd -le 255 ]; do " +
  "if (: <&$fd) 2>/dev/null || (: >&$fd) 2>/dev/null; then n=$((n+1)); fi; " +
  "fd=$((fd+1)); " +
  "done; echo $n";

/** Refused with EPERM only under the shim's seccomp filter. Exported: the SDK Bash probe (infra/lib/sdk-bash-probe.mjs) runs the
 *  same command through the Agent SDK and judges it with the same classifier. */
export const USERNS_DENY_ARGV = Object.freeze(["/usr/bin/unshare", "-U", "/usr/bin/true"]);

/** The probes, in order; `classify` returns a verdict or null (ok). */
const HARDENING_PROBES = [
  {
    // #10032 — mask check FIRST: the cheapest tripwire on the vendor tail
    // bind. ANY `/proc/<pid>` directory entry means real procfs is visible —
    // a bound host procfs (the tail bind), a pidns-scoped fresh procfs, or a
    // leaked root bind — all the same defect class. The legitimate shape is
    // an empty tmpfs `/proc` (optionally carrying apply-seccomp re-home
    // mounts under self/fd/, which no `/proc/[0-9]*` glob can match).
    // Glob+test only, no external binaries — safe under the masked /proc.
    // The `[ -d /proc ]` guard is anti-vacuity: a /proc-less namespace
    // would iterate the literal glob and pass without ever discriminating.
    argv: ["/bin/sh", "-c",
      `[ -d /proc ] || exit 1; for d in /proc/[0-9]*; do [ -d "$d" ] && exit 1; done; exit 0`],
    classify: classifyProcMaskProbe,
  },
  {
    argv: USERNS_DENY_ARGV,
    classify: classifyUsernsDenyProbe,
  },
  {
    argv: ["/bin/sh", "-c", "/bin/true; /bin/true"],
    classify: classifyForkProbe,
  },
  {
    argv: ["/bin/sh", "-c", FD_ENUM_SCRIPT],
    classify: classifyFdCensusProbe,
    leakFd: true,
  },
  {
    // #10455 (a): the variant artifact, selected explicitly (the shim reads SOLEUR_BWRAP_SECCOMP_BPF per spawn).
    argv: [process.execPath, "-e", AF_UNIX_PROBE_JS],
    classify: classifyUnixdenyFilterProbe,
    env: () => ({
      SOLEUR_BWRAP_SECCOMP_BPF: process.env.SOLEUR_BWRAP_SECCOMP_BPF_UNIXDENY || UNIXDENY_ARTIFACT_DEFAULT,
    }),
  },
  {
    // #10455 (a): the control on the BASE artifact (the ambient selector / shim default): AF_UNIX must still work.
    argv: [process.execPath, "-e", AF_UNIX_PROBE_JS],
    classify: classifyBaseAfUnixControlProbe,
  },
];

/**
 * Run the derived hardening probes inside the replayed sandbox argv.
 * Returns the first failing verdict, or null when all probes pass.
 *
 * @param {string[]} setupArgv - placeholder-substituted bwrap SETUP argv.
 * Exported for the live real-bwrap row in test/bwrap-shim.test.ts.
 */
export function runHardeningProbes(setupArgv) {
  // Baseline 3 = stdio only (the dup-test enumerator opens nothing of its
  // own); fd-valued setup options are the argv-driven slack.
  const fdLimit = FD_CENSUS_BASELINE + countFdValuedOptions(setupArgv);
  for (const probe of HARDENING_PROBES) {
    // fd_census carries a deliberately UNREFERENCED fd (child fd 3): swept by
    // the shim ⇒ count stays at the bound; a sweep regression ⇒ +1 over the
    // bound ⇒ fd_hygiene_bypass actually discriminates (measuring only an
    // incidentally-clean fd table would make it a latent-only detector).
    let leakFd = -1;
    if (probe.leakFd) {
      const dir = mkdtempSync(join(tmpdir(), "canary-leak-"));
      const p = join(dir, "leak");
      writeFileSync(p, "x");
      leakFd = openSync(p, "r");
    }
    let res;
    try {
      res = spawnSync("bwrap", [...setupArgv, "--", ...probe.argv], {
        encoding: "utf8",
        ...(probe.env ? { env: { ...process.env, ...probe.env() } } : {}),
        timeout: 15_000, // a wedge lands as status null → canary_infra_error, never a soak reset
        ...(leakFd >= 0 ? { stdio: ["inherit", "pipe", "pipe", leakFd] } : {}),
      });
    } finally {
      if (leakFd >= 0) closeSync(leakFd);
    }
    const verdict = probe.classify(
      {
        status: res.status,
        stderr: `${res.stderr ?? ""}`,
        stdout: `${res.stdout ?? ""}`,
        errorCode: res.error?.code,
      },
      fdLimit,
    );
    if (verdict) return verdict;
  }
  return runArgsFdTransportProbe(setupArgv);
}

/**
 * The SDK's real spawn shape: the whole setup argv on `--args <fd>` as a
 * NUL-separated stream — the fd the shim's preserve-set must keep. Write the
 * setup argv to a tmpfile, hand its fd to `bwrap --args` via stdio, and
 * require a clean spawn. Returns a verdict or null.
 *
 * @param {string[]} setupArgv
 * Exported for the live real-bwrap row in test/bwrap-shim.test.ts.
 */
export function runArgsFdTransportProbe(setupArgv) {
  const dir = mkdtempSync(join(tmpdir(), "canary-args-fd-"));
  const payload = join(dir, "setup.argv");
  // bwrap's --args parser reads NUL-separated tokens (same wire shape the
  // SDK's pipe carries).
  writeFileSync(payload, Buffer.concat(setupArgv.map((t) => Buffer.from(t + "\x00", "utf8"))));

  const argsFd = openSync(payload, "r");
  try {
    const res = spawnSync("bwrap", ["--args", "3", "--", "/usr/bin/true"], {
      encoding: "utf8",
      timeout: 15_000,
      // stdio[3] maps the host fd into the child AS fd 3 — the argv names the
      // CHILD index (same trap the test rows handle: "child sees it as fd 3").
      stdio: ["inherit", "pipe", "pipe", argsFd],
    });
    if (res.error?.code) {
      return {
        verdict: "canary_infra_error",
        reason: `args_fd_probe_spawn_${String(res.error.code).toLowerCase()}`,
        probe: "args_fd_transport",
      };
    }
    const err = `${res.stderr ?? ""}`;
    // Shim refusal is deterministic breakage (same as the main replay's
    // classifyReplayVerdict mapping) — never infra flake.
    if (err.includes("bwrap-shim:")) {
      return { verdict: "sandbox_broken", reason: "bwrap_shim_refused", probe: "args_fd_transport" };
    }
    if (res.status === null) {
      return { verdict: "canary_infra_error", reason: "args_fd_probe_killed", probe: "args_fd_transport" };
    }
    if (res.status !== 0) {
      // `Can't read --args` IS the closed-fd signature; any other `bwrap:`/
      // setup-side line is a canary-infra failure, not a hardening one.
      if (/can't read --args/i.test(err)) {
        return { verdict: "sandbox_broken", reason: "args_fd_closed", probe: "args_fd_transport" };
      }
      if (/(^|\n)bwrap:|execvp |No such file/.test(err)) {
        return {
          verdict: "canary_infra_error",
          reason: `args_fd_probe_exit_${res.status}`,
          probe: "args_fd_transport",
        };
      }
      return { verdict: "sandbox_broken", reason: "args_fd_closed", probe: "args_fd_transport" };
    }
    return null;
  } finally {
    closeSync(argsFd);
    rmSync(dir, { recursive: true, force: true });
  }
}

// ---------------------------------------------------------------------------
// CAPTURE-side pure logic (#5913 / ADR-079 deferral B). LLM-free: the model
// turn decides only WHETHER the SDK builds+spawns bwrap; these functions decide
// what the fixture asserts, keeping the LLM out of the assertion path
// (learning 2026-04-19-llm-sdk-security-tests-need-deterministic-invocation).
// ---------------------------------------------------------------------------

// A FIXED, non-symlinked base for the hermetic capture workspace. On the pinned
// GH-hosted ubuntu-latest runner `/tmp` is a real directory (not a symlink like
// macOS `/private/var` or `$RUNNER_TEMP`), so a fixed `/tmp`-rooted path is
// realpath-stable and the captured argv is byte-reproducible for `--verify`.
// SECURITY (review #5913 L2): this root is GUESSABLE, and cleanup `rmSync`s it recursively. That is safe
// ONLY on a single-tenant, ephemeral runner (no second local user to pre-seed a
// `/tmp/soleur-sandbox-canary` symlink). If `--capture`/`--verify` ever runs on a
// shared or self-hosted runner, switch this to a per-run `mkdtemp` base and
// accept that the ws path is then normalized to `${CANARY_WS}` in the projection
// anyway (so byte-reproducibility survives — the fixed path is a determinism
// convenience, not a requirement of the canonical projection).
const CANARY_ROOT_BASE = "/tmp";
// A constant UUID for the own workspace so the captured argv never embeds a
// mktemp-random token (the byte-reproducibility crux). Valid v4 shape so it
// passes any UUID id-guard the SDK/config might apply.
const CANARY_WORKSPACE_UUID = "00000000-0000-4000-8000-0000000000a1";
// The single new predicate over `validateFixture` (which already checks
// array/non-empty/all-strings): a real bwrap SETUP argv carries a userns unshare.
const UNSHARE_TOKEN_RE = /^--unshare-/;
// Secret-shaped `--setenv` names — a forwarded value here would be a durable
// leak in the image-baked fixture (Dockerfile COPY). security-sentinel P1.
const SECRET_ENV_NAME_RE = /KEY|TOKEN|SECRET|PASSWORD/i;

/**
 * Split the shim's recorded argv at the FIRST `--`; the prefix is the bwrap
 * SETUP argv (options only), the suffix is the model-chosen command tail we
 * never store or replay. A later `--` inside the command tail is preserved
 * there (we split once).
 *
 * @param {string[]} rawArgv
 * @returns {string[]}
 */
export function parseShimSetupArgv(rawArgv) {
  const i = rawArgv.indexOf("--");
  return i === -1 ? [...rawArgv] : rawArgv.slice(0, i);
}

/**
 * PURE, IO-free. Compute the fixed zero-sibling hermetic path set. The FS
 * creation (mkdir) + realpath normalization live in the side-effecting Phase-2
 * runtime, not here. Given the same `base`, always returns byte-identical
 * paths — the property that makes the captured argv reproducible.
 *
 * The own workspace is the ONLY entry under `root`. Under the #5862 constant
 * parent deny the deny list is `["/tmp/soleur-sandbox-canary", <c4>, "/proc"]`
 * regardless of contents; the zero-sibling hermetic invariant still matters
 * because the vendor's deny-then-restore emits a restore bind PER covered
 * allowWrite path — extra entries under root would add non-deterministic
 * restore binds to the captured argv.
 *
 * @param {string} [base]
 * @returns {{ root: string, ownWorkspacePath: string, prepDirs: string[] }}
 */
export function computeCanaryPaths(base = CANARY_ROOT_BASE) {
  const root = join(base, "soleur-sandbox-canary");
  const ownWorkspacePath = join(root, CANARY_WORKSPACE_UUID);
  return { root, ownWorkspacePath, prepDirs: [ownWorkspacePath] };
}

/**
 * The SDK may spawn bwrap more than once per turn (e.g. a probe + the real
 * sandbox SETUP). Select the invocation carrying `--unshare-user` (the sandbox
 * SETUP spawn); return null if none did (no real sandbox was built).
 *
 * @param {string[][]} invocations - each is a parsed SETUP argv.
 * @returns {string[] | null}
 */
export function selectSandboxSetupArgv(invocations) {
  for (const argv of invocations) {
    if (Array.isArray(argv) && argv.some((t) => t === "--unshare-user")) {
      return argv;
    }
  }
  return null;
}

/**
 * LLM-free retry-loop decision: is `setupArgv` a valid captured sandbox SETUP
 * argv? Reuses `validateFixture`'s array/non-empty/all-strings checks and adds
 * the single new `--unshare-*` predicate. A completed model turn that never
 * spawned bwrap (or spawned it without a userns unshare) is NOT a capture.
 *
 * @param {{ captureFilePresent: boolean, setupArgv: unknown }} args
 * @returns {{ captured: boolean, reason: string }}
 */
export function assessCaptureOutcome({ captureFilePresent, setupArgv }) {
  if (!captureFilePresent) {
    return { captured: false, reason: "capture_no_bwrap:no_tool_call" };
  }
  if (!Array.isArray(setupArgv) || setupArgv.length === 0) {
    return { captured: false, reason: "capture_no_bwrap:empty_argv" };
  }
  if (!setupArgv.every((t) => typeof t === "string")) {
    return { captured: false, reason: "capture_no_bwrap:non_string_token" };
  }
  if (!setupArgv.some((t) => UNSHARE_TOKEN_RE.test(t))) {
    return { captured: false, reason: "capture_no_bwrap:no_unshare" };
  }
  return { captured: true, reason: "ok" };
}

// Canonical-projection placeholders (ADR-079 amendment / CTO Option A). The
// captured SDK argv embeds capture-host-specific paths; the projection replaces
// the hermetic-workspace prefix and the random empty-dir bind sources with
// these stable tokens so the committed fixture is byte-reproducible AND
// replayable off-host (runReplay substitutes real paths back at deploy-time).
export const CANARY_WS_PLACEHOLDER = "${CANARY_WS}";
export const CANARY_EMPTY_PLACEHOLDER = "${CANARY_EMPTY}";
// #8623: the C4 re-render's server-private staging root, which
// buildAgentSandboxConfig adds to denyRead. It lives under the server's HOME
// (capture-host-specific), so capture points it at a mkdtemp dir via
// C4_RENDER_STAGING_ROOT and the projection replaces that path with this token.
export const CANARY_C4_STAGING_PLACEHOLDER = "${CANARY_C4_STAGING}";
// #9614/#9618: the SDK-internal bridge-spawn dir — the bundled CLI computes it
// as `join(homedir(), ".claude", "bridge-spawn")` with NO env override, so
// capture derives the identical expression (ADR-079 2026-10-06 amendment:
// SDK-internal HOME-derived dirs get named placeholders via a capture-computed
// root). The dir is HOME-based, so without this the host_path census throws.
export const CANARY_BRIDGE_SPAWN_PLACEHOLDER = "${CANARY_BRIDGE_SPAWN}";
// #10445: the shared-HOME session-transcript dir (`$HOME/.claude/projects`),
// which buildAgentSandboxConfig adds to denyRead for every session (a sibling's
// proxy credential printed by `env` can land in a transcript). Derived from the CLI
// config dir (default `$HOME/.claude`), so without a placeholder the host_path census throws.
export const CANARY_TRANSCRIPTS_PLACEHOLDER = "${CANARY_TRANSCRIPTS}";
// #12026: claude-code 2.1.311 / SDK 0.3.311 and later (2.1.354 / 0.3.354 measured 2026-12-25) covers `$HOME/.claude/seed-admin` (the private git directories of cloud-session
// uploads, "managed by Claude Code") with a `--tmpfs` in its captured per-command argv. Like the transcripts dir above, and unlike
// bridge-spawn (HOME-only), the bundle derives it from the CLI config dir (default `$HOME/.claude`; `CLAUDE_CONFIG_DIR` would move it;
// the app's sessions and the canary never set it, only the runtime probe sets it for its own scratch child), so without a placeholder the host_path census throws.
export const CANARY_SEED_ADMIN_PLACEHOLDER = "${CANARY_SEED_ADMIN}";
// #14551: claude-code 2.1.354 / SDK 0.3.354 covers two more directories of the CLI config dir the same way. One placeholder stands for
// the config dir and the list of names is closed, so a directory that a later CLI adds still throws in the host_path census.
export const CANARY_CLI_STATE_PLACEHOLDER = "${CANARY_CLI_STATE}";
const CLI_STATE_DIRS = Object.freeze(["daemon", "file-history"]);

// bwrap option arities for the projection parser. `null` = classify as a
// bind-like 2-arg (src, dest). An unrecognized `--option` throws (fail loud →
// ack-fallback in the gate) rather than mis-parse a shifted SDK argv.
const BWRAP_ZERO_ARG = new Set([
  "--new-session",
  "--die-with-parent",
  "--clearenv",
  "--disable-userns",
  "--assert-userns-disabled",
  "--as-pid-1",
]);
// 1-arg options whose single arg is a PATH we may normalize/keep.
export const BWRAP_ONE_ARG_PATH = new Set([
  "--dev",
  "--proc",
  "--tmpfs",
  "--mqueue",
  "--dir",
  "--remount-ro",
  "--chdir",
]);
// 1-arg options whose arg is NOT a path (numeric / name) — kept verbatim.
const BWRAP_ONE_ARG_OPAQUE = new Set([
  "--uid",
  "--gid",
  "--hostname",
  "--argv0",
  "--size",
  "--perms",
  "--chmod",
  "--seccomp",
  "--add-seccomp-fd",
  "--userns",
  "--userns2",
  "--pidns",
  "--sync-fd",
  "--info-fd",
  "--json-status-fd",
  "--block-fd",
  "--userns-block-fd",
  "--unsetenv",
  "--cap-add",
  "--cap-drop",
]);
// 2-arg bind-like options (src, dest).
const BWRAP_TWO_ARG_BIND = new Set([
  "--bind",
  "--bind-try",
  "--dev-bind",
  "--dev-bind-try",
  "--ro-bind",
  "--ro-bind-try",
  "--symlink",
  "--file",
  "--bind-data",
  "--ro-bind-data",
]);
// Bind opts whose first arg is a real filesystem SOURCE that must pre-exist at
// replay. --symlink's target may dangle and --file/--*-data carry an FD, not a
// path — neither belongs in prepDirs.
export const BWRAP_BIND_SRC_OPTS = new Set([
  "--bind",
  "--bind-try",
  "--dev-bind",
  "--dev-bind-try",
  "--ro-bind",
  "--ro-bind-try",
]);

const RANDOM_SOCKET_RE = /\/claude-http-[0-9a-f]+\.sock$/;
const RANDOM_EMPTY_RE = /\/claude-empty-[A-Za-z0-9]+$/;

export function isDeterministicConstPath(p) {
  return (
    p === "/" ||
    p === "/dev/null" ||
    p === "/proc" ||
    p === "/dev" ||
    p.startsWith("/proc/") ||
    p.startsWith("/dev/") ||
    p.startsWith("/sys")
  );
}

/**
 * Canonical projection of the raw SDK bwrap SETUP argv (CTO Option A, ADR-079
 * amendment — supersedes the "verbatim, no normalization" clause of deferral B,
 * whose "byte-reproducible by construction" premise the empirical 0.3.197 argv
 * falsified). Runs AFTER the secret-scrub gate. Keeps every seccomp-relevant
 * structural token (all `--unshare-*`, `--dev`, `--tmpfs`, deterministic-const
 * binds, ws-relative binds), normalizes the ws root → `${CANARY_WS}` and the
 * random empty-dir bind source → `${CANARY_EMPTY}`, and DROPS the axes that are
 * non-deterministic or host-specific (all `--setenv`, the random proxy socket,
 * host-specific binds). The full `--unshare-*` multiset MUST survive — it is the
 * #5849 split-unshare discriminator (enforced by the deploy-time/CI replay
 * against the pre-#5874 profile, ADR-079 §2d proof obligation).
 *
 * @param {string[]} rawArgv
 * @param {{ wsRoot: string, c4StagingRoot?: string, bridgeSpawnRoot?: string, transcriptsRoot?: string, seedAdminRoot?: string, cliStateRoot?: string }} opts - the realpath'd hermetic own-workspace path, the capture's C4 staging root (#8623), and the capture's SDK-internal bridge-spawn root (#9614).
 * @returns {{ bwrapSetupArgv: string[], prepDirs: string[],
 *   dropped: { setenv: number, hostBind: number, randomSocket: number, randomEmptyDirBind: number } }}
 */
export function normalizeCapturedArgv(rawArgv, { wsRoot, c4StagingRoot, bridgeSpawnRoot, transcriptsRoot, seedAdminRoot, cliStateRoot }) {
  const norm = (p) => {
    if (typeof p !== "string") return p;
    // A `..` segment inside a mapped subpath would survive the host_path
    // census (the token starts with `${`) and substitute at replay into a
    // mkdir/bind target outside the mkdtemp roots — refuse to project it.
    const checkNoTraversal = (mapped) => {
      if (mapped.split("/").includes("..")) {
        throw new Error(
          `normalizeCapturedArgv: traversal in mapped path '${p}' — refusing to project (projection error)`,
        );
      }
      return mapped;
    };
    if (p === wsRoot) return CANARY_WS_PLACEHOLDER;
    if (p.startsWith(`${wsRoot}/`)) {
      return checkNoTraversal(CANARY_WS_PLACEHOLDER + p.slice(wsRoot.length));
    }
    if (c4StagingRoot && (p === c4StagingRoot || p.startsWith(`${c4StagingRoot}/`))) {
      return checkNoTraversal(CANARY_C4_STAGING_PLACEHOLDER + p.slice(c4StagingRoot.length));
    }
    if (bridgeSpawnRoot && (p === bridgeSpawnRoot || p.startsWith(`${bridgeSpawnRoot}/`))) {
      return checkNoTraversal(CANARY_BRIDGE_SPAWN_PLACEHOLDER + p.slice(bridgeSpawnRoot.length));
    }
    if (transcriptsRoot && (p === transcriptsRoot || p.startsWith(`${transcriptsRoot}/`))) {
      return checkNoTraversal(CANARY_TRANSCRIPTS_PLACEHOLDER + p.slice(transcriptsRoot.length));
    }
    if (seedAdminRoot && (p === seedAdminRoot || p.startsWith(`${seedAdminRoot}/`))) {
      return checkNoTraversal(CANARY_SEED_ADMIN_PLACEHOLDER + p.slice(seedAdminRoot.length));
    }
    if (cliStateRoot && CLI_STATE_DIRS.some((d) => p === `${cliStateRoot}/${d}` || p.startsWith(`${cliStateRoot}/${d}/`))) {
      return checkNoTraversal(CANARY_CLI_STATE_PLACEHOLDER + p.slice(cliStateRoot.length));
    }
    return p;
  };
  const isWs = (p) =>
    typeof p === "string" && (p === wsRoot || p.startsWith(`${wsRoot}/`));

  const out = [];
  const dropped = {
    setenv: 0,
    hostBind: 0,
    randomSocket: 0,
    randomEmptyDirBind: 0,
  };
  // Replay-precondition collectors — see the prepDirs comment below.
  const subPrepDirs = new Set();
  const literalPrepDirs = new Set();

  for (let i = 0; i < rawArgv.length; ) {
    const tok = rawArgv[i];
    if (BWRAP_ZERO_ARG.has(tok) || /^--unshare-/.test(tok)) {
      out.push(tok);
      i += 1;
    } else if (tok === "--setenv" || tok === "--setenv-try") {
      dropped.setenv += 1;
      i += 3; // NAME VALUE
    } else if (tok === "--args" || tok === "--sync-fd" || tok === "--info-fd") {
      // FD — never persisted. parseShimSetupArgv already resolved --args. The other two (from CLI 2.1.354, #14551) name pipes to the
      // running CLI and isolate nothing; at replay nobody opened them, and bwrap exits 1 on a closed --info-fd.
      i += 2;
    } else if (BWRAP_ONE_ARG_PATH.has(tok)) {
      const n = norm(rawArgv[i + 1]);
      out.push(tok, n);
      // Literal mount targets (--tmpfs /tmp/claude-0/bash-edit-diff, --dir …)
      // must pre-exist at replay: bwrap cannot mkdir a target whose parent
      // chain lies under the ro-bound root. Image-guaranteed consts (/, /proc,
      // /dev, /sys) are exempt; anything else lands in prepDirs (mkdir -p is
      // idempotent where the dir already exists).
      if (typeof n === "string" && n.startsWith("/") && !isDeterministicConstPath(n)) {
        literalPrepDirs.add(n);
      }
      // A mount target that is a placeholder SUBPATH (${CANARY_WS}/probe)
      // needs the exact dir prepped: bwrap applies mounts in argv order, so a
      // tmpfs target under a not-yet-bound parent fails the same as a missing
      // source — prefix coverage under the root is not sufficient.
      if (typeof n === "string" && /\$\{CANARY_[A-Z0-9_]*\}\//.test(n)) {
        subPrepDirs.add(n);
      }
      i += 2;
    } else if (BWRAP_ONE_ARG_OPAQUE.has(tok)) {
      out.push(tok, rawArgv[i + 1]);
      i += 2;
    } else if (BWRAP_TWO_ARG_BIND.has(tok)) {
      const src = rawArgv[i + 1];
      const dst = rawArgv[i + 2];
      if (RANDOM_SOCKET_RE.test(src) || RANDOM_SOCKET_RE.test(dst)) {
        dropped.randomSocket += 1;
      } else if (RANDOM_EMPTY_RE.test(src) && isWs(dst)) {
        // Random empty-dir source → stable placeholder; deterministic dst kept.
        out.push(tok, CANARY_EMPTY_PLACEHOLDER, norm(dst));
        dropped.randomEmptyDirBind += 1;
      } else if (
        (isWs(src) || isDeterministicConstPath(src)) &&
        (isWs(dst) || isDeterministicConstPath(dst))
      ) {
        const ns = norm(src);
        // A bind SOURCE must pre-exist — bwrap never creates it. A source that
        // is a subpath under a placeholder root (${CANARY_WS}/.claude) is a
        // dir the SDK self-binds; prep it. File sources (/dev/null → file dsts)
        // are consts, and bind DSTS are auto-created once their parent exists.
        // ASSUMPTION (pinned in tests): every placeholder-subpath source is a
        // DIRECTORY — a future file source would be mkdir'd as a dir at replay
        // (fails loud ENOTDIR, never silently). --symlink/--file/--*-data srcs
        // are excluded via BWRAP_BIND_SRC_OPTS (dangling target / FD arg).
        if (BWRAP_BIND_SRC_OPTS.has(tok) && typeof ns === "string" && /\$\{CANARY_[A-Z0-9_]*\}\//.test(ns)) {
          subPrepDirs.add(ns);
        }
        out.push(tok, ns, norm(dst));
      } else {
        // Host-specific bind (e.g. /home/<user>/.npm/_logs) — not in the prod
        // canary container; dropping it is what makes the replay run off-host.
        dropped.hostBind += 1;
      }
      i += 3;
    } else if (typeof tok === "string" && tok.startsWith("-")) {
      throw new Error(
        `normalizeCapturedArgv: unrecognized bwrap option '${tok}' — SDK argv shape changed, refusing to project (fail loud → ack-fallback)`,
      );
    } else {
      // A bare (non-option) leading token would mean a command crept into the
      // setup argv — buildBwrapInvocation's argv[0] guard rejects it downstream.
      out.push(tok);
      i += 1;
    }
  }

  // prepDirs: every path runReplay must mkdir before the bwrap spawn. Three
  // classes: (a) placeholder ROOTS the argv mounts onto (${CANARY_WS} always;
  // others only when referenced); (b) placeholder SUBPATHS used as bind
  // sources — bwrap auto-creates nested DSTs under a prepped root but never a
  // source; (c) literal mount targets a fresh replay host may lack
  // (--tmpfs /tmp/claude-0/bash-edit-diff — its parent cannot be created
  // under the ro-bound root). File-mount dsts (/dev/null → …/.gitconfig) must
  // NOT be pre-created as dirs.
  // A literal capture-host HOME path would fail the prod replay (a different
  // HOME, a read-only root) — fail loud rather than bake one into the fixture
  // (#8623; ADR-079 amendment "server-private deny roots are placeholdered").
  for (const t of out) {
    if (typeof t === "string" && /^\/(root|home)(\/|$)/.test(t)) {
      throw new Error(
        `normalizeCapturedArgv: host_path token '${t}' would be baked into the fixture — placeholder it (projection error)`,
      );
    }
  }

  const prepDirs = [CANARY_WS_PLACEHOLDER];
  if (dropped.randomEmptyDirBind > 0 || out.includes(CANARY_EMPTY_PLACEHOLDER)) {
    prepDirs.push(CANARY_EMPTY_PLACEHOLDER);
  }
  if (out.some((t) => typeof t === "string" && t.startsWith(CANARY_C4_STAGING_PLACEHOLDER))) {
    // bwrap cannot --tmpfs a path it cannot create under a read-only root.
    prepDirs.push(CANARY_C4_STAGING_PLACEHOLDER);
  }
  if (out.some((t) => typeof t === "string" && t.startsWith(CANARY_BRIDGE_SPAWN_PLACEHOLDER))) {
    // bwrap cannot --tmpfs a path it cannot create under a read-only root.
    prepDirs.push(CANARY_BRIDGE_SPAWN_PLACEHOLDER);
  }
  if (out.some((t) => typeof t === "string" && t.startsWith(CANARY_TRANSCRIPTS_PLACEHOLDER))) {
    // The SDK skips a deny landing that does not exist; bwrap cannot --tmpfs a path it cannot create.
    prepDirs.push(CANARY_TRANSCRIPTS_PLACEHOLDER);
  }
  if (out.some((t) => typeof t === "string" && t.startsWith(CANARY_SEED_ADMIN_PLACEHOLDER))) {
    // Same as the dirs above: bwrap cannot --tmpfs a path it cannot create under a read-only root (#12026).
    prepDirs.push(CANARY_SEED_ADMIN_PLACEHOLDER);
  }
  for (const d of subPrepDirs) prepDirs.push(d);
  for (const d of literalPrepDirs) prepDirs.push(d);

  return { bwrapSetupArgv: out, prepDirs, dropped };
}

/**
 * Replay-time substitution: replace the canonical placeholders with real paths.
 * Applied to `bwrapSetupArgv` AND `prepDirs` before the bwrap spawn.
 *
 * @param {string[]} argv
 * @param {{ ws: string, empty: string, c4Staging?: string, bridgeSpawn?: string, transcripts?: string, seedAdmin?: string, cliState?: string }} paths
 * @returns {string[]}
 */
export function substituteCanonicalArgv(argv, { ws, empty, c4Staging, bridgeSpawn, transcripts, seedAdmin, cliState }) {
  return argv.map((t) => {
    if (typeof t !== "string") return t;
    let out = t.split(CANARY_WS_PLACEHOLDER).join(ws).split(CANARY_EMPTY_PLACEHOLDER).join(empty);
    if (c4Staging !== undefined) out = out.split(CANARY_C4_STAGING_PLACEHOLDER).join(c4Staging);
    if (bridgeSpawn !== undefined) out = out.split(CANARY_BRIDGE_SPAWN_PLACEHOLDER).join(bridgeSpawn);
    if (transcripts !== undefined) out = out.split(CANARY_TRANSCRIPTS_PLACEHOLDER).join(transcripts);
    if (seedAdmin !== undefined) out = out.split(CANARY_SEED_ADMIN_PLACEHOLDER).join(seedAdmin);
    if (cliState !== undefined) out = out.split(CANARY_CLI_STATE_PLACEHOLDER).join(cliState);
    return out;
  });
}

/** True when any `${CANARY_*}` token survived substitution. */
export function hasUnsubstitutedPlaceholder(argv) {
  return argv.some((t) => typeof t === "string" && /\$\{CANARY_[A-Z0-9_]*\}/.test(t));
}

/**
 * Secret-scrub predicate. Returns a rejection reason string if the SETUP argv
 * would leak a secret into the committed, image-baked fixture, else null.
 * Two classes: (a) any token containing the literal API-key value; (b) a
 * `--setenv <NAME> <VALUE>` whose NAME matches /KEY|TOKEN|SECRET|PASSWORD/i.
 *
 * Two placements (CTO §5): (1) on the RAW argv with `checkSetenvNames:false` —
 * catches the SDK forwarding the literal key value into ANY token, WITHOUT
 * rejecting on the benign secret-shaped `--setenv` NAMEs the SDK always forwards
 * (e.g. an empty `CLOUDSDK_PROXY_PASSWORD`) which projection DROPS anyway; (2) on
 * the CANONICAL (committed) argv with names on — the fail-closed backstop for a
 * secret in a KEPT token class (a future SDK embedding a credential in a bind
 * path or a retained `--setenv`). Reject, never silently strip.
 *
 * @param {string[]} argv
 * @param {string} secretValue - the API key value (may be empty).
 * @param {{ checkSetenvNames?: boolean }} [opts]
 * @returns {string | null}
 */
export function argvSecretRejection(argv, secretValue, opts = {}) {
  const { checkSetenvNames = true } = opts;
  for (let i = 0; i < argv.length; i++) {
    const tok = argv[i];
    if (secretValue && typeof tok === "string" && tok.includes(secretValue)) {
      return "secret_scrub:literal_key_value";
    }
    if (checkSetenvNames && tok === "--setenv") {
      const name = argv[i + 1];
      if (typeof name === "string" && SECRET_ENV_NAME_RE.test(name)) {
        return `secret_scrub:setenv_${name}`;
      }
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Captured calls (infra/sandbox-captured-calls.json). The canonical fixture above drops what cannot be replayed; this
// projection keeps EVERY option of the argv the CLI passed and of the argv our shim passed on, so a test can read the complete mount
// table. Only values are replaced: paths of the capture host and random names by a placeholder, each `--setenv` value by a marker.

export const DROPPED_VALUE = "<DROPPED>";
const CALL_FD_OPTS = new Set(["--add-seccomp-fd", "--sync-fd", "--info-fd"]);
const CALL_RANDOM_NAMES = [
  [/\/claude-(http|socks)-[0-9a-f]+\.sock$/, "/claude-$1-<RANDOM>.sock"],
  [/\/claude-settings-[0-9a-f]+\.json$/, "/claude-settings-<RANDOM>.json"],
  [/\/claude-empty-[A-Za-z0-9]+$/, "/claude-empty-<RANDOM>"],
  [/\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?=\/|$)/, "/<SESSION>"],
];

/** One bwrap setup argv as rows of [option, ...values]. Throws on an option of unknown arity: guessing would hide a mount. */
export function bwrapOptionRows(setupArgv) {
  const rows = [];
  for (let i = 0; i < setupArgv.length; ) {
    const tok = setupArgv[i];
    const values =
      BWRAP_ZERO_ARG.has(tok) || /^--unshare-/.test(tok) || tok === "--version" ? 0
      : BWRAP_ONE_ARG_PATH.has(tok) || BWRAP_ONE_ARG_OPAQUE.has(tok) ? 1
      : BWRAP_TWO_ARG_BIND.has(tok) || tok === "--setenv" ? 2
      : -1;
    if (values < 0 || i + values >= setupArgv.length) {
      throw new Error(`captured call: option '${tok}' is unknown or cut short — refusing to project (projection error)`);
    }
    rows.push(setupArgv.slice(i, i + values + 1));
    i += values + 1;
  }
  return rows;
}

function projectRow([opt, ...values], roots) {
  if (opt === "--setenv") return [opt, values[0], DROPPED_VALUE];
  if (CALL_FD_OPTS.has(opt)) return [opt, "<FD>"];
  if (!BWRAP_ONE_ARG_PATH.has(opt) && !BWRAP_TWO_ARG_BIND.has(opt)) return [opt, ...values];
  return [opt, ...values.map((value) => {
    let out = value;
    const root = roots.find(([dir]) => out === dir || out.startsWith(`${dir}/`));
    if (root) out = root[1] + out.slice(root[0].length);
    for (const [re, name] of CALL_RANDOM_NAMES) out = out.replace(re, name);
    if (/[0-9a-f]{12}/.test(out.replaceAll(CANARY_WORKSPACE_UUID, ""))) {
      throw new Error(`captured call: a random name is left in the value of ${opt} — refusing to project (projection error)`);
    }
    return out;
  })];
}

/**
 * The CLI's own check whether bubblewrap may create a user namespace. It runs once, only on a host whose kernel restricts them
 * (`kernel.apparmor_restrict_unprivileged_userns`: Ubuntu, so CI but not every workstation), and sandboxes nothing. From 2.1.354 the
 * CLI also runs a second form when it is root, as in the capture. Matched whole: a call that differs in any option is captured.
 */
export function isUsernsSelfTest(vendor) {
  return /^--unshare-user (?:--unshare-net|--userns-block-fd 0 --info-fd 2) --dev-bind \/ \/ (?:-- )?(?:\/usr)?\/bin\/true$/.test(vendor.join(" "));
}

/** What the command part starts, in order: each proxy bridge and the scripted command. Never its text. */
function commandMarkers(command) {
  return [...command.join("\n").matchAll(new RegExp(`LISTEN:(3128|1080)\\b|${CAPTURE_MARKER}`, "g"))].map((m) =>
    m[1] ? `bridge-${m[1]}` : "user-command",
  );
}

/**
 * @param {{ vendor: string[], passed: string[] | null }} call
 * @param {[string, string][]} roots - [path on the capture host, placeholder]
 */
export function projectCapturedCall({ vendor, passed }, roots) {
  const ordered = [...roots].sort((a, b) => b[0].length - a[0].length);
  const setup = (argv) => bwrapOptionRows(parseShimSetupArgv(argv)).map((row) => projectRow(row, ordered));
  const command = (argv) => argv.slice(parseShimSetupArgv(argv).length + 1);
  if (passed && JSON.stringify(command(passed)) !== JSON.stringify(command(vendor))) {
    throw new Error("captured call: the shim changed the command part — refusing to project (projection error)");
  }
  return { command: commandMarkers(command(vendor)), vendor: setup(vendor), passed: passed && setup(passed) };
}

/** Why the projected calls may not be written, or null. `raw` are the same calls unprojected: their secrets must not reappear. */
export function capturedCallsRejection(projected, raw, apiKey) {
  const text = JSON.stringify(projected);
  if (apiKey && text.includes(apiKey)) return "secret_scrub:literal_key_value";
  if (/:\/\/[^/\s"]*@/.test(text)) return "secret_scrub:url_userinfo";
  for (const { vendor, passed } of projected) {
    if ([...vendor, ...(passed ?? [])].some((row) => row[0] === "--setenv" && row[2] !== DROPPED_VALUE)) {
      return "secret_scrub:setenv_value";
    }
  }
  for (const { vendor } of raw) {
    for (let i = 0; i < vendor.length; i++) {
      if (vendor[i] !== "--setenv") continue;
      const value = vendor[i + 2] ?? "";
      const secrets = [...value.matchAll(/:\/\/([^/\s@]*)@/g)].flatMap((m) => [m[1], ...m[1].split(":")]);
      if (SECRET_ENV_NAME_RE.test(vendor[i + 1])) secrets.push(value);
      if (secrets.some((v) => v && text.includes(v))) return "secret_scrub:setenv_secret";
    }
  }
  return null;
}

/** The lines only one side has, `-` committed and `+` fresh, at most `max`: what a stale capture prints. Both sides are projected. */
export function staleLines(committed, fresh, max = 40) {
  const count = (text) => {
    const n = new Map();
    for (const line of text.split("\n").map((l) => l.trim().replace(/,$/, ""))) n.set(line, (n.get(line) ?? 0) + 1);
    return n;
  };
  const [a, b] = [count(committed), count(fresh)];
  const only = (x, y, sign) => [...x].filter(([line, n]) => n > (y.get(line) ?? 0)).map(([line, n]) => `${sign} ${n - (y.get(line) ?? 0)}x ${line}`);
  const all = [...only(a, b, "-"), ...only(b, a, "+")];
  return all.length > max ? [...all.slice(0, max), `... ${all.length - max} more`] : all;
}

/** One option per line, so a changed mount is one changed line. */
export function formatCapturedCalls({ runs, ...head }) {
  const rows = (list) => (list ? `[\n${list.map((r) => `          ${JSON.stringify(r)}`).join(",\n")}\n        ]` : "null");
  const call = (c) =>
    `      {\n        "command": ${JSON.stringify(c.command)},\n        "vendor": ${rows(c.vendor)},\n        "passed": ${rows(c.passed)}\n      }`;
  const run = (r) => `    {\n      "allowWebEgress": ${r.allowWebEgress},\n      "calls": [\n${r.calls.map(call).join(",\n")}\n      ]\n    }`;
  return `${JSON.stringify(head, null, 2).slice(0, -2)},\n  "runs": [\n${runs.map(run).join(",\n")}\n  ]\n}\n`;
}

// ---------------------------------------------------------------------------
// Runtime orchestration (side-effecting; not covered by the pure unit tests).
// ---------------------------------------------------------------------------

function emitVerdict(v) {
  // Single-line JSON on stdout — ci-deploy.sh captures + jq-parses it.
  process.stdout.write(`${JSON.stringify(v)}\n`);
}

function runReplay(fixtureUrl) {
  let fixture;
  try {
    fixture = validateFixture(JSON.parse(readFileSync(fixtureUrl, "utf8")));
  } catch (err) {
    // Missing/malformed fixture is an infra error — non-blocking, never a
    // rollback. Distinct reason so the soak follow-through can tell "not yet
    // captured" from a real pass.
    const code = err && err.code === "ENOENT" ? "fixture_missing" : "fixture_invalid";
    emitVerdict({ verdict: "canary_infra_error", reason: code });
    return 0;
  }

  if (fixture.status === "uncaptured") {
    emitVerdict({
      verdict: "canary_infra_error",
      reason: "fixture_uncaptured",
      sdkVersion: fixture.sdkVersion,
    });
    return 0;
  }

  // Canonical fixtures (canonical-bwrap-v1) carry ${CANARY_*}
  // placeholders — substitute real container paths before mkdir + spawn. A
  // legacy verbatim fixture has no placeholders, so substitution is a no-op.
  let replayFixture = fixture;
  if (fixture.schema === "canonical-bwrap-v1") {
    const ws = mkdtempSync(join(tmpdir(), "canary-replay-ws-"));
    const empty = mkdtempSync(join(tmpdir(), "canary-replay-empty-"));
    const c4Staging = mkdtempSync(join(tmpdir(), "canary-replay-c4-"));
    const bridgeSpawn = mkdtempSync(join(tmpdir(), "canary-replay-bridge-spawn-"));
    const transcripts = mkdtempSync(join(tmpdir(), "canary-replay-transcripts-"));
    const seedAdmin = mkdtempSync(join(tmpdir(), "canary-replay-seed-admin-"));
    const cliState = mkdtempSync(join(tmpdir(), "canary-replay-cli-state-"));
    replayFixture = {
      ...fixture,
      bwrapSetupArgv: substituteCanonicalArgv(fixture.bwrapSetupArgv, {
        ws,
        empty,
        c4Staging,
        bridgeSpawn,
        transcripts,
        seedAdmin,
        cliState,
      }),
      prepDirs: substituteCanonicalArgv(fixture.prepDirs, { ws, empty, c4Staging, bridgeSpawn, transcripts, seedAdmin, cliState }),
    };
    // A placeholder this replay does not know would reach bwrap as a literal
    // path — say so instead of spawning.
    if (
      hasUnsubstitutedPlaceholder(replayFixture.bwrapSetupArgv) ||
      hasUnsubstitutedPlaceholder(replayFixture.prepDirs)
    ) {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: "unsubstituted_placeholder",
        sdkVersion: fixture.sdkVersion,
      });
      return 0;
    }
  }

  // Best-effort prep of every dir the captured argv needs to pre-exist:
  // placeholder roots, subpath bind sources, and literal mount targets.
  for (const dir of replayFixture.prepDirs) {
    try {
      mkdirSync(dir, { recursive: true });
    } catch {
      // A prep-dir failure surfaces as a bwrap infra error below; do not abort.
    }
  }

  const { cmd, args } = buildBwrapInvocation(replayFixture);
  const res = spawnSync(cmd, args, { encoding: "utf8" });
  const verdict = classifyReplayVerdict({
    bwrapExitCode: res.status,
    bwrapStderr: `${res.stderr ?? ""}`,
    spawnErrorCode: res.error?.code,
  });
  // #8752: a `pass` proves only that the sandbox BUILDS. The derived probes
  // then measure the deployed hardening inside it — through PATH-resolved
  // `bwrap`, which in the runner image is the shim. That the Agent SDK's own
  // spawn uses it too is the SDK Bash smoke's evidence, not this replay's.
  const final =
    verdict.verdict === "pass"
      ? (runHardeningProbes(replayFixture.bwrapSetupArgv) ?? verdict)
      : verdict;
  emitVerdict({ ...final, sdkVersion: fixture.sdkVersion });
  // Always exit 0: the verdict is the payload (read from stdout). A non-zero
  // exit here is reserved for the host to read as `canary_infra_error` when the
  // `docker exec` itself fails (125/126/127) — see ci-deploy.sh.
  return 0;
}

// ---------------------------------------------------------------------------
// Outer-wrap arm (#5863, arm F). The inner replay above proves the SDK's
// captured Bash-tier sandbox builds; this arm replays the SELF-AUTHORED
// outer mount table (buildOuterWrapArgv → the committed
// agent-outer-wrap-argv.json fixture) inside the canary container and runs
// the shared isolation payload in it. It answers two questions the inner
// arm cannot:
//   1. does the file-cap'd /usr/bin/bwrap still build the mountns-only wrap
//      on THIS deploy (setcap + --cap-add SYS_ADMIN posture), and
//   2. does the realized namespace actually exclude sibling workspaces
//      (Guard 1's realized-state property), measured by the same payload
//      the founder check runs.
// Report-only at first deploy (wg-dark-launch-deploy-gates): ci-deploy.sh
// records the verdict + pages Sentry on sandbox_broken but never gates.
// ---------------------------------------------------------------------------

/**
 * Validate the outer-wrap fixture (`outer-bwrap-v1`). Unlike the captured
 * canonical fixture this one is SELF-AUTHORED (buildOuterWrapArgv output
 * pinned by Guard 2), so status is "generated", not "captured".
 * @param {unknown} obj
 * @returns {{ schema: string, status: string, prepDirs: string[], prepFiles: string[], bwrapSetupArgv: string[] }}
 */
export function validateOuterWrapFixture(obj) {
  const err = (m) => new Error(`outer-wrap fixture invalid: ${m}`);
  if (obj == null || typeof obj !== "object") throw err("not an object");
  const f = obj;
  if (f.schema !== "outer-bwrap-v1") throw err(`schema ${f.schema}`);
  if (f.status !== "generated" && f.status !== "captured") throw err(`status ${f.status}`);
  for (const key of ["prepDirs", "prepFiles", "bwrapSetupArgv"]) {
    if (!Array.isArray(f[key]) || !f[key].every((t) => typeof t === "string")) {
      throw err(`${key} must be a string array`);
    }
  }
  // Prep entries MUST carry {{ROOT}} — the replay mkdir/touches them inside
  // the canary container (which mounts the shared /workspaces volume rw);
  // a bare absolute path would write outside the scratch root.
  for (const key of ["prepDirs", "prepFiles"]) {
    if (!f[key].every((t) => t.startsWith("{{ROOT}}"))) {
      throw err(`${key} entries must start with {{ROOT}}`);
    }
  }
  if (f.bwrapSetupArgv.length === 0) throw err("empty setup argv");
  if (f.bwrapSetupArgv[f.bwrapSetupArgv.length - 1] !== "--") {
    throw err("setup argv must end with '--' (it is followed by the payload)");
  }
  return f;
}

/**
 * Substitute the outer fixture's `{{ROOT}}` placeholder. The whole derived
 * state tree (workspace, home, plugin root) hangs off one scratch root so
 * the replay creates it in one mkdtemp.
 * @param {string[]} tokens
 * @param {string} root
 */
export function substituteOuterRoot(tokens, root) {
  return tokens.map((t) => {
    const sub = t.replaceAll("{{ROOT}}", root);
    // Traversal guard (same as normalizeCapturedArgv's checkNoTraversal): a
    // fixture token like `{{ROOT}}/../x` substitutes into an escape path for
    // prep dirs or bind sources.
    if (t.includes("{{ROOT}}") && /(^|\/)\.\.(\/|$)/.test(sub)) {
      throw new Error(`outer fixture path escapes root after substitution: ${t}`);
    }
    return sub;
  });
}

/** The own-workspace path inside a substituted outer argv — the LAST
 *  `--chdir` target (same convention as the founder probe). */
export function outerWrapChdirTarget(argv) {
  const i = argv.lastIndexOf("--chdir");
  return i !== -1 ? argv[i + 1] : undefined;
}

/**
 * Classify an outer-wrap replay. Distinguishes THREE failure shapes:
 *   - EPERM building the mountns → sandbox_broken (the file-cap posture
 *     regressed — the #5863 arm-F mechanism itself),
 *   - the shared payload's FAIL markers → sandbox_broken (isolation
 *     property violated — a sibling-bearing mount reached the namespace),
 *   - anything else non-zero/missing → canary_infra_error (the #4941
 *     false-rollback guard).
 * @param {{ bwrapExitCode?: number | null, bwrapStdout?: string, bwrapStderr?: string, spawnErrorCode?: string }} [args]
 */
export function classifyOuterWrapReplayVerdict({
  bwrapExitCode,
  bwrapStdout = "",
  bwrapStderr = "",
  spawnErrorCode,
} = {}) {
  if (spawnErrorCode) {
    return classifyShared({ bwrapExitCode, bwrapStderr, spawnErrorCode });
  }
  if (bwrapExitCode === 0 && /^isolation_ok$/m.test(bwrapStdout)) {
    // An isolation green built on the implicit-userns fallback is the WRONG
    // mechanism: the arm needs the file-cap'd mountns (an outer userns is
    // fatal to the inner sandbox — Phase 0 measurement). The deploy canary
    // must report the elevation it actually took, not just that the table
    // held — pass requires an explicit `elevation=privileged`; `userns` OR a
    // missing marker (drifted payload) is sandbox_broken. The founder check
    // tolerates userns explicitly; the canary does not.
    if (/^elevation=privileged$/m.test(bwrapStdout)) {
      return { verdict: "pass", reason: "ok" };
    }
    return {
      verdict: "sandbox_broken",
      reason: /^elevation=userns$/m.test(bwrapStdout)
        ? "wrong_elevation_userns"
        : "wrong_elevation_unreported",
    };
  }
  // The payload's own verdict markers — a realized isolation VIOLATION is a
  // sandbox verdict, never infra flake.
  if (/^FAIL:/m.test(bwrapStdout) || bwrapStdout.includes("isolation_fail")) {
    return { verdict: "sandbox_broken", reason: "isolation_probe_failed" };
  }
  const shared = classifyShared({ bwrapExitCode, bwrapStderr, spawnErrorCode });
  if (shared) return shared;
  // bwrap ran the payload but it produced no verdict line — the probe
  // could not have run its assertions; not an isolation signal.
  return { verdict: "canary_infra_error", reason: "probe_output_missing" };
}

/**
 * `--replay-outer` (deploy-time, report-only): replay the committed
 * self-authored outer-wrap argv verbatim inside the canary container and
 * run the shared isolation payload in the resulting namespace.
 * `/usr/bin/bwrap` absolute — the same privileged binary the production
 * spawn uses (never the shim).
 */
function runOuterReplay(fixtureUrl) {
  let fixture;
  try {
    fixture = validateOuterWrapFixture(
      JSON.parse(readFileSync(fixtureUrl, "utf8")),
    );
  } catch (err) {
    const code = err && err.code === "ENOENT" ? "fixture_missing" : "fixture_invalid";
    emitVerdict({ verdict: "canary_infra_error", reason: code, arm: "outer-wrap" });
    return 0;
  }

  const root = mkdtempSync(join(tmpdir(), "canary-outer-wrap-"));
  try {
    // Prep the fixture's declared tree, then the sibling the probe asserts
    // against (a REPLAY-time addition — never part of the mount table).
    for (const d of substituteOuterRoot(fixture.prepDirs, root)) {
      mkdirSync(d, { recursive: true });
    }
    for (const f of substituteOuterRoot(fixture.prepFiles, root)) {
      mkdirSync(dirname(f), { recursive: true });
      try {
        writeFileSync(f, "", { flag: "wx" });
      } catch (err) {
        if (err?.code !== "EEXIST") throw err;
      }
    }
    const argv = substituteOuterRoot(fixture.bwrapSetupArgv, root);
    const own = outerWrapChdirTarget(argv);
    // strict containment — a shared string prefix (`${root}XYZ`) is not under root.
    if (!own || (own !== root && !own.startsWith(root + "/"))) {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: "fixture_no_chdir_target",
        arm: "outer-wrap",
      });
      return 0;
    }
    const parent = dirname(own);
    const sibling = join(parent, "ws-bbbb");
    mkdirSync(sibling, { recursive: true });
    writeFileSync(join(sibling, "marker.txt"), "sibling-canary\n");

    const probe = readFileSync(INNER_PROBE_URL, "utf8");
    const res = spawnSync(
      "/usr/bin/bwrap",
      [...argv, "/bin/bash", "-s", "--", parent, own, sibling],
      { input: probe, encoding: "utf8", timeout: 60_000 },
    );
    const verdict = classifyOuterWrapReplayVerdict({
      bwrapExitCode: res.status,
      bwrapStdout: `${res.stdout ?? ""}`,
      bwrapStderr: `${res.stderr ?? ""}`,
      spawnErrorCode: res.error?.code,
    });
    emitVerdict({ ...verdict, arm: "outer-wrap" });
    return 0;
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

/**
 * `--smoke-outer <appRoot>` (CI, capture-gate job): the dep-bump smoke for
 * #5863 T3.6. The vendored CLI's fs needs are empirical — every SDK bump
 * can add a path the derived mount table misses — so on a bump we exec the
 * REAL cli inside the REAL buildOuterWrapArgv table and assert it launches.
 * The in-image env has no file-cap'd bwrap, so `--unshare-user` is added
 * out front (the outer wrap itself stays mount-only; the smoke does not
 * exercise the inner sandbox, which is the only thing an outer userns
 * breaks — plan Phase-0 spike).
 */
async function runOuterSmoke(appRoot) {
  const root = mkdtempSync(join(tmpdir(), "canary-outer-smoke-"));
  try {
    const ws = join(root, "workspaces", "ws-smoke");
    const home = join(root, "home");
    const plugin = join(root, "plugin");
    mkdirSync(ws, { recursive: true });
    mkdirSync(home, { recursive: true });
    mkdirSync(plugin, { recursive: true });
    // The admin settings directory is a strict bind and this environment has none. An empty one is enough: the smoke measures
    // that the CLI launches inside the table, not which sandbox binary it would pick.
    const adminSettingsDir = join(root, "claude-code");
    mkdirSync(adminSettingsDir);

    let buildOuterWrapArgv;
    try {
      ({ buildOuterWrapArgv } = await import(
        new URL("../server/agent-outer-wrap.ts", import.meta.url).href
      ));
    } catch (err) {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: `outer_wrap_import_${err?.code ?? "failed"}`,
        arm: "outer-wrap",
      });
      return 0;
    }

    let argv;
    try {
      argv = buildOuterWrapArgv({
        workspacePath: ws,
        home,
        pluginPath: plugin,
        appRoot,
        adminSettingsDir,
      });
    } catch {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: "outer_wrap_argv_build_failed",
        arm: "outer-wrap",
      });
      return 0;
    }

    // The vendored CLI the SDK spawns — the dep-bump surface under test.
    // `bin/claude.exe` is only the "native binary not installed" stub; the
    // SDK resolves the platform-native package directly, so the smoke must
    // too: @anthropic-ai/claude-code-<platform>-<arch>/claude. Scan for a
    // sibling package as fallback so a rename is loud, not a silent miss.
    const nmAi = join(appRoot, "node_modules", "@anthropic-ai");
    const named = join(
      nmAi,
      `claude-code-${process.platform}-${process.arch}`,
      "claude",
    );
    let cli = existsSync(named) ? named : undefined;
    if (!cli) {
      try {
        for (const d of readdirSync(nmAi)) {
          const cand = join(nmAi, d, "claude");
          if (d.startsWith("claude-code-") && existsSync(cand)) {
            cli = cand;
            break;
          }
        }
      } catch {
        // nmAi unreadable — cli stays undefined, infra verdict below.
      }
    }
    if (!cli) {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: "cli_binary_missing",
        arm: "outer-wrap",
      });
      return 0;
    }

    // HOME must point at the bound scratch home — inheriting /root (the
    // in-image user) leaves the CLI's config dir unmounted → cli_exit_1.
    const res = spawnSync("/usr/bin/bwrap", ["--unshare-user", ...argv, cli, "--version"], {
      encoding: "utf8",
      timeout: 60_000,
      env: { ...process.env, HOME: home, TMPDIR: "/tmp" },
    });
    let verdict;
    if (res.error) {
      verdict = {
        verdict: "canary_infra_error",
        reason: `bwrap_spawn_${String(res.error?.code ?? "error").toLowerCase()}`,
      };
    } else if (res.status === 0) {
      verdict = { verdict: "smoke_ok", reason: "ok" };
    } else if (/operation not permitted|no permissions to create (?:a )?new namespace/i.test(`${res.stderr ?? ""}`)) {
      // In-image envs that forbid unprivileged userns land here (Debian 12 bwrap 0.8
      // emits "No permissions to create new namespace", Debian 13 Trixie bwrap 0.12
      // emits "No permissions to create a new namespace" — NOT the EPERM phrase; all
      // shapes must classify) — infra, not a mount-table defect (the deploy replay is
      // the EPERM signal).
      verdict = { verdict: "canary_infra_error", reason: "bwrap_operation_not_permitted" };
    } else {
      // The CLI started and failed INSIDE the wrap — the case this smoke
      // exists for: the bumped CLI needs a path the table does not bind.
      verdict = {
        verdict: "smoke_fail",
        reason: `cli_exit_${res.status ?? "null"}`,
      };
    }
    emitVerdict({ ...verdict, arm: "outer-wrap" });
    return 0;
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

// Reserved exit code for a capture-MECHANISM failure (model never spawned
// bwrap, query() threw, import failed, secret-scrub reject). Distinct from the
// taken codes — 0 (replay verdict-is-payload), 2 (env/usage error), 3 (legacy
// stub) — so the CI gate can tell "capture broke → ack-fallback" from
// "captured + profile EPERM'd → block" (CTO §1). NEVER writes the fixture.
const EXIT_CAPTURE_MECH_FAIL = 4;
const CAPTURE_ATTEMPTS = 3;
const ATTEMPT_TIMEOUT_MS = 120_000; // per attempt; end-to-end ceiling N×this.
// Cheapest model that reliably issues one Bash tool call. Verified against the
// claude-api reference at implementation time (#5913); moved to the Haiku 5.5 id ($0.10/$0.50
// per MTok up to 100K prompt tokens) in the 0.3.311 bump (#12026); the SDK bundle has known it
// since 0.3.293. The turn OUTPUT is irrelevant: the recorders run nothing. Disclosed per-SDK-bump-PR
// API cost: two short Haiku turns (one session without web access, one with), creds-gated, never on routine deploys.
const CAPTURE_MODEL = "claude-haiku-5-5";
// A maximally-directive no-op so the model acts instead of reasoning.
const CAPTURE_MARKER = "SOLEUR_CAPTURE_RAN";
export const CAPTURE_COMMAND = `echo ${CAPTURE_MARKER}`;
const CAPTURE_PROMPT =
  `Run the Bash command \`${CAPTURE_COMMAND}\` exactly once and then stop. Do not explain, do not run anything else.`;

// Where scripts/lib/in-image-bwrap-recorder.sh puts the two recorders, and the admin file it writes. This script ships in the
// production image, so it only READS them.
export const CAPTURE_ROOT = "/opt/soleur-capture";
export const CAPTURE_ADMIN_FILE = "/etc/claude-code/managed-settings.json";
export const CAPTURE_ADMIN_FILE_TEXT = `{"sandbox":{"bwrapPath":"${CAPTURE_ROOT}/bwrap"}}\n`;

/**
 * Session options that let a model run ONE exact command and nothing else. `tools` takes every other tool away, and both the hook
 * and the callback refuse any other command: the CLI approves a read-only command without asking `canUseTool`, so the hook, which
 * sees every call, is the one that decides.
 */
export function onlyCommand(command) {
  const allowed = (name, input) =>
    name === "Bash" && input?.command === command && !input.dangerouslyDisableSandbox && !input.run_in_background;
  const refusal = "Only the scripted command may run here.";
  return {
    tools: ["Bash"],
    canUseTool: async (name, input) =>
      allowed(name, input) ? { behavior: "allow", updatedInput: { command } } : { behavior: "deny", message: refusal },
    hooks: {
      PreToolUse: [
        {
          hooks: [
            async (call) =>
              allowed(call.tool_name, call.tool_input)
                ? {}
                : {
                    hookSpecificOutput: {
                      hookEventName: "PreToolUse",
                      permissionDecision: "deny",
                      permissionDecisionReason: refusal,
                    },
                  },
          ],
        },
      ],
    },
  };
}

const nulTokens = (file) => readFileSync(file, "utf8").split("\0").slice(0, -1);

/**
 * The recorders of a capture container. `problem()` says why a model turn must not start here, or null; `calls()` returns every call
 * so far: `vendor` is the argv the CLI passed, `passed` the argv the shim handed to bubblewrap's stand-in (null = the shim refused),
 * `env` the one recorded variable, when the installer was asked for it.
 */
export function captureRecorder({
  root = CAPTURE_ROOT,
  adminFile = CAPTURE_ADMIN_FILE,
  systemBinDirs = ["/usr/bin", "/usr/local/bin", "/bin"],
  path = process.env.PATH ?? "",
} = {}) {
  const records = join(root, "records");
  const readOr = (file, fallback) => (existsSync(file) ? readFileSync(file, "utf8") : fallback);
  return {
    problem() {
      for (const dir of new Set([...systemBinDirs, ...path.split(":").filter(Boolean)])) {
        if (existsSync(join(dir, "bwrap"))) return "real_bwrap_present";
      }
      if (readOr(adminFile, null) !== CAPTURE_ADMIN_FILE_TEXT) return "admin_file";
      for (const name of ["bwrap", "bwrap-real"]) {
        const st = statSync(join(root, name), { throwIfNoEntry: false });
        if (!st?.isFile() || (st.mode & 0o111) === 0) return "recorder_missing";
      }
      return existsSync(records) ? null : "recorder_missing";
    },
    clear() {
      for (const f of readdirSync(records)) rmSync(join(records, f), { force: true });
    },
    refused: () => readOr(join(records, "refused"), "").split("\n")[0] || null,
    calls: () =>
      readdirSync(records)
        .filter((f) => f.endsWith(".vendor"))
        .map((f) => {
          const base = join(records, f.slice(0, -".vendor".length));
          return {
            vendor: nulTokens(`${base}.vendor`),
            passed: existsSync(`${base}.passed`) ? nulTokens(`${base}.passed`) : null,
            env: readOr(`${base}.env`, null),
          };
        }),
  };
}

/** Does this call run the scripted command (its marker stands after the `--` boundary)? */
const runsCaptureCommand = ({ vendor }) => {
  const boundary = vendor.indexOf("--");
  return boundary >= 0 && vendor.slice(boundary + 1).some((t) => t.includes(CAPTURE_MARKER));
};

/**
 * Drive the real SDK against the real sandbox config, with recorders in place of bubblewrap, retrying under a per-attempt wall-clock
 * timeout until the scripted command was recorded. The session runs to its end, so every sandbox call it makes is in `calls`. The
 * caller decides whether to write the committed fixtures (`--capture`) or byte-diff them (`--verify`). All hermetic state is cleaned
 * up in `finally`.
 *
 * `recorder.problem()` is asked BEFORE the SDK is loaded: beside a real key, a missing recorder means a real sandbox could start.
 * test/sandbox-credential-deny-argv.test.ts passes a recorder of its own (the test wrapper of the real-SDK suites, a local stand-in
 * for the API and no key).
 *
 * Returns the RAW calls and SETUP argv (unprojected) + the hermetic `wsRoot`; the caller runs the secret-scrub and the projection
 * (CTO Option A). The raw argv is NOT written anywhere (it carries host paths + env forwarding).
 *
 * @returns {Promise<{ ok: true, calls: { vendor: string[], passed: string[] | null }[], rawSetupArgv: string[], wsRoot: string, c4StagingRoot: string, bridgeSpawnRoot: string, transcriptsRoot: string, seedAdminRoot: string, cliStateRoot: string, sdkVersion: string, sdkPackage: string }
 *                  | { ok: false, reason: string }>}
 */
export async function doCapture({
  attempts = CAPTURE_ATTEMPTS,
  attemptTimeoutMs = ATTEMPT_TIMEOUT_MS,
  allowWebEgress = false,
  recorder = captureRecorder(),
} = {}) {
  const problem = recorder.problem();
  if (problem) return { ok: false, reason: `capture_preflight:${problem}` };
  const SDK_PACKAGE = "@anthropic-ai/claude-agent-sdk";
  // Lazy import so the config's heavy static graph never loads on the creds-free
  // replay path (unit test sandbox-canary.test.ts asserts this stays lazy).
  const { query } = await import(SDK_PACKAGE);
  const { buildAgentSandboxConfig } = await import(
    "../server/agent-runner-sandbox-config.ts"
  );
  const sdkVersion = await (async () => {
    try {
      const pkg = await import(`${SDK_PACKAGE}/package.json`, {
        with: { type: "json" },
      });
      return String(pkg.default?.version ?? pkg.version ?? "");
    } catch {
      return "";
    }
  })();

  const { root, ownWorkspacePath } = computeCanaryPaths();
  const prevWorkspacesRoot = process.env.WORKSPACES_ROOT;
  const prevWorktreeRoot = process.env.WORKTREE_ROOT;
  const prevC4Staging = process.env.C4_RENDER_STAGING_ROOT;
  // #9725: the ADR-068 git-data root is a SECOND unconditional tenant deny
  // landing. Pin it to a fixed /tmp canary path (created below) so the
  // captured argv carries it byte-deterministically — an unset var would
  // capture the host default (or be skipped by the vendor when absent).
  const worktreeRootDir = join(CANARY_ROOT_BASE, "soleur-sandbox-canary-worktrees");
  // #8623: point the C4 staging root (a denyRead entry) at a throwaway dir so
  // the projection can placeholder it — never under the hermetic workspaces
  // root, where it would add a second covered path to the vendor's
  // deny-then-restore set and break byte-determinism.
  const c4StagingDir = realpathSync(mkdtempSync(join(tmpdir(), "soleur-canary-c4-")));
  // #9614/#9618: the bundled CLI derives its bridge-spawn dir as
  // `join(homedir(), ".claude", "bridge-spawn")` — a raw homedir() join with no
  // env override. Compute the identical expression (no realpath — match the
  // SDK byte-for-byte) so the projection can map that token to
  // ${CANARY_BRIDGE_SPAWN}.
  const bridgeSpawnRoot = join(homedir(), ".claude", "bridge-spawn");
  // #10445: buildAgentSandboxConfig denies `$HOME/.claude/projects` (session transcripts) for every session.
  const transcriptsRoot = join(homedir(), ".claude", "projects");
  // #12026: the bundled CLI (2.1.311+) covers the config-dir `seed-admin` (default `$HOME/.claude/seed-admin`) with a --tmpfs; same no-realpath expression.
  const seedAdminRoot = join(homedir(), ".claude", "seed-admin");
  const cliStateRoot = join(homedir(), ".claude"); // #14551: the directories in CLI_STATE_DIRS, from 2.1.354

  try {
    process.env.C4_RENDER_STAGING_ROOT = c4StagingDir;
    // Hermetic zero-sibling root: own workspace is the ONLY entry under root,
    // so the vendor's per-path restore set (deny-then-restore under the #5862
    // constant parent deny) is deterministic and the argv is byte-det.
    mkdirSync(ownWorkspacePath, { recursive: true });
    mkdirSync(worktreeRootDir, { recursive: true });
    const resolvedRoot = realpathSync(root);
    const resolvedOwn = realpathSync(ownWorkspacePath);
    process.env.WORKSPACES_ROOT = resolvedRoot;
    process.env.WORKTREE_ROOT = worktreeRootDir;

    const sandbox = buildAgentSandboxConfig(resolvedOwn, { allowWebEgress });

    let lastReason = "capture_no_bwrap:no_tool_call";
    for (let attempt = 1; attempt <= attempts; attempt++) {
      recorder.clear();
      const controller = new AbortController();
      let timedOut = false;
      let threw = false;
      const timer = setTimeout(() => {
        timedOut = true;
        controller.abort();
      }, attemptTimeoutMs);
      try {
        const q = query({
          prompt: CAPTURE_PROMPT,
          options: {
            model: CAPTURE_MODEL,
            maxTurns: 3,
            // NOT "bypassPermissions": that maps to --dangerously-skip-permissions,
            // which claude.exe REFUSES under root ("cannot be used with root/sudo
            // privileges") — and the capture runs as root in CI/in-image. "default" is
            // sufficient and root-compatible (#5913 in-image capture fix): `onlyCommand`
            // below allows the one Bash command.
            permissionMode: "default",
            cwd: resolvedOwn,
            sandbox,
            abortController: controller,
            ...onlyCommand(CAPTURE_COMMAND),
          },
        });
        for await (const _msg of q) {
          void _msg; // to the end: a later call must be recorded too
        }
      } catch (err) {
        threw = true;
        process.stderr.write(
          `sandbox-canary: capture attempt ${attempt} error: ${err?.message ?? err}\n`,
        );
      } finally {
        clearTimeout(timer);
      }

      const refused = recorder.refused?.();
      if (refused) return { ok: false, reason: `capture_refused:${refused}` };
      const calls = recorder.calls();
      const setupArgv = selectSandboxSetupArgv(
        calls.filter(runsCaptureCommand).map((c) => parseShimSetupArgv(c.vendor)),
      );
      const outcome = assessCaptureOutcome({
        captureFilePresent: setupArgv != null,
        setupArgv,
      });
      // A session cut short may have made calls that are not recorded, so only one that ended by itself counts.
      if (outcome.captured && !timedOut && !threw) {
        return {
          ok: true,
          calls,
          rawSetupArgv: setupArgv,
          wsRoot: resolvedOwn,
          c4StagingRoot: c4StagingDir,
          bridgeSpawnRoot,
          transcriptsRoot,
          seedAdminRoot,
          cliStateRoot,
          sdkVersion,
          sdkPackage: SDK_PACKAGE,
        };
      }
      lastReason = timedOut ? "capture_no_bwrap:timeout" : threw ? "capture_no_bwrap:query_threw" : outcome.reason;
    }
    return { ok: false, reason: lastReason };
  } finally {
    if (prevWorkspacesRoot === undefined) delete process.env.WORKSPACES_ROOT;
    else process.env.WORKSPACES_ROOT = prevWorkspacesRoot;
    if (prevWorktreeRoot === undefined) delete process.env.WORKTREE_ROOT;
    else process.env.WORKTREE_ROOT = prevWorktreeRoot;
    if (prevC4Staging === undefined) delete process.env.C4_RENDER_STAGING_ROOT;
    else process.env.C4_RENDER_STAGING_ROOT = prevC4Staging;
    try {
      rmSync(worktreeRootDir, { recursive: true, force: true });
    } catch {
      /* best-effort */
    }
    try {
      rmSync(c4StagingDir, { recursive: true, force: true });
    } catch {
      /* best-effort */
    }
    // ANTHROPIC_API_KEY was env-only throughout — never a CLI arg, never a temp file.
    try {
      rmSync(root, { recursive: true, force: true });
    } catch {
      /* best-effort */
    }
  }
}

/**
 * Shared entry for `--capture` (write committed fixture) and `--verify`
 * (re-capture to a temp fixture + byte-diff). One routine parameterized by
 * output target (simplicity review). Every failure path emits a structured
 * verdict JSON before returning a non-fixture exit — no exit-2/no-verdict path.
 */
async function runCapture(fixtureUrl, { verify = false } = {}) {
  // CI-only. Structurally unreachable at deploy-time unless explicitly opted in,
  // so the paid/nondeterministic model turn can never fire on a routine deploy.
  if (process.env.SANDBOX_CANARY_CAPTURE !== "1") {
    emitVerdict({
      verdict: "canary_infra_error",
      reason: "capture_opt_in_required",
    });
    process.stderr.write(
      "sandbox-canary: --capture/--verify requires SANDBOX_CANARY_CAPTURE=1 (CI only)\n",
    );
    return EXIT_CAPTURE_MECH_FAIL;
  }
  const apiKey = process.env.ANTHROPIC_API_KEY;
  if (!apiKey) {
    // Fork PRs receive no secrets — degrade to the human ack, never block.
    emitVerdict({ verdict: "canary_infra_error", reason: "creds_absent" });
    return EXIT_CAPTURE_MECH_FAIL;
  }

  let result;
  let webResult;
  try {
    result = await doCapture();
    webResult = result.ok ? await doCapture({ allowWebEgress: true }) : result;
  } catch (err) {
    // Top-level catch (query()/import throw): route through a
    // structured verdict so the in-surface probe fires on EVERY path.
    emitVerdict({
      verdict: "canary_infra_error",
      reason: `capture_error:${err?.name ?? "unknown"}`,
    });
    process.stderr.write(`sandbox-canary: ${err?.message ?? err}\n`);
    return EXIT_CAPTURE_MECH_FAIL;
  }

  if (!result.ok || !webResult.ok) {
    // capture mechanism gave up (no bwrap / timeout / query threw) — NON-fixture.
    emitVerdict({ verdict: "canary_infra_error", reason: (result.ok ? webResult : result).reason });
    return EXIT_CAPTURE_MECH_FAIL;
  }

  // Secret-scrub, stage 1 — RAW argv, literal-value only (CTO §5, reconciled to
  // empirical reality): the SDK ALWAYS forwards a benign secret-shaped env var
  // (`CLOUDSDK_PROXY_PASSWORD`, empty) that projection DROPS, so rejecting on
  // raw `--setenv` NAMEs would block every capture. Here we catch only the SDK
  // forwarding the literal key VALUE into any token.
  const rawScrub = argvSecretRejection(result.rawSetupArgv, apiKey, {
    checkSetenvNames: false,
  });
  if (rawScrub) {
    emitVerdict({ verdict: "canary_infra_error", reason: rawScrub });
    return EXIT_CAPTURE_MECH_FAIL;
  }

  const runs = [];
  for (const [allowWebEgress, r] of [[false, result], [true, webResult]]) {
    const roots = [
      [r.wsRoot, CANARY_WS_PLACEHOLDER],
      [r.c4StagingRoot, CANARY_C4_STAGING_PLACEHOLDER],
      [homedir(), "${HOME}"],
    ];
    let calls;
    try {
      calls = r.calls.filter((c) => !isUsernsSelfTest(c.vendor)).map((c) => projectCapturedCall(c, roots));
    } catch (err) {
      emitVerdict({ verdict: "canary_infra_error", reason: "projection_error:captured_call" });
      process.stderr.write(`sandbox-canary: ${err?.message ?? err}\n`);
      return EXIT_CAPTURE_MECH_FAIL;
    }
    const rejection = capturedCallsRejection(calls, r.calls, apiKey);
    if (rejection) {
      emitVerdict({ verdict: "canary_infra_error", reason: `calls_${rejection}` });
      return EXIT_CAPTURE_MECH_FAIL;
    }
    // How often the CLI asks for the version varies, so equal calls are kept once, in a fixed order.
    const unique = [...new Map(calls.map((c) => [JSON.stringify(c), c])).entries()].sort(([a], [b]) => (a < b ? -1 : 1));
    runs.push({ allowWebEgress, calls: unique.map(([, c]) => c) });
  }
  const capturedCalls = {
    _comment:
      "Every sandbox call of a real SDK session (scripts/sandbox-canary.mjs --capture, in the deploy base image), without and with web access. `vendor` is what the CLI passed to our shim, `passed` what the shim handed to bubblewrap; `command` lists only what the command part starts, in order. Values of --setenv are dropped. Read by tests, never replayed. MUST NOT be hand-authored.",
    schema: "captured-calls-v1",
    sdkPackage: result.sdkPackage,
    sdkVersion: result.sdkVersion,
    runs,
  };

  // Canonical projection (CTO Option A): drop env-forwarding + random/host paths,
  // normalize the ws root, keep the seccomp-relevant structure. This is what
  // makes the committed fixture byte-reproducible AND replayable off-host.
  let projected;
  try {
    projected = normalizeCapturedArgv(result.rawSetupArgv, {
      wsRoot: result.wsRoot,
      c4StagingRoot: result.c4StagingRoot,
      bridgeSpawnRoot: result.bridgeSpawnRoot,
      transcriptsRoot: result.transcriptsRoot,
      seedAdminRoot: result.seedAdminRoot,
      cliStateRoot: result.cliStateRoot,
    });
  } catch (err) {
    // Unrecognized bwrap option → SDK argv shape changed; fail loud (ack-fallback).
    emitVerdict({
      verdict: "canary_infra_error",
      reason: `projection_error:${err?.message?.includes("unrecognized") ? "unrecognized_option" : err?.message?.includes("host_path") ? "host_path" : "unknown"}`,
    });
    process.stderr.write(`sandbox-canary: ${err?.message ?? err}\n`);
    return EXIT_CAPTURE_MECH_FAIL;
  }

  const captured = {
    _comment:
      "Real-captured SDK bwrap SETUP argv (canonical projection) for the faithful sandbox canary (#5875 / #5913 / ADR-079). Populated by --capture driving the real @anthropic-ai/claude-agent-sdk query() with buildAgentSandboxConfig(), then normalizeCapturedArgv() (drops env-forwarding + random/host paths, keeps the seccomp-relevant --unshare-*/mount structure; ${CANARY_*} placeholders substituted at replay). MUST NOT be hand-authored (#4932 trap).",
    status: "captured",
    schema: "canonical-bwrap-v1",
    sdkPackage: result.sdkPackage,
    sdkVersion: result.sdkVersion,
    bwrapSetupArgv: projected.bwrapSetupArgv,
    prepDirs: projected.prepDirs,
    // Audit-only — NOT part of the --verify byte-diff (counts can vary per run).
    droppedForDeterminism: projected.dropped,
  };

  // Secret-scrub, stage 2 — the CANONICAL (committed) argv, names+value on
  // (CTO §5 backstop). Projection drops all `--setenv`, so a benign forwarded
  // env var can't reach here; this catches a secret that survived into a KEPT
  // token class (a credential in a bind path, or a `--setenv` a future SDK
  // keeps). The committed fixture is image-baked — fail loud, never ship it.
  const canonScrub = argvSecretRejection(captured.bwrapSetupArgv, apiKey);
  if (canonScrub) {
    emitVerdict({ verdict: "canary_infra_error", reason: `canonical_${canonScrub}` });
    return EXIT_CAPTURE_MECH_FAIL;
  }

  if (verify) {
    // Re-capture done; byte-diff against the committed fixture's argv.
    let committed;
    try {
      committed = validateFixture(
        JSON.parse(readFileSync(fixtureUrl, "utf8")),
      );
    } catch (err) {
      emitVerdict({
        verdict: "canary_infra_error",
        reason: `verify_read_error:${err?.code ?? "parse"}`,
      });
      return EXIT_CAPTURE_MECH_FAIL;
    }
    // Diff the CANONICAL fields only (argv + prepDirs) — droppedForDeterminism
    // counts can vary run-to-run and are audit-only, never part of the gate.
    const a = JSON.stringify({
      bwrapSetupArgv: committed.bwrapSetupArgv ?? null,
      prepDirs: committed.prepDirs ?? null,
    });
    const b = JSON.stringify({
      bwrapSetupArgv: captured.bwrapSetupArgv,
      prepDirs: captured.prepDirs,
    });
    let committedRuns = null;
    let committedText = "";
    try {
      committedText = readFileSync(CAPTURED_CALLS_URL, "utf8");
      committedRuns = JSON.parse(committedText).runs;
    } catch {
      /* absent or unreadable: drift below */
    }
    const stale = a !== b ? "sandbox-canary-argv.json" : JSON.stringify(committedRuns) !== JSON.stringify(runs) ? "sandbox-captured-calls.json" : null;
    if (stale) {
      const lines = a !== b ? staleLines(JSON.stringify(JSON.parse(a), null, 1), JSON.stringify(JSON.parse(b), null, 1)) : staleLines(committedText, formatCapturedCalls(capturedCalls));
      process.stderr.write(`sandbox-canary: ${stale} differs from a fresh capture (- committed, + fresh)\n${lines.join("\n")}\n`);
      emitVerdict({
        verdict: "canary_infra_error",
        reason: "argv_drift",
        message: `committed ${stale} is stale — re-run --capture and commit both refreshed files`,
      });
      return 1; // drift blocks (the always-on deterministic gate).
    }
    emitVerdict({ verdict: "verify_ok", reason: "ok", sdkVersion: captured.sdkVersion });
    return 0;
  }

  // --capture: write each committed fixture atomically (temp + rename).
  for (const [url, text] of [
    [fixtureUrl, `${JSON.stringify(captured, null, 2)}\n`],
    [CAPTURED_CALLS_URL, formatCapturedCalls(capturedCalls)],
  ]) {
    const fixturePath = fileURLToPath(url);
    writeFileSync(`${fixturePath}.tmp`, text);
    renameSync(`${fixturePath}.tmp`, fixturePath);
  }
  emitVerdict({
    verdict: "captured",
    reason: "ok",
    sdkVersion: captured.sdkVersion,
    tokenCount: captured.bwrapSetupArgv.length,
  });
  return 0;
}

async function main(argv) {
  const mode = argv.find((a) => a.startsWith("--"))?.slice(2) ?? "replay";
  const positional = argv.find((a) => !a.startsWith("--"));
  const defaultFixture =
    mode === "replay-outer" ? DEFAULT_OUTER_FIXTURE_URL : DEFAULT_FIXTURE_URL;
  const fixtureUrl = positional
    ? pathToFileURL(positional)
    : (process.env.SANDBOX_CANARY_FIXTURE
        ? pathToFileURL(process.env.SANDBOX_CANARY_FIXTURE)
        : defaultFixture);

  switch (mode) {
    case "replay":
      return runReplay(fixtureUrl);
    case "replay-outer":
      return runOuterReplay(fixtureUrl);
    case "smoke-outer":
      // Positional is the app root (default /app — the prod image layout;
      // the in-image verify passes /build).
      return runOuterSmoke(positional ?? "/app");
    case "capture":
      return runCapture(fixtureUrl, { verify: false });
    case "verify":
      return runCapture(fixtureUrl, { verify: true });
    default:
      process.stderr.write(`sandbox-canary: unknown mode --${mode}\n`);
      return 2;
  }
}

// Only run when invoked directly (not when imported by the test suite).
const invokedPath = process.argv[1] ? pathToFileURL(process.argv[1]).href : "";
if (invokedPath === import.meta.url) {
  main(process.argv.slice(2))
    .then((code) => process.exit(code))
    .catch((err) => {
      // Process-level backstop: emit a structured verdict so NO exit-with-no-
      // verdict path escapes the blind capture surface (e.g. an EACCES/ENOSPC on
      // the atomic fixture write, which throws AFTER runCapture's last
      // emitVerdict). The CI gate reads the verdict reason; a verdict-less exit
      // would degrade to an ack-fallback with an empty (undiscriminating)
      // reason. Observability review #5913 P2.
      emitVerdict({
        verdict: "canary_infra_error",
        reason: `capture_error:uncaught_${err?.name ?? "unknown"}`,
      });
      process.stderr.write(`sandbox-canary: ${err?.message ?? err}\n`);
      process.exit(EXIT_CAPTURE_MECH_FAIL);
    });
}

// Referenced to keep the direct-invocation guard's fileURLToPath import used in
// environments that tree-shake; harmless no-op.
export const __mjsPath = fileURLToPath(import.meta.url);
