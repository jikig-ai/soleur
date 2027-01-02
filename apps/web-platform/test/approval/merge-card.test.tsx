/**
 * #14893 Phase 3: the merge card in the chat and on the approval page. What the Owner agrees to is all there before the decision; what
 * the card says afterwards is what GitHub answered, and never more.
 */
import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { ApprovalRequestCard, type ApprovalRequestCardProps } from "@/components/chat/approval-request-card";
import { APPROVAL_STATE_COPY, MERGE_CARD_COPY } from "@/lib/approval-copy";
import { MERGE_NOTICES, MERGE_RESULT_WAIT_MS, type MergeResult } from "@/lib/approval-merge";
import { canonicalizeAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { SAMPLES, TOOLS } from "./fixtures";

const NOW = Date.parse("2026-10-28T10:00:00Z");
const HASH = "ab".repeat(32);
const S = SAMPLES[TOOLS.mergePr];
const view = (server: Record<string, unknown> = {}, input: Record<string, unknown> = {}) =>
  renderApprovalView(canonicalizeAction(TOOLS.mergePr, { ...S.input, ...input }, { ...S.server, ...server } as never));

const props = (over: Partial<ApprovalRequestCardProps> = {}): ApprovalRequestCardProps => ({
  approvalId: "00000000-0000-4000-8000-000000000006",
  view: view(),
  status: "pending",
  expiresAt: "2026-10-29T09:41:00Z",
  requestCount: 1,
  viewerRole: "owner",
  agentWaiting: true,
  actionSha256: HASH,
  onDecide: vi.fn(() => true),
  now: () => NOW,
  ...over,
});
const show = (over: Partial<ApprovalRequestCardProps> = {}) => render(<ApprovalRequestCard {...props(over)} />);
const card = () => screen.getByTestId("approval-request-card");
const text = () => card().textContent ?? "";
const badge = () => screen.getByTestId("approval-badge").textContent;
const notices = () => screen.queryAllByTestId("merge-notice").map((n) => n.textContent);

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("before the decision", () => {
  it("shows the repository, the pull request, both versions in full, the method, the saved text, the size, the areas and the checks", () => {
    show();
    for (const part of [
      "Your agent wants to merge pull request #218 in example-org/example-repo", MERGE_CARD_COPY.subline,
      "#218", "trunk", S.server.headSha, S.server.baseSha, "(a squash merge)", "Merge pull request #218, approved in Soleur",
      "14 files. 212 lines added, 87 removed.", "4 of 4 passed for this exact version", "One-time · this exact version",
    ]) expect(text()).toContain(part);
    const areas = screen.getAllByTestId("merge-area").map((a) => a.getAttribute("data-touched"));
    // Touched areas first.
    expect(areas).toEqual(["true", "true", "false", "false", "false"]);
  });

  it("the sentence about the saved text and the one about nobody having checked are above the buttons and never folded (CLO K5)", () => {
    show();
    expect(card().querySelector("details")).toBeNull();
    const approve = screen.getByRole("button", { name: "Approve merge of pull request #218" });
    for (const t of [MERGE_CARD_COPY.helper.savedAs, MERGE_CARD_COPY.notChecked, MERGE_CARD_COPY.liveHeading, MERGE_CARD_COPY.undo(218)]) {
      expect(screen.getByText(t).compareDocumentPosition(approve) & Node.DOCUMENT_POSITION_FOLLOWING, t).toBeTruthy();
    }
  });

  it.each(MERGE_NOTICES)("the notice %s is on the card when the approval records it, and not otherwise (CLO K1, K2)", (code) => {
    const { heading, body } = MERGE_CARD_COPY.notice[code];
    show({ view: view({ notices: [] }) });
    expect(notices()).toHaveLength(1);
    cleanup();
    show({ view: view({ notices: [code] }) });
    expect(notices()).toHaveLength(2);
    expect(notices()[0]).toBe(`${heading ?? ""}${body}`);
  });

  it("all notices come in one fixed order, whatever the order of the codes", () => {
    show({ view: view({ notices: [...MERGE_NOTICES].reverse() }) });
    expect(notices().slice(0, -1)).toEqual(MERGE_NOTICES.map((n) => `${MERGE_CARD_COPY.notice[n].heading ?? ""}${MERGE_CARD_COPY.notice[n].body}`));
  });

  it("no checks are amber, never green; and a list that was cut short says so in every area", () => {
    show({ view: view({ checks: { state: "none", total: 0, passed: 0 }, notices: ["no_tests", "files_cut_short"] }) });
    expect(screen.getByTestId("merge-checks").textContent).toBe("None found for this version");
    expect(screen.getByTestId("merge-checks").getAttribute("data-amber")).toBe("true");
    for (const a of screen.getAllByTestId("merge-area")) expect(a.textContent).toMatch(/or more|in the listed files/);
  });

  it("checks that GitHub does not show one by one are amber and not counted", () => {
    show({ view: view({ checks: { state: "unnamed", total: 0, passed: 0 }, notices: [] }) });
    expect(screen.getByTestId("merge-checks").textContent).toBe("Passed, says GitHub. It does not tell Soleur which checks those were.");
    expect(screen.getByTestId("merge-checks").getAttribute("data-amber")).toBe("true");
  });

  it("every coloured text has a pair for the light theme", () => {
    show({ view: view({ notices: [...MERGE_NOTICES] }) });
    const light = [...card().querySelectorAll("[class]")].flatMap((e) => (e.getAttribute("class") ?? "").split(/\s+/)).filter((c) => /^text-(amber|green)-[34]00$/.test(c));
    expect(light).toEqual([]);
  });

  it("links lead to GitHub in a new tab and say so", () => {
    show();
    const links = screen.getAllByRole("link");
    expect(links.map((l) => l.getAttribute("href"))).toEqual(["https://github.com/example-org/example-repo/pull/218/files", "https://github.com/example-org/example-repo/pull/218"]);
    for (const l of links) expect([l.getAttribute("rel"), l.getAttribute("aria-label")]).toEqual(["noopener noreferrer", expect.stringMatching(/\(opens in a new tab\)$/)]);
  });

  it("Approve names the action that was on screen; Deny does not", async () => {
    const onDecide = vi.fn(() => true);
    show({ onDecide });
    fireEvent.click(screen.getByRole("button", { name: "Approve merge of pull request #218" }));
    await waitFor(() => expect(onDecide.mock.calls).toEqual([["approve", HASH]]));
    cleanup();
    // While it is saved, the button's name is what it shows (no stale `aria-label`, still rendered and disabled).
    show({ onDecide: () => new Promise<boolean>(() => {}) });
    fireEvent.click(screen.getByRole("button", { name: "Approve merge of pull request #218" }));
    await waitFor(() => expect(screen.queryByRole("button", { name: "Approve merge of pull request #218" })).toBeNull());
    expect((screen.getByRole("button", { name: `${APPROVAL_STATE_COPY.approving}…` }) as HTMLButtonElement).disabled).toBe(true);
    cleanup();
    const deny = vi.fn(() => true);
    show({ onDecide: deny });
    fireEvent.click(screen.getByRole("button", { name: "Deny merge of pull request #218" }));
    await waitFor(() => expect(deny.mock.calls).toEqual([["deny"]]));
  });

  it("a card that is out of date offers no Approve", () => {
    show({ decideOutcome: "stale" });
    expect(text()).toContain(MERGE_CARD_COPY.staleBody);
    expect(screen.queryByRole("button", { name: /^Approve/ })).toBeNull();
  });

  it("a member who is no Owner sees all of it and no button", () => {
    show({ viewerRole: "member" });
    expect(text()).toContain(MERGE_CARD_COPY.helper.savedAs);
    expect(screen.queryAllByRole("button")).toEqual([]);
  });
});

describe("after the approval", () => {
  const at = "2026-10-28T10:00:05Z";
  const result = (r: MergeResult) => ({ status: "consumed" as const, mergeResult: { result: r, at } });

  it.each([
    ["merged", "Merged", "Pull request #218 is merged into trunk", /GitHub confirmed the merge at /],
    ["not_merged_github", "Not merged", "This request did not merge pull request #218", /GitHub did not merge it/],
    ["not_merged_soleur", "Not merged", "This request did not merge pull request #218", /did not start the merge/],
    ["stopped", "Not merged", "This request did not merge pull request #218", /stopped before the merge started\. Your approval can't be used again/],
    ["already_merged", "Already merged", "Pull request #218 was already merged", /you don't need a new approval/],
    ["unknown", "Not confirmed", "Soleur can't tell yet whether this was merged", /gave no clear answer/],
  ] as const)("%s", (r, badgeText, title, line) => {
    show(result(r));
    expect(badge()).toBe(badgeText);
    expect(text()).toContain(title);
    expect(text()).toMatch(line);
    // Green only for a confirmed merge.
    expect(/\bborder-green|bg-green/.test(card().className)).toBe(r === "merged");
    if (r !== "merged") expect(text()).not.toMatch(/is merged into|GitHub confirmed/);
    expect(screen.getByRole("link").getAttribute("href")).toBe("https://github.com/example-org/example-repo/pull/218");
  });

  it("the end is said to a screen reader: the node is there before, and gets the words", () => {
    const { rerender } = show();
    const status = screen.getByTestId("merge-result-status");
    expect([status.getAttribute("role"), status.textContent]).toEqual(["status", ""]);
    rerender(<ApprovalRequestCard {...props({ status: "consumed" })} />);
    expect(status.textContent).toContain(MERGE_CARD_COPY.waiting.title);
    rerender(<ApprovalRequestCard {...props(result("not_merged_github"))} />);
    expect(screen.getByTestId("merge-result-status")).toBe(status);
    expect(status.textContent).toContain(MERGE_CARD_COPY.notMergedByGithub);
  });

  it("approved and not used yet: the pull request can still be opened", () => {
    for (const agentWaiting of [true, false]) {
      show({ status: "approved", agentWaiting });
      expect(screen.getByRole("link").getAttribute("href")).toBe("https://github.com/example-org/example-repo/pull/218");
      cleanup();
    }
  });

  it("expired after the approval: only an Owner is told of an inbox", () => {
    show({ status: "expired", expiredAfterApproval: true });
    expect(text()).toContain(MERGE_CARD_COPY.expiredAfterApprovalLine);
    cleanup();
    show({ status: "expired", expiredAfterApproval: true, viewerRole: "member" });
    expect(text()).toContain(MERGE_CARD_COPY.expiredLine);
    expect(text()).not.toContain("inbox");
  });

  it("without a result it waits, and after the longest time a merge can take it says that it does not know", () => {
    vi.useFakeTimers();
    show({ status: "consumed" });
    expect(text()).toContain(MERGE_CARD_COPY.waiting.title);
    act(() => void vi.advanceTimersByTime(MERGE_RESULT_WAIT_MS - 1));
    expect(text()).toContain(MERGE_CARD_COPY.waiting.title);
    act(() => void vi.advanceTimersByTime(1));
    expect(text()).toContain(MERGE_CARD_COPY.noResult.title);
    expect(text()).not.toMatch(/is merged into/);
  });

  it("a page that can get no result says so at once", () => {
    show({ status: "consumed", agentWaitUnknown: true });
    expect(text()).toContain(MERGE_CARD_COPY.noResult.title);
  });

  it.each([
    ["approved", { status: "approved" }, MERGE_CARD_COPY.approved.title],
    ["denied", { status: "rejected" }, MERGE_CARD_COPY.deniedLine],
    ["revoked", { status: "rejected", revoked: true }, MERGE_CARD_COPY.revokedLine],
    ["expired", { status: "expired" }, MERGE_CARD_COPY.expiredLine],
  ] as Array<[string, Partial<ApprovalRequestCardProps>, string]>)("%s: merged nothing, and no finding from before the decision is left", (_n, over, part) => {
    show(over);
    expect(text()).toContain(part);
    expect(text()).not.toMatch(/passed for this exact version|lines added/);
    expect(notices()).toEqual([]);
  });
});
