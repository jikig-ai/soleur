import { describe, it, expect, beforeEach, afterEach, vi } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import { userEvent } from "@testing-library/user-event";

import { TodayCard } from "@/components/dashboard/today-card";

// PR-A (#4124) — Component-level click test for GitHubCard + KbDriftCard.
// PR-B (#4379) — Updated to mock supabase/client because TodayCard now
// renders <LeaderLoopStatus> after non-degraded acknowledgment; that
// component subscribes to Realtime + polls the action_sends row. The
// pill assertion now keys off LeaderLoopStatus' state-matrix "done"
// branch when artifact + reversal_handles exist, or on the inline
// AcknowledgedPill when degraded is set.
//
// Mock policy: method-aware `vi.fn` fetch mock (no MSW) per
// 2026-05-20-happy-dom-ws-fetch-blockade.md. Assertions key off public
// DOM contract (`data-testid` + label text) per
// 2026-05-06-test-public-dom-contract-not-setstate-side-effects.md.

const { createClientMock, mutateSpy } = vi.hoisted(() => ({
  createClientMock: vi.fn(),
  mutateSpy: vi.fn(),
}));

// The card drops the in-memory Today list after a Discard / Dismiss / Send 200 and after a "forbidden" 403 (ADR-067, #11572 D15).
vi.mock("swr", async (importOriginal) => ({
  ...(await importOriginal<typeof import("swr")>()),
  useSWRConfig: () => ({ mutate: mutateSpy }),
}));

vi.mock("@/lib/supabase/client", () => ({
  createClient: createClientMock,
}));

function buildNoOpSupabaseClient() {
  const fromChain: Record<string, unknown> = {};
  Object.assign(fromChain, {
    select: vi.fn(() => fromChain),
    eq: vi.fn(() => fromChain),
    maybeSingle: vi.fn(() => Promise.resolve({ data: null, error: null })),
  });
  const channel: Record<string, unknown> = {};
  Object.assign(channel, {
    on: vi.fn(() => channel),
    subscribe: vi.fn(() => channel),
  });
  return {
    from: vi.fn(() => fromChain),
    channel: vi.fn(() => channel),
    removeChannel: vi.fn(),
  };
}

const ORIGINAL_FETCH = globalThis.fetch;

interface MockResponse {
  status: number;
  body: Record<string, unknown>;
}

let nextResponse: MockResponse = { status: 200, body: {} };

beforeEach(() => {
  createClientMock.mockReset();
  mutateSpy.mockReset();
  createClientMock.mockImplementation(buildNoOpSupabaseClient);
  globalThis.fetch = vi.fn(async (input: string | URL | Request) => {
    const url = typeof input === "string" ? input : input.toString();
    // LeaderLoopStatus pulls /cost on mount + on every Realtime UPDATE.
    // Keep it harmless so the pill / state-matrix assertions key off the
    // /send response only.
    if (url.endsWith("/cost")) {
      return new Response(
        JSON.stringify({ cumulativeCents: 0, turnCount: 0 }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }
    return new Response(JSON.stringify(nextResponse.body), {
      status: nextResponse.status,
      headers: { "Content-Type": "application/json" },
    });
  }) as unknown as typeof fetch;
});

afterEach(() => {
  globalThis.fetch = ORIGINAL_FETCH;
});

describe("GitHubCard onClick (PR-A)", () => {
  it("happy-path: click 'Spawn review agent' → POST /send → 200 → LeaderLoopStatus mounts (acknowledged_starting)", async () => {
    // PR-B: with PR-A's pill replaced by LeaderLoopStatus on non-degraded
    // sends, the immediate 200 response renders the panel in
    // "acknowledged_starting" state; the action_sends row drives further
    // transitions (covered in leader-loop-status.test.tsx).
    nextResponse = {
      status: 200,
      body: {
        id: "as-1",
        action_class: "engineering.pr_review_pending",
        tier: "draft_one_click",
        action_send_id: "as-1",
        artifact_view_url: "https://github.com/acme/repo/pull/7",
      },
    };

    render(
      <TodayCard
        id="msg-1"
        source="github"
        sourceRef="pr-acme:repo:7"
        owningDomain="engineering"
        draftPreview="fix: leak in foo path"
        urgency="normal"
      />,
    );

    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Let CTO spawn a PR-review agent/));

    await waitFor(() => {
      const panel = screen.getByTestId("leader-loop-status");
      expect(panel).toBeInTheDocument();
      expect(panel.getAttribute("data-state-kind")).toBe(
        "acknowledged_starting",
      );
    });

    // /send POST is the first call; subsequent /cost calls are LeaderLoopStatus
    // pull on mount + Realtime UPDATE refreshes.
    const sendCalls = (globalThis.fetch as ReturnType<typeof vi.fn>).mock.calls.filter(
      (c) => String(c[0]).endsWith("/send"),
    );
    expect(sendCalls).toHaveLength(1);
    expect((sendCalls[0][1] as RequestInit).method).toBe("POST");
  });

  it("403 no_active_grant → renders scope-grant copy", async () => {
    nextResponse = {
      status: 403,
      body: {
        error: "no_active_grant",
        deny_reason: "no_scope_grant",
        action_class: "engineering.pr_review_pending",
      },
    };

    render(
      <TodayCard
        id="msg-1"
        source="github"
        sourceRef="pr-acme:repo:7"
        owningDomain="engineering"
        draftPreview="fix: leak in foo path"
        urgency="normal"
      />,
    );

    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Let CTO spawn a PR-review agent/));

    await waitFor(() => {
      expect(
        screen.getByText(/You need a scope grant first/),
      ).toBeInTheDocument();
    });
    // Pill does NOT render — operator still has the spawn button.
    expect(screen.queryByTestId("acknowledged-pill")).toBeNull();
  });

  it("409 already_sent → soft-success mounts LeaderLoopStatus (acknowledged_starting)", async () => {
    // PR-B: 409 still flips acknowledged=true and (since degraded is unset)
    // renders LeaderLoopStatus instead of the inline pending pill.
    nextResponse = {
      status: 409,
      body: { error: "already_sent", message_id: "msg-1" },
    };

    render(
      <TodayCard
        id="msg-1"
        source="github"
        sourceRef="pr-acme:repo:7"
        owningDomain="engineering"
        draftPreview="fix: leak in foo path"
        urgency="normal"
      />,
    );

    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Let CTO spawn a PR-review agent/));

    await waitFor(() => {
      const panel = screen.getByTestId("leader-loop-status");
      expect(panel).toBeInTheDocument();
      expect(panel.getAttribute("data-state-kind")).toBe(
        "acknowledged_starting",
      );
    });
  });

  it("503 enqueue_unavailable (#10543) → in-place error copy, no acknowledged pill, card not archived, Send re-enabled", async () => {
    nextResponse = {
      status: 503,
      body: {
        error: "enqueue_unavailable",
        action_send_id: "as-1",
        retryable: true,
      },
    };

    render(
      <TodayCard
        id="msg-1"
        source="github"
        sourceRef="pr-acme:repo:7"
        owningDomain="engineering"
        draftPreview="fix: leak in foo path"
        urgency="normal"
      />,
    );

    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Let CTO spawn a PR-review agent/));

    await waitFor(() => {
      expect(
        screen.getByText(/Your approval is saved.*Try again in a moment/),
      ).toBeInTheDocument();
    });
    // The draft is still a draft: no pill, no LeaderLoopStatus, and the
    // Send control is usable again so the founder can retry.
    expect(screen.queryByTestId("acknowledged-pill")).toBeNull();
    expect(screen.queryByTestId("leader-loop-status")).toBeNull();
    expect(
      screen.getByLabelText(/Let CTO spawn a PR-review agent/),
    ).not.toBeDisabled();
  });
});

describe("KbDriftCard onClick (PR-A)", () => {
  it("happy-path: click 'Fix link' → POST /send → 200 with degraded:'no_artifact_in_pr_a' → no_artifact pill", async () => {
    // kb_drift link-* refs don't carry an (owner, repo, number) GitHub
    // target; the route returns 200 with degraded:"no_artifact_in_pr_a"
    // and skips the Inngest dispatch entirely (avoids the
    // malformed_source_ref deadletter + Sentry spam). The card renders
    // the explicit no_artifact pill rather than the misleading pending
    // pill. PR-B (#4360) handles per-class resolution.
    nextResponse = {
      status: 200,
      body: {
        id: "as-2",
        action_class: "knowledge.kb_drift",
        tier: "draft_one_click",
        action_send_id: "as-2",
        artifact_view_url: "",
        degraded: "no_artifact_in_pr_a",
      },
    };

    render(
      <TodayCard
        id="msg-2"
        source="kb-drift"
        sourceRef="link-deadbeef00000000"
        owningDomain="knowledge"
        draftPreview="Broken link in foo.md → missing.md"
        urgency="normal"
      />,
    );

    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/^Fix link$/));

    await waitFor(() => {
      const pill = screen.getByTestId("acknowledged-pill");
      expect(pill).toBeInTheDocument();
      expect(pill.getAttribute("data-pill-state")).toBe("no_artifact");
      expect(pill.textContent).toMatch(/PR-B/);
    });

    expect(globalThis.fetch).toHaveBeenCalledTimes(1);
    const callArgs = (globalThis.fetch as ReturnType<typeof vi.fn>).mock
      .calls[0];
    expect(callArgs[0]).toBe("/api/dashboard/today/msg-2/send");
  });

  it("Buttons are NOT disabled at initial render (PR-A removed the 'Wires in PR-H+1' lock)", () => {
    render(
      <TodayCard
        id="msg-2"
        source="kb-drift"
        sourceRef="link-deadbeef00000000"
        owningDomain="knowledge"
        draftPreview="Broken link"
        urgency="normal"
      />,
    );
    const btn = screen.getByLabelText(/^Fix link$/);
    expect(btn).not.toBeDisabled();
    expect(btn.getAttribute("aria-disabled")).not.toBe("true");
    // The pre-PR-A button carried title="Wires in PR-H+1"; the new
    // button has no title attribute at all.
    const title = btn.getAttribute("title");
    expect(title === null || !/Wires in PR-H/.test(title)).toBe(true);
  });

  it("GitHubCard 'Spawn review agent' button is NOT disabled at initial render", () => {
    render(
      <TodayCard
        id="msg-1"
        source="github"
        sourceRef="pr-acme:repo:7"
        owningDomain="engineering"
        draftPreview="fix: leak"
        urgency="normal"
      />,
    );
    const btn = screen.getByLabelText(/Let CTO spawn a PR-review agent/);
    expect(btn).not.toBeDisabled();
    expect(btn.getAttribute("aria-disabled")).not.toBe("true");
  });
});

describe("StripeCard Edit refusal copy (#11486)", () => {
  const APPROVED_COPY =
    "You already approved this draft, so it can't be edited. Send it to go ahead.";

  const ORIGINAL_PROMPT = window.prompt;

  async function editTo(next: string) {
    // happy-dom ships no window.prompt, so assign rather than spy.
    window.prompt = vi.fn(() => next);
    render(
      <TodayCard
        id="msg-1"
        source="stripe"
        sourceRef={null}
        owningDomain="cfo"
        draftPreview="Hello founder"
        urgency="normal"
      />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Edit draft/));
  }

  afterEach(() => {
    window.prompt = ORIGINAL_PROMPT;
  });

  it("409 draft_already_approved explains the approval and the next step instead of a bare status", async () => {
    nextResponse = { status: 409, body: { error: "draft_already_approved" } };
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(APPROVED_COPY);
    });
    expect(screen.queryByText(/Edit failed/)).toBeNull();
  });

  it("a 409 with another body keeps 'Edit failed (409)'", async () => {
    nextResponse = { status: 409, body: { error: "something_else" } };
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Edit failed (409)");
    });
  });

  it("a 409 whose body is not JSON keeps 'Edit failed (409)'", async () => {
    nextResponse = { status: 409, body: {} };
    globalThis.fetch = vi.fn(
      async () => new Response("<html>gateway</html>", { status: 409 }),
    ) as unknown as typeof fetch;
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Edit failed (409)");
    });
  });

  it("a 500 carrying the same error code is still a bare status (the 409 guard is load-bearing)", async () => {
    nextResponse = { status: 500, body: { error: "draft_already_approved" } };
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Edit failed (500)");
    });
  });

  it("a 409 whose body is JSON null keeps 'Edit failed (409)'", async () => {
    nextResponse = { status: 409, body: {} };
    globalThis.fetch = vi.fn(
      async () => new Response("null", { status: 409 }),
    ) as unknown as typeof fetch;
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Edit failed (409)");
    });
  });

  it("a 500 keeps 'Edit failed (500)'", async () => {
    nextResponse = { status: 500, body: { error: "internal_error" } };
    await editTo("Edited body");
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Edit failed (500)");
    });
  });
});

// #11572 item 7: the three DENY_REASON_COPY strings promise nothing (a second
// Send returns the same 403 until #11630), so pin them verbatim per reason.
describe("DENY_REASON_COPY 403 strings (#11572)", () => {
  const CASES: Array<[string, string]> = [
    [
      "template_revoked",
      "This template was revoked, so this draft can't be sent.",
    ],
    [
      "template_expired",
      "This template's 90-day authorization expired, so this draft can't be sent.",
    ],
    [
      "template_quota_exhausted",
      "You've sent 100 messages with this template, so this draft can't be sent.",
    ],
  ];

  it.each(CASES)("403 %s renders the button-neutral line", async (reason, copy) => {
    nextResponse = {
      status: 403,
      body: { error: "template_denied", deny_reason: reason },
    };
    render(
      <TodayCard
        id="msg-1"
        source="stripe"
        sourceRef={null}
        owningDomain="cfo"
        draftPreview="Hello founder"
        urgency="normal"
      />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Send draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(copy);
    });
    expect(screen.queryByText(/Click Send again/)).toBeNull();
  });
});

// #11572 (D15): after the messages UPDATE policy a second Discard or a
// non-author click matches zero rows and answers 403; say so instead of a
// bare status. Other statuses keep the generic `... failed (NNN)` fallback.
describe("403 'already handled' copy for Discard, Edit and Dismiss (D15)", () => {
  const HANDLED_COPY =
    "This draft was already handled, or it isn't yours to change. Refresh to update this card.";
  const ORIGINAL_PROMPT = window.prompt;

  afterEach(() => {
    window.prompt = ORIGINAL_PROMPT;
  });

  function renderStripe() {
    render(
      <TodayCard
        id="msg-1"
        source="stripe"
        sourceRef={null}
        owningDomain="cfo"
        draftPreview="Hello founder"
        urgency="normal"
      />,
    );
  }

  it("Discard 403 shows the already-handled line and restores the card", async () => {
    nextResponse = { status: 403, body: { error: "forbidden" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(HANDLED_COPY);
    });
    expect(screen.queryByText(/Discard failed/)).toBeNull();
    expect(screen.getByTestId("draft-preview-body")).toBeInTheDocument();
  });

  it("Discard 403 whose body is the CSRF 'Forbidden' keeps the bare status (not 'already handled')", async () => {
    nextResponse = { status: 403, body: { error: "Forbidden" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("Discard failed (403)");
    });
    expect(screen.queryByText(/already handled/)).toBeNull();
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Discard 409 draft_already_approved says to Send, not to retry the Discard", async () => {
    nextResponse = { status: 409, body: { error: "draft_already_approved" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(
        "You already approved this draft, so it can't be discarded. Send it to go ahead.",
      );
    });
    expect(screen.getByTestId("draft-preview-body")).toBeInTheDocument();
  });

  // The optimistic drop: SWR's mutate(key, fn, { revalidate: true }) with fn filtering the acted-on id out of the cached list.
  function expectDrop(id: string) {
    expect(mutateSpy).toHaveBeenCalledTimes(1);
    const [key, fn, opts] = mutateSpy.mock.calls[0];
    expect(key).toEqual(["/api/dashboard/today"]);
    expect(opts).toEqual({ revalidate: true });
    expect(typeof fn).toBe("function");
    expect(fn([{ id }, { id: "other" }])).toEqual([{ id: "other" }]);
    expect(fn(undefined)).toBeUndefined();
  }

  it("Discard 200 drops the card from the cached Today list and revalidates", async () => {
    nextResponse = { status: 200, body: { id: "msg-1", status: "archived" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => expect(mutateSpy).toHaveBeenCalledTimes(1));
    expectDrop("msg-1");
  });

  it("Stripe Send 200 drops its own card (it unmounts itself), unlike the GitHub and kb-drift cards", async () => {
    nextResponse = { status: 200, body: {} };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Send draft/));
    await waitFor(() => expect(mutateSpy).toHaveBeenCalledTimes(1));
    expectDrop("msg-1");
  });

  it("GitHub Send 200 keeps the card mounted AND does not touch the Today list (the run panel must survive)", async () => {
    nextResponse = { status: 200, body: { id: "as-1", action_class: "engineering.pr_review_pending", tier: "draft_one_click", action_send_id: "as-1", artifact_view_url: "https://github.com/acme/repo/pull/7" } };
    render(
      <TodayCard id="msg-9" source="github" sourceRef="pr-acme:repo:7" owningDomain="engineering" draftPreview="fix: leak" urgency="normal" />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Let CTO spawn a PR-review agent/));
    await waitFor(() => expect(screen.getByTestId("leader-loop-status")).toBeInTheDocument());
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("kb-drift digest Dismiss 200 drops the card; Dismiss 403 forbidden only revalidates", async () => {
    nextResponse = { status: 200, body: {} };
    const digest = (
      <TodayCard id="msg-3" source="kb-drift" sourceRef="digest-2026-10-30" owningDomain="knowledge" draftPreview="3 findings" urgency="normal" />
    );
    const { unmount } = render(digest);
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Dismiss digest/));
    await waitFor(() => expect(mutateSpy).toHaveBeenCalledTimes(1));
    expectDrop("msg-3");
    unmount();
    mutateSpy.mockReset();
    nextResponse = { status: 403, body: { error: "forbidden" } };
    render(digest);
    await user.click(screen.getByLabelText(/Dismiss digest/));
    await waitFor(() => expect(mutateSpy).toHaveBeenCalledWith(["/api/dashboard/today"]));
  });

  it("kb-drift digest Dismiss 409 draft_already_approved does not tell the user to Send", async () => {
    nextResponse = { status: 409, body: { error: "draft_already_approved" } };
    render(
      <TodayCard id="msg-3" source="kb-drift" sourceRef="digest-2026-10-30" owningDomain="knowledge" draftPreview="3 findings" urgency="normal" />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Dismiss digest/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent("You already approved this item, so it can't be dismissed.");
    });
    expect(screen.queryByText(/Send it to go ahead/)).toBeNull();
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Discard 403 forbidden also refreshes the list so the stale card goes away", async () => {
    nextResponse = { status: 403, body: { error: "forbidden" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => expect(mutateSpy).toHaveBeenCalledWith(["/api/dashboard/today"]));
  });

  it("Discard 500 keeps 'Discard failed (500)'", async () => {
    nextResponse = { status: 500, body: { error: "internal_error" } };
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Discard draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(
        "Discard failed (500)",
      );
    });
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Edit 403 shows the already-handled line", async () => {
    nextResponse = { status: 403, body: { error: "forbidden" } };
    window.prompt = vi.fn(() => "Edited body");
    renderStripe();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Edit draft/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(HANDLED_COPY);
    });
    expect(screen.queryByText(/Edit failed/)).toBeNull();
    // The card cannot act any more, so the stale list is revalidated (no id: Edit never removes the card itself).
    expect(mutateSpy).toHaveBeenCalledWith(["/api/dashboard/today"]);
  });

  it("kb-drift digest Dismiss 403 shows the already-handled line", async () => {
    nextResponse = { status: 403, body: { error: "forbidden" } };
    render(
      <TodayCard
        id="msg-3"
        source="kb-drift"
        sourceRef="digest-2026-10-30"
        owningDomain="knowledge"
        draftPreview="3 findings"
        urgency="normal"
      />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Dismiss digest/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(HANDLED_COPY);
    });
    expect(screen.queryByText(/Dismiss failed/)).toBeNull();
  });

  it("kb-drift digest Dismiss 500 keeps 'Dismiss failed (500)'", async () => {
    nextResponse = { status: 500, body: { error: "internal_error" } };
    render(
      <TodayCard
        id="msg-3"
        source="kb-drift"
        sourceRef="digest-2026-10-30"
        owningDomain="knowledge"
        draftPreview="3 findings"
        urgency="normal"
      />,
    );
    const user = userEvent.setup();
    await user.click(screen.getByLabelText(/Dismiss digest/));
    await waitFor(() => {
      expect(screen.getByRole("alert")).toHaveTextContent(
        "Dismiss failed (500)",
      );
    });
  });
});

describe("RetiredGitHubAlertCard onClick (#14716)", () => {
  const HANDLED_COPY =
    "This draft was already handled, or it isn't yours to change. Refresh to update this card.";

  function renderLegacyCve(
    sourceRef = "cve-GHSA-abcd-1234-efgh",
    draftPreview = "GHSA-abcd-1234-efgh (critical): summary",
  ) {
    return render(
      <TodayCard
        id="msg-cve-1"
        source="github"
        sourceRef={sourceRef}
        owningDomain="security"
        draftPreview={draftPreview}
        urgency="critical"
      />,
    );
  }

  it.each([
    ["cve-GHSA-abcd-1234-efgh", "GHSA-abcd-1234-efgh (critical): summary"],
    ["secret-scan-42", "Secret scan alert #42: aws_access_key_id"],
  ])(
    "Discard 200 on %s POSTs /discard (never /send), unmounts card, and drops id from cached Today list",
    async (sourceRef, draftPreview) => {
      nextResponse = {
        status: 200,
        body: { id: "msg-cve-1", status: "archived" },
      };
      renderLegacyCve(sourceRef, draftPreview);
      const user = userEvent.setup();
      await user.click(screen.getByLabelText("Discard retired alert"));

      await waitFor(() =>
        expect(screen.queryByTestId("today-card-cve")).toBeNull(),
      );
      expect(mutateSpy).toHaveBeenCalledTimes(1);
      const [key, fn, opts] = mutateSpy.mock.calls[0];
      expect(key).toEqual(["/api/dashboard/today"]);
      expect(opts).toEqual({ revalidate: true });
      expect(fn([{ id: "msg-cve-1" }, { id: "other" }])).toEqual([
        { id: "other" },
      ]);

      const calls = (globalThis.fetch as ReturnType<typeof vi.fn>).mock.calls;
      expect(calls).toHaveLength(1);
      expect(calls[0][0]).toBe("/api/dashboard/today/msg-cve-1/discard");
      expect(calls[0][1]).toEqual(expect.objectContaining({ method: "POST" }));
      expect(calls.some((c) => String(c[0]).endsWith("/send"))).toBe(false);
    },
  );

  it("Discard 403 { error: 'forbidden' } shows already-handled copy, restores card, and revalidates", async () => {
    nextResponse = { status: 403, body: { error: "forbidden" } };
    renderLegacyCve();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText("Discard retired alert"));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent(HANDLED_COPY);
    expect(screen.getByTestId("today-card-cve")).toBeInTheDocument();
    expect(mutateSpy).toHaveBeenCalledWith(["/api/dashboard/today"]);
  });

  it("Discard 403 { error: 'Forbidden' } (CSRF) shows bare status and does not revalidate", async () => {
    nextResponse = { status: 403, body: { error: "Forbidden" } };
    renderLegacyCve();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText("Discard retired alert"));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("Discard failed (403)");
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Discard 409 draft_already_approved renders Send-free retired copy and restores card", async () => {
    nextResponse = { status: 409, body: { error: "draft_already_approved" } };
    renderLegacyCve();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText("Discard retired alert"));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent(
      "This retired alert already has an approval record and can't be discarded. Handle it in GitHub directly.",
    );
    expect(alert).not.toHaveTextContent(/Send it to go ahead/i);
    expect(alert.className).toContain("text-red-700");
    expect(alert.className).toContain("dark:text-red-400");
    expect(screen.getByTestId("today-card-cve")).toBeInTheDocument();
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Discard 500 keeps 'Discard failed (500)' and restores card", async () => {
    nextResponse = { status: 500, body: { error: "internal_error" } };
    renderLegacyCve();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText("Discard retired alert"));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("Discard failed (500)");
    expect(screen.getByTestId("today-card-cve")).toBeInTheDocument();
    expect(mutateSpy).not.toHaveBeenCalled();
  });

  it("Discard network error shows network copy and restores card", async () => {
    globalThis.fetch = vi.fn(async () => {
      throw new Error("offline");
    }) as unknown as typeof fetch;
    renderLegacyCve();
    const user = userEvent.setup();
    await user.click(screen.getByLabelText("Discard retired alert"));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("Discard failed — network error");
    expect(screen.getByTestId("today-card-cve")).toBeInTheDocument();
    expect(mutateSpy).not.toHaveBeenCalled();
  });
});
