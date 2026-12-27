import { describe, test, expect, vi, beforeEach } from "vitest";
import {
  render,
  screen,
  fireEvent,
  waitFor,
} from "@testing-library/react";

// vi.hoisted is required: vi.mock is hoisted above all imports, so a bare
// top-level `const refresh = vi.fn()` would still be undefined inside the
// mock factory at hoist time. Precedent: api-usage-retry-button.test.tsx:4.
const { mockRefresh } = vi.hoisted(() => ({ mockRefresh: vi.fn() }));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: mockRefresh, push: vi.fn() }),
}));

import { ScopeGrantRow } from "@/components/scope-grants/scope-grant-row";

describe("ScopeGrantRow — router.refresh after Authorize/Revoke (#4048)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    global.fetch = vi.fn();
  });

  test("FR1: Authorize success → mockRefresh called exactly once", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({
        id: "g1",
        action_class: "finance.payment_failed",
        tier: "draft_one_click",
      }),
    });
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    fireEvent.click(screen.getByRole("radio", { name: /draft, one click/i }));
    fireEvent.click(screen.getByRole("button", { name: /authorize/i }));
    await waitFor(() => expect(mockRefresh).toHaveBeenCalledTimes(1));
    // Note: the headline status string only flips after the server
    // re-renders. In tests, router.refresh is a no-op vi.fn() — the server
    // prop grantedAt remains null, so the headline still shows
    // "Not authorized". FR1 asserts the *trigger* (refresh called); the
    // post-refresh server render lives in the QA Playwright layer.
  });

  test("FR2: Revoke success → mockRefresh called exactly once", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({}),
    });
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /revoke/i }));
    await waitFor(() => expect(mockRefresh).toHaveBeenCalledTimes(1));
  });

  test("FR3: Update tier success → mockRefresh called exactly once", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({
        id: "g2",
        action_class: "finance.payment_failed",
        tier: "approve_every_time",
      }),
    });
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );
    fireEvent.click(
      screen.getByRole("radio", { name: /approve every time/i }),
    );
    fireEvent.click(screen.getByRole("button", { name: /update/i }));
    await waitFor(() => expect(mockRefresh).toHaveBeenCalledTimes(1));
  });

  test("FR4: Authorize failure → mockRefresh NOT called (pessimistic-UI invariant)", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: false,
      status: 500,
      json: async () => ({}),
    });
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    fireEvent.click(screen.getByRole("radio", { name: /draft, one click/i }));
    fireEvent.click(screen.getByRole("button", { name: /authorize/i }));
    await waitFor(() =>
      expect(screen.getByRole("alert")).toHaveTextContent(
        /Failed to save \(500\)/,
      ),
    );
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  test("FR6: Authorize network error (catch branch) → mockRefresh NOT called, pessimistic revert", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      new Error("network down"),
    );
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    fireEvent.click(screen.getByRole("radio", { name: /draft, one click/i }));
    fireEvent.click(screen.getByRole("button", { name: /authorize/i }));
    await waitFor(() =>
      expect(screen.getByRole("alert")).toHaveTextContent(/network down/),
    );
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  test("FR7: Revoke failure (non-2xx) → mockRefresh NOT called", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: false,
      status: 500,
      json: async () => ({}),
    });
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /revoke/i }));
    await waitFor(() =>
      expect(screen.getByRole("alert")).toHaveTextContent(
        /Failed to revoke \(500\)/,
      ),
    );
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  test("FR5 (regression): auto-tier without ack keeps Authorize disabled; ack enables it", () => {
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    fireEvent.click(screen.getByRole("radio", { name: /^auto/i }));
    expect(
      screen.getByRole("button", { name: /authorize/i }),
    ).toBeDisabled();
    fireEvent.click(screen.getByRole("checkbox"));
    expect(
      screen.getByRole("button", { name: /authorize/i }),
    ).toBeEnabled();
  });

  test("OD-08 (#14514): footer cost disclosure states stop-new-requests limit, in-progress turns, and provider-side console limit", () => {
    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    const footer = screen.getByText(/Cost disclosure:/i);
    const normalized = (footer.textContent ?? "").replace(/\s+/g, " ");
    expect(normalized).toBe(
      "Cost disclosure: Runs use your BYOK Anthropic key and bill directly to your Anthropic account. Soleur spending limits stop new requests once reached, but cannot abort turns already in progress — set a provider-side limit in your Anthropic Console too.",
    );
  });
});

describe("ScopeGrantRow — retired security.cve_alert & 410 handling (#14716)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    global.fetch = vi.fn();
  });

  test("returns null (fail-closed) when rendered for retired class with no historical grant", () => {
    const { container } = render(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier={null}
        grantedAt={null}
      />,
    );
    expect(container.firstChild).toBeNull();
  });

  test("renders revoke-only retired card when a historical unrevoked grant exists (no Active at, no radios, no Authorize/Update, no cost footer)", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({}),
    });
    render(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );

    expect(screen.getByText("CVE security alert")).toBeInTheDocument();
    expect(screen.getByText("Retired")).toBeInTheDocument();
    expect(
      screen.getByText(/Retired — inactive \(historical grant recorded/i),
    ).toBeInTheDocument();
    expect(screen.queryByText(/Active at/i)).toBeNull();
    expect(screen.queryAllByRole("radio")).toHaveLength(0);
    expect(screen.queryByRole("button", { name: /authorize/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /update/i })).toBeNull();
    expect(screen.queryByText(/Cost disclosure:/i)).toBeNull();

    const revokeBtn = screen.getByRole("button", {
      name: "Revoke CVE security alert",
    });
    fireEvent.click(revokeBtn);

    await waitFor(() => expect(mockRefresh).toHaveBeenCalledTimes(1));
    expect(screen.getByRole("status")).toHaveTextContent(
      /Revoked — updating/i,
    );
    expect(global.fetch).toHaveBeenCalledWith(
      "/api/scope-grants/revoke",
      expect.objectContaining({
        method: "POST",
        body: JSON.stringify({
          action_class: "security.cve_alert",
          reason: "user_revoke",
        }),
      }),
    );
  });

  test.each([null, "not-a-date"])(
    "retired card guards grantedAt=%s against Invalid Date",
    (badDate) => {
      render(
        <ScopeGrantRow
          actionClass="security.cve_alert"
          currentTier="draft_one_click"
          grantedAt={badDate}
        />,
      );
      expect(
        screen.getByText("Retired — inactive (historical grant)"),
      ).toBeInTheDocument();
      expect(screen.queryByText(/Invalid Date/i)).toBeNull();
    },
  );

  test("retired revoke failure shows live red error class (not dead text-soleur-text-danger) and clears on retry", async () => {
    (global.fetch as ReturnType<typeof vi.fn>)
      .mockResolvedValueOnce({
        ok: false,
        status: 500,
        json: async () => ({}),
      })
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({}),
      });

    render(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );

    const revokeBtn = screen.getByRole("button", {
      name: "Revoke CVE security alert",
    });
    fireEvent.click(revokeBtn);

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent(/Failed to revoke \(500\)/);
    expect(alert.className).toContain("text-red-700");
    expect(alert.className).toContain("dark:text-red-400");
    expect(alert.className).not.toContain("text-soleur-text-danger");
    expect(mockRefresh).not.toHaveBeenCalled();

    fireEvent.click(revokeBtn);
    await waitFor(() => expect(mockRefresh).toHaveBeenCalledTimes(1));
    expect(screen.queryByRole("alert")).toBeNull();
  });

  test("stale-tab HTTP 410 on grant maps to plain-language retired copy, reverts selection, and uses live danger token", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: false,
      status: 410,
      json: async () => ({ error: "action_class_retired" }),
    });

    render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );

    const radio = screen.getByRole("radio", { name: /draft, one click/i });
    fireEvent.click(radio);
    fireEvent.click(screen.getByRole("button", { name: /authorize/i }));

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent(
      "This action class is retired and can no longer be authorized.",
    );
    expect(alert).not.toHaveTextContent("Failed to save (410)");
    expect(alert.className).toContain("text-red-700");
    expect(alert.className).toContain("dark:text-red-400");
    expect(alert.className).not.toContain("text-soleur-text-danger");
    expect(radio).not.toBeChecked();
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  test("syncs committedTier and selectedTier on clean rerender while preserving dirty radio selection", () => {
    const { rerender } = render(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier={null}
        grantedAt={null}
      />,
    );
    expect(screen.getByText(/Not authorized/i)).toBeInTheDocument();

    rerender(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier="draft_one_click"
        grantedAt="2026-06-01T00:00:00Z"
      />,
    );
    expect(screen.getByText(/Active at/i)).toBeInTheDocument();
    expect(
      screen.getByRole("radio", { name: /draft, one click/i }),
    ).toBeChecked();

    // User makes a dirty selection before a server refresh updates currentTier.
    fireEvent.click(screen.getByRole("radio", { name: /approve every time/i }));
    expect(
      screen.getByRole("radio", { name: /approve every time/i }),
    ).toBeChecked();

    rerender(
      <ScopeGrantRow
        actionClass="finance.payment_failed"
        currentTier="auto"
        grantedAt="2026-06-02T00:00:00Z"
      />,
    );
    expect(
      screen.getByRole("radio", { name: /approve every time/i }),
    ).toBeChecked();
  });

  test("maps TimeoutError to plain-language timeout copy instead of raw DOMException message", async () => {
    const timeoutErr = new DOMException("signal timed out", "TimeoutError");
    (global.fetch as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      timeoutErr,
    );

    render(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );
    const revokeBtn = screen.getByRole("button", {
      name: "Revoke CVE security alert",
    });
    fireEvent.click(revokeBtn);

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("Request timed out — please try again.");
    expect(alert).not.toHaveTextContent("signal timed out");
    expect(revokeBtn).toHaveAttribute(
      "aria-describedby",
      "security.cve_alert-error",
    );
  });

  test("retired row clears transient Revoked state and returns null when currentTier updates to null", async () => {
    (global.fetch as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({}),
    });

    const { container, rerender } = render(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier="draft_one_click"
        grantedAt="2026-05-19T00:00:00Z"
      />,
    );
    fireEvent.click(
      screen.getByRole("button", { name: "Revoke CVE security alert" }),
    );
    await screen.findByRole("status");

    rerender(
      <ScopeGrantRow
        actionClass="security.cve_alert"
        currentTier={null}
        grantedAt={null}
      />,
    );
    expect(container.firstChild).toBeNull();
  });
});
