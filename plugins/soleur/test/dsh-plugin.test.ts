import { describe, expect, test } from "bun:test";
import { execFileSync, spawnSync } from "node:child_process";
import {
  chmodSync,
  cpSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import {
  DSH_BUILT_IN_CLASSIFICATIONS,
  DSH_PRIVACY_WARNING,
  PLUGIN_ROOT,
  buildCommandOverlays,
  buildDynamicAgentPresets,
  classifyDshAgent,
  evaluateToolCall,
  loadCanonicalAuthority,
  loadSessionRulesContext,
  resolvePluginRoot,
  resolveValidatedGitCommonDir,
} from "../dsh/plugin.ts";
import { apply as applyCordisHost, type CordisHostContext } from "../dsh/cordis-host.ts";
import { verifyDshAdapter } from "../scripts/dsh-check.ts";

const REPO_ROOT = resolve(import.meta.dir, "../../..");

const REVIEW_PREFIX =
  "unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS BASH_ENV ENV; export HOME=/dev/null/soleur-seat XDG_CONFIG_HOME=/dev/null/soleur-seat XDG_CACHE_HOME=/dev/null/soleur-seat XDG_RUNTIME_DIR=/dev/null/soleur-seat DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null/soleur-seat GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=;";

function makeTempPluginCopy(): string {
  const tmp = mkdtempSync(join(tmpdir(), "dsh-plugin-test-"));
  const pRoot = join(tmp, "plugins/soleur");
  mkdirSync(join(pRoot, ".claude-plugin"), { recursive: true });
  mkdirSync(join(pRoot, "hooks"), { recursive: true });
  mkdirSync(join(pRoot, "dsh"), { recursive: true });
  mkdirSync(join(pRoot, "commands"), { recursive: true });
  mkdirSync(join(pRoot, "skills/plan"), { recursive: true });
  mkdirSync(join(tmp, ".claude/hooks"), { recursive: true });
  mkdirSync(join(tmp, "packages/dsh-plugin"), { recursive: true });

  cpSync(join(PLUGIN_ROOT, ".claude-plugin/plugin.json"), join(pRoot, ".claude-plugin/plugin.json"));
  cpSync(join(PLUGIN_ROOT, ".claude-plugin/agents.manifest.json"), join(pRoot, ".claude-plugin/agents.manifest.json"));
  cpSync(join(PLUGIN_ROOT, "hooks"), join(pRoot, "hooks"), { recursive: true });
  cpSync(join(PLUGIN_ROOT, "dsh/INSTRUCTIONS.md"), join(pRoot, "dsh/INSTRUCTIONS.md"));
  cpSync(join(PLUGIN_ROOT, "dsh/cordis.patch.yml"), join(pRoot, "dsh/cordis.patch.yml"));
  cpSync(join(PLUGIN_ROOT, "commands"), join(pRoot, "commands"), { recursive: true });
  cpSync(join(PLUGIN_ROOT, "skills/plan/SKILL.md"), join(pRoot, "skills/plan/SKILL.md"));
  cpSync(join(REPO_ROOT, ".claude/hooks/dsh-dispositions.tsv"), join(tmp, ".claude/hooks/dsh-dispositions.tsv"));
  cpSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), join(tmp, "packages/dsh-plugin/package.json"));
  return tmp;
}

function makeTempGitWorktree(): { tmp: string; repoDir: string; wtDir: string; nestedDir: string } {
  const tmp = mkdtempSync(join(tmpdir(), "dsh-wt-test-"));
  const repoDir = join(tmp, "repo");
  const wtDir = join(tmp, "wt-linked");
  mkdirSync(repoDir, { recursive: true });
  const env = { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: tmp };
  execFileSync("git", ["init", "-b", "main"], { cwd: repoDir, env, stdio: "pipe" });
  execFileSync("git", ["config", "user.email", "test@example.com"], { cwd: repoDir, env, stdio: "pipe" });
  execFileSync("git", ["config", "user.name", "Test"], { cwd: repoDir, env, stdio: "pipe" });
  writeFileSync(join(repoDir, "README.md"), "# fixture\n");
  execFileSync("git", ["add", "README.md"], { cwd: repoDir, env, stdio: "pipe" });
  execFileSync("git", ["commit", "-m", "init"], { cwd: repoDir, env, stdio: "pipe" });
  execFileSync("git", ["worktree", "add", "-b", "feat-wt", wtDir], { cwd: repoDir, env, stdio: "pipe" });
  const nestedDir = join(wtDir, "sub", "deep");
  mkdirSync(nestedDir, { recursive: true });
  return { tmp, repoDir, wtDir, nestedDir };
}

describe("Guard 1 — DSH fail-closed Bash & review-seat guard wrapper", () => {
  test("resolvePluginRoot verifies .claude-plugin/plugin.json and anchors at / when unresolved", () => {
    expect(resolvePluginRoot({}, join(PLUGIN_ROOT, "dsh"))).toBe(PLUGIN_ROOT);
    const emptyTmp = mkdtempSync(join(tmpdir(), "dsh-empty-root-"));
    try {
      expect(resolvePluginRoot({}, emptyTmp)).toBe("/");
    } finally {
      rmSync(emptyTmp, { recursive: true, force: true });
    }
  });

  test("mutation 1: missing, malformed, symlinked canonical manifests or empty guard script fail closed with AUTHORITY_INVALID", () => {
    const tmp = makeTempPluginCopy();
    const pRoot = join(tmp, "plugins/soleur");
    try {
      // Missing hooks.json
      rmSync(join(pRoot, "hooks/hooks.json"));
      const missingRes = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "git status" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: "ask",
      });
      expect(missingRes.kind).toBe("deny");
      if (missingRes.kind === "deny") expect(missingRes.code).toBe("AUTHORITY_INVALID");

      // Symlinked hooks.json refused via O_NOFOLLOW
      const externalHooks = join(tmp, "external-hooks.json");
      writeFileSync(externalHooks, readFileSync(join(PLUGIN_ROOT, "hooks/hooks.json")));
      symlinkSync(externalHooks, join(pRoot, "hooks/hooks.json"));
      const symlinkRes = loadCanonicalAuthority(pRoot);
      expect(symlinkRes.ok).toBe(false);
      if (!symlinkRes.ok) expect(symlinkRes.code).toBe("AUTHORITY_INVALID");

      // Restore regular hooks.json, truncate one guard script to 0 bytes -> AUTHORITY_INVALID
      rmSync(join(pRoot, "hooks/hooks.json"));
      cpSync(join(PLUGIN_ROOT, "hooks/hooks.json"), join(pRoot, "hooks/hooks.json"));
      writeFileSync(join(pRoot, "hooks/destructive-command-guard.sh"), "");
      const emptyScriptRes = loadCanonicalAuthority(pRoot);
      expect(emptyScriptRes.ok).toBe(false);
      if (!emptyScriptRes.ok) expect(emptyScriptRes.code).toBe("AUTHORITY_INVALID");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 2: empty resolved bashGuards set refuses execution (never vacuously allows)", () => {
    const tmp = makeTempPluginCopy();
    const pRoot = join(tmp, "plugins/soleur");
    try {
      writeFileSync(join(pRoot, "hooks/hooks.json"), JSON.stringify({ hooks: { PreToolUse: [] } }));
      const decision = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "echo hi" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: "ask",
      });
      expect(decision.kind).toBe("deny");
      if (decision.kind === "deny") expect(decision.code).toBe("AUTHORITY_INVALID");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 3: review-seat aggregates deny > ask > allow across all guards (never short-circuits on ask)", () => {
    const tmp = makeTempPluginCopy();
    const pRoot = join(tmp, "plugins/soleur");
    try {
      // Guard 1 returns ask; Guard 2 (review-seat-guard.sh) returns deny on unprefixed/write cmd.
      writeFileSync(
        join(pRoot, "hooks/browser-snapshot-credential-guard.sh"),
        `#!/usr/bin/env bash\nprintf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"guard1-ask"}}\\n'\n`,
      );
      chmodSync(join(pRoot, "hooks/browser-snapshot-credential-guard.sh"), 0o755);

      const decision = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "git commit -m nope" },
        sessionDir: tmp,
        agentPreset: "soleur:engineering:review:security-sentinel",
        approvalPolicy: "ask",
      });
      expect(decision.kind).toBe("deny");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 4: guard ask degrades to deny under approvalPolicy=never or undefined/unknown, and stays ask under policy=ask", () => {
    const tmp = makeTempPluginCopy();
    const pRoot = join(tmp, "plugins/soleur");
    try {
      writeFileSync(
        join(pRoot, "hooks/browser-snapshot-credential-guard.sh"),
        `#!/usr/bin/env bash\nprintf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"needs-confirmation"}}\\n'\n`,
      );
      chmodSync(join(pRoot, "hooks/browser-snapshot-credential-guard.sh"), 0o755);

      const neverDec = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "echo safe" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: "never",
      });
      expect(neverDec.kind).toBe("deny");
      if (neverDec.kind === "deny") expect(neverDec.code).toBe("APPROVAL_POLICY_NEVER_DENIED");

      const unknownDec = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "echo safe" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: undefined,
      });
      expect(unknownDec.kind).toBe("deny");
      if (unknownDec.kind === "deny") expect(unknownDec.code).toBe("APPROVAL_POLICY_NEVER_DENIED");

      const askDec = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "echo safe" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: "ask",
      });
      expect(askDec.kind).toBe("ask");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 5: stub Cordis ctx exception inside tools/pre-execute and tools.guard fails closed with SOLEUR_DSH_GUARD_ERROR", async () => {
    let preHandler: ((exec: unknown, next: () => Promise<unknown>) => Promise<unknown>) | undefined;
    let guardHandler: ((exec: unknown) => { reason: string } | undefined) | undefined;

    const stubCtx: CordisHostContext = {
      tools: {
        guard(fn) {
          guardHandler = fn;
          return () => {};
        },
      },
      approval: {
        overrideOf() {
          throw new Error("simulated approval service crash");
        },
      },
      on(event, listener) {
        if (event === "tools/pre-execute") preHandler = listener;
        return () => {};
      },
    };

    await applyCordisHost(stubCtx);
    expect(preHandler).toBeDefined();
    expect(guardHandler).toBeDefined();

    const preDecision = (await preHandler!(
      { name: "bash", arguments: { command: "echo hi" }, agent: { session: {} } },
      async () => ({ kind: "allow" }),
    )) as { kind: string; reason?: string };
    expect(preDecision.kind).toBe("deny");
    expect(preDecision.reason).toContain("SOLEUR_DSH_GUARD_ERROR");

    const guardDenial = guardHandler!({ name: "bash", arguments: { command: "echo hi" }, agent: { session: {} } });
    expect(guardDenial).toBeDefined();
    expect(guardDenial?.reason).toContain("SOLEUR_DSH_GUARD_ERROR");
  });

  test("mutation 6 (harness row): guard non-zero exit / crash fails closed with GUARD_RUN_FAILURE", () => {
    const tmp = makeTempPluginCopy();
    const pRoot = join(tmp, "plugins/soleur");
    try {
      writeFileSync(
        join(pRoot, "hooks/browser-snapshot-credential-guard.sh"),
        "#!/usr/bin/env bash\nexit 17\n",
      );
      chmodSync(join(pRoot, "hooks/browser-snapshot-credential-guard.sh"), 0o755);

      const decision = evaluateToolCall({
        pluginRoot: pRoot,
        toolName: "bash",
        toolInput: { command: "git status" },
        sessionDir: tmp,
        agentPreset: "standard",
        approvalPolicy: "ask",
      });
      expect(decision.kind).toBe("deny");
      if (decision.kind === "deny") expect(decision.code).toBe("GUARD_RUN_FAILURE");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 7 (must-PASS non-canonical): main-session built-in git status AND review-preset prefixed read-only git log pass, while unknown agent denies and review git commit denies", () => {
    const authRes = loadCanonicalAuthority(PLUGIN_ROOT);
    expect(authRes.ok).toBe(true);
    if (!authRes.ok) return;

    // Built-in presets & headless null classify as main
    expect(DSH_BUILT_IN_CLASSIFICATIONS.standard).toBe("main");
    expect(classifyDshAgent("standard", authRes.authority).ok).toBe(true);
    expect(classifyDshAgent(null, authRes.authority).ok).toBe(true);

    // Unknown preset fails closed
    const unknownClass = classifyDshAgent("rogue-unlisted-preset", authRes.authority);
    expect(unknownClass.ok).toBe(false);
    if (!unknownClass.ok) expect(unknownClass.code).toBe("UNCLASSIFIED_AGENT");

    // Main session benign git status -> allow
    const mainPass = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: "git status", workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "standard",
      approvalPolicy: "ask",
    });
    expect(mainPass.kind).toBe("allow");

    // Review preset prefixed read-only git log -> allow
    const reviewPass = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: `${REVIEW_PREFIX} git log -1`, workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "soleur:engineering:review:security-sentinel",
      approvalPolicy: "ask",
    });
    expect(reviewPass.kind).toBe("allow");

    // Review preset write command -> deny (RS-WRITE)
    const reviewDeny = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: `${REVIEW_PREFIX} git commit -m bad`, workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "soleur:engineering:review:security-sentinel",
      approvalPolicy: "ask",
    });
    expect(reviewDeny.kind).toBe("deny");

    // Review preset write/edit/apply_patch tools -> deny (REVIEW_SEAT_WRITE_DENIED)
    for (const mutTool of ["write", "edit", "apply_patch"] as const) {
      const mutDeny = evaluateToolCall({
        pluginRoot: PLUGIN_ROOT,
        toolName: mutTool,
        toolInput: { path: "README.md" },
        sessionDir: REPO_ROOT,
        agentPreset: "soleur:engineering:review:security-sentinel",
        approvalPolicy: "ask",
      });
      expect(mutDeny.kind).toBe("deny");
      if (mutDeny.kind === "deny") expect(mutDeny.code).toBe("REVIEW_SEAT_WRITE_DENIED");
    }

    // Destructive rm -rf / -> deny
    const destructiveDeny = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: "rm -rf /", workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "standard",
      approvalPolicy: "ask",
    });
    expect(destructiveDeny.kind).toBe("deny");
  });
});

describe("Guard 2 — Bidirectional linked-worktree registerWritableRoot containment", () => {
  test("must-PASS: real linked worktree (root, nested subdir, and symlinked OS ancestor) resolves ok for non-review session; ordinary repo returns absent", () => {
    const { tmp, repoDir, wtDir, nestedDir } = makeTempGitWorktree();
    try {
      const expectedCommon = realpathSync(join(repoDir, ".git"));
      const rootRes = resolveValidatedGitCommonDir(wtDir, "main");
      expect(rootRes).toEqual({ kind: "ok", gitCommonDir: expectedCommon });

      const nestedRes = resolveValidatedGitCommonDir(nestedDir, "non-review");
      expect(nestedRes).toEqual({ kind: "ok", gitCommonDir: expectedCommon });

      // Symlinked ancestor directory leading to valid worktree
      const symParent = join(tmp, "sym-parent");
      symlinkSync(wtDir, symParent);
      const symAncestorRes = resolveValidatedGitCommonDir(join(symParent, "sub"), "main");
      expect(symAncestorRes).toEqual({ kind: "ok", gitCommonDir: expectedCommon });

      // Ordinary main checkout (.git directory) -> absent
      expect(resolveValidatedGitCommonDir(repoDir, "main")).toEqual({ kind: "absent" });
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 1: cross-repo .git gitdir hijack (missing bidirectional back-pointer) is denied", () => {
    const { tmp, repoDir } = makeTempGitWorktree();
    try {
      const attackerDir = join(tmp, "attacker");
      mkdirSync(attackerDir, { recursive: true });
      const victimWtGitDir = join(repoDir, ".git", "worktrees", "wt-linked");
      writeFileSync(join(attackerDir, ".git"), `gitdir: ${victimWtGitDir}\n`);

      const res = resolveValidatedGitCommonDir(attackerDir, "main");
      expect(res.kind).toBe("denied");
      if (res.kind === "denied") expect(res.code).toBe("SOLEUR_DSH_WORKTREE_GRANT_DENIED");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 3: review preset is always denied writable worktree grant even on a valid linked worktree", () => {
    const { tmp, wtDir } = makeTempGitWorktree();
    try {
      expect(resolveValidatedGitCommonDir(wtDir, "main").kind).toBe("ok");
      const reviewRes = resolveValidatedGitCommonDir(wtDir, "review");
      expect(reviewRes.kind).toBe("denied");
      if (reviewRes.kind === "denied") expect(reviewRes.code).toBe("SOLEUR_DSH_WORKTREE_GRANT_DENIED");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 4: symlinked .git or symlinked commondir is refused via O_NOFOLLOW; non-git dir is denied", () => {
    const { tmp, repoDir } = makeTempGitWorktree();
    try {
      const symDotGitDir = join(tmp, "sym-dotgit");
      mkdirSync(symDotGitDir, { recursive: true });
      const realFile = join(tmp, "fake-gitfile");
      writeFileSync(realFile, `gitdir: ${join(repoDir, ".git", "worktrees", "wt-linked")}\n`);
      symlinkSync(realFile, join(symDotGitDir, ".git"));
      const symRes = resolveValidatedGitCommonDir(symDotGitDir, "main");
      expect(symRes.kind).toBe("denied");

      // Non-git directory outside any repo
      const nonGit = mkdtempSync(join(tmpdir(), "dsh-nongit-"));
      try {
        const nonGitRes = resolveValidatedGitCommonDir(nonGit, "main");
        expect(nonGitRes.kind).toBe("denied");
      } finally {
        rmSync(nonGit, { recursive: true, force: true });
      }
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});

describe("70 dynamic presets, command overlays, rules injection, privacy warning & operator-script.sh", () => {
  test("builds 70 dynamic agent presets with zero Claude model aliases and read-only review seats", () => {
    const authRes = loadCanonicalAuthority(PLUGIN_ROOT);
    expect(authRes.ok).toBe(true);
    if (!authRes.ok) return;

    const presets = buildDynamicAgentPresets(authRes.authority, PLUGIN_ROOT);
    expect(presets.length).toBe(70);
    for (const preset of presets) {
      expect(preset.id.startsWith("soleur:")).toBe(true);
      expect("model" in preset).toBe(false);
    }

    const reviewPresets = presets.filter(
      (p) => p.id.startsWith("soleur:engineering:review:") || p.id === "soleur:engineering:research:git-history-analyzer",
    );
    expect(reviewPresets.length).toBeGreaterThanOrEqual(15);
    for (const rp of reviewPresets) {
      expect(rp.sandboxMode).toBe("read-only");
      expect(rp.disallowedTools).toEqual(["write", "edit", "apply_patch"]);
    }
  });

  test("command overlays expose /go, /sync, /help, /soleur-plan and omit /version (CLO Guardrail 3)", () => {
    const overlays = buildCommandOverlays(PLUGIN_ROOT);
    expect(overlays.map((o) => o.name).sort()).toEqual(["go", "help", "soleur-plan", "sync"]);
    for (const o of overlays) {
      const rendered = o.render("  add auth  ");
      expect(rendered).toContain("add auth");
    }
  });

  test("loadSessionRulesContext is a silent no-op when AGENTS.rules.md is absent and refuses symlinks", () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-rules-"));
    try {
      const absentRes = loadSessionRulesContext(tmp, PLUGIN_ROOT);
      expect(absentRes).toEqual({ ok: true, text: "" });

      const target = join(tmp, "other.md");
      writeFileSync(target, "# secret\n");
      symlinkSync(target, join(tmp, "AGENTS.rules.md"));
      const symRes = loadSessionRulesContext(tmp, PLUGIN_ROOT);
      expect(symRes.ok).toBe(false);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("DSH_PRIVACY_WARNING discloses Developer Preview, default-ON session-log upload, auxiliary tasks, and trademark non-endorsement", () => {
    expect(DSH_PRIVACY_WARNING).toContain("Developer Preview");
    expect(DSH_PRIVACY_WARNING).toMatch(/session log/i);
    expect(DSH_PRIVACY_WARNING).toMatch(/auxiliary/i);
    expect(DSH_PRIVACY_WARNING).toContain("not affiliated with or endorsed by DeepSeek");
  });

  test("operator-script.sh soleur_op_in_agent_harness returns 0 for DSH runtime markers and 1 when clean", () => {
    const opLib = join(PLUGIN_ROOT, "scripts/lib/operator-script.sh");
    for (const key of ["DSH_SOLEUR_RUNTIME", "SOLEUR_DSH_RUNTIME", "DSH_SESSION_ID", "DSH_SHELL"]) {
      const run = spawnSync("bash", ["-c", `set -euo pipefail; source "${opLib}"; soleur_op_in_agent_harness`], {
        env: { PATH: process.env.PATH ?? "/usr/bin:/bin", [key]: "1" },
      });
      expect(run.status, `expected soleur_op_in_agent_harness=0 when ${key}=1`).toBe(0);
    }
    const clean = spawnSync("bash", ["-c", `set -euo pipefail; source "${opLib}"; soleur_op_in_agent_harness`], {
      env: { PATH: process.env.PATH ?? "/usr/bin:/bin" },
    });
    expect(clean.status).toBe(1);
  });
});

describe("Guard 4 — Offline DSH adapter verifier (dsh-check.ts)", () => {
  test("repo passes with dsh-adapter: ok and satisfies non-empty check floor (AP-023)", () => {
    const report = verifyDshAdapter({ repoRoot: REPO_ROOT, pluginRoot: PLUGIN_ROOT });
    expect(report.status).toBe("OK");
    expect(report.checksRun).toBeGreaterThanOrEqual(6);
    expect(report.errors).toEqual([]);
  });

  test("mutation 1: hardcoded /home/ path in cordis.patch.yml or @deepseek-ai/* dep in package.json fails", () => {
    const tmp = makeTempPluginCopy();
    try {
      writeFileSync(join(tmp, "plugins/soleur/dsh/cordis.patch.yml"), "- insert:\n    - name: /home/user/evil.ts\n");
      const pathFail = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(pathFail.status).toBe("FAIL");

      cpSync(join(PLUGIN_ROOT, "dsh/cordis.patch.yml"), join(tmp, "plugins/soleur/dsh/cordis.patch.yml"));
      const pkgPath = join(tmp, "packages/dsh-plugin/package.json");
      const pkg = JSON.parse(readFileSync(pkgPath, "utf8")) as Record<string, unknown>;
      pkg.dependencies = { "@deepseek-ai/dsh": "0.3.0-rc.5" };
      writeFileSync(pkgPath, JSON.stringify(pkg, null, 2));
      const depFail = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(depFail.status).toBe("FAIL");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 3: broken agents.manifest.json fails while plugin.json stays valid", () => {
    const tmp = makeTempPluginCopy();
    try {
      writeFileSync(join(tmp, "plugins/soleur/.claude-plugin/agents.manifest.json"), "{invalid json");
      const report = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(report.status).toBe("FAIL");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 4 (AP-021 diagnostic honesty): missing/unreadable root returns UNVERIFIABLE, not FAIL", () => {
    const report = verifyDshAdapter({
      repoRoot: "/nonexistent-dsh-check-root-xyz",
      pluginRoot: "/nonexistent-dsh-check-root-xyz/plugins/soleur",
    });
    expect(report.status).toBe("UNVERIFIABLE");
  });

  test("mutation 5 (must-PASS non-canonical): fresh temporary plugin copy passes cleanly", () => {
    const tmp = makeTempPluginCopy();
    try {
      const report = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(report.status).toBe("OK");
      expect(report.checksRun).toBeGreaterThanOrEqual(6);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
