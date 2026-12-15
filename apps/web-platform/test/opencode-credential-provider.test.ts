import { describe, expect, it } from "vitest";
import { encryptKey } from "@/server/byok";
import {
  createOpencodeByokProvider,
  createOpencodeModel1Provider,
} from "@/server/opencode-credential-provider";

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
  it("leases the per-tenant Soleur key only when the founder cap check passes", async () => {
    const provider = createOpencodeModel1Provider({
      providerId: "openai",
      loadKey: async () => "sk-per-tenant-model1",
      capWithinLimit: async () => true,
      now: () => 1_000, leaseTtlMs: 60_000,
    });
    expect(provider.mode).toBe("model1");
    const lease = await provider.acquire();
    expect(lease.accessToken).toBe("sk-per-tenant-model1");
    expect(lease.credentialSource).toBe("model1");
    expect(lease.expiresAt).toBe(61_000);
  });

  it("fails closed when the cap check fails — no lease, no fallback", async () => {
    const provider = createOpencodeModel1Provider({
      providerId: "openai",
      loadKey: async () => "sk-per-tenant-model1",
      capWithinLimit: async () => false,
    });
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_cap_exceeded" });
  });

  it("fails closed with a typed error when no Model-1 key is minted for the tenant", async () => {
    const provider = createOpencodeModel1Provider({
      providerId: "openai",
      loadKey: async () => null,
      capWithinLimit: async () => true,
    });
    await expect(provider.acquire()).rejects.toMatchObject({ code: "opencode_model1_key_missing" });
  });
});
