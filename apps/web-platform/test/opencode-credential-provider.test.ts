import { describe, expect, it } from "vitest";
import { encryptKey } from "@/server/byok";
import { createOpencodeByokProvider } from "@/server/opencode-credential-provider";
import { prepareOpencodeRuntimeForBinding } from "@/server/opencode-conversation-dispatch";

// #14228: branded Model-1 providers are minted only by dispatch prepare
// (derived memoized cap callback) — these rows drive that path, not the
// former directly-exported mint.
const preparedModel1Provider = async (cap: boolean, key: string | null) => {
  const prepared = await prepareOpencodeRuntimeForBinding(
    {
      userId: "user-1", providerId: "openai", modelId: "openai/gpt-synthetic#default",
      factLoaders: {
        loadEuTenant: async () => false,
        checkCapWithinLimit: async () => cap,
        loadModel1Key: async () => key,
      },
    },
    { engineId: "opencode", authMode: "model1" },
    "ws-1",
  );
  return prepared.model1Provider!;
};

const encryptedRow = (secret: string, userId = "user-1") => {
  const encrypted = encryptKey(secret, userId);
  return {
    encrypted_key: encrypted.encrypted.toString("base64"),
    iv: encrypted.iv.toString("base64"),
    auth_tag: encrypted.tag.toString("base64"),
    key_version: 2,
  };
};

describe("OpenCode BYOK credential provider (codex provider mirror)", () => {
  it("loads an encrypted tenant key into a short-lived mode-locked lease", async () => {
    const provider = createOpencodeByokProvider({
      userId: "user-1", providerId: "openai",
      load: async () => encryptedRow("sk-tenant-byok"),
      now: () => 1_000, leaseTtlMs: 60_000,
    });
    expect(provider.mode).toBe("byok");
    const lease = await provider.acquire();
    expect(lease.accessToken).toBe("sk-tenant-byok");
    expect(lease.expiresAt).toBe(61_000);
    expect(lease.credentialSource).toBe("byok");
    expect(lease.providerId).toBe("openai");
  });

  it("fails closed when the tenant has no BYOK key for the provider", async () => {
    const provider = createOpencodeByokProvider({
      userId: "user-1", providerId: "openai", load: async () => null,
    });
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_credentials_missing" });
  });

  it("does not acquire after logout", async () => {
    const provider = createOpencodeByokProvider({
      userId: "user-1", providerId: "openai", load: async () => encryptedRow("sk-x"),
    });
    await provider.logout();
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_credentials_logged_out" });
  });
});

describe("OpenCode Model-1 (Soleur-owned per-tenant) credential provider", () => {
  // #14228 (F-02): the branding mint is module-private — no exported helper
  // brands a caller-supplied cap callback; branded providers come only from
  // dispatch prepare (pinned in opencode-conversation-dispatch.test.ts).
  it("#14228 createOpencodeModel1Provider mint is not exported", async () => {
    const credentialModule = await import("@/server/opencode-credential-provider") as unknown as Record<string, unknown>;
    expect(credentialModule.createOpencodeModel1Provider).toBeUndefined();
  });

  it("leases the per-tenant Soleur key only when the founder cap check passes", async () => {
    const provider = await preparedModel1Provider(true, "sk-per-tenant-model1");
    expect(provider.mode).toBe("model1");
    // #14228: branded provider is frozen at mint — post-brand mutation fails.
    expect(Object.isFrozen(provider)).toBe(true);
    expect(() => { (provider as { mode: string }).mode = "byok"; }).toThrow();
    const lease = await provider.acquire();
    expect(lease.accessToken).toBe("sk-per-tenant-model1");
    expect(lease.credentialSource).toBe("model1");
    expect(lease.expiresAt).toBeGreaterThan(Date.now());
  });

  it("fails closed when the cap check fails — no lease, no fallback", async () => {
    const provider = await preparedModel1Provider(false, "sk-per-tenant-model1");
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_cap_exceeded" });
  });

  it("fails closed with a typed error when no Model-1 key is minted for the tenant", async () => {
    const provider = await preparedModel1Provider(true, null);
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_model1_key_missing" });
  });
});

describe("Stage-1 PR B W03/W06 — synthetic OpenRouter BYOK lease fixture", () => {
  it("decrypts a synthetic openrouter row with mode=byok, enforces logout latch, and fails closed on missing row", async () => {
    const { encryptKey } = await import("@/server/byok");
    const { createOpencodeByokProvider } = await import("@/server/opencode-credential-provider");
    const userId = "user-synthetic-openrouter-09";
    const decoy = "decoy-openrouter-synthetic-lease-01";
    const enc = encryptKey(decoy, userId);

    const provider = createOpencodeByokProvider({
      userId,
      providerId: "openrouter",
      load: async () => ({
        encrypted_key: enc.encrypted.toString("base64"),
        iv: enc.iv.toString("base64"),
        auth_tag: enc.tag.toString("base64"),
        key_version: 2,
      }),
    });

    const lease = await provider.acquire();
    expect(lease.providerId).toBe("openrouter");
    expect(lease.credentialSource).toBe("byok");
    expect(lease.accessToken).toBe(decoy);

    await provider.logout();
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_credentials_logged_out" });

    const missing = createOpencodeByokProvider({
      userId,
      providerId: "openrouter",
      load: async () => null,
    });
    await expect(missing.acquire()).rejects.toMatchObject({ code: "opencode_credentials_missing" });
  });
});
