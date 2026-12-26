// The real-SDK suites prove that their command ran through OUR bwrap shim (test/helpers/bwrap-log.ts). This file proves the proof: the
// wrapper records and starts what it says, the installer never touches a person's machine, CI installs it wherever the suites run, and
// every file under test/, scripts/ and infra/ that names the SDK package in code, or starts a `claude` binary, has a row here.
//
// What the census cannot see:
//   - a suite that reaches the SDK only through a module of server/, lib/ or app/ (test/sdk-query-sites.test.ts lists those modules) or
//     through a listed file under another name (it starts a listed script, or imports a helper that re-exports the SDK),
//   - a package or binary name that is put together at run time or read from the environment (`$CLAUDE_BIN`),
//   - a file with a mock of the SDK that still loads the real one: in a child process, or through `spy: true`, a typed or `function` factory, `require` or a constant,
//   - a CLI start that CLI_STARTS and CLI_COMMAND do not know: cross-spawn in TypeScript, `if claude …` or `env X=y claude …` in shell,
//   - other languages, files without an extension, and files outside those three directories,
//   - whether a row's class is true. "wrapper" rows are checked for `expectRan`, once per file; "no session" rows only for an import by name.

import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { spawnSync } from "node:child_process";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

import { BwrapLog, TEST_BWRAP, wrapperProblem } from "./helpers/bwrap-log";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const REPO_ROOT = join(APP_ROOT, "..", "..");
const INSTALLER = join(APP_ROOT, "scripts", "install-test-bwrap-wrapper.sh");
const SWITCH = "SOLEUR_TEST_BWRAP_UNSHIMMED";
const read = (p: string) => readFileSync(join(APP_ROOT, p), "utf8");

const install = (args: string[], env: Record<string, string> = {}) =>
  spawnSync("bash", [INSTALLER, ...args], {
    encoding: "utf8",
    timeout: 20_000,
    env: { NODE_ENV: "test", PATH: process.env.PATH ?? "/usr/bin:/bin", ...env },
  });

describe.skipIf(process.platform !== "linux")("the wrapper", () => {
  let root: string;
  let etc: string;
  let wrapper: string;
  let recorder: string;
  let recorded: string;

  beforeAll(() => {
    root = mkdtempSync(join(tmpdir(), "bwrap-wrapper-"));
    etc = join(root, "etc");
    mkdirSync(etc);
    const r = install(["--into", etc]);
    expect(r.status, r.stderr).toBe(0);
    wrapper = join(etc, "soleur-test-bwrap", "bwrap");
    // Stands in for the system bwrap BEHIND the shim: it runs only when the shim ran, and keeps what the shim passed on.
    recorder = join(root, "real-bwrap");
    recorded = join(root, "real-argv");
    writeFileSync(recorder, `#!/bin/bash\nprintf '%s\\n' "$@" > ${JSON.stringify(recorded)}\n`);
    chmodSync(recorder, 0o755);
  });
  afterAll(() => rmSync(root, { recursive: true, force: true }));

  const call = (argv: string[], env: Record<string, string> = {}, bin = wrapper) => {
    rmSync(recorded, { force: true });
    return spawnSync(bin, argv, {
      encoding: "utf8",
      timeout: 20_000,
      env: { NODE_ENV: "test", PATH: process.env.PATH ?? "/usr/bin:/bin", SOLEUR_BWRAP_REAL: recorder, ...env },
    });
  };
  const SETUP = ["--unshare-user", "--unshare-pid", "--ro-bind", "/", "/", "--dev", "/dev", "--tmpfs", "/proc", "--bind", "/proc", "/proc"];

  it("runs this checkout's shim and records the call", () => {
    const log = new BwrapLog();
    try {
      const r = call([...SETUP, "--", "sh", "-c", "echo MARKER_A"], { SOLEUR_TEST_BWRAP_LOG: log.dir });
      expect(r.status, r.stderr).toBe(0);
      const passedOn = readFileSync(recorded, "utf8").split("\n");
      expect(passedOn, "the shim adds its filter").toContain("--add-seccomp-fd");
      const own = log.expectRan("MARKER_A");
      expect(own).toHaveLength(1);
      expect(own[0]!.filterSet).toBe(false);
      expect(own[0]!.argv.slice(0, 2)).toEqual(["--unshare-user", "--unshare-pid"]);
    } finally {
      log.dispose();
    }
  });

  it("records whether the caller chose the filter", () => {
    const log = new BwrapLog();
    try {
      call([...SETUP, "--", "sh", "-c", "echo MARKER_F"], {
        SOLEUR_TEST_BWRAP_LOG: log.dir,
        SOLEUR_BWRAP_SECCOMP_BPF: join(APP_ROOT, "infra", "bwrap-userns-clone3-deny.bpf"),
      });
      expect(log.expectRan("MARKER_F")[0]!.filterSet).toBe(true);
    } finally {
      log.dispose();
    }
  });

  it("drops the value of every --setenv, also when a name or value looks like the flag", () => {
    const log = new BwrapLog();
    try {
      call(["--setenv", "TOKEN_A", "v-one", "--setenv", "--setenv", "v-two", "--setenv", "TOKEN_B", "--setenv", ...SETUP, "--", "sh", "-c", "echo MARKER_E"], {
        SOLEUR_TEST_BWRAP_LOG: log.dir,
      });
      const { argv } = log.expectRan("MARKER_E")[0]!;
      expect(argv.slice(0, 10)).toEqual([
        "--setenv", "TOKEN_A", "<dropped>", "--setenv", "--setenv", "<dropped>", "--setenv", "TOKEN_B", "<dropped>", "--unshare-user",
      ]);
      expect(argv.join(" ")).not.toMatch(/v-one|v-two/);
    } finally {
      log.dispose();
    }
  });

  it("refuses the call when it cannot write a record", () => {
    const r = call([...SETUP, "--", "true"], { SOLEUR_TEST_BWRAP_LOG: join(root, "absent") });
    expect(r.status).toBe(65);
    expect(existsSync(recorded), "nothing ran").toBe(false);
  });

  it(`skips the shim only for ${SWITCH}=1, and the record says so`, () => {
    const log = new BwrapLog();
    try {
      const r = call(["--version"], { SOLEUR_TEST_BWRAP_LOG: log.dir, [SWITCH]: "1" });
      expect(existsSync(recorded), "the system bwrap ran, not the one behind the shim").toBe(false);
      expect(r.stdout).toMatch(/^bubblewrap /);
      expect(log.calls().map((c) => c.mode)).toEqual(["unshimmed"]);
      call([...SETUP, "--", "sh", "-c", "echo MARKER_S"], { SOLEUR_TEST_BWRAP_LOG: log.dir, [SWITCH]: "yes" });
      expect(log.expectRan("MARKER_S")).toHaveLength(1);
    } finally {
      log.dispose();
    }
  });

  it("expectRan rejects a log without the suite's own command, and a command that ran the other way", () => {
    const log = new BwrapLog();
    try {
      expect(() => log.expectRan("MARKER_V")).toThrow(/SHIM_NOT_PROVEN: of 0 /);
      call(["--version"], { SOLEUR_TEST_BWRAP_LOG: log.dir });
      expect(() => log.expectRan("MARKER_V")).toThrow(/SHIM_NOT_PROVEN: of 1 .* 0 hold/);
      // The marker before the boundary is an option of the sandbox, not the command.
      call(["--setenv", "MARKER_V", "x", ...SETUP, "--", "true"], { SOLEUR_TEST_BWRAP_LOG: log.dir });
      expect(() => log.expectRan("MARKER_V")).toThrow(/SHIM_NOT_PROVEN: of 2 .* 0 hold/);
      call(["--ro-bind", "/", "/", "--", "true", "MARKER_V"], { SOLEUR_TEST_BWRAP_LOG: log.dir, [SWITCH]: "1" });
      expect(() => log.expectRan("MARKER_V")).toThrow(/1 of those did not run as "shim"/);
      expect(log.expectRan("MARKER_V", "unshimmed")).toHaveLength(1);
      log.clear();
      expect(log.calls()).toEqual([]);
    } finally {
      log.dispose();
    }
  });

  it("keeps two suites apart, and each directory private", () => {
    const [a, b] = [new BwrapLog(), new BwrapLog()];
    try {
      call([...SETUP, "--", "sh", "-c", "echo MARKER_1"], { SOLEUR_TEST_BWRAP_LOG: a.dir });
      call([...SETUP, "--", "sh", "-c", "echo MARKER_2"], { SOLEUR_TEST_BWRAP_LOG: b.dir });
      expect(a.expectRan("MARKER_1")).toHaveLength(1);
      expect(b.expectRan("MARKER_2")).toHaveLength(1);
      expect(() => a.expectRan("MARKER_2")).toThrow(/SHIM_NOT_PROVEN/);
      for (const log of [a, b]) {
        expect(statSync(log.dir).mode & 0o777).toBe(0o700);
        for (const f of readdirSync(log.dir)) expect(statSync(join(log.dir, f)).mode & 0o777).toBe(0o600);
      }
    } finally {
      a.dispose();
      b.dispose();
    }
  });

  it("the readiness check names what is wrong", () => {
    const admin = join(etc, "claude-code", "managed-settings.json");
    expect(JSON.parse(readFileSync(admin, "utf8"))).toEqual({ sandbox: { bwrapPath: TEST_BWRAP } });
    expect(wrapperProblem(admin, wrapper)).toBeNull();
    expect(wrapperProblem(join(root, "none.json"), wrapper)).toMatch(/no readable/);
    expect(wrapperProblem(admin, join(root, "none"))).toMatch(/is missing/);
    expect(wrapperProblem(admin, recorder)).toMatch(/another checkout/);
    // The production file names the installed shim, not the wrapper: it records nothing.
    expect(wrapperProblem(join(APP_ROOT, "infra", "claude-managed-settings.json"), wrapper)).toMatch(/does not name/);
  });

  it("the installer refuses a person's machine, an existing admin file and an incomplete checkout", () => {
    const notCi = install(["--ci"]);
    expect(notCi.status).toBe(2);
    expect(notCi.stderr).toMatch(/run-with-test-bwrap-wrapper\.sh/);
    if (process.getuid?.() !== 0) expect(install(["--ci"], { GITHUB_ACTIONS: "true" }).status, "not root").toBe(2);
    for (const target of ["/etc", "/"]) expect(install(["--into", target]).status, target).toBe(2);
    expect(install([]).status).toBe(2);
    const again = install(["--into", etc]);
    expect(again.status).toBe(1);
    expect(again.stderr).toMatch(/exists; not replacing it/);
    const copy = join(root, "copy");
    mkdirSync(join(copy, "scripts"), { recursive: true });
    cpSync(INSTALLER, join(copy, "scripts", "install.sh"));
    mkdirSync(join(root, "etc2"));
    const torn = spawnSync("bash", [join(copy, "scripts", "install.sh"), "--into", join(root, "etc2")], { encoding: "utf8", timeout: 20_000 });
    expect(torn.status).toBe(1);
    expect(torn.stderr).toMatch(/shim or its filter is missing/);
  });
});

// ---- where the suites run ------------------------------------------------------------------------------------------------------

/** The text of each step of a job, in order. A step starts at `      - `. */
function jobSteps(workflow: string, job: string): string[] {
  const text = readFileSync(join(REPO_ROOT, ".github", "workflows", workflow), "utf8");
  const start = text.indexOf(`\n  ${job}:\n`);
  if (start < 0) throw new Error(`${workflow} has no job ${job}`);
  const rest = text.slice(start + 1).split("\n");
  const end = rest.findIndex((l, i) => i > 0 && /^ {2}\S/.test(l) && !l.startsWith("  #"));
  return (end < 0 ? rest : rest.slice(0, end))
    .filter((l) => !/^\s*#/.test(l))
    .join("\n")
    .split(/^ {6}- /m)
    .slice(1);
}

describe("CI installs the wrapper before it runs the suites", () => {
  it.each(["ci.yml", "main-health-monitor.yml"])("%s, job test-webplat", (workflow) => {
    const steps = jobSteps(workflow, "test-webplat");
    const installs = steps.findIndex((s) => /^\s*sudo -n env GITHUB_ACTIONS="\$GITHUB_ACTIONS" bash apps\/web-platform\/scripts\/install-test-bwrap-wrapper\.sh --ci$/m.test(s));
    const runs = steps.findIndex((s) => s.includes('C4_BWRAP_REQUIRED: "1"') && s.includes("scripts/test-all.sh"));
    expect(installs, "no step installs the wrapper").toBeGreaterThanOrEqual(0);
    expect(runs, "no step runs the suites with C4_BWRAP_REQUIRED").toBeGreaterThan(installs);
  });
});

// ---- every file that starts the real SDK -----------------------------------------------------------------------------------------

/**
 * - wrapper: its command runs through test/helpers/bwrap-test-wrapper.sh, and it asserts that (`expectRan`).
 * - own admin file: another admin file selects the shim, or a recorder in front of it.
 * - unshimmed: it starts a session without either; `why` says what makes that right.
 * - no session: it names the package or the binary and starts no session; `why` says what it does with the name.
 */
type Class = "wrapper" | "own admin file" | "unshimmed" | "no session";
/** A new file that starts the real SDK goes here, normally as "wrapper". Every class but the first two needs its reason. */
const REAL_SDK_FILES: Record<string, { class: Class; why?: string }> = {
  "test/agent-sandbox-credential-deny-behavioural.test.ts": { class: "wrapper" },
  "test/broker-mechanism-spike.test.ts": { class: "wrapper" },
  "test/sandbox-credential-deny-argv.test.ts": { class: "wrapper" },
  "test/sandbox-credential-deny-runtime.test.ts": { class: "wrapper" },
  "test/sandbox-isolation.test.ts": { class: "wrapper" },
  "test/sandbox-proc-mask-runtime.test.ts": { class: "wrapper" },
  "test/sandbox-wrapped-command-runtime.test.ts": { class: "wrapper" },
  "test/worktree-enter-sandbox.test.ts": { class: "wrapper" },
  "scripts/plugin-root-sandbox-propagation-probe.mjs": { class: "own admin file" },
  "scripts/remeasure-sdk-sandbox-network-cache.sh": { class: "own admin file" },
  "scripts/sandbox-canary.mjs": { class: "own admin file" },
  "test/helpers/netns-egress-harness.mts": { class: "own admin file" },
  "test/sandbox-capture.test.ts": { class: "own admin file", why: "unit rows of the capture and of the plugin-root probe, on a stand-in SDK" },
  "test/sandbox-network-access-runtime.test.ts": { class: "own admin file" },
  "test/sandbox-network-cache-verdict.test.ts": { class: "own admin file", why: "unit rows of the harness: they load a stand-in SDK" },
  "scripts/dev-probe-approval-gate.ts": { class: "unshimmed", why: "a developer's probe of the approval callback, run by hand" },
  "scripts/dev-probe-destroy-ask.ts": { class: "unshimmed", why: "a developer's probe of the approval callback, run by hand" },
  "scripts/spike/cache-control-forwarding.ts": { class: "unshimmed", why: "measures request fields; it runs no Bash" },
  "test/canusertool-caching.test.ts": { class: "unshimmed", why: "asks for Read only: Bash is disallowed" },
  "test/model-relay-cli-traffic.test.ts": { class: "unshimmed", why: "watches where the CLI connects; the stub answers with text, so no Bash runs" },
  "test/infra/egress-chain/sdk-sandbox-driver.mts": { class: "unshimmed", why: "measures the egress chain, not the sandbox's masks" },
  "test/agent-auth-cli-contract.test.ts": { class: "unshimmed", why: "reads the CLI's answer to a refused login: no model turn, so no Bash runs" },
  "test/server/inngest/claude-cli-pin-knows-models.test.ts": { class: "unshimmed", why: "reads which model the CLI asks for; the stub answers with text, so no Bash runs" },
  "infra/lib/sdk-bash-probe.mjs": {
    class: "own admin file",
    why: "runs in the production image, whose admin file names the shim; its verdict passes only when every call shows the shim's effect from inside the sandbox (shimEvidence)",
  },
  "scripts/sandbox-canary-verify-in-image.sh": { class: "own admin file", why: "starts the capture after scripts/lib/in-image-bwrap-recorder.sh" },
  "scripts/real-sdk-ask-probe.sh": { class: "unshimmed", why: "starts scripts/dev-probe-destroy-ask.ts, which has its own row" },
  "scripts/sdk-bump-sandbox-gate.sh": { class: "own admin file", why: "starts the capture, which stops unless its recorders are in place" },
  "infra/cf-sandbox-trial/worker/src/probes.mjs": { class: "no session", why: "asks the CLI for its version" },
  "scripts/real-sdk-ask-probe.test.sh": { class: "no session", why: "writes a lockfile fixture" },
  "scripts/sdk-bump-sandbox-gate.test.sh": { class: "no session", why: "writes a lockfile fixture" },
  "test/agent-sandbox-seccomp-selector.test.ts": { class: "no session", why: "searches the sources for the name" },
  "test/approval-guard1-mutation.test.sh": { class: "no session", why: "rewrites an import line in a copy" },
  "test/approval/decide-boundary.test.ts": { class: "no session", why: "searches import graphs for the name" },
  "test/claude-pin-lockstep.test.ts": { class: "no session", why: "compares versions; stand-in binaries print them" },
  "test/dockerfile-vitest-version-pin.test.ts": { class: "no session", why: "reads the package list" },
  "test/egress-audit-agent-surface-absence.test.ts": { class: "no session", why: "searches the sources for the name" },
  "test/helpers/vendored-bwrap-tail.ts": { class: "no session", why: "reads the bytes of the vendored binaries" },
  "test/model-relay-wiring.test.ts": { class: "no session", why: "keeps the real module but replaces `query`" },
  "test/plugin-pretooluse-hooks-web-parity.test.ts": { class: "no session", why: "source text for its own detector" },
  "test/remeasure-sdk-sandbox-network-cache.test.sh": { class: "no session", why: "runs the script on a stand-in SDK, harness and binary" },
  "test/remote-query-spike/boundary-guard.test.ts": { class: "no session", why: "source text for its own detector" },
  "test/sandbox-canary.test.ts": { class: "no session", why: "compares the pin with the fixture; its live arm runs bwrap itself, without the SDK" },
  "test/sandbox-startup-classifier.test.ts": { class: "no session", why: "reads the bytes of the vendored binaries" },
  "test/sandbox-vendored-argv-tail.test.ts": { class: "no session", why: "reads the bytes of the vendored binaries" },
  "test/sdk-query-sites.test.ts": { class: "no session", why: "searches the sources for the name" },
  "test/server/cron-no-byok-lease-sweep.test.ts": { class: "no session", why: "source text for its own detector" },
  "test/server/inngest/cron-bug-fixer.test.ts": { class: "no session", why: "`spawn` is mocked" },
  "test/server/inngest/cron-claude-eval-mcp-flags.test.ts": { class: "no session", why: "`spawn` is mocked" },
  "test/server/inngest/cron-claude-eval-substrate-exit.test.ts": { class: "no session", why: "starts a stand-in binary" },
  "test/server/inngest/execution-placement.test.ts": { class: "no session", why: "source text for its own detector" },
};

const SELF = "test/bwrap-test-wrapper.test.ts";
const PKG = String.raw`["'\`]@anthropic-ai/claude-agent-sdk(?:/[\w./-]+)?["'\`]`;
const NAMES_SDK = /@anthropic-ai\/claude-agent-sdk|["'`]claude-agent-sdk/;
const MOCKS_SDK = new RegExp(String.raw`vi\.(?:do)?[mM]ock\(\s*${PKG}`);
/** The real module next to its mock: importActual, an unmock, or a mock factory that takes the original. */
const KEEPS_REAL_SDK = new RegExp(
  String.raw`importActual\s*(?:<[^(]*>)?\(\s*${PKG}|[uU]nmock\(\s*${PKG}|[mM]ock\(\s*${PKG}\s*,\s*(?:async\s*)?\(?\s*\w+\s*\)?\s*=>`,
);
const CLI_STARTS = [
  /\.bin\/claude\b/,
  /(?<![\w./-])claude["']?\s+-{1,2}[a-z]/, // a command line: claude -p
  /\/claude["']?\s+-{1,2}[a-z]/, // the same with a path
  /\bnpx\s+(?:-\S+\s+)*@anthropic-ai\/claude-code/,
];
/** Shell only: `claude` at the start of a command, before a prompt, a redirect or nothing. A word after it is prose or a subcommand. */
const CLI_COMMAND = /(?:^|[|;&(]|\b(?:exec|then|do|else)\s|\btimeout\s[\w. -]+\s)\s*(?:\w+=\S*\s+)*claude(?=[ \t]*(?:$|["'$\\<>|;)&]))/m;
/** A string that is `claude` or ends in `/claude`, in a file that starts processes. */
const CLI_LITERAL = /["'`](?:[^"'`\s]*\/)?claude["'`]/;
const STARTS_PROCESSES = /child_process|\bBun\.spawn|\bexeca\b|\bnode-pty\b/;

/** Source without comment lines and without references to the SDK that TypeScript erases. */
function runtimeCode(src: string): string {
  return src
    .replace(/^\s*(?:\/\/|#|\*).*$/gm, "")
    .replace(/^\s*\/\*.*\*\/\s*$/gm, "")
    .replace(new RegExp(String.raw`\b(?:import|export)\s+type\b[^;"'\`]*\bfrom\s*${PKG}`, "g"), "")
    .replace(new RegExp(String.raw`\bimport\s*\{(?:\s*type\s+[\w$]+(?:\s+as\s+[\w$]+)?\s*,?)+\s*\}\s*from\s*${PKG}`, "g"), "")
    .replace(new RegExp(String.raw`\btypeof\s+import\(\s*${PKG}\s*\)`, "g"), "")
    .replace(new RegExp(String.raw`\bimport\(\s*${PKG}\s*\)\.[A-Z]`, "g"), "");
}

/** Must this file have a row: does it name the SDK, the `claude` binary, the canary's capture or the network-cache harness? */
function needsRow(path: string, src: string): boolean {
  const code = runtimeCode(src);
  if (/\bnetns-egress-harness\.m[tj]s\b/.test(code) || path.endsWith("netns-egress-harness.mts")) return true;
  if (/\bdoCapture\b/.test(code) || /sandbox-canary\.mjs["'\s,]*--(?:capture|verify)\b/.test(code)) return true;
  if (/\.(?:ba)?sh$/.test(path) && CLI_COMMAND.test(code)) return true;
  if (CLI_STARTS.some((re) => re.test(code)) || (STARTS_PROCESSES.test(code) && CLI_LITERAL.test(code))) return true;
  return NAMES_SDK.test(code) && (!MOCKS_SDK.test(code) || KEEPS_REAL_SDK.test(code));
}

/** An import of the SDK that runs. */
const IMPORTS_SDK = new RegExp(String.raw`^(?:import|export)\b[^;"'\`]*${PKG}|\b(?:import|require)\(\s*(?:require\.resolve\(\s*)?${PKG}`, "m");

function sources(dir: string): string[] {
  return readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) => {
    const p = `${dir}/${e.name}`;
    if (e.isDirectory()) return e.name === "node_modules" ? [] : sources(p);
    return e.isFile() && /\.(?:[cm]?[jt]sx?|sh)$/.test(e.name) ? [p] : [];
  });
}

describe("census of the files that name the real SDK or CLI", () => {
  const all = ["test", "scripts", "infra"].flatMap(sources).filter((p) => p !== SELF);

  it("lists every one of them, and nothing else", () => {
    expect(all.length).toBeGreaterThan(500);
    expect(all.filter((p) => needsRow(p, read(p))).sort()).toEqual(Object.keys(REAL_SDK_FILES).sort());
  });

  it("sees these ways to start it, and ignores a type, a mock and a comment", () => {
    const sdk = "@anthropic-ai/claude-agent-sdk";
    for (const src of [
      `import { query } from "${sdk}";`,
      `import { tool, query as sdkQuery } from "${sdk}";`,
      `import {\n  tool,\n  query,\n} from '${sdk}';`,
      `const { query } = await import("${sdk}");`,
      `import { doCapture } from "../scripts/sandbox-canary.mjs";`,
      `spawnSync("tsx", ["test/helpers/netns-egress-harness.mts"]);`,
      `import * as sdk from "${sdk}";\nsdk.query({});`,
      `const sdk = await import("${sdk}");`,
      `import("${sdk}").then((m) => m.query({}));`,
      `const { query } = await import(require.resolve("${sdk}"));`,
      `const PKG = "${sdk}";\nconst { query } = await import(PKG);`,
      `import { startup } from "${sdk}";`,
      `import { type Options, unstable_v2_createSession } from "${sdk}";`,
      `import { query } from "${sdk}/sdk.mjs";`,
      `export { query } from "${sdk}";`,
      `vi.mock("${sdk}", () => ({ query: vi.fn() }));\nconst real = await vi.importActual("${sdk}");`,
      `vi.mock("${sdk}", async (importOriginal) => ({ ...(await importOriginal()) }));`,
      `const { doCapture } = await import("../scripts/sandbox-canary.mjs");`,
      `spawnSync("bun", ["scripts/sandbox-canary.mjs", "--capture"]);`,
      `import { spawnSync } from "node:child_process";\nspawnSync("claude", ["-p", "hi"]);`,
      `import { spawn } from "node:child_process";\nconst bin = join(dir, "claude");\nspawn(bin, []);`,
      `spawnSync("node_modules/.bin/claude", ["-p", "hi"]);`,
      `execSync("claude --print hi");`,
      `vi.mock("${sdk}", () => ({ query: vi.fn() }));\nexecSync("/usr/local/bin/claude -p hi");`,
      `claude -p hi`,
      `"$dir/claude" -p hi`,
      `npx -y @anthropic-ai/claude-code -p hi`,
    ]) {
      expect(needsRow("test/new.test.ts", src), src).toBe(true);
    }
    for (const src of [`claude "$PROMPT"`, `echo hi | claude`, `claude \\\n  -p hi`, `out="$(HOME=/x claude "$P")"`, `if x; then claude; fi`, `timeout -k 5 60 claude "$P"`]) {
      expect(needsRow("test/new.test.sh", src), src).toBe(true);
    }
    for (const src of [`# claude "$PROMPT"`, `cp x ~/.claude/y`, `for f in claude codex; do :; done`, `echo "the claude binary"`]) {
      expect(needsRow("test/new.test.sh", src), src).toBe(false);
    }
    for (const src of [
      `import type { SDKMessage } from "${sdk}";`,
      `import type * as Sdk from "${sdk}";\nlet q: Sdk.Query;`,
      `import { type Query, type Options as O } from "${sdk}";`,
      `let q: typeof import("${sdk}");\nlet m: import("${sdk}").SDKMessage;`,
      `const author = "app/claude";`,
      `cp x ~/.claude/settings.json`,
      `// import { query } from "${sdk}";`,
      `import { query } from "${sdk}";\nvi.mock("${sdk}", () => ({ query: vi.fn() }));`,
    ]) {
      expect(needsRow("test/new.test.ts", src), src).toBe(false);
    }
  });

  it("gives a reason for each file that is not shimmed, and a file without a session does not import the SDK", () => {
    for (const [path, row] of Object.entries(REAL_SDK_FILES)) {
      if (row.class === "unshimmed" || row.class === "no session") expect(row.why, path).toBeTruthy();
      if (row.class === "no session") expect(IMPORTS_SDK.test(runtimeCode(read(path))), `${path} imports the SDK`).toBe(false);
    }
    expect(IMPORTS_SDK.test(runtimeCode(read("infra/lib/sdk-bash-probe.mjs")))).toBe(true);
  });

  it("every wrapper suite asserts on its own command, and none puts a shim on PATH", () => {
    for (const [path, row] of Object.entries(REAL_SDK_FILES)) {
      if (row.class !== "wrapper") continue;
      const src = read(path);
      expect(/\.expectRan\(/.test(src), `${path}: no expectRan()`).toBe(true);
      expect(src.includes("SOLEUR_TEST_BWRAP_LOG"), `${path}: names no log directory`).toBe(true);
      // sandbox-isolation's direct tier runs bwrap itself and finds the shim on PATH; only its query() tier starts the SDK.
      const sdkPart = path === "test/sandbox-isolation.test.ts" ? src.slice(src.indexOf("\nlet bwrapLog")) : src;
      expect(/stubEnv\("PATH"|PATH: `\$\{shimDir\}/.test(sdkPart), `${path}: PATH does not select the sandbox binary`).toBe(false);
    }
  });

  it(`in test/, scripts/, infra/ and the workflows, only the credential-deny control arm sets ${SWITCH}`, () => {
    const workflowDir = join(REPO_ROOT, ".github", "workflows");
    const workflows = readdirSync(workflowDir, { withFileTypes: true }).filter((f) => f.isFile()).map((f) => join(workflowDir, f.name));
    const users = [...all.map((p) => join(APP_ROOT, p)), ...workflows]
      .filter((p) => readFileSync(p, "utf8").includes(SWITCH))
      .map((p) => relative(APP_ROOT, p));
    expect(users.sort()).toEqual(["test/helpers/bwrap-test-wrapper.sh", "test/sandbox-credential-deny-runtime.test.ts"]);
  });

  it("the wrapper cannot reach an image or a host (infra/sandbox-hardening-contract.sh)", () => {
    const r = spawnSync("bash", [join(APP_ROOT, "infra", "sandbox-hardening-contract.sh")], { cwd: REPO_ROOT, encoding: "utf8", timeout: 60_000 });
    expect(r.status, `${r.stdout}\n${r.stderr}`).toBe(0);
    expect(r.stdout).toContain("sandbox-hardening-contract:ok");
  });
});
