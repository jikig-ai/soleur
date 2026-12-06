import { describe, expect, test } from "bun:test";
import { decideRelease, decideEnroll, decideAdmin, validateWindow, isIPv4, LABEL_RE } from "../src/policy.js";

const enrolled = {
  host_pub: "pub",
  has_kek: true,
  pinned_ipv4: "203.0.113.7",
  last_counter: 5,
  last_body_sha: "h",
  has_last_response: true,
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
    ["equal counter, no cached response", { counter: 5, bodySha: "h", meta: { ...enrolled, has_last_response: false } }, 409, "counter", "clone_evidence"],
    ["locked", { control: { global_lock: { at: 1, by_key: "lock", reason: "x" } } }, 423, "locked", "refusal"],
    ["_control unreachable (mutation 8)", { control: { error: true } }, 503, "control_unreachable", "control_unreachable"],
    ["_control missing", { control: undefined }, 503, "control_unreachable", "control_unreachable"],
  ];
  test("table is non-empty (anti-vacuity)", () => expect(cases.length).toBe(13));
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
  const win = { not_after: T + 600, expect_kek: false, pinned_ipv4: "203.0.113.7", nonce: "n" };
  const base = { window: win, now: T, sourceIp: "203.0.113.7", sigOk: true, counter: 0, hasKek: false };
  const cases = [
    ["no window", { window: null }, "no_window"],
    ["expired window", { window: { ...win, not_after: T } }, "no_window"],
    ["bad signature", { sigOk: false }, "signature"],
    ["wrong IP", { sourceIp: "198.51.100.1" }, "ip"],
    ["non-zero counter", { counter: 1 }, "counter"],
    ["expect_kek:true with no KEK", { window: { ...win, expect_kek: true } }, "expect_kek"],
    ["expect_kek:false with an existing KEK", { hasKek: true }, "kek_exists"],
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
    expect(decideEnroll({ ...base, hasKek: true, window: { ...win, expect_kek: true } }).decision).toBe("allow");
  });
});

describe("decideAdmin", () => {
  const T = 1_000_000;
  const base = { op: "arm", role: "full", notAfter: T + 300, now: T, nonceSeen: false };
  test("full key may do everything", () => {
    for (const op of ["window", "lock", "arm", "status", "ack-recovery"]) expect(decideAdmin({ ...base, op }).decision).toBe("allow");
  });
  test("lock-only key can lock but cannot arm or anything else", () => {
    expect(decideAdmin({ ...base, op: "lock", role: "lock" }).decision).toBe("allow");
    for (const op of ["arm", "window", "status", "ack-recovery"]) {
      const d = decideAdmin({ ...base, op, role: "lock" });
      expect([d.decision, d.reason]).toEqual(["refuse", "key_role"]);
    }
  });
  test("unsigned", () => expect(decideAdmin({ ...base, role: null }).reason).toBe("signature"));
  test("expired not_after", () => expect(decideAdmin({ ...base, notAfter: T }).reason).toBe("expired"));
  test("not_after more than 10 minutes out", () => expect(decideAdmin({ ...base, notAfter: T + 601 }).reason).toBe("not_after_too_far"));
  test("nonce replay", () => expect(decideAdmin({ ...base, nonceSeen: true }).reason).toBe("nonce_replay"));
});

describe("validateWindow", () => {
  const T = 1_000_000;
  const base = { label: "prd", expect_kek: false, pinned_ipv4: "203.0.113.7", window_not_after: T + 1800, now: T };
  test("valid prd window", () => expect(validateWindow(base)).toBeNull());
  test("prd window without pinned_ipv4 is refused", () => expect(validateWindow({ ...base, pinned_ipv4: null })).toBe("prd_requires_pinned_ipv4"));
  test("rehearsal window may be unpinned", () => expect(validateWindow({ ...base, label: "rehearsal", pinned_ipv4: null })).toBeNull());
  test("longer than 30 minutes", () => expect(validateWindow({ ...base, window_not_after: T + 1801 })).toBe("window_too_long"));
  test("already expired", () => expect(validateWindow({ ...base, window_not_after: T })).toBe("window_expired"));
  test("expect_kek must be boolean", () => expect(validateWindow({ ...base, expect_kek: "yes" })).toBe("expect_kek"));
  test("bad IPv4", () => expect(validateWindow({ ...base, pinned_ipv4: "300.1.1.1" })).toBe("pinned_ipv4"));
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
