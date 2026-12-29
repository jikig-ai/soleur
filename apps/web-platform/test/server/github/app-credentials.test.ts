import { createPublicKey, createVerify, generateKeyPairSync } from "node:crypto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { mockReportSilentFallback } = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

import {
  APP_SLUG_LITERAL,
  AppCredentialsMissingError,
  appCredentials,
  createAppJwt,
} from "@/server/github/app-private-key";

const ENV_NAMES = [
  "GITHUB_APP_ID",
  "GITHUB_APP_PRIVATE_KEY",
  "CUSTOMER_GITHUB_APP_ID",
  "CUSTOMER_GITHUB_APP_PRIVATE_KEY",
] as const;

const originalEnv = Object.fromEntries(
  ENV_NAMES.map((name) => [name, process.env[name]]),
);

function syntheticKeyPair() {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
  });
  return {
    privateKey: privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
    publicKey: publicKey.export({ type: "spki", format: "pem" }).toString(),
  };
}

const OPS_KEY = syntheticKeyPair();
const CUSTOMER_KEY = syntheticKeyPair();

function decodePayload(jwt: string): { iss?: string } {
  const payload = jwt.split(".")[1];
  expect(payload).toBeDefined();
  return JSON.parse(Buffer.from(payload, "base64url").toString("utf8")) as {
    iss?: string;
  };
}

function expectValidSignature(jwt: string, publicKey: string): void {
  const [header, payload, signature] = jwt.split(".");
  const verified = createVerify("RSA-SHA256")
    .update(`${header}.${payload}`)
    .verify(createPublicKey(publicKey), Buffer.from(signature, "base64url"));
  expect(verified).toBe(true);
}

describe("appCredentials", () => {
  beforeEach(() => {
    mockReportSilentFallback.mockReset();
    for (const name of ENV_NAMES) delete process.env[name];
    process.env.GITHUB_APP_ID = "1001";
    process.env.GITHUB_APP_PRIVATE_KEY = OPS_KEY.privateKey;
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = CUSTOMER_KEY.privateKey;
  });

  afterEach(() => {
    for (const name of ENV_NAMES) {
      const value = originalEnv[name];
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  });

  it("throws for a missing customer id without borrowing the ops credential", () => {
    delete process.env.CUSTOMER_GITHUB_APP_ID;
    expect(process.env.CUSTOMER_GITHUB_APP_ID).toBeUndefined();
    expect(() => appCredentials("customer")).toThrow(AppCredentialsMissingError);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ name: "AppCredentialsMissingError" }),
      expect.objectContaining({
        feature: "github-app",
        op: "app-credentials-missing",
        tags: { kind: "customer" },
      }),
    );
  });

  it("throws for a missing customer key without borrowing the ops credential", () => {
    delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
    expect(process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY).toBeUndefined();
    expect(() => appCredentials("customer")).toThrow(
      /CUSTOMER_GITHUB_APP_PRIVATE_KEY/,
    );
  });

  it("throws for a missing ops id without borrowing the customer credential", () => {
    delete process.env.GITHUB_APP_ID;
    expect(process.env.GITHUB_APP_ID).toBeUndefined();
    expect(() => appCredentials("ops")).toThrow(/GITHUB_APP_ID/);
  });

  it("throws for a missing ops key without borrowing the customer credential", () => {
    delete process.env.GITHUB_APP_PRIVATE_KEY;
    expect(process.env.GITHUB_APP_PRIVATE_KEY).toBeUndefined();
    expect(() => appCredentials("ops")).toThrow(/GITHUB_APP_PRIVATE_KEY/);
  });

  it("does not fail customer reads when GITHUB_APP_ID is malformed", () => {
    process.env.GITHUB_APP_ID = "Iv1.malformed";
    expect(appCredentials("customer")).toEqual({
      appId: "2002",
      privateKey: CUSTOMER_KEY.privateKey,
    });
  });

  it("returns only the requested kind's normalized credentials", () => {
    expect(appCredentials("ops")).toEqual({
      appId: "1001",
      privateKey: OPS_KEY.privateKey,
    });
    expect(appCredentials("customer")).toEqual({
      appId: "2002",
      privateKey: CUSTOMER_KEY.privateKey,
    });
  });

  it("refuses a customer id equal to the ops id", () => {
    process.env.CUSTOMER_GITHUB_APP_ID = process.env.GITHUB_APP_ID;
    expect(() => appCredentials("customer")).toThrow(/must differ/);
  });

  it("pins both static App slugs", () => {
    expect(APP_SLUG_LITERAL).toEqual({
      ops: "soleur-ai",
      customer: "soleur-customer",
    });
  });
});

describe("createAppJwt", () => {
  beforeEach(() => {
    for (const name of ENV_NAMES) delete process.env[name];
    process.env.GITHUB_APP_ID = "1001";
    process.env.GITHUB_APP_PRIVATE_KEY = OPS_KEY.privateKey;
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = CUSTOMER_KEY.privateKey;
  });

  afterEach(() => {
    for (const name of ENV_NAMES) {
      const value = originalEnv[name];
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  });

  it("signs each kind with its own id and key", () => {
    const opsJwt = createAppJwt("ops");
    const customerJwt = createAppJwt("customer");

    expect(decodePayload(opsJwt).iss).toBe("1001");
    expect(decodePayload(customerJwt).iss).toBe("2002");
    expectValidSignature(opsJwt, OPS_KEY.publicKey);
    expectValidSignature(customerJwt, CUSTOMER_KEY.publicKey);
    const crossVerified = createVerify("RSA-SHA256")
      .update(opsJwt.split(".").slice(0, 2).join("."))
      .verify(
        createPublicKey(CUSTOMER_KEY.publicKey),
        Buffer.from(opsJwt.split(".")[2], "base64url"),
      );
    expect(crossVerified).toBe(false);
  });
});
