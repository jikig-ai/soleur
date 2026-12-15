import { describe, expect, test } from "bun:test";
import {
  decideRelease,
  decideEnroll,
  decideAdmin,
  decideWindow,
  validateWindow,
  validateResetLabel,
  decideResetLabel,
  LABEL_SCOPED_ADMIN_OPS,
  isIPv4,
  LABEL_RE,
} from "../src/policy.js";

const enrolled = {
  host_pub: "pub",
  has_kek: true,
  pinned_ipv4: "203.0.113.7",
  last_counter: 5,
  last_body_sha: "h",
};
const ok = { meta: enrolled, sigOk: true, sourceIp: "203.0.113.7", counter: 6, bodySha: "h6", control: { global_lock: null } };

describe("decideRelease: the refusal table (Guard 1 mutation 2)", () => {
  const cases = [
    ["no signature / bad signature", { sigOk: false }, 401, "signature", "refusal"],
    ["no host key", { meta: { ...enrolled, host_pub: null } }, 401, "not_enrolled", "refusal"],
    ["no KEK", { meta: { ...enrolled, has_kek: false } }, 401, "not_enrolled", "refusal"],
    ["no label state", { meta: null }, 401, "not_enrolled", "refusal"],
    ["wrong IPv4", { sourceIp: "198.51.100.9" }, 403, "ip", "clone_evidence"],
    ["IPv6 source on a pinned label", { sourceIp: "2001:db8::1" }, 403, "ip", "clone_evidence"],
    ["missing source IP on a pinned label", { sourceIp: null }, 403, "ip", "clone_evidence"],
    ["lower counter", { counter: 4 }, 409, "counter", "clone_evidence"],
    ["equal counter, different body (mutation 1)", { counter: 5, bodySha: "other" }, 409, "counter", "clone_evidence"],
    ["equal counter after enroll (no accepted body yet)", { counter: 5, bodySha: "h", meta: { ...enrolled, last_body_sha: null } }, 409, "counter", "clone_evidence"],
    ["locked", { control: { global_lock: { at: 1, by_key: "lock", reason: "x" } } }, 423, "locked", "refusal"],
    ["_control unreachable (mutation 8)", { control: { error: true } }, 503, "control_unreachable", "control_unreachable"],
    ["_control missing", { control: undefined }, 503, "control_unreachable", "control_unreachable"],
    ["replay while locked", { counter: 5, bodySha: "h", control: { global_lock: { at: 1, by_key: "lock", reason: "x" } } }, 423, "locked", "refusal"],
    ["replay with _control unreachable", { counter: 5, bodySha: "h", control: { error: true } }, 503, "control_unreachable", "control_unreachable"],
    ["replay from the wrong IPv4", { counter: 5, bodySha: "h", sourceIp: "198.51.100.9" }, 403, "ip", "clone_evidence"],
    ["replay with a bad signature", { counter: 5, bodySha: "h", sigOk: false }, 401, "signature", "refusal"],
  ];
  test("table is non-empty (anti-vacuity)", () => expect(cases.length).toBe(17));
  for (const [name, patch, status, reason, event] of cases) {
    test(name, () => {
      const d = decideRelease({ ...ok, ...patch });
      expect(d.decision).toBe("refuse");
      expect(d.status).toBe(status);
      expect(d.reason).toBe(reason);
      expect(d.event).toBe(event);
    });
  }
  test("compliant request is allowed", () => expect(decideRelease(ok).decision).toBe("allow"));
  test("gap in counters is allowed", () => expect(decideRelease({ ...ok, counter: 900 }).decision).toBe("allow"));
  test("exact replay of the last accepted request", () =>
    expect(decideRelease({ ...ok, counter: 5, bodySha: "h" }).decision).toBe("replay"));
  test("signature is checked before the IP pin and the counter", () => {
    const d = decideRelease({ ...ok, sigOk: false, sourceIp: "1.1.1.1", counter: 1 });
    expect(d.reason).toBe("signature");
  });
  test("unpinned (rehearsal) label accepts any source", () =>
    expect(decideRelease({ ...ok, meta: { ...enrolled, pinned_ipv4: null }, sourceIp: "1.2.3.4" }).decision).toBe("allow"));
});

describe("decideEnroll", () => {
  const T = 1_000_000;
  const win = { not_after: T + 600, expect_kek: false, pinned_ipv4: "203.0.113.7", discard_unacked_recovery: false };
  const control = { global_lock: null };
  const base = { window: win, now: T, sourceIp: "203.0.113.7", sigOk: true, counter: 0, hostPub: "pub2", rSha256: "b", meta: undefined, recovery: undefined, control };
  const kekMeta = { host_pub: "pub", has_kek: true, kek_version: 1, pinned_ipv4: "203.0.113.7", last_counter: 3, last_body_sha: "h" };
  const acked = { r_sha256: "a", acked_at: T - 10, enrolled_at: T - 100 };
  const unacked = { r_sha256: "a", acked_at: null, enrolled_at: T - 100 };
  const rekey = { window: { ...win, expect_kek: true }, meta: kekMeta, recovery: acked };
  const cases = [
    ["no window", { window: null }, "no_window"],
    ["expired window", { window: { ...win, not_after: T } }, "no_window"],
    ["bad signature", { sigOk: false }, "signature"],
    ["wrong IP", { sourceIp: "198.51.100.1" }, "ip"],
    ["non-zero counter", { counter: 1 }, "counter"],
    ["expect_kek:true with no KEK", { window: { ...win, expect_kek: true } }, "expect_kek"],
    ["expect_kek:false with an existing KEK", { meta: kekMeta, recovery: acked }, "kek_exists"],
    ["re-enroll over an unacknowledged recovery", { ...rekey, recovery: unacked }, "recovery_unacked"],
    ["locked", { control: { global_lock: { at: 1 } } }, "locked"],
    ["_control unreachable", { control: { error: true } }, "control_unreachable"],
    ["retry-shaped body but a release already happened", { window: null, hostPub: "pub", rSha256: "a", meta: kekMeta, recovery: acked }, "no_window"],
    ["retry-shaped body but a different R", { window: null, hostPub: "pub", rSha256: "c", meta: { ...kekMeta, last_counter: 0 }, recovery: acked }, "no_window"],
    ["retry-shaped body from another IPv4", { window: null, hostPub: "pub", rSha256: "a", meta: { ...kekMeta, last_counter: 0 }, recovery: acked, sourceIp: "198.51.100.1" }, "no_window"],
    ["retry-shaped body, bad signature", { window: null, hostPub: "pub", rSha256: "a", meta: { ...kekMeta, last_counter: 0 }, recovery: acked, sigOk: false }, "no_window"],
  ];
  for (const [name, patch, reason] of cases) {
    test(name, () => {
      const d = decideEnroll({ ...base, ...patch });
      expect(d.decision).toBe("refuse");
      expect(d.reason).toBe(reason);
    });
  }
  test("allowed both ways", () => {
    expect(decideEnroll(base).decision).toBe("allow");
    expect(decideEnroll({ ...base, ...rekey }).decision).toBe("allow");
  });
  test("discard_unacked_recovery:true allows a re-enroll over an unacknowledged recovery", () =>
    expect(decideEnroll({ ...base, ...rekey, recovery: unacked, window: { ...rekey.window, discard_unacked_recovery: true } }).decision).toBe("allow"));
  test("an exact retry of the stored enroll is answered without a window, lock or control", () => {
    const retry = { window: null, hostPub: "pub", rSha256: "a", meta: { ...kekMeta, last_counter: 0 }, recovery: unacked, control: { error: true } };
    expect(decideEnroll({ ...base, ...retry }).decision).toBe("already_enrolled");
  });
  test("a retry is answered only within windowMaxS (1800 s) of the enroll", () => {
    const retry = { window: null, hostPub: "pub", rSha256: "a", meta: { ...kekMeta, last_counter: 0 } };
    expect(decideEnroll({ ...base, ...retry, recovery: { ...unacked, enrolled_at: T - 1800 } }).decision).toBe("already_enrolled");
    expect(decideEnroll({ ...base, ...retry, recovery: { ...unacked, enrolled_at: T - 1801 } }).reason).toBe("no_window");
    expect(decideEnroll({ ...base, ...retry, recovery: { ...unacked, enrolled_at: undefined } }).reason).toBe("no_window");
  });
});

describe("decideAdmin", () => {
  const T = 1_000_000;
  const base = { op: "arm", role: "full", notAfter: T + 300, now: T, nonceSeen: false };
  test("full key may do everything", () => {
    for (const op of ["window", "lock", "arm", "status", "ack-recovery", "reset-label"]) expect(decideAdmin({ ...base, op }).decision).toBe("allow");
  });
  test("lock-only key can lock but cannot arm or anything else", () => {
    expect(decideAdmin({ ...base, op: "lock", role: "lock" }).decision).toBe("allow");
    for (const op of ["arm", "window", "status", "ack-recovery", "reset-label"]) {
      const d = decideAdmin({ ...base, op, role: "lock" });
      expect([d.decision, d.status, d.reason]).toEqual(["refuse", 403, "key_role"]);
    }
  });
  test("unsigned", () => expect(decideAdmin({ ...base, role: null }).reason).toBe("signature"));
  test("expired not_after", () => expect(decideAdmin({ ...base, notAfter: T }).reason).toBe("expired"));
  test("not_after more than 10 minutes out", () => expect(decideAdmin({ ...base, notAfter: T + 601 }).reason).toBe("not_after_too_far"));
  test("nonce replay", () => expect(decideAdmin({ ...base, nonceSeen: true }).reason).toBe("nonce_replay"));
});

describe("decideWindow", () => {
  test("refused while locked or with _control unreachable", () => {
    expect(decideWindow({ control: { global_lock: { at: 1 } } }).reason).toBe("locked");
    expect(decideWindow({ control: { error: true } }).reason).toBe("control_unreachable");
    expect(decideWindow({ control: { global_lock: null } }).decision).toBe("allow");
  });
});

describe("validateWindow", () => {
  const T = 1_000_000;
  const base = { label: "prd", expect_kek: false, pinned_ipv4: "203.0.113.7", window_not_after: T + 1800, now: T };
  test("valid prd window", () => expect(validateWindow(base)).toBeNull());
  test("prd window without pinned_ipv4 is refused", () => expect(validateWindow({ ...base, pinned_ipv4: null })).toBe("pinned_ipv4_required"));
  test("every label but rehearsal must pin", () => expect(validateWindow({ ...base, label: "staging", pinned_ipv4: null })).toBe("pinned_ipv4_required"));
  test("rehearsal window may be unpinned", () => expect(validateWindow({ ...base, label: "rehearsal", pinned_ipv4: null })).toBeNull());
  test("discard_unacked_recovery must be boolean when present", () => {
    expect(validateWindow({ ...base, discard_unacked_recovery: "yes" })).toBe("discard_unacked_recovery");
    expect(validateWindow({ ...base, discard_unacked_recovery: true })).toBeNull();
  });
  test("longer than 30 minutes", () => expect(validateWindow({ ...base, window_not_after: T + 1801 })).toBe("window_too_long"));
  test("already expired", () => expect(validateWindow({ ...base, window_not_after: T })).toBe("window_expired"));
  test("expect_kek must be boolean", () => expect(validateWindow({ ...base, expect_kek: "yes" })).toBe("expect_kek"));
  test("bad IPv4", () => expect(validateWindow({ ...base, pinned_ipv4: "300.1.1.1" })).toBe("pinned_ipv4"));
});

describe("validateResetLabel & decideResetLabel (#13895)", () => {
  test("LABEL_SCOPED_ADMIN_OPS includes reset-label", () => {
    expect(LABEL_SCOPED_ADMIN_OPS).toContain("reset-label");
  });

  test("validateResetLabel accepts >= 1 safe integers below MAX_SAFE_INTEGER or null and optional 1..200 non-blank safe reason", () => {
    expect(validateResetLabel({ expect_kek_version: 1 })).toBeNull();
    expect(validateResetLabel({ expect_kek_version: 42, reason: "kek_missing recovery" })).toBeNull();
    expect(validateResetLabel({ expect_kek_version: null, reason: "a".repeat(200) })).toBeNull();
    expect(validateResetLabel({ expect_kek_version: Number.MAX_SAFE_INTEGER - 1 })).toBeNull();
  });

  const badInputs = [
    ["expect_kek_version 0", { expect_kek_version: 0 }, "expect_kek_version"],
    ["expect_kek_version negative", { expect_kek_version: -1 }, "expect_kek_version"],
    ["expect_kek_version float", { expect_kek_version: 1.5 }, "expect_kek_version"],
    ["expect_kek_version string", { expect_kek_version: "1" }, "expect_kek_version"],
    ["expect_kek_version undefined", { expect_kek_version: undefined }, "expect_kek_version"],
    ["expect_kek_version NaN", { expect_kek_version: Number.NaN }, "expect_kek_version"],
    ["expect_kek_version MAX_SAFE_INTEGER (would overflow next_kek_version)", { expect_kek_version: Number.MAX_SAFE_INTEGER }, "expect_kek_version"],
    ["expect_kek_version above MAX_SAFE_INTEGER", { expect_kek_version: Number.MAX_SAFE_INTEGER + 1 }, "expect_kek_version"],
    ["reason empty", { expect_kek_version: 1, reason: "" }, "reason"],
    ["reason spaces-only (pure whitespace, no Cc)", { expect_kek_version: 1, reason: "   " }, "reason"],
    ["reason 201 chars", { expect_kek_version: 1, reason: "a".repeat(201) }, "reason"],
    ["reason non-string", { expect_kek_version: 1, reason: 42 }, "reason"],
    ["reason null", { expect_kek_version: 1, reason: null }, "reason"],
    ["reason newline (Cc)", { expect_kek_version: 1, reason: "line1\nline2" }, "reason"],
    ["reason ESC (Cc)", { expect_kek_version: 1, reason: "bad\x1b[31m" }, "reason"],
    ["reason DEL (Cc)", { expect_kek_version: 1, reason: "bad\x7f" }, "reason"],
    ["reason line separator U+2028 (Zl)", { expect_kek_version: 1, reason: "bad\u2028text" }, "reason"],
    ["reason paragraph separator U+2029 (Zp)", { expect_kek_version: 1, reason: "bad\u2029text" }, "reason"],
    ["reason bidi override U+202E (Cf)", { expect_kek_version: 1, reason: "bad\u202etext" }, "reason"],
    ["reason lone surrogate (Cs)", { expect_kek_version: 1, reason: "bad\ud800text" }, "reason"],
  ];
  test("validateResetLabel bad-input table is non-empty (anti-vacuity)", () => expect(badInputs.length).toBe(20));
  for (const [name, input, want] of badInputs) {
    test(`validateResetLabel rejects ${name}`, () => {
      expect(validateResetLabel(input)).toBe(want);
    });
  }

  const refusals = [
    ["empty label (meta null, no kek)", { meta: null, hasKekKey: false, expectKekVersion: null }, 409, "no_kek"],
    ["empty label with non-null expectKekVersion still returns no_kek first", { meta: null, hasKekKey: false, expectKekVersion: 1 }, 409, "no_kek"],
    ["already reset label (has_kek false, no kek)", { meta: { has_kek: false, kek_version: null, next_kek_version: 2 }, hasKekKey: false, expectKekVersion: null }, 409, "no_kek"],
    ["version mismatch (v2 vs expect 1)", { meta: { has_kek: true, kek_version: 2 }, hasKekKey: true, expectKekVersion: 1 }, 409, "kek_version_mismatch"],
    ["version mismatch (v1 vs expect null)", { meta: { has_kek: true, kek_version: 1 }, hasKekKey: true, expectKekVersion: null }, 409, "kek_version_mismatch"],
    ["orphan kek with non-null expectKekVersion", { meta: null, hasKekKey: true, expectKekVersion: 1 }, 409, "kek_version_mismatch"],
    ["corrupt meta kek_version (0) with non-null expectKekVersion", { meta: { has_kek: true, kek_version: 0 }, hasKekKey: true, expectKekVersion: 1 }, 409, "kek_version_mismatch"],
    ["corrupt meta kek_version (MAX_SAFE_INTEGER) with non-null expectKekVersion", { meta: { has_kek: true, kek_version: Number.MAX_SAFE_INTEGER }, hasKekKey: true, expectKekVersion: Number.MAX_SAFE_INTEGER }, 409, "kek_version_mismatch"],
  ];
  test("decideResetLabel refusal table is non-empty (anti-vacuity)", () => expect(refusals.length).toBe(8));
  for (const [name, input, status, reason] of refusals) {
    test(`decideResetLabel refuses ${name}`, () => {
      const d = decideResetLabel(input);
      expect([d.decision, d.status, d.reason]).toEqual(["refuse", status, reason]);
    });
  }

  test("decideResetLabel allows normal v1->2, v2->3, kek_missing, orphan kek, and non-regressing next_kek_version", () => {
    expect(decideResetLabel({ meta: { has_kek: true, kek_version: 1 }, hasKekKey: true, expectKekVersion: 1 })).toEqual({
      decision: "allow",
      previous_kek_version: 1,
      next_kek_version: 2,
    });
    expect(decideResetLabel({ meta: { has_kek: true, kek_version: 2 }, hasKekKey: true, expectKekVersion: 2 })).toEqual({
      decision: "allow",
      previous_kek_version: 2,
      next_kek_version: 3,
    });
    expect(decideResetLabel({ meta: { has_kek: true, kek_version: 1 }, hasKekKey: false, expectKekVersion: 1 })).toEqual({
      decision: "allow",
      previous_kek_version: 1,
      next_kek_version: 2,
    });
    expect(decideResetLabel({ meta: null, hasKekKey: true, expectKekVersion: null })).toEqual({
      decision: "allow",
      previous_kek_version: null,
      next_kek_version: 2,
    });
    expect(decideResetLabel({ meta: { has_kek: true, kek_version: null, next_kek_version: 5 }, hasKekKey: true, expectKekVersion: null })).toEqual({
      decision: "allow",
      previous_kek_version: null,
      next_kek_version: 5,
    });
    expect(decideResetLabel({ meta: { has_kek: true, kek_version: Number.MAX_SAFE_INTEGER }, hasKekKey: true, expectKekVersion: null })).toEqual({
      decision: "allow",
      previous_kek_version: null,
      next_kek_version: 2,
    });
  });
});

describe("shapes", () => {
  test("isIPv4", () => {
    expect(isIPv4("203.0.113.7")).toBe(true);
    for (const s of ["256.0.0.1", "1.2.3", "01.2.3.4", "2001:db8::1", "", null, "1.2.3.4 "]) expect(isIPv4(s)).toBe(false);
  });
  test("labels cannot collide with the control instance", () => {
    expect(LABEL_RE.test("prd")).toBe(true);
    expect(LABEL_RE.test("rehearsal-1")).toBe(true);
    for (const s of ["_control", "", "PRD", "a".repeat(33), "a/b", "-x"]) expect(LABEL_RE.test(s)).toBe(false);
  });
});
