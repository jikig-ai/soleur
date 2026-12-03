import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";
import { InviteActions } from "@/app/(public)/invite/[token]/invite-actions";

// next/navigation useRouter is used by the component; stub it.
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn() }),
}));

const BASE = {
  invitationId: "inv-1",
  token: "tok-abc",
};

describe("InviteActions — invitee-email gating", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({ ok: true, json: () => Promise.resolve({}) }),
    );
  });

  it("mismatch: authenticated but not the intended invitee → Accept disabled, neutral notice, no raw code", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={true}
        isIntendedInvitee={false}
        inviteeEmail="intended@jikigai.com"
        signedInEmail="someone.else@jikigai.com"
      />,
    );

    const accept = screen.getByRole("button", { name: /accept invitation/i });
    expect(accept).toBeDisabled();

    // The invited email is surfaced so the user knows which account to use.
    expect(screen.getByText(/intended@jikigai\.com/i)).toBeInTheDocument();

    // The raw server reason code must never render.
    expect(screen.queryByText(/not_intended_invitee/i)).toBeNull();

    // The failed-action alert (semantic role) must NOT be the mismatch surface.
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("mismatch with no signed-in email (no-email OAuth account) → Accept still disabled, notice still shown", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={true}
        isIntendedInvitee={false}
        inviteeEmail="intended@jikigai.com"
        signedInEmail=""
      />,
    );
    expect(
      screen.getByRole("button", { name: /accept invitation/i }),
    ).toBeDisabled();
    expect(screen.getByText(/intended@jikigai\.com/i)).toBeInTheDocument();
    // No "signed in as" clause when the account has no email.
    expect(screen.queryByText(/signed in as/i)).toBeNull();
  });

  it("match: authenticated and is the intended invitee → Accept enabled, no mismatch notice", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={true}
        isIntendedInvitee={true}
        inviteeEmail="intended@jikigai.com"
        signedInEmail="intended@jikigai.com"
      />,
    );

    const accept = screen.getByRole("button", { name: /accept invitation/i });
    expect(accept).not.toBeDisabled();
    expect(screen.queryByText(/signed in as/i)).toBeNull();
  });

  it("unauthenticated → signup CTA unchanged", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={false}
        isIntendedInvitee={false}
        inviteeEmail="intended@jikigai.com"
        signedInEmail=""
      />,
    );
    expect(
      screen.getByText(/create an account to join/i),
    ).toBeInTheDocument();
  });

  it("humanized error: a defensive 403 not_intended_invitee renders human copy, not the raw code", async () => {
    const mockFetch = vi.fn().mockResolvedValue({
      ok: false,
      json: () => Promise.resolve({ error: "not_intended_invitee" }),
    });
    vi.stubGlobal("fetch", mockFetch);

    render(
      <InviteActions
        {...BASE}
        isAuthenticated={true}
        isIntendedInvitee={true}
        inviteeEmail="intended@jikigai.com"
        signedInEmail="intended@jikigai.com"
      />,
    );

    fireEvent.click(screen.getByRole("button", { name: /accept invitation/i }));

    // Assert the request contract, not just that fetch fired.
    await vi.waitFor(() => {
      expect(mockFetch).toHaveBeenCalledWith(
        "/api/workspace/accept-invite",
        expect.objectContaining({
          method: "POST",
          body: JSON.stringify({ invitationId: "inv-1" }),
        }),
      );
    });

    // Raw token must not leak; a human-readable message must appear.
    const humanCopy = await screen.findByText(
      /isn't addressed to your account/i,
    );
    expect(humanCopy).toBeInTheDocument();
    expect(screen.queryByText(/not_intended_invitee/i)).toBeNull();
  });
});

// R6-1 / R7-1: anonymisation (085) NULLs invitee_email and page.tsx passes
// null through. The email-removed state is decided BEFORE the auth branch: a
// signed-out visitor must not be asked to create an account for an invitation
// that cannot be accepted. The notice names no account (the inviter is usually
// the deleted one) and Accept stays disabled.
describe("InviteActions — invitation whose email was removed", () => {
  it("signed in: neutral copy, no empty 'sent to' sentence, Accept disabled, dashboard hop", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={true}
        isIntendedInvitee={false}
        inviteeEmail={null}
        signedInEmail="someone@jikigai.com"
      />,
    );
    expect(screen.queryByText(/was sent to/i)).toBeNull();
    expect(
      screen.getByText(/no longer has an email address/i),
    ).toBeInTheDocument();
    expect(
      screen.getByText(/ask an owner of this workspace to send a new one\./i),
    ).toBeInTheDocument();
    expect(screen.queryByText(/person who invited you/i)).toBeNull();
    expect(
      screen.getByRole("button", { name: /accept invitation/i }),
    ).toBeDisabled();
    expect(
      screen.getByRole("link", { name: /go to your dashboard/i }),
    ).toHaveAttribute("href", "/dashboard");
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("signed out: the notice, no signup or sign-in link", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={false}
        isIntendedInvitee={false}
        inviteeEmail={null}
        signedInEmail=""
      />,
    );
    expect(
      screen.getByText(/no longer has an email address/i),
    ).toBeInTheDocument();
    expect(
      screen.getByText(/ask an owner of this workspace to send a new one\./i),
    ).toBeInTheDocument();
    expect(screen.queryByText(/create an account/i)).toBeNull();
    expect(screen.queryByRole("link", { name: /sign in/i })).toBeNull();
    expect(screen.queryByRole("link", { name: /dashboard/i })).toBeNull();
    for (const link of screen.queryAllByRole("link")) {
      expect(link.getAttribute("href") ?? "").not.toMatch(/\/(signup|login)/);
    }
    expect(
      screen.getByRole("button", { name: /accept invitation/i }),
    ).toBeDisabled();
  });

  // R8-6: the signed-out card is not a dead end. The forward hop is the public
  // site, not the app's "/": that redirects to /dashboard and from there to
  // sign-in, the very hop this card must not offer.
  it("signed out: a neutral link to the public site", () => {
    render(
      <InviteActions
        {...BASE}
        isAuthenticated={false}
        isIntendedInvitee={false}
        inviteeEmail={null}
        signedInEmail=""
      />,
    );
    expect(
      screen.getByRole("link", { name: /learn about soleur/i }),
    ).toHaveAttribute("href", "https://soleur.ai");
  });

  it.each([true, false])(
    "the notice is #invite-unavailable-notice and describes the disabled Accept (signed in: %s)",
    (isAuthenticated) => {
      render(
        <InviteActions
          {...BASE}
          isAuthenticated={isAuthenticated}
          isIntendedInvitee={false}
          inviteeEmail={null}
          signedInEmail=""
        />,
      );
      const notice = screen.getByText(/no longer has an email address/i);
      expect(notice).toHaveAttribute("id", "invite-unavailable-notice");
      expect(
        screen.getByRole("button", { name: /accept invitation/i }),
      ).toHaveAttribute("aria-describedby", "invite-unavailable-notice");
    },
  );
});
