import { describe, test, expect, vi, beforeEach } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";

vi.mock("next/font/local", () => ({
  default: () => ({ className: "mock-sans", variable: "--font-inter" }),
}));

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({
    rpc: vi.fn(),
    auth: { refreshSession: vi.fn() },
  }),
}));

vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: vi.fn(),
}));

import { FailedState } from "@/components/connect-repo/failed-state";
import { REPO_ACCESS_DENIED_CODE } from "@/lib/repo-connect-codes";

describe("<FailedState> repository access refusal", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  test("the refusal code renders its own headline, body and steps instead of the generic copy", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode={REPO_ACCESS_DENIED_CODE}
        errorMessage="refused"
      />,
    );
    expect(
      screen.getByRole("heading", { name: "Soleur can't set up this project" }),
    ).toBeInTheDocument();
    expect(
      screen.getByText(
        "Soleur only connects or creates a repository where your GitHub account can make changes and the Soleur GitHub App has access. Nothing was connected.",
      ),
    ).toBeInTheDocument();
    expect(
      screen.getByText("Choose an existing repository your GitHub account can make changes to."),
    ).toBeInTheDocument();
    expect(
      screen.getByText(
        "Or ask the repository's owner to give your GitHub account the Write role on it, then choose it again.",
      ),
    ).toBeInTheDocument();
    expect(
      screen.getByText(
        "If the Soleur GitHub App should have access, update its repository access on GitHub, then try again.",
      ),
    ).toBeInTheDocument();
    expect(screen.getByText("If your account already has that access, GitHub may have been briefly unavailable: wait a moment, then try again.")).toBeInTheDocument();
    expect(screen.queryByText(/project setup failed/i)).toBeNull();
  });

  test("the copy covers both connecting and creating a repository", () => {
    render(<FailedState onRetry={() => {}} errorCode={REPO_ACCESS_DENIED_CODE} />);
    const body = document.body.textContent ?? "";
    expect(body).toMatch(/connects or creates/);
  });

  test("the primary action is 'Choose a different repository' and returns to repository choice", () => {
    const onRetry = vi.fn();
    render(<FailedState onRetry={onRetry} errorCode={REPO_ACCESS_DENIED_CODE} />);
    const cta = screen.getByRole("button", { name: "Choose a different repository" });
    expect(screen.queryByRole("button", { name: /try again/i })).toBeNull();
    fireEvent.click(cta);
    expect(onRetry).toHaveBeenCalledTimes(1);
  });
});
