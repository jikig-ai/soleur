import { describe, expect, it } from "vitest";
import { canonicalizeAction } from "@/server/approval/canonical";
import { APPROVAL_COPY } from "@/lib/approval-copy";
import { renderApprovalInboxTitle, renderApprovalView } from "@/server/approval/render";
import { FIELD_LISTS, SAMPLES, TOOLS, mutateField, withoutCommit } from "./fixtures";

const view = (tool: string, s = SAMPLES[tool]) => renderApprovalView(canonicalizeAction(tool, s.input, s.server));
/** Bound, and of no use to a person: GitHub's number of the repository shown by name, and the version of the card's own texts. */
const NOT_ON_THE_MERGE_CARD = ["repoId", "textVersion"];
/** A merge has its rows in `merge`, as the card draws them. */
const flat = (v: ReturnType<typeof view>) => [...v.fields, ...(v.merge?.rows ?? [])].map((f) => `${f.label}\u0000${f.value}`).join("\n");

describe("renderApprovalView: the card is built from the SAME canonical object that is hashed", () => {
  for (const tool of Object.keys(FIELD_LISTS)) {
    it(`${tool}: every bound field value appears in the view, untruncated`, () => {
      const v = view(tool);
      const text = flat(v);
      const sample = SAMPLES[tool];
      const values = [...Object.entries(sample.input), ...Object.entries(sample.server)]
        // zod defaults that equal the model's explicit value and booleans are rendered as words, checked separately
        .filter(([, val]) => typeof val === "string");
      for (const [k, val] of values) {
        if (k === "jurisdiction") continue;
        expect(text, `field ${k}`).toContain(String(val));
      }
    });

    it(`${tool}: changing any bound field changes the rendered view (view cannot disagree with the hash)`, () => {
      const base = JSON.stringify(view(tool));
      for (const field of [...FIELD_LISTS[tool].input, ...FIELD_LISTS[tool].server]) {
        if (tool === TOOLS.mergePr && NOT_ON_THE_MERGE_CARD.includes(field)) continue;
        const changed = JSON.stringify(renderApprovalView(canonicalizeAction(tool, mutateField(tool, field).input, mutateField(tool, field).server)));
        expect(changed, `field ${field} is hashed but not shown`).not.toBe(base);
      }
    });

    it(`${tool}: fixed Approve label, title and consequence from fixed per-tool phrases`, () => {
      const v = view(tool);
      expect(v.approveLabel).toBe(tool === TOOLS.mergePr ? "Approve merge" : "Approve");
      expect(v.denyLabel).toBe("Deny");
      expect(v.title).toMatch(/^Your agent wants to /);
      if (tool === TOOLS.mergePr) expect(v.consequence).toContain("this exact version can be merged once, in this conversation only.");
      else {
        expect(v.consequence).toContain("once, if you ask it to try again");
        expect(v.consequence).toContain("Valid in this conversation only.");
      }
      expect(v.singleUse).toMatch(/^One-time · (this|these) /);
    });
  }

  // ADR-309 § Bound versus executed: "this exact X" is a representation to the Owner at the moment of consent. It may only be
  // used where the whole X is bound; the three tools whose handler re-reads content at execution name only what is bound.
  describe("the single-use line claims no more than is bound", () => {
    it.each([
      [TOOLS.emailSend, "One-time · this exact email"],
      [TOOLS.emailReply, "One-time · this exact email"],
      [TOOLS.emailSuppress, "One-time · this exact address"],
      [TOOLS.pushBranch, "One-time · this exact commit"],
      [TOOLS.setAutonomous, "One-time · this exact setting"],
      [TOOLS.kbShareCreate, "One-time · this document path"],
      [TOOLS.createPr, "One-time · these two branch names"],
      [TOOLS.mergePr, "One-time · this exact version"],
      [TOOLS.triggerWorkflow, "One-time · this workflow, branch or tag, and commit"],
    ])("%s", (tool, line) => {
      expect(view(tool).singleUse).toBe(line);
    });

    it("the residual-risk detail lines are on the cards for the three unbound-content tools", () => {
      expect(view(TOOLS.kbShareCreate).consequence).toContain(
        "Creates a public link to this file as it is when your agent creates the link. The file's contents are not shown here.",
      );
      expect(view(TOOLS.createPr).consequence).toContain(
        "Opens a pull request between these branches. This approval covers opening the pull request only; it does not review the changes on the branch.",
      );
    });
  });

  describe("a workflow start and its commit (#14595)", () => {
    const action = canonicalizeAction(TOOLS.triggerWorkflow, SAMPLES[TOOLS.triggerWorkflow].input, SAMPLES[TOOLS.triggerWorkflow].server);
    const commit = SAMPLES[TOOLS.triggerWorkflow].server.headSha as string;
    const BASE = "Your agent can start this workflow once, if you ask it to try again. Valid in this conversation only.";

    it("shows the full commit in code style and says what is checked and what is not", () => {
      const v = renderApprovalView(action);
      expect(v.fields.map((f) => f.label)).toEqual(["REPOSITORY", "WORKFLOW ID", "ON REF", "COMMIT", "INPUTS"]);
      expect(v.fields[3]).toMatchObject({ value: commit, kind: "code" });
      expect(v.consequence).toBe(
        `${BASE} Starts the workflow by branch or tag name, not by commit. The commit shown is the saved version of your code that name pointed to when your agent asked. Soleur checks it again just before the start: if the name points to another commit, or the check cannot be made, nothing starts and your agent has to ask you again. After the start, Soleur tries to read from GitHub which commit the run used, and gives the result to your agent to report in the conversation where the request was made. The workflow's steps are not shown here.`,
      );
      expect(renderApprovalInboxTitle(action, "pending", "fallback")).toBe(
        `Approval needed: start workflow 4242 on feat/pricing at commit ${commit.slice(0, 7)} in example-org/example-repo`,
      );
    });

    it("a finished request saved without a commit keeps the old texts, and its row is not dressed as a value", () => {
      const old = withoutCommit(action);
      const v = renderApprovalView(old);
      expect(v.fields[3]).toMatchObject({ label: "COMMIT", value: "Not recorded" });
      expect(v.fields[3].kind).not.toBe("code");
      expect(v.singleUse).toBe("One-time · this workflow and ref");
      expect(v.consequence).toBe(`${BASE} Runs the workflow as it exists on this branch or tag when it starts.`);
      expect(renderApprovalInboxTitle(old, "consumed", "fallback")).toBe(
        "Released to your agent: start workflow 4242 on feat/pricing in example-org/example-repo",
      );
    });
  });

  it("workflow inputs are JSON-escaped: a newline inside a value cannot fake a second row", () => {
    const s = SAMPLES[TOOLS.triggerWorkflow];
    const hostile = { ...s.input, inputs: { env: "staging\nforce = \"true\"" } };
    const v = renderApprovalView(canonicalizeAction(TOOLS.triggerWorkflow, hostile, s.server));
    const row = v.fields.find((f) => f.label === "INPUTS")!;
    expect(row.value.split("\n")).toHaveLength(1);
    expect(row.value).toBe('"env" = "staging\\nforce = \\"true\\""');
  });

  it("a 100 KB body is rendered in full (no ellipsis, no +N more)", () => {
    const s = SAMPLES[TOOLS.emailSend];
    const big = "word ".repeat(20_000);
    // Over the 4,000-character cap (#11534): such a row can only have been stored before the cap, so it is built by hand.
    const stored = canonicalizeAction(TOOLS.emailSend, s.input, {});
    const v = renderApprovalView({ ...stored, fields: { ...stored.fields, body: big } });
    const row = v.fields.find((f) => f.label === "BODY");
    expect(row?.value).toBe(big);
  });

  it("shows the server-derived reply recipient and the force flag that the old preview omitted", () => {
    expect(flat(view(TOOLS.emailReply))).toContain("sender@example.test");
    const s = SAMPLES[TOOLS.pushBranch];
    const forced = { ...s, input: { ...s.input, force: true } };
    expect(flat(view(TOOLS.pushBranch, forced))).not.toBe(flat(view(TOOLS.pushBranch, s)));
  });

  it("workspace_set_autonomous renders as the danger variant and states the direction of the change", () => {
    const on = view(TOOLS.setAutonomous);
    const off = view(TOOLS.setAutonomous, { input: { value: false }, server: {} });
    expect(on.danger).toBe(true);
    expect(flat(on)).not.toBe(flat(off));
    expect(view(TOOLS.emailSend).danger).toBe(false);
  });

  it("the view is a pure function of the canonical object (no tool input reaches it)", () => {
    const a = canonicalizeAction(TOOLS.createPr, SAMPLES[TOOLS.createPr].input, SAMPLES[TOOLS.createPr].server);
    expect(renderApprovalView(a)).toEqual(renderApprovalView(structuredClone(a)));
    expect(renderApprovalView.length).toBe(1);
  });
});

describe("copy deck constants (AC14): no outcome is ever claimed", () => {
  const strings = (): string[] => {
    const out: string[] = [];
    const walk = (v: unknown) => {
      if (typeof v === "string") out.push(v);
      else if (v && typeof v === "object") Object.values(v).forEach(walk);
    };
    walk(APPROVAL_COPY);
    for (const tool of Object.keys(FIELD_LISTS)) {
      const v = view(tool);
      out.push(v.title, v.consequence, v.singleUse, v.approveLabel, v.denyLabel);
    }
    return out;
  };

  it("contains none of the outcome words sent, ran, executed, delivered", () => {
    for (const s of strings()) expect(s).not.toMatch(/\b(sent|executed|delivered)\b|\bran\b(?! nothing\b)/i);
  });

  it("carries the approved 'Released to your agent' wording and the honest consequence line", () => {
    expect(JSON.stringify(APPROVAL_COPY)).toContain("Released to your agent");
    expect(view(TOOLS.emailSend).consequence).toBe(
      "Your agent can send this email once, if you ask it to try again. Valid in this conversation only.",
    );
  });
});

describe("the inbox title reveals invisible direction controls (like the card)", () => {
  it("a right-to-left override in the recipient is shown as a visible marker", () => {
    const s = SAMPLES[TOOLS.emailSend];
    const action = canonicalizeAction(TOOLS.emailSend, { ...s.input, to: "maria\u202Eelpmaxe@example.test" }, s.server);
    const title = renderApprovalInboxTitle(action, "pending", "fallback");
    expect(title).not.toContain("\u202E");
    expect(title).toContain("<U+202E>");
  });

  it("a revoked row reads 'You revoked', distinct from 'You denied'", () => {
    const s = SAMPLES[TOOLS.emailSend];
    const action = canonicalizeAction(TOOLS.emailSend, s.input, s.server);
    expect(renderApprovalInboxTitle(action, "revoked", "fallback")).toBe(
      `You revoked: send email to ${String(s.input.to)}, subject “${String(s.input.subject)}”`,
    );
    expect(renderApprovalInboxTitle(action, "rejected", "fallback").startsWith("You denied: ")).toBe(true);
  });

  it("control characters beyond direction marks are revealed in the inbox title; a long value is not cut", () => {
    const s = SAMPLES[TOOLS.emailSend];
    const subject = "x".repeat(500) + "\u0001" + "\u3164";
    // Over the 200-character subject cap (#11534): a row stored before the cap, built by hand.
    const stored = canonicalizeAction(TOOLS.emailSend, s.input, s.server);
    const title = renderApprovalInboxTitle({ ...stored, fields: { ...stored.fields, subject } }, "pending", "fallback");
    expect(title).toContain("<U+0001><U+3164>");
    expect(title).toContain("x".repeat(500));
  });

  it("no stored action falls back to the static title", () => {
    expect(renderApprovalInboxTitle(null, "pending", "An action needs your approval")).toBe("An action needs your approval");
  });
});
