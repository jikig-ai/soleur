import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";

const PLUGIN_ROOT = resolve(dirname(import.meta.filename), "..");
const REPO_ROOT = resolve(PLUGIN_ROOT, "..", "..");
const BRIDGE = join(PLUGIN_ROOT, "vibe", "vibe-hook-bridge.sh");
const HOOKS_TOML = join(PLUGIN_ROOT, "vibe", "ai.mistral.vibe", "hooks.toml");
const CANONICAL_HOOKS_JSON = join(PLUGIN_ROOT, "hooks", "hooks.json");
const DISPOSITIONS_TSV = join(REPO_ROOT, ".claude", "hooks", "vibe-dispositions.tsv");

const VALID_DISPOSITIONS = new Set([
  "bind",
  "downgraded",
  "already-covered-by-config",
  "absent-with-reason",
]);

function runBridge(mode: string, stdin: string, envOverrides: Record<string, string> = {}) {
  return spawnSync("bash", [BRIDGE, mode], {
    cwd: join(PLUGIN_ROOT, "vibe"),
    input: stdin,
    encoding: "utf-8",
    env: {
      ...process.env,
      PLUGIN_ROOT,
      ...envOverrides,
    },
  });
}

function parseDispositions(path: string): string[][] {
  return readFileSync(path, "utf-8")
    .split(/\r?\n/)
    .filter((line) => line.trim() !== "" && !line.startsWith("#"))
    .slice(1) // drop header
    .map((line) => line.split("\t"));
}

function extractCanonicalHookScripts(hooksJsonPath: string): string[] {
  const doc = JSON.parse(readFileSync(hooksJsonPath, "utf-8")) as {
    hooks: Record<string, Array<{ hooks: Array<{ command?: string }> }>>;
  };
  const found = new Set<string>();
  for (const entries of Object.values(doc.hooks)) {
    for (const entry of entries) {
      for (const hook of entry.hooks) {
        const match = hook.command?.match(/hooks\/([a-z0-9-]+\.sh)/);
        if (match) found.add(match[1]);
      }
    }
  }
  return [...found].sort();
}

describe("Guard 2 — Vibe hook disposition ledger & 3-way registration triangle", () => {
  test("vibe-dispositions.tsv has valid 7-column schema and covers every canonical hooks.json script", () => {
    const rows = parseDispositions(DISPOSITIONS_TSV);
    expect(rows.length).toBeGreaterThan(0);

    for (const row of rows) {
      expect(row.length).toBe(7);
      for (const field of row) {
        expect(field.trim().length).toBeGreaterThan(0);
      }
      expect(VALID_DISPOSITIONS.has(row[4])).toBe(true);
    }

    const tsvText = readFileSync(DISPOSITIONS_TSV, "utf-8");
    const canonicalScripts = extractCanonicalHookScripts(CANONICAL_HOOKS_JSON);
    expect(canonicalScripts.length).toBeGreaterThanOrEqual(4);
    for (const script of canonicalScripts) {
      expect(tsvText).toContain(script);
    }

    // Required explicit arbitrations
    expect(tsvText).toContain("operator-stage-approval.sh");
    expect(tsvText).toContain("stop-hook.sh");
    expect(tsvText).toContain("unkept-promise-hook.sh");
    expect(tsvText).toContain("session-rules-loader.sh");
  });

  test("hooks.toml binds session_start and strict=true pre_tool bash matcher", () => {
    const parsed = Bun.TOML.parse(readFileSync(HOOKS_TOML, "utf-8")) as {
      hooks: Array<{ name: string; type: string; command: string; match?: string; strict?: boolean }>;
    };
    expect(Array.isArray(parsed.hooks)).toBe(true);
    const sessionStart = parsed.hooks.find((h) => h.type === "session_start");
    const preTool = parsed.hooks.find((h) => h.type === "pre_tool");
    expect(sessionStart).toBeDefined();
    expect(preTool).toBeDefined();
    expect(preTool?.strict).toBe(true);
    expect(preTool?.match).toBe("bash|file_system\\.bash");
  });
});

describe("Guard 2 — vibe-hook-bridge.sh runtime behavior", () => {
  test("Mutation #4: pre-tool blocks agent-browser snapshot and terraform destroy when invoked from plugin_root", () => {
    const workdir = mkdtempSync(join(tmpdir(), "soleur-vibe-wd-"));
    try {
      const snap = runBridge(
        "pre-tool",
        JSON.stringify({
          session_id: "s-1",
          cwd: workdir,
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_call_id: "tc-1",
          tool_input: { command: "agent-browser snapshot" },
        }),
      );
      expect(snap.status).toBe(0);
      const snapOut = JSON.parse(snap.stdout) as { decision: string; reason: string };
      expect(snapOut.decision).toBe("deny");
      expect(snapOut.reason.length).toBeGreaterThan(0);

      const destroy = runBridge(
        "pre-tool",
        JSON.stringify({
          session_id: "s-1",
          cwd: workdir,
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_call_id: "tc-2",
          tool_input: { command: "terraform destroy -auto-approve" },
        }),
      );
      expect(destroy.status).toBe(0);
      const destroyOut = JSON.parse(destroy.stdout) as { decision: string; reason: string };
      expect(destroyOut.decision).toBe("deny");
      expect(destroyOut.reason.length).toBeGreaterThan(0);
    } finally {
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("Mutation #5: pre-tool fails closed on malformed JSON, missing cwd, and unexpected tool_name", () => {
    const malformed = runBridge("pre-tool", "{not-json");
    const malformedOut = JSON.parse(malformed.stdout) as { decision: string };
    expect(malformedOut.decision).toBe("deny");

    const noCwd = runBridge(
      "pre-tool",
      JSON.stringify({
        session_id: "s-1",
        hook_event_name: "pre_tool",
        tool_name: "file_system.bash",
        tool_input: { command: "ls" },
      }),
    );
    const noCwdOut = JSON.parse(noCwd.stdout) as { decision: string };
    expect(noCwdOut.decision).toBe("deny");

    const badTool = runBridge(
      "pre-tool",
      JSON.stringify({
        session_id: "s-1",
        cwd: REPO_ROOT,
        hook_event_name: "pre_tool",
        tool_name: "write_file",
        tool_input: { file_path: "foo.txt" },
      }),
    );
    const badToolOut = JSON.parse(badTool.stdout) as { decision: string };
    expect(badToolOut.decision).toBe("deny");
  });

  test("Mutation #6 (must-PASS): pre-tool allows benign bash command with empty stdout", () => {
    const workdir = mkdtempSync(join(tmpdir(), "soleur-vibe-wd-"));
    try {
      const ok = runBridge(
        "pre-tool",
        JSON.stringify({
          session_id: "s-1",
          cwd: workdir,
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_call_id: "tc-3",
          tool_input: { command: "ls -la" },
        }),
      );
      expect(ok.status).toBe(0);
      expect(ok.stdout.trim()).toBe("");
    } finally {
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("session-start fails soft and emits Vibe snake_case hook_specific_output.additional_context", () => {
    const res = runBridge(
      "session-start",
      JSON.stringify({
        session_id: "s-2",
        cwd: REPO_ROOT,
        hook_event_name: "session_start",
        source: "startup",
      }),
    );
    expect(res.status).toBe(0);
    const out = JSON.parse(res.stdout) as {
      hook_specific_output?: { additional_context?: string };
    };
    expect(typeof out.hook_specific_output?.additional_context).toBe("string");
    expect(out.hook_specific_output!.additional_context!.length).toBeGreaterThan(100);
  });

  test("session-start fails soft when cwd has no AGENTS.rules.md", () => {
    const emptyDir = mkdtempSync(join(tmpdir(), "soleur-vibe-empty-"));
    try {
      writeFileSync(join(emptyDir, "README.md"), "# empty\n");
      const res = runBridge(
        "session-start",
        JSON.stringify({
          session_id: "s-3",
          cwd: emptyDir,
          hook_event_name: "session_start",
          source: "startup",
        }),
      );
      expect(res.status).toBe(0);
    } finally {
      rmSync(emptyDir, { recursive: true, force: true });
    }
  });
});
