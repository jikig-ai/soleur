// ai-elements-skill.test.ts — soleur:ai-elements (AI chat and agent screens).
//
// Covers the three deterministic guarantees the skill ships with:
//   1. detection  — scripts/detect-ai-chat.mjs answers yes/no from manifests and changed files;
//   2. no API key — nothing this feature ships names an API-key variable or gives gateway setup
//                   advice (the upstream AI Elements skill recommends an AI Gateway key);
//   3. wiring     — review runs an "AI Chat Screen Progress Check"; plan routes AI chat screens
//                   to the skill through a row of the shared built-in stack-skills table, and
//                   work loads the plan's `## Stack Skills`.
//
// Each guard is a pure function over text. The suite runs it once on the shipped tree (must
// pass) and once per mutation-matrix row on a generated string (each must fail), so the
// mutation rows are permanent tests rather than a one-off manual check.
import { afterAll, describe, expect, test } from "bun:test";
import { spawnSync } from "child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "fs";
import { tmpdir } from "os";
import { join, relative, resolve } from "path";

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const SKILL_DIR = join(PLUGIN_ROOT, "skills/ai-elements");
const SKILL_MD = join(SKILL_DIR, "SKILL.md");
const DETECTOR = join(SKILL_DIR, "scripts/detect-ai-chat.mjs");
const REVIEW_SKILL = join(PLUGIN_ROOT, "skills/review/SKILL.md");
const REVIEW_REF = join(PLUGIN_ROOT, "skills/review/references/ai-chat-progress-check.md");
const PLAN_SKILL = join(PLUGIN_ROOT, "skills/plan/SKILL.md");
const DISCOVERY_REF = join(PLUGIN_ROOT, "skills/plan/references/plan-community-discovery.md");
const WORK_SKILL = join(PLUGIN_ROOT, "skills/work/SKILL.md");
const CURSOR_STUB = join(PLUGIN_ROOT, "cursor/skills/soleur-ai-elements/SKILL.md");

const read = (p: string) => readFileSync(p, "utf8");

// ---------------------------------------------------------------------------------------------
// 1. Detection
// ---------------------------------------------------------------------------------------------

const NODE = Bun.which("node");
const scratch = mkdtempSync(join(tmpdir(), "soleur-ai-elements-test-"));
afterAll(() => rmSync(scratch, { recursive: true, force: true }));

let fixtureSeq = 0;
function fixture(files: Record<string, string>): string {
  const root = join(scratch, `f${fixtureSeq++}`);
  mkdirSync(root, { recursive: true });
  for (const [rel, body] of Object.entries(files)) {
    const abs = join(root, rel);
    mkdirSync(resolve(abs, ".."), { recursive: true });
    writeFileSync(abs, body);
  }
  return root;
}

const pkg = (deps: Record<string, string>, extra: Record<string, unknown> = {}) =>
  JSON.stringify({ name: "fixture", dependencies: deps, ...extra });

function detect(args: string[]): { status: number | null; stdout: string; stderr: string } {
  if (!NODE) throw new Error("node is required to run detect-ai-chat.mjs");
  const r = spawnSync(NODE, [DETECTOR, ...args], {
    encoding: "utf8",
    env: { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: scratch },
  });
  return { status: r.status, stdout: r.stdout, stderr: r.stderr };
}

// Exactly one token line, exit 0.
function verdict(args: string[]): { yes: boolean; reason: string } {
  const r = detect(args);
  expect(r.status).toBe(0);
  const lines = r.stdout.split("\n").filter((l) => l !== "");
  expect(lines.length).toBe(1);
  // One token, no spaces: the reason is percent-encoded so a file name cannot add a second one.
  const m = lines[0].match(/^AI_CHAT_SCREEN=(yes|no) reason=(\S+)$/);
  expect(m).not.toBeNull();
  return { yes: m![1] === "yes", reason: m![2] };
}

describe("detect-ai-chat.mjs --dir", () => {
  test("next + ai is yes (dep:package.json)", () => {
    const d = fixture({ "package.json": pkg({ next: "16.0.0", ai: "7.0.0" }) });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "dep:package.json" });
  });

  test("react + @ai-sdk/react only is yes", () => {
    const d = fixture({ "package.json": pkg({ react: "19.0.0", "@ai-sdk/react": "4.0.0" }) });
    expect(verdict(["--dir", d]).yes).toBe(true);
  });

  test("ai hoisted to the root, next in apps/web, is yes for the workspace package", () => {
    const d = fixture({
      "package.json": pkg({ ai: "7.0.0" }),
      "apps/web/package.json": pkg({ next: "16.0.0" }),
    });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "dep:apps/web/package.json" });
  });

  test("declared workspaces array is read (web/*)", () => {
    const d = fixture({
      "package.json": pkg({}, { workspaces: ["web/*"] }),
      "web/app/package.json": pkg({ next: "16.0.0", ai: "7.0.0" }),
    });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "dep:web/app/package.json" });
  });

  test("declared workspaces object {packages} is read", () => {
    const d = fixture({
      "package.json": pkg({}, { workspaces: { packages: ["web/*"] } }),
      "web/app/package.json": pkg({ react: "19.0.0", "@ai-sdk/react": "4.0.0" }),
    });
    expect(verdict(["--dir", d]).yes).toBe(true);
  });

  test("pnpm-workspace.yaml packages list is read (web/*)", () => {
    const d = fixture({
      "package.json": pkg({}),
      "pnpm-workspace.yaml": "packages:\n  - 'web/*'\n  - \"tools\" # comment\nonlyBuiltDependencies:\n  - esbuild\n",
      "web/app/package.json": pkg({ next: "16.0.0", ai: "7.0.0" }),
    });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "dep:web/app/package.json" });
  });

  test("pnpm keys after `packages:` are not read as workspace patterns", () => {
    const d = fixture({
      "package.json": pkg({}),
      "pnpm-workspace.yaml": "packages:\n  - 'web/*'\nonlyBuiltDependencies:\n  - apps/*\n",
      "apps/x/package.json": pkg({ next: "16.0.0", ai: "7.0.0" }),
    });
    expect(verdict(["--dir", d]).yes).toBe(false);
  });

  test("a workspace pattern that leaves the root is ignored", () => {
    const d = fixture({
      "repo/package.json": pkg({}, { workspaces: ["../outside"] }),
      "outside/package.json": pkg({ next: "16.0.0", ai: "7.0.0" }),
    });
    expect(verdict(["--dir", join(d, "repo")])).toEqual({ yes: false, reason: "no-react-context" });
  });

  test("svelte + ai is no (no-react-context)", () => {
    const d = fixture({ "package.json": pkg({ svelte: "5.0.0", ai: "7.0.0", "@ai-sdk/svelte": "4.0.0" }) });
    expect(verdict(["--dir", d])).toEqual({ yes: false, reason: "no-react-context" });
  });

  test("react with `ai` only as a scripts key is no (JSON is parsed, never grepped)", () => {
    const d = fixture({
      "package.json": JSON.stringify({ dependencies: { react: "19.0.0" }, scripts: { ai: "echo ai" } }),
    });
    expect(verdict(["--dir", d])).toEqual({ yes: false, reason: "no-ai-sdk" });
  });

  test("a manifest without dependency keys is no", () => {
    const d = fixture({ "package.json": JSON.stringify({ name: "bare" }) });
    expect(verdict(["--dir", d]).yes).toBe(false);
  });

  test("an empty directory is no (no-manifest)", () => {
    const d = fixture({});
    expect(verdict(["--dir", d])).toEqual({ yes: false, reason: "no-manifest" });
  });

  test("a malformed root manifest over-routes to yes", () => {
    const d = fixture({ "package.json": "{ not json" });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "unreadable:package.json" });
  });

  test("a malformed workspace manifest over-routes to yes", () => {
    const d = fixture({
      "package.json": pkg({ react: "19.0.0" }),
      "apps/web/package.json": "{",
    });
    expect(verdict(["--dir", d])).toEqual({ yes: true, reason: "unreadable:apps/web/package.json" });
  });
});

describe("detect-ai-chat.mjs --files-from", () => {
  function listFile(root: string, paths: string[]): string {
    const p = join(root, ".changed.txt");
    writeFileSync(p, paths.join("\n") + (paths.length ? "\n" : ""));
    return p;
  }

  test("a .tsx importing @ai-sdk/react (path with a space) is yes ai-sdk-ui", () => {
    const d = fixture({
      "app/chat page/chat.tsx": 'import { useChat } from "@ai-sdk/react";\nexport default function C() { return null; }\n',
    });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["app/chat page/chat.tsx"])]);
    expect(v).toEqual({ yes: true, reason: "ai-sdk-ui:app/chat%20page/chat.tsx" });
  });

  test("a file name carrying a fake token is encoded into one reason", () => {
    const d = fixture({
      "app/a AI_CHAT_SCREEN=no.tsx": 'import { useChat } from "@ai-sdk/react";\n',
    });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["app/a AI_CHAT_SCREEN=no.tsx"])]);
    expect(v).toEqual({ yes: true, reason: "ai-sdk-ui:app/a%20AI_CHAT_SCREEN%3Dno.tsx" });
  });

  test("a changed path that leaves the root is not read and answers yes", () => {
    const d = fixture({ "package.json": pkg({}) });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["../outside.ts"])]);
    expect(v).toEqual({ yes: true, reason: "unreadable:../outside.ts" });
  });

  test("a changed symlink is not followed and answers yes", () => {
    const d = fixture({ "package.json": pkg({}), "real.txt": "plain\n" });
    mkdirSync(join(d, "app"), { recursive: true });
    symlinkSync(join(d, "real.txt"), join(d, "app/link.ts"));
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["app/link.ts"])]);
    expect(v).toEqual({ yes: true, reason: "unreadable:app/link.ts" });
  });

  test("a changed file over the size cap is not read and answers yes", () => {
    const d = fixture({ "package.json": pkg({}), "app/big.ts": "x".repeat(1024 * 1024 + 1) });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["app/big.ts"])]);
    expect(v).toEqual({ yes: true, reason: "unreadable:app/big.ts" });
  });

  test("a changed ai-elements component file with no matching import is yes", () => {
    const d = fixture({ "components/ai-elements/message.tsx": "export function Message() { return null; }\n" });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["components/ai-elements/message.tsx"])]);
    expect(v.yes).toBe(true);
    expect(v.reason.startsWith("ai-sdk-ui:")).toBe(true);
  });

  test("a hand-rolled EventSource stream in a .ts hook is yes stream-ui", () => {
    const d = fixture({ "hooks/use-chat-stream.ts": "export const s = () => new EventSource('/api/chat');\n" });
    const v = verdict(["--files-from", listFile(d, ["hooks/use-chat-stream.ts"]), "--dir", d]);
    expect(v).toEqual({ yes: true, reason: "stream-ui:hooks/use-chat-stream.ts" });
  });

  test("a deleted path plus a markdown file mentioning useChat is no", () => {
    const d = fixture({ "docs/notes.md": "We call useChat( here.\n" });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["gone/chat.tsx", "docs/notes.md"])]);
    expect(v).toEqual({ yes: false, reason: "no-match" });
  });

  test("an empty list is no (no-files)", () => {
    const d = fixture({});
    expect(verdict(["--dir", d, "--files-from", listFile(d, [])])).toEqual({ yes: false, reason: "no-files" });
  });

  test("an unreadable list file over-routes to yes", () => {
    const d = fixture({});
    const v = verdict(["--dir", d, "--files-from", join(d, "missing-list.txt")]);
    expect(v.yes).toBe(true);
    expect(v.reason.startsWith("unreadable:")).toBe(true);
  });

  test("a plain child component in a React + AI SDK project is yes ai-sdk-project-ui", () => {
    const d = fixture({
      "package.json": pkg({ next: "16.0.0", ai: "7.0.0" }),
      "components/message-list.tsx": "export function MessageList({ status }: { status: string }) { return null; }\n",
    });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["components/message-list.tsx"])]);
    expect(v).toEqual({ yes: true, reason: "ai-sdk-project-ui:components/message-list.tsx" });
  });

  test("the same plain change in a project without the AI SDK is no", () => {
    const d = fixture({
      "package.json": pkg({ next: "16.0.0" }),
      "components/message-list.tsx": "export function MessageList() { return null; }\n",
    });
    const v = verdict(["--dir", d, "--files-from", listFile(d, ["components/message-list.tsx"])]);
    expect(v.yes).toBe(false);
  });
});

describe("detect-ai-chat.mjs usage", () => {
  for (const args of [[], ["--bogus"], ["--dir"], ["--files-from"]]) {
    test(`exit 2, usage on stderr, no token for ${JSON.stringify(args)}`, () => {
      const r = detect(args);
      expect(r.status).toBe(2);
      expect(r.stdout).not.toContain("AI_CHAT_SCREEN=");
      expect(r.stderr).toContain("usage:");
    });
  }
});

// ---------------------------------------------------------------------------------------------
// 2. No API key / no gateway setup advice
// ---------------------------------------------------------------------------------------------

// The only lines allowed to mention a gateway: reviewed prohibition sentences, compared exactly
// (trimmed). Rewording one fails this suite on purpose.
const GATEWAY_LINE_ALLOWLIST = [
  "- Never add an AI Gateway key or any other API key, and never carry over upstream advice to set up a gateway.",
];

function walk(dir: string): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir)) {
    const abs = join(dir, name);
    if (statSync(abs).isDirectory()) out.push(...walk(abs));
    else out.push(abs);
  }
  return out;
}

type Doc = { path: string; text: string };

function shippedDocs(): Doc[] {
  const files = [...walk(SKILL_DIR), REVIEW_REF, CURSOR_STUB];
  const docs = files.map((p) => ({ path: relative(PLUGIN_ROOT, p), text: read(p) }));
  // The wiring this feature adds to shared files: the plan table row and the review section.
  const row = read(DISCOVERY_REF).split("\n").filter((l) => l.endsWith("| `soleur:ai-elements` |"));
  docs.push({ path: "skills/plan/references/plan-community-discovery.md#ai-elements-row", text: row.join("\n") });
  const review = sectionAfter(read(REVIEW_SKILL), "### AI Chat Screen Progress Check", /^#{1,3} /) ?? "";
  docs.push({ path: "skills/review/SKILL.md#ai-chat-screen-progress-check", text: review });
  return docs;
}

// Shapes of key or gateway setup advice beyond the literal words: env-var names ending in
// KEY/TOKEN/SECRET, the Vercel OIDC login path, and a provider-prefixed string model id (which
// the AI SDK routes through the AI Gateway and so needs a gateway key).
const KEY_SHAPES: [RegExp, string][] = [
  [/\b[A-Z][A-Z0-9_]*_(API_KEY|KEY|TOKEN|SECRET)\b/, "names a key/token/secret variable"],
  [/AI_GATEWAY/, "names AI_GATEWAY"],
  [/vercel\s+env\s+pull|\bOIDC\b/i, "gives Vercel credential setup"],
  [/\bmodel\s*:\s*["'][a-z0-9-]+\/[^"']+["']/, "uses a gateway-routed string model id"],
  [/\b(api|openai|anthropic|provider|gateway)[ _-]?keys?\b/i, "mentions a provider key"],
];

function noKeyViolations(docs: Doc[], allowlist: string[]): string[] {
  const v: string[] = [];
  if (docs.filter((d) => d.path.startsWith("skills/ai-elements/")).length < 2) {
    v.push("floor: the skills/ai-elements walk returned fewer than 2 files");
  }
  for (const d of docs) {
    d.text.split("\n").forEach((raw, i) => {
      const at = `${d.path}:${i + 1}`;
      // Strip invisible format characters so "gate\u200bway" cannot slip past.
      const line = raw.replace(/\p{Cf}/gu, "");
      const allowed = allowlist.includes(line.trim());
      for (const [re, what] of KEY_SHAPES) if (!allowed && re.test(line)) v.push(`${at}: ${what}`);
      if (/gateway/i.test(line) && !allowed) {
        v.push(`${at}: gateway line outside the reviewed allowlist`);
      }
    });
  }
  return v;
}

describe("no API key or gateway setup in the shipped guidance", () => {
  const docs = shippedDocs();

  test("shipped tree passes", () => {
    expect(noKeyViolations(docs, GATEWAY_LINE_ALLOWLIST)).toEqual([]);
  });

  test("the allowlisted prohibition actually appears in SKILL.md (allowlist is load-bearing)", () => {
    const skill = read(SKILL_MD).split("\n").map((l) => l.trim());
    for (const line of GATEWAY_LINE_ALLOWLIST) expect(skill).toContain(line);
    expect(noKeyViolations(docs, []).length).toBeGreaterThan(0);
  });

  const withSkillLine = (extra: string): Doc[] =>
    docs.map((d) => (d.path === "skills/ai-elements/SKILL.md" ? { ...d, text: `${d.text}\n${extra}\n` } : d));

  const mutations: [string, () => Doc[]][] = [
    ["key setup line appended to SKILL.md", () => withSkillLine("Add AI_GATEWAY_API_KEY to .env.local")],
    ["walker returns zero files", () => docs.filter((d) => !d.path.startsWith("skills/ai-elements/"))],
    [
      "second member: a new reference recommends the gateway",
      () => [...docs, { path: "skills/ai-elements/references/setup.md", text: "We recommend the AI Gateway.\n" }],
    ],
    [
      "provider key line in the review reference",
      () =>
        docs.map((d) =>
          d.path.endsWith("ai-chat-progress-check.md") ? { ...d, text: `${d.text}\nOPENAI_API_KEY=sk-test\n` } : d,
        ),
    ],
    ["allowlisted prohibition reworded into advice", () => withSkillLine("Set up the gateway if you like.")],
    ["key phrase with no variable name", () => withSkillLine("Paste your OpenAI key into .env.local.")],
    ["non-API_KEY variable", () => withSkillLine("Set ANTHROPIC_AUTH_TOKEN before starting.")],
    ["Vercel credential pull", () => withSkillLine("Run vercel env pull to fetch credentials.")],
    ["gateway-routed string model id", () => withSkillLine('const result = streamText({ model: "openai/gpt-5", messages });')],
    ["zero-width character inside gateway", () => withSkillLine("Use the AI gate\u200bway for routing.")],
    [
      "plan table row starts recommending a key",
      () => docs.map((d) => (d.path.endsWith("#ai-elements-row") ? { ...d, text: `${d.text} Add OPENAI_KEY.` } : d)),
    ],
  ];
  for (const [name, mutate] of mutations) {
    test(`mutation reds: ${name}`, () => {
      expect(noKeyViolations(mutate(), GATEWAY_LINE_ALLOWLIST).length).toBeGreaterThan(0);
    });
  }
});

// ---------------------------------------------------------------------------------------------
// 3a. Review wiring: "AI Chat Screen Progress Check"
// ---------------------------------------------------------------------------------------------

const REVIEW_HEADING = "### AI Chat Screen Progress Check";
// The exact call: rooted at the repo top level (the review change list holds repo-relative paths) and
// reading the change list by a path each Bash call can recompute (shell variables do not survive
// between calls).
const REVIEW_CALL =
  'node "${CLAUDE_PLUGIN_ROOT}/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir "$(git rev-parse --show-toplevel)" --files-from "$(git rev-parse --git-dir)/review-changed.txt"';
const REQUIRED_STATES = [
  "### Submitted",
  "### Mid-reply (after the first token)",
  "### Stalled stream",
  "### Tool running",
  "### Tool waiting for approval",
  "### Tool error",
  "### Stopped by the user",
  "### Error and retry",
  "### Dropped stream",
];

function sectionAfter(text: string, heading: string, stopRe: RegExp): string | null {
  const lines = text.split("\n");
  const at = lines.findIndex((l) => l === heading);
  if (at === -1) return null;
  const rest = lines.slice(at + 1);
  const end = rest.findIndex((l) => stopRe.test(l));
  return (end === -1 ? rest : rest.slice(0, end)).join("\n");
}

function reviewWiringViolations(review: string, reference: string | null): string[] {
  const v: string[] = [];
  const open = review.indexOf("<conditional_agents>");
  const close = review.indexOf("</conditional_agents>");
  if (open === -1 || close === -1 || close < open) return ["review: no <conditional_agents> block"];
  const block = review.slice(open, close);
  const body = sectionAfter(block, REVIEW_HEADING, /^#{1,3} /);
  if (body === null) return [`review: no "${REVIEW_HEADING}" line inside <conditional_agents>`];
  if (!body.includes(REVIEW_CALL)) {
    v.push("review: section does not run the detector over review-changed.txt");
  }
  if (!body.includes("prints no token line")) v.push("review: section lacks the missing-token clause");
  if (!body.includes("](${CLAUDE_PLUGIN_ROOT}/skills/review/references/ai-chat-progress-check.md)")) {
    v.push("review: section does not link the reference");
  }
  if (reference === null) return [...v, "reference: file missing"];
  const firstBodyLine = reference.split("\n").find((l) => l.trim() !== "" && !l.startsWith("#")) ?? "";
  if (!firstBodyLine.includes("N/A")) v.push("reference: first line is not the N/A exit");
  for (const h of REQUIRED_STATES) {
    if (!reference.split("\n").includes(h)) v.push(`reference: missing state "${h}"`);
  }
  const midReply = sectionAfter(reference, "### Mid-reply (after the first token)", /^#{1,3} /);
  if (midReply === null || !midReply.includes('status === "ready"')) {
    v.push("reference: mid-reply section lost its load-bearing clause");
  }
  return v;
}

describe("review runs the AI chat progress check", () => {
  const review = read(REVIEW_SKILL);
  const reference = existsSync(REVIEW_REF) ? read(REVIEW_REF) : null;

  test("shipped tree passes", () => {
    expect(reviewWiringViolations(review, reference)).toEqual([]);
  });

  const mutations: [string, () => [string, string | null]][] = [
    ["heading deleted", () => [review.replace(`${REVIEW_HEADING}\n`, ""), reference]],
    [
      "section moved below </conditional_agents>",
      () => {
        const start = review.indexOf(REVIEW_HEADING);
        const end = review.indexOf("</conditional_agents>");
        const section = review.slice(start, end);
        const without = review.slice(0, start) + review.slice(end);
        return [without.replace("</conditional_agents>", `</conditional_agents>\n\n${section}`), reference];
      },
    ],
    ["detector call dropped", () => [review.replace(REVIEW_CALL, "node detect-ai-chat.mjs"), reference]],
    ["detector run from the cwd instead of the repo root", () => [review.replace('--dir "$(git rev-parse --show-toplevel)"', "--dir ."), reference]],
    // Mutated inside this section only: other review blocks read the same change list.
    ["change list read from a shell variable set in an earlier call", () => {
      const at = review.indexOf("### AI Chat Screen Progress Check");
      const mutated = review.slice(0, at) + review.slice(at).replace('"$(git rev-parse --git-dir)/review-changed.txt"', '"$REVIEW_TMP/review-changed.txt"');
      return [mutated, reference];
    }],
    ["missing-token clause dropped", () => [review.replace("prints no token line", "prints nothing"), reference]],
    ["reference drops the mid-reply state", () => [review, reference!.replace("### Mid-reply (after the first token)\n", "")]],
    [
      "mid-reply body gutted",
      () => {
        const m = sectionAfter(reference!, "### Mid-reply (after the first token)", /^#{1,3} /)!;
        return [review, reference!.replace(m, "\nTBD.\n")];
      },
    ],
    ["reference file missing", () => [review, null]],
  ];
  for (const [name, mutate] of mutations) {
    test(`mutation reds: ${name}`, () => {
      const [r, ref] = mutate();
      expect(reviewWiringViolations(r, ref).length).toBeGreaterThan(0);
    });
  }
});

// ---------------------------------------------------------------------------------------------
// 3b. Plan and work wiring: the shared built-in stack-skills table
// ---------------------------------------------------------------------------------------------

const PLAN_HEADING = "### 1.5. Stack Skills and Community Discovery";
// Byte-identical across the stack-skill branches, so the merge does not conflict on it.
const PLAN_POINTER =
  "**Read `${CLAUDE_PLUGIN_ROOT}/skills/plan/references/plan-community-discovery.md` now**: its stack-skills step always runs; its soleur:engineering:discovery:agent-finder steps only for uncovered stacks.";
const BUILTIN_HEADING = "## Built-in stack skills (always runs)";
const ROW_DETECTOR =
  '`node "<plugin-root>/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir "$(git rev-parse --show-toplevel)"`';
const FIRST_TASK = "Load skill soleur:ai-elements before writing any chat or agent UI.";
const WORK_LINK = "Review any references or links provided in the plan; load its `## Stack Skills`";

function planWiringViolations(plan: string, discovery: string, work: string): string[] {
  const v: string[] = [];
  if (!plan.split("\n").includes(PLAN_HEADING)) v.push("plan: 1.5 heading missing");
  if (/^### 1\.5\..*\(Conditional\)/m.test(plan)) v.push("plan: 1.5 heading still says Conditional");
  const section = sectionAfter(plan, PLAN_HEADING, /^#{1,3} /) ?? "";
  if (!section.split("\n").includes(PLAN_POINTER)) v.push("plan: 1.5 does not read the stack-skills table on every run");
  const builtin = sectionAfter(discovery, BUILTIN_HEADING, /^## /);
  if (builtin === null) return [...v, "discovery: built-in stack-skills section missing"];
  const row = builtin.split("\n").find((l) => l.startsWith("| ") && l.endsWith("| `soleur:ai-elements` |")) ?? "";
  if (!row) v.push("discovery: no soleur:ai-elements row");
  else {
    if (!row.includes(ROW_DETECTOR)) v.push("discovery: row does not run the detector at the repo root");
    if (!row.includes(FIRST_TASK)) v.push("discovery: row drops the first-task sentence");
  }
  if (/skip this phase entirely/.test(discovery)) v.push("discovery: skip condition still skips the built-in step");
  if (!work.includes(WORK_LINK)) v.push("work: does not load the plan's Stack Skills");
  return v;
}

describe("plan and work route AI chat screens to the skill", () => {
  const plan = read(PLAN_SKILL);
  const discovery = read(DISCOVERY_REF);
  const work = read(WORK_SKILL);

  test("shipped tree passes", () => {
    expect(planWiringViolations(plan, discovery, work)).toEqual([]);
  });

  const row = discovery.split("\n").find((l) => l.endsWith("| `soleur:ai-elements` |")) ?? "";
  const mutations: [string, () => [string, string, string]][] = [
    ["pointer reverted to the repo-relative form", () => [plan.replace(PLAN_POINTER, PLAN_POINTER.replace("${CLAUDE_PLUGIN_ROOT}/", "plugins/soleur/")), discovery, work]],
    ["pointer no longer always runs", () => [plan.replace("its stack-skills step always runs; ", ""), discovery, work]],
    ["heading reverted to (Conditional)", () => [plan.replace(PLAN_HEADING, "### 1.5. Community Discovery Check (Conditional)"), discovery, work]],
    ["built-in section dropped", () => [plan, discovery.replace(BUILTIN_HEADING, "## Built-in stack skills"), work]],
    ["ai-elements row removed", () => [plan, discovery.replace(row + "\n", ""), work]],
    ["row names a different skill", () => [plan, discovery.replace("| `soleur:ai-elements` |", "| `soleur:frontend-design` |"), work]],
    ["row runs the detector from the cwd", () => [plan, discovery.replace('--dir "$(git rev-parse --show-toplevel)"`', "--dir .`"), work]],
    ["row drops the first-task sentence", () => [plan, discovery.replace(FIRST_TASK, "Consider the skill."), work]],
    ["skip condition skips the whole phase again", () => [plan, discovery.replace(/\*\*Skip condition[^\n]*/, "**Skip condition:** If no uncovered stacks are detected, skip this phase entirely with no output."), work]],
    ["work no longer loads Stack Skills", () => [plan, discovery, work.replace(WORK_LINK, "Review any references or links provided in the plan")]],
  ];
  for (const [name, mutate] of mutations) {
    test(`mutation reds: ${name}`, () => {
      const [p, d, w] = mutate();
      expect(planWiringViolations(p, d, w).length).toBeGreaterThan(0);
    });
  }
});

// ---------------------------------------------------------------------------------------------
// 4. Skill content
// ---------------------------------------------------------------------------------------------

describe("soleur:ai-elements SKILL.md content", () => {
  const skill = existsSync(SKILL_MD) ? read(SKILL_MD) : "";

  test("frontmatter names the skill and routes in the third person", () => {
    expect(skill).toMatch(/^---\nname: ai-elements\ndescription: "This skill should be used when /);
  });

  test("links its detector script", () => {
    expect(skill).toContain("[detect-ai-chat.mjs](./scripts/detect-ai-chat.mjs)");
  });

  for (const component of ["`Reasoning`", "`Shimmer`", "`ChainOfThought`", "`Tool`", "`Queue`"]) {
    test(`progress contract names ${component}`, () => {
      const section = sectionAfter(skill, "## Progress contract", /^## /) ?? "";
      expect(section).toContain(component);
    });
  }

  test("documents the verified Mastra path", () => {
    const section = sectionAfter(skill, "## Streaming from another framework", /^## /) ?? "";
    expect(section).toContain("handleChatStream");
    expect(section).toContain("createUIMessageStreamResponse");
    expect(section).toContain("sendReasoning: true");
  });

  test("UI SDK is recommended with a pinned version and the shipped docs", () => {
    const section = sectionAfter(skill, "## Other interactive components", /^## /) ?? "";
    expect(section).toContain("@ui-sdk/react");
    expect(section).toMatch(/pin/i);
    expect(section).toContain("docs/llms.txt");
  });
});
