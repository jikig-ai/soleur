/**
 * Regression suite for retired action class fail-closed boundaries (#14420).
 *
 * Keeps `@/server/scope-grants/action-class-map` and `@/server/scope-grants/is-granted`
 * UNMOCKED so the real `RETIRED_ACTION_CLASSES` -> `isRetiredActionClass` -> `isDenied`
 * -> `isGranted` and `POST /api/scope-grants/{grant,revoke}` paths are exercised directly.
 *
 * Synthesized fixtures only (cq-test-fixtures-synthesized-only).
 */

import { beforeEach, describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";

const {
  mockRpc,
  mockCreateClient,
  mockVerifiedUserId,
  mockValidateOrigin,
  mockRejectCsrf,
  mockReportSilentFallback,
  mockEmitWorkspaceActionContext,
  mockAddBreadcrumb,
  mockCaptureException,
  mockLoggerWarn,
} = vi.hoisted(() => ({
  mockRpc: vi.fn(),
  mockCreateClient: vi.fn(),
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockRejectCsrf: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockEmitWorkspaceActionContext: vi.fn(),
  mockAddBreadcrumb: vi.fn(),
  mockCaptureException: vi.fn(),
  mockLoggerWarn: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: mockCreateClient,
}));

vi.mock("@/server/request-auth", () => ({
  verifiedUserId: mockVerifiedUserId,
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: mockValidateOrigin,
  rejectCsrf: mockRejectCsrf,
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

vi.mock("@/server/workspace-action-audit", () => ({
  emitWorkspaceActionContext: mockEmitWorkspaceActionContext,
}));

vi.mock("@sentry/nextjs", () => ({
  addBreadcrumb: mockAddBreadcrumb,
  captureException: mockCaptureException,
}));

vi.mock("@/server/logger", () => ({
  default: {
    info: vi.fn(),
    warn: mockLoggerWarn,
    error: vi.fn(),
  },
}));

import {
  RETIRED_ACTION_CLASSES,
  isRetiredActionClass,
} from "@/server/scope-grants/action-class-map";
import { isDenied, isGranted } from "@/server/scope-grants/is-granted";
import { POST as postGrant } from "@/app/api/scope-grants/grant/route";
import { POST as postRevoke } from "@/app/api/scope-grants/revoke/route";

const SYNTHETIC_FOUNDER_ID = "00000000-0000-4000-8000-000000000001";
const SYNTHETIC_GRANT_ID = "00000000-0000-4000-8000-000000000002";

function makeJsonRequest(url: string, body: Record<string, unknown>): Request {
  return new Request(url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      origin: "https://app.soleur.test",
    },
    body: JSON.stringify(body),
  });
}

beforeEach(() => {
  vi.clearAllMocks();
  mockValidateOrigin.mockReturnValue({
    valid: true,
    origin: "https://app.soleur.test",
  });
  mockVerifiedUserId.mockResolvedValue(SYNTHETIC_FOUNDER_ID);
  mockCreateClient.mockResolvedValue({ rpc: mockRpc });
  mockRpc.mockResolvedValue({ data: SYNTHETIC_GRANT_ID, error: null });
});

describe("retired action class fail-closed boundaries (#14420)", () => {
  describe("RETIRED_ACTION_CLASSES, isRetiredActionClass, and isDenied", () => {
    it("marks security.cve_alert as retired and denied", () => {
      expect(RETIRED_ACTION_CLASSES.has("security.cve_alert")).toBe(true);
      expect(isRetiredActionClass("security.cve_alert")).toBe(true);
      expect(isDenied("security.cve_alert")).toBe(true);
    });

    it("does not mark active class engineering.pr_review_pending as retired or denied (positive control)", () => {
      expect(RETIRED_ACTION_CLASSES.has("engineering.pr_review_pending")).toBe(false);
      expect(isRetiredActionClass("engineering.pr_review_pending")).toBe(false);
      expect(isDenied("engineering.pr_review_pending")).toBe(false);
    });
  });

  describe("isGranted short-circuit", () => {
    it("returns null for security.cve_alert without querying Supabase scope_grants", async () => {
      const fromSpy = vi.fn();
      const mockClient = { from: fromSpy } as unknown as SupabaseClient;

      const grant = await isGranted(mockClient, SYNTHETIC_FOUNDER_ID, "security.cve_alert");

      expect(grant).toBeNull();
      expect(fromSpy).not.toHaveBeenCalled();
      expect(mockCaptureException).not.toHaveBeenCalled();
    });

    it("queries Supabase scope_grants and returns active grant for active class (positive control)", async () => {
      const maybeSingle = vi.fn().mockResolvedValue({
        data: { id: SYNTHETIC_GRANT_ID, tier: "draft_one_click" },
        error: null,
      });
      const chain = {
        select: vi.fn().mockReturnThis(),
        eq: vi.fn().mockReturnThis(),
        is: vi.fn().mockReturnThis(),
        order: vi.fn().mockReturnThis(),
        limit: vi.fn().mockReturnThis(),
        maybeSingle,
      };
      const fromSpy = vi.fn().mockReturnValue(chain);
      const mockClient = { from: fromSpy } as unknown as SupabaseClient;

      const grant = await isGranted(
        mockClient,
        SYNTHETIC_FOUNDER_ID,
        "engineering.pr_review_pending",
      );

      expect(fromSpy).toHaveBeenCalledWith("scope_grants");
      expect(grant).toEqual({ id: SYNTHETIC_GRANT_ID, tier: "draft_one_click" });
    });
  });

  describe("POST /api/scope-grants/grant", () => {
    it("returns 410 action_class_retired, emits logger.warn, and skips RPC/audit/breadcrumbs for security.cve_alert", async () => {
      const req = makeJsonRequest("https://app.soleur.test/api/scope-grants/grant", {
        action_class: "security.cve_alert",
        tier: "approve_every_time",
      });

      const res = await postGrant(req);
      const json = await res.json();

      expect(res.status).toBe(410);
      expect(json).toEqual({ error: "action_class_retired" });
      expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
      expect(mockLoggerWarn).toHaveBeenCalledWith(
        { action_class: "security.cve_alert", userId: SYNTHETIC_FOUNDER_ID },
        "scope.grant.retired_class_rejected",
      );
      expect(mockRpc).not.toHaveBeenCalled();
      expect(mockAddBreadcrumb).not.toHaveBeenCalled();
      expect(mockEmitWorkspaceActionContext).not.toHaveBeenCalled();
      expect(mockReportSilentFallback).not.toHaveBeenCalled();
    });

    it("returns 200 and calls grant_action_class RPC for active class (positive control)", async () => {
      const req = makeJsonRequest("https://app.soleur.test/api/scope-grants/grant", {
        action_class: "engineering.pr_review_pending",
        tier: "draft_one_click",
      });

      const res = await postGrant(req);
      const json = await res.json();

      expect(res.status).toBe(200);
      expect(json).toEqual({
        id: SYNTHETIC_GRANT_ID,
        action_class: "engineering.pr_review_pending",
        tier: "draft_one_click",
      });
      expect(mockRpc).toHaveBeenCalledWith("grant_action_class", {
        p_action_class: "engineering.pr_review_pending",
        p_tier: "draft_one_click",
      });
      expect(mockLoggerWarn).not.toHaveBeenCalled();
    });
  });

  describe("POST /api/scope-grants/revoke", () => {
    it("still admits security.cve_alert so historical grants remain revocable", async () => {
      mockRpc.mockResolvedValueOnce({ data: 1, error: null });
      const req = makeJsonRequest("https://app.soleur.test/api/scope-grants/revoke", {
        action_class: "security.cve_alert",
        reason: "user_revoke",
      });

      const res = await postRevoke(req);
      const json = await res.json();

      expect(res.status).toBe(200);
      expect(json).toEqual({ rows_revoked: 1 });
      expect(mockRpc).toHaveBeenCalledWith("revoke_action_class", {
        p_action_class: "security.cve_alert",
        p_reason: "user_revoke",
      });
    });
  });
});
