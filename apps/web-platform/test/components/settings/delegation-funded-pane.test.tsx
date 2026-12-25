import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

let mockIsMobile = false;

vi.mock("@/hooks/use-is-mobile", () => ({
  useIsMobile: () => mockIsMobile,
}));

import { DelegationFundedPane } from "@/components/settings/delegation-funded-pane";

const baseDelegation = {
  id: "deleg-1",
  granteeDisplayName: "alex",
  todaySpentCents: 450,
  mtdSpentCents: 1200,
  capRemainingCents: 1550,
  lastInvocationAt: "2026-04-17T10:00:00Z",
};

function stubDelegations(delegations: Array<Record<string, unknown>>) {
  const fetchMock = vi.fn(async () =>
    new Response(JSON.stringify({ delegations }), { status: 200 }),
  );
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
}

describe("DelegationFundedPane — OD-08 (#14514) spend-limit and unknown-spend copy", () => {
  beforeEach(() => {
    mockIsMobile = false;
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("desktop renders post-hoc accounting subtitle, 'Est. Limit Left' header (not 'Cap Left'), and settled-spend footer legend", async () => {
    stubDelegations([baseDelegation]);
    render(<DelegationFundedPane workspaceId="ws-1" flagEnabled={true} />);

    await waitFor(() =>
      expect(screen.getByText("Funded for Others")).toBeInTheDocument(),
    );

    expect(
      screen.getByText(
        /Configured daily and hourly thresholds are recorded post-hoc for accounting and audit attribution — they do not block requests before dispatch or cap billing at Anthropic\. Revoking a delegation blocks new delegated key leases; in-flight turns and late provider adjustments still bill to your Anthropic account\./,
      ),
    ).toBeInTheDocument();

    expect(screen.getByText("Est. Limit Left")).toBeInTheDocument();
    expect(screen.queryByText("Cap Left")).toBeNull();

    expect(
      screen.getByText(
        /Settled spend only — excludes in-flight turns and late provider adjustments\. Dashes \(—\) mean unknown, not \$0\. Delegation thresholds are post-hoc accounting and attribution controls only \(not pre-request spend blocks or provider billing caps\); set a provider-side limit in your Anthropic Console\./,
      ),
    ).toBeInTheDocument();
  });

  it("mobile renders 'Est. Limit Left' tile (not 'Cap Left') and footer legend", async () => {
    mockIsMobile = true;
    stubDelegations([baseDelegation]);
    render(<DelegationFundedPane workspaceId="ws-1" flagEnabled={true} />);

    await waitFor(() =>
      expect(screen.getByText("Est. Limit Left")).toBeInTheDocument(),
    );
    expect(screen.queryByText("Cap Left")).toBeNull();
    expect(
      screen.getByText(/Dashes \(—\) mean unknown, not \$0\./),
    ).toBeInTheDocument();
  });

  it("spendUnavailable renders '—' (never '$0.00') and honest post-hoc delegation / revoke status banner", async () => {
    stubDelegations([
      {
        ...baseDelegation,
        todaySpentCents: null,
        mtdSpentCents: null,
        capRemainingCents: null,
      },
    ]);
    render(<DelegationFundedPane workspaceId="ws-1" flagEnabled={true} />);

    const status = await screen.findByRole("status");
    expect(status.textContent?.replace(/\s+/g, " ")).toContain(
      "Spend figures are temporarily unavailable — dashes below mean unknown, not zero. Revoking a delegation still blocks new delegated key leases, while delegation thresholds remain post-hoc accounting controls only; all usage on your key (including in-flight turns and late adjustments) bills directly to your Anthropic account. Set a provider-side limit in your Anthropic Console, and try again shortly.",
    );
    expect(status.textContent).not.toContain("Your caps still apply");
    expect(status.textContent).not.toContain("Pre-request spend checks remain active");
    expect(screen.queryByText("$0.00")).toBeNull();
    expect(screen.getAllByText("—").length).toBeGreaterThanOrEqual(3);
  });

  it("revoke confirm dialog warns that turns already in progress may finish and bill", async () => {
    stubDelegations([baseDelegation]);
    const confirmMock = vi.fn(() => false);
    vi.stubGlobal("confirm", confirmMock);

    render(<DelegationFundedPane workspaceId="ws-1" flagEnabled={true} />);

    const revokeBtn = await screen.findByRole("button", { name: /^revoke$/i });
    await userEvent.click(revokeBtn);

    expect(confirmMock).toHaveBeenCalledWith(
      "Revoke this delegation? New requests will be blocked immediately, though any turn already in progress may finish and bill to your Anthropic account.",
    );
  });
});
