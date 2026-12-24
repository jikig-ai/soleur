import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  validateOriginMock,
  verifiedUserIdMock,
  validateTokenMock,
  encryptKeyMock,
  upsertMock,
  deleteEqProviderMock,
  deleteEqUserMock,
  deleteMock,
  selectEqMock,
  fromMock,
} = vi.hoisted(() => {
  type ServiceDbRow = {
    provider: string;
    is_valid: boolean;
    validated_at: string;
    updated_at: string;
  };
  const upsertMock = vi.fn(async (..._args: unknown[]) => ({ error: null }));
  const deleteEqProviderMock = vi.fn(async (..._args: unknown[]) => ({ error: null }));
  const deleteEqUserMock = vi.fn((..._args: unknown[]) => ({ eq: deleteEqProviderMock }));
  const deleteMock = vi.fn((..._args: unknown[]) => ({ eq: deleteEqUserMock }));
  const selectEqMock = vi.fn(async (..._args: unknown[]): Promise<{ data: ServiceDbRow[]; error: null }> => ({
    data: [],
    error: null,
  }));
  const selectMock = vi.fn((..._args: unknown[]) => ({ eq: selectEqMock }));
  const fromMock = vi.fn((..._args: unknown[]) => ({
    upsert: upsertMock,
    delete: deleteMock,
    select: selectMock,
  }));
  return {
    validateOriginMock: vi.fn((..._args: unknown[]) => ({ valid: true, origin: "https://app.soleur.ai" })),
    verifiedUserIdMock: vi.fn(async (..._args: unknown[]): Promise<string | null> => "user-synthetic-openrouter-01"),
    validateTokenMock: vi.fn(async (..._args: unknown[]) => true),
    encryptKeyMock: vi.fn((..._args: unknown[]) => ({
      encrypted: Buffer.from("enc"),
      iv: Buffer.from("iv"),
      tag: Buffer.from("tag"),
    })),
    upsertMock,
    deleteEqProviderMock,
    deleteEqUserMock,
    deleteMock,
    selectEqMock,
    fromMock,
  };
});

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: (...args: unknown[]) => validateOriginMock(...args),
  rejectCsrf: vi.fn(() => Response.json({ error: "Forbidden" }, { status: 403 })),
}));

vi.mock("@/server/request-auth", () => ({
  verifiedUserId: (...args: unknown[]) => verifiedUserIdMock(...args),
}));

vi.mock("@/server/token-validators", () => ({
  validateToken: (...args: unknown[]) => validateTokenMock(...args),
}));

vi.mock("@/server/byok", () => ({
  encryptKey: (...args: unknown[]) => encryptKeyMock(...args),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(async () => ({ from: fromMock })),
  createServiceClient: vi.fn(() => ({ from: fromMock })),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: vi.fn(() => "pseudo-user-01"),
  renameUserIdToHash: vi.fn((obj: Record<string, unknown>) => obj),
}));

import { DELETE, GET, POST } from "@/app/api/services/route";

describe("/api/services — OpenRouter PR B write-gate & safe-lifecycle boundary (Guard 1 / TS1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    validateOriginMock.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    verifiedUserIdMock.mockResolvedValue("user-synthetic-openrouter-01");
    selectEqMock.mockResolvedValue({ data: [], error: null });
    deleteEqProviderMock.mockResolvedValue({ error: null });
    upsertMock.mockResolvedValue({ error: null });
  });

  it("denies forged direct POST for rollout-hidden openrouter BEFORE validateToken, encryptKey, or upsert", async () => {
    const req = new Request("https://app.soleur.ai/api/services", {
      method: "POST",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({
        provider: "openrouter",
        token: "decoy-synthetic-forged-token-001",
      }),
    });

    const res = await POST(req);
    const json = await res.json();

    expect(res.status).toBe(403);
    expect(json).toMatchObject({
      code: "provider_rollout_hidden",
    });
    expect(validateTokenMock).not.toHaveBeenCalled();
    expect(encryptKeyMock).not.toHaveBeenCalled();
    expect(upsertMock).not.toHaveBeenCalled();
  });

  it("denies malformed/unknown provider shapes fail-closed before validateToken or storage", async () => {
    const req = new Request("https://app.soleur.ai/api/services", {
      method: "POST",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({
        provider: "openrouter-evil",
        token: "decoy-synthetic-token-002",
      }),
    });

    const res = await POST(req);
    expect(res.status).toBe(400);
    expect(validateTokenMock).not.toHaveBeenCalled();
    expect(encryptKeyMock).not.toHaveBeenCalled();
    expect(upsertMock).not.toHaveBeenCalled();
  });

  it("keeps owner-authorized safe-lifecycle DELETE available for openrouter even while rollout-hidden / flags off", async () => {
    const req = new Request("https://app.soleur.ai/api/services", {
      method: "DELETE",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({ provider: "openrouter" }),
    });

    const res = await DELETE(req);
    const json = await res.json();

    expect(res.status).toBe(200);
    expect(json).toEqual({ deleted: true, provider: "openrouter" });
    expect(deleteEqUserMock).toHaveBeenCalledWith("user_id", "user-synthetic-openrouter-01");
    expect(deleteEqProviderMock).toHaveBeenCalledWith("provider", "openrouter");
    expect(validateTokenMock).not.toHaveBeenCalled();
  });

  it("rejects unauthenticated DELETE for openrouter before touching storage", async () => {
    verifiedUserIdMock.mockResolvedValueOnce(null);
    const req = new Request("https://app.soleur.ai/api/services", {
      method: "DELETE",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({ provider: "openrouter" }),
    });

    const res = await DELETE(req);
    expect(res.status).toBe(401);
    expect(deleteMock).not.toHaveBeenCalled();
  });

  it("omits rollout-hidden openrouter rows from GET /api/services list while preserving visible providers", async () => {
    selectEqMock.mockResolvedValueOnce({
      data: [
        {
          provider: "anthropic",
          is_valid: true,
          validated_at: "2026-12-22T00:00:00Z",
          updated_at: "2026-12-22T00:00:00Z",
        },
        {
          provider: "openrouter",
          is_valid: true,
          validated_at: "2026-12-22T00:00:00Z",
          updated_at: "2026-12-22T00:00:00Z",
        },
      ],
      error: null,
    });

    const res = await GET(new Request("https://app.soleur.ai/api/services"));
    const json = await res.json();

    expect(res.status).toBe(200);
    expect(json.services.map((s: { provider: string }) => s.provider)).toEqual(["anthropic"]);
  });

  it("keeps /api/keys unchanged (rejects openrouter as unknown_provider)", async () => {
    const { POST: keysPost } = await import("@/app/api/keys/route");
    const req = new Request("https://app.soleur.ai/api/keys", {
      method: "POST",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({ provider: "openrouter", key: "decoy-synthetic-key-003" }),
    });

    const res = await keysPost(req);
    const json = await res.json();
    expect(res.status).toBe(400);
    expect(json).toMatchObject({ code: "unknown_provider" });
    expect(validateTokenMock).not.toHaveBeenCalled();
  });

  it("rejects prototype-chain provider names like toString before validation or storage", async () => {
    const req = new Request("https://app.soleur.ai/api/services", {
      method: "POST",
      headers: { "Content-Type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({ provider: "toString", token: "decoy-synthetic-token-004" }),
    });

    const res = await POST(req);
    expect(res.status).toBe(400);
    expect(validateTokenMock).not.toHaveBeenCalled();
    expect(encryptKeyMock).not.toHaveBeenCalled();
    expect(upsertMock).not.toHaveBeenCalled();
  });
});
