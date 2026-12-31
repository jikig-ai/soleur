// Scripted Bash calls through the REAL Agent SDK (query()), a local stand-in for the Messages API, and whatever `bwrap` the
// CLI starts. No model, no network, no real credential. WHICH bwrap ran is never looked up: both smoke modes take the shim off
// the child's PATH, so only /etc/claude-code/managed-settings.json (`sandbox.bwrapPath`) can select it, and read the shim's
// effect from inside each of two sandboxed calls (`shimEvidence`). Three entries, one file (the production image has no TypeScript sources, so the probe is plain ESM):
//
//   runtime (SMOKE=1 and SDK_BASH_PROBE_RUNTIME=1)  The runtime Bash synthetic (infra/web-bash-synthetic.sh, ADR-079
//                          "Addendum — 2026-10-22 (#10455 b)") in the RUNNING production container. Same verdict function and result contract as the
//                          deploy smoke, with three differences: the seccomp artifact comes from SDK_BASH_PROBE_SELECTOR (the
//                          host asked the dispatcher's own resolver, so the synthetic tests what production would select now),
//                          coverage names THAT artifact, and the only directories created outside the probe's own scratch dirs are
//                          the closed production masked set (precreateDirs), through ensureMaskedDirs: only when absent, with
//                          production's own mkdir call, and only as PID 1's uid (ADR-079 "Addendum — 2026-10-23 (#10455 PR-B)").
//                          The result carries masks_missing / masks_created / masks_note. The SDK CLI's own temp base (CLAUDE_CODE_TMPDIR / TMPDIR) is the probe's scratch
//                          config dir, never the shared /tmp/claude-<uid> (the #10445 cross-tenant channel), and the scratch dirs
//                          are removed on the normal and infra() exits; a run killed by TERM/KILL can leave a dir (the SDK's claude child recreates it while it flushes), and leftovers older than a day are swept at start.
//
//   default (SMOKE unset)  The docker suite's control/treatment probe (infra/sandbox-masked-proc-docker.test.sh):
//                          observes, under the production run tuple, what a hosted Bash call returns with and
//                          without `network.allowAllUnixSockets` (#10445).
//                          Env (set by the suite): APP (app root, for the SDK), KNOB (0|1), CMD (the Bash command).
//                          Prints exactly one line: SDK_BASH_RESULT {"isError":bool,"content":"..."} — or
//                          SDK_BASH_RESULT {"error":"..."}.
//
//   smoke   (SMOKE=1)      The deploy-time SDK Bash smoke (#10453, ADR-079 addendum): ci-deploy.sh execs this inside the
//                          CANARY container under `/usr/bin/env -i` with an explicit allowlist. The probe runs the
//                          production sandbox config (smokeSandboxConfig, pinned to buildAgentSandboxConfig by
//                          test/sdk-bash-probe-parity.test.ts) and computes its OWN verdict in JavaScript
//                          (smokeVerdict, unit-tested under node). Env: NONCE (fresh per-run hex, required), HOME
//                          (the container's real HOME: the transcript mask derives from it), APP (default /app).
//                          Prints `SDK_BASH_DISPATCHED` once the Bash tool_use turn has been delivered to the SDK (the
//                          host reads it to classify a host-cap timeout), then exactly one result line:
//                          SDK_BASH_RESULT {"verdict":"pass|sdk_bash_smoke_failed|smoke_infra_error","reason":"...",
//                                           "coverage":"sdk_wrapper_shim_prodtuple|replay_only"}
//                          A pass reads `ok evidence=in_sandbox`; `shim_bypassed userns_denied=<0|1|unknown> proc_pid_count=<n|unknown>`
//                          under sdk_bash_smoke_failed means at least one Bash call ran without the shim's isolation.
//                          and exits 0 for every verdict (the caller classifies rc only for docker/node failures).
//
// The module has no top-level side effects: the pure pieces are exported for the unit tests and main() runs only when
// the file is the entry point.
import { randomBytes } from "node:crypto";
import http from "node:http";
import { createRequire } from "node:module";
import { closeSync, lstatSync, mkdirSync, mkdtempSync, openSync, readdirSync, readFileSync, readSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

import { classifyUsernsDenyProbe, USERNS_DENY_ARGV } from "../../scripts/sandbox-canary.mjs";

// ---- Pure pieces (exported) --------------------------------------------------------------------------------------

export const SMOKE_COVERAGE_FULL = "sdk_wrapper_shim_prodtuple";
export const SMOKE_COVERAGE_REPLAY_ONLY = "replay_only";

/** Decoy credential handed to the SDK child: the real key must never be reachable from the probe. */
export const SMOKE_DECOY_API_KEY = "decoy-api-key-sentinel";

/** The seccomp artifacts, by name. `base` is pinned to what the production env selects when nothing overrides the selector: the
 *  shim's own default (`BPF=${SOLEUR_BWRAP_SECCOMP_BPF:-...}` in infra/bwrap-shim/bwrap), the Dockerfile COPY and the
 *  self-probe default. It is never edited by the variant work. `unixdeny` (#10455 a) is the AF_UNIX-deny variant that
 *  `buildAgentEnv` selects for a NO-EGRESS session while the runtime flag `agent-sandbox-unix-deny` is ON.
 *  test/sdk-bash-probe-parity.test.ts pins both paths to the builders, the Dockerfile and the self-probe. */
export const SMOKE_SELECTOR_PATHS = Object.freeze({
  base: "/app/infra/bwrap-userns-clone3-deny.bpf",
  unixdeny: "/app/infra/bwrap-userns-clone3-unixdeny.bpf",
});

/** The SDK child's PATH in both smoke modes: the system directories only. The shim lives in /usr/local/bin, so it is reached
 *  through the admin settings file or not at all, and a run cannot pass on PATH order. */
export const SMOKE_CHILD_PATH = "/usr/bin:/bin";

/** Bash calls per run, each with its own nonce: a CLI that uses the shim for the first call only must not pass. */
export const SMOKE_CALLS = 2;

/** The artifact path the smoke sets as SOLEUR_BWRAP_SECCOMP_BPF for the SDK child. The smoke tuple is the NO-EGRESS tuple, so it
 *  runs under the unixdeny selector: a variant that breaks Bash start is reported (sdk_bash_smoke_failed) on the deploy that
 *  carries it, BEFORE the flag is ever turned on. The variant is a strict superset of the base program (same rules plus the
 *  socket(AF_UNIX) deny), so a base artifact that cannot start Bash would fail this run too. */
export function smokeSelectorPath() {
  return SMOKE_SELECTOR_PATHS.unixdeny;
}

/** Runtime mode: the pinned path for a selector NAME (`base` | `unixdeny`), else null. A closed lookup, never a path from the
 *  environment: an unknown name (or a prototype key) is refused rather than turned into a file path. */
export function runtimeSelectorPath(name) {
  return typeof name === "string" && Object.hasOwn(SMOKE_SELECTOR_PATHS, name) ? SMOKE_SELECTOR_PATHS[name] : null;
}

/** Everything runSmoke decides from its environment, as one pure value (unit-tested for both modes in test/sdk-bash-probe-runtime.test.ts).
 *  Deploy mode (SDK_BASH_PROBE_RUNTIME unset): the pinned unixdeny artifact, every masked dir is created (`mkdir`: a canary container has
 *  none). Runtime mode: the artifact NAMED by SDK_BASH_PROBE_SELECTOR (null when it is not one of the two), every masked dir is applied
 *  like production does, `mkdir` is ALWAYS empty and `precreate` is the closed set ensureMaskedDirs may create (the only runtime creation
 *  site). No I/O here. */
export function planSmoke({ env, uid, home }) {
  const runtime = env?.SDK_BASH_PROBE_RUNTIME === "1";
  const selectorName = runtime ? env.SDK_BASH_PROBE_SELECTOR ?? "" : "unixdeny";
  const selectedPath = runtime ? runtimeSelectorPath(selectorName) : smokeSelectorPath();
  if (selectedPath === null) return { runtime, selectorName, selectedPath, masked: [], mkdir: [], precreate: [] };
  const all = maskedDirs(uid, home);
  if (!runtime) return { runtime, selectorName, selectedPath, masked: all, mkdir: all, precreate: [] };
  return { runtime, selectorName, selectedPath, masked: all, mkdir: [], precreate: precreateDirs(uid, home) };
}

/** The env the SDK child gets for its own scratch. CLAUDE_CODE_TMPDIR / TMPDIR point INSIDE the probe's scratch config dir, so the
 *  CLI never writes under the shared `<tmpdir>/claude-<uid>` of the production container (the #10445 cross-tenant channel, see
 *  server/agent-session-tmp.ts) and one rmSync removes everything. The CLI falls back to that shared dir when its per-uid dir
 *  `<base>/claude-<uid>` is longer than 44 bytes, so `cliTmpBaseOk` is checked before the run. */
export function scratchEnv(cfg) {
  return { CLAUDE_CONFIG_DIR: cfg, CLAUDE_CODE_TMPDIR: cfg, TMPDIR: cfg };
}
export function cliTmpBaseOk(cfg, uid) {
  return Buffer.byteLength(`${cfg}/claude-${uid}`) <= 44;
}

/** Leftovers of a probe run that was killed (`timeout -k`, the OOM killer) before it could clean up: the probe's own scratch dirs
 *  (`sdk-bash-probe-*`, owned by this uid) in `tmp` that are older than `maxAgeMs`. Everything is injected; nothing follows a symlink. */
export function staleScratchDirs(tmp, nowMs, uid, { readdir, lstat }, maxAgeMs = 24 * 3600 * 1000) {
  const out = [];
  let names = [];
  try { names = readdir(tmp); } catch { return out; }
  for (const n of names) {
    if (!n.startsWith("sdk-bash-probe-")) continue;
    try {
      const st = lstat(join(tmp, n));
      if (st.isDirectory() && st.uid === uid && nowMs - st.mtimeMs > maxAgeMs) out.push(join(tmp, n));
    } catch { /* vanished */ }
  }
  return out;
}

/** A thrown SDK error that says its child was killed by a signal (the OOM killer, a container stop): not a Bash result. */
const CHILD_KILLED_SIGNATURE = /exited with code (137|143)\b|\bSIGKILL\b|\bSIGTERM\b/i;

/** The per-session masked dirs of the production config for a container env with no XDG_RUNTIME_DIR /
 *  CLAUDE_CODE_TMPDIR / TMPDIR: `/tmp/cc-socks`, the CLI's `/tmp/cc-socks-<uid>` fallback and the shared-HOME transcript
 *  dir (server/agent-runner-sandbox-config.ts `peerMessagingSocketDirs` / `sessionTranscriptDirs`). */
export function maskedDirs(uid, home) {
  return ["/tmp/cc-socks", `/tmp/cc-socks-${uid}`, transcriptDir(home)];
}

/** The shared-HOME transcript dir: the one masked dir whose path derives from HOME. */
export function transcriptDir(home) {
  return `${home}/.claude/projects`;
}

/** The CLI temp base the builder pre-creates and denies (server/agent-session-tmp.ts `AGENT_SESSION_TMP_ROOT`), a literal pinned to it
 *  by test/sdk-bash-probe-parity.test.ts. It is not in `maskedDirs` because the order of `smokeSandboxConfig.denyRead` is pinned. */
export const SESSION_TMP_ROOT = "/tmp/.cs";

/** The closed set of directories the runtime probe may create: exactly what `buildAgentSandboxConfig` pre-creates for the default
 *  container env (set equality pinned in test/sdk-bash-probe-parity.test.ts). */
export function precreateDirs(uid, home) {
  return [...maskedDirs(uid, home), SESSION_TMP_ROOT];
}

// ---- PID 1 (the uid and HOME guards of ensureMaskedDirs) ------------------------------------------------------------------------
// The synthetic execs as the container's own user (no `-u`). PID 1 is the container's init (`docker --init` / tini) running as that same
// user, and the app is its child, so PID 1's uid and HOME stand in for the app's. A dir the probe creates must be one the app can use,
// so creation happens only when the probe's uid is PID 1's REAL and EFFECTIVE uid. `/proc/1/environ` holds every app secret, so it is
// read narrowly: capped, only five names looked at, only two booleans come out, the buffer is zero-filled (on every path, including a
// throw mid-read), nothing is logged.

/** Largest `/proc/1/environ` read accepted. A read of exactly this many bytes is parsed; a read of MORE is unreadable and never parsed.
 *  readPid1 asks for PID1_ENV_CAP + 1 bytes, so a file that fits is distinguishable from one that was cut. */
export const PID1_ENV_CAP = 256 * 1024;

/** PID 1's REAL and EFFECTIVE uid: the FIRST two fields of the `Uid:` line of /proc/1/status text (`Uid: real effective saved fs`).
 *  undefined when either cannot be read. */
export function parsePid1Uids(text) {
  if (typeof text !== "string") return undefined;
  const m = /^Uid:[ \t]+(\d+)[ \t]+(\d+)(?=[ \t\n]|$)/m.exec(text);
  if (!m) return undefined;
  const uid = Number(m[1]);
  const euid = Number(m[2]);
  return Number.isSafeInteger(uid) && Number.isSafeInteger(euid) ? { uid, euid } : undefined;
}

const PID1_BASE_NAMES = ["CLAUDE_CONFIG_DIR", "XDG_RUNTIME_DIR", "CLAUDE_CODE_TMPDIR", "TMPDIR"];

/** What the HOME guard needs from PID 1's environ (a Buffer of NUL-separated NAME=value entries): `homeMatches` (its HOME is exactly
 *  `probeHome`, both absolute) and `divergent` (any of the four other base variables is an absolute path, a base the probe does not
 *  model). Values are compared as bytes and never turned into strings; only the NAME of an entry is ever decoded. null when the read is
 *  unusable (not a buffer, empty, or over the cap: a possibly partial entry is never parsed). */
export function parsePid1Environ(buf, probeHome) {
  if (!Buffer.isBuffer(buf) || buf.length === 0 || buf.length > PID1_ENV_CAP) return null;
  const want = Buffer.from(String(probeHome), "utf8");
  const wantAbsolute = typeof probeHome === "string" && probeHome.startsWith("/");
  let homeSeen = false;
  let homeMatches = false;
  let divergent = false;
  let start = 0;
  while (start < buf.length) {
    let end = buf.indexOf(0, start);
    if (end === -1) end = buf.length;
    const eq = buf.indexOf(0x3d, start);
    if (eq !== -1 && eq < end) {
      const name = buf.toString("latin1", start, eq);
      const valStart = eq + 1;
      if (name === "HOME") {
        if (!homeSeen) {
          homeSeen = true;
          homeMatches = wantAbsolute && want.length > 0 && buf.subarray(valStart, end).equals(want);
        }
      } else if (PID1_BASE_NAMES.includes(name)) {
        if (end > valStart && buf[valStart] === 0x2f) divergent = true;
      }
    }
    start = end + 1;
  }
  return { homeMatches, divergent };
}

/** Read at most `cap` bytes of `path` (a /proc file, or a fixture in the unit tests; `read` / `close` are the injectable readSync / closeSync).
 *  The returned Buffer is a view of the bytes read, which the CALLER zero-fills after use (readPid1 does). If the read throws part-way the
 *  allocated buffer is zero-filled here before the error propagates, so no half-read environment outlives the call. The buffer is allocated
 *  BEFORE the file is opened, so an allocation failure cannot leak a descriptor; the descriptor is closed on every path after the open. */
export function readProcCapped(path, cap, read = readSync, close = closeSync) {
  const buf = Buffer.alloc(cap);
  const fd = openSync(path, "r");
  let done = false;
  try {
    let n = 0;
    for (;;) {
      const got = read(fd, buf, n, cap - n, null);
      if (got <= 0) break;
      n += got;
      if (n >= cap) break;
    }
    done = true;
    return buf.subarray(0, n);
  } finally {
    if (!done) buf.fill(0);
    close(fd);
  }
}

/** PID 1's `{ uid, euid, env }` for the guards: uid and euid are undefined and env is null when the file cannot be read. The readers
 *  (`readStatus`, `readEnviron`) or the two file paths (`statusPath`, `environPath`, so a unit test can run the REAL readers against fixture
 *  files) are injectable; the defaults are the two /proc/1 files, the environ one bounded to `cap` bytes (cap = PID1_ENV_CAP + 1, so an
 *  over-cap file is distinguishable from one that fit). The environ buffer is zero-filled before returning. */
export function readPid1(probeHome, io = {}) {
  const readStatus = io.readStatus ?? (() => readFileSync(io.statusPath ?? "/proc/1/status", "utf8"));
  const readEnviron = io.readEnviron ?? ((cap) => readProcCapped(io.environPath ?? "/proc/1/environ", cap));
  let uid;
  let euid;
  try { ({ uid, euid } = parsePid1Uids(readStatus()) ?? {}); } catch { uid = undefined; euid = undefined; }
  let env = null;
  let raw = null;
  try {
    raw = readEnviron(PID1_ENV_CAP + 1);
    env = parsePid1Environ(raw, probeHome);
  } catch {
    env = null;
  } finally {
    if (Buffer.isBuffer(raw)) raw.fill(0);
  }
  return { uid, euid, env };
}

/** The closed set of `masks_note` values (the note ensureMaskedDirs reports, one at most). web-bash-synthetic.sh's `case` alternatives and the
 *  runbook's decode table are copies pinned equal to this by test/sdk-bash-probe-runtime.test.ts. */
export const MASKS_NOTES = Object.freeze(["uid_mismatch", "pid1_unreadable", "pid1_env_unreadable", "home_mismatch", "env_divergence"]);

/** Create the missing members of `dirs` the way production does (`buildAgentSandboxConfig`: `mkdirSync(dir, { recursive: true, mode: 0o700 })`)
 *  and report which are not usable afterwards. Pure: every effect is the injected `lstat` / `mkdir` (lstat, never stat: a symlink is not a
 *  directory). Guards, in precedence order, one note at most:
 *    uid_mismatch        the probe's real or effective uid differs from PID 1's (`uid` vs its real, `euid` vs its effective; `euid` defaults to
 *                        `uid`): NO creation (a dir owned by another uid is one the app cannot use)
 *    pid1_unreadable     PID 1's uid is unknown: NO creation
 *    pid1_env_unreadable PID 1's environ is unreadable: the HOME-derived dirs (`homeDirs`) are not created, the rest are
 *    home_mismatch       PID 1's HOME is not the probe's: same
 *    env_divergence      informational only (PID 1 has a base the probe does not model): nothing refused, nothing counted
 *  A dir is created only when lstat says it is absent (ENOENT); an existing path is never chmod'ed, chown'ed or replaced. A mkdir error
 *  fails THAT dir and the loop carries on. A dir is FAILED iff after the pass it is not a real directory, is owned by another uid, or is
 *  still absent. Mode is not asserted. Returns `{ created, failed, note }`.
 *  @param {{ dirs: string[], homeDirs?: string[], uid: number, euid?: number, pid1: any, lstat: any, mkdir: any }} o */
export function ensureMaskedDirs({ dirs, homeDirs = [], uid, euid = uid, pid1, lstat, mkdir }) {
  const env = pid1?.env;
  let note = null;
  let createAll = true;
  let refuseHome = false;
  if (typeof pid1?.uid !== "number") { note = "pid1_unreadable"; createAll = false; }
  else if (pid1.uid !== uid || pid1.euid !== euid) { note = "uid_mismatch"; createAll = false; }
  else if (!env) { note = "pid1_env_unreadable"; refuseHome = true; }
  else if (env.homeMatches !== true) { note = "home_mismatch"; refuseHome = true; }
  else if (env.divergent === true) note = "env_divergence";

  const state = (dir) => {
    try {
      const st = lstat(dir);
      return { present: true, ok: st.isDirectory() && st.uid === uid };
    } catch (e) {
      return e && e.code === "ENOENT" ? { present: false, ok: false } : { present: true, ok: false };
    }
  };
  let created = 0;
  const failed = [];
  for (const dir of dirs) {
    const before = state(dir);
    let attempted = false;
    if (!before.present && createAll && !(refuseHome && homeDirs.includes(dir))) {
      attempted = true;
      try { mkdir(dir, { recursive: true, mode: 0o700 }); } catch { /* judged by the lstat below */ }
    }
    const after = attempted ? state(dir) : before;
    if (!after.ok) failed.push(dir);
    else if (attempted) created++;
  }
  return { created, failed, note };
}

/** Runtime mode's one creation step, as a function so the unit tests can drive the SAME call runSmoke makes: the closed `plan.precreate` set
 *  goes in as `dirs`, and the transcript dir (the only one derived from HOME) as `homeDirs`, so the HOME guard can refuse it alone.
 *  `pid1` is `readPid1(home)`'s value. */
export function applyRuntimeMasks({ plan, home, uid, euid = uid, pid1, lstat, mkdir }) {
  return ensureMaskedDirs({ dirs: plan.precreate, homeDirs: [transcriptDir(home)], uid, euid, pid1, lstat, mkdir });
}

/** The whole runtime-masks step of runSmoke, as one function so a unit test drives the SAME code path end to end: null for a deploy plan
 *  (no creation, no PID 1 read), else PID 1 is read (`readPid1(home, io)`) and applyRuntimeMasks runs with the real `lstatSync` / `mkdirSync`.
 *  `io` (all optional) injects `statusPath` / `environPath` (fixture files) or `readStatus` / `readEnviron`, and `lstat` / `mkdir`. runSmoke passes
 *  none of them, so production always gets the real /proc files and the real filesystem. */
export function runtimeMasks({ plan, home, uid, euid = uid, io = {} }) {
  if (!plan.runtime) return null;
  return applyRuntimeMasks({ plan, home, uid, euid, pid1: readPid1(home, io), lstat: io.lstat ?? lstatSync, mkdir: io.mkdir ?? mkdirSync });
}

/** The runtime result-JSON fields for an ensureMaskedDirs result (counts and a closed-enum note only; never a path or an errno). */
export function maskFields(r) {
  return { masks_missing: r.failed.length, masks_created: r.created, masks_note: r.note };
}

/** The literal sandbox config of the deploy smoke: what `buildAgentSandboxConfig(workspace)` returns for the NO-EGRESS
 *  shape (no allowGithubEgress / readOnly / denyReadExtra / allowWebEgress) in a container with the default roots. The
 *  production builder is TypeScript and is not in the image, so this is a literal pinned by deep equality in
 *  test/sdk-bash-probe-parity.test.ts: a builder edit reds that test and prints the exact line to change here.
 *  `workspace` is the probe's scratch dir (production passes `<workspaces root>/<uuid>`); `uid`/`home` derive the masks. */
export function smokeSandboxConfig({ workspace, uid, home, masked = maskedDirs(uid, home) }) {
  return {
    enabled: true,
    failIfUnavailable: true,
    autoAllowBashIfSandboxed: false,
    allowUnsandboxedCommands: false,
    enableWeakerNestedSandbox: true,
    network: { allowedDomains: [], allowManagedDomainsOnly: true, allowAllUnixSockets: true },
    filesystem: {
      allowWrite: [workspace],
      // Order is the builder's: tenant roots, C4 staging root, /proc, /sys, egress token dir, masked dirs, session tmp root.
      denyRead: [
        "/workspaces",
        "/var/lib/soleur/worktrees",
        `${home}/.cache/soleur-c4-render`,
        "/proc",
        "/sys",
        "/var/lib/soleur/egress-tokens",
        ...masked,
        SESSION_TMP_ROOT,
      ],
    },
    credentials: {
      envVars: [
        { name: "ANTHROPIC_API_KEY", mode: "deny" },
        { name: "CLAUDE_CODE_OAUTH_TOKEN", mode: "deny" },
        { name: "DEEPSEEK_API_KEY", mode: "deny" },
        { name: "GITHUB_TOKEN", mode: "deny" },
        { name: "OPENAI_API_KEY", mode: "deny" },
        { name: "OPENROUTER_API_KEY", mode: "deny" },
      ],
    },
  };
}

/** The nonce, rewritten the way the smoke command rewrites it: each hex digit is mapped by `tr 0-9a-f a-f0-9` (0->a, 5->f,
 *  6->0, 9->3, a->4, f->9), so the output has the same length and alphabet but no digit in place. */
export function transformNonce(nonce) {
  const from = "0123456789abcdef";
  const to = "abcdef0123456789";
  return String(nonce).replace(/[0-9a-f]/g, (c) => to[from.indexOf(c)]);
}

/** The Bash command the smoke runs. The per-run nonce appears in its TEXT only as the argument of `printf`; the OUTPUT is
 *  the transformed value, so a tool_result that merely QUOTES the command (an error message echoing it, a stub replaying
 *  it) cannot contain what `smokeVerdict` requires. Only a shell that actually executed the pipeline can. The nonce is
 *  validated as 16-64 lowercase hex by the caller before it reaches here (safe inside single quotes). */
export function smokeCommand(nonce) {
  return `echo SDK_SMOKE_$(printf %s '${nonce}' | tr 0-9a-f a-f0-9)`;
}

/** The single line the smoke command prints when it really ran. */
export function smokeExpectedOutput(nonce) {
  return `SDK_SMOKE_${transformNonce(nonce)}`;
}

const shellQuote = (arg) => `'${String(arg).replaceAll("'", `'\\''`)}'`;
const EPERM_TEXT = "Operation not permitted";

/** What one smoke call runs: the nonce line, then one evidence line tagged with the same transformed nonce (so a quoted command
 *  or another call's output is not evidence). It runs the canary's own nested-userns command and prints numbers only: the raw EPERM
 *  text would read as a sandbox failure in `smokeVerdict`. */
export function smokeCallCommand(nonce) {
  const count = 'n=0; for d in /proc/[0-9]*; do [ -d "$d" ] && n=$((n+1)); done; echo $n';
  return [
    smokeCommand(nonce),
    `e=$(LC_ALL=C ${USERNS_DENY_ARGV.map(shellQuote).join(" ")} 2>&1); u=$?`,
    `p=0; case "$e" in *'${EPERM_TEXT}'*) p=1;; esac`,
    "d=0; [ -d /proc ] && d=1",
    `n=$(/bin/sh -c ${shellQuote(count)})`,
    `echo "SDK_SHIM_$(printf %s '${nonce}' | tr 0-9a-f a-f0-9) userns_rc=$u refused=$p procdir=$d pids=$n"`,
  ].join("; ");
}

/** The shim's effect as one call saw it: `usernsDenied` (nested userns refused with EPERM) and `pidCount` (pid directories in /proc).
 *  null means not measured (no evidence line for this nonce, no `unshare`, no /proc), which is never read as hardened. It shows that
 *  A shim filter and the /proc mask were in force, not WHICH filter: both artifacts deny nested userns, and only the unixdeny one
 *  denies AF_UNIX, which infra/sandbox-masked-proc-docker.test.sh measures. */
export function shimEvidence(content, nonce) {
  const m = new RegExp(`^SDK_SHIM_${transformNonce(nonce)} userns_rc=(\\d+) refused=([01]) procdir=([01]) pids=(\\d+)$`, "m").exec(String(content ?? ""));
  if (!m) return { usernsDenied: null, pidCount: null };
  const userns = classifyUsernsDenyProbe({ status: Number(m[1]), stderr: m[2] === "1" ? EPERM_TEXT : "" });
  return {
    usernsDenied: userns === null ? true : userns.verdict === "sandbox_broken" ? false : null,
    pidCount: m[3] === "1" ? Number(m[4]) : null,
  };
}

const SANDBOX_SIGNATURE = /apply-seccomp|bwrap|unshare|seccomp|sandbox required but unavailable|EPERM|Operation not permitted/i;

/** A print-safe, length-capped one-liner for the verdict reason (it rides journald and Sentry). */
function safeReason(text, max = 160) {
  const one = String(text ?? "")
    .replace(/[^\x20-\x7e\n]/g, " ")
    .replace(/\s*\n\s*/g, " | ")
    .replace(/\s+/g, " ")
    .trim();
  return one.length > max ? `${one.slice(0, max)}...` : one;
}

/** The first line of `text` that carries a sandbox signature, else its first non-blank line. */
function signatureLine(text) {
  const lines = String(text ?? "").split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  return lines.find((l) => SANDBOX_SIGNATURE.test(l)) ?? lines[0] ?? "";
}

/**
 * The deploy smoke's verdict, computed from what the probe observed. Pure.
 *
 *   input:  { nonces: [n1, n2], dispatched, toolResults: [{isError, content}|undefined, ...], thrown: string, timedOut: boolean,
 *             infraError: string, coverage }
 *           `dispatched` = the stub delivered a Bash tool_use turn (the SDK was asked to run a command); `toolResults[i]`
 *           answers the call that carried `nonces[i]`.
 *   output: { verdict, reason, coverage }
 *
 * `pass` ONLY when EVERY call's real tool_result carries its own transformed nonce (and is not error-flagged) with hardened shim
 * evidence, AND the coverage is the full tuple. A pass-shaped result whose coverage is `replay_only` is a HOLD: it is
 * returned as smoke_infra_error so the soak counter does not move.
 * `sdk_bash_smoke_failed`, reason `shim_bypassed`, when any call's own evidence line shows nested userns allowed or a pid directory:
 * at least one call ran without isolation (the other may also have failed). It is decided first and from error results too, so neither the hold nor a call that failed can
 * hide it.
 * `sdk_bash_smoke_failed` when Bash was dispatched and a call produced no verified nonce (an error result, a clean result
 * without the nonce, a thrown SDK error, or a hang), independent of any error signature, so a new wording of a failure
 * cannot go silent (the #10445 shape); and for a thrown SDK error that carries a sandbox signature even before dispatch
 * (a sandbox that cannot start is the incident, not an infra hiccup).
 * `smoke_infra_error` when Bash was never dispatched for a reason that is not a sandbox signature (module missing,
 * stub failure, malformed input), when evidence could not be measured (`shim_evidence_missing`) and for the replay_only HOLD.
 * Unless EVERY call showed hardened evidence the coverage is reported as `replay_only`: the shim tuple was not shown.
 */
export function smokeVerdict(obs) {
  const { nonces = [], dispatched = false, toolResults = [], thrown = "", timedOut = false, infraError = "" } = obs ?? {};
  if (infraError) return { verdict: "smoke_infra_error", reason: safeReason(infraError), coverage: SMOKE_COVERAGE_REPLAY_ONLY };
  if (nonces.length !== SMOKE_CALLS || nonces.some((n) => !n) || new Set(nonces).size !== nonces.length) {
    return { verdict: "smoke_infra_error", reason: "nonces_not_distinct", coverage: SMOKE_COVERAGE_REPLAY_ONLY };
  }

  const calls = nonces.map((nonce, i) => {
    const result = toolResults[i] ?? null;
    const content = String(result?.content ?? "");
    // The EXECUTED output (transformed nonce), never the command text: see smokeCommand.
    const ran = result !== null && result.isError !== true && content.includes(smokeExpectedOutput(nonce));
    return { result, content, ran, evidence: shimEvidence(content, nonce) };
  });
  const hardened = calls.every((c) => c.evidence.usernsDenied === true && c.evidence.pidCount === 0);
  const coverage = hardened && obs?.coverage === SMOKE_COVERAGE_FULL ? SMOKE_COVERAGE_FULL : SMOKE_COVERAGE_REPLAY_ONLY;

  const seen = calls.map((c) => c.evidence).filter((e) => e.usernsDenied !== null || e.pidCount !== null);
  if (seen.some((e) => e.usernsDenied === false || e.pidCount > 0)) {
    const denied = seen.some((e) => e.usernsDenied === false) ? "0" : seen.some((e) => e.usernsDenied === null) ? "unknown" : "1";
    const counts = seen.map((e) => e.pidCount).filter((n) => n !== null);
    const pids = counts.length > 0 ? Math.max(...counts) : "unknown";
    return { verdict: "sdk_bash_smoke_failed", reason: `shim_bypassed userns_denied=${denied} proc_pid_count=${pids}`, coverage: SMOKE_COVERAGE_REPLAY_ONLY };
  }

  const bad = calls.find((c) => c.result !== null && !c.ran);
  if (bad) {
    const line = signatureLine(bad.content);
    if (bad.result.isError === true || SANDBOX_SIGNATURE.test(bad.content)) {
      return { verdict: "sdk_bash_smoke_failed", reason: safeReason(line || "error_result_without_text"), coverage };
    }
    return { verdict: "sdk_bash_smoke_failed", reason: safeReason(`no_nonce${line ? `: ${line}` : ""}`), coverage };
  }

  if (calls.every((c) => c.ran)) {
    const missing = calls.findIndex((c) => c.evidence.usernsDenied === null || c.evidence.pidCount === null);
    if (missing !== -1) {
      const e = calls[missing].evidence;
      const fields = [e.usernsDenied === null && "userns", e.pidCount === null && "proc"].filter(Boolean).join(",");
      return { verdict: "smoke_infra_error", reason: `shim_evidence_missing call=${missing + 1} fields=${fields}`, coverage };
    }
    if (coverage !== SMOKE_COVERAGE_FULL) return { verdict: "smoke_infra_error", reason: "coverage_replay_only", coverage };
    return { verdict: "pass", reason: "ok evidence=in_sandbox", coverage };
  }

  if (thrown) {
    if (SANDBOX_SIGNATURE.test(thrown)) return { verdict: "sdk_bash_smoke_failed", reason: safeReason(signatureLine(thrown)), coverage };
    // The SDK's child died to a signal (137/143): a memory or stop event on the host, not a Bash outcome. Never a /fail page.
    if (CHILD_KILLED_SIGNATURE.test(thrown)) return { verdict: "smoke_infra_error", reason: safeReason(`cli_child_killed: ${thrown}`), coverage };
    if (dispatched) return { verdict: "sdk_bash_smoke_failed", reason: safeReason(`dispatched_then_error: ${thrown}`), coverage };
    return { verdict: "smoke_infra_error", reason: safeReason(`sdk_error_before_dispatch: ${thrown}`), coverage };
  }
  if (timedOut) {
    if (dispatched) return { verdict: "sdk_bash_smoke_failed", reason: "hung_after_dispatch", coverage };
    return { verdict: "smoke_infra_error", reason: "hung_before_dispatch", coverage };
  }
  if (dispatched) return { verdict: "sdk_bash_smoke_failed", reason: "dispatched_no_tool_result", coverage };
  return { verdict: "smoke_infra_error", reason: "bash_not_dispatched", coverage };
}

/** Is the artifact at `bpfPath` a non-empty, sock_filter-sized file? Never throws. */
export function filterUsable(bpfPath) {
  try {
    const bytes = statSync(bpfPath).size;
    return bytes > 0 && bytes % 8 === 0;
  } catch {
    return false;
  }
}

/** `sdk_wrapper_shim_prodtuple` only when the run used the artifact that was asked for: the deploy smoke's pinned unixdeny
 *  path by default, the resolver-selected path in runtime mode (`expectedPath`). That a shim filter was in force is
 *  `shimEvidence`'s job; which artifact it loaded is measured only by infra/sandbox-masked-proc-docker.test.sh.
 *  @param {{ filter: boolean, bpfPath: string, expectedPath?: string }} o */
export function smokeCoverage({ filter, bpfPath, expectedPath = smokeSelectorPath() }) {
  return filter && bpfPath === expectedPath ? SMOKE_COVERAGE_FULL : SMOKE_COVERAGE_REPLAY_ONLY;
}

// ---- Entry point -------------------------------------------------------------------------------------------------

function sse(res, events) {
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" });
  for (const [ev, data] of events) res.write(`event: ${ev}\ndata: ${JSON.stringify(data)}\n\n`);
  res.end();
}

const toolUseId = (i) => `toolu_${i + 1}`;

/** The local stand-in for the Messages API: one Bash tool_use turn per command, the next one only after the previous result came
 *  back, then a closing text turn. `state.dispatched` flips when the first tool_use turn is delivered. */
function startStub(cmds, state) {
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      let j = {};
      try { j = JSON.parse(body || "{}"); } catch { /* plain-text answer */ }
      if (!req.url.startsWith("/v1/messages")) { res.writeHead(404); res.end("{}"); return; }
      if (!j.stream) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ id: "m", type: "message", role: "assistant", model: "stub", content: [{ type: "text", text: "x" }], stop_reason: "end_turn", usage: { input_tokens: 1, output_tokens: 1 } }));
        return;
      }
      const start = { type: "message_start", message: { id: "msg", type: "message", role: "assistant", model: j.model || "stub", content: [], stop_reason: null, usage: { input_tokens: 1, output_tokens: 1 } } };
      const answered = new Set((j.messages ?? []).flatMap((m) => (Array.isArray(m.content) ? m.content : [])).filter((b) => b.type === "tool_result").map((b) => b.tool_use_id));
      const next = cmds.findIndex((_, i) => !answered.has(toolUseId(i)));
      if (next !== -1) {
        // Printed (stdout to a pipe is synchronous, so it is flushed) BEFORE the SDK runs the command: a host `timeout` that kills
        // this process mid-hang still leaves it in the captured output. ci-deploy.sh reads it to tell "Bash hung" from "never got
        // that far". The `grep '^SDK_BASH_RESULT '` parse ignores it.
        if (!state.dispatched) {
          state.dispatched = true;
          if (state.announce) console.log("SDK_BASH_DISPATCHED");
        }
        sse(res, [["message_start", start],
          ["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "tool_use", id: toolUseId(next), name: "Bash", input: {} } }],
          ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "input_json_delta", partial_json: JSON.stringify({ command: cmds[next] }) } }],
          ["content_block_stop", { type: "content_block_stop", index: 0 }],
          ["message_delta", { type: "message_delta", delta: { stop_reason: "tool_use", stop_sequence: null }, usage: { output_tokens: 5 } }],
          ["message_stop", { type: "message_stop" }]]);
      } else {
        sse(res, [["message_start", start],
          ["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } }],
          ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "done" } }],
          ["content_block_stop", { type: "content_block_stop", index: 0 }],
          ["message_delta", { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 1 } }],
          ["message_stop", { type: "message_stop" }]]);
      }
    });
  });
  return server;
}

const toolResultText = (b) => (typeof b.content === "string" ? b.content : Array.isArray(b.content) ? b.content.map((c) => c.text ?? "").join("") : "");

async function runDefault() {
  const APP = process.env.APP;
  const KNOB = process.env.KNOB === "1";
  const CMD = process.env.CMD ?? "echo SMOKE_OK_10445";
  const require = createRequire(`${APP}/package.json`);
  const { query } = await import(require.resolve("@anthropic-ai/claude-agent-sdk"));
  const server = startStub([CMD], {});
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const port = server.address().port;

  const ws = mkdtempSync(`${process.env.TMPDIR || "/tmp"}/sdk-bash-probe-`);
  // The masked dirs of the production config for THIS container's env: no XDG_RUNTIME_DIR / CLAUDE_CODE_TMPDIR / TMPDIR,
  // so `/tmp/cc-socks` plus the CLI's `/tmp/cc-socks-<uid>` fallback, and the shared-HOME transcript dir. Each must exist
  // before the namespace is built (the SDK skips a deny landing that does not exist). Parity with the production builder
  // is pinned by test/sdk-bash-probe-parity.test.ts.
  const uid = process.getuid();
  const HOME = process.env.HOME;
  if (!HOME || !HOME.startsWith("/")) throw new Error("sdk-bash-probe: HOME must be an absolute path (the transcript mask is derived from it)");
  const MASKED_DIRS = maskedDirs(uid, HOME);
  for (const d of MASKED_DIRS) mkdirSync(d, { recursive: true, mode: 0o700 });
  const sandbox = {
    enabled: true, failIfUnavailable: true, autoAllowBashIfSandboxed: true, allowUnsandboxedCommands: false, enableWeakerNestedSandbox: true,
    network: { allowedDomains: [], allowManagedDomainsOnly: true, ...(KNOB ? { allowAllUnixSockets: true } : {}) },
    filesystem: { allowWrite: [ws], denyRead: ["/proc", "/sys", ...MASKED_DIRS] },
  };
  const env = { ...process.env, ANTHROPIC_API_KEY: SMOKE_DECOY_API_KEY, ANTHROPIC_BASE_URL: `http://127.0.0.1:${port}`, CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1", DISABLE_TELEMETRY: "1", DISABLE_AUTOUPDATER: "1" };
  const timer = setTimeout(() => { console.log('SDK_BASH_RESULT {"error":"timeout"}'); process.exit(3); }, 120000);
  let found = null;
  let err = "";
  try {
    const q = query({ prompt: "run it", options: { cwd: ws, env, sandbox, allowedTools: ["Bash"], permissionMode: "bypassPermissions", allowDangerouslySkipPermissions: true, maxTurns: 3, model: "claude-haiku-5-5", settingSources: [] } });
    for await (const m of q) {
      if (m.type !== "user" || !Array.isArray(m.message?.content)) continue;
      for (const b of m.message.content) {
        if (b.type !== "tool_result") continue;
        found = { isError: b.is_error === true, content: toolResultText(b) };
      }
    }
  } catch (e) { err = String(e).slice(0, 300); }
  clearTimeout(timer);
  // The scratch workspace is this probe's own; remove it so repeated runs do not accumulate directories.
  try { rmSync(ws, { recursive: true, force: true }); } catch { /* best-effort scratch cleanup */ }
  console.log(`SDK_BASH_RESULT ${JSON.stringify(found ?? { error: err || "no tool_result" })}`);
  server.close();
  process.exit(0);
}

const SMOKE_INTERNAL_CAP_MS = 120000;

async function runSmoke() {
  const emit = (v) => console.log(`SDK_BASH_RESULT ${JSON.stringify(v)}`);
  const nonce = process.env.NONCE ?? "";
  const infra = (reason) => { emit(smokeVerdict({ infraError: reason })); process.exit(0); };
  if (!/^[0-9a-f]{16,64}$/.test(nonce)) infra("nonce_missing_or_malformed");
  const home = process.env.HOME;
  if (!home || !home.startsWith("/")) infra("home_not_absolute");
  const uid = process.getuid();
  const euid = process.geteuid();
  // Every mode decision lives in planSmoke (pure, unit-tested for both modes). Runtime mode: the host passes the selector NAME it
  // got from the dispatcher's resolver; deploy mode always runs unixdeny. Each masked dir must exist before the namespace is built
  // (the SDK skips a deny landing that does not exist): the deploy smoke runs in a canary that has none, so it creates them; the
  // runtime synthetic runs in the production container, where `plan.mkdir` is empty and ensureMaskedDirs (via runtimeMasks, below)
  // creates what a real session has not yet, under the PID-1 uid and HOME guards.
  const plan = planSmoke({ env: process.env, uid, home });
  if (plan.selectedPath === null) infra("selector_invalid");
  const { runtime, selectorName, selectedPath, masked } = plan;
  const APP = process.env.APP || "/app";
  let query;
  try {
    const require = createRequire(`${APP}/package.json`);
    ({ query } = await import(require.resolve("@anthropic-ai/claude-agent-sdk")));
  } catch (e) {
    infra(`sdk_module_unavailable: ${String(e).slice(0, 120)}`);
  }

  const state = { dispatched: false, announce: true };
  // The host supplies the first nonce; the others are the probe's own. Each result is matched to its call by tool_use id.
  const nonces = [nonce, ...Array.from({ length: SMOKE_CALLS - 1 }, () => randomBytes(16).toString("hex"))];
  const server = startStub(nonces.map(smokeCallCommand), state);
  try {
    await new Promise((resolve, reject) => { server.once("error", reject); server.listen(0, "127.0.0.1", resolve); });
  } catch (e) {
    infra(`stub_server_failed: ${String(e).slice(0, 120)}`);
  }
  const port = server.address().port;

  const tmp = process.env.TMPDIR || "/tmp";
  // A run killed before it could clean up (`timeout -k`, the OOM killer) leaves its scratch dirs in the production container's
  // /tmp. Sweep the ones older than a day (runtime mode only: the deploy smoke runs in a throwaway canary).
  if (runtime) {
    for (const d of staleScratchDirs(tmp, Date.now(), uid, { readdir: readdirSync, lstat: lstatSync })) {
      try { rmSync(d, { recursive: true, force: true }); } catch { /* best-effort */ }
    }
  }
  const ws = mkdtempSync(`${tmp}/sdk-bash-probe-`);
  const cfg = mkdtempSync(`${tmp}/sdk-bash-probe-cfg-`);
  // Scratch is removed on the normal end and every `infra()` (process.exit runs this), and a TERM from the in-container
  // `timeout` runs it too (the handler turns it into an exit, rc 143). A killed run can still leak a dir: the SDK's claude child
  // is TERMed as well and may recreate the config dir while it flushes. The day-old sweep above reaps those (bounded, a few KB).
  const cleanup = () => {
    for (const d of [ws, cfg]) {
      try { rmSync(d, { recursive: true, force: true }); } catch { /* best-effort scratch cleanup */ }
    }
  };
  process.on("exit", cleanup);
  process.on("SIGTERM", () => process.exit(143));
  if (runtime && !cliTmpBaseOk(cfg, uid)) infra("cli_tmp_path_too_long");
  try {
    for (const d of plan.mkdir) mkdirSync(d, { recursive: true, mode: 0o700 });
  } catch (e) {
    infra(`masked_dir_precreate_failed: ${String(e).slice(0, 120)}`);
  }
  // Runtime mode: the one creation site (null in deploy mode). A failed create is DATA (masks_missing), never an infra exit; the sandbox below
  // still gets every masked dir, like production (which keeps an entry in denyRead whether or not its pre-create worked).
  const masksResult = runtimeMasks({ plan, home, uid, euid });
  // SDK_BASH_PROBE_BPF is a TEST-ONLY override (a dev machine has no /app/infra); ci-deploy.sh never sets it. Any value
  // other than the pinned path reports coverage replay_only, which the verdict treats as a hold, never a pass.
  const bpfPath = process.env.SDK_BASH_PROBE_BPF || selectedPath;
  const coverage = smokeCoverage({ filter: filterUsable(bpfPath), bpfPath, expectedPath: selectedPath });
  const sandbox = smokeSandboxConfig({ workspace: ws, uid, home, masked });
  const env = {
    ...process.env,
    PATH: SMOKE_CHILD_PATH,
    ANTHROPIC_API_KEY: SMOKE_DECOY_API_KEY,
    ANTHROPIC_BASE_URL: `http://127.0.0.1:${port}`,
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
    DISABLE_TELEMETRY: "1",
    DISABLE_AUTOUPDATER: "1",
    SOLEUR_BWRAP_SECCOMP_BPF: bpfPath,
    // A scratch config dir keeps the synthetic transcript out of the shared HOME. Runtime mode (the production container) also
    // puts the CLI's temp base inside it, so its persisted Bash output stays out of the shared /tmp/claude-<uid> (see scratchEnv).
    ...(runtime ? scratchEnv(cfg) : { CLAUDE_CONFIG_DIR: cfg }),
  };

  const controller = new AbortController();
  const toolResults = [];
  let thrown = "";
  let timedOut = false;
  const timer = setTimeout(() => { timedOut = true; controller.abort(); }, SMOKE_INTERNAL_CAP_MS);
  try {
    const q = query({
      prompt: "run it",
      options: {
        abortController: controller,
        cwd: ws,
        env,
        sandbox,
        allowedTools: ["Bash"],
        permissionMode: "default",
        canUseTool: async (_name, input) => ({ behavior: "allow", updatedInput: input }),
        maxTurns: SMOKE_CALLS + 2,
        model: "claude-haiku-5-5",
        settingSources: [],
      },
    });
    for await (const m of q) {
      if (m.type !== "user" || !Array.isArray(m.message?.content)) continue;
      for (const b of m.message.content) {
        if (b.type !== "tool_result") continue;
        const i = nonces.findIndex((_, k) => toolUseId(k) === b.tool_use_id);
        if (i !== -1) toolResults[i] = { isError: b.is_error === true, content: toolResultText(b) };
      }
    }
  } catch (e) {
    if (!timedOut) thrown = String(e);
  } finally {
    clearTimeout(timer);
    controller.abort();
  }
  const v = smokeVerdict({ nonces, dispatched: state.dispatched, toolResults, thrown, timedOut, coverage });
  // Runtime mode adds observations the host journals and cross-checks (selector, masks_missing, masks_created, masks_note); the verdict
  // contract is unchanged.
  emit(runtime ? { ...v, selector: selectorName, ...maskFields(masksResult) } : v);
  server.close();
  process.exit(0);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.env.SMOKE === "1") await runSmoke();
  else await runDefault();
}
