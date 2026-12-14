import { describe, test, expect } from "vitest";
import {
  defaultStateCopyFor,
  adminOverrideCopy,
  downgradeBannerCopy,
  AT_CAPACITY_BANNER,
  LOADING_COPY,
  ERROR_COPY,
} from "../components/concurrency/upgrade-copy";

describe("upgrade-copy", () => {
  test.each([
    ["free", 1, "Your conversation is working."],
    ["solo", 2, "Both conversations are working."],
    ["startup", 5, "All 5 of your conversations are working."],
    ["scale", 50, "All 50 of your conversations are working."],
    ["enterprise", 50, "All 50 of your conversations are working."],
  ] as const)(
    "%s tier cap-hit returns neutral beta capacity copy with no retired prices, tier names, or /pricing links",
    (tier, cap, expectedTitle) => {
      const copy = defaultStateCopyFor(tier, cap);
      expect(copy.title).toBe(expectedTitle);
      expect(copy.subhead).toContain(
        `up to ${cap} ${cap === 1 ? "conversation" : "conversations"} in parallel`,
      );
      expect(copy.primaryCtaLabel).toBe("Email us for more capacity");
      expect(copy.targetTier).toBeNull();
      expect(copy.secondaryLink).toBeNull();
      const combined = `${copy.title} ${copy.subhead} ${copy.primaryCtaLabel}`;
      expect(combined).not.toMatch(/\$49|\$149|\$499|\bSolo\b|\bStartup\b|\bScale\b|\/pricing|department/i);
    },
  );

  test("admin-override copy references a custom parallel set by the team and links hello@soleur.ai", () => {
    const copy = adminOverrideCopy(100);
    expect(copy.title).toBe("All 100 of your conversations are working.");
    expect(copy.subhead).toContain("custom parallel set by our team");
    expect(copy.primaryCtaLabel).toBe("Email support");
    expect(copy.primaryCtaHref).toBe("mailto:hello@soleur.ai");
  });

  test("at-capacity banner links to in-app billing settings (no /pricing 404)", () => {
    expect(AT_CAPACITY_BANNER.message).toContain("parallel capacity");
    expect(AT_CAPACITY_BANNER.message).not.toMatch(/pricing/i);
    expect(AT_CAPACITY_BANNER.cta?.href).toBe("/dashboard/settings/billing");
  });

  test("downgrade banner uses neutral copy without retired tier names and links billing settings", () => {
    const banner = downgradeBannerCopy("solo");
    expect(banner.message).toContain("parallel conversation capacity has been updated");
    expect(banner.message).not.toMatch(/\bSolo\b|\bStartup\b|\bScale\b/i);
    expect(banner.cta?.href).toBe("/dashboard/settings/billing");
  });

  test("loading + error copy exposed with hello@soleur.ai support link", () => {
    expect(LOADING_COPY.title).toBe("Opening checkout");
    expect(ERROR_COPY.title).toBe("Checkout didn't open.");
    expect(ERROR_COPY.secondaryLink.href).toBe("mailto:hello@soleur.ai");
  });
});
