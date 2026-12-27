import { describe, expect, it } from "vitest";
import {
  deriveApprovalCardState,
  hasNewerPendingRequest,
  isDecidable,
  isRevocable,
  isRevokeTooLate,
  revealInvisible,
  type ApprovalCardStateInput,
} from "@/lib/approval-card-state";

const base: ApprovalCardStateInput = { status: "pending", viewerRole: "owner", agentWaiting: false };
const d = (o: Partial<ApprovalCardStateInput>) => deriveApprovalCardState({ ...base, ...o });

describe("deriveApprovalCardState (wireframes 04, 05)", () => {
  it("pending: the Owner decides, a member waits read-only", () => {
    expect(d({})).toBe("pending_owner");
    expect(d({ viewerRole: "member" })).toBe("pending_member");
  });

  it("the landing page (agentWaiting always false) never reaches released from an approved row", () => {
    expect(d({ status: "approved", agentWaiting: false })).toBe("approved_late");
    expect(d({ status: "approved", agentWaiting: false, decideOutcome: "decided" })).toBe("approved_late");
  });

  it("approved splits in two: released only while the agent still waits, otherwise ask again (04C vs 04D)", () => {
    expect(d({ status: "approved", agentWaiting: true })).toBe("released");
    expect(d({ status: "approved", agentWaiting: false })).toBe("approved_late");
  });

  it("consumed is released regardless of the wait flag", () => {
    expect(d({ status: "consumed", agentWaiting: false })).toBe("released");
  });

  it("rejected is denied; expired splits on whether it was approved first (04F vs 04H)", () => {
    expect(d({ status: "rejected" })).toBe("denied");
    expect(d({ status: "expired" })).toBe("expired");
    expect(d({ status: "expired", expiredAfterApproval: true })).toBe("expired_after_approval");
  });

  it("the reply to this viewer's own decide wins over the status (loser state, closed conversation)", () => {
    expect(d({ status: "approved", decideOutcome: "conflict" })).toBe("already_decided");
    expect(d({ status: "pending", decideOutcome: "closed" })).toBe("conversation_closed");
    expect(d({ status: "approved", decideOutcome: "decided", agentWaiting: false })).toBe("approved_late");
  });

  it("removed details win over every status (nothing to approve)", () => {
    for (const status of ["pending", "approved", "rejected", "expired", "consumed"] as const) {
      expect(d({ status, detailsRemoved: true })).toBe("details_removed");
    }
  });

  it("only the Owner's pending state is decidable", () => {
    expect(isDecidable("pending_owner", "owner")).toBe(true);
    expect(isDecidable("pending_member", "member")).toBe(false);
    expect(isDecidable("pending_owner", "member")).toBe(false);
    expect(isDecidable("approved_late", "owner")).toBe(false);
  });
});

// #11637 PR-3b2 AC-B16 (CTO R8): `broker_off` records nothing, so the card keeps the row's own state; the card hides
// Approve itself. Like `stale`, it never reads as a decided or lost state.
describe("broker_off keeps the row's state (AC-B16)", () => {
  it("a pending row stays pending_owner and decidable (Deny is still offered)", () => {
    expect(d({ decideOutcome: "broker_off" })).toBe("pending_owner");
    expect(isDecidable(d({ decideOutcome: "broker_off" }), "owner")).toBe(true);
    expect(d({ decideOutcome: "broker_off", viewerRole: "member" })).toBe("pending_member");
  });

  it("a deny that follows reads as denied from the row, not as the earlier refusal", () => {
    expect(d({ status: "rejected", decideOutcome: "decided" })).toBe("denied");
  });
});

describe("revoke and the loser states", () => {
  it("a revoked request is its own state, from the live outcome or from the row", () => {
    expect(d({ status: "rejected", decideOutcome: "revoked" })).toBe("revoked");
    expect(d({ status: "rejected", revoked: true })).toBe("revoked");
    expect(d({ status: "rejected" })).toBe("denied");
  });

  it("revoke is offered only to an Owner on an approved, unconsumed request", () => {
    expect(isRevocable("approved_late", "approved", "owner")).toBe(true);
    expect(isRevocable("released", "approved", "owner")).toBe(true);
    expect(isRevocable("released", "consumed", "owner")).toBe(false);
    expect(isRevocable("approved_late", "approved", "member")).toBe(false);
    for (const st of ["pending", "rejected", "expired"] as const) expect(isRevocable("denied", st, "owner")).toBe(false);
  });

  it("a revoke that loses to the agent's repeat (conflict on a consumed row) is recognised, nothing else is", () => {
    expect(isRevokeTooLate("consumed", "conflict", "deny")).toBe(true);
    expect(isRevokeTooLate("consumed", undefined, "deny")).toBe(false);
    expect(isRevokeTooLate("consumed", "decided", "deny")).toBe(false);
    expect(isRevokeTooLate("approved", "conflict", "deny")).toBe(false);
    expect(isRevokeTooLate("rejected", "conflict", "deny")).toBe(false);
  });

  it("an Approve tap (or no sent decision) never reads as a lost revoke, even on the same consumed + conflict pair", () => {
    expect(isRevokeTooLate("consumed", "conflict", "approve")).toBe(false);
    expect(isRevokeTooLate("consumed", "conflict", null)).toBe(false);
    expect(isRevokeTooLate("consumed", "conflict", undefined)).toBe(false);
  });

  it("a conflict on a request that was meanwhile used is released; any other conflict is the loser state", () => {
    expect(d({ status: "consumed", decideOutcome: "conflict" })).toBe("released");
    expect(d({ status: "rejected", decideOutcome: "conflict" })).toBe("already_decided");
    expect(d({ status: "approved", decideOutcome: "already_decided" })).toBe("already_decided");
  });

  it.each(["already_decided", "conflict", "decided", "expired", undefined] as const)("approved, then expired unused: the card says so whatever this viewer's click was answered (%s)", (decideOutcome) => {
    expect(d({ status: "expired", expiredAfterApproval: true, decideOutcome })).toBe("expired_after_approval");
  });
});

describe("revealInvisible (cq-regex-unicode-separators-escape-only)", () => {
  const ch = (...cps: number[]) => String.fromCodePoint(...cps);

  it("makes direction and zero-width controls visible instead of dropping them", () => {
    expect(revealInvisible(`a${ch(0x202e)}b`)).toBe("a<U+202E>b");
    expect(revealInvisible(`x${ch(0x200b)}y${ch(0xfeff)}z`)).toBe("x<U+200B>y<U+FEFF>z");
    expect(revealInvisible("plain text, \u00e9, \u65e5\u672c")).toBe("plain text, \u00e9, \u65e5\u672c");
  });

  it("covers every range the review named: bidi embeddings and isolates, marks, invisible operators, soft hyphen, tags", () => {
    const cps = [
      0x202a, 0x202b, 0x202c, 0x202d, 0x202e, // embeddings and overrides
      0x2066, 0x2067, 0x2068, 0x2069, // isolates
      0x061c, // Arabic letter mark
      0x200b, 0x200c, 0x200d, 0x200e, 0x200f, // zero-width and directional marks
      0x2060, 0x2061, 0x2062, 0x2063, 0x2064, // word joiner and invisible operators
      0x00ad, 0x180e, 0xfeff, // soft hyphen, Mongolian vowel separator, BOM
      0xe0000, 0xe0041, 0xe007f, // tag characters (astral)
    ];
    for (const cp of cps) {
      const hex = cp.toString(16).toUpperCase().padStart(4, "0");
      expect(revealInvisible(`a${ch(cp)}b`), `U+${hex}`).toBe(`a<U+${hex}>b`);
    }
  });

  it("leaves neighbours of the ranges alone, and never touches visible text (emoji, CJK, accents)", () => {
    for (const cp of [0x202f, 0x061b, 0x061d, 0x00ac, 0x00ae, 0x1810, 0x0020, 0x00a0, 0x2800 - 1, 0x2801, 0x034e, 0x0350, 0x115e, 0x1161, 0x3163, 0x3165, 0xff9f, 0xffa1, 0xfefe, 0xe1000, 0xdfff + 1]) {
      expect(revealInvisible(`a${ch(cp)}b`), `U+${cp.toString(16)}`).toBe(`a${ch(cp)}b`);
    }
    expect(revealInvisible(ch(0x1f600) + "caf\u00e9")).toBe(ch(0x1f600) + "caf\u00e9");
  });

  it("also reveals the named gaps the categories miss: format, control, line/paragraph separators, selectors, fillers, braille blank", () => {
    const cps = [
      0x206a, 0x206f, 0xe0001, 0xe0020, // other Cf (deprecated format controls, tag space)
      0x2028, 0x2029, // line and paragraph separators (Zl, Zp)
      0x0000, 0x0001, 0x0008, 0x000b, 0x000c, 0x000e, 0x001f, 0x007f, 0x0080, 0x009f, // Cc, except tab / newline / CRLF
      0xfe00, 0xfe0f, 0xe0100, 0xe01ef, // variation selectors
      0x034f, // combining grapheme joiner
      0x115f, 0x1160, 0x3164, 0xffa0, // Hangul fillers
      0x180b, 0x180c, 0x180d, // Mongolian free variation selectors
      0x2800, // braille blank
      0x1d159, 0x13441, 0x13442, // null notehead, Egyptian full and half blank
    ];
    for (const cp of cps) {
      const hex = cp.toString(16).toUpperCase().padStart(4, "0");
      expect(revealInvisible(`a${ch(cp)}b`), `U+${hex}`).toBe(`a<U+${hex}>b`);
    }
  });

  it("reveals every default-ignorable code point of Unicode, unassigned ones too (#13872, T25), and no letter, mark that shows, digit or punctuation", () => {
    const ignorable = /\p{Default_Ignorable_Code_Point}/u;
    const visible = /[\p{L}\p{N}\p{P}\p{S}\p{Zs}]/u;
    // Blank although their category says otherwise: the braille blank and the null notehead are symbols, the Egyptian blanks letters.
    const blankSymbols = new Set([0x2800, 0x1d159, 0x13441, 0x13442]);
    const missed: string[] = [];
    const mangled: string[] = [];
    let walked = 0;
    for (let cp = 0; cp <= 0x10ffff; cp++) {
      if (cp >= 0xd800 && cp <= 0xdfff) continue;
      const c = ch(cp);
      const revealed = revealInvisible(c) !== c;
      if (ignorable.test(c)) {
        walked += 1;
        if (!revealed) missed.push(cp.toString(16));
      } else if (revealed && visible.test(c) && !blankSymbols.has(cp)) mangled.push(cp.toString(16));
    }
    expect(walked).toBeGreaterThan(4_000);
    expect(missed).toEqual([]);
    expect(mangled).toEqual([]);
  });

  it("never mangles ordinary text: letters, digits, spaces, tabs, newlines and CRLF pass through unchanged", () => {
    const text = "Hello, world 123\n\tindented line\r\nwindows line\n\nlast \u00e9 \u65e5\u672c \u00a0 end";
    expect(revealInvisible(text)).toBe(text);
    expect(revealInvisible("")).toBe("");
  });

  it("a lone carriage return (not part of CRLF) is revealed; a CRLF pair is not", () => {
    expect(revealInvisible("a\rb")).toBe("a<U+000D>b");
    expect(revealInvisible("a\r\nb")).toBe("a\r\nb");
  });

  it("flags an emoji ZWJ sequence marker by marker (over-revealing is the safe direction)", () => {
    const family = ch(0x1f468, 0x200d, 0x1f469);
    expect(revealInvisible(family)).toBe(ch(0x1f468) + "<U+200D>" + ch(0x1f469));
  });

  it("the source of this module holds no raw invisible character (escapes only)", async () => {
    const { readFileSync } = await import("node:fs");
    const src = readFileSync(new URL("../../lib/approval-card-state.ts", import.meta.url), "utf8");
    expect(src).not.toMatch(new RegExp("[\\u202A-\\u202E\\u2066-\\u2069\\u061C\\u200B-\\u200F\\u2060-\\u2064\\u00AD\\u180E\\uFEFF]|[\\u{E0000}-\\u{E007F}]", "u"));
  });
});

describe("newer-request banner (04L): parallel same-tool requests are legitimate, nothing is superseded", () => {
  const card = (id: string, status: string, tool = "t1", conv = "c1") => ({ type: "approval_request", approvalId: id, toolName: tool, conversationId: conv, status });
  it("an older pending card sees a later pending card for the same tool and conversation", () => {
    const msgs = [card("a", "pending"), { type: "text" }, card("b", "pending")];
    expect(hasNewerPendingRequest(msgs, 0)).toBe(true);
    expect(hasNewerPendingRequest(msgs, 2)).toBe(false);
  });
  it("a different tool, a different conversation or a non-pending newer card does not trigger it", () => {
    expect(hasNewerPendingRequest([card("a", "pending"), card("b", "pending", "t2")], 0)).toBe(false);
    expect(hasNewerPendingRequest([card("a", "pending"), card("b", "pending", "t1", "c2")], 0)).toBe(false);
    expect(hasNewerPendingRequest([card("a", "pending"), card("b", "rejected")], 0)).toBe(false);
  });
  it("a resolved older card never shows the banner", () => {
    expect(hasNewerPendingRequest([card("a", "approved"), card("b", "pending")], 0)).toBe(false);
  });
});

// #11637 PR-3a (plan item 3): vend cards share one tool name, so the newer-request banner compares what they change.
describe("hasNewerPendingRequest, credential vend cards", () => {
  const VEND = "mcp__soleur_platform__credential_vend";
  const msg = (approvalId: string, targets: string[]) => ({
    type: "approval_request",
    approvalId,
    toolName: VEND,
    conversationId: "c1",
    status: "pending",
    view: { vend: { targets } },
  });
  it("a newer push to the same repository and refs marks the older card; a push to another branch does not", () => {
    expect(hasNewerPendingRequest([msg("a", ["o/r", "refs/heads/main"]), msg("b", ["o/r", "refs/heads/main"])], 0)).toBe(true);
    expect(hasNewerPendingRequest([msg("a", ["o/r", "refs/heads/main"]), msg("b", ["o/r", "refs/heads/feat"])], 0)).toBe(false);
    expect(hasNewerPendingRequest([msg("a", ["o/r", "refs/heads/main"]), msg("b", ["o/other", "refs/heads/main"])], 0)).toBe(false);
  });
  it("the same refs in a different update order (or one listed twice) are the same target (CTO F59)", () => {
    const ab = ["o/r", "refs/heads/a", "refs/heads/b"];
    expect(hasNewerPendingRequest([msg("a", ab), msg("b", ["o/r", "refs/heads/b", "refs/heads/a"])], 0)).toBe(true);
    expect(hasNewerPendingRequest([msg("a", ab), msg("b", ["o/r", "refs/heads/b", "refs/heads/a", "refs/heads/b"])], 0)).toBe(true);
    // Control: a set that differs by one ref, and a repository swapped with a ref, are other targets.
    expect(hasNewerPendingRequest([msg("a", ab), msg("b", ["o/r", "refs/heads/a", "refs/heads/c"])], 0)).toBe(false);
    expect(hasNewerPendingRequest([msg("a", ["refs/aa", "refs/bb"]), msg("b", ["refs/bb", "refs/aa"])], 0)).toBe(false);
  });
  it("a vend card and a card without a vend view never mark each other", () => {
    expect(hasNewerPendingRequest([msg("a", ["o/r"]), { ...msg("b", ["o/r"]), view: null }], 0)).toBe(false);
  });
});
