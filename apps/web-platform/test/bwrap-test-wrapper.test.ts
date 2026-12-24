// The real-SDK suites prove that their command ran through OUR bwrap shim (test/helpers/bwrap-log.ts). This file proves the proof: the
// wrapper records and starts what it says, the installer never touches a person's machine, CI installs it wherever the suites run, and
// no file starts the real SDK without being listed here.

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

type Class = "wrapper" | "own admin file" | "unshimmed";
/** `unshimmed` needs its reason. A new file that starts the real SDK goes here, normally as "wrapper". */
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
  "test/sandbox-capture.test.ts": { class: "own admin file", why: "unit rows of the capture: it stops before the SDK is loaded" },
  "test/sandbox-network-access-runtime.test.ts": { class: "own admin file" },
  "test/sandbox-network-cache-verdict.test.ts": { class: "own admin file", why: "unit rows of the harness: they load a stand-in SDK" },
  "scripts/dev-probe-approval-gate.ts": { class: "unshimmed", why: "a developer's probe of the approval callback, run by hand" },
  "scripts/dev-probe-destroy-ask.ts": { class: "unshimmed", why: "a developer's probe of the approval callback, run by hand" },
  "scripts/spike/cache-control-forwarding.ts": { class: "unshimmed", why: "measures request fields; it runs no Bash" },
  "test/canusertool-caching.test.ts": { class: "unshimmed", why: "asks for Read only: Bash is disallowed" },
  "test/model-relay-cli-traffic.test.ts": { class: "unshimmed", why: "watches where the CLI connects; the stub answers with text, so no Bash runs" },
  "test/infra/egress-chain/sdk-sandbox-driver.mts": { class: "unshimmed", why: "measures the egress chain, not the sandbox's masks" },
};

const SELF = "test/bwrap-test-wrapper.test.ts";
const MOCKS_SDK = /vi\.(?:do)?[mM]ock\(\s*["']@anthropic-ai\/claude-agent-sdk["']/;

/** Does this source start the real SDK: its `query`, the canary's `doCapture`, or the network-cache harness? */
function startsRealSdk(path: string, src: string): boolean {
  const code = src.replace(/^\s*(?:\/\/|#|\*).*$/gm, "");
  if (/\bnetns-egress-harness\.m[tj]s\b/.test(code) || path.endsWith("netns-egress-harness.mts")) return !path.endsWith(".test.sh");
  if (/^import\s*\{[^}]*\bdoCapture\b[^}]*\}\s*from/m.test(code)) return true;
  if (MOCKS_SDK.test(code)) return false;
  if (/^import\s*\{[^}]*(?<!type )\bquery\b[^}]*\}\s*from\s*["']@anthropic-ai\/claude-agent-sdk["']/m.test(code)) return true;
  return /\bquery\b[^;]*\bawait import\(\s*(?:["']@anthropic-ai\/claude-agent-sdk["']|SDK_PACKAGE)\s*\)/.test(code);
}

function sources(dir: string): string[] {
  return readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) => {
    const p = `${dir}/${e.name}`;
    if (e.isDirectory()) return e.name === "node_modules" ? [] : sources(p);
    return e.isFile() && /\.(?:[cm]?[jt]sx?|sh)$/.test(e.name) ? [p] : [];
  });
}

describe("census of the files that start the real SDK", () => {
  const all = [...sources("test"), ...sources("scripts")].filter((p) => p !== SELF);

  it("lists every one of them, and nothing else", () => {
    expect(all.length).toBeGreaterThan(500);
    expect(all.filter((p) => startsRealSdk(p, read(p))).sort()).toEqual(Object.keys(REAL_SDK_FILES).sort());
  });

  it("sees each way to start it, and ignores a type, a mock and a comment", () => {
    const sdk = "@anthropic-ai/claude-agent-sdk";
    for (const src of [
      `import { query } from "${sdk}";`,
      `import { tool, query as sdkQuery } from "${sdk}";`,
      `import {\n  tool,\n  query,\n} from '${sdk}';`,
      `const { query } = await import("${sdk}");`,
      `import { doCapture } from "../scripts/sandbox-canary.mjs";`,
      `spawnSync("tsx", ["test/helpers/netns-egress-harness.mts"]);`,
    ]) {
      expect(startsRealSdk("test/new.test.ts", src), src).toBe(true);
    }
    for (const src of [
      `import type { SDKMessage } from "${sdk}";`,
      `import { tool } from "${sdk}";`,
      `// import { query } from "${sdk}";`,
      `import { query } from "${sdk}";\nvi.mock("${sdk}", () => ({ query: vi.fn() }));`,
    ]) {
      expect(startsRealSdk("test/new.test.ts", src), src).toBe(false);
    }
  });

  it("gives a reason for each unshimmed file", () => {
    for (const [path, row] of Object.entries(REAL_SDK_FILES)) if (row.class === "unshimmed") expect(row.why, path).toBeTruthy();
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

  it(`only the credential-deny control arm sets ${SWITCH}`, () => {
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
