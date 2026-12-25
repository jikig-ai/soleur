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

  it("desktop renders stop-new-requests subtitle, 'Est. Limit Left' header (not 'Cap Left'), and settled-spend footer legend", async () => {
    stubDelegations([baseDelegation]);
    render(<DelegationFundedPane workspaceId="ws-1" flagEnabled={true} />);

    await waitFor(() =>
      expect(screen.getByText("Funded for Others")).toBeInTheDocument(),
    );

    expect(
      screen.getByText(
        /Limits pause new requests once recorded spend reaches the cap; in-flight turns and late provider adjustments still bill to your Anthropic account\./,
      ),
    ).toBeInTheDocument();

    expect(screen.getByText("Est. Limit Left")).toBeInTheDocument();
    expect(screen.queryByText("Cap Left")).toBeNull();

    expect(
      screen.getByText(
        /Settled spend only — excludes in-flight turns and late provider adjustments\. Dashes \(—\) mean unknown, not \$0\. Limits stop new requests only; set a provider-side limit in your Anthropic Console too\./,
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

  it("spendUnavailable renders '—' (never '$0.00') and honest fail-closed / in-flight status banner", async () => {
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
      "Spend figures are temporarily unavailable — dashes below mean unknown, not zero. Pre-request spend checks remain active for new requests (and fail closed if spend cannot be verified), but already in-flight turns may finish and bill to your Anthropic account. Try again shortly.",
    );
    expect(status.textContent).not.toContain("Your caps still apply");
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
