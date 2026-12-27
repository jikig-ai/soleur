import { describe, expect, it, vi } from "vitest";
import {
  computeCfoCapAccounting,
  createOpencodeCapLedgerService,
  type OpencodeCapLedgerDb,
  type OpencodeCapReservationRow,
} from "../server/opencode-cap-ledger";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "33333333-3333-4333-8333-333333333333";
const VER_ID = "44444444-4444-4444-8444-444444444444";
const GRANT_ID = "55555555-5555-4555-8555-555555555555";
const RUN_ID = "66666666-6666-4666-8666-666666666666";
const RES_ID = "77777777-7777-4777-8777-777777777777";

function makeReservation(
  overrides: Partial<OpencodeCapReservationRow> = {},
): OpencodeCapReservationRow {
  return {
    id: RES_ID,
    organization_id: ORG_ID,
    workspace_id: WS_ID,
    actor_user_id: USER_ID,
    budget_policy_id: "bp-1",
    api_key_version_id: VER_ID,
    authorization_grant_id: GRANT_ID,
    run_id: RUN_ID,
    attempt_id: "att-1",
    operation_idempotency_key: "op-1",
    billing_period_yyyymm: "2026-12",
    status: "RESERVED",
    reserved_micro_usd: 100_000,
    actual_micro_usd: null,
    above_reservation_micro_usd: null,
    headroom_delta_micro_usd: null,
    effective_exposure_micro_usd: 100_000,
    dispatched_at: null,
    settled_at: null,
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    ...overrides,
  };
}

describe("opencode-cap-ledger (W09 / CFO ARCH-07 / T29)", () => {
  it("computes CFO canonical equation: exposure A, above-reservation A-R within A, headroom R-A = -(A-R), never A+(A-R)", () => {
    // Overage case: R=100_000, A=140_000 -> exposure=140_000 (NOT 180_000), above=40_000, headroomDelta=-40_000
    const over = computeCfoCapAccounting({
      reservedMicroUsd: 100_000,
      actualMicroUsd: 140_000,
    });
    expect(over.effectiveExposureMicroUsd).toBe(140_000);
    expect(over.aboveReservationMicroUsd).toBe(40_000);
    expect(over.headroomDeltaMicroUsd).toBe(-40_000);
    expect(over.headroomDeltaMicroUsd).toBe(-over.aboveReservationMicroUsd);

    // Under-estimate case: R=100_000, A=70_000 -> exposure=70_000, above=-30_000, headroomDelta=+30_000
    const under = computeCfoCapAccounting({
      reservedMicroUsd: 100_000,
      actualMicroUsd: 70_000,
    });
    expect(under.effectiveExposureMicroUsd).toBe(70_000);
    expect(under.aboveReservationMicroUsd).toBe(-30_000);
    expect(under.headroomDeltaMicroUsd).toBe(30_000);
  });

  it("denies pre-dispatch unknown or non-positive estimate without creating a hold", async () => {
    const db: OpencodeCapLedgerDb = {
      upsertBudgetPolicy: vi.fn(async () => ({ data: null, error: null })),
      reserveCap: vi.fn(async () => ({ data: null, error: null })),
      markDispatched: vi.fn(async () => ({ data: null, error: null })),
      settleCap: vi.fn(async () => ({ data: null, error: null })),
      releaseCap: vi.fn(async () => ({ data: null, error: null })),
    };
    const svc = createOpencodeCapLedgerService({ db });
    const res = await svc.reserveRequest({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      apiKeyVersionId: VER_ID,
      authorizationGrantId: GRANT_ID,
      runId: RUN_ID,
      attemptId: "att-1",
      operationIdempotencyKey: "op-1",
      billingPeriodYyyymm: "2026-12",
      estimatedMicroUsd: null,
    });
    expect(res.ok).toBe(false);
    if (res.ok) throw new Error("expected refusal");
    expect(res.code).toBe("estimate_unknown");
    expect(db.reserveCap).not.toHaveBeenCalled();
  });

  it("retains exposure on post-dispatch unknown actual cost (never releases to 0)", async () => {
    const unknownRow = makeReservation({
      status: "UNKNOWN_EXPOSURE",
      effective_exposure_micro_usd: 100_000,
      actual_micro_usd: null,
    });
    const db: OpencodeCapLedgerDb = {
      upsertBudgetPolicy: vi.fn(async () => ({ data: null, error: null })),
      reserveCap: vi.fn(async () => ({ data: makeReservation(), error: null })),
      markDispatched: vi.fn(async () => ({ data: makeReservation({ status: "DISPATCHED" }), error: null })),
      settleCap: vi.fn(async () => ({ data: unknownRow, error: null })),
      releaseCap: vi.fn(async () => ({ data: null, error: null })),
    };
    const svc = createOpencodeCapLedgerService({ db });
    const settled = await svc.settleRequest({
      reservationId: RES_ID,
      costProvenance: "unavailable",
      tokensProvenance: "unavailable",
      actualMicroUsd: null,
      inputTokens: null,
      outputTokens: null,
    });
    expect(settled.ok).toBe(true);
    if (!settled.ok) throw new Error("expected ok");
    expect(settled.reservation.status).toBe("UNKNOWN_EXPOSURE");
    expect(settled.reservation.effective_exposure_micro_usd).toBe(100_000);
  });

  it("maps monthly_cap_reached and unknown_exposure_blocked DB errors to typed closed codes", async () => {
    const db: OpencodeCapLedgerDb = {
      upsertBudgetPolicy: vi.fn(async () => ({ data: null, error: null })),
      reserveCap: vi
        .fn()
        .mockResolvedValueOnce({
          data: null,
          error: { code: "42501", message: "monthly spend cap reached" },
        })
        .mockResolvedValueOnce({
          data: null,
          error: { code: "42501", message: "workspace blocked by unreconciled unknown_exposure" },
        }),
      markDispatched: vi.fn(async () => ({ data: null, error: null })),
      settleCap: vi.fn(async () => ({ data: null, error: null })),
      releaseCap: vi.fn(async () => ({ data: null, error: null })),
    };
    const svc = createOpencodeCapLedgerService({ db });
    const base = {
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      apiKeyVersionId: VER_ID,
      authorizationGrantId: GRANT_ID,
      runId: RUN_ID,
      attemptId: "att-1",
      operationIdempotencyKey: "op-1",
      billingPeriodYyyymm: "2026-12",
      estimatedMicroUsd: 50_000,
    };

    const r1 = await svc.reserveRequest(base);
    expect(r1.ok).toBe(false);
    if (r1.ok) throw new Error("expected cap refusal");
    expect(r1.code).toBe("monthly_cap_reached");

    const r2 = await svc.reserveRequest({ ...base, operationIdempotencyKey: "op-2" });
    expect(r2.ok).toBe(false);
    if (r2.ok) throw new Error("expected unknown exposure refusal");
    expect(r2.code).toBe("unknown_exposure_blocked");
  });
});
