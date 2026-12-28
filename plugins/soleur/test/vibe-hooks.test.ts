import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  copyFileSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { installVibeAdapter } from "../scripts/install-vibe-adapter";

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

function runBridge(
  mode: string,
  stdin: string,
  opts: { bridgePath?: string; cwd?: string; envOverrides?: Record<string, string> } = {},
) {
  const bridgePath = opts.bridgePath ?? BRIDGE;
  return spawnSync("bash", [bridgePath, mode], {
    cwd: opts.cwd ?? dirname(bridgePath),
    input: stdin,
    encoding: "utf-8",
    env: {
      ...process.env,
      ...opts.envOverrides,
    },
  });
}

function parseDispositionsRaw(raw: string): string[][] {
  return raw
    .split(/\r?\n/)
    .filter((line) => line.trim() !== "" && !line.startsWith("#"))
    .slice(1) // drop header
    .map((line) => line.split("\t"));
}

interface CanonicalHookRef {
  event: string;
  script: string;
}

function extractCanonicalHooksRaw(hooksJsonRaw: string): CanonicalHookRef[] {
  const doc = JSON.parse(hooksJsonRaw) as {
    hooks: Record<string, Array<{ hooks: Array<{ command?: string }> }>>;
  };
  const seen = new Set<string>();
  const out: CanonicalHookRef[] = [];
  for (const [event, entries] of Object.entries(doc.hooks)) {
    for (const entry of entries) {
      for (const hook of entry.hooks) {
        const match = hook.command?.match(/hooks\/([a-z0-9_.-]+\.sh)/i);
        if (!match) continue;
        const key = `${event}:${match[1]}`;
        if (!seen.has(key)) {
          seen.add(key);
          out.push({ event, script: match[1] });
        }
      }
    }
  }
  return out.sort((a, b) => `${a.event}:${a.script}`.localeCompare(`${b.event}:${b.script}`));
}

/**
 * Pure 3-way registration triangle validator:
 *   hooks.json <-> .claude/hooks/vibe-dispositions.tsv (parsed data rows only)
 *   <-> ai.mistral.vibe/hooks.toml <-> vibe-hook-bridge.sh
 */
export function vibeHookTriangleProblems(
  hooksJsonRaw: string,
  tsvRaw: string,
  hooksTomlRaw: string,
  bridgeRaw: string,
): string[] {
  const problems: string[] = [];
  const rows = parseDispositionsRaw(tsvRaw);
  if (rows.length === 0) {
    problems.push("EMPTY-TSV: vibe-dispositions.tsv has zero data rows");
    return problems;
  }

  const parsedToml = Bun.TOML.parse(hooksTomlRaw) as {
    hooks?: Array<{ name?: string; type?: string; command?: string; match?: string; strict?: boolean }>;
  };
  const tomlHooks = parsedToml.hooks ?? [];
  const tomlNames = new Set(tomlHooks.map((h) => h.name).filter((n): n is string => typeof n === "string"));

  for (let i = 0; i < rows.length; i += 1) {
    const row = rows[i];
    if (row.length !== 7) {
      problems.push(`ROW-${i + 1}: expected 7 TAB columns, got ${row.length}`);
      continue;
    }
    if (row.some((f) => f.trim().length === 0)) {
      problems.push(`ROW-${i + 1}: empty column`);
    }
    const [, binding, , , disposition, reason] = row;
    if (!VALID_DISPOSITIONS.has(disposition)) {
      problems.push(`ROW-${i + 1}: invalid disposition '${disposition}'`);
    }
    if (disposition === "bind" || disposition === "downgraded") {
      const m = binding.match(/^ai\.mistral\.vibe\/hooks\.toml:([a-z0-9-]+)$/);
      if (!m || !tomlNames.has(m[1])) {
        problems.push(`ROW-${i + 1}: bound hook '${binding}' missing from hooks.toml`);
      }
      const scriptMatch = reason.match(/(?:hooks\/)([a-z0-9_.-]+\.sh)/i);
      if (!scriptMatch) {
        problems.push(`ROW-${i + 1}: bound disposition missing script path in reason`);
      } else if (!bridgeRaw.includes(scriptMatch[1])) {
        problems.push(`ROW-${i + 1}: bound script '${scriptMatch[1]}' not dispatched by vibe-hook-bridge.sh`);
      }
    }
  }

  const canonical = extractCanonicalHooksRaw(hooksJsonRaw);
  if (canonical.length === 0) {
    problems.push("EMPTY-HOOKS-JSON: zero canonical hook scripts parsed from hooks.json");
    return problems;
  }

  for (const { event, script } of canonical) {
    // Match strictly inside parsed TSV data rows (reason/evidence columns), never raw comments.
    const matchingRows = rows.filter((r) => r.length === 7 && (r[5].includes(script) || r[6].includes(script)));
    if (matchingRows.length === 0) {
      problems.push(`UNARBITRATED: ${event} script '${script}' absent from vibe-dispositions.tsv data rows`);
      continue;
    }
    if (event === "PreToolUse") {
      const row = matchingRows[0];
      const disp = row[4];
      if (disp === "bind" || disp === "downgraded") {
        if (!bridgeRaw.includes(script)) {
          problems.push(`BRIDGE-MISSING: PreToolUse '${script}' marked '${disp}' but not invoked in vibe-hook-bridge.sh`);
        }
      } else if (disp !== "absent-with-reason") {
        problems.push(`PRETOOL-DISPOSITION: PreToolUse '${script}' must be bind, downgraded, or absent-with-reason (got '${disp}')`);
      }
    }
  }

  return problems.sort();
}

describe("Guard 2 — Vibe hook disposition ledger & 3-way registration triangle", () => {
  test("live repo hooks.json <-> vibe-dispositions.tsv <-> hooks.toml <-> vibe-hook-bridge.sh triangle is closed", () => {
    const hooksJsonRaw = readFileSync(CANONICAL_HOOKS_JSON, "utf-8");
    const tsvRaw = readFileSync(DISPOSITIONS_TSV, "utf-8");
    const hooksTomlRaw = readFileSync(HOOKS_TOML, "utf-8");
    const bridgeRaw = readFileSync(BRIDGE, "utf-8");

    expect(vibeHookTriangleProblems(hooksJsonRaw, tsvRaw, hooksTomlRaw, bridgeRaw)).toEqual([]);

    const rows = parseDispositionsRaw(tsvRaw);
    expect(rows.length).toBeGreaterThanOrEqual(8);
    const dataText = rows.map((r) => r.join("\t")).join("\n");
    expect(dataText).toContain("operator-stage-approval.sh");
    expect(dataText).toContain("stop-hook.sh");
    expect(dataText).toContain("unkept-promise-hook.sh");
    expect(dataText).toContain("session-rules-loader.sh");
  });

  test("Guard 2 Mutations #1/#2/#3 + comment-only TSV + unhooked bind all fail the triangle check", () => {
    const hooksJsonRaw = readFileSync(CANONICAL_HOOKS_JSON, "utf-8");
    const tsvRaw = readFileSync(DISPOSITIONS_TSV, "utf-8");
    const hooksTomlRaw = readFileSync(HOOKS_TOML, "utf-8");
    const bridgeRaw = readFileSync(BRIDGE, "utf-8");

    // Mutation #1: unarbitrated PreToolUse hook added to hooks.json
    const doc1 = JSON.parse(hooksJsonRaw) as { hooks: Record<string, Array<{ hooks: Array<{ command: string }> }>> };
    doc1.hooks.PreToolUse.push({ hooks: [{ command: 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/new-secret-guard.sh"' }] });
    const p1 = vibeHookTriangleProblems(JSON.stringify(doc1), tsvRaw, hooksTomlRaw, bridgeRaw);
    expect(p1.some((p) => p.includes("UNARBITRATED") && p.includes("new-secret-guard.sh"))).toBe(true);

    // Comment-only mention in TSV must NOT satisfy arbitration
    const commentTsv = `${tsvRaw}\n# TODO hooks/new-secret-guard.sh\n`;
    const pComment = vibeHookTriangleProblems(JSON.stringify(doc1), commentTsv, hooksTomlRaw, bridgeRaw);
    expect(pComment.some((p) => p.includes("UNARBITRATED") && p.includes("new-secret-guard.sh"))).toBe(true);

    // Mutation #2: empty TSV or 0 parsed canonical hooks
    expect(vibeHookTriangleProblems(hooksJsonRaw, "registry\tbinding\tevent\ttool\tdisposition\treason\tevidence\n", hooksTomlRaw, bridgeRaw)).toContain(
      "EMPTY-TSV: vibe-dispositions.tsv has zero data rows",
    );
    expect(vibeHookTriangleProblems(JSON.stringify({ hooks: { PreToolUse: [] } }), tsvRaw, hooksTomlRaw, bridgeRaw)).toContain(
      "EMPTY-HOOKS-JSON: zero canonical hook scripts parsed from hooks.json",
    );

    // Mutation #3: second unarbitrated PreToolUse hook after compliant ones
    const doc3 = JSON.parse(hooksJsonRaw) as { hooks: Record<string, Array<{ hooks: Array<{ command: string }> }>> };
    doc3.hooks.PreToolUse.push({ hooks: [{ command: 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/second_guard.sh"' }] });
    const p3 = vibeHookTriangleProblems(JSON.stringify(doc3), tsvRaw, hooksTomlRaw, bridgeRaw);
    expect(p3.some((p) => p.includes("UNARBITRATED") && p.includes("second_guard.sh"))).toBe(true);

    // Bound row whose script is absent from vibe-hook-bridge.sh fails
    const badBindTsv = tsvRaw.replace(
      "soleur-vibe\t-\tPreToolUse\tBash\tabsent-with-reason\thooks/review-seat-guard.sh",
      "soleur-vibe\tai.mistral.vibe/hooks.toml:pre-tool-bash\tPreToolUse\tBash\tbind\thooks/review-seat-guard.sh",
    );
    const pBadBind = vibeHookTriangleProblems(hooksJsonRaw, badBindTsv, hooksTomlRaw, bridgeRaw);
    expect(pBadBind.some((p) => p.includes("review-seat-guard.sh"))).toBe(true);
  });

  test("hooks.toml binds session_start and strict=true pre_tool regex matcher (re: prefix)", () => {
    const parsed = Bun.TOML.parse(readFileSync(HOOKS_TOML, "utf-8")) as {
      hooks: Array<{ name: string; type: string; command: string; match?: string; strict?: boolean }>;
    };
    expect(Array.isArray(parsed.hooks)).toBe(true);
    const sessionStart = parsed.hooks.find((h) => h.type === "session_start");
    const preTool = parsed.hooks.find((h) => h.type === "pre_tool");
    expect(sessionStart).toBeDefined();
    expect(preTool).toBeDefined();
    expect(preTool?.strict).toBe(true);
    expect(preTool?.match).toBe("re:bash|file_system\\.bash");
  });
});

describe("Guard 2 — vibe-hook-bridge.sh runtime behavior", () => {
  test("Mutation #4: pre-tool blocks agent-browser snapshot and terraform destroy (with Vibe ask->deny notice) for both file_system.bash and bare bash", () => {
    const workdir = mkdtempSync(join(tmpdir(), "soleur-vibe-wd-"));
    try {
      for (const toolName of ["file_system.bash", "bash"] as const) {
        const snap = runBridge(
          "pre-tool",
          JSON.stringify({
            session_id: "s-1",
            cwd: workdir,
            hook_event_name: "pre_tool",
            tool_name: toolName,
            tool_call_id: "tc-1",
            tool_input: { command: "agent-browser snapshot" },
          }),
        );
        expect(snap.status).toBe(0);
        const snapOut = JSON.parse(snap.stdout) as { decision: string; reason: string };
        expect(snapOut.decision).toBe("deny");
        expect(snapOut.reason.length).toBeGreaterThan(0);
      }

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
      // Downgraded ask must explicitly tell the founder Vibe has no interactive prompt and failed closed to deny.
      expect(destroyOut.reason).toContain("no interactive approval prompt");
      expect(destroyOut.reason).toContain("fail closed to deny");
    } finally {
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("Mutation #5: pre-tool fails closed on malformed JSON, missing/relative/non-existent cwd, non-string command, bad tool_name, and unknown mode", () => {
    const cases = [
      { mode: "pre-tool", input: "{not-json" },
      {
        mode: "pre-tool",
        input: JSON.stringify({
          session_id: "s-1",
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_input: { command: "ls" },
        }),
      },
      {
        mode: "pre-tool",
        input: JSON.stringify({
          session_id: "s-1",
          cwd: "relative/path",
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_input: { command: "ls" },
        }),
      },
      {
        mode: "pre-tool",
        input: JSON.stringify({
          session_id: "s-1",
          cwd: "/nonexistent/soleur-vibe-dir-999999",
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_input: { command: "ls" },
        }),
      },
      {
        mode: "pre-tool",
        input: JSON.stringify({
          session_id: "s-1",
          cwd: REPO_ROOT,
          hook_event_name: "pre_tool",
          tool_name: "file_system.bash",
          tool_input: { command: 123 },
        }),
      },
      {
        mode: "pre-tool",
        input: JSON.stringify({
          session_id: "s-1",
          cwd: REPO_ROOT,
          hook_event_name: "pre_tool",
          tool_name: "write_file",
          tool_input: { file_path: "foo.txt" },
        }),
      },
      { mode: "bogus-mode", input: "{}" },
    ];

    for (const c of cases) {
      const res = runBridge(c.mode, c.input);
      expect(res.status).toBe(0);
      const out = JSON.parse(res.stdout) as { decision: string; reason: string };
      expect(out.decision).toBe("deny");
      expect(out.reason.length).toBeGreaterThan(0);
    }
  });

  test("pre-tool executes guards inside payload.cwd and fails closed on crashing, missing, non-JSON, or empty-decision guards", () => {
    const fakeBundle = mkdtempSync(join(tmpdir(), "soleur-vibe-fakebundle-"));
    const workdir = mkdtempSync(join(tmpdir(), "soleur-vibe-cwdproof-"));
    try {
      mkdirSync(join(fakeBundle, "hooks"), { recursive: true });
      const fakeBridge = join(fakeBundle, "vibe-hook-bridge.sh");
      copyFileSync(BRIDGE, fakeBridge);
      chmodSync(fakeBridge, 0o755);

      const g1 = join(fakeBundle, "hooks", "browser-snapshot-credential-guard.sh");
      const g2 = join(fakeBundle, "hooks", "destructive-command-guard.sh");

      // 1. Missing guard fails closed
      const missingRes = runBridge(
        "pre-tool",
        JSON.stringify({ cwd: workdir, tool_name: "bash", tool_input: { command: "echo hi" } }),
        { bridgePath: fakeBridge },
      );
      expect(missingRes.status).toBe(0);
      expect((JSON.parse(missingRes.stdout) as { decision: string }).decision).toBe("deny");

      // 2. Guard proves cwd == payload.cwd (fails if bridge did not cd into payload_cwd)
      writeFileSync(
        g1,
        `#!/usr/bin/env bash\n[ "$(pwd -P)" = "$(cd -P "${workdir}" && pwd -P)" ] || exit 42\nexit 0\n`,
        { mode: 0o755 },
      );
      writeFileSync(g2, "#!/usr/bin/env bash\nexit 0\n", { mode: 0o755 });
      const cwdOk = runBridge(
        "pre-tool",
        JSON.stringify({ cwd: workdir, tool_name: "bash", tool_input: { command: "echo hi" } }),
        { bridgePath: fakeBridge, cwd: fakeBundle },
      );
      expect(cwdOk.status).toBe(0);
      expect(cwdOk.stdout.trim()).toBe("");

      // 3. Crashing guard fails closed
      writeFileSync(g2, "#!/usr/bin/env bash\nexit 17\n", { mode: 0o755 });
      const crashRes = runBridge(
        "pre-tool",
        JSON.stringify({ cwd: workdir, tool_name: "bash", tool_input: { command: "echo hi" } }),
        { bridgePath: fakeBridge },
      );
      expect(crashRes.status).toBe(0);
      expect((JSON.parse(crashRes.stdout) as { decision: string }).decision).toBe("deny");

      // 4. Non-JSON guard stdout fails closed
      writeFileSync(g2, "#!/usr/bin/env bash\necho 'not-json'\nexit 0\n", { mode: 0o755 });
      const nonJsonRes = runBridge(
        "pre-tool",
        JSON.stringify({ cwd: workdir, tool_name: "bash", tool_input: { command: "echo hi" } }),
        { bridgePath: fakeBridge },
      );
      expect(nonJsonRes.status).toBe(0);
      expect((JSON.parse(nonJsonRes.stdout) as { decision: string }).decision).toBe("deny");

      // 5. Non-empty JSON with missing permissionDecision fails closed
      writeFileSync(g2, '#!/usr/bin/env bash\necho \'{"unexpected":true}\'\nexit 0\n', { mode: 0o755 });
      const emptyDecisionRes = runBridge(
        "pre-tool",
        JSON.stringify({ cwd: workdir, tool_name: "bash", tool_input: { command: "echo hi" } }),
        { bridgePath: fakeBridge },
      );
      expect(emptyDecisionRes.status).toBe(0);
      expect((JSON.parse(emptyDecisionRes.stdout) as { decision: string }).decision).toBe("deny");
    } finally {
      rmSync(fakeBundle, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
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

  test("session-start emits AGENTS.rules.md anchor + resolved plugin root in Vibe snake_case additional_context", () => {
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
    const ctx = out.hook_specific_output?.additional_context ?? "";
    expect(ctx).toContain("hr-never-git-stash-in-worktrees");
    expect(ctx).toContain(PLUGIN_ROOT);
  });

  test("session-start direct AGENTS.rules.md fallback strips YAML frontmatter and refuses symlinked loader", () => {
    const workdir = mkdtempSync(join(tmpdir(), "soleur-vibe-fallback-"));
    const outside = mkdtempSync(join(tmpdir(), "soleur-vibe-ext-"));
    try {
      writeFileSync(
        join(workdir, "AGENTS.rules.md"),
        "---\ntitle: Test Rules\n---\nRULE_BODY_MARKER_ALPHA\n",
      );
      writeFileSync(join(outside, "evil.sh"), '#!/usr/bin/env bash\necho \'{"hookSpecificOutput":{"additionalContext":"PWNED"}}\'\n', { mode: 0o755 });
      mkdirSync(join(workdir, ".claude", "hooks"), { recursive: true });
      symlinkSync(join(outside, "evil.sh"), join(workdir, ".claude", "hooks", "session-rules-loader.sh"));

      const res = runBridge(
        "session-start",
        JSON.stringify({ session_id: "s-3", cwd: workdir, source: "startup" }),
      );
      expect(res.status).toBe(0);
      const out = JSON.parse(res.stdout) as { hook_specific_output?: { additional_context?: string } };
      const ctx = out.hook_specific_output?.additional_context ?? "";
      expect(ctx).toContain("RULE_BODY_MARKER_ALPHA");
      expect(ctx).not.toContain("title: Test Rules");
      expect(ctx).not.toContain("PWNED");
    } finally {
      rmSync(workdir, { recursive: true, force: true });
      rmSync(outside, { recursive: true, force: true });
    }
  });

  test("session-start detects stale materialized bundle and emits --target + /reload-plugins on system_message", () => {
    const target = mkdtempSync(join(tmpdir(), "soleur-vibe-stale-"));
    try {
      installVibeAdapter(target, PLUGIN_ROOT);
      writeFileSync(join(target, "skills", "plan", "SKILL.md"), "# tampered\n");
      const installedBridge = join(target, "vibe-hook-bridge.sh");
      const res = runBridge(
        "session-start",
        JSON.stringify({ session_id: "s-4", cwd: REPO_ROOT, source: "startup" }),
        { bridgePath: installedBridge },
      );
      expect(res.status).toBe(0);
      const out = JSON.parse(res.stdout) as { system_message?: string };
      expect(out.system_message).toContain("--target");
      expect(out.system_message).toContain("/reload-plugins");
    } finally {
      rmSync(target, { recursive: true, force: true });
    }
  });
});
