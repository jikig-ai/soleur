/**
 * #11637 PR-3a tasks 4.1 and 4.2 (AC-A3, AC-A6, AC-A19, AC-A21, AC-L1): the credential vend card. The view is the real
 * server render of a real vend action (canonicalizeVendAction -> renderApprovalView), so these rows test what an Owner
 * would read. Synthesized data only.
 */
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { ApprovalRequestCard, type ApprovalRequestCardProps } from "@/components/chat/approval-request-card";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { VEND_CARD_COPY, formatExpiryDateTimeTz } from "@/lib/approval-copy";
import { warnSilentFallback } from "@/lib/client-observability";
import { SAMPLES, TOOLS } from "../approval/fixtures";
import { COMMENT_BODY_TEXT, PR_BODY_TEXT, restVend, type VendRestFixtureEndpoint } from "../helpers/vend-rest-fixture";

vi.mock("@/lib/client-observability", () => ({ warnSilentFallback: vi.fn(), reportSilentFallback: vi.fn() }));

const APPROVAL_ID = "00000000-0000-4000-8000-000000000006";
const NOW = Date.parse("2026-10-28T10:00:00Z");
const HASH = "ab".repeat(32);
const Z = "0".repeat(40);
const A = "4be07d1c9f2a8e6b3d5c7a9e1f0b2d4c6a8e0f13";
const B = "7d2e9f0a1b3c5d7e9f1a2b4c6d8e0f1a3b5c7d9e";

const push = (over: Record<string, unknown> = {}) =>
  renderApprovalView(
    canonicalizeVendAction("git-push", "github.com", {
      repository: "example-org/site",
      updates: [{ ref: "refs/heads/main", old: A, new: B, fast_forward: "yes" }],
      capabilities: ["report-status", "atomic"],
      push_options: [],
      ...over,
    }),
  );
const REPO = "example-org/site";
/** A pull request by default; `bodyText` is the literal JSON body (#13872). */
const rest = (o: { endpoint?: VendRestFixtureEndpoint; bodyText?: string; repository?: string; path?: string } = {}) => {
  const { path, ...of } = o;
  const { fields } = restVend({ endpoint: "pull-request", repository: REPO, ...of });
  return renderApprovalView(canonicalizeVendAction("rest", "api.github.com", { ...fields, ...(path ? { path } : {}) }));
};

function props(over: Partial<ApprovalRequestCardProps> = {}): ApprovalRequestCardProps {
  return {
    approvalId: APPROVAL_ID,
    view: push(),
    status: "pending",
    expiresAt: "2026-10-28T10:54:00Z",
    requestCount: 1,
    viewerRole: "owner",
    agentWaiting: false,
    actionSha256: HASH,
    onDecide: vi.fn(() => true),
    now: () => NOW,
    ...over,
  };
}
const text = () => screen.getByTestId("approval-request-card").textContent ?? "";
const warnings = () => screen.queryAllByTestId("vend-warning").map((w) => w.getAttribute("data-warning-kind"));

afterEach(() => cleanup());

describe("pending vend card: outcome-first title, every bound value in full (AC-A6)", () => {
  it("one branch update: 'Push to main in owner/repo', the deck sub-line, no 'stopped waiting' line, the info line", () => {
    render(<ApprovalRequestCard {...props()} />);
    expect(screen.getByRole("heading").textContent).toBe("Push to main in example-org/site");
    expect(screen.getByTestId("approval-subline").textContent).toBe(VEND_CARD_COPY.subLine);
    expect(text()).not.toMatch(/stopped waiting/);
    expect(screen.getByTestId("approval-info").textContent).toBe(VEND_CARD_COPY.info.push);
    for (const v of ["example-org/site", "github.com", "refs/heads/main", A, B, "report-status", "atomic"]) expect(text()).toContain(v);
    expect(text()).not.toMatch(/never receives your token/i);
  });

  it("create, delete and several branches have their own titles", () => {
    const { unmount } = render(<ApprovalRequestCard {...props({ view: push({ updates: [{ ref: "refs/heads/feat", old: Z, new: B }] }) })} />);
    expect(screen.getByRole("heading").textContent).toBe("Create branch feat in example-org/site");
    unmount();
    const r2 = render(<ApprovalRequestCard {...props({ view: push({ updates: [{ ref: "refs/heads/old", old: A, new: Z }] }) })} />);
    expect(screen.getByRole("heading").textContent).toBe("Delete branch old in example-org/site");
    r2.unmount();
    render(
      <ApprovalRequestCard
        {...props({
          view: push({
            updates: [
              { ref: "refs/heads/a", old: Z, new: B },
              { ref: "refs/heads/b", old: A, new: B, fast_forward: "yes" },
            ],
          }),
        })}
      />,
    );
    expect(screen.getByRole("heading").textContent).toBe("Push changes to 2 branches in example-org/site");
  });

  it("a REST title takes its verb from the method (POST is the only one, CTO F52)", () => {
    const { unmount } = render(<ApprovalRequestCard {...props({ view: rest() })} />);
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe("Create /repos/example-org/site/pulls in example-org/site");
    unmount();
    render(<ApprovalRequestCard {...props({ view: rest({ endpoint: "issue-comment", path: "/repos/example-org/site/issues/42/comments" }) })} />);
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe("Create /repos/example-org/site/issues/42/comments in example-org/site");
    expect(text()).toContain(restVend({ bodyText: COMMENT_BODY_TEXT }).fields.body_sha256);
    expect(text()).toContain(VEND_CARD_COPY.helper.bodyFingerprint);
    expect(text()).toContain(VEND_CARD_COPY.helper.bodyFootnote);
    expect(text()).not.toContain("Not shown.");
  });
});

describe("destructive warnings: one block per risk (AC-A6, CTO F51)", () => {
  it("an ordinary fast-forward update has no warning and no FORCE-PUSH chip", () => {
    render(<ApprovalRequestCard {...props()} />);
    expect(warnings()).toEqual([]);
    expect(text()).not.toContain("FORCE-PUSH");
  });

  it("a non-fast-forward update shows the FORCE-PUSH chip and the force-push warning; the card is danger-tinted", () => {
    render(<ApprovalRequestCard {...props({ view: push({ updates: [{ ref: "refs/heads/main", old: A, new: B, fast_forward: "no" }] }) })} />);
    expect(warnings()).toEqual(["force-push"]);
    expect(text()).toContain("FORCE-PUSH");
    expect(text()).toContain("Overwrites the history of main");
    expect(text()).not.toContain(VEND_CARD_COPY.warning.forcePushUnconfirmed);
    expect(screen.getByTestId("approval-request-card").className).toMatch(/border-red/);
  });

  it("an update whose history could not be confirmed is shown as a force-push, with the extra line", () => {
    render(<ApprovalRequestCard {...props({ view: push({ updates: [{ ref: "refs/heads/main", old: A, new: B, fast_forward: "unknown" }] }) })} />);
    expect(warnings()).toEqual(["force-push"]);
    expect(text()).toContain(VEND_CARD_COPY.warning.forcePushUnconfirmed);
  });

  it("force-push, deletion and creation together: two warnings in change order, creation is a chip only", () => {
    render(
      <ApprovalRequestCard
        {...props({
          view: push({
            updates: [
              { ref: "refs/heads/main", old: A, new: B, fast_forward: "no" },
              { ref: "refs/heads/old/pricing", old: A, new: Z },
              { ref: "refs/heads/preview", old: Z, new: B },
            ],
          }),
        })}
      />,
    );
    expect(warnings()).toEqual(["force-push", "branch-delete"]);
    expect(text()).toContain("Deletes the branch old/pricing");
    expect(text()).toContain("CREATES BRANCH");
    expect(text()).toContain(VEND_CARD_COPY.zeroSha);
  });

  it("a REST request has no warning and the card is not danger-tinted (no destructive method is accepted, CTO F52)", () => {
    render(<ApprovalRequestCard {...props({ view: rest() })} />);
    expect(warnings()).toEqual([]);
    expect(screen.getByTestId("approval-request-card").className).not.toMatch(/border-red/);
  });
});

describe("never cut without an expand control (AC-A6)", () => {
  it("16 push options show 12 and 'Show 4 more lines'; expanding shows all 16", () => {
    const opts = Array.from({ length: 16 }, (_, i) => `opt-${String(i).padStart(2, "0")}`);
    render(<ApprovalRequestCard {...props({ view: push({ push_options: opts }) })} />);
    expect(text()).toContain("opt-11");
    expect(text()).not.toContain("opt-12");
    const more = screen.getByTestId("vend-show-more");
    expect(more.textContent).toBe("Show 4 more lines");
    fireEvent.click(more);
    for (const o of opts) expect(text()).toContain(o);
    expect(screen.queryByTestId("vend-show-more")).toBeNull();
  });

  it("the longest accepted path is shown in full", () => {
    const repository = `${"o".repeat(39)}/${"r".repeat(100)}`;
    const path = `/repos/${repository}/issues/9999999999/comments`;
    render(<ApprovalRequestCard {...props({ view: rest({ endpoint: "issue-comment", repository, path }) })} />);
    expect(text()).toContain(path);
  });
});

describe("hash echo (AC-A3, CTO F15)", () => {
  it("Approve sends exactly the hash the server sent with this view", async () => {
    const onDecide = vi.fn(() => true);
    render(<ApprovalRequestCard {...props({ onDecide })} />);
    fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(1));
    expect(onDecide).toHaveBeenCalledWith("approve", HASH);
  });

  it("Deny never sends a hash", async () => {
    const onDecide = vi.fn(() => true);
    render(<ApprovalRequestCard {...props({ onDecide })} />);
    fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(1));
    expect(onDecide.mock.calls[0]).toEqual(["deny"]);
  });

  it("a tool-call card never sends a hash, even if one is passed", async () => {
    const onDecide = vi.fn(() => true);
    const s = SAMPLES[TOOLS.emailSend];
    render(<ApprovalRequestCard {...props({ onDecide, agentWaiting: true, view: renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server)) })} />);
    fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(1));
    expect(onDecide.mock.calls[0]).toEqual(["approve"]);
  });
});

describe("out of date (409, AC-A19)", () => {
  it("shows the deck's alert, offers Deny and Reload request, and no Approve", () => {
    render(<ApprovalRequestCard {...props({ decideOutcome: "stale" })} />);
    expect(screen.getByTestId("vend-stale").textContent).toContain(VEND_CARD_COPY.stale.title);
    expect(screen.getByTestId("vend-stale").textContent).toContain("Reload to see the current request, then decide again");
    expect(screen.getByTestId("vend-stale").textContent).toContain("Your GitHub access was not used for this push");
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByRole("button", { name: "Deny" })).toBeTruthy();
    expect(screen.getByTestId("vend-reload").textContent).toBe(VEND_CARD_COPY.stale.reload);
    expect(text()).toContain(VEND_CARD_COPY.stale.footer);
  });
});

describe("decided states say what happened to the GitHub access (AC-A6)", () => {
  it.each([
    ["rejected", VEND_CARD_COPY.deniedLine("push")],
    ["expired", VEND_CARD_COPY.expiredLine("push")],
    ["consumed", VEND_CARD_COPY.usedLine("push")],
    ["approved", VEND_CARD_COPY.approvedLine("push")],
  ] as const)("%s", (status, line) => {
    render(<ApprovalRequestCard {...props({ status })} />);
    expect(text()).toContain(line);
    expect(text()).not.toMatch(/\b(pushed|sent|executed|delivered|succeeded)\b/i);
  });

  it("an approved vend card is 'Approved · one use' with the vend revoke hint", () => {
    render(<ApprovalRequestCard {...props({ status: "approved" })} />);
    expect(screen.getByTestId("approval-badge").textContent).toBe(VEND_CARD_COPY.badge.approved);
    expect(screen.getByTestId("approval-revoke").textContent).toContain(VEND_CARD_COPY.revokeHint("push"));
  });

  it.each([
    [true, VEND_CARD_COPY.approvedLateNeutral("push")],
    [false, VEND_CARD_COPY.approvedTitle("push")],
  ])("an approved vend card the agent does not wait for: the title follows what is known about the wait (unknown: %s)", (agentWaitUnknown, title) => {
    render(<ApprovalRequestCard {...props({ status: "approved", agentWaitUnknown })} />);
    expect(screen.getByRole("heading").textContent).toBe(title);
  });

  it("an approved row whose agent is still waiting (state `released`) is NOT 'used': approved title, line and badge", () => {
    render(<ApprovalRequestCard {...props({ status: "approved", agentWaiting: true })} />);
    expect(text()).not.toContain(VEND_CARD_COPY.usedLine("push"));
    expect(text()).toContain(VEND_CARD_COPY.approvedTitle("push"));
    expect(text()).toContain(VEND_CARD_COPY.approvedLine("push"));
    expect(screen.getByTestId("approval-badge").textContent).toBe(VEND_CARD_COPY.badge.approved);
  });

  it("a consumed vend card says 'Used once', never the tool-call 'Released to your agent'", () => {
    render(<ApprovalRequestCard {...props({ status: "consumed" })} />);
    expect(screen.getByTestId("approval-badge").textContent).toBe(VEND_CARD_COPY.badge.used);
    expect(text()).not.toMatch(/released to your agent/i);
  });
});

describe("member views (AC-A21)", () => {
  it("a member who did not request it sees the redacted waiting card: no action text, no buttons", () => {
    render(<ApprovalRequestCard {...props({ view: null, viewerRole: "member", actionSha256: undefined })} />);
    expect(text()).not.toMatch(/example-org|main|github\.com/);
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
  });
});

describe("newer-request targets (CTO F59)", () => {
  it("a push's targets are the repository, then its refs as a set: update order does not change them", () => {
    const one = { ref: "refs/heads/b", old: Z, new: B };
    const two = { ref: "refs/heads/a", old: A, new: B, fast_forward: "yes" };
    expect(push({ updates: [one, two] }).vend?.targets).toEqual(["example-org/site", "refs/heads/a", "refs/heads/b"]);
    expect(push({ updates: [two, one] }).vend?.targets).toEqual(push({ updates: [one, two] }).vend?.targets);
  });
  it("a request's targets are the repository, the method and the path", () => {
    expect(rest().vend?.targets).toEqual(["example-org/site", "POST", "/repos/example-org/site/pulls"]);
  });
});

describe("broker off (AC-B16, CPO P-e, frame 03C)", () => {
  it("a broker_off answer shows the deck's alert (role=alert, title and body) with Deny only: no Approve, no Reload, no footer hint", () => {
    render(<ApprovalRequestCard {...props({ decideOutcome: "broker_off" })} />);
    const alert = screen.getByTestId("vend-broker-off");
    expect(alert.getAttribute("role")).toBe("alert");
    expect(alert.textContent).toContain(VEND_CARD_COPY.brokerOff.title);
    expect(alert.textContent).toContain(VEND_CARD_COPY.brokerOff.body("push"));
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe("pending_owner");
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.queryByTestId("vend-reload")).toBeNull();
    expect(screen.queryByTestId("vend-stale")).toBeNull();
    expect(screen.getByRole("button", { name: "Deny" })).toBeTruthy();
    expect(text()).not.toContain(VEND_CARD_COPY.stale.footer);
    expect(text()).not.toContain(VEND_CARD_COPY.singleUse.push);
    expect(screen.queryByTestId("approval-decide-error")).toBeNull();
    // CPO 2026-12-11: no info line beside the broker alert (it promises what Approve would do); the bound block stays.
    expect(screen.queryByTestId("approval-info")).toBeNull();
    expect(text()).not.toContain(VEND_CARD_COPY.info.push);
    expect(text()).toContain("example-org/site");
  });

  it("control: the out-of-date (409) state keeps its info line, because Reload brings Approve back", () => {
    render(<ApprovalRequestCard {...props({ decideOutcome: "stale" })} />);
    expect(screen.getByTestId("approval-info").textContent).toBe(VEND_CARD_COPY.info.push);
  });

  it("the REST card names a request", () => {
    render(<ApprovalRequestCard {...props({ view: rest(), decideOutcome: "broker_off" })} />);
    expect(screen.getByTestId("vend-broker-off").textContent).toContain(VEND_CARD_COPY.brokerOff.body("request"));
  });

  it("an Approve the server refuses with broker_off moves focus to Deny; Deny then sends the plain deny", async () => {
    const onDecide = vi.fn(() => true);
    const { rerender } = render(<ApprovalRequestCard {...props({ onDecide })} />);
    fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(1));
    rerender(<ApprovalRequestCard {...props({ onDecide, decideOutcome: "broker_off" })} />);
    // #14596: with nothing in flight the button is not locked again, also when the same card is sent once more.
    expect((screen.getByRole("button", { name: "Deny" }) as HTMLButtonElement).disabled).toBe(false);
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole("button", { name: "Deny" })));
    fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(2));
    expect(onDecide.mock.calls[1]).toEqual(["deny"]);
  });

  it("a tool-call card never shows the broker alert (the server sends broker_off for vend rows only)", () => {
    const s = SAMPLES[TOOLS.emailSend];
    render(<ApprovalRequestCard {...props({ decideOutcome: "broker_off", view: renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server)) })} />);
    expect(screen.queryByTestId("vend-broker-off")).toBeNull();
  });
});

describe("approving unavailable on the landing page (AC-B16, CPO P-e, frames 03D and 03E)", () => {
  it("pending with canApprove false: Deny only, the pending note in the info slot (not an alert), no footer hint, the countdown kept", () => {
    render(<ApprovalRequestCard {...props({ layout: "landing", canApprove: false })} />);
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByRole("button", { name: "Deny" })).toBeTruthy();
    const info = screen.getByTestId("approval-info");
    expect(info.textContent).toBe(VEND_CARD_COPY.brokerOff.pendingNote("push"));
    expect(info.getAttribute("role")).toBeNull();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(text()).not.toContain(VEND_CARD_COPY.singleUse.push);
    expect(text()).not.toContain(VEND_CARD_COPY.info.push);
    expect(screen.getByTestId("approval-expiry")).toBeTruthy();
  });

  it("approved with canApprove false: the approved-but-unavailable title and line with the expiry time, the badge and Revoke kept", () => {
    render(<ApprovalRequestCard {...props({ layout: "landing", canApprove: false, status: "approved" })} />);
    expect(screen.getByRole("heading").textContent).toBe(VEND_CARD_COPY.brokerOff.approvedTitle("push"));
    expect(screen.getByTestId("approval-info").textContent).toBe(VEND_CARD_COPY.brokerOff.approvedLine("push", formatExpiryDateTimeTz("2026-10-28T10:54:00Z")));
    expect(text()).not.toContain(VEND_CARD_COPY.approvedLine("push"));
    expect(text()).not.toContain(VEND_CARD_COPY.approvedLateNeutral("push"));
    expect(screen.getByTestId("approval-badge").textContent).toBe(VEND_CARD_COPY.badge.approved);
    expect(screen.getByTestId("approval-revoke").textContent).toContain(VEND_CARD_COPY.revokeHint("push"));
    expect(screen.queryByTestId("approval-expiry")).toBeNull();
  });

  it("canApprove false changes nothing for a decided, used or expired row", () => {
    for (const status of ["rejected", "consumed", "expired"] as const) {
      render(<ApprovalRequestCard {...props({ layout: "landing", canApprove: false, status })} />);
      expect(text()).not.toContain(VEND_CARD_COPY.brokerOff.approvedTitle("push"));
      cleanup();
    }
  });

  it("canApprove false on a tool-call card changes nothing (the page passes it for vend rows only)", () => {
    const s = SAMPLES[TOOLS.emailSend];
    render(<ApprovalRequestCard {...props({ layout: "landing", canApprove: false, view: renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server)) })} />);
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
  });
});

// #13872: what the approval covers, shown whole. The view is always the real server render of a real action.
describe("the body of a REST write (#13872)", () => {
  const C = VEND_CARD_COPY.bodyBlock;
  const L = VEND_CARD_COPY.label;
  const region = () => screen.getByTestId("vend-body");
  /** The value cell of a labelled row in the body block. */
  const cell = (label: string): HTMLElement => {
    const dt = [...region().querySelectorAll("dt")].filter((d) => d.textContent === label);
    expect(dt, label).toHaveLength(1);
    return dt[0].nextElementSibling as HTMLElement;
  };
  const box = (label: string) => within(region()).getByRole("region", { name: label });
  const show = (view: ApprovalRequestCardProps["view"], over: Partial<ApprovalRequestCardProps> = {}) => render(<ApprovalRequestCard {...props({ view, ...over })} />);
  const pr = (members: string) => rest({ bodyText: `{"title":"Fix the form","head":"feat/form","base":"main"${members}}` });
  const comment = (json: string) => rest({ endpoint: "issue-comment", bodyText: `{"body":${json}}` });
  const withoutBody = (view: NonNullable<ApprovalRequestCardProps["view"]>) => {
    const { body: _body, ...vend } = view.vend as NonNullable<typeof view.vend>;
    return { ...view, vend };
  };

  it("a pull request shows its six rows, the heading, the intro and the scope sentence, last in the bound block and outside the live region", () => {
    show(pr(',"body":"Adds a check.","draft":true,"maintainer_can_modify":false'));
    expect([...region().querySelectorAll("dt")].map((d) => d.textContent)).toEqual([L.prTitle, L.prHead, L.prBase, L.prDraft, L.prMaintainerEdits, L.prDescription]);
    expect(cell(L.prTitle).textContent).toBe("Fix the form");
    expect(cell(L.prHead).textContent).toBe("feat/form");
    expect(cell(L.prBase).textContent).toBe("main");
    expect(cell(L.prDraft).textContent).toBe(C.yes);
    expect(cell(L.prMaintainerEdits).textContent).toBe(C.no);
    expect(box(L.prDescription).textContent).toBe("Adds a check.");
    for (const s of [C.heading, C.intro, C.prScope]) expect(region().textContent).toContain(s);
    const bound = screen.getByTestId("approval-bound-block");
    expect(bound.lastElementChild).toBe(region());
    expect(region().closest("[aria-live]")).toBeNull();
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
  });

  it("a comment shows its text only, without the pull request sentence", () => {
    show(comment('"Looks good."'));
    expect([...region().querySelectorAll("dt")].map((d) => d.textContent)).toEqual([L.comment]);
    expect(box(L.comment).textContent).toBe("Looks good.");
    expect(region().textContent).not.toContain(C.prScope);
  });

  it("a setting that was not sent says so; it never names a GitHub default", () => {
    show(pr(""));
    expect(cell(L.prDraft).textContent).toBe(C.notSet);
    expect(cell(L.prMaintainerEdits).textContent).toBe(C.notSet);
  });

  it("a description that is absent, empty or the word none are three structures; typed text cannot imitate a fixed sentence", () => {
    const kinds = ["", ',"body":""', ',"body":"none"', `,"body":${JSON.stringify(C.descriptionAbsent)}`].map((m) => {
      const { unmount } = show(pr(m));
      const c = cell(L.prDescription);
      const out = { boxes: c.querySelectorAll('[role="region"]').length, note: c.querySelectorAll('[data-testid="vend-body-note"]').length, text: c.textContent };
      unmount();
      return out;
    });
    expect(kinds).toEqual([
      { boxes: 0, note: 1, text: C.descriptionAbsent },
      { boxes: 0, note: 1, text: C.descriptionEmpty },
      { boxes: 1, note: 0, text: `none${C.size(1, 4)}` },
      { boxes: 1, note: 0, text: `${C.descriptionAbsent}${C.size(1, C.descriptionAbsent.length)}` },
    ]);
  });

  it("an empty comment says so", () => {
    show(comment('""'));
    expect(cell(L.comment).textContent).toBe(C.commentEmpty);
    expect(within(region()).queryByRole("region")).toBeNull();
  });

  it("the account helper shows for user:branch only", () => {
    const { unmount } = show(rest({ bodyText: '{"title":"T","head":"someone:main","base":"main"}' }));
    expect(cell(L.prHead).textContent).toBe(`someone:main${C.headOwner}`);
    unmount();
    show(pr(""));
    expect(region().textContent).not.toContain(C.headOwner);
  });

  it.each([
    ["one long line", JSON.stringify("x".repeat(9_000)), 1, 9_000],
    ["500 blank lines, then text", JSON.stringify(`${"\n".repeat(500)}hidden at the end`), 501, 517],
    ["one character", '"a"', 1, 1],
    ["characters are code points", '"\u{1F600}b"', 1, 2],
    ["a hidden character counts as one", '"a\\u200bb"', 1, 3],
  ])("the size line sits outside the box and is right: %s", (_n, json, lines, chars) => {
    show(comment(json));
    const b = box(L.comment);
    expect(b.textContent).not.toContain("in total");
    expect(b.nextElementSibling?.textContent).toBe(C.size(lines, chars));
    expect(document.getElementById(b.getAttribute("aria-describedby") ?? "")).toBe(b.nextElementSibling);
    expect(b.textContent === (JSON.parse(json) as string).replace("\u200b", "<U+200B>")).toBe(true);
  });

  it("a text at the 64 KiB cap is shown whole, to its last word", () => {
    const end = " the last words";
    const long = "x".repeat(65_536 - '{"body":""}'.length - end.length) + end;
    show(comment(JSON.stringify(long)));
    expect(box(L.comment).textContent === long).toBe(true); // a boolean: a failure must not print 64 KiB
  });

  it("the size line has singular forms", () => {
    expect(C.size(1, 1)).toMatch(/^1 line, 1 character in total\./);
    expect(C.size(2, 2)).toMatch(/^2 lines, 2 characters in total\./);
  });

  it("the box is always bounded, scrolls, and takes the keyboard; the tab order is box, Deny, Approve", () => {
    show(comment('"short"'));
    const b = box(L.comment);
    expect(b.tabIndex).toBe(0);
    for (const c of ["max-h-[min(18rem,50dvh)]", "overflow-y-auto", "whitespace-pre-wrap", "[overflow-wrap:anywhere]"]) expect(b.className).toContain(c);
    expect(b.className).not.toContain("overscroll");
    const stops = [...screen.getByTestId("approval-request-card").querySelectorAll<HTMLElement>("button, [tabindex='0'], a[href]")];
    expect(stops.map((e) => (e === b ? "box" : e.textContent))).toEqual(["box", "Deny", "Approve"]);
  });

  it("a one-line value cannot paint outside its row or flip its neighbours", () => {
    show(pr(""));
    const p = cell(L.prTitle).firstElementChild as HTMLElement;
    expect(p.getAttribute("dir")).toBe("auto");
    for (const c of ["overflow-hidden", "whitespace-pre-wrap", "[overflow-wrap:anywhere]"]) expect(p.className).toContain(c);
  });

  it("markup, links and images stay literal text and make no element", () => {
    const bad = '<img src=x onerror=alert(1)><script>1</script> [a](https://example.com) ![i](https://example.com/i.png) https://example.com';
    show(rest({ bodyText: `{"title":${JSON.stringify(bad)},"head":"a","base":"b","body":${JSON.stringify(bad)}}` }));
    expect(box(L.prDescription).textContent).toBe(bad);
    expect(cell(L.prTitle).textContent).toBe(bad);
    expect(region().querySelectorAll("img, script, a, iframe, link, style, svg, video, object")).toHaveLength(0);
    expect(box(L.prDescription).children).toHaveLength(0);
  });

  it("hidden characters show as codes; tab, line feed and CRLF stay white space", () => {
    show(comment('"a\\u202eb\\u200bc\\u3164d\\ue000e\\u001bf\\tg\\nh\\r\\ni"'));
    expect(box(L.comment).textContent).toBe("a<U+202E>b<U+200B>c<U+3164>d\ue000e<U+001B>f\tg\nh\r\ni");
  });

  it("hidden characters in a pull request title show as codes too", () => {
    show(rest({ bodyText: '{"title":"a\\u202eb\\u200bc","head":"a","base":"b"}' }));
    expect(cell(L.prTitle).textContent).toBe("a<U+202E>b<U+200B>c");
  });

  it("branch names are in the code font, the title is not", () => {
    show(pr(""));
    const font = (label: string) => (cell(label).firstElementChild as HTMLElement).className.includes("font-mono");
    expect([font(L.prHead), font(L.prBase), font(L.prTitle)]).toEqual([true, true, false]);
  });

  it("a requester who is not an Owner reads the same content and gets no buttons", () => {
    show(pr(',"body":"Adds a check."'), { viewerRole: "member" });
    expect(box(L.prDescription).textContent).toBe("Adds a check.");
    expect(screen.queryByRole("button")).toBeNull();
  });

  it.each(["approved", "rejected", "consumed", "expired"] as const)("a %s card keeps the content", (status) => {
    show(pr(',"body":"Adds a check."'), { status });
    expect(box(L.prDescription).textContent).toBe("Adds a check.");
  });

  it("the landing layout shows the same block", () => {
    show(rest({ bodyText: PR_BODY_TEXT }), { layout: "landing" });
    expect(cell(L.prTitle).textContent).toBe("Fix the login form");
    expect(box(L.prDescription).textContent).toBe("Adds the missing check.");
  });

  it("a push has no body block", () => {
    show(push());
    expect(screen.queryByTestId("vend-body")).toBeNull();
    expect(push().vend).not.toHaveProperty("body");
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
  });

  describe("content missing from the view (T12, P8)", () => {
    const view = () => withoutBody(rest());
    const order = (a: HTMLElement, b: HTMLElement) => Boolean(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
    const missing = () => screen.getByTestId("vend-body-missing");

    it.each(["chat", "landing"] as const)("Owner, %s: says why, no Approve, Deny works, no promise and no footer", async (layout) => {
      const onDecide = vi.fn(() => true);
      show(view(), { layout, onDecide });
      expect(missing().textContent).toBe(C.missing);
      expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
      expect(screen.queryByTestId("approval-info")).toBeNull();
      expect(screen.queryByTestId("approval-subline")).toBeNull(); // "exactly what is shown below" would be false
      expect(text()).not.toContain(VEND_CARD_COPY.singleUse.request);
      expect(text()).not.toContain(C.heading);
      fireEvent.click(screen.getByRole("button", { name: "Deny" }));
      await waitFor(() => expect(onDecide).toHaveBeenCalledTimes(1));
      expect(onDecide.mock.calls[0]).toEqual(["deny"]);
    });
    it("is reported once per approval, without an id or a text; a complete card and a push report nothing", () => {
      const p = (over: Partial<ApprovalRequestCardProps>) => <ApprovalRequestCard {...props(over)} />;
      vi.mocked(warnSilentFallback).mockClear();
      render(p({ view: rest() })).unmount();
      render(p({ view: push() })).unmount();
      expect(warnSilentFallback).not.toHaveBeenCalled();
      const missingView = view();
      const again = render(p({ view: missingView }));
      again.rerender(p({ view: { ...missingView }, requestCount: 2 }));
      const calls = vi.mocked(warnSilentFallback).mock.calls;
      expect(calls).toEqual([
        [null, { feature: "approval-queue", op: "approval-card-content-missing", message: expect.stringContaining("without its content") }],
      ]);
      again.rerender(p({ view: missingView, approvalId: "00000000-0000-4000-8000-0000000000ff" }));
      expect(calls).toHaveLength(2); // another approval on the same card is its own report
    });
    it("with broker_off: the alert is below the sentence, once", () => {
      show(view(), { decideOutcome: "broker_off" });
      expect(screen.getAllByTestId("vend-broker-off")).toHaveLength(1);
      expect(order(missing(), screen.getByTestId("vend-broker-off"))).toBe(true);
      expect(screen.queryByTestId("approval-info")).toBeNull();
    });
    it("with approving unavailable: the note is below the sentence; broker_off wins over it", () => {
      const { unmount } = show(view(), { canApprove: false });
      expect(screen.getByTestId("approval-info").textContent).toBe(VEND_CARD_COPY.brokerOff.pendingNote("request"));
      expect(order(missing(), screen.getByTestId("approval-info"))).toBe(true);
      unmount();
      show(view(), { canApprove: false, decideOutcome: "broker_off" });
      expect(screen.queryByTestId("approval-info")).toBeNull();
      expect(screen.getByTestId("vend-broker-off")).toBeTruthy();
    });
    it("a stale alert and its Reload stay, without the footer; there is still no Approve", () => {
      show(view(), { decideOutcome: "stale" });
      expect(screen.getByTestId("vend-stale").textContent).toContain(VEND_CARD_COPY.stale.title);
      expect(text()).not.toContain(VEND_CARD_COPY.stale.footer);
      expect(screen.getByTestId("vend-reload")).toBeTruthy();
      expect(missing().textContent).toBe(C.missing);
      expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    });
    it("a requester reads the sentence and keeps the waiting line", () => {
      show(view(), { viewerRole: "member" });
      expect(missing().textContent).toBe(C.missing);
      expect(screen.getByTestId("approval-member-role")).toBeTruthy();
    });
    it("a decided card says nothing about approving here", () => {
      show(view(), { status: "consumed" });
      expect(screen.queryByTestId("vend-body-missing")).toBeNull();
    });
    it("a push or a tool-call card without the key is untouched", () => {
      const { unmount } = show(push());
      expect(screen.queryByTestId("vend-body-missing")).toBeNull();
      unmount();
      const s = SAMPLES[TOOLS.emailSend];
      show(renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server)));
      expect(screen.queryByTestId("vend-body-missing")).toBeNull();
      expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
    });
  });
});
