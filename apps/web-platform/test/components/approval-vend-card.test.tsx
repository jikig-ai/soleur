/**
 * #11637 PR-3a tasks 4.1 and 4.2 (AC-A3, AC-A6, AC-A19, AC-A21, AC-L1): the credential vend card. The view is the real
 * server render of a real vend action (canonicalizeVendAction -> renderApprovalView), so these rows test what an Owner
 * would read. Synthesized data only.
 */
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { ApprovalRequestCard, type ApprovalRequestCardProps } from "@/components/chat/approval-request-card";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { VEND_CARD_COPY, formatExpiryDateTimeTz } from "@/lib/approval-copy";
import { SAMPLES, TOOLS } from "../approval/fixtures";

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
const rest = (over: Record<string, unknown> = {}) =>
  renderApprovalView(
    canonicalizeVendAction("rest", "api.github.com", {
      method: "POST",
      repository: "example-org/site",
      path: "/repos/example-org/site/pulls",
      query: "",
      body_sha256: "9c".repeat(32),
      ...over,
    }),
  );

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
    expect(screen.getByRole("heading").textContent).toBe("Create /repos/example-org/site/pulls in example-org/site");
    unmount();
    render(<ApprovalRequestCard {...props({ view: rest({ path: "/repos/example-org/site/issues/42/comments" }) })} />);
    expect(screen.getByRole("heading").textContent).toBe("Create /repos/example-org/site/issues/42/comments in example-org/site");
    expect(text()).toContain("9c".repeat(32));
    expect(text()).toContain(VEND_CARD_COPY.helper.bodyFootnote);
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
    render(<ApprovalRequestCard {...props({ view: rest({ repository, path }) })} />);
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
