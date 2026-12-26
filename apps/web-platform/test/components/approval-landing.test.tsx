/**
 * #4672 task 3.1: the away-user landing surface sends the decision over HTTP and changes the card only on the server's
 * answer. Fail closed: a non-OK, a malformed answer and a network error all end in the static error with the card unchanged.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { ApprovalLanding } from "@/components/approvals/approval-landing";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { VEND_CARD_COPY } from "@/lib/approval-copy";
import { restVend } from "../helpers/vend-rest-fixture";
import { SAMPLES, TOOLS } from "../approval/fixtures";

const ID = "00000000-0000-4000-8000-000000000006";
const s = SAMPLES[TOOLS.emailSend];
const view = renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server));

// The landing page has no live socket: an approval is never "released" on it unless the row is `consumed`.
const initial = {
  status: "pending" as const,
  expiresAt: "2099-01-01T00:00:00Z",
  decidedAt: null,
  decidedByViewer: false,
  revoked: false,
};

// The shared client reads the browser's session before it sends (#14596). Its own test runs the real auth client.
vi.mock("@/lib/supabase/client", () => ({ createClient: () => ({ auth: { getSession: async () => ({ data: { session: null } }) } }) }));
vi.mock("@/lib/client-observability", () => ({ warnSilentFallback: vi.fn(), reportSilentFallback: vi.fn() }));

let fetchMock: ReturnType<typeof vi.fn>;
beforeEach(() => {
  fetchMock = vi.fn();
  global.fetch = fetchMock as unknown as typeof fetch;
});
afterEach(cleanup);

const json = (body: unknown, ok = true, status = 200) => ({ ok, status, json: async () => body });
const state = () => screen.getByTestId("approval-request-card").getAttribute("data-approval-state");

describe("ApprovalLanding", () => {
  it("renders the shared card in the landing layout with a state-neutral sub-line (no claim about the agent's wait)", () => {
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    expect(state()).toBe("pending_owner");
    expect(screen.getByTestId("approval-subline").textContent).toBe(
      "If your agent has stopped waiting, ask it again in this conversation once you have decided.",
    );
    expect(document.body.textContent).not.toMatch(/stopped waiting after|5 minutes/);
    expect(screen.getByRole("button", { name: "Approve" }).className).toContain("w-full");
  });

  it("POSTs the closed decision to the decide route with no user field, then shows the late-approved state", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "decided", approval: { status: "approved", decided_at: "2026-10-28T12:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`/api/approvals/${ID}/decide`);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual({ decision: "approve" });
    await waitFor(() => expect(state()).toBe("approved_late"));
    expect(screen.getByTestId("approval-decided-label").textContent).toContain("by you");
    // Approve and Deny are gone; the only control left is the revoke (an approved, unconsumed request can be taken back).
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Deny" })).toBeNull();
    expect(screen.getAllByRole("button").map((b) => b.textContent)).toEqual(["Revoke approval"]);
  });

  it("deny settles to the denied state", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "decided", approval: { status: "rejected", decided_at: "2026-10-28T12:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    });
    await waitFor(() => expect(state()).toBe("denied"));
  });

  it("an overdue request answers 'expired': the card shows expired, never approved", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "expired", approval: { status: "expired", decided_at: null } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(state()).toBe("expired"));
  });

  it("a closed conversation answers 'closed': nothing is recorded and the card says so", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "closed", approval: { status: "pending", decided_at: null } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(state()).toBe("conversation_closed"));
  });

  it("the loser of a two-Owner race sees the already-decided state", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "conflict", approval: { status: "rejected", decided_at: "2026-10-28T11:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(state()).toBe("already_decided"));
  });

  for (const [name, impl] of [
    ["a non-OK answer", () => Promise.resolve(json({ error: "Not found" }, false, 404))],
    ["a 500", () => Promise.resolve(json({ error: "Internal error" }, false, 500))],
    ["a malformed answer", () => Promise.resolve(json({ outcome: "banana" }))],
    ["a network error", () => Promise.reject(new TypeError("fetch failed"))],
  ] as const) {
    it(`${name}: static error, card unchanged, buttons unlocked (no optimistic approved state)`, async () => {
      fetchMock.mockImplementation(impl);
      render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: "Approve" }));
      });
      await waitFor(() => expect(screen.getByTestId("approval-decide-error")).toBeTruthy());
      expect(state()).toBe("pending_owner");
      expect((screen.getByRole("button", { name: "Approve" }) as HTMLButtonElement).disabled).toBe(false);
    });
  }

  // #14596: a session the database refused can still open this page, so the card says it in words and never reloads.
  it.each([
    ["401", { error: "Unauthorized" }, 401],
    ["the typed refusal", { error: "web_session_required" }, 403],
  ])("signed out (%s): the card says that the last click was not recorded, links to sign-in and back in the same tab, and unlocks", async (_name, body, status) => {
    fetchMock.mockResolvedValue(json(body, false, status));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(screen.getByTestId("approval-decide-error").textContent).toBe("Your last click was not recorded. Sign in again to see this request's current state."));
    const link = screen.getByRole("link", { name: "Sign in again" });
    expect(link.getAttribute("href")).toBe(`/login?redirectTo=${encodeURIComponent(`/dashboard/approvals/${ID}`)}`);
    expect(link.getAttribute("target")).toBeNull();
    expect(state()).toBe("pending_owner");
    expect((screen.getByRole("button", { name: "Deny" }) as HTMLButtonElement).disabled).toBe(false);
  });

  it.each([
    [true, "You denied this email"],
    [false, "This email was denied"],
  ])("a denied row names the viewer only when they decided (%s)", (decidedByViewer, title) => {
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "rejected", decidedByViewer }} requestCount={1} />);
    expect(screen.getByRole("heading").textContent).toBe(title);
  });

  it("renders the details-removed card for a scrubbed row (no buttons)", () => {
    render(<ApprovalLanding approvalId={ID} view={null} initial={{ ...initial, status: "expired", decidedAt: null }} requestCount={1} />);
    expect(state()).toBe("details_removed");
    expect(screen.queryAllByRole("button")).toHaveLength(0);
  });

  it("an approved row is 'ask your agent again' even when it was approved seconds after the request (no time heuristic)", () => {
    render(
      <ApprovalLanding
        approvalId={ID}
        view={view}
        initial={{ ...initial, status: "approved", decidedAt: new Date(Date.now() - 1000).toISOString() }}
        requestCount={1}
      />,
    );
    expect(state()).toBe("approved_late");
    expect(document.body.textContent).not.toMatch(/is continuing/);
    // State-neutral: the page cannot see whether the agent is still waiting, so it makes no numeric claim.
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe(
      "Approved. If your agent is still waiting it will continue; if not, ask it again in this conversation.",
    );
    expect(document.body.textContent).not.toMatch(/stopped waiting after|5 minutes/);
  });

  it("a consumed row reads neutrally, never 'your agent is continuing'", () => {
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "consumed", decidedAt: "2026-10-28T10:01:00Z" }} requestCount={1} />);
    expect(state()).toBe("released");
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe("Released. If your agent is still waiting it will continue.");
    expect(document.body.textContent).not.toMatch(/is continuing/);
    expect(screen.queryByRole("button", { name: "Revoke approval" })).toBeNull();
  });

  it("an approved, unconsumed row offers Revoke; it sends the same decide with deny and settles to revoked", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "revoked", approval: { status: "rejected", decided_at: "2026-10-28T10:01:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "approved", decidedAt: "2026-10-28T10:01:00Z", decidedByViewer: true }} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Revoke approval" }));
    });
    const [url, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`/api/approvals/${ID}/decide`);
    expect(JSON.parse(init.body as string)).toEqual({ decision: "deny" });
    await waitFor(() => expect(state()).toBe("revoked"));
    expect(screen.getByTestId("approval-info").textContent).toContain("Revoked. Your agent cannot use this approval.");
    expect(screen.queryAllByRole("button")).toHaveLength(0);
    expect(screen.queryByTestId("approval-decided-label")).toBeNull();
  });

  it("a revoke that lost the race to the agent's repeat reads as released, not as an error", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "conflict", approval: { status: "consumed", decided_at: "2026-10-28T10:01:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "approved", decidedAt: "2026-10-28T10:01:00Z" }} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Revoke approval" }));
    });
    await waitFor(() => expect(state()).toBe("released"));
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe("Your revoke came too late: your agent had already used this approval");
    expect(screen.queryByRole("button", { name: "Revoke approval" })).toBeNull();
  });

  it("a revoked row loaded from the database renders the revoked state", () => {
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "rejected", decidedAt: "2026-10-28T10:01:00Z", revoked: true }} requestCount={1} />);
    expect(state()).toBe("revoked");
  });

  it("another Owner repeating the same decision is named honestly", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "already_decided", approval: { status: "approved", decided_at: "2026-10-28T11:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={view} initial={initial} requestCount={1} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(state()).toBe("already_decided"));
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe("Already decided by another Owner");
  });

  it("an expired-after-approval row renders the calm 04H state", () => {
    render(<ApprovalLanding approvalId={ID} view={view} initial={{ ...initial, status: "expired", decidedAt: "2026-10-28T10:01:00Z" }} requestCount={1} />);
    expect(state()).toBe("expired_after_approval");
  });
});

// #11637 PR-3a (AC-A3, AC-A19, AC-L1): a credential vend row on the landing page renders the full vend view, sends the
// hash it was given on Approve only, and turns a 409 into the out-of-date alert without changing the row.
describe("ApprovalLanding, credential vend row", () => {
  const HASH = "cd".repeat(32);
  const vendView = renderApprovalView(
    canonicalizeVendAction("git-push", "github.com", {
      repository: "example-org/site",
      updates: [{ ref: "refs/heads/main", old: "a".repeat(40), new: "b".repeat(40), fast_forward: "no" }],
      capabilities: ["report-status"],
      push_options: [],
    }),
  );

  it("renders the vend view, its warning and the deck sub-line before any decision", () => {
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    expect(screen.getByRole("heading").textContent).toBe("Push to main in example-org/site");
    expect(screen.getAllByTestId("vend-warning")).toHaveLength(1);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  // #13872: the page an Owner opens from a push or an email shows the whole content too, and never an Approve without it.
  it("a REST request shows every member of its body before any decision; without the content there is no Approve", () => {
    const restView = (endpoint: "pull-request" | "issue-comment", bodyText: string) =>
      renderApprovalView(canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint, repository: "example-org/site", bodyText }).fields));
    const pr = restView("pull-request", '{"title":"Fix the form","head":"feat/form","base":"main","body":"Adds a check.","draft":true,"maintainer_can_modify":false}');
    const page = (v: typeof pr) => render(<ApprovalLanding approvalId={ID} view={v} initial={initial} requestCount={1} actionSha256={HASH} />);

    const first = page(pr);
    const L = VEND_CARD_COPY.label;
    const rows = [...screen.getByTestId("vend-body").querySelectorAll("dt")].map((d) => [d.textContent, d.nextElementSibling?.firstElementChild?.textContent]);
    expect(rows).toEqual([
      [L.prTitle, "Fix the form"],
      [L.prHead, "feat/form"],
      [L.prBase, "main"],
      [L.prDraft, "Yes"],
      [L.prMaintainerEdits, "No"],
      [L.prDescription, "Adds a check."],
    ]);
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
    first.unmount();

    const second = page(restView("issue-comment", '{"body":"Looks good."}'));
    expect(screen.getByRole("region", { name: L.comment }).textContent).toBe("Looks good.");
    second.unmount();

    const { body: _body, ...vend } = pr.vend as NonNullable<typeof pr.vend>;
    page({ ...pr, vend });
    expect(screen.getByTestId("vend-body-missing").textContent).toBe(VEND_CARD_COPY.bodyBlock.missing);
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByRole("button", { name: "Deny" })).toBeTruthy();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("Approve POSTs { decision, shownActionSha256 } with exactly the hash it was given", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "decided", approval: { status: "approved", decided_at: "2026-10-28T12:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    const [, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(JSON.parse(init.body as string)).toEqual({ decision: "approve", shownActionSha256: HASH });
  });

  it("Deny POSTs { decision } only", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "decided", approval: { status: "rejected", decided_at: "2026-10-28T12:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    });
    const [, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(JSON.parse(init.body as string)).toEqual({ decision: "deny" });
  });

  it("a 409 { outcome: stale } shows the out-of-date alert, keeps the row pending and offers a reload, not Approve", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "stale" }, false, 409));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(screen.getByTestId("vend-stale")).toBeTruthy());
    expect(state()).toBe("pending_owner");
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByTestId("vend-reload")).toBeTruthy();
    expect(screen.queryByTestId("approval-decide-error")).toBeNull();
  });

  it("a 403 { outcome: broker_off } shows the broker alert, removes Approve and keeps Deny; the row stays pending (frame 03C-L)", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "broker_off" }, false, 403));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(screen.getByTestId("vend-broker-off")).toBeTruthy());
    expect(screen.getByTestId("vend-broker-off").getAttribute("role")).toBe("alert");
    expect(state()).toBe("pending_owner");
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByRole("button", { name: "Deny" })).toBeTruthy();
    // Frame 03C-L: focus lands on Deny once Approve is gone (nextjs P3-2; the chat card pins the same).
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole("button", { name: "Deny" })));
    expect(screen.queryByTestId("vend-reload")).toBeNull();
    expect(screen.queryByTestId("approval-decide-error")).toBeNull();
    expect(screen.queryByTestId("approval-info")).toBeNull();
  });

  it("a 403 without the broker_off outcome (the CSRF refusal) is the static decide error (fail closed)", async () => {
    fetchMock.mockResolvedValue(json({ error: "Forbidden" }, false, 403));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(screen.getByTestId("approval-decide-error")).toBeTruthy());
    expect(screen.queryByTestId("vend-broker-off")).toBeNull();
  });

  it("canApprove false: Approve is absent at render, Deny is present and still decides (frame 03D)", async () => {
    fetchMock.mockResolvedValue(json({ outcome: "decided", approval: { status: "rejected", decided_at: "2026-10-28T12:00:00Z" } }));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} canApprove={false} />);
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    });
    const [, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(JSON.parse(init.body as string)).toEqual({ decision: "deny" });
    await waitFor(() => expect(state()).toBe("denied"));
  });

  it("a 409 without the stale outcome is the static decide error (fail closed)", async () => {
    fetchMock.mockResolvedValue(json({ error: "x" }, false, 409));
    render(<ApprovalLanding approvalId={ID} view={vendView} initial={initial} requestCount={1} actionSha256={HASH} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    await waitFor(() => expect(screen.getByTestId("approval-decide-error")).toBeTruthy());
    expect(screen.queryByTestId("vend-stale")).toBeNull();
  });
});
