import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { PendingInvitesList } from "@/components/settings/pending-invites-list";

// FR1 (owner-gated Cancel control) + FR2 (server-confirmed optimistic removal —
// no silent no-op). feat-cancel-pending-invite, #4634.

const INVITE = {
  id: "inv-1",
  invitee_email: "jean.deruelle@gmail.com",
  role: "member",
  expires_at: new Date(Date.now() + 6 * 86400_000).toISOString(),
  created_at: new Date().toISOString(),
};

const originalFetch = global.fetch;

beforeEach(() => {
  vi.restoreAllMocks();
});
afterEach(() => {
  global.fetch = originalFetch;
});

describe("PendingInvitesList — Cancel action", () => {
  test("renders no Cancel control when isOwner=false", () => {
    render(<PendingInvitesList invites={[INVITE]} workspaceId="ws-1" isOwner={false} />);
    expect(screen.getByText(INVITE.invitee_email)).toBeTruthy();
    expect(screen.queryByRole("button", { name: /cancel/i })).toBeNull();
  });

  test("owner sees a Cancel control per row", () => {
    render(<PendingInvitesList invites={[INVITE]} workspaceId="ws-1" isOwner={true} />);
    expect(screen.getByRole("button", { name: /cancel/i })).toBeTruthy();
  });

  test("removes the row only after the server confirms {ok:true}", async () => {
    global.fetch = vi.fn(async () =>
      new Response(JSON.stringify({ ok: true }), { status: 200 }),
    ) as unknown as typeof fetch;

    render(<PendingInvitesList invites={[INVITE]} workspaceId="ws-1" isOwner={true} />);
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));

    await waitFor(() => {
      expect(screen.queryByText(INVITE.invitee_email)).toBeNull();
    });
    expect(global.fetch).toHaveBeenCalledWith(
      "/api/workspace/cancel-invite",
      expect.objectContaining({ method: "POST" }),
    );
  });

  test("keeps the row visible while in flight — confirmed removal, not optimistic", async () => {
    let resolveFetch!: (r: Response) => void;
    global.fetch = vi.fn(
      () => new Promise<Response>((r) => { resolveFetch = r; }),
    ) as unknown as typeof fetch;

    render(<PendingInvitesList invites={[INVITE]} workspaceId="ws-1" isOwner={true} />);
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));

    // In flight: button disabled, row STILL present (would be gone if optimistic).
    await waitFor(() => {
      const btn = screen.getByRole("button", { name: /cancel/i }) as HTMLButtonElement;
      expect(btn.disabled).toBe(true);
    });
    expect(screen.getByText(INVITE.invitee_email)).toBeTruthy();

    // Server confirms → row removed.
    resolveFetch(new Response(JSON.stringify({ ok: true }), { status: 200 }));
    await waitFor(() => {
      expect(screen.queryByText(INVITE.invitee_email)).toBeNull();
    });
  });

  test("restores the row and surfaces an error when the server returns 500", async () => {
    global.fetch = vi.fn(async () =>
      new Response(JSON.stringify({ error: "rpc_failed" }), { status: 500 }),
    ) as unknown as typeof fetch;

    render(<PendingInvitesList invites={[INVITE]} workspaceId="ws-1" isOwner={true} />);
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));

    // Row must remain (no silent no-op) and an error must be visible.
    await waitFor(() => {
      expect(screen.getByText(/couldn't cancel|could not cancel|failed|try again/i)).toBeTruthy();
    });
    expect(screen.getByText(INVITE.invitee_email)).toBeTruthy();
  });
});

// R6-1: anonymisation (085 anonymise_workspace_invitations) NULLs
// invitee_email on the deleting user's invitations while the row can stay
// pending (the kept-workspace path). The Team page must render that row and
// keep its Cancel action, so a co-owner can revoke it.
describe("PendingInvitesList — invitation whose email was removed", () => {
  const ANON_INVITE = { ...INVITE, id: "inv-anon", invitee_email: null };

  test("renders a neutral placeholder instead of crashing", () => {
    render(<PendingInvitesList invites={[ANON_INVITE]} workspaceId="ws-1" isOwner={false} />);
    expect(screen.getByText("Invitation (email removed)")).toBeTruthy();
    expect(screen.getByText("1 pending invite")).toBeTruthy();
  });

  test("renders alongside an ordinary row", () => {
    render(
      <PendingInvitesList invites={[INVITE, ANON_INVITE]} workspaceId="ws-1" isOwner={true} />,
    );
    expect(screen.getByText(INVITE.invitee_email)).toBeTruthy();
    expect(screen.getByText("Invitation (email removed)")).toBeTruthy();
    expect(screen.getAllByRole("button", { name: /cancel/i })).toHaveLength(2);
  });

  test("owner keeps a Cancel control with a meaningful accessible name", () => {
    render(<PendingInvitesList invites={[ANON_INVITE]} workspaceId="ws-1" isOwner={true} />);
    const btn = screen.getByRole("button", { name: /cancel/i });
    const name = btn.getAttribute("aria-label") ?? "";
    expect(name).toMatch(/email removed/i);
    expect(name).toMatch(/member/);
    expect(name).not.toMatch(/null|undefined/);
  });

  test("Cancel revokes the row by id", async () => {
    global.fetch = vi.fn(async () =>
      new Response(JSON.stringify({ ok: true }), { status: 200 }),
    ) as unknown as typeof fetch;

    render(<PendingInvitesList invites={[ANON_INVITE]} workspaceId="ws-1" isOwner={true} />);
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));

    await waitFor(() => {
      expect(screen.queryByText("Invitation (email removed)")).toBeNull();
    });
    const init = (global.fetch as unknown as ReturnType<typeof vi.fn>).mock.calls[0][1] as RequestInit;
    expect(JSON.parse(init.body as string)).toEqual({ workspaceId: "ws-1", invitationId: "inv-anon" });
  });
});
