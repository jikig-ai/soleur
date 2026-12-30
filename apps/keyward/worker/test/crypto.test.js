import { describe, expect, test } from "bun:test";
import fixture from "./fixtures/canonical.json";
import { canonical, sha256Hex, derivePassphrase, verifySignature, adminRole, b64, unb64, fingerprint } from "../src/crypto.js";
import { genKey, signMsg } from "./helpers.js";
import { CF_ACCOUNT_ID, WORKERS_SUBDOMAIN, ORIGIN } from "../src/config.js";

const hex = (s) => new Uint8Array(s.match(/../g).map((h) => parseInt(h, 16)));

describe("canonical bytes (cross-language fixture)", () => {
  test("fixture has cases (anti-vacuity)", () => {
    expect(fixture.canonical.length).toBeGreaterThanOrEqual(2);
    expect(fixture.passphrase.length).toBeGreaterThanOrEqual(2);
  });
  for (const c of fixture.canonical) {
    test(`${c.path} ${c.label || "<global>"}`, async () => {
      expect(await sha256Hex(c.body)).toBe(c.body_sha256);
      const got = canonical({
        method: c.method,
        path: c.path,
        label: c.label,
        counterOrNonce: c.counter_or_nonce,
        bodySha256: c.body_sha256,
      });
      expect(got).toBe(c.expected);
    });
  }
  test("refuses a newline inside any field (no field smuggling)", () => {
    expect(() =>
      canonical({ method: "POST", path: "/v1/release", label: "prd\n9", counterOrNonce: "1", bodySha256: "x" }),
    ).toThrow();
  });
});

describe("dedicated account and origin binding (#13799, T1b)", () => {
  test("ORIGIN is the workers.dev hostname of the committed subdomain", () => {
    expect(CF_ACCOUNT_ID).toBe("ef4cdddb9aae42cb52055c99a4e8b912");
    expect(WORKERS_SUBDOMAIN).toBe("soleur-keyward");
    expect(ORIGIN).toBe("https://keyward." + WORKERS_SUBDOMAIN + ".workers.dev");
  });
  test("the signed bytes carry the v2 prefix, ORIGIN and the fixed suite, in that order", () => {
    const lines = canonical({ method: "POST", path: "/v1/admin/lock", label: "", counterOrNonce: "n", bodySha256: "x" }).split("\n");
    expect(lines.slice(0, 3)).toEqual(["keyward/v2", ORIGIN, "ed25519"]);
    expect(lines.length).toBe(8);
  });
  test("the caller cannot choose the origin or the suite", () => {
    const a = canonical({ method: "POST", path: "/p", label: "", counterOrNonce: "1", bodySha256: "x", origin: "https://evil.example", suite: "none" });
    expect(a.split("\n").slice(0, 3)).toEqual(["keyward/v2", ORIGIN, "ed25519"]);
  });
});

describe("passphrase derivation (D6)", () => {
  for (const p of fixture.passphrase) {
    test(`${p.label} v${p.kek_version}`, async () => {
      expect(await derivePassphrase(hex(p.kek_hex), p.label, p.kek_version)).toBe(p.expected);
    });
  }
  test("label and version are bound", async () => {
    const kek = hex(fixture.passphrase[0].kek_hex);
    const a = await derivePassphrase(kek, "prd", 1);
    expect(await derivePassphrase(kek, "prd", 2)).not.toBe(a);
    expect(await derivePassphrase(kek, "rehearsal", 1)).not.toBe(a);
  });
});

describe("Ed25519 verify", () => {
  test("valid signature verifies; tampered message and wrong key do not", async () => {
    const k = await genKey();
    const other = await genKey();
    const sig = await signMsg(k.privateKey, "hello");
    expect(await verifySignature(k.pub, sig, "hello")).toBe(true);
    expect(await verifySignature(k.pub, sig, "hellO")).toBe(false);
    expect(await verifySignature(other.pub, sig, "hello")).toBe(false);
  });
  test("garbage inputs return false, never throw", async () => {
    const k = await genKey();
    expect(await verifySignature(k.pub, "%%%", "x")).toBe(false);
    expect(await verifySignature("not-a-key", "AAAA", "x")).toBe(false);
    expect(await verifySignature(null, null, "x")).toBe(false);
    expect(await verifySignature(k.pub, "", "x")).toBe(false);
  });
  test("sha256Hex of the empty string is the known digest", async () => {
    expect(await sha256Hex("")).toBe("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
  });
  test("base64 round-trips and fingerprint is stable", async () => {
    const bytes = new Uint8Array([0, 1, 254, 255]);
    expect([...unb64(b64(bytes))]).toEqual([0, 1, 254, 255]);
    const k = await genKey();
    expect(await fingerprint(k.pub)).toMatch(/^[0-9a-f]{16}$/);
    expect(await fingerprint(k.pub)).toBe(await fingerprint(k.pub));
  });
});

describe("keyward/v2 negative signature and SPKI agility contracts (#13779)", () => {
  test("valid Ed25519 signature over legacy keyward/v1 (6-line) preimage is rejected", async () => {
    const k = await genKey();
    const fields = { method: "POST", path: "/v1/admin/lock", label: "prd", counterOrNonce: "n-1", bodySha256: await sha256Hex("{}") };
    const v2Msg = canonical(fields);
    const v1Msg = ["keyward/v1", fields.method, fields.path, fields.label, fields.counterOrNonce, fields.bodySha256].join("\n");
    const v1Sig = await signMsg(k.privateKey, v1Msg);
    expect(await verifySignature(k.pub, v1Sig, v2Msg)).toBe(false);
    expect(await adminRole({ full: k.pub, lock: k.pub }, v1Sig, v2Msg)).toBeNull();
  });

  test("valid Ed25519 signatures over altered, unknown, or empty suite lines are rejected", async () => {
    const k = await genKey();
    const fields = { method: "POST", path: "/v1/admin/lock", label: "prd", counterOrNonce: "n-2", bodySha256: await sha256Hex("{}") };
    const v2Msg = canonical(fields);
    const lines = v2Msg.split("\n");
    for (const badSuite of ["ml-dsa-65", "ed25519+ml-dsa-65", "", "ED25519"]) {
      const altered = [...lines];
      altered[2] = badSuite;
      const sig = await signMsg(k.privateKey, altered.join("\n"));
      expect(await verifySignature(k.pub, sig, v2Msg)).toBe(false);
      expect(await adminRole({ full: k.pub, lock: k.pub }, sig, v2Msg)).toBeNull();
    }
  });

  test("real Web Crypto ECDSA P-256 and X25519 SPKIs return false cleanly without throwing", async () => {
    const msg = canonical({ method: "POST", path: "/v1/release", label: "prd", counterOrNonce: "1", bodySha256: await sha256Hex("{}") });
    const ed = await genKey();
    const sig = await signMsg(ed.privateKey, msg);

    const p256 = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
    const p256Spki = b64(new Uint8Array(await crypto.subtle.exportKey("spki", p256.publicKey)));
    expect(await verifySignature(p256Spki, sig, msg)).toBe(false);

    const x25519 = await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]);
    const x25519Spki = b64(new Uint8Array(await crypto.subtle.exportKey("spki", x25519.publicKey)));
    expect(await verifySignature(x25519Spki, sig, msg)).toBe(false);
  });

  test("corrupted keys.full in adminRole returns null without throwing or granting full", async () => {
    const lock = await genKey();
    const msg = canonical({ method: "POST", path: "/v1/admin/lock", label: "", counterOrNonce: "n-3", bodySha256: await sha256Hex("{}") });
    const badSig = await signMsg(lock.privateKey, "different-message");
    expect(await adminRole({ full: "not-valid-spki%%%", lock: lock.pub }, badSig, msg)).toBeNull();
    const lockSig = await signMsg(lock.privateKey, msg);
    expect(await adminRole({ full: "not-valid-spki%%%", lock: lock.pub }, lockSig, msg)).toBe("lock");
  });
});
