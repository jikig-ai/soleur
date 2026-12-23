import { describe, expect, it, vi } from "vitest";
import {
  OPENCODE_CONTENT_BOUNDARIES,
  deriveOpencodeContentScope,
  createCustomerAuthorizationService,
  type CustomerAuthorizationDb,
  type CustomerAuthorizationGrantRow,
  type FreshMembershipReader,
} from "../server/customer-authorization";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "33333333-3333-4333-8333-333333333333";
const CRED_ID = "44444444-4444-4444-8444-444444444444";
const VER_ID = "55555555-5555-4555-8555-555555555555";
const GRANT_ID = "66666666-6666-4666-8666-666666666666";

function makeGrant(
  overrides: Partial<CustomerAuthorizationGrantRow> = {},
): CustomerAuthorizationGrantRow {
  return {
    id: GRANT_ID,
    organization_id: ORG_ID,
    workspace_id: WS_ID,
    actor_user_id: USER_ID,
    actor_pseudonym_hmac: "a".repeat(64),
    api_key_version_id: VER_ID,
    residency_policy_id: null,
    credential_id: CRED_ID,
    credential_version: 1,
    encryption_envelope_version: 1,
    key_purpose: "byok_inference",
    grant_scope: "inference",
    grant_version: 1,
    content_scope_id: "scope:repo:acme/web-app",
    allowed_boundaries: [...OPENCODE_CONTENT_BOUNDARIES],
    terms_version: "byok-openrouter-v1",
    terms_digest_sha256: "b".repeat(64),
    idempotency_key: "idem-1",
    payload_sha256: "c".repeat(64),
    status: "ACTIVE",
    expires_at: new Date(Date.now() + 3600_000).toISOString(),
    withdrawn_at: null,
    created_at: new Date().toISOString(),
    ...overrides,
  };
}

describe("customer-authorization (W42 / F18 / ARCH-03 / ARCH-04)", () => {
  it("derives fail-closed server-owned contentScopeId and refuses empty or ambiguous scopes", () => {
    const repo = deriveOpencodeContentScope({
      kind: "repository",
      repositoryFullName: "Acme/Web-App",
    });
    expect(repo.ok).toBe(true);
    if (!repo.ok) throw new Error("expected ok");
    expect(repo.contentScopeId).toBe("scope:repo:acme/web-app");

    const conv = deriveOpencodeContentScope({
      kind: "conversation",
      conversationId: "77777777-7777-4777-8777-777777777777",
    });
    expect(conv.ok).toBe(true);
    if (!conv.ok) throw new Error("expected ok");
    expect(conv.contentScopeId).toBe(
      "scope:conversation:77777777-7777-4777-8777-777777777777",
    );

    expect(
      deriveOpencodeContentScope({
        kind: "repository",
        repositoryFullName: "../escape",
      }).ok,
    ).toBe(false);
    expect(
      deriveOpencodeContentScope({
        kind: "repository",
        repositoryFullName: "",
      }).ok,
    ).toBe(false);

    // Non-string runtime fields must fail closed instead of throwing TypeError.
    expect(
      deriveOpencodeContentScope({
        kind: "repository",
        repositoryFullName: 123 as unknown as string,
      }),
    ).toEqual({ ok: false, code: "invalid_content_scope" });
    expect(
      deriveOpencodeContentScope({
        kind: "conversation",
        conversationId: null as unknown as string,
      }),
    ).toEqual({ ok: false, code: "invalid_content_scope" });
    expect(
      deriveOpencodeContentScope({
        kind: "routine",
        routineId: {} as unknown as string,
      }),
    ).toEqual({ ok: false, code: "invalid_content_scope" });
    expect(
      deriveOpencodeContentScope({
        kind: "attachment",
        attachmentDigestSha256: [] as unknown as string,
      }),
    ).toEqual({ ok: false, code: "invalid_content_scope" });
  });

  it("enforces all 7 executable content boundaries and rejects MEMBERSHIP_UNKNOWN on fresh membership lookup failure", async () => {
    expect(OPENCODE_CONTENT_BOUNDARIES).toEqual([
      "content_read",
      "content_dispatch",
      "prompt_construction",
      "tool_execution",
      "persistence",
      "telemetry",
      "content_transmission",
    ]);

    const grant = makeGrant();
    const db: CustomerAuthorizationDb = {
      issueGrant: vi.fn(async () => ({ data: grant, error: null })),
      recordInferenceInstruction: vi.fn(async () => ({ data: { id: "r1" }, error: null })),
      withdrawGrant: vi.fn(async () => ({
        data: {
          ...grant,
          status: "WITHDRAWN" as const,
          withdrawn_at: new Date().toISOString(),
        },
        error: null,
      })),
      readGrant: vi.fn(async () => ({ data: grant, error: null })),
    };

    const staleReader: FreshMembershipReader = vi.fn(async () => ({
      ok: false as const,
      code: "MEMBERSHIP_UNKNOWN" as const,
    }));

    const svc = createCustomerAuthorizationService({
      db,
      readFreshWorkspaceMembershipRole: staleReader,
      currentTerms: { version: "byok-openrouter-v1", digestSha256: "b".repeat(64) },
    });

    const denied = await svc.assertCustomerAuthorization({
      grantId: GRANT_ID,
      actorUserId: USER_ID,
      workspaceId: WS_ID,
      organizationId: ORG_ID,
      requiredScope: "inference",
      boundary: "tool_execution",
      credentialId: CRED_ID,
      credentialVersion: 1,
      encryptionEnvelopeVersion: 1,
      contentScopeId: "scope:repo:acme/web-app",
    });
    expect(denied.ok).toBe(false);
    if (denied.ok) throw new Error("expected MEMBERSHIP_UNKNOWN refusal");
    expect(denied.code).toBe("MEMBERSHIP_UNKNOWN");
    expect(staleReader).toHaveBeenCalledWith(USER_ID, WS_ID);
  });

  it("rejects withdrawn, expired, wrong-scope, wrong-version, or stale-terms grants before effect", async () => {
    const activeMembership: FreshMembershipReader = vi.fn(async () => ({
      ok: true as const,
      role: "owner" as const,
    }));

    const cases: Array<[string, Partial<CustomerAuthorizationGrantRow>, string]> = [
      ["withdrawn", { status: "WITHDRAWN", withdrawn_at: new Date().toISOString() }, "grant_withdrawn"],
      ["expired", { expires_at: new Date(Date.now() - 1000).toISOString() }, "grant_expired"],
      ["wrong_scope", { grant_scope: "credential_validation" }, "grant_scope_mismatch"],
      ["wrong_version", { credential_version: 2 }, "grant_tuple_mismatch"],
      ["wrong_actor", { actor_user_id: "99999999-9999-4999-8999-999999999999" }, "grant_tuple_mismatch"],
      ["stale_terms", { terms_digest_sha256: "f".repeat(64) }, "terms_changed"],
      ["missing_boundary", { allowed_boundaries: ["content_read"] }, "boundary_not_authorized"],
    ];

    for (const [_label, patch, expectedCode] of cases) {
      const db: CustomerAuthorizationDb = {
        issueGrant: vi.fn(async () => ({ data: null, error: null })),
        recordInferenceInstruction: vi.fn(async () => ({ data: null, error: null })),
        withdrawGrant: vi.fn(async () => ({ data: null, error: null })),
        readGrant: vi.fn(async () => ({ data: makeGrant(patch), error: null })),
      };
      const svc = createCustomerAuthorizationService({
        db,
        readFreshWorkspaceMembershipRole: activeMembership,
        currentTerms: { version: "byok-openrouter-v1", digestSha256: "b".repeat(64) },
      });

      const res = await svc.assertCustomerAuthorization({
        grantId: GRANT_ID,
        actorUserId: USER_ID,
        workspaceId: WS_ID,
        organizationId: ORG_ID,
        requiredScope: "inference",
        boundary: "content_transmission",
        credentialId: CRED_ID,
        credentialVersion: 1,
        encryptionEnvelopeVersion: 1,
        contentScopeId: "scope:repo:acme/web-app",
      });
      expect(res.ok).toBe(false);
      if (res.ok) throw new Error(`expected refusal ${_label}`);
      expect(res.code).toBe(expectedCode);
    }
  });

  it("permits effect only when fresh membership, active grant, exact tuple, boundary, and terms all match", async () => {
    const grant = makeGrant();
    const db: CustomerAuthorizationDb = {
      issueGrant: vi.fn(async () => ({ data: grant, error: null })),
      recordInferenceInstruction: vi.fn(async () => ({ data: { id: "rcpt-1" }, error: null })),
      withdrawGrant: vi.fn(async () => ({ data: grant, error: null })),
      readGrant: vi.fn(async () => ({ data: grant, error: null })),
    };
    const svc = createCustomerAuthorizationService({
      db,
      readFreshWorkspaceMembershipRole: vi.fn(async () => ({
        ok: true as const,
        role: "owner" as const,
      })),
      currentTerms: { version: "byok-openrouter-v1", digestSha256: "b".repeat(64) },
    });

    const ok = await svc.assertCustomerAuthorization({
      grantId: GRANT_ID,
      actorUserId: USER_ID,
      workspaceId: WS_ID,
      organizationId: ORG_ID,
      requiredScope: "inference",
      boundary: "tool_execution",
      credentialId: CRED_ID,
      credentialVersion: 1,
      encryptionEnvelopeVersion: 1,
      contentScopeId: "scope:repo:acme/web-app",
    });
    expect(ok.ok).toBe(true);
  });
});
