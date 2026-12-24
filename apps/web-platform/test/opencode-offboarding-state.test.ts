import { describe, it, expect, vi } from "vitest";
import * as fc from "fast-check";
import {
  assertSafeLifecycleAllowed,
  computeOffboardingOverallStatus,
  createOpencodeOffboardingService,
  EMPTY_OPENCODE_WORKSPACE_PRESENCE,
  type OpencodeLayerState,
  type OpencodeOffboardingDb,
  type OpencodeOffboardingStateRow,
  type OpencodeWorkspacePresence,
} from "../server/opencode-offboarding";

const LAYER_STATES: readonly OpencodeLayerState[] = [
  "pending",
  "confirmed",
  "partial",
  "unknown",
  "failed",
];

const WS_ID = "11111111-1111-4111-8111-111111111111";
const ORG_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "33333333-3333-4333-8333-333333333333";

function makeStateRow(
  overrides: Partial<OpencodeOffboardingStateRow> = {},
): OpencodeOffboardingStateRow {
  return {
    id: "44444444-4444-4444-8444-444444444444",
    organization_id: ORG_ID,
    workspace_id: WS_ID,
    requested_by_user_id: USER_ID,
    requested_by_pseudonym_hmac: "a".repeat(64),
    overall_status: "pending",
    layer1_local_state: "confirmed",
    layer2_provider_state: "unknown",
    layer3_settlement_state: "confirmed",
    layer4_retention_state: "confirmed",
    provider_revocation_target_at: "2026-12-24T12:05:00.000Z",
    provider_revocation_confirmed_at: null,
    legal_hold_active: false,
    legal_hold_reason_code: null,
    legal_hold_reference_id: null,
    legal_hold_set_at: null,
    legal_hold_released_at: null,
    payload_sha256: "b".repeat(64),
    requested_at: "2026-12-24T12:00:00.000Z",
    updated_at: "2026-12-24T12:00:00.000Z",
    completed_at: null,
    ...overrides,
  };
}

describe("opencode-offboarding-state (W38)", () => {
  it("property: overallStatus NEVER equals 'confirmed' unless all 4 layers are confirmed and legalHoldActive is false", () => {
    const layerArb = fc.constantFrom(...LAYER_STATES);
    fc.assert(
      fc.property(
        layerArb,
        layerArb,
        layerArb,
        layerArb,
        fc.boolean(),
        (l1, l2, l3, l4, legalHoldActive) => {
          const overall = computeOffboardingOverallStatus({
            layer1LocalState: l1,
            layer2ProviderState: l2,
            layer3SettlementState: l3,
            layer4RetentionState: l4,
            legalHoldActive,
          });
          const allConfirmed =
            l1 === "confirmed" &&
            l2 === "confirmed" &&
            l3 === "confirmed" &&
            l4 === "confirmed" &&
            !legalHoldActive;
          if (allConfirmed) {
            expect(overall).toBe("confirmed");
          } else {
            expect(overall).not.toBe("confirmed");
          }
        },
      ),
      { numRuns: 250 },
    );
  });

  it("assertSafeLifecycleAllowed refuses dark zero-row workspaces and permits active partners under kill-switch rollback", () => {
    expect(
      assertSafeLifecycleAllowed({
        rolloutEnabled: false,
        presence: EMPTY_OPENCODE_WORKSPACE_PRESENCE,
      }),
    ).toEqual({ allowed: false, code: "provider_rollout_hidden" });

    const nonEmpty: OpencodeWorkspacePresence = {
      ...EMPTY_OPENCODE_WORKSPACE_PRESENCE,
      hasAnyRows: true,
      hasCredentialVersions: true,
    };
    expect(
      assertSafeLifecycleAllowed({
        rolloutEnabled: false,
        presence: nonEmpty,
      }),
    ).toEqual({ allowed: true, mode: "safe_lifecycle_only" });

    expect(
      assertSafeLifecycleAllowed({
        rolloutEnabled: true,
        presence: EMPTY_OPENCODE_WORKSPACE_PRESENCE,
      }),
    ).toEqual({ allowed: true, mode: "full" });
  });

  it("refuses overall_status='confirmed' when legal_hold_active=true or layer2_provider_state is incomplete", async () => {
    const upsertOffboardingState = vi.fn(async () => ({
      data: makeStateRow({ overall_status: "pending" }),
      error: null,
    }));
    const db: OpencodeOffboardingDb = {
      readWorkspacePresence: vi.fn(async () => ({
        data: EMPTY_OPENCODE_WORKSPACE_PRESENCE,
        error: null,
      })),
      readOffboardingState: vi.fn(async () => ({ data: null, error: null })),
      upsertOffboardingState,
      setLegalHold: vi.fn(async () => ({ data: null, error: null })),
      hasActiveLegalHoldForUser: vi.fn(async () => ({ data: false, error: null })),
    };

    const svc = createOpencodeOffboardingService({ db });

    const resHold = await svc.recordOffboardingTransition({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      eventType: "OFFBOARDING_REQUESTED",
      layer1LocalState: "confirmed",
      layer2ProviderState: "confirmed",
      layer3SettlementState: "confirmed",
      layer4RetentionState: "confirmed",
      legalHoldActive: true,
      providerRevocationConfirmedAt: "2026-12-24T12:03:00.000Z",
    });
    expect(resHold.ok).toBe(true);
    expect(upsertOffboardingState).toHaveBeenCalledWith(
      expect.objectContaining({
        overallStatus: "pending",
      }),
    );

    const resUnconfirmedLayer2 = await svc.recordOffboardingTransition({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      eventType: "LOCAL_TEARDOWN_RECORDED",
      layer1LocalState: "confirmed",
      layer2ProviderState: "unknown",
      layer3SettlementState: "confirmed",
      layer4RetentionState: "confirmed",
      legalHoldActive: false,
      providerRevocationConfirmedAt: null,
    });
    expect(resUnconfirmedLayer2.ok).toBe(true);
    expect(upsertOffboardingState).toHaveBeenLastCalledWith(
      expect.objectContaining({
        overallStatus: "unknown",
      }),
    );
  });

  it("fails closed when readWorkspacePresence or hasActiveLegalHoldForUser errors or returns non-boolean", async () => {
    const db: OpencodeOffboardingDb = {
      readWorkspacePresence: vi.fn(async () => ({
        data: null,
        error: { code: "57014", message: "timeout" },
      })),
      readOffboardingState: vi.fn(async () => ({
        data: null,
        error: { code: "57014", message: "timeout" },
      })),
      upsertOffboardingState: vi.fn(async () => ({ data: null, error: null })),
      setLegalHold: vi.fn(async () => ({ data: null, error: null })),
      hasActiveLegalHoldForUser: vi.fn(async () => ({
        data: null,
        error: { code: "57014", message: "timeout" },
      })),
    };
    const svc = createOpencodeOffboardingService({ db });

    const pres = await svc.readPresence(WS_ID);
    expect(pres.ok).toBe(false);

    const hold = await svc.checkLegalHoldForUser(USER_ID);
    expect(hold.ok).toBe(false);
  });

  it("validates legal_hold_reference_id against opaque regex and rejects narrative/PII strings", async () => {
    const setLegalHold = vi.fn(async () => ({
      data: makeStateRow({
        legal_hold_active: true,
        legal_hold_reason_code: "clo_hold",
        legal_hold_reference_id: "CLO-2026-001",
      }),
      error: null,
    }));
    const db: OpencodeOffboardingDb = {
      readWorkspacePresence: vi.fn(async () => ({
        data: EMPTY_OPENCODE_WORKSPACE_PRESENCE,
        error: null,
      })),
      readOffboardingState: vi.fn(async () => ({ data: null, error: null })),
      upsertOffboardingState: vi.fn(async () => ({ data: null, error: null })),
      setLegalHold,
      hasActiveLegalHoldForUser: vi.fn(async () => ({ data: false, error: null })),
    };
    const svc = createOpencodeOffboardingService({ db });

    const bad = await svc.updateLegalHold({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      holdActive: true,
      reasonCode: "clo_hold",
      referenceId: "alice@example.com dispute note",
    });
    expect(bad).toEqual({ ok: false, code: "invalid_legal_hold" });
    expect(setLegalHold).not.toHaveBeenCalled();

    const good = await svc.updateLegalHold({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: USER_ID,
      holdActive: true,
      reasonCode: "clo_hold",
      referenceId: "CLO-2026-001",
    });
    expect(good.ok).toBe(true);
    expect(setLegalHold).toHaveBeenCalledTimes(1);
  });
});
