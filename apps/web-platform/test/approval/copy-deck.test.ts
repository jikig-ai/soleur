/**
 * #4672 task 3.2 / AC14: the copy deck is a set of constants a string test can hold to the wireframe rules.
 *   - no OUTCOME word (sent, ran, executed, delivered) anywhere a card, thread line, notification or agent message reads;
 *   - "Released to your agent" is present;
 *   - push and email copy is CONTENT-FREE for every gated tool: no action type, recipient, repo, branch, document, subject
 *     or agent text. Only {first_name}, {workspace_name} and the expiry date-time may be interpolated, and only in the email;
 *   - the workspace-autonomy card wording is marked PROVISIONAL until CPO and CLO sign it off.
 */
import { describe, expect, it } from "vitest";
import {
  APPROVAL_COPY,
  APPROVAL_LANDING_COPY,
  AGENT_WAIT_MINUTES,
  APPROVAL_NOTIFY_COPY,
  APPROVAL_RETENTION_DAYS,
  APPROVAL_STATE_COPY,
  AUTONOMOUS_CARD_COPY_PROVISIONAL,
  MERGE_CARD_COPY,
  VEND_CARD_COPY,
  approvalEmailFootnote,
  approvalEmailLines,
  formatExpiry,
  formatExpiryDateTimeTz,
} from "@/lib/approval-copy";
import { AGENT_WAIT_MINUTES as WAIT_FROM_STATE_MODULE } from "@/lib/approval-card-state";
import { readFileSync } from "node:fs";
import { DEFAULT_WAIT_MS } from "@/server/approval/waiters";
import { renderApprovalInboxTitle } from "@/server/approval/render";
import { canonicalizeAction } from "@/server/approval/canonical";
import { SAMPLES } from "./fixtures";

const DECK = readFileSync(new URL("../../../../knowledge-base/product/design/approvals/credential-vend-copy-deck.md", import.meta.url), "utf8");

// "ran" is an outcome word EXCEPT in the negated form "ran nothing" (CLO round 2, ruling 8): that states what the platform knows.
const OUTCOME_WORDS = /\b(sent|executed|delivered)\b|\bran\b(?! nothing\b)/i;

/** Every string reachable from a constant, calling the function-valued entries with representative arguments. */
function collect(v: unknown, out: string[] = []): string[] {
  if (typeof v === "string") out.push(v);
  else if (typeof v === "function") {
    for (const args of [[5], [3], ["Priya", "Owner"], ["email"]] as unknown[][]) {
      try {
        const r = (v as (...a: unknown[]) => unknown)(...args);
        if (typeof r === "string") out.push(r);
      } catch {
        /* wrong arity for this probe */
      }
    }
  } else if (v && typeof v === "object") Object.values(v).forEach((x) => collect(x, out));
  return out;
}

describe("copy deck: no outcome claim (AC14)", () => {
  const all = [
    ...collect(APPROVAL_COPY),
    ...collect(APPROVAL_STATE_COPY),
    ...collect(APPROVAL_LANDING_COPY),
    ...collect(APPROVAL_NOTIFY_COPY),
    ...collect(AUTONOMOUS_CARD_COPY_PROVISIONAL),
    ...approvalEmailLines("requested", { firstName: "Dana", workspaceName: "Jikigai", expiresAt: "2026-10-29T10:42:00Z" }),
    ...approvalEmailLines("expired", { firstName: "Dana", workspaceName: "Jikigai" }),
    approvalEmailFootnote("Jikigai"),
  ];

  it("walks a non-trivial set of strings (the check is not vacuous)", () => {
    expect(all.length).toBeGreaterThan(60);
  });

  it("contains none of the outcome words sent, ran, executed, delivered", () => {
    for (const s of all) expect(s, s).not.toMatch(OUTCOME_WORDS);
  });

  it("the revoke copy exists, is outcome-free, and says only what the server recorded", () => {
    expect(APPROVAL_COPY.revoke).toBe("Revoke approval");
    expect(APPROVAL_STATE_COPY.revokedLine).toBe("Revoked. Your agent cannot use this approval.");
    for (const t of [APPROVAL_COPY.revoke, APPROVAL_COPY.revokedTitle, APPROVAL_STATE_COPY.revokedLine, APPROVAL_STATE_COPY.revokeHint, APPROVAL_STATE_COPY.revoking]) {
      expect(t, t).not.toMatch(OUTCOME_WORDS);
    }
    expect(APPROVAL_COPY.alreadyDecidedByAnotherOwner).toBe("Already decided by another Owner");
  });

  it("no dead keys remain in the deck", () => {
    for (const k of ["approve", "deny", "expiredUnanswered"]) expect(APPROVAL_COPY).not.toHaveProperty(k);
    for (const k of ["notFoundTitle", "notFoundBody", "notFoundCta", "from"]) expect(APPROVAL_LANDING_COPY).not.toHaveProperty(k);
  });

  it("the landing page and the neutral released title never claim the agent is continuing from a guess", () => {
    expect(APPROVAL_COPY.releasedTitleNeutral).toBe("Released. If your agent is still waiting it will continue.");
    expect(APPROVAL_LANDING_COPY.fromAgent).toBe("From your agent");
  });

  it("the landing page's approved and pending lines are state-neutral: no wait duration, no 'stopped waiting' claim", () => {
    expect(APPROVAL_COPY.approvedLateNeutral).toBe(
      "Approved. If your agent is still waiting it will continue; if not, ask it again in this conversation.",
    );
    for (const t of [APPROVAL_COPY.approvedLateNeutral, APPROVAL_STATE_COPY.approvedLateNeutralLine, APPROVAL_STATE_COPY.pendingSublineNeutral]) {
      expect(t, t).not.toMatch(/\d/);
      expect(t, t).not.toMatch(/stopped waiting after/);
    }
    expect(APPROVAL_COPY.revokeTooLate).toBe("Your revoke came too late: your agent had already used this approval");
  });

  it("expiry and unanswered-request strings say the REQUEST ran nothing, never that nothing was run (CLO round 2, ruling 8)", () => {
    expect(APPROVAL_COPY.resolvedNothing).toBe("This request ran nothing. Saved for your agent. Asking again with the same arguments is allowed.");
    expect(APPROVAL_STATE_COPY.expiredLine("email")).toBe("This request expired and ran nothing. Ask your agent again if you still want this email.");
    expect(APPROVAL_STATE_COPY.expiredAfterApprovalLine).toBe(
      "This request ran nothing. This appears in your inbox and thread only: no push, no email. Ask your agent again if you still want this.",
    );
    expect(APPROVAL_STATE_COPY.memberLine).toContain("If nobody decides in time, this expires and the request runs nothing.");
    expect(APPROVAL_NOTIFY_COPY.expired.pushBody).toBe("A request expired before it was decided. It ran nothing.");
    expect(APPROVAL_NOTIFY_COPY.expired.emailSubject).toBe("Soleur: a request expired without being run");
    expect(approvalEmailLines("expired", {})).toContain("This request ran nothing. If you still want it done, ask your agent again in Soleur.");
    for (const s of all) expect(s, s).not.toMatch(/nothing was run|nothing is run/i);
  });

  it("the guard itself bites: a planted outcome word is caught", () => {
    expect("The email was sent.").toMatch(OUTCOME_WORDS);
    expect("Your consent matters").not.toMatch(OUTCOME_WORDS);
    expect("The workflow ran.").toMatch(OUTCOME_WORDS);
    expect("It ran successfully, then ran nothing.").toMatch(OUTCOME_WORDS);
    expect("This request ran nothing.").not.toMatch(OUTCOME_WORDS);
  });

  it("carries 'Released to your agent' and the approved two-state split", () => {
    expect(APPROVAL_COPY.releasedBadge).toBe("Released to your agent");
    expect(APPROVAL_COPY.releasedTitle).toBe("Released, your agent is continuing");
    expect(APPROVAL_COPY.approvedLate).toBe("Approved. Ask your agent again.");
  });

  it("an approval that can no longer be used never invites asking again, and says what to do instead", () => {
    expect(APPROVAL_COPY.approvedUnusable).toBe("Approved, but this approval can no longer be used");
    const line = APPROVAL_STATE_COPY.approvedUnusableLine;
    expect(line).not.toMatch(/asking again|ask (it|your agent) again|is allowed/i);
    expect(line).toMatch(/Owner to revoke it/);
    expect(line).toMatch(/wait for it to expire/);
    expect(line).toMatch(/start a new request/);
    expect(APPROVAL_STATE_COPY.badge.approvedUnusable).not.toMatch(/ask again/i);
  });

  it("the inbox row text never claims an outcome either, for every state of every tool", () => {
    for (const tool of Object.keys(SAMPLES)) {
      const s = SAMPLES[tool];
      const action = canonicalizeAction(tool, s.input, s.server);
      for (const st of ["pending", "approved", "rejected", "revoked", "consumed", "expired", "expired_after_approval"] as const) {
        const t = renderApprovalInboxTitle(action, st, "static");
        // The bound VALUES are the agent's own text (a subject can say anything); the framing words are ours.
        const framing = t.replace(/(to|for|address|commit|branch|in|pull request|into|workflow|on) [^,.]*/g, "");
        expect(framing, t).not.toMatch(OUTCOME_WORDS);
      }
    }
  });
});

describe("notification copy is content-free for every gated tool (privacy notice scope #8532)", () => {
  const ACTION_WORDS = /\b(email|e-mail|reply|commit|commits|branch|repository|repo|pull request|workflow|share link|document|autonomous|setting|recipient|subject|push(ed)? code|github)\b/i;

  it("push title and body name no action", () => {
    for (const k of ["requested", "expired"] as const) {
      expect(APPROVAL_NOTIFY_COPY[k].pushTitle).not.toMatch(ACTION_WORDS);
      expect(APPROVAL_NOTIFY_COPY[k].pushBody).not.toMatch(ACTION_WORDS);
    }
  });

  it("email subject, heading and body lines name no action (the footnote's 'this email' is the medium)", () => {
    for (const k of ["requested", "expired"] as const) {
      expect(APPROVAL_NOTIFY_COPY[k].emailSubject).not.toMatch(ACTION_WORDS);
      expect(APPROVAL_NOTIFY_COPY[k].emailHeading).not.toMatch(ACTION_WORDS);
      for (const l of approvalEmailLines(k, { firstName: "Dana", workspaceName: "Jikigai", expiresAt: "2026-10-29T10:42:00Z" })) {
        expect(l, l).not.toMatch(ACTION_WORDS);
      }
    }
  });

  it("the ONLY interpolations are first name, workspace name and the expiry; nothing else can vary", () => {
    const base = approvalEmailLines("requested", {});
    const withAll = approvalEmailLines("requested", { firstName: "ZZFIRST", workspaceName: "ZZWS", expiresAt: "2026-10-29T10:42:00Z" });
    const joined = withAll.join("\n");
    expect(joined).toContain("ZZFIRST");
    expect(joined).toContain("ZZWS");
    expect(joined).toContain("Thu 29 Oct, 10:42 UTC");
    // Removing exactly those three values yields the no-value text: no other variable part exists.
    expect(joined.replace("ZZFIRST", "").replace("ZZWS", "your workspace").replace(" on Thu 29 Oct, 10:42 UTC", "").replace("Hi ,", "Hi,")).toBe(base.join("\n"));
  });

  it("formats the expiry as an unambiguous UTC date-time and tolerates a bad value", () => {
    expect(formatExpiryDateTimeTz("2026-10-29T10:42:00Z")).toBe("Thu 29 Oct, 10:42 UTC");
    expect(formatExpiryDateTimeTz("nonsense")).toBe("");
    expect(formatExpiryDateTimeTz(null)).toBe("");
  });
});

describe("the autonomous-mode card wording is PROVISIONAL (CPO and CLO sign-off pending)", () => {
  it("is flagged provisional with empty sign-off fields", () => {
    expect(AUTONOMOUS_CARD_COPY_PROVISIONAL.PROVISIONAL).toBe(true);
    expect(AUTONOMOUS_CARD_COPY_PROVISIONAL.signOff).toEqual({ cpo: null, clo: null });
  });
});

describe("shared timing and countdown", () => {
  it("the card's wait minutes equal the server's wait (lockstep)", () => {
    expect(AGENT_WAIT_MINUTES * 60_000).toBe(DEFAULT_WAIT_MS);
    expect(WAIT_FROM_STATE_MODULE).toBe(AGENT_WAIT_MINUTES);
  });

  it("durations in the copy come from the constants, not from a literal in the sentence", () => {
    expect(APPROVAL_STATE_COPY.approvedLateLine(AGENT_WAIT_MINUTES)).toContain(`stopped waiting after ${AGENT_WAIT_MINUTES} minutes`);
    expect(APPROVAL_STATE_COPY.approvedLateLine(9)).toContain("stopped waiting after 9 minutes");
    expect(APPROVAL_STATE_COPY.approvedLateLine(9)).not.toContain("5 minutes");
    expect(APPROVAL_STATE_COPY.detailsRemovedLine(APPROVAL_RETENTION_DAYS)).toContain(`removed ${APPROVAL_RETENTION_DAYS} days after`);
    expect(APPROVAL_STATE_COPY.detailsRemovedLine(7)).toContain("removed 7 days after");
    expect(APPROVAL_STATE_COPY.detailsRemovedLine(7)).not.toContain("30 days");
    // CLO round 2, ruling 6: what is kept is stated exactly (never "Only ..."), and the neutral variant carries no day count.
    for (const t of [APPROVAL_STATE_COPY.detailsRemovedLine(7), APPROVAL_STATE_COPY.detailsRemovedNeutralLine]) {
      expect(t, t).not.toContain("Only");
      expect(t, t).toContain("We keep the kind of action, its status and its times, and, unless that person's account has been erased, who asked and who decided.");
    }
    expect(APPROVAL_STATE_COPY.detailsRemovedNeutralLine).toBe(
      "The action details have been removed. We keep the kind of action, its status and its times, and, unless that person's account has been erased, who asked and who decided.",
    );
    expect(APPROVAL_STATE_COPY.detailsRemovedNeutralLine).not.toMatch(/\d/);
  });

  it("the retention days equal the scrub interval in migration 180 (lockstep)", () => {
    const sql = readFileSync(new URL("../../supabase/migrations/180_approval_request.sql", import.meta.url), "utf8");
    expect(sql).toContain(`interval '${APPROVAL_RETENTION_DAYS} days'`);
  });

  it("formats the expiry chip: hours and minutes, amber under an hour, Expired past it", () => {
    const now = Date.parse("2026-10-28T10:00:00Z");
    expect(formatExpiry("2026-10-29T09:41:00Z", now)).toEqual({ text: "Expires in 23h 41m", urgent: false, past: false });
    expect(formatExpiry("2026-10-28T10:38:00Z", now)).toEqual({ text: "Expires in 38m", urgent: true, past: false });
    expect(formatExpiry("2026-10-28T09:59:00Z", now)).toEqual({ text: "Expired", urgent: true, past: true });
    expect(formatExpiry("bad", now).text).toBe("");
  });
});

// #11637 PR-3a (AC-A6, AC-A19): the credential vend card copy follows the same rules, and says what happened to the GitHub
// access in every decided state without claiming an outcome ("pushed", "succeeded" included).
// #14893: a merge is the one action whose end the server sees, so its card may name it, in the state GitHub's answer leads to and nowhere else.
describe("merge card copy (MERGE_CARD_COPY)", () => {
  it("claims an outcome only in the result of a merge GitHub confirmed", () => {
    const { merged, badge, ...rest } = MERGE_CARD_COPY;
    expect(badge.merged).toBe("Merged");
    expect(merged.line("trunk", "10:42")).toMatch(/^GitHub confirmed the merge at 10:42\./);
    const all = collect(rest);
    expect(all.length).toBeGreaterThan(50);
    for (const s of all) {
      expect(s, s).not.toMatch(/\bis merged into\b|GitHub confirmed|\b(sent|executed|delivered)\b/i);
      // "none ran for this version" is about the repository's workflows.
      expect(s.replace("none ran for this version", ""), s).not.toMatch(/\bran\b/i);
    }
  });

  it("carries the binding sentences of the CLO ruling in these words (K1, K5)", () => {
    expect(MERGE_CARD_COPY.notice.workflow_files_changed.body).toBe(
      "This pull request changes automatic steps on GitHub (workflows). After the merge, they may be able to change, merge or release code without asking you.",
    );
    expect(MERGE_CARD_COPY.helper.savedAs).toContain(
      "If you approve, the merge commit will carry an approval number. It contains no name. Soleur cannot remove it later. Anyone who can open the repository can read both.",
    );
  });
});

describe("credential vend card copy (VEND_CARD_COPY)", () => {
  const VEND_OUTCOME = /\b(sent|executed|delivered|pushed|succeeded|done)\b|\bran\b(?! nothing\b)/i;
  const vendStrings = (): string[] => {
    const out: string[] = [];
    const walk = (v: unknown) => {
      if (typeof v === "string") out.push(v);
      else if (typeof v === "function") {
        for (const args of [["push"], ["request"], [3], ["example-org/site"], ["Create", "/repos/x/y/z", "x/y"], ["push to x", "push"]] as unknown[][]) {
          try {
            const r = (v as (...a: unknown[]) => unknown)(...args);
            if (typeof r === "string") out.push(r);
          } catch {
            /* wrong arity or type for this probe */
          }
        }
      } else if (v && typeof v === "object") Object.values(v).forEach(walk);
    };
    walk(VEND_CARD_COPY);
    return out;
  };

  it("walks a non-trivial set of strings", () => {
    expect(vendStrings().length).toBeGreaterThan(80);
  });

  it("claims no outcome and never says the agent never receives the token", () => {
    for (const s of vendStrings()) {
      expect(s, s).not.toMatch(VEND_OUTCOME);
      expect(s, s).not.toMatch(/never receives your token/i);
    }
  });

  it("the 409 copy tells the Owner to reload and decide again, and that the access was not used", () => {
    expect(VEND_CARD_COPY.stale.body("push")).toContain("Reload to see the current request, then decide again");
    expect(VEND_CARD_COPY.stale.body("request")).toContain("Your GitHub access was not used for this request");
  });

  it("every decided line names the state of the GitHub access", () => {
    for (const what of ["push", "request"] as const) {
      expect(VEND_CARD_COPY.deniedLine(what)).toMatch(/was not used/);
      expect(VEND_CARD_COPY.deniedLine(what)).toMatch(/for 1 hour/);
      // CTO F58: the card does not claim the agent was told (it may never retry), and a revoke names the same block.
      expect(VEND_CARD_COPY.deniedLine(what)).not.toMatch(/agent was told/i);
      expect(VEND_CARD_COPY.expiredLine(what)).toMatch(/was not used/);
      expect(VEND_CARD_COPY.revokedLine(what)).toMatch(/can't be used/);
      expect(VEND_CARD_COPY.revokedLine(what)).toMatch(/refused in this conversation for 1 hour/);
      expect(VEND_CARD_COPY.revokeHint(what)).toMatch(/refused in this conversation for 1 hour/);
      expect(VEND_CARD_COPY.usedLine(what)).toMatch(/was used once/);
      expect(VEND_CARD_COPY.usedLine(what)).toMatch(/does not report whether GitHub accepted it/);
    }
  });
});

// #11637 PR-3b2 AC-B16 (CPO P-e, Q1; copywriter C4 2026-12-11): the approving-unavailable strings, pinned once, after the
// copywriter pass, and held to the copy deck rows byte for byte (with `{push / request}` filled).
describe("credential vend card copy: approving unavailable (broker_off, AC-B16)", () => {
  const deckRow = (label: string): string => {
    const line = DECK.split("\n").find((l) => l.includes(`| ${label}`));
    expect(line, label).toBeDefined();
    const cells = line!.split(" | ");
    return cells[cells.length - 1].replace(/ \|$/, "");
  };
  const fill = (t: string, what: string) => t.replaceAll("{push / request}", what);

  it("the exact strings", () => {
    expect(VEND_CARD_COPY.brokerOff.title).toBe("Your approval was not recorded");
    expect(VEND_CARD_COPY.brokerOff.body("push")).toBe(
      "Approving requests to use your GitHub access isn't available for this workspace right now. Your GitHub access was not used for this push. You can still deny it, or let it expire on its own.",
    );
    expect(VEND_CARD_COPY.brokerOff.pendingNote("request")).toBe(
      "Approving isn't available for this workspace right now, so this page shows only Deny. Your GitHub access was not used for this request. If you do nothing, the request expires on its own.",
    );
    // CPO review P7 (2026-12-11, supersedes Q1): no "a retry by your agent would be refused", which is false with the flag off.
    expect(VEND_CARD_COPY.brokerOff.approvedTitle("push")).toBe("Approved. This approval can't be used right now.");
    expect(VEND_CARD_COPY.brokerOff.approvedLine("push", "Oct 28, 10:54 UTC")).toBe(
      "Approving requests to use your GitHub access isn't available for this workspace right now, so this approval can't be used yet and has not been used. If approving becomes available again before this approval expires at Oct 28, 10:54 UTC, your agent can use it once, for this exact push, but only in this same conversation. Revoke the approval to stop that.",
    );
  });

  it("each string equals its copy deck row", () => {
    for (const what of ["push", "request"] as const) {
      expect(VEND_CARD_COPY.brokerOff.title).toBe(deckRow("Approving unavailable (`broker_off`, AC-B16"));
      expect(VEND_CARD_COPY.brokerOff.body(what)).toBe(fill(deckRow("Approving unavailable (`broker_off`), alert body"), what));
      expect(VEND_CARD_COPY.brokerOff.pendingNote(what)).toBe(fill(deckRow("Pending, approving unavailable"), what));
      expect(VEND_CARD_COPY.brokerOff.approvedTitle(what)).toBe(fill(deckRow("Approved, approving unavailable, title"), what));
      expect(VEND_CARD_COPY.brokerOff.approvedLine(what, "{time}")).toBe(fill(deckRow("Approved, approving unavailable, line"), what));
    }
  });

  it("the alert shares the out-of-date alert's title (one slot, one title) and every string says the access state", () => {
    expect(VEND_CARD_COPY.brokerOff.title).toBe(VEND_CARD_COPY.stale.title);
    for (const what of ["push", "request"] as const) {
      expect(VEND_CARD_COPY.brokerOff.body(what)).toContain(`Your GitHub access was not used for this ${what}.`);
      expect(VEND_CARD_COPY.brokerOff.pendingNote(what)).toContain(`Your GitHub access was not used for this ${what}.`);
      // The approval can still be used later, so the approved line never says "was not used" (final).
      expect(VEND_CARD_COPY.brokerOff.approvedLine(what, "t")).toContain("so this approval can't be used yet and has not been used.");
      expect(VEND_CARD_COPY.brokerOff.approvedLine(what, "t")).toContain(`your agent can use it once, for this exact ${what}, but only in this same conversation.`);
      expect(VEND_CARD_COPY.brokerOff.approvedLine(what, "t")).not.toMatch(/was not used|would be refused/);
      expect(VEND_CARD_COPY.brokerOff.approvedLine(what, "t")).toMatch(/Revoke the approval to stop that\.$/);
    }
  });
});

it("the force-push line for a history Soleur could not confirm equals its signed copy deck row", () => {
  const rows = [...DECK.matchAll(/^\| Card \| Warning: force-push, history not confirmed .*? \| (.+) \|$/gm)].map((m) => m[1]);
  expect(rows).toEqual([VEND_CARD_COPY.warning.forcePushUnconfirmed]);
});

// #13618 part 1: the copywriter signed the deck, so an inbox title that leaves its row is unsigned copy.
describe("credential vend inbox titles equal their copy deck rows", () => {
  const PUSH = "push to {n} {branch / branches} in {owner/repo}";
  const REST = "{verb, lower case} `{path}` in {owner/repo}";
  const titles = new Map([...DECK.matchAll(/^\| Inbox \| (.+?) \| (.+) \|$/gm)].filter((m) => !/sub-line|hint/.test(m[1])).map((m) => [m[1].replace(/ \(copywriter .*\)$/, ""), m[2]]));
  const I = VEND_CARD_COPY.inbox;

  it.each(["push", "request"] as const)("every title row, for a %s", (kind) => {
    const what = `{${PUSH} / ${REST}}`;
    const signed = (label: string) => titles.get(label)?.replace("{push / request}", kind);
    const produced: ReadonlyArray<[string, string]> = [
      ["Needs you, git push title", I.pending(PUSH)],
      ["Needs you, REST title", I.pending(REST)],
      ["FYI, expired", I.expired(what, kind)],
      ["FYI, approved but never used", I.expiredAfterApproval(what, kind)],
      ["FYI, approved", I.approved(what)],
      ["FYI, denied", I.rejected(what)],
      ["FYI, revoked", I.revoked(what)],
      ["FYI, used", I.consumed(what)],
    ];
    for (const [label, text] of produced) expect(text, label).toBe(signed(label));
    expect([...titles.keys()]).toEqual(produced.map(([label]) => label));
  });

  it("the two item phrases fill the rows' placeholder", () => {
    expect(I.pushWhat(1, "acme/widgets")).toBe("push to 1 branch in acme/widgets");
    expect(I.pushWhat(2, "acme/widgets")).toBe("push to 2 branches in acme/widgets");
    expect(I.restWhat("Create", "/repos/acme/widgets/pulls", "acme/widgets")).toBe("create /repos/acme/widgets/pulls in acme/widgets");
  });
});

// #13872: the strings of the REST content block, held to their copy deck rows byte for byte.
describe("credential vend card copy: the content of a REST write (#13872)", () => {
  const deckRow = (label: string): string => {
    const lines = DECK.split("\n").filter((l) => l.startsWith(`| Card + landing | REST content (#13872), ${label}`));
    expect(lines, label).toHaveLength(1);
    return lines[0].split(" | ").at(-1)!.replace(/ \|$/, "");
  };
  const B = VEND_CARD_COPY.bodyBlock;
  const L = VEND_CARD_COPY.label;

  it.each<[string, string]>([
    ["heading", B.heading],
    ["introduction", B.intro],
    ["pull request scope", B.prScope],
    ["pull request field labels", [L.prTitle, L.prHead, L.prBase, L.prDraft, L.prMaintainerEdits, L.prDescription].join(" / ")],
    ["comment field label", L.comment],
    ["a setting's value", [B.yes, B.no, B.notSet].join(" / ")],
    ["From branch helper", B.headOwner],
    ["description not in the request", B.descriptionAbsent],
    ["description empty", B.descriptionEmpty],
    ["comment empty", B.commentEmpty],
    ["fingerprint helper", VEND_CARD_COPY.helper.bodyFingerprint],
    ["content missing from the card", B.missing],
  ])("%s equals its copy deck row", (label, text) => {
    expect(text).toBe(deckRow(label));
  });

  it("the size line equals its row, with a singular line and character", () => {
    const row = deckRow("size line");
    expect(B.size(24, 771)).toBe(row.replace("{n}", "24").replace("{m}", "771"));
    expect(B.size(1, 1)).toBe(row.replace("{n} lines", "1 line").replace("{m} characters", "1 character"));
  });

  it("every row of the block has a string here (12 single rows and the size line)", () => {
    expect(DECK.split("\n").filter((l) => l.includes("| REST content (#13872), "))).toHaveLength(13);
  });

  it("the audience sentence never promises a closed audience (CLO L13)", () => {
    expect(B.intro).not.toMatch(/only (people|those|anyone)/i);
  });
});
