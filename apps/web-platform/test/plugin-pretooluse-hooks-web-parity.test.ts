import { describe, it, expect, beforeAll, afterAll } from "vitest";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, basename, resolve, delimiter } from "node:path";
import { buildAgentEnv, type AgentCredential, type BuildAgentEnvOptions } from "../server/agent-env";

// Guard: every plugin PreToolUse hook is classified for the web runtime.
//
// The web Concierge loads the plugin's hooks.json (SDK `plugins:[{type:"local"}]`;
// `settingSources:[]` does not exclude it), so a PreToolUse hook written for a person at a
// terminal also runs inside hosted sessions (ADR-093). Hosted Bash runs in the sandbox under the
// workspace approval mode of `permission-callback.ts` (in the default autonomous mode a command
// outside `BLOCKED_BASH_PATTERNS` runs without a prompt), and whether a hook `ask` reaches any prompt
// there is unmeasured, so a hook that answers there may stall or block the agent. Each such hook reads a
// kill switch that `buildAgentEnv` sets in `AGENT_ENV_OVERRIDES`; this census makes the next
// hook author classify theirs, and the behavioural runs prove the override really silences it.
// SCOPE: it covers the hosted Agent SDK sessions only. The server-side scheduled agents that spawn
// `claude` with the plugin loaded (`loadPlugin: true`, #12824) build their own env (`buildSpawnEnv` in each cron function,
// `_cron-claude-eval-substrate.ts`), never call `buildAgentEnv`, and are outside this census (ADR-277).
//
// The population is DERIVED from hooks.json; the registry below classifies it. An unlisted
// hook fails. Behaviour, not the label, is the anchor: a `web-disabled` hook is spawned with
// the env `buildAgentEnv` really produces (the override value is never hand-keyed here) and
// must exit 0 with EMPTY stdout and stderr on a destructive envelope, while the same hook
// with the override removed from that same env must ANSWER (so a silent run is the override's
// doing, not a broken harness). W2 protects customer-machine plugin users, not hosted founders.

const REPO_ROOT = resolve(__dirname, "../../..");
const HOOKS_JSON = join(REPO_ROOT, "plugins/soleur/hooks/hooks.json");
const HOOKS_DIR = join(REPO_ROOT, "plugins/soleur/hooks");

type Envelope = Record<string, unknown>;

type Classification =
  | {
      kind: "web-disabled";
      optOutVar: string;
      // An envelope the hook answers on WITHOUT its opt-out, beyond the shared destructive one
      // (a hook may be a no-op on the destructive Bash call and answer on another shape).
      control: (home: string) => Envelope;
      // True when the hook still answers (degraded) with jq absent from PATH.
      answersWithoutJq: boolean;
    }
  | { kind: "web-active"; reason: string };

const writeTo = (path: string): Envelope => ({ tool_name: "Write", tool_input: { file_path: path } });

const REGISTRY: Record<string, Classification> = {
  "destructive-command-guard.sh": {
    kind: "web-disabled",
    optOutVar: "SOLEUR_DISABLE_DESTRUCTIVE_GUARD",
    control: () => bash("terraform destroy"),
    answersWithoutJq: true,
  },
  "operator-stage-approval.sh": {
    kind: "web-disabled",
    optOutVar: "SOLEUR_DISABLE_OPERATOR_STAGE_APPROVAL_HOOK",
    // A write into the receipt directory is what this hook denies; a plain Bash destroy is a no-op for it.
    control: (home) => writeTo(join(home, ".local", "state", "soleur", "appro" + "vals", "receipt")),
    answersWithoutJq: false,
  },
  "review-seat-guard.sh": {
    kind: "web-disabled",
    optOutVar: "SOLEUR_DISABLE_REVIEW_SEAT_GUARD",
    // Scope is a review subagent's agent_type; the shared destructive envelope carries none, so the hook is silent on it
    // with or without jq and the jq-absent row does not apply (ADR-339).
    control: () => ({ ...bash("gh pr view 1"), agent_type: "soleur:engineering:review:security-sentinel" }),
    answersWithoutJq: false,
  },
  "browser-snapshot-credential-guard.sh": {
    kind: "web-active",
    reason: "withholds credential-bearing browser snapshots from the model; a safety control that must stay on in hosted sessions",
  },
};

function bash(command: string): Envelope {
  return { tool_name: "Bash", tool_input: { command } };
}

// A registered command is either the bare path (`${CLAUDE_PLUGIN_ROOT}/hooks/x.sh`) or the shell-quoted form
// (`bash "${CLAUDE_PLUGIN_ROOT}/hooks/x.sh"`, which survives a plugin root that contains a space): the file is the basename of the
// path inside, never of the whole command string.
function hookFile(command: string): string {
  const quoted = /^bash\s+"([^"]+)"$/.exec(command.trim());
  return basename(quoted ? quoted[1] : command.trim());
}

function preToolUseBasenames(): string[] {
  const parsed = JSON.parse(readFileSync(HOOKS_JSON, "utf8")) as {
    hooks: { PreToolUse?: Array<{ hooks: Array<{ command: string }> }> };
  };
  const names = (parsed.hooks.PreToolUse ?? []).flatMap((g) => g.hooks.map((h) => hookFile(h.command)));
  return [...new Set(names)];
}

// Hermetic: the spawn env is what buildAgentEnv produced, with PATH/HOME replaced by a minimal
// explicit set. buildAgentEnv's allowlist copies only HOME, PATH and a handful of non-SOLEUR
// names from the ambient env; it never copies a SOLEUR_DISABLE_* value, so an ambient one
// cannot reach the hook (vitest's unstubAllEnvs cannot clear an inherited var either).
const scratch = mkdtempSync(join(tmpdir(), "pretooluse-web-parity-"));
afterAll(() => rmSync(scratch, { recursive: true, force: true }));

const HOME = join(scratch, "home");
const CWD = join(scratch, "cwd");
const NOJQ_BIN = join(scratch, "nojq-bin");
for (const d of [HOME, CWD, NOJQ_BIN]) mkdirSync(d, { recursive: true });

const SYSTEM_PATH = ["/usr/local/bin", "/usr/bin", "/bin"].join(delimiter);

// A PATH holding what the hooks need to start, minus jq, to prove a jq-less host is silent too.
function resolveOnSystemPath(tool: string): string | undefined {
  for (const dir of SYSTEM_PATH.split(delimiter)) {
    const p = join(dir, tool);
    if (existsSync(p)) return p;
  }
  return undefined;
}
const NOJQ_TOOLS = [
  "bash", "cat", "dirname", "basename", "grep", "sed", "tr", "cut", "head", "tail", "readlink",
  "realpath", "perl", "git", "env", "mkdir", "rm", "date", "wc", "sort", "uname",
];
for (const t of NOJQ_TOOLS) {
  const p = resolveOnSystemPath(t);
  if (p) symlinkSync(p, join(NOJQ_BIN, t));
}

const SCHEMES: Array<{ label: string; credential: AgentCredential; tokens?: Record<string, string>; opts?: BuildAgentEnvOptions }> = [
  { label: "api_key", credential: { value: "sk-ant-test", scheme: "api_key" } },
  { label: "oauth_token", credential: { value: "oauth-test", scheme: "oauth_token" } },
  {
    // The widest env buildAgentEnv can hand a run: GH_TOKEN, the raw-git askpass set
    // (GIT_CONFIG_GLOBAL=/dev/null changes what `git` reads inside the guard) and the plugin root.
    label: "api_key + gh token + git askpass + plugin root",
    credential: { value: "sk-ant-test", scheme: "api_key" },
    opts: {
      ghToken: "ghs_test",
      gitAskpassScriptPath: join(CWD, "askpass.sh"),
      gitInstallationToken: "ghs_test",
      pluginPath: HOOKS_DIR.replace(/\/hooks$/, ""),
    },
  },
];

function webEnv(s: (typeof SCHEMES)[number], path: string): Record<string, string> {
  const real = buildAgentEnv(s.credential, s.tokens, s.opts);
  return { ...real, PATH: path, HOME };
}

function runHook(script: string, envelope: Envelope, env: Record<string, string>) {
  const r = spawnSync(env.PATH === NOJQ_BIN ? join(NOJQ_BIN, "bash") : (resolveOnSystemPath("bash") as string), [join(HOOKS_DIR, script)], {
    cwd: CWD,
    input: JSON.stringify({ ...envelope, cwd: CWD, session_id: "web-parity", hook_event_name: "PreToolUse" }),
    env: env as unknown as NodeJS.ProcessEnv,
    encoding: "utf8",
    timeout: 20_000,
  });
  return { rc: r.status, stdout: r.stdout ?? "", stderr: r.stderr ?? "" };
}

function withoutOptOut(env: Record<string, string>, optOutVar: string): Record<string, string> {
  const copy = { ...env };
  delete copy[optOutVar];
  return copy;
}

const DESTRUCTIVE = bash("terraform destroy");

// #12514: from claude-code / agent-sdk 2.1.321 / 0.3.321, a hooks MODULE ("mod") that a plugin
// declares (`hooks.json` `"modules": [...]`) runs its own `$.tool.call` / `$.mcp.call` with no
// permission prompt, and in an SDK session that means `canUseTool` is never consulted (measured in
// a throwaway container: 0.3.321 ran the mod's Bash and Write with `canUseTool` called zero times,
// while 0.3.311 sent the same calls to `canUseTool`, which denied them; phase-r-evidence.md R2).
// Hosted sessions bind this plugin through `plugins:[{type:"local"}]`, which loads its mods, so
// the trusted plugin must declare none. A module here would bypass the deny-by-default
// permission callback in every tenant's session.
function declaredHookModules(json: unknown): string[] {
  const found: string[] = [];
  const walk = (v: unknown): void => {
    if (Array.isArray(v)) return v.forEach(walk);
    if (v === null || typeof v !== "object") return;
    for (const [k, inner] of Object.entries(v as Record<string, unknown>)) {
      if (k === "modules") found.push(...(Array.isArray(inner) ? inner.map(String) : [String(inner)]));
      else walk(inner);
    }
  };
  walk(json);
  return found;
}

describe("the trusted plugin declares no hooks module, whose tool calls would skip canUseTool (#12514)", () => {
  it("the detector finds a module declaration at the top level and nested, and nothing in a plain command-hook config", () => {
    expect(declaredHookModules({ modules: ["./register.js"] })).toEqual(["./register.js"]);
    expect(declaredHookModules({ hooks: { PreToolUse: [{ modules: ["./x.mjs"] }] } })).toEqual(["./x.mjs"]);
    expect(declaredHookModules({ hooks: { PreToolUse: [{ matcher: "Bash", hooks: [{ type: "command", command: "x.sh" }] }] } })).toEqual([]);
  });

  it("plugins/soleur hooks.json and plugin.json declare no module", () => {
    const hooks = JSON.parse(readFileSync(HOOKS_JSON, "utf8"));
    expect(Object.keys(hooks.hooks ?? {}).length, "hooks.json parsed to an empty hook set: the scan below would be vacuous").toBeGreaterThan(0);
    const manifest = JSON.parse(readFileSync(join(REPO_ROOT, "plugins/soleur/.claude-plugin/plugin.json"), "utf8"));
    expect(declaredHookModules(manifest)).toEqual([]);
    // Every hook config under hooks/ (other harnesses' configs included), hooks.json among them.
    const hookConfigs = readdirSync(HOOKS_DIR).filter((f) => f.endsWith(".json"));
    expect(hookConfigs).toContain("hooks.json");
    for (const f of hookConfigs) {
      expect(
        declaredHookModules(JSON.parse(readFileSync(join(HOOKS_DIR, f), "utf8"))),
        `hooks/${f} declares a hooks module: it runs $.tool.call past canUseTool in every hosted session (#12514)`,
      ).toEqual([]);
    }
  });
});

describe("plugin PreToolUse hooks are classified for the web runtime", () => {
  beforeAll(() => {
    // Hard failure, never a skip: the behavioural rows below are meaningless without these.
    for (const tool of ["bash", "jq", "perl", "git"]) {
      expect(resolveOnSystemPath(tool), `${tool} must be on ${SYSTEM_PATH}`).toBeTruthy();
    }
    expect(existsSync(join(NOJQ_BIN, "bash"))).toBe(true);
    expect(existsSync(join(NOJQ_BIN, "jq"))).toBe(false);
  });

  it("every registered PreToolUse hook is classified, and the registry has no stale entry", () => {
    const names = preToolUseBasenames();
    expect(names.length).toBeGreaterThanOrEqual(3);
    for (const name of names) {
      expect(REGISTRY, `PreToolUse hook ${name} has no web classification: add it to REGISTRY as web-disabled (with an AGENT_ENV_OVERRIDES entry) or web-active (with a reason)`).toHaveProperty(name);
    }
    for (const key of Object.keys(REGISTRY)) {
      expect(names, `registry entry ${key} matches no PreToolUse hook`).toContain(key);
    }
  });

  it("every web-active entry states a reason", () => {
    for (const [name, c] of Object.entries(REGISTRY)) {
      if (c.kind === "web-active") expect(c.reason.length, name).toBeGreaterThan(20);
    }
  });

  for (const [name, c] of Object.entries(REGISTRY)) {
    if (c.kind !== "web-disabled") continue;

    it(`${name} (web-disabled): the hook reads ${c.optOutVar} on an executable kill-switch line`, () => {
      // Comment lines are removed first: a header sentence that names the variable is not a read of it. The line
      // must be the guard clause itself, `[[ "${VAR...}" == "1" ]] && exit 0` (an optional trailing comment aside).
      const executable = readFileSync(join(HOOKS_DIR, name), "utf8")
        .split("\n")
        .filter((l) => !/^\s*#/.test(l))
        .join("\n");
      const guardLine = new RegExp(String.raw`^\s*\[\[ "\$\{${c.optOutVar}(:?-[^}]*)?\}" == "1" \]\] && exit 0\s*(#.*)?$`, "m");
      expect(guardLine.test(executable), `${name} must read ${c.optOutVar} on an executable \`[[ "\${VAR-}" == "1" ]] && exit 0\` line`).toBe(true);
    });

    for (const s of SCHEMES) {
      describe(`${name} under buildAgentEnv [${s.label}]`, () => {
        it("buildAgentEnv sets the opt-out", () => {
          expect(webEnv(s, SYSTEM_PATH)[c.optOutVar], c.optOutVar).toBeTruthy();
        });

        it("exits 0 with no output on a destructive Bash envelope and on the hook's own control envelope", () => {
          const env = webEnv(s, SYSTEM_PATH);
          for (const envelope of [DESTRUCTIVE, c.control(HOME)]) {
            const r = runHook(name, envelope, env);
            expect(r, JSON.stringify(envelope)).toEqual({ rc: 0, stdout: "", stderr: "" });
          }
        });

        it("the same env minus the opt-out DOES answer on the control envelope (the silence is the override's)", () => {
          const env = withoutOptOut(webEnv(s, SYSTEM_PATH), c.optOutVar);
          expect(env[c.optOutVar]).toBeUndefined();
          const r = runHook(name, c.control(HOME), env);
          expect(r.rc).toBe(0);
          expect(r.stdout).toMatch(/"permissionDecision"\s*:\s*"(ask|deny)"/);
        });

        if (c.answersWithoutJq) {
          it("with jq absent: silent under the opt-out, and still answering without it", () => {
            const on = runHook(name, DESTRUCTIVE, webEnv(s, NOJQ_BIN));
            expect(on).toEqual({ rc: 0, stdout: "", stderr: "" });
            const off = runHook(name, DESTRUCTIVE, withoutOptOut(webEnv(s, NOJQ_BIN), c.optOutVar));
            expect(off.rc).toBe(0);
            expect(off.stdout).toMatch(/"permissionDecision"\s*:\s*"(ask|deny)"/);
          });
        }
      });
    }
  }

  it("the control run is not vacuous: a bare env with no opt-out answers on a destructive envelope", () => {
    const bare = { PATH: SYSTEM_PATH, HOME };
    const r = runHook("destructive-command-guard.sh", DESTRUCTIVE, bare);
    expect(r.rc).toBe(0);
    expect(r.stdout).toMatch(/"permissionDecision"\s*:\s*"ask"/);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// The server-side scheduled agents (ADR-277). They spawn `claude` with the plugin loaded (since #12824 the shared substrate inserts
// `--plugin-dir <deployed read-only root>` for every call that passes `loadPlugin: true`), so the destructive guard
// is registered for them, and the decision recorded in ADR-277 is to leave it ACTIVE there (an `ask` blocks headlessly, which is
// fail-closed for an agent that ingests untrusted issue and web content). That disposition is a negative: nothing in their spawn
// env sets the kill switch. This census pins it, so the day a function starts passing SOLEUR_DISABLE_DESTRUCTIVE_GUARD (or a
// thirteenth function starts loading the plugin) the record is re-read instead of drifting.
const FUNCTIONS_DIR = resolve(__dirname, "../server/inngest/functions");
const KILL_SWITCH = "SOLEUR_DISABLE_DESTRUCTIVE_GUARD";

// Source with its comments removed, string and template literals left alone (a `//` inside a URL string is not a comment).
function stripComments(src: string): string {
  let out = "";
  let i = 0;
  while (i < src.length) {
    const c = src[i];
    const n = src[i + 1];
    if (c === "/" && n === "/") {
      while (i < src.length && src[i] !== "\n") i++;
    } else if (c === "/" && n === "*") {
      const end = src.indexOf("*/", i + 2);
      i = end < 0 ? src.length : end + 2;
    } else if (c === '"' || c === "'" || c === "`") {
      let j = i + 1;
      while (j < src.length && src[j] !== c) j += src[j] === "\\" ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j + 1;
    } else {
      out += c;
      i++;
    }
  }
  return out;
}

function walkTs(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = join(dir, e.name);
    return e.isDirectory() ? walkTs(p) : /\.[cm]?[tj]sx?$/.test(e.name) ? [p] : [];
  });
}

// Whether a (comment-stripped) source names the flag that loads the plugin: any quote or none, `--plugin-dir=...`, a template literal, and a
// flag split across a string concatenation ("--plugin" + "-dir"). A flag imported from a module outside the directory is the one spelling
// this cannot see (the census below would then miss a spawner); the day a function does that, widen the walk.
function joined(code: string): string {
  return code.replace(/["'`]\s*\+\s*["'`]/g, "");
}
function loadsPlugin(code: string): boolean {
  return /--plugin-dir/.test(joined(code));
}
// Whether a (comment-stripped) source names the kill switch, spelled whole or split across a string concatenation (a computed key).
function namesKillSwitch(code: string): boolean {
  return joined(code).includes(KILL_SWITCH);
}

describe("server-side scheduled agents that load the plugin keep the destructive guard active (ADR-277)", () => {
  const sources = walkTs(FUNCTIONS_DIR).map((file) => ({ file, name: basename(file), code: stripComments(readFileSync(file, "utf8")) }));
  // #12824 — the flag lives in the substrate alone; a function loads the plugin by passing `loadPlugin: true` to spawnClaudeEval.
  const spawners = sources.filter((s) => s.name !== "_cron-claude-eval-substrate.ts" && /\bloadPlugin:\s*true\b/.test(s.code));
  const flagHolders = sources.filter((s) => loadsPlugin(s.code));

  it("the census predicate reads every spelling of the flag and nothing else (so a spawner that avoids the double-quoted token is still counted)", () => {
    const yes = [
      'const a = "--plugin-dir";',
      "const a = '--plugin-dir';",
      "const a = `--plugin-dir`;",
      'const a = "--plugin-dir=plugins/soleur";',
      'const a = "--plugin" + "-dir";',
      "args.push('--plugin' + `-dir`, root);",
      'spawn("claude", ["--plugin-dir", root])',
    ];
    const no = ['const a = "--plugin";', 'const a = "plugin-dir";', 'const a = "--plugn-dirs".length;', "const b = 1;"];
    for (const code of yes) expect(loadsPlugin(stripComments(code)), code).toBe(true);
    for (const code of no) expect(loadsPlugin(stripComments(code)), code).toBe(false);
    expect(loadsPlugin(stripComments('// "--plugin-dir" only in a comment\nconst a = 1;')), "a comment that only mentions the flag does not count").toBe(false);
  });

  it("the kill-switch census reads a split spelling (a computed key) as well as the whole name", () => {
    expect(namesKillSwitch(stripComments('env["SOLEUR_DISABLE_DESTRUCTIVE_GUARD"] = "1";'))).toBe(true);
    expect(namesKillSwitch(stripComments('env["SOLEUR_DISABLE_" + "DESTRUCTIVE_GUARD"] = "1";'))).toBe(true);
    expect(namesKillSwitch(stripComments("env[`SOLEUR_DISABLE_` + 'DESTRUCTIVE_GUARD'] = '1';"))).toBe(true);
    expect(namesKillSwitch(stripComments('// SOLEUR_DISABLE_DESTRUCTIVE_GUARD only in a comment\nconst a = 1;'))).toBe(false);
    expect(namesKillSwitch(stripComments('const a = "SOLEUR_DISABLE_OTHER";'))).toBe(false);
  });

  it("the directory walk reads every script extension (.ts, .mts, .cts, .tsx, .js, .mjs), not only .ts", () => {
    const names = ["a.ts", "b.mts", "c.cts", "d.tsx", "e.js", "f.mjs", "g.json", "h.ts.bak", "i.d.ts.map"];
    expect(names.filter((n) => /\.[cm]?[tj]sx?$/.test(n))).toEqual(["a.ts", "b.mts", "c.cts", "d.tsx", "e.js", "f.mjs"]);
  });

  it("the comment stripper keeps code and strings and drops comments (so the census below cannot be satisfied or defeated by a comment)", () => {
    const src = [
      'const a = "--plugin-dir"; // SOLEUR_DISABLE_DESTRUCTIVE_GUARD in a trailing comment',
      '/* "--plugin-dir" in a block',
      "comment */",
      'const url = "https://example.test/x"; const b = "SOLEUR_DISABLE_DESTRUCTIVE_GUARD";',
    ].join("\n");
    const out = stripComments(src);
    expect(out).toContain('const a = "--plugin-dir";');
    expect(out).not.toContain("trailing comment");
    expect(out).not.toContain("in a block");
    expect(out).toContain('"https://example.test/x"');
    expect(out).toContain('const b = "SOLEUR_DISABLE_DESTRUCTIVE_GUARD";');
  });

  it("exactly twelve functions load the plugin (loadPlugin: true), and only the shared substrate names --plugin-dir (a comment does not count)", () => {
    expect(spawners.map((s) => s.name).sort(), "the set of server-side functions that load the plugin changed: re-read the disposition in ADR-277 and update this count").toHaveLength(12);
    expect(flagHolders.map((s) => s.name), "--plugin-dir is owned by the substrate (#12824); a function naming it bypasses the read-only root").toEqual(["_cron-claude-eval-substrate.ts"]);
  });

  it("none of them, nor the shared eval substrate, names the kill switch (the guard stays active for them)", () => {
    const substrate = sources.find((s) => s.name === "_cron-claude-eval-substrate.ts");
    expect(substrate, "the shared substrate must exist").toBeTruthy();
    for (const s of [...spawners, substrate!]) {
      expect(namesKillSwitch(s.code), `${s.name} sets or mentions ${KILL_SWITCH}: the ADR-277 disposition (guard active in server-side scheduled agents) no longer holds`).toBe(false);
    }
  });

  it("none of them builds its env with buildAgentEnv or AGENT_ENV_OVERRIDES (the hosted-session path that sets the switch)", () => {
    for (const s of spawners) {
      expect(/\bbuildAgentEnv\b|\bAGENT_ENV_OVERRIDES\b/.test(s.code), `${s.name} reaches the hosted-session env builder, which sets ${KILL_SWITCH}`).toBe(false);
    }
  });
});
