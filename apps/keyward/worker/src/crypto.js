// keyward crypto primitives (Web Crypto only; no dependencies).
//
// canonical() is THE definition of what gets signed. keyward-admin.ts imports
// it, and the slice B shell client mirrors it against test/fixtures/canonical.json.

import { ORIGIN } from "./config.js";

const enc = new TextEncoder();
// Signing domain. v2 (#13799) binds the fixed suite name and the committed ORIGIN, so
// a request captured against one hostname or account cannot be replayed on another.
// The passphrase domain below keeps v1 (D6 unchanged).
const SIGN_PREFIX = "keyward/v2";
const SUITE = "ed25519";
const PASSPHRASE_PREFIX = "keyward/v1";

// ORIGIN and SUITE come from this module, never from the request or the caller.
export function canonical({ method, path, label, counterOrNonce, bodySha256 }) {
  const fields = [method, path, label ?? "", String(counterOrNonce), bodySha256];
  for (const f of fields) {
    if (typeof f !== "string" || /[\n\r]/.test(f)) throw new Error("canonical: field must be a single-line string");
  }
  return [SIGN_PREFIX, ORIGIN, SUITE, ...fields].join("\n");
}

const toBytes = (d) => (typeof d === "string" ? enc.encode(d) : d);
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");

export async function sha256Hex(data) {
  return hex(await crypto.subtle.digest("SHA-256", toBytes(data)));
}

export function b64(bytes) {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export function unb64(str) {
  if (typeof str !== "string" || !/^[A-Za-z0-9+/]+={0,2}$/.test(str)) throw new Error("unb64: not base64");
  const s = atob(str);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

// Never throws: any malformed key or signature is simply "not verified".
export async function verifySignature(spkiB64, sigB64, message) {
  try {
    const key = await crypto.subtle.importKey("spki", unb64(spkiB64), { name: "Ed25519" }, false, ["verify"]);
    return await crypto.subtle.verify({ name: "Ed25519" }, key, unb64(sigB64), toBytes(message));
  } catch {
    return false;
  }
}

// Returns "full", "lock" or null. Tries the full key first.
export async function adminRole(keys, sigB64, message) {
  if (keys?.full && (await verifySignature(keys.full, sigB64, message))) return "full";
  if (keys?.lock && (await verifySignature(keys.lock, sigB64, message))) return "lock";
  return null;
}

// D6: passphrase = HMAC-SHA256(KEK, "keyward/v1/passphrase|<label>|<kek_version>"), hex.
export async function derivePassphrase(kekBytes, label, kekVersion) {
  const key = await crypto.subtle.importKey("raw", kekBytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", key, enc.encode(`${PASSPHRASE_PREFIX}/passphrase|${label}|${kekVersion}`)));
}

export function newKeyMaterial() {
  return crypto.getRandomValues(new Uint8Array(32));
}

export async function fingerprint(spkiB64) {
  try {
    return (await sha256Hex(unb64(spkiB64))).slice(0, 16);
  } catch {
    return null;
  }
}
