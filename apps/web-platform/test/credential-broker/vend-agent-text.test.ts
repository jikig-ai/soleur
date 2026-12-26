/**
 * #11637 PR-3a task 4.4 (AC-A6, AC-A20, AC-A26, AC-A28): one reason -> agent-text map for every `VEND_REASONS` value, the
 * widened reason set (13 -> 16; CTO F57 dropped the producer-less denied and expired; PR-3b1 F79 adds session-restart-required: 17;
 * PR-3b2 adds chain-dead with its emitter: 18),
 * and the create-refusal mapping that keeps a cap or a deny block off the paging reasons.
 * Copy source: knowledge-base/product/design/approvals/credential-vend-copy-deck.md (Agent rows).
 */
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { VEND_REASONS, VEND_RPC_CODES, VEND_SUBREASONS, safeVendFields, type VendReason } from "@/server/credential-broker/vend-audit-keys";
import { VEND_AGENT_TEXT, vendAgentText, vendCreateRefusalReason, type VendAgentTextContext } from "@/server/credential-broker/vend-agent-text";
import { VEND_REST_ENDPOINTS } from "@/server/approval/canonical";
import { vendRestMemberNames, VEND_REST_BODY_CAP_BYTES } from "@/server/approval/vend-rest-body";
import { stripComments } from "../approval/source-scan";

// "can't be pushed from here" (CPO P1's push body-too-large row) states that nothing happens, not an outcome; "the pushed
// branch" (CPO review P2's open-a-pull-request sentence) names a branch the user already pushed, not this request's outcome.
const OUTCOME_WORDS = /\b(sent|executed|delivered|succeeded)\b|(?<!can't be )(?<!the )\bpushed\b|\bran\b(?! nothing\b)/i;
const DECK_PATH = resolve(__dirname, "../../../../knowledge-base/product/design/approvals/credential-vend-copy-deck.md");

describe("VEND_REASONS widening (AC-A20)", () => {
  it("gains cap, denied-recently and body-too-large, not the producer-less denied/expired (CTO F57); PR-3b1 adds only session-restart-required; PR-3b2 only chain-dead", () => {
    for (const r of ["cap", "denied-recently", "body-too-large", "session-restart-required"]) expect(VEND_REASONS).toContain(r);
    // chain-dead joins with its emitter in PR-3b2 (F34: the forwarder's latched-route 503 body); push-not-vended is no reason (F79).
    expect(VEND_REASONS).toContain("chain-dead");
    for (const r of ["denied", "expired", "push-not-vended"]) expect(VEND_REASONS).not.toContain(r);
    expect(VEND_REASONS).toHaveLength(18);
    expect(new Set(VEND_REASONS).size).toBe(VEND_REASONS.length);
  });

  it("the audit validator keeps every reason, and an unknown one still falls back to internal", () => {
    for (const r of VEND_REASONS) expect(safeVendFields({ reason: r })).toEqual({ reason: r });
    expect(safeVendFields({ reason: "push-not-vended" })).toEqual({ reason: "internal" });
  });

  it("AP431 is not a fault code (CTO F57: it is denied-recently); the closed RPC code set stays 18", () => {
    expect(VEND_RPC_CODES).not.toContain("AP431");
    expect(VEND_RPC_CODES).toHaveLength(18);
    expect(safeVendFields({ subreason: "rpc_error:AP431" })).toEqual({ subreason: "unknown" });
  });

  it("the create's own subreasons pass the audit validator (CTO F54, F58, F60)", () => {
    for (const v of ["create-timeout", "requester-mismatch", "create-refused:22023", "create-refused:42501", "create-refused:P0001"]) {
      expect(safeVendFields({ subreason: v })).toEqual({ subreason: v });
    }
    expect(safeVendFields({ subreason: "create-refused:XX000" })).toEqual({ subreason: "unknown" });
  });
});

describe("agent text map (AC-A6 exhaustiveness)", () => {
  it("has exactly one entry per reason", () => {
    expect(Object.keys(VEND_AGENT_TEXT).sort()).toEqual([...VEND_REASONS].sort());
  });

  it.each([...VEND_REASONS])("%s: non-empty, names no outcome, and scopes 'not used' to this push or request", (reason) => {
    for (const kind of ["git-push", "rest", undefined] as const) {
      const t = vendAgentText(reason, { kind, liftsAt: "10:42 UTC" });
      expect(t.length).toBeGreaterThan(20);
      expect(t, t).not.toMatch(OUTCOME_WORDS);
      expect(t).not.toMatch(/never receives your token/i);
      // No unfilled placeholder. A literal in backticks may hold braces: `gh api repos/{owner}/{repo}/pulls` (CPO P5).
      expect(t.replace(/`[^`]*`/g, "")).not.toMatch(/\{|\}/);
      if (/was not used/.test(t)) expect(t).toMatch(/was not used for this (push|request)\b/);
    }
  });

  it("the kind decides push versus request", () => {
    expect(vendAgentText("consume-failed", { kind: "git-push" })).toContain("was not used for this push");
    expect(vendAgentText("consume-failed", { kind: "rest" })).toContain("was not used for this request");
    expect(vendAgentText("consume-failed", {})).toContain("was not used for this request");
  });

  it("every wait or repeat reason ends the loop (CTO F58)", () => {
    expect(vendAgentText("pending", {})).toMatch(/Tell the user and stop; do not retry in a loop\./);
    expect(vendAgentText("no-approval", {})).toMatch(/stop; do not retry in a loop\./);
    expect(vendAgentText("no-approval", { afterUsedApproval: true })).toMatch(/If GitHub rejected the first attempt, do not retry it/);
    expect(vendAgentText("consume-failed", {})).toMatch(/If it fails again for the same command, stop and tell the user\.$/);
  });

  it("copy deck rows, verbatim", () => {
    expect(vendAgentText("pending", {})).toBe(
      "An approval for this exact request is still waiting for the workspace Owner. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval.",
    );
    expect(vendAgentText("no-approval", {})).toMatch(/^This needs the workspace Owner's approval to use their GitHub access\./);
    expect(vendAgentText("no-approval", { afterUsedApproval: true })).toMatch(/^The Owner's approval for this exact request was already used once\./);
    expect(vendAgentText("denied-recently", { kind: "git-push", liftsAt: "10:42 UTC" })).toContain("You can ask again after 10:42 UTC.");
    expect(vendAgentText("body-too-large", { kind: "rest" })).toContain("larger than 3 MiB");
    expect(vendAgentText("graphql-refused", {})).toContain("To open a pull request, tell the user to open it on GitHub for the pushed branch.");
    expect(vendAgentText("flag-off", {})).toContain("For a push, use the `github_push_branch` platform tool if it is in your tool list.");
  });

  it("session-restart-required equals the copy deck's Agent row exactly, for a push and a request (F79, CPO)", () => {
    const deck = readFileSync(DECK_PATH, "utf8");
    const rows = deck.split("\n").filter((l) => l.startsWith("| Agent | session-restart-required |"));
    expect(rows).toHaveLength(1);
    const cell = rows[0].replace(/^\| Agent \| session-restart-required \| /, "").replace(/ \|$/, "");
    expect(cell).toContain("`github_push_branch`");
    expect(vendAgentText("session-restart-required", { kind: "git-push" })).toBe(cell.replace("{push / request}", "push"));
    expect(vendAgentText("session-restart-required", { kind: "rest" })).toBe(cell.replace("{push / request}", "request"));
    expect(vendAgentText("session-restart-required", {})).toBe(cell.replace("{push / request}", "request"));
  });

  it("the cap text states the limit that was hit", () => {
    expect(vendAgentText("cap", { capScope: "workspace" })).toMatch(/^This workspace already has 20 requests/);
    expect(vendAgentText("cap", { capScope: "conversation" })).toMatch(/^This conversation already has 5 requests/);
    expect(vendAgentText("cap", {})).toMatch(/^This workspace already has 20 requests/);
  });

  it("denied-recently without a time still reads as a sentence", () => {
    expect(vendAgentText("denied-recently", {})).toContain("You can ask again in an hour at most.");
  });
});

// CPO P1 (review of #13848, 2026-12-10): every Agent row of the copy deck that has a producer equals the code's text byte for
// byte, for a push and a request; the rows with no producer are named. The text is chosen by reason, subreason and session
// history; the reasons themselves are F85's.
describe("the copy deck's Agent rows, byte for byte (CPO P1)", () => {
  const deck = readFileSync(DECK_PATH, "utf8");
  const agentRows = new Map(
    deck
      .split("\n")
      .filter((l) => l.startsWith("| Agent | "))
      .map((l) => {
        const m = /^\| Agent \| (.+?) \| (.+) \|$/.exec(l);
        if (!m) throw new Error(`unparsed deck row: ${l}`);
        return [m[1], m[2]] as const;
      }),
  );
  /** [deck label, reason, context, which kinds the row covers]. */
  const PRODUCED: ReadonlyArray<[string, VendReason, VendAgentTextContext, ReadonlyArray<"push" | "request">]> = [
    ["no-approval", "no-approval", {}, ["push", "request"]],
    ["no-approval, after a used approval", "no-approval", { afterUsedApproval: true }, ["push", "request"]],
    ["pending", "pending", {}, ["push", "request"]],
    ["denied-recently", "denied-recently", { liftsAt: "{time}" }, ["push", "request"]],
    ["cap", "cap", { capScope: "workspace" }, ["push", "request"]],
    ["cap, conversation limit (AP429)", "cap", { capScope: "conversation" }, ["push", "request"]],
    ["approval-unavailable", "approval-unavailable", {}, ["push", "request"]],
    ["flag-off", "flag-off", { subreason: "off" }, ["push", "request"]],
    ["flag-off", "flag-off", { subreason: "no-workspace" }, ["push", "request"]],
    ["session-restart-required", "session-restart-required", { subreason: "flag-off" }, ["push", "request"]],
    ["session-restart-required", "session-restart-required", { subreason: "web-off" }, ["push", "request"]],
    ["session-restart-required", "session-restart-required", { subreason: "web-off", webAccessSeenOn: true }, ["push", "request"]],
    // CPO P5: the reads-and-writes text; the deck keeps the old row marked superseded (listed below).
    ["graphql-refused (CPO P5, 2026-12-10)", "graphql-refused", {}, ["push", "request"]],
    ["body-too-large", "body-too-large", {}, ["request"]],
    ["internal", "internal", {}, ["push", "request"]],
    ["not-allowlisted, outside-allowlist", "not-allowlisted", { subreason: "outside-allowlist" }, ["push", "request"]],
    ["not-allowlisted, host-spelling", "not-allowlisted", { subreason: "host-spelling" }, ["push", "request"]],
    [
      "session-restart-required, web-off, web access never seen on in this session",
      "session-restart-required",
      { subreason: "web-off", webAccessSeenOn: false },
      ["push", "request"],
    ],
    ...(
      [
        ["flag-off", "read-failed"],
        ["flag-off", "fell-back"],
        ["approval-unavailable", "web-read-failed"],
      ] as const
    ).map(
      ([reason, subreason]): [string, VendReason, VendAgentTextContext, ReadonlyArray<"push" | "request">] => [
        "settings read failed (flag-off/read-failed, flag-off/fell-back, approval-unavailable/web-read-failed)",
        reason,
        { subreason },
        ["push", "request"],
      ],
    ),
    ["body-too-large, push", "body-too-large", {}, ["push"]],
    ["body-too-large, body-over-card-cap (#13872, 2026-12-26)", "body-too-large", { subreason: "body-over-card-cap" }, ["request"]],
    ["invalid-action, body-not-showable (#13872, 2026-12-26)", "invalid-action", { subreason: "body-not-showable" }, ["request"]],
    ["approval-unavailable, hash-divergence (CPO P4)", "approval-unavailable", { subreason: "hash-divergence" }, ["push", "request"]],
    ["invalid-action, too-many-updates (push; CPO P6)", "invalid-action", { subreason: "too-many-updates" }, ["push"]],
    // CPO P-d (#11637 PR-3b2): the dead chain's 503 body; the deck keeps the old row marked superseded (listed below).
    ["chain-dead (CPO P-d, 2026-12-10)", "chain-dead", {}, ["push", "request"]],
    // #13871 (CTO G1-G3; CPO P-a..P-c, 2026-12-10, revised 2026-12-11): `read` is method exactly GET or HEAD.
    ["invalid-action, method-override, read (CPO P-a, 2026-12-10; copywriter sign-off owed, C4)", "invalid-action", { subreason: "method-override", read: true }, ["push", "request"]],
    ["invalid-action, method-override, write (CPO P-a, 2026-12-10; copywriter sign-off owed, C4)", "invalid-action", { subreason: "method-override", read: false }, ["push", "request"]],
    ["invalid-action, method-override, write (CPO P-a, 2026-12-10; copywriter sign-off owed, C4)", "invalid-action", { subreason: "method-override" }, ["push", "request"]],
    ["not-allowlisted, no-repository (CPO P-b, 2026-12-10, write wording 2026-12-11; copywriter sign-off owed, C4)", "not-allowlisted", { subreason: "no-repository" }, ["push", "request"]],
    ["not-allowlisted, no-repository (CPO P-b, 2026-12-10, write wording 2026-12-11; copywriter sign-off owed, C4)", "not-allowlisted", { subreason: "no-repository", read: true }, ["push", "request"]],
    [
      "unclassified, read (CPO P-c, 2026-12-10; route sentences conditional on Phase 10 CI rows; copywriter sign-off owed, C4)",
      "unclassified",
      { read: true },
      ["push", "request"],
    ],
    [
      "unclassified, write (CPO P-c, 2026-12-10, LFS sentence 2026-12-11; replaces the code-only text; copywriter sign-off owed, C4)",
      "unclassified",
      { read: false },
      ["push", "request"],
    ],
    [
      "unclassified, write (CPO P-c, 2026-12-10, LFS sentence 2026-12-11; replaces the code-only text; copywriter sign-off owed, C4)",
      "unclassified",
      {},
      ["push", "request"],
    ],
  ];
  /** Agent rows no producer answers (superseded or deferred), named so a new deck row cannot go unchecked. */
  const NOT_PRODUCED = [
    "pending, requester is a member",
    "denied",
    "expired",
    "cap, per-requester limit (AP432; deferred migration, PR-4 precondition)",
    "chain-dead",
    "graphql-refused",
  ];

  it.each(PRODUCED.flatMap(([label, reason, ctx, kinds]) => kinds.map((what) => [label, reason, ctx, what] as const)))(
    "%s (%s, %j) for a %s",
    (label, reason, ctx, what) => {
      const cell = agentRows.get(label);
      expect(cell, label).toBeDefined();
      const want = (cell as string).replaceAll("{push / request}", what);
      expect(vendAgentText(reason, { ...ctx, kind: what === "push" ? "git-push" : "rest" })).toBe(want);
    },
  );

  it("every Agent row of the deck is produced or named as having no producer", () => {
    expect([...agentRows.keys()].filter((l) => !NOT_PRODUCED.includes(l)).sort()).toEqual([...new Set(PRODUCED.map(([l]) => l))].sort());
    for (const l of NOT_PRODUCED) expect(agentRows.has(l), l).toBe(true);
  });

  it("the pre-P-d chain-dead row is marked superseded by the CPO P-d row", () => {
    expect(agentRows.get("chain-dead")).toMatch(/ Superseded by CPO P-d \(2026-12-10\): see the next row\.$/);
  });

  it("the pre-P5 graphql-refused row is marked superseded by the CPO P5 row", () => {
    expect(agentRows.get("graphql-refused")).toMatch(/ Superseded by CPO P5 \(2026-12-10\): see the next row\.$/);
  });

  it("the member row is superseded in place, and the code has no requester-is-member branch or field", () => {
    expect(agentRows.get("pending, requester is a member")).toMatch(/ Superseded \(CPO P1, 2026-12-10\): no producer; the pending row already names the Owner as the decider\.$/);
    const file = resolve(__dirname, "../../server/credential-broker/vend-agent-text.ts");
    expect(stripComments(readFileSync(file, "utf8"), file)).not.toMatch(/requesterIsMember/);
  });
});

// CPO P7 (review of #13848 fix round 2): git's GET leg sends no charset, so a non-ASCII agent text shows as mojibake. Every
// entry, for both kinds and every context branch that picks a text, is printable ASCII (0x20-0x7E) only. Card, email and
// legal texts render as UTF-8 and are out of scope.
describe("the refusals of a REST body name what the parser enforces (#13872)", () => {
  it("the cap, and every member of both endpoints", () => {
    expect(vendAgentText("body-too-large", { kind: "rest", subreason: "body-over-card-cap" })).toContain(`${VEND_REST_BODY_CAP_BYTES / 1024} KiB`);
    const text = vendAgentText("invalid-action", { kind: "rest", subreason: "body-not-showable" });
    const members = VEND_REST_ENDPOINTS.flatMap((e) => vendRestMemberNames(e.path));
    expect(members.length).toBeGreaterThanOrEqual(7);
    for (const m of members) expect(text, m).toContain(`\`${m}\``);
  });
});

describe("every agent text is printable ASCII (CPO P7)", () => {
  const SUBREASONS = [undefined, ...VEND_SUBREASONS];
  const CONTEXTS: VendAgentTextContext[] = [
    {},
    { read: true },
    { read: false },
    { webAccessSeenOn: false },
    { webAccessSeenOn: true },
    { afterUsedApproval: true },
    { capScope: "conversation" },
    { capScope: "workspace" },
    { liftsAt: "10:42 UTC" },
  ];
  it.each([...VEND_REASONS])("%s", (reason) => {
    for (const kind of ["git-push", "rest"] as const) {
      for (const subreason of SUBREASONS) {
        for (const ctx of CONTEXTS) {
          const t = vendAgentText(reason, { ...ctx, kind, ...(subreason ? { subreason } : {}) });
          expect(t, JSON.stringify({ reason, kind, subreason, ctx })).toMatch(/^[\x20-\x7e]+$/);
        }
      }
    }
  });

  it("the source holds no non-ASCII escape or character in a text (the P7 ellipsis is three dots)", () => {
    const file = resolve(__dirname, "../../server/credential-broker/vend-agent-text.ts");
    const code = stripComments(readFileSync(file, "utf8"), file);
    // eslint-disable-next-line no-control-regex -- intentional: the class flags any character above 0x7e (DEL and non-ASCII)
    expect(code.match(/\\u[0-9a-fA-F]{4}|\\u\{[0-9a-fA-F]+\}|\\x[89a-fA-F][0-9a-fA-F]|[^\x00-\x7e]/g) ?? []).toEqual([]);
  });
});

// CPO P4, P5, P6: the texts each subreason picks, and the reads-and-writes GraphQL text.
describe("fix round 2 texts (CPO P4, P5, P6)", () => {
  it("approval-unavailable / hash-divergence: no retry, never the timeout text", () => {
    const t = vendAgentText("approval-unavailable", { kind: "git-push", subreason: "hash-divergence" });
    expect(t).toMatch(/^Soleur could not match this push to the Owner's approval/);
    expect(t).toContain("Do not retry it: each retry is refused the same way.");
    expect(t).not.toMatch(/did not answer in time/);
    expect(vendAgentText("approval-unavailable", { kind: "git-push" })).toMatch(/did not answer in time/);
  });

  it("graphql-refused names a read way out and a write way out, with `{owner}/{repo}` literal", () => {
    const t = vendAgentText("graphql-refused", { kind: "rest" });
    expect(t).toContain("for reads or for writes");
    expect(t).toContain("`gh api repos/{owner}/{repo}/pulls`");
    // CPO review P2 (2026-12-11): no `create_pull_request` tool is named; the user opens the pull request on GitHub.
    expect(t).toMatch(/To open a pull request, tell the user to open it on GitHub for the pushed branch\.$/);
    expect(t).not.toContain("create_pull_request");
    expect(t).not.toContain("$");
  });

  it("invalid-action / too-many-updates has its own text; every other invalid-action keeps the generic one", () => {
    const over = vendAgentText("invalid-action", { kind: "git-push", subreason: "too-many-updates" });
    expect(over).toMatch(/^This push updates more than 100 refs at once/);
    expect(over).toContain("at most 100 refs per push");
    const generic = vendAgentText("invalid-action", { kind: "git-push" });
    for (const subreason of ["push-option", "receive-pack", "encoding", "framing"]) {
      expect(vendAgentText("invalid-action", { kind: "git-push", subreason })).toBe(generic);
    }
  });
});

// #13871 (CTO G1-G3; CPO P-a..P-c, 2026-12-10, revised 2026-12-11): the cause of a refused read is named. Text only: the
// verdicts are frozen (conformance/verdict-freeze.test.ts). No text interpolates a request byte.
describe("#13871 texts (CPO P-a, P-b, P-c)", () => {
  // CPO review P1 (2026-12-11): the release-download route is gone (the production sandbox denies the release-asset host);
  // the tarball route stays because B1 (gh trusts the session CA) lands in this PR.
  const READ_ROUTES = ["For a source archive, use `gh api repos/{owner}/{repo}/tarball/<ref>` instead of an `/archive/` URL."];

  it("method-override: the read text names `_method` anywhere in the query; the write text names the override", () => {
    const read = vendAgentText("invalid-action", { kind: "rest", subreason: "method-override", read: true });
    expect(read).toMatch(/^This read has `_method` in its query, or a method-override header,/);
    expect(read).toContain("including inside a value such as a search term, a branch name or a file path");
    expect(read).toContain("Do not retry it unchanged: it is refused the same way.");
    const write = vendAgentText("invalid-action", { kind: "rest", subreason: "method-override", read: false });
    expect(write).toMatch(/^This request asks GitHub to treat it as a different method/);
    expect(vendAgentText("invalid-action", { kind: "rest", subreason: "method-override" })).toBe(write);
  });

  it("read picks a text only for method-override and unclassified; every other invalid-action keeps the generic text", () => {
    const generic = vendAgentText("invalid-action", { kind: "rest" });
    for (const subreason of ["framing", "request-target", "content-type", "encoding", "host-mismatch", "placeholder-position"]) {
      for (const read of [true, false, undefined]) expect(vendAgentText("invalid-action", { kind: "rest", subreason, read })).toBe(generic);
    }
    for (const reason of VEND_REASONS.filter((r) => r !== "unclassified" && r !== "invalid-action")) {
      expect(vendAgentText(reason, { kind: "rest", read: true }), reason).toBe(vendAgentText(reason, { kind: "rest", read: false }));
    }
  });

  it("no-repository: one text for reads and writes, naming the repo-less addresses and the `repo:` search trap", () => {
    const t = vendAgentText("not-allowlisted", { kind: "rest", subreason: "no-repository" });
    expect(vendAgentText("not-allowlisted", { kind: "rest", subreason: "no-repository", read: true })).toBe(t);
    expect(t).toMatch(/^This request does not name one of this conversation's repositories/);
    expect(t).toContain("do not retry it as a search limited with `repo:`");
    expect(t).toContain("such as creating a repository or a gist");
    expect(t).not.toBe(vendAgentText("not-allowlisted", { kind: "rest", subreason: "outside-allowlist" }));
  });

  it("unclassified: the read text holds each route sentence by its own anchor (CPO P-c; Phase 10 removes a failing one)", () => {
    const read = vendAgentText("unclassified", { kind: "rest", read: true });
    expect(read).toMatch(/^Soleur has no rule for this kind of GitHub read/);
    for (const s of READ_ROUTES) expect(read).toContain(s);
    expect(read).toContain("Release files and Git LFS files can't be downloaded with the Owner's GitHub access yet; tell the user if you need one.");
    expect(read).not.toMatch(/gh release download|releases\/download/);
    expect(read).toMatch(/use a GitHub read tool such as `github_read_pr` if it is in your tool list\.$/);
    const write = vendAgentText("unclassified", { kind: "rest", read: false });
    expect(write).toMatch(/^Soleur could not tell what this GitHub request would change/);
    for (const s of READ_ROUTES) expect(write).not.toContain(s);
    // CPO G (2026-12-11): an LFS batch is a POST, so the write text names LFS before the push route.
    expect(write.indexOf("Git LFS can't be used with the Owner's GitHub access yet")).toBeGreaterThan(-1);
    expect(write.indexOf("Git LFS")).toBeLessThan(write.indexOf("`github_push_branch`"));
  });

  it("no #13871 text depends on anything but the reason, subreason, read and kind (no request byte)", () => {
    const NOISE: VendAgentTextContext = { liftsAt: "10:42 UTC", webAccessSeenOn: false, afterUsedApproval: true, capScope: "conversation" };
    const CASES: Array<[VendReason, VendAgentTextContext]> = [
      ["invalid-action", { subreason: "method-override", read: true }],
      ["invalid-action", { subreason: "method-override", read: false }],
      ["not-allowlisted", { subreason: "no-repository" }],
      ["unclassified", { read: true }],
      ["unclassified", { read: false }],
    ];
    for (const [reason, ctx] of CASES) {
      for (const kind of ["git-push", "rest"] as const) expect(vendAgentText(reason, { ...ctx, kind, ...NOISE })).toBe(vendAgentText(reason, { ...ctx, kind }));
    }
  });
});

// CPO review rulings P2, P8, P9, P10 (#11637 PR-3b2, 2026-12-11): a tool is named only "if it is in your tool list", no text
// names `create_pull_request`, and an approval is said to carry over only when it was not used yet and in this conversation.
describe("review rulings (CPO P2, P8, P9, P10)", () => {
  const PUSH = "For a push, use the `github_push_branch` platform tool if it is in your tool list.";
  const OPEN_PR = "To open a pull request, tell the user to open it on GitHub for the pushed branch.";

  it("P2: each push or pull-request way out is the fixed sentence", () => {
    expect(vendAgentText("flag-off", { subreason: "off" })).toMatch(new RegExp(`${escape(PUSH)}$`));
    expect(vendAgentText("not-allowlisted", {})).toMatch(/Use a platform tool for this change if one is in your tool list; otherwise tell the user it can't be made from here\.$/);
    expect(vendAgentText("not-allowlisted", { subreason: "no-repository" })).toContain("or use the `github_read_*` and `github_list_*` tools if they are in your tool list.");
    expect(vendAgentText("read-not-supported", {})).toMatch(/Use a `github_read_\*` or `github_list_\*` tool if one is in your tool list; otherwise tell the user\.$/);
    expect(vendAgentText("unclassified", { read: false })).toContain(`${PUSH} ${OPEN_PR}`);
    expect(vendAgentText("invalid-action", { subreason: "method-override", read: false })).toContain(`${PUSH} ${OPEN_PR}`);
    expect(vendAgentText("approval-unavailable", { subreason: "hash-divergence" })).toMatch(new RegExp(`${escape(PUSH)}$`));
    for (const ctx of [{ subreason: "web-off", webAccessSeenOn: false }, { subreason: "flag-off" }]) {
      expect(vendAgentText("session-restart-required", ctx)).toMatch(new RegExp(`${escape(PUSH)}$`));
    }
    expect(vendAgentText("body-too-large", { kind: "git-push" })).toContain("Or use the `github_push_branch` platform tool if it is in your tool list.");
  });

  it("P2: every text that names `github_push_branch` names it only if it is in the tool list", () => {
    for (const reason of VEND_REASONS) {
      for (const kind of ["git-push", "rest"] as const) {
        for (const subreason of [undefined, ...VEND_SUBREASONS]) {
          for (const extra of [{}, { read: true }, { read: false }, { webAccessSeenOn: false }]) {
            const t = vendAgentText(reason, { kind, subreason, ...extra });
            if (t.includes("github_push_branch")) expect(t, `${reason} ${subreason}`).toMatch(/`github_push_branch` platform tool if it is in your tool list/);
          }
        }
      }
    }
  });

  it("P8: chain-dead says an approval still covers a retry only if it was not used yet", () => {
    const t = vendAgentText("chain-dead", { kind: "git-push" });
    expect(t).toContain("For a push, use the `github_push_branch` platform tool if it is in your tool list; after the push, the user opens the pull request for that branch on GitHub.");
    expect(t).toContain("An approval the Owner gave that was not used yet still covers it until 1 hour after it was requested; otherwise the Owner must approve again.");
    expect(t).not.toMatch(/already gave still covers/);
  });

  it("P9: host-spelling names codeload.github.com", () => {
    expect(vendAgentText("not-allowlisted", { subreason: "host-spelling" })).toContain(
      "Write the host exactly as `github.com`, `api.github.com`, `codeload.github.com` or `uploads.github.com`, with nothing added, and retry once.",
    );
  });

  it("P10 (as amended by fix-round P5): settings changed says an approval does not carry over to the new conversation", () => {
    expect(vendAgentText("session-restart-required", { kind: "git-push", subreason: "flag-off" })).toBe(
      `GitHub access settings for this workspace changed during this conversation. The Owner's GitHub access was not used for this push. Ask the user to start a new conversation, then retry there. An approval the Owner gave in this conversation does not carry over to the new conversation. ${PUSH}`,
    );
  });

  it("fix-round P5: chain-dead's last resort promises no approval gate in the new conversation", () => {
    expect(vendAgentText("chain-dead", { kind: "git-push" })).toMatch(
      /If that retry is refused the same way, suggest starting a new conversation; an approval the Owner gave in this conversation does not carry over to it\.$/,
    );
  });

  function escape(s: string): string {
    return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  }
});

describe("create refusal mapping (AC-A28)", () => {
  const PAGING: VendReason[] = ["internal", "approval-unavailable", "consume-failed"];
  it("AP429 and AP430 are cap, AP431 is denied-recently, never a paging reason", () => {
    expect(vendCreateRefusalReason("AP429")).toEqual({ reason: "cap", capScope: "conversation" });
    expect(vendCreateRefusalReason("AP430")).toEqual({ reason: "cap", capScope: "workspace" });
    expect(vendCreateRefusalReason("AP431")).toEqual({ reason: "denied-recently" });
    for (const c of ["AP429", "AP430", "AP431"]) expect(PAGING).not.toContain(vendCreateRefusalReason(c).reason);
  });
  it("a refusal of the call itself is binding-invalid (CTO F58); any other code is approval-unavailable", () => {
    for (const c of ["22023", "42501", "P0001"]) expect(vendCreateRefusalReason(c)).toEqual({ reason: "binding-invalid" });
    for (const c of ["57014", "40001", "", "AP432", "XX"]) expect(vendCreateRefusalReason(c)).toEqual({ reason: "approval-unavailable" });
  });
});
