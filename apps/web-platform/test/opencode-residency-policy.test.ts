import { describe, expect, it, vi } from "vitest";
import {
  UNKNOWN_RESIDENCY_POLICY,
  createOpencodeResidencyPolicyService,
  type OpencodeResidencyPolicyDb,
  type OpencodeResidencyPolicyRow,
} from "../server/opencode-residency-policy";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_A = "22222222-2222-4222-8222-222222222222";
const WS_B = "33333333-3333-4333-8333-333333333333";
const ADMIN_ID = "44444444-4444-4444-8444-444444444444";

// window-assembly: allowedRegion — domain property on OpencodeResidencyPolicy (not a regex/slice window helper); asserted against UNKNOWN_RESIDENCY_POLICY
describe("opencode-residency-policy (W11 / N03)", () => {
  it("resolves missing or malformed rows to UNKNOWN with euEligible=false (never synthetic or EU-eligible)", async () => {
    const db: OpencodeResidencyPolicyDb = {
      readActivePolicy: vi.fn(async () => ({ data: null, error: null })),
      upsertPolicy: vi.fn(async () => ({ data: null, error: null })),
    };
    const svc = createOpencodeResidencyPolicyService({ db });

    const missing = await svc.loadEffectiveResidencyPolicy(WS_A);
    expect(missing).toEqual(UNKNOWN_RESIDENCY_POLICY);
    expect(missing.dataClass).toBe("UNKNOWN");
    expect(missing.allowedRegion).toBe("UNKNOWN");
    expect(missing.euEligible).toBe(false);

    // Malformed row (invalid data_class) must also collapse to UNKNOWN / euEligible=false
    (db.readActivePolicy as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      data: {
        id: "p1",
        organization_id: ORG_ID,
        workspace_id: WS_A,
        policy_type: "opencode_execution",
        policy_version: 1,
        is_active: true,
        data_class: "BOGUS_VALUE" as unknown as "UNKNOWN",
        allowed_region: "EU_ONLY",
        eu_eligible: true,
        payload_sha256: "a".repeat(64),
        updated_by: ADMIN_ID,
        created_at: new Date().toISOString(),
      },
      error: null,
    });
    const malformed = await svc.loadEffectiveResidencyPolicy(WS_A);
    expect(malformed.dataClass).toBe("UNKNOWN");
    expect(malformed.euEligible).toBe(false);
  });

  it("enforces expected-version locking and rejects stale concurrent writes", async () => {
    const row: OpencodeResidencyPolicyRow = {
      id: "pol-1",
      organization_id: ORG_ID,
      workspace_id: WS_A,
      policy_type: "opencode_execution",
      policy_version: 2,
      is_active: true,
      data_class: "customer_non_eu",
      allowed_region: "NON_EU",
      eu_eligible: false,
      payload_sha256: "b".repeat(64),
      updated_by: ADMIN_ID,
      created_at: new Date().toISOString(),
    };
    const db: OpencodeResidencyPolicyDb = {
      readActivePolicy: vi.fn(async () => ({ data: row, error: null })),
      upsertPolicy: vi
        .fn()
        .mockResolvedValueOnce({ data: row, error: null })
        .mockResolvedValueOnce({
          data: null,
          error: { code: "40001", message: "stale expected_version" },
        }),
    };
    const svc = createOpencodeResidencyPolicyService({ db });

    const ok = await svc.writeResidencyPolicy({
      organizationId: ORG_ID,
      workspaceId: WS_A,
      expectedVersion: 1,
      dataClass: "customer_non_eu",
      allowedRegion: "NON_EU",
      euEligible: false,
      actorUserId: ADMIN_ID,
    });
    expect(ok.ok).toBe(true);
    if (!ok.ok) throw new Error("expected ok");
    expect(ok.policy.policyVersion).toBe(2);

    const stale = await svc.writeResidencyPolicy({
      organizationId: ORG_ID,
      workspaceId: WS_A,
      expectedVersion: 1,
      dataClass: "customer_non_eu",
      allowedRegion: "NON_EU",
      euEligible: false,
      actorUserId: ADMIN_ID,
    });
    expect(stale.ok).toBe(false);
    if (stale.ok) throw new Error("expected stale conflict");
    expect(stale.code).toBe("stale_version");
  });

  it("isolates two tenants independently and refuses euEligible=true when dataClass or allowedRegion is UNKNOWN", async () => {
    const db: OpencodeResidencyPolicyDb = {
      readActivePolicy: vi.fn(async (wsId: string) => {
        if (wsId === WS_A) {
          return {
            data: {
              id: "pol-a",
              organization_id: ORG_ID,
              workspace_id: WS_A,
              policy_type: "opencode_execution" as const,
              policy_version: 1,
              is_active: true,
              data_class: "customer_non_eu" as const,
              allowed_region: "NON_EU" as const,
              eu_eligible: false,
              payload_sha256: "c".repeat(64),
              updated_by: ADMIN_ID,
              created_at: new Date().toISOString(),
            },
            error: null,
          };
        }
        return { data: null, error: null };
      }),
      upsertPolicy: vi.fn(async () => ({ data: null, error: null })),
    };

    const svc = createOpencodeResidencyPolicyService({ db });
    const [a, b] = await Promise.all([
      svc.loadEffectiveResidencyPolicy(WS_A),
      svc.loadEffectiveResidencyPolicy(WS_B),
    ]);
    expect(a.dataClass).toBe("customer_non_eu");
    expect(b.dataClass).toBe("UNKNOWN");
    expect(b.euEligible).toBe(false);

    const illegal = await svc.writeResidencyPolicy({
      organizationId: ORG_ID,
      workspaceId: WS_B,
      expectedVersion: 0,
      dataClass: "UNKNOWN",
      allowedRegion: "UNKNOWN",
      euEligible: true,
      actorUserId: ADMIN_ID,
    });
    expect(illegal.ok).toBe(false);
    if (illegal.ok) throw new Error("expected refusal");
    expect(illegal.code).toBe("invalid_policy");
  });
});
