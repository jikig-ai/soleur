import { describe, it, expect } from "vitest";
import { isRouteActive } from "@/lib/route-active";

describe("isRouteActive", () => {
  describe("T1 — exact and segment-boundary prefix matching", () => {
    const href = "/dashboard/settings/team";

    it.each([
      "/dashboard/settings/team",
      "/dashboard/settings/team/",
      "/dashboard/settings/team///",
      "/dashboard/settings/team/invite",
    ])("returns true for matching path %s", (pathname) => {
      expect(isRouteActive(pathname, href)).toBe(true);
    });

    it("normalizes trailing slashes on href as well", () => {
      expect(
        isRouteActive("/dashboard/settings/team", "/dashboard/settings/team/"),
      ).toBe(true);
      expect(
        isRouteActive(
          "/dashboard/settings/team/invite",
          "/dashboard/settings/team/",
        ),
      ).toBe(true);
    });

    it.each([
      "/dashboard/settings/team-activity",
      "/dashboard/settings/team2",
      "/dashboard/settings/Team",
      "/dashboard/settings/team%2Factivity",
      "/dashboard/settings/team?tab=1",
      "/dashboard/settings/team#members",
    ])("returns false for non-matching sibling/variant path %s", (pathname) => {
      expect(isRouteActive(pathname, href)).toBe(false);
    });
  });

  describe("T2 — exact: true mode", () => {
    const href = "/dashboard/settings";

    it.each([
      "/dashboard/settings",
      "/dashboard/settings/",
      "/dashboard/settings///",
    ])("returns true for exact path %s", (pathname) => {
      expect(isRouteActive(pathname, href, { exact: true })).toBe(true);
    });

    it.each([
      "/dashboard/settings/billing",
      "/dashboard/settings/privacy",
      "/dashboard/settings-v2",
    ])("returns false for sub-route or sibling %s", (pathname) => {
      expect(isRouteActive(pathname, href, { exact: true })).toBe(false);
    });
  });

  describe("T3 — root '/', non-rooted, and nullish boundaries", () => {
    it("matches sub-routes under root '/' when exact is false", () => {
      expect(isRouteActive("/dashboard", "/")).toBe(true);
      expect(isRouteActive("/", "/")).toBe(true);
      expect(isRouteActive("///", "/")).toBe(true);
    });

    it("restricts root '/' to root path only when exact is true", () => {
      expect(isRouteActive("/", "/", { exact: true })).toBe(true);
      expect(isRouteActive("///", "/", { exact: true })).toBe(true);
      expect(isRouteActive("/dashboard", "/", { exact: true })).toBe(false);
    });

    it.each([
      [null, "/dashboard"],
      [undefined, "/dashboard"],
      ["", "/dashboard"],
      ["?foo=1", "/"],
      ["#section", "/"],
      ["team/a", "team"],
      ["/team/a", "team"],
      ["https://example.com/a", "https://example.com"],
      ["/dashboard", ""],
    ] as const)(
      "returns false for nullish or non-rooted inputs (%s, %s)",
      (pathname, href) => {
        expect(isRouteActive(pathname, href)).toBe(false);
        expect(isRouteActive(pathname, href, { exact: true })).toBe(false);
      },
    );
  });
});
