// What the Claude CLI's sandbox builder does, read from the calls it made: infra/sandbox-captured-calls.json holds every
// sandbox call of a real SDK session under our config, without and with web access (scripts/sandbox-canary.mjs --capture; the
// SDK-bump gate in ci.yml captures again and compares). The bundle is bytecode from 2.1.354 on, so its source cannot be scanned.
//
// A capture sees only the calls we make it do. A mount that the CLI adds under some other condition is not visible here.
//
// The mount table below is written out on purpose. After a capture that changes it, decide whether a tenant can read or write
// anything new through the changed mount BEFORE you change the table: that is a security decision, not a way to turn this green.

import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { assertTailMatchesFixture, readFixtureTail } from "./helpers/vendored-bwrap-tail";

type Row = string[];
interface Call {
  command: string[];
  vendor: Row[];
  passed: Row[] | null;
}
interface Captured {
  schema: string;
  runs: { allowWebEgress: boolean; calls: Call[] }[];
}

const APP_ROOT = join(import.meta.dirname, "..");
const captured = JSON.parse(readFileSync(join(APP_ROOT, "infra/sandbox-captured-calls.json"), "utf8")) as Captured;
const commandCalls = (allowWebEgress: boolean): Call[] =>
  captured.runs.filter((r) => r.allowWebEgress === allowWebEgress).flatMap((r) => r.calls.filter((c) => c.command.includes("user-command")));
const callOf = (allowWebEgress: boolean): Call => structuredClone(commandCalls(allowWebEgress)[0]);

// ---------------------------------------------------------------------------------------------
// The expected mounts, by what they do.

const WS = "${CANARY_WS}";
const HOME = "${HOME}";
const TMP = "/tmp/claude-0";
const SESSIONS = `${TMP}/-tmp-soleur-sandbox-canary-00000000-0000-4000-8000-0000000000a1`;
const BRIDGE_SOCKET = "/tmp/claude-http-<RANDOM>.sock";
const under = (dir: string, names: string[]) => names.map((n) => `${dir}/${n}`);

const WRITABLE = [WS, TMP, `${HOME}/.npm/_logs`, BRIDGE_SOCKET];
// Without web access the CLI binds this one writable and then read-only on top (from 2.1.354); decidingMount shows the last one.
const DEBUG_LOGS = `${HOME}/.claude/debug`;
const READ_ONLY = ["/", `${WS}/.claude/.cc-writes`, `${SESSIONS}/<SESSION>/tasks`, `${TMP}/plugin-tool-staging`];
// The CLI binds these read-only first and then binds a directory above them writable, on 2.1.321 as well, so they are writable.
// Git worktrees live in `.claude/worktrees`. The names in `.claude` that must not be written are in EMPTY_FILES.
const READ_ONLY_THEN_WRITABLE: [path: string, writable: string][] = [
  [`${WS}/.claude`, WS],
  [SESSIONS, TMP],
  [`${SESSIONS}/<SESSION>`, TMP],
];
const EMPTY_DIRS = [
  "/proc",
  "/sys",
  "/tmp/soleur-sandbox-canary",
  "/tmp/soleur-sandbox-canary-worktrees",
  "${CANARY_C4_STAGING}",
  "/tmp/cc-socks",
  "/tmp/cc-socks-0",
  "/tmp/cc-daemon-0",
  "/tmp/.cs",
  `${TMP}/bash-edit-diff`,
  "/etc/ssh/ssh_config.d",
];
const EMPTY_FILES = [
  `${TMP}/claude-settings-<RANDOM>.json`,
  ...under(`${WS}/.claude`, [
    "settings.json", "settings.local.json", "skills", "hooks", "launch.json", "workflows", "routines", "output-styles",
    "scheduled_tasks.json", "loop.md", "commands", "agents",
  ]),
  ...under(WS, [
    ".mcp.json", ".gitconfig", ".gitmodules", ".bashrc", ".bash_profile", ".zshrc", ".zprofile", ".profile", ".ripgreprc", ".vscode", ".idea",
  ]),
];
// Without web access only these parts of ~/.claude are covered; with it, all of ~/.claude and every credential store is, in both homes.
const NO_WEB_DIRS = under(`${HOME}/.claude`, ["seed-admin", "daemon", "file-history", "bridge-spawn", "projects"]);
// From 2.1.354 the CLI also covers these on their own and makes the two parents read-only, so nothing can be planted in them.
const WEB_CREDENTIAL_PARTS = under(HOME, [".ssh/agent", ".aws/boto/cache", ".aws/cli/history", ".aws/cli/cache"]);
const WEB_REMOUNTED = under(HOME, [".ssh", ".aws"]);
const WEB_DIRS = [HOME, "/home/soleur"].flatMap((h) =>
  under(h, [".ssh", ".gnupg", ".aws", ".docker", ".doppler", ".azure", ".kube", ".claude", ".config/gh", ".config/git", ".config/gcloud"]),
).concat(WEB_CREDENTIAL_PARTS);
const WEB_FILES = [HOME, "/home/soleur"].flatMap((h) =>
  under(h, [".netrc", ".git-credentials", ".gitconfig", ".npmrc", ".pypirc", ".claude.json"]),
);

const bind = (opt: string) => (p: string) => `${opt} ${p} ${p}`;
/** `passed` = after our shim, which drops the CLI's `--bind /proc /proc`. */
const expectedMounts = (web: boolean, side: "vendor" | "passed"): string[] =>
  [
    ...[...WRITABLE, ...(web ? [] : [DEBUG_LOGS])].map(bind("--bind")),
    ...(side === "vendor" ? ["--bind /proc /proc"] : []),
    ...[...READ_ONLY, ...READ_ONLY_THEN_WRITABLE.map(([p]) => p), ...(web ? [] : [DEBUG_LOGS])].map(bind("--ro-bind")),
    ...(web ? WEB_REMOUNTED : []).map((p) => `--remount-ro ${p}`),
    ...[...EMPTY_DIRS, ...(web ? WEB_DIRS : NO_WEB_DIRS)].map((p) => `--tmpfs ${p}`),
    ...[...EMPTY_FILES, ...(web ? WEB_FILES : [])].map((p) => `--ro-bind /dev/null ${p}`),
    "--dev /dev",
  ].sort();

// Every option that is not a mount. An option in neither place is an unknown one, and a finding.
const NOT_A_MOUNT = new Set([
  "--new-session", "--die-with-parent", "--unsetenv", "--setenv", "--unshare-net", "--unshare-pid", "--unshare-user", "--cap-drop",
  "--cap-add", "--add-seccomp-fd", "--sync-fd", "--info-fd",
]);
const mountRows = (rows: Row[]) => rows.filter(([opt]) => !NOT_A_MOUNT.has(opt));

// ---------------------------------------------------------------------------------------------
// The checks. Each returns findings, so the mutation rows below can ask for a specific one.

function mountFindings(rows: Row[], expected: string[]): string[] {
  const got = [...new Set(mountRows(rows).map((r) => r.join(" ")))];
  return [
    ...got.filter((m) => !expected.includes(m)).map((m) => `unexpected: ${m}`),
    ...expected.filter((m) => !got.includes(m)).map((m) => `missing: ${m}`),
  ];
}

/** The last mount that decides what is at `path`: on the path itself or on a directory above it. */
function decidingMount(rows: Row[], path: string): string | undefined {
  return mountRows(rows).findLast((r) => {
    if (r[0] === "--remount-ro") return false; // changes the flags of the mount that is there, not what is there
    const target = r[r.length - 1];
    return target === "/" || path === target || path.startsWith(`${target}/`);
  })?.join(" ");
}

function hiddenFindings(rows: Row[], web: boolean): string[] {
  const dirs = [...EMPTY_DIRS, ...(web ? WEB_DIRS : NO_WEB_DIRS)].map((p) => [p, `--tmpfs ${p}`]);
  const files = [...EMPTY_FILES, ...(web ? WEB_FILES : [])].map((p) => [p, `--ro-bind /dev/null ${p}`]);
  return [...dirs, ...files].filter(([p, want]) => decidingMount(rows, p) !== want).map(([p]) => `exposed: ${p}`);
}

/** A read-only path must be decided by its own read-only mount: a writable mount after it, on it or above it, undoes it. */
function readOnlyFindings(rows: Row[]): string[] {
  return [
    ...READ_ONLY.map((p) => [p, bind("--ro-bind")(p)]),
    ...READ_ONLY_THEN_WRITABLE.map(([p, writable]) => [p, bind("--bind")(writable)]),
  ].flatMap(([p, want]) => {
    const got = decidingMount(rows, p);
    return got === want ? [] : [`${p}: ${got}`];
  });
}

function namespaceFindings(rows: Row[]): string[] {
  const out: string[] = [];
  const all = (opt: string) => rows.filter((r) => r[0] === opt).map((r) => r.slice(1).join(" "));
  for (const opt of ["--unshare-net", "--unshare-pid", "--unshare-user"]) if (all(opt).length !== 1) out.push(`${opt} x${all(opt).length}`);
  if (all("--cap-drop").join() !== "ALL") out.push(`cap-drop: ${all("--cap-drop").join()}`);
  if (all("--cap-add").some((c) => c !== "CAP_SETFCAP")) out.push(`cap-add: ${all("--cap-add").join()}`);
  return out;
}

/**
 * The AF_UNIX-deny filter is safe for sessions without egress only because of this layout: the network namespace is unshared, the
 * bridge socket is mounted, and both socat bridges (IPv6 with an IPv4 fallback) start BEFORE the user command (#10455 a).
 */
function bridgeFindings(call: Call): string[] {
  const out: string[] = [];
  const want = "bridge-3128,bridge-3128,bridge-1080,bridge-1080,user-command";
  if (call.command.join() !== want) out.push(`order: ${call.command.join()}`);
  const net = call.vendor.findIndex(([opt]) => opt === "--unshare-net");
  const socket = call.vendor.findIndex((r) => r.join(" ") === `--bind ${BRIDGE_SOCKET} ${BRIDGE_SOCKET}`);
  if (net < 0 || socket < net) out.push(`net: --unshare-net at ${net}, bridge socket at ${socket}`);
  return out;
}

const shimmed = (vendor: Row[]): Row[] => [["--add-seccomp-fd", "<FD>"], ...vendor.filter((r) => r.join(" ") !== "--bind /proc /proc")];

// ---------------------------------------------------------------------------------------------

describe("sandbox-captured-calls: the committed capture", () => {
  it("has one command call per run, without and with web access, and nothing else but version calls", () => {
    expect(captured.schema).toBe("captured-calls-v1");
    expect(captured.runs.map((r) => r.allowWebEgress)).toEqual([false, true]);
    for (const run of captured.runs) {
      expect(commandCalls(run.allowWebEgress)).toHaveLength(1);
      for (const c of run.calls.filter((x) => !x.command.includes("user-command"))) {
        expect(c).toEqual({ command: [], vendor: [["--version"]], passed: [["--version"]] });
      }
    }
  });

  it("holds no environment value", () => {
    for (const run of captured.runs) {
      for (const c of run.calls) {
        for (const row of [...c.vendor, ...(c.passed ?? [])].filter(([opt]) => opt === "--setenv")) expect(row[2]).toBe("<DROPPED>");
      }
    }
  });

  it("ends in the same tail as infra/sandbox-canary-argv.json, which the deploy replays", () => {
    const { vendor } = callOf(false);
    const tail = vendor.slice(vendor.findLastIndex(([opt]) => opt === "--dev")).flat();
    assertTailMatchesFixture(tail, readFixtureTail(join(APP_ROOT, "infra/sandbox-canary-argv.json")), "captured call");
  });

  for (const web of [false, true]) {
    describe(web ? "with web access" : "without web access", () => {
      it("mounts exactly the expected set, before and after our shim", () => {
        const { vendor, passed } = callOf(web);
        expect(mountFindings(vendor, expectedMounts(web, "vendor"))).toEqual([]);
        expect(mountFindings(passed!, expectedMounts(web, "passed"))).toEqual([]);
      });

      it("no later mount uncovers a hidden path (after our shim)", () => {
        expect(hiddenFindings(callOf(web).passed!, web)).toEqual([]);
      });

      it("no later mount makes a read-only path writable (after our shim)", () => {
        expect(readOnlyFindings(callOf(web).passed!)).toEqual([]);
      });

      it("leaves the CLI's debug logs read-only", () => {
        const want = web ? `--tmpfs ${HOME}/.claude` : `--ro-bind ${DEBUG_LOGS} ${DEBUG_LOGS}`;
        expect(decidingMount(callOf(web).passed!, DEBUG_LOGS)).toBe(want);
      });

      it("our shim changes two things: it adds the filter and drops the CLI's --bind /proc /proc", () => {
        const { vendor, passed } = callOf(web);
        expect(passed).toEqual(shimmed(vendor));
      });

      it("unshares net, pid and user once each and drops every capability", () => {
        expect(namespaceFindings(callOf(web).passed!)).toEqual([]);
      });

      it("starts both socat bridges before the user command, in an unshared network namespace", () => {
        expect(bridgeFindings(callOf(web))).toEqual([]);
      });
    });
  }
});

describe("sandbox-captured-calls: each check finds its own defect", () => {
  const rows = () => callOf(false).passed!;
  const expected = expectedMounts(false, "passed");
  const at = (r: Row[], text: string) => {
    const i = r.findIndex((x) => x.join(" ") === text);
    expect(i, text).toBeGreaterThanOrEqual(0);
    return i;
  };

  it("an extra writable, read-only, device or overlay mount", () => {
    for (const extra of [["--bind", "/home", "/home"], ["--ro-bind", "/run", "/run"], ["--dev-bind", "/dev/kvm", "/dev/kvm"], ["--tmp-overlay", "/etc"]]) {
      expect(mountFindings([...rows(), extra], expected)).toEqual([`unexpected: ${extra.join(" ")}`]);
    }
  });

  it("a known target mounted from another source", () => {
    const r = rows();
    r[at(r, `--bind ${WS} ${WS}`)] = ["--bind", "/", WS];
    expect(mountFindings(r, expected)).toEqual([`unexpected: --bind / ${WS}`]);
  });

  it("each missing mount", () => {
    for (const m of expected) {
      expect(mountFindings(rows().filter((x) => x.join(" ") !== m), expected), m).toEqual([`missing: ${m}`]);
    }
  });

  it("an expected mount in an order that uncovers a hidden path", () => {
    const r = rows();
    const [tmp] = r.splice(at(r, `--bind ${TMP} ${TMP}`), 1);
    expect(mountFindings([...r, tmp], expected)).toEqual([]);
    expect(hiddenFindings([...r, tmp], false)).toContain(`exposed: ${TMP}/bash-edit-diff`);
    expect(hiddenFindings(callOf(false).vendor, false)).toEqual(["exposed: /proc"]);
  });

  it("each read-only mount ahead of the writable one above it", () => {
    for (const path of READ_ONLY.filter((p) => p !== "/")) {
      const r = rows();
      const [mount] = r.splice(at(r, bind("--ro-bind")(path)), 1);
      expect(mountFindings([mount, ...r], expected)).toEqual([]);
      expect(readOnlyFindings([mount, ...r]), path).toEqual([expect.stringContaining(`${path}: --bind `)]);
    }
    expect(readOnlyFindings([...rows(), ["--bind", "/", "/"]])).toContain("/: --bind / /");
  });

  it("a namespace no longer unshared, a kept capability, an added one", () => {
    expect(namespaceFindings(rows().filter(([opt]) => opt !== "--unshare-net"))).toEqual(["--unshare-net x0"]);
    expect(namespaceFindings(rows().filter(([opt]) => opt !== "--cap-drop"))).toEqual(["cap-drop: "]);
    expect(namespaceFindings([...rows(), ["--cap-add", "CAP_SETFCAP"]])).toEqual([]);
    expect(namespaceFindings([...rows(), ["--cap-add", "CAP_SYS_ADMIN"]])).toEqual(["cap-add: CAP_SYS_ADMIN"]);
  });

  it("the user command ahead of a bridge, a missing bridge or fallback, a socket mounted before the namespace", () => {
    const c = callOf(false);
    for (const command of [
      ["user-command", ...c.command.slice(0, -1)],
      c.command.slice(1),
      c.command.filter((m) => m !== "bridge-1080"),
      c.command.slice(0, -1),
    ]) {
      expect(bridgeFindings({ ...c, command })).toEqual([`order: ${command.join()}`]);
    }
    const net = at(c.vendor, "--unshare-net");
    const late = [...c.vendor.slice(0, net), ...c.vendor.slice(net + 1), ["--unshare-net"]];
    expect(bridgeFindings({ ...c, vendor: late })[0]).toMatch(/^net:/);
    expect(bridgeFindings({ ...c, vendor: c.vendor.filter((r) => r[1] !== BRIDGE_SOCKET) })[0]).toMatch(/^net:/);
  });

  it("a shim that drops or adds anything else", () => {
    const { vendor } = callOf(false);
    expect(shimmed([...vendor, ["--proc", "/proc"]])).not.toEqual(shimmed(vendor));
    expect(vendor.length, "the capture still carries the bind that the shim drops").toBe(shimmed(vendor).length);
  });
});
