import { describe, it, expect } from "vitest";
import {
  GITHUB_EVENT_STRATEGIES,
  resolveOwningDomain,
  isKnownGitHubActionClass,
} from "@/server/inngest/functions/github-event-strategies";

describe("github-event-strategies", () => {
  describe("strategy table shape", () => {
    it("has exactly 3 entries (the 3 active event classes)", () => {
      expect(Object.keys(GITHUB_EVENT_STRATEGIES).sort()).toEqual([
        "engineering.ci_failed",
        "engineering.pr_review_pending",
        "triage.p0p1_issue",
      ]);
    });

    it("each strategy declares sourceRefPrefix + urgency + redactSource", () => {
      for (const [name, strategy] of Object.entries(GITHUB_EVENT_STRATEGIES)) {
        expect(strategy.sourceRefPrefix, `${name}.sourceRefPrefix`).toBeTruthy();
        expect(strategy.urgency, `${name}.urgency`).toBeTruthy();
        expect(strategy.redactSource, `${name}.redactSource`).toBeTruthy();
      }
    });
  });

  describe("resolveOwningDomain (label routing)", () => {
    it("pr_review_pending → engineering (static)", () => {
      expect(resolveOwningDomain("engineering.pr_review_pending", {})).toBe("engineering");
    });

    it("ci_failed → engineering (static)", () => {
      expect(resolveOwningDomain("engineering.ci_failed", {})).toBe("engineering");
    });

    it("p0p1_issue with type/feature label → product", () => {
      const body = { issue: { labels: [{ name: "type/feature" }] } };
      expect(resolveOwningDomain("triage.p0p1_issue", body)).toBe("product");
    });

    it("p0p1_issue without type/feature label → engineering", () => {
      const body = { issue: { labels: [{ name: "type/bug" }] } };
      expect(resolveOwningDomain("triage.p0p1_issue", body)).toBe("engineering");
    });

    it("p0p1_issue with malformed body → engineering (fail-closed)", () => {
      expect(resolveOwningDomain("triage.p0p1_issue", null)).toBe("engineering");
      expect(resolveOwningDomain("triage.p0p1_issue", { issue: null })).toBe("engineering");
      expect(resolveOwningDomain("triage.p0p1_issue", { issue: { labels: "not-an-array" } })).toBe(
        "engineering",
      );
    });
  });

  describe("redactSource correctness", () => {
    it("pr_review_pending uses pr_title", () => {
      expect(GITHUB_EVENT_STRATEGIES["engineering.pr_review_pending"].redactSource).toBe(
        "pr_title",
      );
    });

    it("p0p1_issue uses issue_body", () => {
      expect(GITHUB_EVENT_STRATEGIES["triage.p0p1_issue"].redactSource).toBe("issue_body");
    });
  });

  describe("isKnownGitHubActionClass type-guard", () => {
    it("returns true for each registered active class", () => {
      expect(isKnownGitHubActionClass("engineering.pr_review_pending")).toBe(true);
      expect(isKnownGitHubActionClass("engineering.ci_failed")).toBe(true);
      expect(isKnownGitHubActionClass("triage.p0p1_issue")).toBe(true);
    });

    it("returns false for retired security.cve_alert, unknown strings, and Object.prototype keys", () => {
      expect(isKnownGitHubActionClass("security.cve_alert")).toBe(false);
      expect(isKnownGitHubActionClass("finance.payment_failed")).toBe(false);
      expect(isKnownGitHubActionClass("knowledge.kb_drift")).toBe(false);
      expect(isKnownGitHubActionClass("")).toBe(false);
      expect(isKnownGitHubActionClass("toString")).toBe(false);
      expect(isKnownGitHubActionClass("constructor")).toBe(false);
    });
  });
});
