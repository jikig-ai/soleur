// The capture side of scripts/sandbox-canary.mjs that runs beside a real API key: it must not start a model turn unless both
// recorders are in place, it must let the model run nothing but the scripted command, and it must not write a secret into
// infra/sandbox-captured-calls.json. No SDK, no key and no container here; the in-image scripts run the real thing.

import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import {
  CAPTURE_ADMIN_FILE_TEXT,
  CAPTURE_COMMAND,
  CAPTURE_ROOT,
  bwrapOptionRows,
  isUsernsSelfTest,
  staleLines,
  captureRecorder,
  capturedCallsRejection,
  doCapture,
  formatCapturedCalls,
  onlyCommand,
  projectCapturedCall,
} from "../scripts/sandbox-canary.mjs";

const APP_ROOT = join(import.meta.dirname, "..");
const read = (p: string) => readFileSync(join(APP_ROOT, p), "utf8");

describe("captureRecorder", () => {
  let dir: string;
  let opts: { root: string; adminFile: string; systemBinDirs: string[]; path: string };
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), "soleur-capture-"));
    mkdirSync(join(dir, "root/records"), { recursive: true });
    mkdirSync(join(dir, "bin"));
    mkdirSync(join(dir, "path"));
    for (const n of ["bwrap", "bwrap-real"]) writeFileSync(join(dir, "root", n), "#!/bin/sh\n", { mode: 0o755 });
    writeFileSync(join(dir, "admin.json"), CAPTURE_ADMIN_FILE_TEXT);
    opts = { root: join(dir, "root"), adminFile: join(dir, "admin.json"), systemBinDirs: [join(dir, "bin")], path: `${join(dir, "path")}:` };
  });
  afterEach(() => rmSync(dir, { recursive: true, force: true }));
  const problem = () => captureRecorder(opts).problem();

  it("accepts a complete installation", () => expect(problem()).toBeNull());

  it("refuses a real bwrap in a system directory or on PATH", () => {
    for (const d of ["bin", "path"]) {
      writeFileSync(join(dir, d, "bwrap"), "");
      expect(problem(), d).toBe("real_bwrap_present");
      rmSync(join(dir, d, "bwrap"));
    }
  });

  it("refuses an admin file that is missing or differs by one byte", () => {
    writeFileSync(opts.adminFile, CAPTURE_ADMIN_FILE_TEXT.trimEnd());
    expect(problem()).toBe("admin_file");
    rmSync(opts.adminFile);
    expect(problem()).toBe("admin_file");
  });

  it("refuses a recorder that is missing or not executable, and a missing record directory", () => {
    for (const n of ["bwrap", "bwrap-real"]) {
      chmodSync(join(dir, "root", n), 0o644);
      expect(problem(), n).toBe("recorder_missing");
      chmodSync(join(dir, "root", n), 0o755);
    }
    rmSync(join(dir, "root/bwrap-real"));
    expect(problem()).toBe("recorder_missing");
    writeFileSync(join(dir, "root/bwrap-real"), "", { mode: 0o755 });
    rmSync(join(dir, "root/records"), { recursive: true });
    expect(problem()).toBe("recorder_missing");
  });

  it("reads the records back, keeps empty arguments, and reports a refusal", () => {
    const rec = captureRecorder(opts);
    const records = join(dir, "root/records");
    writeFileSync(join(records, "call.a.vendor"), "--setenv\0A\0\0--\0true\0");
    writeFileSync(join(records, "call.a.passed"), "--add-seccomp-fd\x0010\0");
    writeFileSync(join(records, "call.a.env"), "/app/x");
    writeFileSync(join(records, "call.b.vendor"), "--version\0");
    expect(rec.calls()).toEqual(
      expect.arrayContaining([
        { vendor: ["--setenv", "A", "", "--", "true"], passed: ["--add-seccomp-fd", "10"], env: "/app/x" },
        { vendor: ["--version"], passed: null, env: null },
      ]),
    );
    expect(rec.refused()).toBeNull();
    writeFileSync(join(records, "refused"), "args_payload\n");
    expect(rec.refused()).toBe("args_payload");
    rec.clear();
    expect(rec.calls()).toEqual([]);
    expect(rec.refused()).toBeNull();
  });

  it("doCapture stops before the SDK is loaded when there is a problem", async () => {
    // The first thing doCapture does after the check is import the SDK and build its config: none of the other recorder methods, all
    // of which throw here, may be reached.
    const never = () => {
      throw new Error("reached");
    };
    const recorder = { problem: () => "admin_file" as const, calls: never, clear: never, refused: never };
    expect(await doCapture({ recorder })).toEqual({ ok: false, reason: "capture_preflight:admin_file" });
    // Without an explicit recorder it checks the container's own, which no test machine has.
    expect(await doCapture()).toMatchObject({ ok: false, reason: expect.stringMatching(/^capture_preflight:/) });
  });

  it("the installer writes the same paths and the same admin file", () => {
    const sh = read("scripts/lib/in-image-bwrap-recorder.sh");
    expect(sh).toContain(`\nROOT=${CAPTURE_ROOT}\n`);
    expect(sh).toContain(`printf '{"sandbox":{"bwrapPath":"%s"}}\\n' "$ROOT/bwrap" > /etc/claude-code/managed-settings.json`);
    expect(CAPTURE_ADMIN_FILE_TEXT).toBe(`{"sandbox":{"bwrapPath":"${CAPTURE_ROOT}/bwrap"}}\n`);
  });
});

describe("onlyCommand", () => {
  const { tools, canUseTool, hooks } = onlyCommand(CAPTURE_COMMAND);
  const hook = hooks.PreToolUse[0].hooks[0];
  const viaHook = async (tool_name: string, tool_input: object) =>
    ((await hook({ tool_name, tool_input })) as { hookSpecificOutput?: { permissionDecision: string } }).hookSpecificOutput?.permissionDecision ?? "pass";
  const viaCallback = async (name: string, input: object) => (await canUseTool(name, input)).behavior;

  it("lets the scripted command through, and passes on nothing but the command", async () => {
    expect(tools).toEqual(["Bash"]);
    expect(await viaHook("Bash", { command: CAPTURE_COMMAND, description: "x" })).toBe("pass");
    expect(await canUseTool("Bash", { command: CAPTURE_COMMAND, description: "x", timeout: 5 })).toEqual({
      behavior: "allow",
      updatedInput: { command: CAPTURE_COMMAND },
    });
  });

  it("refuses every other command, tool and mode, in the hook and in the callback", async () => {
    // The hook has no matcher, so it sees every tool.
    expect(hooks.PreToolUse).toHaveLength(1);
    expect(Object.keys(hooks.PreToolUse[0])).toEqual(["hooks"]);
    for (const [name, input] of [
      ["Bash", { command: "ls" }],
      ["Bash", { command: `${CAPTURE_COMMAND}; env` }],
      ["Bash", { command: ` ${CAPTURE_COMMAND}` }],
      ["Bash", { command: CAPTURE_COMMAND, dangerouslyDisableSandbox: true }],
      ["Bash", { command: CAPTURE_COMMAND, run_in_background: true }],
      ["Bash", {}],
      ["Read", { file_path: "/etc/passwd", command: CAPTURE_COMMAND }],
    ] as const) {
      expect(await viaHook(name, input), JSON.stringify(input)).toBe("deny");
      expect(await viaCallback(name, input), JSON.stringify(input)).toBe("deny");
    }
  });

  it("both paid harnesses use it and grant Bash in no other way", () => {
    for (const p of ["scripts/sandbox-canary.mjs", "scripts/plugin-root-sandbox-propagation-probe.mjs"]) {
      expect(read(p), p).toMatch(/\.\.\.onlyCommand\((CAPTURE_)?COMMAND\)/);
      expect(read(p), p).not.toMatch(/allowedTools|bypassPermissions"\s*,/);
    }
  });
});

describe("projectCapturedCall", () => {
  const roots: [string, string][] = [["/tmp/ws/1", "${CANARY_WS}"], ["/root", "${HOME}"]];
  const command = ["--", "/bin/bash", "-c", `{ socat TCP6-LISTEN:3128 || socat TCP4-LISTEN:3128; } & socat TCP6-LISTEN:1080 & eval '${CAPTURE_COMMAND}'`];
  const project = (setup: string[], passed: string[] | null = null) => projectCapturedCall({ vendor: [...setup, ...command], passed }, roots);

  it("replaces roots and random names, drops values, and reduces the command to ordered markers", () => {
    expect(
      project([
        "--unshare-net", "--setenv", "HTTP_PROXY", "http://u:p@h", "--unsetenv", "GH_TOKEN",
        "--bind", "/tmp/claude-http-6390a672adbbbe76.sock", "/tmp/claude-http-6390a672adbbbe76.sock",
        "--ro-bind", "/dev/null", "/tmp/ws/1/.mcp.json", "--tmpfs", "/root/.ssh", "--tmpfs", "/rooted",
        "--bind", "/tmp/c/2aa7e6bd-528d-44ef-84e9-6391ed3bf955/tasks", "/tmp/c/2aa7e6bd-528d-44ef-84e9-6391ed3bf955/tasks",
      ]),
    ).toEqual({
      command: ["bridge-3128", "bridge-3128", "bridge-1080", "user-command"],
      vendor: [
        ["--unshare-net"],
        ["--setenv", "HTTP_PROXY", "<DROPPED>"],
        ["--unsetenv", "GH_TOKEN"],
        ["--bind", "/tmp/claude-http-<RANDOM>.sock", "/tmp/claude-http-<RANDOM>.sock"],
        ["--ro-bind", "/dev/null", "${CANARY_WS}/.mcp.json"],
        ["--tmpfs", "${HOME}/.ssh"],
        ["--tmpfs", "/rooted"],
        ["--bind", "/tmp/c/<SESSION>/tasks", "/tmp/c/<SESSION>/tasks"],
      ],
      passed: null,
    });
  });

  it("throws instead of guessing: an unknown option, a cut-short one, a random name it does not know, a changed command", () => {
    expect(() => bwrapOptionRows(["--overlay-new", "/a"])).toThrow(/projection error/);
    expect(() => bwrapOptionRows(["--bind", "/a"])).toThrow(/projection error/);
    expect(() => project(["--tmpfs", "/tmp/new-0123456789abcdef"])).toThrow(/random name/);
    expect(() => project([], ["--", "/bin/bash", "-c", "other"])).toThrow(/changed the command/);
  });
});

describe("staleLines", () => {
  it("names the lines that only one side has, a repeated one included, and is bounded", () => {
    expect(staleLines("a,\nb\nc", "a\nb\nc")).toEqual([]);
    expect(staleLines('["--tmpfs","/a"],\nx\nx', 'x\n["--tmpfs","/b"]')).toEqual(['- 1x ["--tmpfs","/a"]', "- 1x x", '+ 1x ["--tmpfs","/b"]']);
    expect(staleLines("1\n2\n3", "", 2)).toEqual(["- 1x 1", "- 1x 2", "... 2 more"]);
  });
});

describe("isUsernsSelfTest", () => {
  const probe = ["--unshare-user", "--unshare-net", "--dev-bind", "/", "/", "/bin/true"];

  it("matches the CLI's user-namespace check and no other call", () => {
    expect(isUsernsSelfTest(probe)).toBe(true);
    expect(isUsernsSelfTest([...probe.slice(0, -1), "--", "/usr/bin/true"])).toBe(true);
    const asRoot = ["--unshare-user", "--userns-block-fd", "0", "--info-fd", "2", "--dev-bind", "/", "/", "--", "/bin/true"]; // 2.1.354
    expect(isUsernsSelfTest(asRoot)).toBe(true);
    expect(isUsernsSelfTest([...asRoot.slice(0, -1), "/bin/sh"])).toBe(false);
    expect(isUsernsSelfTest(asRoot.filter((a) => a !== "--unshare-user"))).toBe(false);
    for (const other of [
      probe.slice(0, -1),
      [...probe, "x"],
      ["--bind", "/a", "/b", ...probe],
      [...probe.slice(0, -1), "/bin/bash"],
      probe.map((a) => (a === "--unshare-net" ? "--unshare-pid" : a)),
      ["--version"],
    ]) {
      expect(isUsernsSelfTest(other), other.join(" ")).toBe(false);
    }
  });
});

describe("capturedCallsRejection", () => {
  const clean = [{ command: [], vendor: [["--setenv", "A", "<DROPPED>"]], passed: null }];
  const raw = (...vendor: string[]) => [{ vendor, passed: null }];

  it("accepts a clean projection", () => {
    expect(capturedCallsRejection(clean, raw("--setenv", "A", "/tmp"), "sk-key")).toBeNull();
  });

  it("rejects the key, a URL with user information, a kept value and a secret that reappears", () => {
    const withMount = (p: string) => [{ command: [], vendor: [["--tmpfs", p]], passed: null }];
    expect(capturedCallsRejection(withMount("/x/sk-key"), raw(), "sk-key")).toBe("secret_scrub:literal_key_value");
    expect(capturedCallsRejection(withMount("http://srt.x:pw@127.0.0.1"), raw(), "")).toBe("secret_scrub:url_userinfo");
    expect(capturedCallsRejection([{ command: [], vendor: [], passed: [["--setenv", "A", "v"]] }], raw(), "")).toBe("secret_scrub:setenv_value");
    expect(capturedCallsRejection(withMount("/x/582b2349"), raw("--setenv", "HTTP_PROXY", "http://srt:582b2349@h"), "")).toBe("secret_scrub:setenv_secret");
    expect(capturedCallsRejection(withMount("/x/hunter2"), raw("--setenv", "X_PASSWORD", "hunter2"), "")).toBe("secret_scrub:setenv_secret");
  });
});

describe("the committed capture and its triggers", () => {
  const CALLS = "infra/sandbox-captured-calls.json";

  it("the committed file is what the formatter writes", () => {
    expect(formatCapturedCalls(JSON.parse(read(CALLS)))).toBe(read(CALLS));
  });

  it("every input of the capture is in both trigger lists", () => {
    const inputs = [CALLS, "infra/sandbox-canary-argv.json", "infra/bwrap-shim/bwrap", "scripts/lib/in-image-bwrap-recorder.sh", "scripts/sandbox-canary.mjs", "scripts/sandbox-canary-verify-in-image.sh"];
    const step = (yml: string, id: string) => yml.slice(yml.indexOf(`- id: ${id}\n`)).split("\n      - id: ", 2)[0];
    const ci = readFileSync(join(APP_ROOT, "../../.github/workflows/ci.yml"), "utf8");
    const pattern = (src: string) => new RegExp(/grep -[cq]*E '(apps\/web-platform\/\([^']+\))'/.exec(src)![1]);
    const lists = { "ci.yml": pattern(step(ci, "trigger-canary")), "sdk-bump-sandbox-gate.sh": pattern(read("scripts/sdk-bump-sandbox-gate.sh")) };
    for (const [name, re] of Object.entries(lists)) {
      for (const f of inputs) expect(re.test(`apps/web-platform/${f}`), `${name}: ${f}`).toBe(true);
      expect(re.test("apps/web-platform/README.md"), name).toBe(false);
    }
    const probe = pattern(step(ci, "trigger-propagation"));
    for (const f of ["scripts/lib/in-image-bwrap-recorder.sh", "scripts/plugin-root-sandbox-propagation-probe.mjs", "scripts/plugin-root-propagation-verify-in-image.sh"]) {
      expect(probe.test(`apps/web-platform/${f}`), f).toBe(true);
    }
  });

  it("the plugin-root step fails on harness_error", () => {
    expect(readFileSync(join(APP_ROOT, "../../.github/workflows/ci.yml"), "utf8")).toMatch(/\n +harness_error\) echo "::error::[^\n]*; exit 1 ;;\n/);
  });
});
