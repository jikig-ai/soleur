import { describe, expect, test } from "bun:test";
import fixture from "./fixtures/canonical.json";
import { canonical, sha256Hex, derivePassphrase, verifySignature, b64, unb64, fingerprint } from "../src/crypto.js";
import { genKey, signMsg } from "./helpers.js";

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
