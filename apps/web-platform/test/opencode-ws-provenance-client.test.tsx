// @vitest-environment jsdom
import React from "react";
import { render, screen, cleanup } from "@testing-library/react";
import fc from "fast-check";
import { afterEach, describe, expect, it } from "vitest";
import {
  OPENCODE_REFUSAL_ERROR_CODES,
  isOpencodeRefusalErrorCode,
  type OpencodeRefusalErrorCode,
} from "../lib/types";
import { parseWSMessage } from "../lib/ws-zod-schemas";
import {
  reduceUsageUpdate,
  reconcileUsageWithHistory,
  type UsageData,
} from "../lib/ws-client";
import { OpencodeRefusalBanner } from "../components/chat/opencode-refusal-banner";
import { WorkflowLifecycleBar } from "../components/chat/workflow-lifecycle-bar";

afterEach(() => {
  cleanup();
});

describe("W31 WebSocket provenance lattice, StrictMode dedup, and 7-code OpenCode refusals", () => {
  it("exports all 7 OpenCode refusal codes and parses every one via parseWSMessage", () => {
    expect(OPENCODE_REFUSAL_ERROR_CODES).toEqual([
      "opencode_unavailable",
      "opencode_credential_rejected",
      "opencode_route_mismatch",
      "opencode_lifecycle_incomplete",
      "opencode_safety_check_unavailable",
      "opencode_byok_cap_exceeded",
      "opencode_unknown_exposure",
    ]);

    for (const code of OPENCODE_REFUSAL_ERROR_CODES) {
      expect(isOpencodeRefusalErrorCode(code)).toBe(true);
      const parsed = parseWSMessage({
        type: "error",
        message: "Blocked before dispatch",
        errorCode: code,
      });
      expect(parsed.ok).toBe(true);
      if (parsed.ok && parsed.msg.type === "error") {
        expect(parsed.msg.errorCode).toBe(code);
      }
    }
    expect(isOpencodeRefusalErrorCode("rate_limited")).toBe(false);
    expect(isOpencodeRefusalErrorCode(undefined)).toBe(false);
  });

  it("reduceUsageUpdate enforces sticky provenance lattice (unavailable > estimated > reported), StrictMode double-invoke dedup, and reconcileCost preservation", () => {
    const event1 = {
      totalCostUsd: 0.12,
      inputTokens: 100,
      outputTokens: 50,
      costProvenance: "reported" as const,
      tokensProvenance: "reported" as const,
      usageEventId: "11111111-1111-4111-8111-111111111111",
    };

    const s1 = reduceUsageUpdate(null, event1);
    expect(s1.totalCostUsd).toBeCloseTo(0.12);
    expect(s1.costProvenance).toBe("reported");

    // StrictMode / replay duplicate of same usageEventId is a pure no-op
    const s1Dup = reduceUsageUpdate(s1, event1);
    expect(s1Dup).toBe(s1);
    expect(s1Dup.totalCostUsd).toBeCloseTo(0.12);

    // Sticky lattice: reported -> estimated -> unavailable never downgrades
    const s2 = reduceUsageUpdate(s1, {
      totalCostUsd: 0.05,
      inputTokens: 20,
      outputTokens: 10,
      costProvenance: "estimated",
      usageEventId: "22222222-2222-4222-8222-222222222222",
    });
    expect(s2.costProvenance).toBe("estimated");

    const s3 = reduceUsageUpdate(s2, {
      totalCostUsd: 0,
      inputTokens: 0,
      outputTokens: 0,
      costProvenance: "unavailable",
      usageEventId: "33333333-3333-4333-8333-333333333333",
    });
    expect(s3.costProvenance).toBe("unavailable");

    const s4 = reduceUsageUpdate(s3, {
      totalCostUsd: 0.03,
      inputTokens: 10,
      outputTokens: 5,
      costProvenance: "reported",
      usageEventId: "44444444-4444-4444-8444-444444444444",
    });
    expect(s4.costProvenance).toBe("unavailable");

    // reconcileCost preserves sticky unavailable provenance from live state
    const reconciled = reconcileUsageWithHistory(s4, {
      totalCostUsd: 0.25,
      inputTokens: 130,
      outputTokens: 65,
      cacheReadInputTokens: 0,
      cacheCreationInputTokens: 0,
    });
    expect(reconciled.totalCostUsd).toBeCloseTo(0.25);
    expect(reconciled.costProvenance).toBe("unavailable");
  });

  it("property test: sticky provenance lattice is monotonic and usageEventId dedup never double-counts", () => {
    const rank = (p?: "reported" | "estimated" | "unavailable") =>
      p === "unavailable" ? 2 : p === "estimated" ? 1 : 0;

    fc.assert(
      fc.property(
        fc.array(
          fc.record({
            totalCostUsd: fc.double({ min: 0, max: 10, noNaN: true }),
            inputTokens: fc.integer({ min: 0, max: 1000 }),
            outputTokens: fc.integer({ min: 0, max: 1000 }),
            costProvenance: fc.constantFrom<"reported" | "estimated" | "unavailable">(
              "reported",
              "estimated",
              "unavailable",
            ),
            usageEventId: fc.constantFrom(
              "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
              "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
              "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
            ),
          }),
          { minLength: 1, maxLength: 15 },
        ),
        (events) => {
          let state: UsageData | null = null;
          let maxRank = 0;
          const seen = new Set<string>();
          let expectedCost = 0;
          for (const ev of events) {
            state = reduceUsageUpdate(state, ev);
            if (!seen.has(ev.usageEventId)) {
              seen.add(ev.usageEventId);
              expectedCost += ev.totalCostUsd;
              maxRank = Math.max(maxRank, rank(ev.costProvenance));
            }
            expect(rank(state.costProvenance)).toBe(maxRank);
          }
          expect(state?.totalCostUsd).toBeCloseTo(expectedCost, 6);
        },
      ),
      { numRuns: 100 },
    );
  });

  it("OpencodeRefusalBanner renders all 7 codes cleanly via ErrorCard with View status action and zero Reconnect retry button", () => {
    for (const code of OPENCODE_REFUSAL_ERROR_CODES as readonly OpencodeRefusalErrorCode[]) {
      cleanup();
      render(
        <OpencodeRefusalBanner
          errorCode={code}
          message="Blocked cleanly"
          onDismiss={() => {}}
        />,
      );
      expect(screen.getByRole("alert")).toBeTruthy();
      expect(screen.getByRole("link", { name: /view status/i })).toBeTruthy();
      expect(screen.queryByRole("button", { name: /reconnect|try again|retry/i })).toBeNull();
    }
  });

  it("WorkflowLifecycleBar renders 'Spend unavailable (not $0)' when costProvenance is unavailable even with $0.00 cost", () => {
    render(
      <WorkflowLifecycleBar
        lifecycle={{
          state: "active",
          workflow: "plan",
          phase: "Drafting",
          cumulativeCostUsd: 0,
          costProvenance: "unavailable",
        }}
      />,
    );
    expect(screen.getByText("Spend unavailable (not $0)")).toBeTruthy();
    expect(screen.queryByText(/\$0\.0000/)).toBeNull();
  });
});
