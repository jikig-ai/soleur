import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { RuntimeExplainerBanner } from "@/components/dashboard/runtime-explainer-banner";

describe("RuntimeExplainerBanner (#14716)", () => {
  it("omits retired Security / CVE security alert while rendering all 7 active categories and Scope Grants link", () => {
    render(<RuntimeExplainerBanner onDismiss={vi.fn()} />);

    expect(screen.getByText("What runs while you sleep")).toBeInTheDocument();
    expect(screen.queryByText(/CVE security alert/i)).toBeNull();
    expect(screen.queryByText(/^Security$/)).toBeNull();

    for (const activeCategory of [
      "Money",
      "Engineering",
      "Triage",
      "Knowledge",
      "Customer replies",
      "Brand-critical sends",
      "Infrastructure",
    ]) {
      expect(screen.getByText(activeCategory)).toBeInTheDocument();
    }

    const link = screen.getByRole("link", { name: /Scope Grants/i });
    expect(link).toHaveAttribute("href", "/dashboard/settings/scope-grants");
  });
});
