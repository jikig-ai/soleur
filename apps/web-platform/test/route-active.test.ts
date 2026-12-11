import { describe, it, expect } from "vitest";
import { isRouteActive } from "@/lib/route-active";

describe("isRouteActive", () => {
  describe("exact and segment-boundary prefix matching", () => {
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

    it("allows filenames containing double dots inside a segment", () => {
      expect(
        isRouteActive("/dashboard/settings/team/foo..bar", href),
      ).toBe(true);
    });

    it.each([
      "/dashboard/settings",
      "/dashboard/settings/team-activity",
      "/dashboard/settings/team2",
      "/dashboard/settings/Team",
      "/dashboard/settings/team%2Factivity",
      "/dashboard/settings/team?tab=1",
      "/dashboard/settings/team/?tab=1",
      "/dashboard/settings/team#members",
      "/dashboard/settings/team/#members",
      "/dashboard/settings/team/../team-activity",
      "/dashboard/settings/team/..",
    ])("returns false for non-matching ancestor, sibling, or variant path %s", (pathname) => {
      expect(isRouteActive(pathname, href)).toBe(false);
    });
  });

  describe("exact: true mode", () => {
    const href = "/dashboard/settings";

    it.each([
      "/dashboard/settings",
      "/dashboard/settings/",
      "/dashboard/settings///",
    ])("returns true for exact path %s", (pathname) => {
      expect(isRouteActive(pathname, href, { exact: true })).toBe(true);
    });

    it("normalizes trailing slashes on href in exact mode", () => {
      expect(
        isRouteActive("/dashboard/settings", "/dashboard/settings/", {
          exact: true,
        }),
      ).toBe(true);
    });

    it.each([
      "/dashboard/settings/billing",
      "/dashboard/settings/privacy",
      "/dashboard/settings-v2",
    ])("returns false for sub-route or sibling %s", (pathname) => {
      expect(isRouteActive(pathname, href, { exact: true })).toBe(false);
    });
  });

  describe("root '/', non-rooted, protocol-relative, and nullish boundaries", () => {
    it.each(["/dashboard", "/", "///"])(
      "matches %s under root '/' when exact is false",
      (pathname) => {
        expect(isRouteActive(pathname, "/")).toBe(true);
      },
    );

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
      ["/?foo=1", "/"],
      ["#section", "/"],
      ["/#section", "/"],
      ["//example.com/a", "//example.com"],
      ["//example.com/a", "/"],
      ["team/a", "team"],
      ["/team/a", "team"],
      ["https://example.com/a", "https://example.com"],
      ["/dashboard", ""],
    ] as const)(
      "returns false for invalid or non-rooted inputs (%s, %s)",
      (pathname, href) => {
        expect(isRouteActive(pathname, href)).toBe(false);
        expect(isRouteActive(pathname, href, { exact: true })).toBe(false);
      },
    );

    it("handles pathological repeated-slash inputs in linear time without backtracking", () => {
      const internalSlashes = "/a" + "/".repeat(50_000) + "b";
      const trailingSlashes = "/a" + "/".repeat(50_000);
      const start = performance.now();
      expect(isRouteActive(internalSlashes, "/a")).toBe(true);
      expect(isRouteActive(internalSlashes, "/b")).toBe(false);
      expect(isRouteActive(trailingSlashes, "/a", { exact: true })).toBe(true);
      expect(performance.now() - start).toBeLessThan(100);
    });
  });
});
