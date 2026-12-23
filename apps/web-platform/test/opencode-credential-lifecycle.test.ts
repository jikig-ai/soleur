import { describe, expect, it, vi } from "vitest";
import {
  API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS,
  CANDIDATE_UNVALIDATED_TTL_MS,
  STORED_INACTIVE_TTL_MS,
  createOpencodeCredentialLifecycleService,
  type OpencodeCredentialLifecycleDb,
  type ApiKeyVersionRow,
} from "../server/opencode-credential-lifecycle";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const OWNER_ID = "33333333-3333-4333-8333-333333333333";
const OTHER_USER_ID = "44444444-4444-4444-8444-444444444444";
const CRED_ID = "55555555-5555-4555-8555-555555555555";
const VER_ROW_ID = "66666666-6666-4666-8666-666666666666";

function makeVersionRow(
  overrides: Partial<ApiKeyVersionRow> = {},
): ApiKeyVersionRow {
  return {
    id: VER_ROW_ID,
    credential_id: CRED_ID,
    credential_version: 1,
    organization_id: ORG_ID,
    workspace_id: WS_ID,
    credential_owner_user_id: OWNER_ID,
    provider: "openrouter",
    key_purpose: "byok_inference",
    content_scope_id: "scope:repo:org/repo",
    encryption_envelope_version: 1,
    status: "CANDIDATE_UNVALIDATED",
    local_state: "pending",
    provider_state: "unknown",
    key_fingerprint_sha256: null,
    candidate_expires_at: new Date(Date.now() + 10 * 60_000).toISOString(),
    validated_at: null,
    promoted_at: null,
    ciphertext_nulled_at: null,
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    ...overrides,
  };
}

describe("opencode-credential-lifecycle (W43 / T44 / T45)", () => {
  it("exports exact T45 candidate TTL constants (15 min unvalidated / 24 h stored_inactive)", () => {
    expect(CANDIDATE_UNVALIDATED_TTL_MS).toBe(15 * 60 * 1000);
    expect(STORED_INACTIVE_TTL_MS).toBe(24 * 60 * 60 * 1000);
  });

  it("mints a CANDIDATE_UNVALIDATED row with monotonic version, contentScopeId, and envelope version", async () => {
    const minted = makeVersionRow({ status: "CANDIDATE_UNVALIDATED", credential_version: 1 });
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: minted, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({ data: null, error: null })),
      revokeVersion: vi.fn(async () => ({ data: null, error: null })),
      readAuthoritativeVersion: vi.fn(async () => ({ data: minted, error: null })),
      expireStaleCandidates: vi.fn(async () => ({ data: 0, error: null })),
    };

    const svc = createOpencodeCredentialLifecycleService({ db });
    const res = await svc.mintCandidate({
      organizationId: ORG_ID,
      workspaceId: WS_ID,
      actorUserId: OWNER_ID,
      keyPurpose: "byok_inference",
      contentScopeId: "scope:repo:org/repo",
    });

    expect(res.ok).toBe(true);
    if (!res.ok) throw new Error("expected ok");
    expect(res.version.status).toBe("CANDIDATE_UNVALIDATED");
    expect(res.version.credentialVersion).toBe(1);
    expect(res.version.encryptionEnvelopeVersion).toBe(1);
    expect(res.version.providerState).toBe("unknown");
  });

  it("refuses promotion on expired STORED_INACTIVE candidate or competing-rotation version mismatch", async () => {
    const expired = makeVersionRow({
      status: "STORED_INACTIVE",
      candidate_expires_at: new Date(Date.now() - 1000).toISOString(),
    });
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: null, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({
        data: null,
        error: { code: "40001", message: "competing rotation version mismatch" },
      })),
      revokeVersion: vi.fn(async () => ({ data: null, error: null })),
      readAuthoritativeVersion: vi.fn(async () => ({ data: expired, error: null })),
      expireStaleCandidates: vi.fn(async () => ({ data: 1, error: null })),
    };

    const svc = createOpencodeCredentialLifecycleService({ db });
    const expiredRes = await svc.promoteVersion({
      apiKeyVersionId: VER_ROW_ID,
      expectedCredentialVersion: 1,
      actorUserId: OWNER_ID,
    });
    expect(expiredRes.ok).toBe(false);
    if (expiredRes.ok) throw new Error("expected refusal");
    expect(expiredRes.code).toBe("candidate_expired");

    // Non-expired row but DB returns competing rotation 40001
    const activeCandidate = makeVersionRow({ status: "STORED_INACTIVE" });
    (db.readAuthoritativeVersion as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      data: activeCandidate,
      error: null,
    });
    const raceRes = await svc.promoteVersion({
      apiKeyVersionId: VER_ROW_ID,
      expectedCredentialVersion: 1,
      actorUserId: OWNER_ID,
    });
    expect(raceRes.ok).toBe(false);
    if (raceRes.ok) throw new Error("expected refusal");
    expect(raceRes.code).toBe("competing_rotation");
  });

  it("forbids non-owner promotion while allowing workspace-owner local disable containment only (T44)", async () => {
    const active = makeVersionRow({ status: "ACTIVE" });
    const revoked = makeVersionRow({
      status: "REVOKED_LOCAL",
      local_state: "revoked",
      ciphertext_nulled_at: new Date().toISOString(),
    });
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: null, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({ data: null, error: null })),
      revokeVersion: vi.fn(async () => ({ data: revoked, error: null })),
      readAuthoritativeVersion: vi.fn(async () => ({ data: active, error: null })),
      expireStaleCandidates: vi.fn(async () => ({ data: 0, error: null })),
    };

    const svc = createOpencodeCredentialLifecycleService({ db });
    const promoteAttempt = await svc.promoteVersion({
      apiKeyVersionId: VER_ROW_ID,
      expectedCredentialVersion: 1,
      actorUserId: OTHER_USER_ID,
    });
    expect(promoteAttempt.ok).toBe(false);
    if (promoteAttempt.ok) throw new Error("expected refusal");
    expect(promoteAttempt.code).toBe("credential_owner_required");

    // Workspace owner who is not credential_owner_user_id may execute local disable containment
    const disableRes = await svc.revokeOrDeleteLocal({
      apiKeyVersionId: VER_ROW_ID,
      actorUserId: OTHER_USER_ID,
      actorWorkspaceRole: "owner",
      mode: "revoke_local",
    });
    expect(disableRes.ok).toBe(true);
    if (!disableRes.ok) throw new Error("expected ok");
    expect(disableRes.readBack.localState).toBe("revoked");
    expect(disableRes.readBack.providerState).toBe("unknown");
  });

  it("refuses automated server-side rollback with credential_lifecycle_required (CTO T45/ARCH-04)", async () => {
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: null, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({ data: null, error: null })),
      revokeVersion: vi.fn(async () => ({ data: null, error: null })),
      readAuthoritativeVersion: vi.fn(async () => ({ data: null, error: null })),
      expireStaleCandidates: vi.fn(async () => ({ data: 0, error: null })),
    };
    const svc = createOpencodeCredentialLifecycleService({ db });
    const rollbackRes = svc.requestAutomatedRollback();
    expect(rollbackRes.ok).toBe(false);
    expect(rollbackRes.code).toBe("credential_lifecycle_required");
  });

  it("returns honest unknown state on read-back DB error without claiming success", async () => {
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: null, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({ data: null, error: null })),
      revokeVersion: vi.fn(async () => ({ data: null, error: { code: "08006", message: "connection lost" } })),
      readAuthoritativeVersion: vi.fn(async () => ({ data: makeVersionRow({ status: "ACTIVE" }), error: null })),
      expireStaleCandidates: vi.fn(async () => ({ data: 0, error: null })),
    };
    const svc = createOpencodeCredentialLifecycleService({ db });
    const res = await svc.revokeOrDeleteLocal({
      apiKeyVersionId: VER_ROW_ID,
      actorUserId: OWNER_ID,
      actorWorkspaceRole: "owner",
      mode: "delete_local",
    });
    expect(res.ok).toBe(false);
    if (res.ok) throw new Error("expected failure");
    expect(res.code).toBe("read_back_unknown");
  });

  it("exports non-ciphertext column projection and returns read_back_unknown on readAuthoritative DB error", async () => {
    expect(API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS).not.toMatch(
      /\b(encrypted_key|iv|auth_tag)\b/,
    );
    const db: OpencodeCredentialLifecycleDb = {
      mintCandidate: vi.fn(async () => ({ data: null, error: null })),
      storeCandidate: vi.fn(async () => ({ data: null, error: null })),
      promoteVersion: vi.fn(async () => ({ data: null, error: null })),
      revokeVersion: vi.fn(async () => ({ data: null, error: null })),
      readAuthoritativeVersion: vi.fn(async () => ({
        data: null,
        error: { code: "08006", message: "db error" },
      })),
      expireStaleCandidates: vi.fn(async () => ({
        data: null,
        error: { code: "57014", message: "timeout" },
      })),
    };
    const svc = createOpencodeCredentialLifecycleService({ db });
    expect(await svc.readAuthoritative(VER_ROW_ID)).toEqual({
      ok: false,
      code: "read_back_unknown",
    });
  });
});
