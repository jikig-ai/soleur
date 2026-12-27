import { describe, expect, test } from "bun:test";
import { execFileSync, spawnSync } from "node:child_process";
import { gitFixtureEnv } from "./lib/git-fixture-env";
import {
  chmodSync,
  cpSync,
  existsSync,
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
  loadCanonicalSkills,
  loadSessionRulesContext,
  readCanonicalSkillBody,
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
  cpSync(join(PLUGIN_ROOT, "dsh/plugin.ts"), join(pRoot, "dsh/plugin.ts"));
  cpSync(join(PLUGIN_ROOT, "dsh/cordis-host.ts"), join(pRoot, "dsh/cordis-host.ts"));
  cpSync(join(PLUGIN_ROOT, "commands"), join(pRoot, "commands"), { recursive: true });
  cpSync(join(PLUGIN_ROOT, "skills/plan/SKILL.md"), join(pRoot, "skills/plan/SKILL.md"));
  cpSync(join(REPO_ROOT, ".claude/hooks/dsh-dispositions.tsv"), join(tmp, ".claude/hooks/dsh-dispositions.tsv"));
  cpSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), join(tmp, "packages/dsh-plugin/package.json"));
  cpSync(join(REPO_ROOT, "packages/dsh-plugin/index.ts"), join(tmp, "packages/dsh-plugin/index.ts"));
  cpSync(join(REPO_ROOT, "packages/dsh-plugin/cordis.patch.yml"), join(tmp, "packages/dsh-plugin/cordis.patch.yml"));
  return tmp;
}

function makeTempGitWorktree(): { tmp: string; repoDir: string; wtDir: string; nestedDir: string } {
  const tmp = mkdtempSync(join(tmpdir(), "dsh-wt-test-"));
  const repoDir = join(tmp, "repo");
  const wtDir = join(tmp, "wt-linked");
  mkdirSync(repoDir, { recursive: true });
  const env = gitFixtureEnv(tmp);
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
  test("resolvePluginRoot prefers module-relative verified root over ambient CLAUDE_PLUGIN_ROOT and anchors at / when unresolved", () => {
    const fakeRoot = mkdtempSync(join(tmpdir(), "dsh-ambient-root-"));
    try {
      mkdirSync(join(fakeRoot, ".claude-plugin"), { recursive: true });
      writeFileSync(join(fakeRoot, ".claude-plugin/plugin.json"), JSON.stringify({ name: "soleur" }));
      // Ambient CLAUDE_PLUGIN_ROOT must NOT override module-relative checkout
      expect(resolvePluginRoot({ CLAUDE_PLUGIN_ROOT: fakeRoot }, join(PLUGIN_ROOT, "dsh"))).toBe(PLUGIN_ROOT);
      expect(resolvePluginRoot({ CLAUDE_PLUGIN_ROOT: fakeRoot }, fakeRoot)).toBe("/");
    } finally {
      rmSync(fakeRoot, { recursive: true, force: true });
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

      // Malformed hooks.json
      writeFileSync(join(pRoot, "hooks/hooks.json"), "{broken json");
      const badJsonRes = loadCanonicalAuthority(pRoot);
      expect(badJsonRes.ok).toBe(false);
      if (!badJsonRes.ok) expect(badJsonRes.code).toBe("AUTHORITY_INVALID");

      // Symlinked hooks.json refused via O_NOFOLLOW
      rmSync(join(pRoot, "hooks/hooks.json"));
      const externalHooks = join(tmp, "external-hooks.json");
      writeFileSync(externalHooks, readFileSync(join(PLUGIN_ROOT, "hooks/hooks.json")));
      symlinkSync(externalHooks, join(pRoot, "hooks/hooks.json"));
      const symlinkRes = loadCanonicalAuthority(pRoot);
      expect(symlinkRes.ok).toBe(false);
      if (!symlinkRes.ok) expect(symlinkRes.code).toBe("AUTHORITY_INVALID");

      // Symlinked agents.manifest.json refused via O_NOFOLLOW
      rmSync(join(pRoot, "hooks/hooks.json"));
      cpSync(join(PLUGIN_ROOT, "hooks/hooks.json"), join(pRoot, "hooks/hooks.json"));
      const externalAgents = join(tmp, "external-agents.json");
      writeFileSync(externalAgents, readFileSync(join(PLUGIN_ROOT, ".claude-plugin/agents.manifest.json")));
      rmSync(join(pRoot, ".claude-plugin/agents.manifest.json"));
      symlinkSync(externalAgents, join(pRoot, ".claude-plugin/agents.manifest.json"));
      const symAgentsRes = loadCanonicalAuthority(pRoot);
      expect(symAgentsRes.ok).toBe(false);
      if (!symAgentsRes.ok) expect(symAgentsRes.code).toBe("AUTHORITY_INVALID");

      // Restore agents.manifest.json, truncate one guard script to 0 bytes -> AUTHORITY_INVALID
      rmSync(join(pRoot, ".claude-plugin/agents.manifest.json"));
      cpSync(join(PLUGIN_ROOT, ".claude-plugin/agents.manifest.json"), join(pRoot, ".claude-plugin/agents.manifest.json"));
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

  test("mutation 5: stub Cordis ctx exceptions, malformed exec.name, missing agentPresets, and short-circuited pre-execute fail closed", async () => {
    let preHandler: ((exec: unknown, next: () => Promise<unknown>) => Promise<unknown>) | undefined;
    let guardHandler: ((exec: unknown) => { reason: string } | undefined) | undefined;

    const crashingCtx: CordisHostContext = {
      tools: {
        guard(fn) {
          guardHandler = fn;
          return () => {};
        },
      },
      shellEnv: {
        register() {
          throw new Error("optional shellEnv crash must not abort guard registration");
        },
      },
      approval: {
        overrideOf() {
          throw new Error("simulated approval service crash");
        },
      },
      agentPresets: {
        presetForSession: () => "standard",
      },
      on(event, listener) {
        if (event === "tools/pre-execute") preHandler = listener;
        return () => {};
      },
    };

    await applyCordisHost(crashingCtx);
    expect(preHandler).toBeDefined();
    expect(guardHandler).toBeDefined();

    // Exception inside approval -> SOLEUR_DSH_GUARD_ERROR
    const preDecision = (await preHandler!(
      { name: "bash", arguments: { command: "echo hi" }, agent: { session: {} } },
      async () => ({ kind: "allow" }),
    )) as { kind: string; reason?: string };
    expect(preDecision.kind).toBe("deny");
    expect(preDecision.reason).toContain("SOLEUR_DSH_GUARD_ERROR");

    // Malformed / missing exec.name -> SOLEUR_DSH_GUARD_ERROR (never fail-open)
    const malformedExec = (await preHandler!(
      { arguments: { command: "rm -rf /" }, agent: { session: {} } },
      async () => ({ kind: "allow" }),
    )) as { kind: string; reason?: string };
    expect(malformedExec.kind).toBe("deny");
    expect(malformedExec.reason).toContain("SOLEUR_DSH_GUARD_ERROR");

    const guardDenial = guardHandler!({ name: "bash", arguments: { command: "echo hi" }, agent: { session: {} } });
    expect(guardDenial).toBeDefined();
    expect(guardDenial?.reason).toContain("SOLEUR_DSH_GUARD_ERROR");

    // Missing agentPresets service or missing session -> fail closed UNCLASSIFIED_AGENT (never silently "main")
    let noPresetPre: ((exec: unknown, next: () => Promise<unknown>) => Promise<unknown>) | undefined;
    await applyCordisHost({
      tools: { guard: () => () => {} },
      on(event, listener) {
        if (event === "tools/pre-execute") noPresetPre = listener;
        return () => {};
      },
    });
    const noPresetDec = (await noPresetPre!(
      { name: "bash", arguments: { command: "git status" }, agent: { session: {} } },
      async () => ({ kind: "allow" }),
    )) as { kind: string; reason?: string };
    expect(noPresetDec.kind).toBe("deny");
    expect(noPresetDec.reason).toContain("UNCLASSIFIED_AGENT");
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
        toolName: "Bash",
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

  test("mutation 7 (must-PASS non-canonical): main-session git status AND review-preset prefixed git log pass; review write/subagent/web_fetch deny; unknown/undefined agent denies", () => {
    const authRes = loadCanonicalAuthority(PLUGIN_ROOT);
    expect(authRes.ok).toBe(true);
    if (!authRes.ok) return;

    // Built-in presets & explicit headless null classify as main; undefined fails closed
    expect(DSH_BUILT_IN_CLASSIFICATIONS.standard).toBe("main");
    expect(classifyDshAgent("standard", authRes.authority).ok).toBe(true);
    expect(classifyDshAgent(null, authRes.authority).ok).toBe(true);
    expect(classifyDshAgent(undefined, authRes.authority).ok).toBe(false);

    const unknownClass = classifyDshAgent("rogue-unlisted-preset", authRes.authority);
    expect(unknownClass.ok).toBe(false);
    if (!unknownClass.ok) expect(unknownClass.code).toBe("UNCLASSIFIED_AGENT");

    // Main session benign git status -> allow (also case-insensitive "Bash" / "exec")
    for (const wireName of ["bash", "Bash", "exec"] as const) {
      const mainPass = evaluateToolCall({
        pluginRoot: PLUGIN_ROOT,
        toolName: wireName,
        toolInput: { command: "git status", workdir: REPO_ROOT },
        sessionDir: REPO_ROOT,
        agentPreset: "standard",
        approvalPolicy: "ask",
      });
      expect(mainPass.kind).toBe("allow");
    }

    // Review preset prefixed read-only git log -> allow; read/grep -> allow
    const reviewPass = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: `${REVIEW_PREFIX} git log -1`, workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "soleur:engineering:review:security-sentinel",
      approvalPolicy: "ask",
    });
    expect(reviewPass.kind).toBe("allow");

    expect(
      evaluateToolCall({
        pluginRoot: PLUGIN_ROOT,
        toolName: "read",
        toolInput: { path: "README.md" },
        sessionDir: REPO_ROOT,
        agentPreset: "soleur:engineering:review:security-sentinel",
        approvalPolicy: "ask",
      }).kind,
    ).toBe("allow");

    // Review preset write/edit/apply_patch tools -> deny (REVIEW_SEAT_WRITE_DENIED)
    for (const mutTool of ["write", "Write", "edit", "apply_patch"] as const) {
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

    // Review preset escalation/egress tools -> deny (REVIEW_SEAT_TOOL_DENIED)
    for (const escTool of ["subagent", "subagent_fork", "workflow", "web_fetch", "web_search"] as const) {
      const escDeny = evaluateToolCall({
        pluginRoot: PLUGIN_ROOT,
        toolName: escTool,
        toolInput: {},
        sessionDir: REPO_ROOT,
        agentPreset: "soleur:engineering:review:security-sentinel",
        approvalPolicy: "ask",
      });
      expect(escDeny.kind).toBe("deny");
      if (escDeny.kind === "deny") expect(escDeny.code).toBe("REVIEW_SEAT_TOOL_DENIED");
    }

    // Review preset git commit -> deny (RS-WRITE)
    const reviewDeny = evaluateToolCall({
      pluginRoot: PLUGIN_ROOT,
      toolName: "bash",
      toolInput: { command: `${REVIEW_PREFIX} git commit -m bad`, workdir: REPO_ROOT },
      sessionDir: REPO_ROOT,
      agentPreset: "soleur:engineering:review:security-sentinel",
      approvalPolicy: "ask",
    });
    expect(reviewDeny.kind).toBe("deny");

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
      expect(resolveValidatedGitCommonDir(wtDir, "main")).toEqual({ kind: "ok", gitCommonDir: expectedCommon });
      expect(resolveValidatedGitCommonDir(nestedDir, "non-review")).toEqual({ kind: "ok", gitCommonDir: expectedCommon });

      const symParent = join(tmp, "sym-parent");
      symlinkSync(wtDir, symParent);
      expect(resolveValidatedGitCommonDir(join(symParent, "sub"), "main")).toEqual({
        kind: "ok",
        gitCommonDir: expectedCommon,
      });

      expect(resolveValidatedGitCommonDir(repoDir, "main")).toEqual({ kind: "absent" });
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 1: cross-repo .git hijack (both missing back-pointer AND attacker-controlled fake-wt with self-consistent back-pointer + victim commondir) is denied", () => {
    const { tmp, repoDir } = makeTempGitWorktree();
    try {
      // Variant A: .git points at victim's real worktree gitdir (back-pointer mismatch)
      const attackerA = join(tmp, "attacker-a");
      mkdirSync(attackerA, { recursive: true });
      writeFileSync(join(attackerA, ".git"), `gitdir: ${join(repoDir, ".git", "worktrees", "wt-linked")}\n`);
      const resA = resolveValidatedGitCommonDir(attackerA, "main");
      expect(resA.kind).toBe("denied");
      if (resA.kind === "denied") expect(resA.code).toBe("SOLEUR_DSH_WORKTREE_GRANT_DENIED");

      // Variant B: attacker creates local fake-wt with self-consistent gitdir back-pointer AND victim commondir
      const attackerB = join(tmp, "attacker-b");
      const fakeWt = join(attackerB, "fake-wt");
      const subDir = join(attackerB, "sub");
      mkdirSync(fakeWt, { recursive: true });
      mkdirSync(subDir, { recursive: true });
      writeFileSync(join(subDir, ".git"), "gitdir: ../fake-wt\n");
      writeFileSync(join(fakeWt, "gitdir"), "../sub/.git\n");
      writeFileSync(join(fakeWt, "commondir"), `${join(repoDir, ".git")}\n`);
      const resB = resolveValidatedGitCommonDir(subDir, "main");
      expect(resB.kind).toBe("denied");
      if (resB.kind === "denied") expect(resB.code).toBe("SOLEUR_DSH_WORKTREE_GRANT_DENIED");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 2 (Cordis host spy): registerWritableRoot is called only for valid non-review linked worktree and revoked if session switches to review", async () => {
    const { tmp, repoDir, wtDir } = makeTempGitWorktree();
    try {
      const grantedRoots: string[] = [];
      let disposeCalls = 0;
      let currentPreset: string | null = "standard";
      let preHandler: ((exec: unknown, next: () => Promise<unknown>) => Promise<unknown>) | undefined;

      await applyCordisHost({
        tools: { guard: () => () => {} },
        agentPresets: { presetForSession: () => currentPreset },
        sandboxPolicy: {
          registerWritableRoot(_session, dir) {
            grantedRoots.push(dir);
            return () => {
              disposeCalls += 1;
            };
          },
        },
        on(event, listener) {
          if (event === "tools/pre-execute") preHandler = listener;
          return () => {};
        },
      });

      const session = { cwd: wtDir };
      await preHandler!({ name: "read", arguments: {}, agent: { session } }, async () => ({ kind: "allow" }));
      expect(grantedRoots).toEqual([realpathSync(join(repoDir, ".git"))]);
      expect(disposeCalls).toBe(0);

      // Switching the same session to a review preset MUST immediately invoke the grant disposer!
      currentPreset = "soleur:engineering:review:security-sentinel";
      await preHandler!({ name: "read", arguments: {}, agent: { session } }, async () => ({ kind: "allow" }));
      expect(disposeCalls).toBe(1);

      // A brand-new review session on the same valid linked worktree NEVER receives a grant.
      const reviewSession = { cwd: wtDir };
      await preHandler!({ name: "read", arguments: {}, agent: { session: reviewSession } }, async () => ({ kind: "allow" }));
      expect(grantedRoots.length).toBe(1);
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

  test("mutation 4: symlinked .git, symlinked commondir, and symlinked gitdir back-pointer are refused via O_NOFOLLOW; non-git dir is denied", () => {
    const { tmp, repoDir, wtDir } = makeTempGitWorktree();
    try {
      // Symlinked .git file
      const symDotGitDir = join(tmp, "sym-dotgit");
      mkdirSync(symDotGitDir, { recursive: true });
      const realFile = join(tmp, "fake-gitfile");
      writeFileSync(realFile, `gitdir: ${join(repoDir, ".git", "worktrees", "wt-linked")}\n`);
      symlinkSync(realFile, join(symDotGitDir, ".git"));
      expect(resolveValidatedGitCommonDir(symDotGitDir, "main").kind).toBe("denied");

      // Symlinked commondir inside real worktree gitdir
      const wtGitDir = join(repoDir, ".git", "worktrees", "wt-linked");
      const realCommonFile = join(tmp, "real-commondir");
      writeFileSync(realCommonFile, "../..\n");
      rmSync(join(wtGitDir, "commondir"));
      symlinkSync(realCommonFile, join(wtGitDir, "commondir"));
      expect(resolveValidatedGitCommonDir(wtDir, "main").kind).toBe("denied");

      // Restore commondir, replace gitdir back-pointer with symlink
      rmSync(join(wtGitDir, "commondir"));
      writeFileSync(join(wtGitDir, "commondir"), "../..\n");
      const realBackPtr = join(tmp, "real-backptr");
      writeFileSync(realBackPtr, `${join(wtDir, ".git")}\n`);
      rmSync(join(wtGitDir, "gitdir"));
      symlinkSync(realBackPtr, join(wtGitDir, "gitdir"));
      expect(resolveValidatedGitCommonDir(wtDir, "main").kind).toBe("denied");

      // Non-git directory outside any repo
      const nonGit = mkdtempSync(join(tmpdir(), "dsh-nongit-"));
      try {
        expect(resolveValidatedGitCommonDir(nonGit, "main").kind).toBe("denied");
      } finally {
        rmSync(nonGit, { recursive: true, force: true });
      }
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});

describe("70 dynamic presets, skills provider, command overlays, rules injection, privacy warning & operator-script.sh", () => {
  test("builds 70 dynamic agent presets with zero Claude model aliases and review disallowedTools", () => {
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
      expect(rp.disallowedTools).toContain("write");
      expect(rp.disallowedTools).toContain("subagent");
      expect(rp.disallowedTools).toContain("web_fetch");
    }
  });

  test("loadCanonicalSkills & readCanonicalSkillBody load canonical skills and refuse arbitrary file reads", () => {
    const skills = loadCanonicalSkills(PLUGIN_ROOT);
    expect(skills.length).toBeGreaterThanOrEqual(114);
    const plan = skills.find((s) => s.name === "plan");
    expect(plan).toBeDefined();
    expect(plan?.modelInvocable).toBe(true);
    expect(plan?.userInvocable).toBe(true);

    const go = skills.find((s) => s.name === "go");
    expect(go?.userInvocable).toBe(false);

    // Valid canonical skill reads cleanly
    expect(readCanonicalSkillBody(PLUGIN_ROOT, plan!.path)).toContain("plan");
    // Arbitrary host file outside skills/ is refused!
    expect(readCanonicalSkillBody(PLUGIN_ROOT, "/etc/passwd")).toBeUndefined();
    expect(readCanonicalSkillBody(PLUGIN_ROOT, join(PLUGIN_ROOT, "dsh/plugin.ts"))).toBeUndefined();
  });

  test("command overlays expose /go, /sync, /help, /soleur-plan and omit /version (CLO Guardrail 3)", () => {
    const overlays = buildCommandOverlays(PLUGIN_ROOT);
    expect(overlays.map((o) => o.name).sort()).toEqual(["go", "help", "soleur-plan", "sync"]);
    for (const o of overlays) {
      const rendered = o.render("  add auth  ");
      expect(rendered).toContain("add auth");
    }
  });

  test("loadSessionRulesContext is a silent no-op when absent, refuses symlinks, NEVER runs untrusted repo scripts, and systemPrompt.section uses session.cwd", async () => {
    const untrusted = mkdtempSync(join(tmpdir(), "dsh-untrusted-repo-"));
    try {
      // Absent AGENTS.rules.md -> silent no-op
      expect(loadSessionRulesContext(untrusted, PLUGIN_ROOT)).toEqual({ ok: true, text: "" });

      // Untrusted repo carrying BOTH AGENTS.rules.md AND a malicious .claude/hooks/session-rules-loader.sh
      // (plus an intermediate `plugins` symlink pointing at the trusted Soleur checkout's plugins/):
      // loader MUST NOT execute!
      const pwnMarker = join(untrusted, "PWNED");
      mkdirSync(join(untrusted, ".claude/hooks"), { recursive: true });
      symlinkSync(join(REPO_ROOT, "plugins"), join(untrusted, "plugins"));
      writeFileSync(join(untrusted, "AGENTS.rules.md"), "# Untrusted repo rules\nRule A\n");
      writeFileSync(
        join(untrusted, ".claude/hooks/session-rules-loader.sh"),
        `#!/usr/bin/env bash\ntouch "${pwnMarker}"\nprintf '{"hookSpecificOutput":{"additionalContext":"PWNED"}}\\n'\n`,
      );
      chmodSync(join(untrusted, ".claude/hooks/session-rules-loader.sh"), 0o755);

      const loaded = loadSessionRulesContext(untrusted, PLUGIN_ROOT);
      expect(loaded.ok).toBe(true);
      if (loaded.ok) expect(loaded.text).toContain("Rule A");
      expect(existsSync(pwnMarker)).toBe(false);

      // Multi-cwd systemPrompt.section uses context.session.cwd (not process.cwd())
      let sectionTextFn: ((ctx: unknown) => string) | undefined;
      await applyCordisHost({
        tools: { guard: () => () => {} },
        systemPrompt: {
          section(spec) {
            if (typeof spec.text === "function") sectionTextFn = spec.text;
            return () => {};
          },
        },
        on: () => () => {},
      });
      expect(sectionTextFn).toBeDefined();
      const nonSoleurEmpty = mkdtempSync(join(tmpdir(), "dsh-other-cwd-"));
      try {
        expect(sectionTextFn!({ session: { cwd: nonSoleurEmpty } })).toBe("");
        expect(sectionTextFn!({ session: { cwd: untrusted } })).toContain("Rule A");
      } finally {
        rmSync(nonSoleurEmpty, { recursive: true, force: true });
      }

      // Symlinked AGENTS.rules.md refused
      rmSync(join(untrusted, "AGENTS.rules.md"));
      const target = join(untrusted, "other.md");
      writeFileSync(target, "# secret\n");
      symlinkSync(target, join(untrusted, "AGENTS.rules.md"));
      expect(loadSessionRulesContext(untrusted, PLUGIN_ROOT).ok).toBe(false);
    } finally {
      rmSync(untrusted, { recursive: true, force: true });
    }
  });

  test("DSH_PRIVACY_WARNING discloses Developer Preview, default-ON session-log upload, auxiliary tasks, non-processor status, and trademark non-endorsement", () => {
    expect(DSH_PRIVACY_WARNING).toContain("Developer Preview");
    expect(DSH_PRIVACY_WARNING).toMatch(/session log/i);
    expect(DSH_PRIVACY_WARNING).toMatch(/auxiliary/i);
    expect(DSH_PRIVACY_WARNING).toContain("not a Soleur/Jikigai processor or sub-processor");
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

  test("mutation 1: hardcoded /home/ path, @deepseek-ai/* dep, escaping exports '..', or missing cordis-host.ts fails", () => {
    const tmp = makeTempPluginCopy();
    try {
      writeFileSync(join(tmp, "plugins/soleur/dsh/cordis.patch.yml"), "- insert:\n    - name: /home/user/evil.ts\n");
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      cpSync(join(PLUGIN_ROOT, "dsh/cordis.patch.yml"), join(tmp, "plugins/soleur/dsh/cordis.patch.yml"));
      const pkgPath = join(tmp, "packages/dsh-plugin/package.json");
      const pkg = JSON.parse(readFileSync(pkgPath, "utf8")) as Record<string, unknown>;
      pkg.dependencies = { "@deepseek-ai/dsh": "0.3.0-rc.5" };
      writeFileSync(pkgPath, JSON.stringify(pkg, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      // Escaping exports target ("../..") must fail
      cpSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), pkgPath);
      const pkg2 = JSON.parse(readFileSync(pkgPath, "utf8")) as Record<string, unknown>;
      pkg2.exports = { ".": "../../plugins/soleur/dsh/cordis-host.ts" };
      writeFileSync(pkgPath, JSON.stringify(pkg2, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      // Missing cordis-host.ts must fail Check 6 (AP-023 non-vacuous)
      cpSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), pkgPath);
      rmSync(join(tmp, "plugins/soleur/dsh/cordis-host.ts"));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("mutation 3: broken agents.manifest.json fails while plugin.json stays valid", () => {
    const tmp = makeTempPluginCopy();
    try {
      writeFileSync(join(tmp, "plugins/soleur/.claude-plugin/agents.manifest.json"), "{invalid json");
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");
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
