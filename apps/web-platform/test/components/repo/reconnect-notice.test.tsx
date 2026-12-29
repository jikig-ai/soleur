import { describe, test, expect, vi, beforeEach } from "vitest";
import { render, screen } from "@testing-library/react";

// ---------------------------------------------------------------------------
// Mocks — control the shared reconnect hook so the notice can be tested in
// isolation (the hook itself is covered by use-reconnect.test.tsx).
// ---------------------------------------------------------------------------

const { mockReconnect, mockUseReconnect } = vi.hoisted(() => ({
  mockReconnect: vi.fn(),
  mockUseReconnect: vi.fn(),
}));

vi.mock("@/components/repo/use-reconnect", () => ({
  useReconnect: mockUseReconnect,
}));

import { ReconnectNotice } from "@/components/repo/reconnect-notice";

describe("ReconnectNotice", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockUseReconnect.mockReturnValue({
      reconnect: mockReconnect,
      isPending: false,
    });
  });

  test.each(["card", "banner"] as const)(
    "renders the notice copy + Reconnect button for variant=%s",
    (variant) => {
      render(<ReconnectNotice variant={variant} onReconnected={vi.fn()} />);
      expect(screen.getByText(/can't sync/i)).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /^reconnect$/i }),
      ).toBeInTheDocument();
    },
  );

  test("clicking Reconnect invokes the hook's reconnect()", () => {
    render(<ReconnectNotice variant="card" onReconnected={vi.fn()} />);
    screen.getByRole("button", { name: /^reconnect$/i }).click();
    expect(mockReconnect).toHaveBeenCalledTimes(1);
  });

  test("passes onReconnected through to useReconnect", () => {
    const onReconnected = vi.fn();
    render(<ReconnectNotice variant="card" onReconnected={onReconnected} />);
    expect(mockUseReconnect).toHaveBeenCalledWith(onReconnected);
  });

  test("uses the no-options reconnect path, so an unbound detect answer redirects to connect-repo", () => {
    render(<ReconnectNotice variant="banner" onReconnected={vi.fn()} />);
    // No options object: the hook's no-options branch owns the bound:false redirect.
    for (const call of mockUseReconnect.mock.calls) {
      expect(call).toHaveLength(1);
    }
  });

  test("disables the button and shows 'Reconnecting…' when pending", () => {
    mockUseReconnect.mockReturnValue({
      reconnect: mockReconnect,
      isPending: true,
    });
    render(<ReconnectNotice variant="banner" onReconnected={vi.fn()} />);
    const btn = screen.getByRole("button", { name: /reconnecting/i });
    expect(btn).toBeDisabled();
  });

  test("mode='not-eligible' variant='banner' renders neutral Settings -> Disconnect -> Connect copy, Open Settings link, zero buttons, and never calls useReconnect", () => {
    render(<ReconnectNotice variant="banner" mode="not-eligible" />);
    const notice = screen.getByTestId("reconnect-notice-not-eligible");
    expect(notice).toHaveAttribute("role", "alert");
    expect(notice).toHaveTextContent(
      "This project's GitHub connection isn't enabled for Soleur. Open Settings, choose Disconnect, then connect the repository again.",
    );
    const link = screen.getByRole("link", { name: /^open settings$/i });
    expect(link).toHaveAttribute("href", "/dashboard/settings#project");
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(mockUseReconnect).not.toHaveBeenCalled();
  });

  test("mode='not-eligible' variant='card' owner copy renders with zero buttons and zero links", () => {
    render(<ReconnectNotice variant="card" mode="not-eligible" />);
    const notice = screen.getByTestId("reconnect-notice-not-eligible");
    expect(notice).toHaveTextContent(
      "This project's GitHub connection isn't enabled for Soleur. Choose Disconnect below, then connect the repository again.",
    );
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
    expect(mockUseReconnect).not.toHaveBeenCalled();
  });

  test("mode='not-eligible' variant='card' member copy names ownerLabel and falls back to 'your workspace owner'", () => {
    const { rerender } = render(
      <ReconnectNotice
        variant="card"
        mode="not-eligible"
        audience="member"
        ownerLabel="Acme Co"
      />,
    );
    expect(screen.getByTestId("reconnect-notice-not-eligible")).toHaveTextContent(
      "This project's GitHub connection isn't enabled for Soleur. Ask Acme Co to open Settings, choose Disconnect, and connect the repository again.",
    );
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(screen.queryByRole("link")).not.toBeInTheDocument();

    rerender(
      <ReconnectNotice
        variant="card"
        mode="not-eligible"
        audience="member"
        ownerLabel="   "
      />,
    );
    expect(screen.getByTestId("reconnect-notice-not-eligible")).toHaveTextContent(
      "Ask your workspace owner to open Settings, choose Disconnect, and connect the repository again.",
    );
  });

  test("mode='not-eligible' variant='card' unknown audience advises reloading with zero controls", () => {
    render(
      <ReconnectNotice
        variant="card"
        mode="not-eligible"
        audience="unknown"
      />,
    );
    expect(screen.getByTestId("reconnect-notice-not-eligible")).toHaveTextContent(
      "This project's GitHub connection isn't enabled for Soleur. Your role in this workspace could not be checked right now — reload this page to check again.",
    );
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });
});
