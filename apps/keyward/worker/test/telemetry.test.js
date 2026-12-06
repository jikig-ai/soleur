// Telemetry: redaction (Guard 1 mutation 5), envelope shape, failure counting.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { buildEvent, parseDsn } from "../src/telemetry.js";
import { enrolledEnv, release, adminPost, captureFetch } from "./helpers.js";

let cap;
beforeEach(() => {
  cap = captureFetch();
});
afterEach(() => cap.restore());

describe("buildEvent allowlist", () => {
  test("drops every field outside the allowlist", () => {
    const ev = buildEvent({
      event: "release",
      label: "prd",
      reason: "x",
      boot_id: "b",
      source_ip: "203.0.113.7",
      counter: 3,
      passphrase: "SECRET-P",
      kek: "SECRET-K",
      age_r: "SECRET-AGE",
      r: "SECRET-R",
      host_pub: "PUB",
    });
    const s = JSON.stringify(ev);
    for (const bad of ["SECRET-P", "SECRET-K", "SECRET-AGE", "SECRET-R", "PUB"]) expect(s).not.toContain(bad);
    expect(ev.tags).toEqual({ component: "keyward", event: "release", reason: "x", label: "prd" });
    expect(ev.extra.counter).toBe(3);
    expect(ev.level).toBe("warning");
  });

  test("levels: release/enroll/admin warn; refusals error", () => {
    for (const e of ["release", "enroll", "admin"]) expect(buildEvent({ event: e }).level).toBe("warning");
    for (const e of ["refusal", "clone_evidence", "control_unreachable"]) expect(buildEvent({ event: e }).level).toBe("error");
  });

  test("fingerprint groups by cause", () => {
    expect(buildEvent({ event: "refusal", reason: "ip", label: "prd" }).fingerprint).toEqual(["keyward", "refusal", "ip", "prd"]);
  });

  test("parseDsn", () => {
    expect(parseDsn("https://abc123@o42.ingest.de.sentry.io/77")).toEqual({
      key: "abc123",
      host: "o42.ingest.de.sentry.io",
      projectId: "77",
    });
    expect(parseDsn(null)).toBeNull();
    expect(parseDsn("http://abc@o1.ingest.sentry.io/1")).toBeNull();
  });
});

describe("no secret leaves through telemetry, end to end", () => {
  test("a full enroll + release + status + ack cycle sends no passphrase, KEK, R or age_r", async () => {
    const { env, admin, host } = await enrolledEnv();
    const r = await release(env, host, { counter: 1 });
    await adminPost(env, "status", {}, admin.full);
    await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64) }, admin.full, { label: "prd" });
    const kekHex = [...(await env.__storage("prd").get("kek"))].map((b) => b.toString(16).padStart(2, "0")).join("");
    expect(cap.sent.length).toBeGreaterThanOrEqual(4);
    for (const s of cap.sent) {
      expect(s.url.startsWith("https://")).toBe(true);
      expect(s.body).not.toContain(r.json.passphrase);
      expect(s.body).not.toContain(kekHex);
      expect(s.body).not.toContain("age-ciphertext-AAAA");
      expect(s.body).not.toContain(host.pub);
    }
  });

  test("a failed send increments telemetry_failures", async () => {
    cap.restore();
    cap = captureFetch({ fail: true });
    const { env, host } = await enrolledEnv();
    await release(env, host, { counter: 1 });
    const tf = await env.__storage("_control").get("telemetry_failures");
    expect(tf.count).toBeGreaterThanOrEqual(2);
    expect(tf.last_at).toBeGreaterThan(0);
  });
});
