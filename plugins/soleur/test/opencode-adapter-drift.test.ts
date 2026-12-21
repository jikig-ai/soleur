import { describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join, resolve } from "path";
import {
  ADAPTER_DIR,
  ADAPTER_SOURCE_FILES,
  PLUGIN_ROOT_TOKEN,
  configFragmentValues,
  expectedOpenCodeAdapter,
  openCodeAdapterProblems,
  walkAgents,
  writeOpenCodeAdapter,
} from "../scripts/sync-opencode-adapter";

const pluginRoot = resolve(import.meta.dir, "..");
const script = join(pluginRoot, "scripts/sync-opencode-adapter.ts");

function combined(proc: ReturnType<typeof Bun.spawnSync>): string {
  return `${proc.stdout.toString()}${proc.stderr.toString()}`;
}

function runCheck(root: string) {
  return Bun.spawnSync(["bun", script, "--check", "--root", root], {
    cwd: resolve(pluginRoot, "../.."),
    stdout: "pipe",
    stderr: "pipe",
  });
}

function writeAgent(root: string, relpath: string, frontmatter: Record<string, string>, body = "Canonical body.\n"): void {
  const path = join(root, relpath);
  mkdirSync(join(path, ".."), { recursive: true });
  const lines = ["---", ...Object.entries(frontmatter).map(([k, v]) => `${k}: ${JSON.stringify(v)}`), "---", "", body];
  writeFileSync(path, lines.join("\n"));
}

function fixture(): string {
  const root = mkdtempSync(join(tmpdir(), "soleur-opencode-adapter-"));
  // A nested agent (two path segments below `agents/`) — the id must stay the full path.
  writeAgent(root, "agents/engineering/cto.md", {
    name: "cto",
    description: "Cross-cutting technical assessment during feature exploration.",
    model: "inherit",
  });
  writeAgent(root, "agents/product/cpo.md", {
    name: "cpo",
    description: "Owns the product backlog and the roadmap.",
    // A Claude-Code SKU alias. OpenCode model ids are `provider/model`; a bare alias is
    // not resolvable there, so the stub must NOT carry it through.
    model: "sonnet",
  });
  writeAgent(root, "agents/engineering/review/code-simplicity-reviewer.md", {
    name: "code-simplicity-reviewer",
    description: "Reviews simplicity.",
    model: "inherit",
  });
  writeAgent(root, "agents/engineering/research/git-history-analyzer.md", {
    name: "git-history-analyzer",
    description: "Analyzes git history.",
    model: "haiku",
  });
  writeHookRegistrations(root);
  writeAgentManifest(root);
  mkdirSync(join(root, "commands"), { recursive: true });
  writeFileSync(
    join(root, "commands", "go.md"),
    "---\ndescription: Route a request down the pipeline\n---\n\nRun the pipeline for $ARGUMENTS.\n",
  );
  // A hand-written source file inside the generator's namespace. The generator must assert it
  // exists without claiming it: it carries logic that has to be imported by tests.
  writeSourceFile(root);
  return root;
}

function writeSourceFile(root: string, body = 'const INSTALLED_ROOT = "__SOLEUR_PLUGIN_ROOT__";\n'): void {
  for (const path of ADAPTER_SOURCE_FILES) {
    const full = join(root, path);
    mkdirSync(join(full, ".."), { recursive: true });
    writeFileSync(full, body);
  }
}

function writeHookRegistrations(root: string): void {
  mkdirSync(join(root, "hooks"), { recursive: true });
  const registrations = [
    { matcher: "^(Bash|exec)$", command: "${CLAUDE_PLUGIN_ROOT}/hooks/browser-snapshot-credential-guard.sh" },
    { matcher: "^(Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit)$", command: "${CLAUDE_PLUGIN_ROOT}/hooks/operator-stage-approval.sh" },
    { matcher: "^Bash$", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/destructive-command-guard.sh\"" },
    { matcher: "^Bash$", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/review-seat-guard.sh\"" },
  ];
  writeFileSync(
    join(root, "hooks", "hooks.json"),
    `${JSON.stringify(
      {
        hooks: {
          PreToolUse: registrations.map((registration) => ({
            matcher: registration.matcher,
            hooks: [{ type: "command", command: registration.command }],
          })),
        },
      },
      null,
      2,
    )}\n`,
  );
}

function writeAgentManifest(root: string): void {
  mkdirSync(join(root, ".claude-plugin"), { recursive: true });
  const agents = [
    {
      id: "soleur:engineering:cto",
      path: "agents/engineering/cto.md",
      name: "cto",
      description: "Cross-cutting technical assessment.",
      model: "inherit",
    },
    {
      id: "soleur:product:cpo",
      path: "agents/product/cpo.md",
      name: "cpo",
      description: "Owns product strategy.",
      model: "inherit",
    },
    {
      id: "soleur:engineering:review:code-simplicity-reviewer",
      path: "agents/engineering/review/code-simplicity-reviewer.md",
      name: "code-simplicity-reviewer",
      description: "Reviews simplicity.",
      model: "inherit",
    },
    {
      id: "soleur:engineering:research:git-history-analyzer",
      path: "agents/engineering/research/git-history-analyzer.md",
      name: "git-history-analyzer",
      description: "Analyzes git history.",
      model: "haiku",
    },
  ];
  writeFileSync(
    join(root, ".claude-plugin", "agents.manifest.json"),
    `${JSON.stringify({ schemaVersion: 1, plugin: "soleur", count: agents.length, agents }, null, 2)}\n`,
  );
}

describe("opencode adapter drift", () => {
  test("a clean run writes nothing new and --check exits 0", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      const proc = runCheck(root);
      expect(proc.exitCode).toBe(0);
      expect(combined(proc)).toContain("opencode-adapter ok");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a hand-edited stub is drift, so a checker that does not read the tree fails this test", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      const path = join(root, ADAPTER_DIR, "agents/engineering/cto.md");
      writeFileSync(path, readFileSync(path, "utf8").replace("mode: subagent", "mode: primary"));
      const proc = runCheck(root);
      const output = combined(proc);
      expect(proc.exitCode).not.toBe(0);
      expect(output).toContain(`DRIFT: opencode/agents/engineering/cto.md`);
      expect(output).not.toContain("opencode-adapter ok");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a missing stub is named", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      rmSync(join(root, ADAPTER_DIR, "agents/product/cpo.md"));
      const proc = runCheck(root);
      const output = combined(proc);
      expect(proc.exitCode).not.toBe(0);
      expect(output).toContain(`MISSING: opencode/agents/product/cpo.md`);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a canonical agent added after the tree was written is a loss, named by its stub path", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      // Regenerating from the canonical tree is what catches an agent added upstream with
      // no stub. A missing-file test alone would pass against a stale tree, so this writes
      // the tree first and then adds the agent.
      writeAgent(root, "agents/finance/controller.md", { name: "controller", description: "Signs off spend." });
      expect(openCodeAdapterProblems(root)).toEqual([
        "DRIFT: opencode/opencode.json",
        "MISSING: opencode/agents/finance/controller.md",
      ]);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("the emitted agent path IS the agent id (OpenCode derives ids from the path)", () => {
    const files = expectedOpenCodeAdapter(fixture());
    expect(files.has("opencode/agents/engineering/cto.md")).toBe(true);
    expect(files.has("opencode/agents/product/cpo.md")).toBe(true);
    // No colon-form or hyphen-form alias: §3.0 measured `name:` is ignored, so an alias
    // would be dead weight a reader could mistake for a second supported id.
    for (const key of files.keys()) {
      if (!key.startsWith("opencode/agents/")) continue;
      expect(key).not.toMatch(/:/);
    }
  });

  test("every stub carries mode: subagent, and never a name: the harness ignores", () => {
    const files = expectedOpenCodeAdapter(fixture());
    const stub = files.get("opencode/agents/engineering/cto.md")!;
    expect(stub).toContain("mode: subagent");
    // Without `mode: subagent` the agent registers as primary and the Task tool cannot
    // reach it (measurement §3.0). `name:` is ignored by this harness, so emitting it
    // would assert an identity the harness does not use.
    expect(stub).not.toMatch(/^name:/m);
    expect(stub).toContain("description:");
  });

  test("no model line is emitted: a canonical alias is not an OpenCode id, and `inherit` drops the agent", () => {
    const files = expectedOpenCodeAdapter(fixture());
    const stub = files.get("opencode/agents/product/cpo.md")!;
    // `model: sonnet` is a Claude Code alias, not an OpenCode `provider/model` id. The first
    // draft substituted the literal `model: inherit` to avoid leaking the alias; measurement
    // §3.1 shows `inherit` is not an OpenCode model ref either — an agent carrying it is
    // dropped from `GET /api/agent` entirely, so all 67 stubs were invisible. Omitting the
    // key is what actually means "inherits the session model".
    expect(stub).not.toMatch(/^model:/m);
    expect(stub).not.toContain("sonnet");
    expect(stub).toContain("mode: subagent");
  });

  test("opencode.json declares the skills root and instructions, both rooted on the token", () => {
    const files = expectedOpenCodeAdapter(fixture());
    const config = JSON.parse(files.get("opencode/opencode.json")!);
    expect(config.skills).toEqual([`${PLUGIN_ROOT_TOKEN}/skills`]);
    expect(config.instructions).toEqual([`${PLUGIN_ROOT_TOKEN}/${ADAPTER_DIR}/INSTRUCTIONS.md`]);
  });

  test("a command stub preserves $ARGUMENTS and points at the canonical command", () => {
    const files = expectedOpenCodeAdapter(fixture());
    const stub = files.get("opencode/commands/go.md")!;
    expect(stub).toContain("$ARGUMENTS");
    expect(stub).toContain(`${PLUGIN_ROOT_TOKEN}/commands/go.md`);
  });

  test("no emitted file contains a machine-specific absolute path", () => {
    // The fragment and stubs are committed, so any absolute checkout path would be wrong
    // on every other machine and would make `--check` machine-dependent. The token is the
    // only form that survives a checkout elsewhere; the installer resolves it. Compare
    // against the temporary canonical and emitted roots, not the developer's real checkout.
    const canonical = fixture();
    const emitted = fixture();
    const files = expectedOpenCodeAdapter(canonical);
    for (const [key, content] of files) {
      expect(content, `${key} leaked the canonical root`).not.toContain(canonical);
      expect(content, `${key} leaked the emitted root`).not.toContain(emitted);
      expect(content, `${key} leaked the developer checkout`).not.toContain(pluginRoot);
    }
  });

  test("the generator is idempotent: a second run is byte-identical", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      const first = new Map(
        [...expectedOpenCodeAdapter(root)].map(([key]) => [key, readFileSync(join(root, key), "utf8") as string]),
      );
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      for (const [key, expected] of first) {
        expect(readFileSync(join(root, key), "utf8"), `${key} changed on a second run`).toBe(expected);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("INSTRUCTIONS.md states the bare-skill and path-id routing contract", () => {
    const files = expectedOpenCodeAdapter(fixture());
    const md = files.get(`${ADAPTER_DIR}/INSTRUCTIONS.md`)!;
    expect(md).toContain("Task");
    expect(md).toContain("$ARGUMENTS");
  });

  test("INSTRUCTIONS.md describes this harness's actual hook surface, not Claude Code's", () => {
    const md = expectedOpenCodeAdapter(fixture()).get(`${ADAPTER_DIR}/INSTRUCTIONS.md`)!;
    // The completion contract is the one a reader is most likely to act on, and the V1 form
    // of this section cited a hook (`experimental.session.compacting`) that does not exist in
    // 2.0.32 and a Stop hook this harness does not have. Both are checked for here.
    expect(md).toContain("no Stop hook");
    expect(md).not.toContain("experimental.session.compacting");
    expect(md).toContain("advisory");
  });

  test("a hand-written source file is not drift and is never deleted by a regenerate", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      const path = join(root, ADAPTER_DIR, "plugin.ts");
      const handEdited = "// hand-edited by a person\n";
      writeFileSync(path, handEdited);
      // The generator asserts the file EXISTS and stops there: it does not own its bytes, so
      // a regeneration must neither flag it nor overwrite it.
      expect(openCodeAdapterProblems(root)).toEqual([]);
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      expect(readFileSync(path, "utf8")).toBe(handEdited);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a tree that lost its hook module is not clean — presence is still asserted", () => {
    const root = fixture();
    try {
      expect(writeOpenCodeAdapter(root)).toEqual([]);
      for (const path of ADAPTER_SOURCE_FILES) rmSync(join(root, path));
      const expected = ADAPTER_SOURCE_FILES.map((path) => `MISSING-SOURCE: ${path}`).sort();
      expect(openCodeAdapterProblems(root)).toEqual(expected);
      const proc = runCheck(root);
      expect(proc.exitCode).not.toBe(0);
      expect(combined(proc)).toContain(`MISSING-SOURCE: ${ADAPTER_SOURCE_FILES[0]}`);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("no source file is emitted, so nothing hand-written passes as a generated stub", () => {
    const files = expectedOpenCodeAdapter(fixture());
    for (const path of ADAPTER_SOURCE_FILES) expect(files.has(path)).toBe(false);
  });
});

describe("opencode adapter drift — runtime authority document", () => {
  test("canonical input and emitted roots are independent and exact tuples are generated", () => {
    const canonical = fixture();
    const emitted = fixture();
    const fragment = configFragmentValues(canonical, emitted);

    expect(fragment.skills).toEqual([join(emitted, "skills")]);
    expect(fragment.instructions).toEqual([join(emitted, ADAPTER_DIR, "INSTRUCTIONS.md")]);
    expect(fragment.bashGuards).toEqual([
      { id: "browser-snapshot-credential-guard", script: "hooks/browser-snapshot-credential-guard.sh" },
      { id: "destructive-command-guard", script: "hooks/destructive-command-guard.sh" },
      { id: "review-seat-guard", script: "hooks/review-seat-guard.sh" },
    ]);
    expect(fragment.defaultPolicy).toBe("deny-unclassified");
    expect(fragment.agentClassifications).toEqual([
      { opencodeId: "build", canonicalId: null, class: "main" },
      { opencodeId: "compaction", canonicalId: null, class: "internal-non-review" },
      { opencodeId: "engineering/cto", canonicalId: "soleur:engineering:cto", class: "non-review" },
      {
        opencodeId: "engineering/research/git-history-analyzer",
        canonicalId: "soleur:engineering:research:git-history-analyzer",
        class: "review",
      },
      {
        opencodeId: "engineering/review/code-simplicity-reviewer",
        canonicalId: "soleur:engineering:review:code-simplicity-reviewer",
        class: "review",
      },
      { opencodeId: "explore", canonicalId: null, class: "non-review" },
      { opencodeId: "general", canonicalId: null, class: "non-review" },
      { opencodeId: "plan", canonicalId: null, class: "main" },
      { opencodeId: "product/cpo", canonicalId: "soleur:product:cpo", class: "non-review" },
      { opencodeId: "summary", canonicalId: null, class: "internal-non-review" },
      { opencodeId: "title", canonicalId: null, class: "internal-non-review" },
    ]);
  });

  test("expectedOpenCodeAdapter emits the same authority document deterministically", () => {
    const canonical = fixture();
    const emitted = fixture();
    const first = expectedOpenCodeAdapter(canonical, emitted).get(`${ADAPTER_DIR}/opencode.json`);
    const second = expectedOpenCodeAdapter(canonical, emitted).get(`${ADAPTER_DIR}/opencode.json`);
    if (first === undefined || second === undefined) throw new Error("runtime document missing");
    expect(second).toBe(first);
    const config: Record<string, unknown> = JSON.parse(first);
    expect(config.bashGuards).toHaveLength(3);
    expect(config.agentClassifications).toHaveLength(11);
    expect(config.defaultPolicy).toBe("deny-unclassified");
  });
});

describe("opencode adapter drift — the committed real tree", () => {
  test("the committed generated tree matches the canonical walk", () => {
    expect(openCodeAdapterProblems(pluginRoot)).toEqual([]);
  });

  test("both named review agents are present on disk with mode: subagent and no model line", () => {
    for (const name of ["typescript-reviewer", "session-forensics-analyst"]) {
      const path = join(pluginRoot, "opencode", "agents", "engineering", "review", `${name}.md`);
      expect(existsSync(path), `${name} stub missing`).toBe(true);
      const stub = readFileSync(path, "utf-8");
      expect(stub).toContain("mode: subagent");
      expect(stub).not.toMatch(/^model:/m);
    }
  });

  test("every canonical agent has a committed generated stub on disk", () => {
    const agents = walkAgents(pluginRoot);
    expect(agents.length).toBeGreaterThan(0);
    for (const agent of agents) {
      const rel = agent.path.replace(/^agents\//, "");
      expect(existsSync(join(pluginRoot, "opencode", "agents", rel)), `missing stub for ${rel}`).toBe(true);
    }
  });
});
