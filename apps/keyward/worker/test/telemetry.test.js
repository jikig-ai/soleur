// Telemetry: redaction (Guard 1 mutation 5), envelope shape, failure counting.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { buildEvent, parseDsn, throttle, resetThrottle, takeFailureReport } from "../src/telemetry.js";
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

describe("refusal throttle", () => {
  const T = 1_000_000_000;
  test("one unauthenticated refusal per (label, reason) per 60 s; the next carries the suppressed count", () => {
    resetThrottle();
    const f = { event: "refusal", reason: "signature", label: "prd" };
    expect(throttle(f, T)).toEqual(f);
    expect(throttle(f, T + 1000)).toBeNull();
    expect(throttle(f, T + 59_999)).toBeNull();
    expect(throttle({ ...f, label: "rehearsal" }, T + 1000)).toEqual({ ...f, label: "rehearsal" });
    expect(throttle({ ...f, label: undefined }, T + 1000)).toEqual({ ...f, label: undefined });
    expect(throttle({ ...f, reason: "no_window" }, T + 1000)).toEqual({ ...f, reason: "no_window" });
    expect(throttle(f, T + 60_000)).toEqual({ ...f, count: 2 });
    expect(throttle(f, T + 120_001)).toEqual(f);
  });
  test("authenticated reasons and paging events are never throttled", () => {
    resetThrottle();
    for (const fields of [
      { event: "refusal", reason: "expired", label: "prd" },
      { event: "refusal", reason: "key_role" },
      { event: "refusal", reason: "nonce_replay" },
      { event: "refusal", reason: "locked", label: "prd" },
      { event: "control_unreachable", reason: "control_unreachable", label: "prd" },
      { event: "clone_evidence", reason: "signature", label: "prd" },
      { event: "enroll", label: "prd" },
      { event: "admin", op: "lock" },
      // The unauthenticated flag never throttles a paging event.
      { event: "clone_evidence", reason: "counter", label: "prd", unauthenticated: true },
    ])
      for (let i = 0; i < 3; i++) expect(throttle(fields, T)).toEqual(fields);
  });
  test("a replayable paging event pages once per window per label, then carries the repeat count", () => {
    resetThrottle();
    for (const f of [
      { event: "release", reason: "replay", replayable: true, label: "prd" },
      { event: "enroll", reason: "retry", replayable: true, label: "rehearsal" },
    ]) {
      expect(throttle(f, T)).toEqual(f);
      expect(throttle(f, T + 1)).toBeNull();
      expect(throttle({ ...f, label: f.label === "prd" ? "rehearsal" : "prd" }, T + 1)).not.toBeNull();
      expect(throttle(f, T + 60_000)).toEqual({ ...f, count: 1 });
    }
    // Its key is its own: a refusal with the same reason does not share it.
    resetThrottle();
    expect(throttle({ event: "release", reason: "replay", replayable: true, label: "prd" }, T)).not.toBeNull();
    expect(throttle({ event: "refusal", reason: "replay", unauthenticated: true, label: "prd" }, T)).not.toBeNull();
  });
  test("the 5xx reasons and any refusal flagged unauthenticated are throttled", () => {
    resetThrottle();
    for (const fields of [
      { event: "refusal", reason: "internal", label: "prd" },
      { event: "refusal", reason: "do_unavailable", label: null, op: "lock" },
      { event: "refusal", reason: "locked", label: "rehearsal", unauthenticated: true },
      { event: "control_unreachable", reason: "control_unreachable", label: "rehearsal", unauthenticated: true },
    ]) {
      expect(throttle(fields, T)).toEqual(fields);
      expect(throttle(fields, T + 1)).toBeNull();
    }
  });
  test("a label outside LABELS shares the _control key, so a forged label header cannot grow the map", () => {
    resetThrottle();
    const f = { event: "refusal", reason: "internal" };
    expect(throttle({ ...f, label: "forged-1" }, T)).toEqual({ ...f, label: "forged-1" });
    expect(throttle({ ...f, label: "forged-2" }, T + 1)).toBeNull();
    expect(throttle(f, T + 2)).toBeNull();
  });
  test("failed sends of throttled events are reported at most once per window, with the held count", () => {
    resetThrottle();
    expect(takeFailureReport(T)).toBe(1);
    for (let i = 0; i < 5; i++) expect(takeFailureReport(T + 1000 + i)).toBe(0);
    expect(takeFailureReport(T + 60_000)).toBe(6);
    expect(takeFailureReport(T + 60_001)).toBe(0);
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

  test("buildEvent allowlists admin_reason in extra (capped at 200), never tags or fingerprint", () => {
    const ev = buildEvent({
      event: "admin",
      op: "reset-label",
      label: "prd",
      key_role: "full",
      kek_version: 1,
      host_key_fp: "0123456789abcdef",
      admin_reason: "x".repeat(250),
    });
    expect(ev.level).toBe("warning");
    expect(ev.extra.admin_reason).toBe("x".repeat(200));
    expect(ev.tags.reason).toBeUndefined();
    expect(ev.extra.source_ip).toBeUndefined();
    expect(ev.fingerprint).toEqual(["keyward", "admin", "-", "prd"]);
  });

  test("throttle never suppresses reset-label admin events or post-auth refusals (no_kek, kek_version_mismatch)", () => {
    resetThrottle();
    const T = 1_000_000_000;
    for (const ev of [
      { event: "admin", op: "reset-label", label: "prd", key_role: "full" },
      { event: "refusal", reason: "no_kek", label: "prd", op: "reset-label", key_role: "full" },
      { event: "refusal", reason: "kek_version_mismatch", label: "prd", op: "reset-label", key_role: "full" },
    ]) {
      for (let i = 0; i < 3; i++) expect(throttle(ev, T)).toEqual(ev);
    }
  });

  test("reset-label end-to-end telemetry: refusal redacts reason, commit emits admin_reason without source_ip, zero secrets leak across re-enroll", async () => {
    const { env, admin, host } = await enrolledEnv();
    const r1 = await release(env, host, { counter: 1 });
    const kek1Hex = [...(await env.__storage("prd").get("kek"))].map((b) => b.toString(16).padStart(2, "0")).join("");

    // Refused reset-label must never emit body.reason or source_ip
    const sentBeforeRefusal = cap.sent.length;
    const bad = await adminPost(env, "reset-label", { label: "prd", expect_kek_version: 99, reason: "do-not-leak-refusal-reason" }, admin.full, { label: "prd" });
    expect([bad.status, bad.json.reason]).toEqual([409, "kek_version_mismatch"]);
    const refusalEvents = cap.events().slice(sentBeforeRefusal);
    expect(refusalEvents.length).toBeGreaterThanOrEqual(1);
    for (const s of cap.sent.slice(sentBeforeRefusal)) expect(s.body).not.toContain("do-not-leak-refusal-reason");
    for (const e of refusalEvents) {
      expect(e.extra.admin_reason).toBeUndefined();
      expect(e.extra.source_ip).toBeUndefined();
    }

    // Successful reset-label emits admin_reason in extra, no tags.reason, no source_ip, no secrets
    const sentBeforeReset = cap.sent.length;
    const okReset = await adminPost(env, "reset-label", { label: "prd", expect_kek_version: 1, reason: "planned drill" }, admin.full, { label: "prd" });
    expect(okReset.status).toBe(200);
    const resetEv = cap.events().slice(sentBeforeReset).find((e) => e.tags.event === "admin" && e.extra.op === "reset-label");
    expect(resetEv).toBeDefined();
    expect(resetEv.level).toBe("warning");
    expect(resetEv.tags.reason).toBeUndefined();
    expect(resetEv.fingerprint).toEqual(["keyward", "admin", "-", "prd"]);
    expect(resetEv.extra.admin_reason).toBe("planned drill");
    expect(resetEv.extra.kek_version).toBe(1);
    expect(resetEv.extra.host_key_fp).toMatch(/^[0-9a-f]{16}$/);
    expect(resetEv.extra.source_ip).toBeUndefined();

    // Verify no secret leaked across entire trace
    for (const s of cap.sent) {
      expect(s.body).not.toContain(r1.json.passphrase);
      expect(s.body).not.toContain(kek1Hex);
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
