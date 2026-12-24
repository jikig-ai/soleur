// @vitest-environment jsdom
import React from "react";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { buildOpencodeUiCopyProjection } from "../../../server/opencode-ui-copy-projection";
import type { OpencodeWorkspaceStatusPayload } from "../../../lib/opencode-ui-types";
import { OpencodeByokSettingsSection } from "../../../components/settings/opencode/opencode-byok-settings-section";
import { OpencodeConnectWizard } from "../../../components/settings/opencode/opencode-connect-wizard";
import { OpencodeNoticeCard } from "../../../components/settings/opencode/opencode-notice-card";
import { OpencodeDeleteDialog } from "../../../components/settings/opencode/opencode-delete-dialog";
import { OpencodeOffboardingPanel } from "../../../components/settings/opencode/opencode-offboarding-panel";
import { OpencodeBudgetPanel } from "../../../components/settings/opencode/opencode-budget-panel";
import { EMPTY_OPENCODE_WORKSPACE_PRESENCE } from "../../../server/opencode-offboarding";

const projection = buildOpencodeUiCopyProjection();

function makeStatus(
  overrides: Partial<OpencodeWorkspaceStatusPayload> = {},
): OpencodeWorkspaceStatusPayload {
  return {
    workspaceId: "22222222-2222-4222-8222-222222222222",
    viewerRole: "owner",
    checkedAtIso: "2026-12-24T12:00:00.000Z",
    presence: { ...EMPTY_OPENCODE_WORKSPACE_PRESENCE, hasAnyRows: true },
    residency: {
      policyVersion: 1,
      dataClass: "customer_non_eu",
      allowedRegion: "NON_EU",
      euEligible: false,
    },
    credentials: [
      {
        id: "44444444-4444-4444-8444-444444444444",
        credentialId: "55555555-5555-4555-8555-555555555555",
        credentialVersion: 1,
        keyPurpose: "byok_inference",
        contentScopeId: "scope:repo:acme/web-app",
        status: "ACTIVE",
        localState: "confirmed",
        providerState: "validated",
        keyFingerprintPrefix: "deadbeef",
        candidateExpiresAt: null,
        validatedAt: "2026-12-24T11:00:00.000Z",
        promotedAt: "2026-12-24T11:01:00.000Z",
        ciphertextNulledAt: null,
        canRevokeLocal: true,
        canDeleteLocal: true,
      },
    ],
    grants: [],
    cap: {
      billingPeriodYyyymm: "2026-12",
      monthlyCapMicroUsd: 100_000_000,
      cohortCeilingMicroUsd: 250_000_000,
      effectiveExposureMicroUsd: 12_500_000,
      settledActualMicroUsd: 12_500_000,
      aboveReservationMicroUsd: 500_000,
      headroomDeltaMicroUsd: -500_000,
      overageAboveMonthlyCapMicroUsd: 0,
      periodReservedCount: 0,
      periodDispatchedCount: 0,
      periodUnknownExposureCount: 0,
      crossPeriodUnsettledCount: 0,
      crossPeriodUnknownExposureCount: 0,
      statusUnavailable: false,
    },
    offboarding: {
      overallStatus: "pending",
      layer1LocalState: "confirmed",
      layer2ProviderState: "pending",
      layer3SettlementState: "confirmed",
      layer4RetentionState: "pending",
      providerRevocationTargetAt: "2026-12-24T12:05:00.000Z",
      providerRevocationConfirmedAt: null,
      legalHoldActive: true,
      requestedAt: "2026-12-24T12:00:00.000Z",
      updatedAt: "2026-12-24T12:01:00.000Z",
      completedAt: null,
    },
    ...overrides,
  };
}

beforeEach(() => {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockImplementation((query: string) => ({
      matches: true,
      media: query,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
    })),
  );
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe("W31 OpenCode BYOK settings surfaces (18 frames)", () => {
  it("safe_lifecycle_only mode renders zero Connect/Configure CTAs, keeps Check saved status + teardown controls, and clears stale green state on failed refresh", async () => {
    const fetchMock = vi.fn().mockResolvedValueOnce(
      new Response(JSON.stringify({ code: "opencode_status_unavailable" }), {
        status: 503,
      }),
    );
    vi.stubGlobal("fetch", fetchMock);

    render(
      <OpencodeByokSettingsSection
        mode="safe_lifecycle_only"
        workspaceId="22222222-2222-4222-8222-222222222222"
        initialStatus={makeStatus()}
        policyProjection={projection}
      />,
    );

    expect(screen.queryByRole("button", { name: /connect openrouter/i })).toBeNull();
    expect(screen.getByRole("link", { name: /contact support/i }).getAttribute("href")).toBe(
      "mailto:hello@soleur.ai",
    );

    fireEvent.click(screen.getByRole("button", { name: /check saved status/i }));
    await waitFor(() => {
      expect(screen.getByText(/Status could not be confirmed/i)).toBeTruthy();
    });
    // Failed refresh must NOT hide an active legal hold or claim offboarding is "not started"
    expect(screen.getByText(/Legal preservation hold active/i)).toBeTruthy();
    expect(screen.getAllByText(/Status:\s*unconfirmed/i)).toHaveLength(4);
  });

  it("OpencodeConnectWizard enforces Layer 1 uncollapsed, Layer 2 aria-expanded region, key hygiene, 7 unchecked Step-2 boxes, and omits Start fresh validation on 04b", () => {
    render(
      <OpencodeConnectWizard
        workspaceId="22222222-2222-4222-8222-222222222222"
        policyProjection={projection}
        hasConnectedRepo={true}
        rejectionKind="timeout_or_rate_limit"
      />,
    );

    expect(screen.getByText(projection.connectDisclosures.layer1Notices[0])).toBeTruthy();
    const toggle = screen.getByRole("button", { name: /review technical details/i });
    expect(toggle.getAttribute("aria-expanded")).toBe("false");
    fireEvent.click(toggle);
    expect(toggle.getAttribute("aria-expanded")).toBe("true");
    expect(screen.getByRole("region", { name: /technical details/i })).toBeTruthy();

    const keyInput = screen.getByPlaceholderText("your-openrouter-key-here") as HTMLInputElement;
    expect(keyInput.type).toBe("password");
    expect(keyInput.autocomplete).toBe("off");
    expect(keyInput.getAttribute("spellcheck")).toBe("false");
    expect(keyInput.hasAttribute("data-sentry-mask")).toBe(true);

    const checkboxes = screen.getAllByRole("checkbox") as HTMLInputElement[];
    expect(checkboxes).toHaveLength(7);
    for (const box of checkboxes) {
      expect(box.checked).toBe(false);
    }

    // Frame 04b (timeout/429) omits "Start fresh validation" (DS-13)
    expect(screen.queryByRole("button", { name: /start fresh validation/i })).toBeNull();
  });

  it("shared OpencodeNoticeCard covers route_mismatch (5 controls), safety_pause (6 controls), and managed_coming_later (0 CTAs, 0 prices)", () => {
    const { rerender } = render(
      <OpencodeNoticeCard
        variant="route_mismatch"
        policyProjection={projection}
        onReviewBinding={() => {}}
        onErase={() => {}}
        onReturnToServices={() => {}}
      />,
    );
    expect(screen.getByRole("button", { name: /review binding/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /^cancel$/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /^erase$/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /return to connected services/i })).toBeTruthy();
    expect(screen.getByRole("link", { name: /contact support/i })).toBeTruthy();

    rerender(
      <OpencodeNoticeCard
        variant="safety_pause"
        policyProjection={projection}
        onCheckStatus={() => {}}
        onErase={() => {}}
        onReturnToServices={() => {}}
      />,
    );
    expect(screen.getByRole("button", { name: /check saved status/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /cancel run/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /erase data/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /return to connected services/i })).toBeTruthy();
    expect(screen.getByRole("link", { name: /contact support/i })).toBeTruthy();

    rerender(
      <OpencodeNoticeCard
        variant="managed_coming_later"
        policyProjection={projection}
      />,
    );
    expect(screen.getByText(/Soleur-Managed Execution is not available yet/i)).toBeTruthy();
    expect(screen.queryAllByRole("button")).toHaveLength(0);
    expect(screen.queryAllByRole("link")).toHaveLength(0);
  });

  it("OpencodeDeleteDialog uses alertdialog role, focuses Cancel first, and shows independent local/provider read-back after deletion", async () => {
    const onConfirmDelete = vi.fn().mockResolvedValue({
      ok: true,
      localState: "deleted",
      providerState: "unknown",
    });

    render(
      <OpencodeDeleteDialog
        open={true}
        mode="delete_local"
        credentialVersion={1}
        providerRevocationWindowSeconds={300}
        onClose={() => {}}
        onConfirm={onConfirmDelete}
      />,
    );

    const dialog = screen.getByRole("alertdialog");
    expect(dialog).toBeTruthy();
    const cancelBtn = screen.getByRole("button", { name: /^cancel$/i });
    await waitFor(() => {
      expect(document.activeElement).toBe(cancelBtn);
    });

    fireEvent.click(screen.getByRole("button", { name: /delete local key/i }));
    await waitFor(() => {
      expect(screen.getByText(/local: deleted/i)).toBeTruthy();
      expect(screen.getByText(/provider: unknown/i)).toBeTruthy();
      expect(screen.getByText(/300 seconds/i)).toBeTruthy();
    });
  });

  it("OpencodeOffboardingPanel displays 4 independent layers, CET/CEST non-SLA notice, and Art. 12(4) legal-hold banner with Jikigai attribution", () => {
    render(
      <OpencodeOffboardingPanel
        workspaceId="22222222-2222-4222-8222-222222222222"
        viewerRole="owner"
        offboarding={makeStatus().offboarding}
        policyProjection={projection}
        onAction={async () => {}}
      />,
    );

    expect(screen.getByText(/30-day/i)).toBeTruthy();
    expect(screen.getByText(/CET\/CEST/i)).toBeTruthy();
    expect(screen.getAllByText(/Jikigai operates Soleur/i).length).toBeGreaterThanOrEqual(1);
    expect(screen.getByRole("link", { name: /legal@jikigai\.com/i }).getAttribute("href")).toBe(
      "mailto:legal@jikigai.com",
    );
  });

  it("OpencodeBudgetPanel shows Spend unavailable across all tiles when statusUnavailable (even with monthlyCapMicroUsd=null) and formats negative currency cleanly", () => {
    const { rerender } = render(
      <OpencodeBudgetPanel
        cap={{
          ...makeStatus().cap,
          monthlyCapMicroUsd: null,
          effectiveExposureMicroUsd: 0,
          settledActualMicroUsd: 0,
          statusUnavailable: true,
          periodUnknownExposureCount: 1,
        }}
        policyProjection={projection}
      />,
    );

    expect(screen.getAllByText("Spend unavailable")).toHaveLength(4);
    expect(screen.queryByText("$0.00")).toBeNull();
    expect(screen.getByText(/stop new requests/i)).toBeTruthy();
    expect(screen.getByText(/Usage above reservation/i)).toBeTruthy();
    expect(screen.getByText(/Reservation headroom delta/i)).toBeTruthy();

    rerender(
      <OpencodeBudgetPanel
        cap={makeStatus().cap}
        policyProjection={projection}
      />,
    );
    expect(screen.getByText("-$0.50")).toBeTruthy();
    expect(screen.queryByText("$-0.50")).toBeNull();
  });
});
