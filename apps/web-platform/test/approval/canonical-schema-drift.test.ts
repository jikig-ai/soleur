import { describe, expect, it, vi } from "vitest";
import { z } from "zod/v4";

// Phase 0.3 (#4672): the canonical field lists are CONFIRMED against each tool's real zod schema, not retyped.
// The tool builders are run with `tool()` stubbed to capture the zod shape each tool registers with the SDK;
// the shape's keys must equal the fixture's field list, and the real zod parse of a full sample must agree
// with the canonical object field-for-field (so a new field or a changed default in a tool cannot slip past
// the hash).

const captured = vi.hoisted(() => ({ shapes: {} as Record<string, Record<string, unknown>> }));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: (name: string, description: string, shape: Record<string, unknown>, handler: unknown) => {
    captured.shapes[name] = shape;
    return { name, description, shape, handler };
  },
  createSdkMcpServer: vi.fn(),
}));
vi.mock("@/lib/supabase/tenant", () => ({ getFreshTenantClient: vi.fn() }));
vi.mock("@/server/observability", () => ({ reportSilentFallback: vi.fn(), warnSilentFallback: vi.fn() }));
vi.mock("@/server/email-triage/outbound", () => ({ sendCompliantOutbound: vi.fn() }));
vi.mock("@/server/github-app", () => ({ createPullRequest: vi.fn(), createIssue: vi.fn() }));
vi.mock("@/server/ci-tools", () => ({ readCiStatus: vi.fn(), readWorkflowLogs: vi.fn() }));
vi.mock("@/server/github-read-tools", () => ({
  readIssue: vi.fn(),
  readIssueComments: vi.fn(),
  readPullRequest: vi.fn(),
  listPullRequestComments: vi.fn(),
}));
vi.mock("@/server/trigger-workflow", () => ({ triggerWorkflow: vi.fn() }));
vi.mock("@/server/push-branch", () => ({ pushBranch: vi.fn() }));
vi.mock("@/server/resolve-bash-autonomous", () => ({ resolveBashAutonomous: vi.fn() }));
vi.mock("@/server/set-bash-autonomous", () => ({ setBashAutonomous: vi.fn() }));

import { buildEmailTriageTools } from "@/server/email-triage-tools";
import { buildGithubTools } from "@/server/github-tools";
import { buildKbShareTools } from "@/server/kb-share-tools";
import { buildWorkspaceSettingsTools } from "@/server/workspace-settings-tools";
import {
  ApprovalCanonicalError,
  TOOL_INPUT_CAPS,
  WORKFLOW_INPUTS_MAX_KEYS,
  __test_only__,
  canonicalizeAction,
  computeActionHashWithKey,
  overCapField,
} from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { ExecutionGrants } from "@/server/approval/grants";
import { buildWebPullRequestTool } from "@/server/web-pull-request-tool";
import { buildWebMergeTool } from "@/server/github-merge";
import { CONVERSATION_ID, FIELD_LISTS, SAMPLES, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

buildEmailTriageTools({ userId: USER_ID });
buildGithubTools({
  installationId: 1,
  owner: "example-org",
  repo: "example-repo",
  defaultBranch: "main",
  workspacePath: "/nonexistent/workspace",
  sessionSignal: new AbortController().signal,
  workflowRateLimiter: {} as never,
  grants: new ExecutionGrants(),
});
buildKbShareTools({ serviceClient: {} as never, userId: USER_ID, kbRoot: "/nonexistent/kb-root", baseUrl: "https://example.test", grants: new ExecutionGrants() });
buildWorkspaceSettingsTools({ userId: USER_ID, grants: new ExecutionGrants() });

// #14893: the web runner's own builder of the same tool. It registers under the same name, so its shape is kept apart.
const legacyPrShape = captured.shapes.create_pull_request;
const webOpts = {
  installationId: 1,
  owner: "example-org",
  repo: "example-repo",
  defaultBranch: "main",
  grants: new ExecutionGrants(),
  userId: "drift-user",
  workspaceId: "00000000-0000-4000-8000-000000000001",
  conversationId: "drift-conversation",
  checkRepo: async () => ({ verdict: "current" as const }),
};
buildWebPullRequestTool(webOpts);
buildWebMergeTool({ ...webOpts, countMembers: async () => 1, onResult: () => undefined });
const webPrShape = captured.shapes.create_pull_request as z.ZodRawShape;
captured.shapes.create_pull_request = legacyPrShape;

const SHORT = (fq: string) => fq.replace("mcp__soleur_platform__", "");

describe("canonical field lists match the real tool schemas", () => {
  for (const tool of Object.keys(FIELD_LISTS)) {
    describe(tool, () => {
      const shape = captured.shapes[SHORT(tool)];

      it("the tool registers a zod shape", () => {
        expect(shape, `tool ${SHORT(tool)} not captured`).toBeTruthy();
      });

      it("the shape keys are exactly the fixture's input field list", () => {
        expect(Object.keys(shape ?? {}).sort()).toEqual([...FIELD_LISTS[tool].input].sort());
      });

      it("the real zod parse of the full sample equals the canonical input fields (defaults included)", () => {
        const parsed = z.object(shape as z.ZodRawShape).parse(SAMPLES[tool].input) as Record<string, unknown>;
        const fields = canonicalizeAction(tool, SAMPLES[tool].input, SAMPLES[tool].server).fields as Record<string, unknown>;
        const inputPart = Object.fromEntries(Object.entries(fields).filter(([k]) => FIELD_LISTS[tool].input.includes(k)));
        const clean = Object.fromEntries(Object.entries(parsed).filter(([, v]) => v !== undefined));
        expect(inputPart).toEqual(clean);
      });

      it("the zod defaults the handler applies are the ones the fixture records", () => {
        const minimal = structuredClone(SAMPLES[tool].input);
        for (const k of Object.keys(FIELD_LISTS[tool].defaults)) delete minimal[k];
        const parsed = z.object(shape as z.ZodRawShape).parse(minimal) as Record<string, unknown>;
        for (const [k, v] of Object.entries(FIELD_LISTS[tool].defaults)) expect(parsed[k], `default ${k}`).toEqual(v);
      });
    });
  }
});

// ---------------------------------------------------------------------------------------------------------------------
// #11534 Guard 2: every model-supplied free-text or record field has an upper bound, and the tool schema and the canonical
// spec have the same one. The fields come from the REGISTERED shapes, never from a hand-written list.
// ---------------------------------------------------------------------------------------------------------------------

interface Walked {
  /** Every top-level key visited. */
  keys: string[];
  /** Dotted path -> maximum length; `null` is an unbounded string. */
  strings: Record<string, number | null>;
  records: string[];
  /** A node type the walk does not know: it cannot say whether the field is bounded. */
  unknown: string[];
}

interface Node {
  def: { type: string; innerType?: Node; shape?: Record<string, Node>; catchall?: unknown };
  format?: string | null;
  maxLength?: number | null;
}

/** Bounded by their type. A uuid is a string with a fixed length; `.regex()` sets a format too, so exactly `uuid` is exempt. */
const BOUNDED = new Set(["number", "boolean", "enum", "literal"]);

function walk(shape: Record<string, unknown>): Walked {
  const out: Walked = { keys: Object.keys(shape), strings: {}, records: [], unknown: [] };
  const visit = (path: string, start: Node) => {
    let n = start;
    while ((n.def.type === "optional" || n.def.type === "default") && n.def.innerType) n = n.def.innerType;
    if (n.def.type === "string") {
      if (n.format !== "uuid") out.strings[path] = n.maxLength ?? null;
    } else if (n.def.type === "object" && n.def.shape) {
      // A catchall takes keys the shape does not name, so nothing here can bound them.
      if (isOpen(n.def)) out.unknown.push(path);
      for (const [k, v] of Object.entries(n.def.shape)) visit(`${path}.${k}`, v);
    } else if (n.def.type === "record") out.records.push(path);
    else if (!BOUNDED.has(n.def.type)) out.unknown.push(path);
  };
  for (const [k, v] of Object.entries(shape)) visit(k, v as Node);
  return out;
}

/** Whether an object takes keys its shape does not name (a strict object has a `never` catchall and does not). */
const isOpen = (def: Node["def"]): boolean => def.catchall !== undefined && (def.catchall as Node).def.type !== "never";

/** The canonical side: the walk of a spec's input object, whose own catchall is reported as `*`. */
function walkSpec(input: unknown): Walked {
  const def = (input as Node).def;
  const w = walk(def.shape ?? {});
  if (isOpen(def)) w.unknown.push("*");
  return w;
}

const COMPLIANCE_CAPS = {
  postalAddress: 4000,
  optOut: 4000,
  ftcDisclosure: 4000,
  "art14.identity": 4000,
  "art14.purpose": 4000,
  "art14.legalBasis": 4000,
  "art14.dataSource": 4000,
  "art14.retention": 4000,
  "art14.rights": 4000,
};
/** The caps as literals: a changed value in TOOL_INPUT_CAPS must fail here, not move both sides together. */
const PINNED: Record<string, Record<string, number>> = {
  [TOOLS.emailSend]: { to: 320, subject: 200, body: 4000, replyTo: 320, ...COMPLIANCE_CAPS },
  [TOOLS.emailReply]: { subject: 200, body: 4000, ...COMPLIANCE_CAPS },
  [TOOLS.emailSuppress]: { recipient: 320 },
  [TOOLS.pushBranch]: { branch: 255 },
  [TOOLS.createPr]: { head: 255, base: 255, title: 256, body: 65536 },
  [TOOLS.mergePr]: {},
  [TOOLS.triggerWorkflow]: { ref: 255, inputs: 65535 },
  [TOOLS.kbShareCreate]: { documentPath: 1024 },
  [TOOLS.setAutonomous]: {},
};

describe("the web pull request tool against the shared spec (#14893)", () => {
  it("is another shape with the same fields and the same caps", () => {
    expect(webPrShape).not.toBe(legacyPrShape);
    expect(Object.keys(webPrShape).sort()).toEqual([...FIELD_LISTS[TOOLS.createPr].input].sort());
    const w = walk(webPrShape);
    expect(w.strings).toEqual(PINNED[TOOLS.createPr]);
    expect([w.records, w.unknown]).toEqual([[], []]);
  });

  it("a full sample parses to the canonical fields, and no default is filled in for a missing base", () => {
    const { input, server } = SAMPLES[TOOLS.createPr];
    const parsed = z.object(webPrShape).parse(input) as Record<string, unknown>;
    expect(canonicalizeAction(TOOLS.createPr, parsed, server)).toEqual(canonicalizeAction(TOOLS.createPr, input, server));
    const { base: _base, ...noBase } = input;
    expect(z.object(webPrShape).safeParse(noBase).success).toBe(false);
  });
});

const TOOL_NAMES = Object.keys(FIELD_LISTS);
const shapeOf = (tool: string) => captured.shapes[SHORT(tool)] as z.ZodRawShape;
const toolAccepts = (tool: string, input: unknown) => z.object(shapeOf(tool)).safeParse(input).success;
function canonicalAccepts(tool: string, input: unknown): boolean {
  try {
    canonicalizeAction(tool, input, SAMPLES[tool].server);
    return true;
  } catch (e) {
    if (e instanceof ApprovalCanonicalError && e.code === "invalid_input") return false;
    throw e;
  }
}
/** The tool's full sample with one (possibly dotted) field replaced. */
function withField(tool: string, path: string, value: unknown): Record<string, unknown> {
  const input = structuredClone(SAMPLES[tool].input);
  const [head, tail] = path.split(".");
  if (tail) (input[head] as Record<string, unknown>)[tail] = value;
  else input[head] = value;
  return input;
}
const CAPPED = TOOL_NAMES.flatMap((tool) =>
  Object.entries(PINNED[tool])
    .filter(([f]) => f !== "inputs")
    .map(([field, cap]) => [SHORT(tool), field, cap, tool] as const),
);
/** One entry whose JSON is exactly `len` UTF-16 units: {"k":"..."} costs 8. */
const inputsOfLength = (len: number) => ({ k: "v".repeat(len - 8) });
const inputsWithKeys = (n: number) => Object.fromEntries(Array.from({ length: n }, (_, i) => [`k${i}`, "v"]));

describe("input caps: every free-text field is bounded, the same way on both sides (Guard 2)", () => {
  it("the walk covers all nine tools and every top-level key of each, and knows every node type", () => {
    expect(TOOL_NAMES).toHaveLength(9);
    for (const tool of TOOL_NAMES) {
      const w = walk(shapeOf(tool));
      expect([...w.keys].sort(), tool).toEqual([...FIELD_LISTS[tool].input].sort());
      expect(w.unknown, tool).toEqual([]);
    }
  });

  it("every string field of every registered schema has the pinned cap, and every record is `inputs`", () => {
    for (const tool of TOOL_NAMES) {
      const w = walk(shapeOf(tool));
      const { inputs, ...strings } = PINNED[tool];
      expect(w.strings, tool).toEqual(strings);
      expect(w.records, tool).toEqual(inputs === undefined ? [] : ["inputs"]);
    }
  });

  it("every canonical spec has the same keys and the same pinned caps as the registered schema, and nothing the walk cannot bound", () => {
    expect(Object.keys(__test_only__.specInputs).sort()).toEqual([...TOOL_NAMES].sort());
    for (const tool of TOOL_NAMES) {
      const w = walkSpec(__test_only__.specInputs[tool]);
      const { inputs, ...strings } = PINNED[tool];
      expect([...w.keys].sort(), tool).toEqual([...FIELD_LISTS[tool].input].sort());
      expect(w.strings, tool).toEqual(strings);
      expect(w.records, tool).toEqual(inputs === undefined ? [] : ["inputs"]);
      expect(w.unknown, tool).toEqual([]);
    }
  });

  it("a catchall is reported, on a nested object and on a spec itself", () => {
    expect(walk({ a: z.object({}).catchall(z.string()), b: z.looseObject({}) }).unknown).toEqual(["a", "b"]);
    expect(walkSpec(z.looseObject({ a: z.string().max(5) })).unknown).toEqual(["*"]);
    expect(walkSpec(z.strictObject({ a: z.string().max(5) })).unknown).toEqual([]);
  });

  it("the workflow limit the refine cannot put in the schema is in the tool description, in the words of the refusal", () => {
    const inputs = shapeOf(TOOLS.triggerWorkflow).inputs as unknown as { description?: string };
    expect(inputs.description).toContain("25 entries or 65535 characters as JSON");
  });

  it("TOOL_INPUT_CAPS is exactly the pinned table", () => {
    expect(TOOL_INPUT_CAPS).toEqual(PINNED);
    expect(WORKFLOW_INPUTS_MAX_KEYS).toBe(25);
  });

  it("the walk reports an uncapped string, nested or after a capped one, a regex-only string and an unknown node", () => {
    const w = walk({
      a: z.string().max(5),
      b: z.string().optional(),
      c: z.object({ d: z.string().max(5), e: z.string().default("x") }).optional(),
      f: z.string().regex(/^x/),
      g: z.string().uuid(),
      h: z.array(z.string()),
    });
    expect(w.strings).toEqual({ a: 5, b: null, "c.d": 5, "c.e": null, f: null });
    expect(w.unknown).toEqual(["h"]);
  });

  it.each(CAPPED)("%s %s: %i characters are accepted unchanged by both sides, one more is refused by both", (_short, field, cap, tool) => {
    // Code points, not UTF-16 units: an emoji is one character.
    for (const ch of ["x", "\u{1F600}"]) {
      const at = withField(tool, field, ch.repeat(cap));
      expect(toolAccepts(tool, at)).toBe(true);
      expect(overCapField(tool, at)).toBeNull();
      const [head, tail] = field.split(".");
      const stored = canonicalizeAction(tool, at, SAMPLES[tool].server).fields[head];
      expect(tail ? (stored as Record<string, unknown>)[tail] : stored).toBe(ch.repeat(cap));
      const over = withField(tool, field, ch.repeat(cap + 1));
      expect(toolAccepts(tool, over)).toBe(false);
      expect(canonicalAccepts(tool, over)).toBe(false);
      expect(overCapField(tool, over)).toEqual({ field, limit: `${cap} characters` });
    }
  });

  it("workflow inputs: 25 keys and 65535 JSON characters are accepted by both sides, one more of either is refused by both", () => {
    const tool = TOOLS.triggerWorkflow;
    expect(JSON.stringify(inputsOfLength(65_535))).toHaveLength(65_535);
    for (const inputs of [{}, inputsWithKeys(25), inputsOfLength(65_535)]) {
      const input = withField(tool, "inputs", inputs);
      expect([toolAccepts(tool, input), canonicalAccepts(tool, input), overCapField(tool, input)]).toEqual([true, true, null]);
    }
    for (const inputs of [inputsWithKeys(26), inputsOfLength(65_536)]) {
      const input = withField(tool, "inputs", inputs);
      expect([toolAccepts(tool, input), canonicalAccepts(tool, input), overCapField(tool, input)]).toEqual([
        false,
        false,
        { field: "inputs", limit: "25 entries or 65535 characters as JSON" },
      ]);
    }
  });

  it("overCapField never throws: a value of the wrong type is left to the schema, a failed stringify is over the cap", () => {
    const own = JSON.parse('{"__proto__":{"x":"y"},"k":"v"}') as unknown;
    for (const v of [null, undefined, [], "text", 7, own]) {
      expect(overCapField(TOOLS.triggerWorkflow, { ...SAMPLES[TOOLS.triggerWorkflow].input, inputs: v })).toBeNull();
      expect(overCapField(TOOLS.emailSend, { ...SAMPLES[TOOLS.emailSend].input, art14: v })).toBeNull();
      expect(overCapField(TOOLS.createPr, { title: v })).toBeNull();
      expect(overCapField(TOOLS.createPr, v as never)).toBeNull();
    }
    const cyclic: Record<string, unknown> = {};
    cyclic.self = cyclic;
    expect(overCapField(TOOLS.triggerWorkflow, { inputs: cyclic })?.field).toBe("inputs");
    for (const tool of ["mcp__soleur_platform__credential_vend", "mcp__soleur_platform__create_issue", "constructor", ""]) {
      expect(overCapField(tool, { title: "x".repeat(100_000), body: "x".repeat(100_000) })).toBeNull();
    }
  });

  it("the action hash of every accepted sample is the one from before the caps", () => {
    const hashes = Object.fromEntries(
      TOOL_NAMES.map((t) => [
        SHORT(t),
        computeActionHashWithKey(
          { toolName: t, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: canonicalizeAction(t, SAMPLES[t].input, SAMPLES[t].server) },
          Buffer.alloc(32, 7),
        ),
      ]),
    );
    expect(hashes).toEqual({
      email_send: "a5c86ca7f1d8159131aecd497bf4d162fe87bdf6b59d253befab0c562984f2fc",
      email_reply: "93c7969337a38c31bbdf191f339d7b967169aab4cb2958cdf1876bdeed28c0d4",
      email_suppress: "fa57a460ebdf7e4a97b78814a3a52fd9dd6df9361f9913a09f9c912123fa8952",
      github_push_branch: "f5b8972c0ea9dfc9c0eada4901ce55f6ca31b1720e6cfdea360b21cd191b2a7f",
      create_pull_request: "6c9360623408c8c5c31ac3ef255ab43540fc67e9c306ec1a69b337cdefe90166",
      github_merge_pull_request: "e24fedcd1a19e1d0c2eaeef4296482ccbf1e7ea8d6753548d43a4de23100bbde",
      github_trigger_workflow: "668451aae33e24cd981d67e2d22600da5e249b8ae6d6e5334f55d8a598e3dd19", // #14595: now binds the commit of `ref`
      kb_share_create: "0eeba603a03fb6490867b3d2cc89de60de3e465d2f79e14509dca43731463cc7",
      workspace_set_autonomous: "c058e7b9937de778f42b228e6c2994c47b6ed3eea820050aa08662c9639ee7ce",
    });
  });

  it("a stored action over a cap (saved before the caps existed) still renders in full", () => {
    const action = canonicalizeAction(TOOLS.createPr, SAMPLES[TOOLS.createPr].input, SAMPLES[TOOLS.createPr].server);
    const title = "t".repeat(300);
    const view = renderApprovalView({ ...action, fields: { ...action.fields, title } });
    expect(view.fields.some((f) => f.value.includes(title))).toBe(true);
  });
});
