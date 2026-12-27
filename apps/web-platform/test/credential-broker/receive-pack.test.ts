// #11637 PR-3b1 (plan item 5; table rows 9, 22, 44): the pure receive-pack request parser. Synthesized bodies only.
import { describe, expect, it } from "vitest";

import {
  canonicalizeVendAction,
  COMMIT_SHA_RE,
  isZeroCommitSha,
  VEND_PUSH_MAX_OPTIONS,
  VEND_PUSH_MAX_UPDATES,
  VEND_PUSH_OPTION_MAX_BYTES,
  VEND_REF_MAX_BYTES,
} from "@/server/approval/canonical";
import { parseReceivePackRequest, readPktLine } from "@/server/credential-broker/receive-pack";
import { buildPack, chain, DEFAULT_CAPS, FLUSH, pkt, receivePackBody, ZERO } from "./git-pack-fixture";

const A = "a".repeat(40);
const B = "b".repeat(40);
const C = "c".repeat(40);
const EMPTY_PACK = buildPack([]);

const errorOf = (body: Buffer) => {
  const r = parseReceivePackRequest(body);
  return r.ok ? null : r.error;
};

describe("readPktLine", () => {
  it("reads a data line, a flush, and refuses uppercase, non-hex, reserved and over-long lengths", () => {
    const buf = Buffer.concat([pkt("hello"), FLUSH]);
    const first = readPktLine(buf, 0);
    expect(first.ok && first.line.kind === "data" && Buffer.from(first.line.payload).toString("latin1")).toBe("hello");
    expect(first.ok && first.next).toBe(9);
    const second = readPktLine(buf, 9);
    expect(second.ok && second.line.kind).toBe("flush");
    for (const bad of ["000A", "00x9", "0001", "0002", "0003", "0004", "fff1", " 009", "+009"]) {
      const r = readPktLine(Buffer.from(`${bad}abcdefghij`, "latin1"), 0);
      expect(r.ok, bad).toBe(false);
    }
    expect(readPktLine(Buffer.from("00", "latin1"), 0)).toEqual({ ok: false, error: "truncated" });
    expect(readPktLine(Buffer.from("0009abc", "latin1"), 0)).toEqual({ ok: false, error: "truncated" });
  });
});

describe("parseReceivePackRequest", () => {
  it("parses a one-update push: update, capabilities as sent, pack bytes, sha1 format", () => {
    const { oids, objects } = chain(A, 1);
    const pack = buildPack(objects);
    const r = parseReceivePackRequest(receivePackBody({ updates: [{ old: A, new: oids[0], ref: "refs/heads/main" }], pack }));
    expect(r.ok).toBe(true);
    if (!r.ok) return;
    expect(r.request.updates).toEqual([{ old: A, new: oids[0], ref: "refs/heads/main" }]);
    expect(r.request.capabilities).toEqual(DEFAULT_CAPS);
    expect(r.request.pushOptions).toEqual([]);
    expect(r.request.shallow).toEqual([]);
    expect(r.request.objectFormat).toBe("sha1");
    expect(Buffer.from(r.request.pack!).equals(pack)).toBe(true);
  });

  it("a bare flush is zero updates and no pack (the discovery probe shape, AC-L7); a flush plus one byte is refused", () => {
    const r = parseReceivePackRequest(Buffer.from("0000", "latin1"));
    expect(r).toEqual({ ok: true, request: { updates: [], capabilities: [], pushOptions: [], shallow: [], objectFormat: "sha1", pack: null } });
    expect(errorOf(Buffer.from("0000\n", "latin1"))).toBe("trailing-bytes");
    expect(errorOf(Buffer.from("0000P", "latin1"))).toBe("trailing-bytes");
    expect(errorOf(Buffer.alloc(0))).toBe("truncated");
  });

  it("several updates; the capability list only after the first command's NUL; a trailing LF is tolerated", () => {
    const body = Buffer.concat([
      pkt(`${A} ${B} refs/heads/one\0 report-status atomic\n`),
      pkt(`${B} ${C} refs/heads/two\n`),
      pkt(`${C} ${ZERO} refs/heads/three`),
      FLUSH,
      EMPTY_PACK,
    ]);
    const r = parseReceivePackRequest(body);
    expect(r.ok && r.request.updates).toEqual([
      { old: A, new: B, ref: "refs/heads/one" },
      { old: B, new: C, ref: "refs/heads/two" },
      { old: C, new: ZERO, ref: "refs/heads/three" },
    ]);
    expect(r.ok && r.request.capabilities).toEqual(["report-status", "atomic"]);
    // A NUL on a later command is refused.
    expect(errorOf(Buffer.concat([pkt(`${A} ${B} refs/heads/one\0 report-status`), pkt(`${B} ${C} refs/heads/two\0 x`), FLUSH, EMPTY_PACK]))).toBe("command");
  });

  it("push options follow the first flush only when push-options was negotiated (bare or =value)", () => {
    for (const cap of ["push-options", "push-options=1"]) {
      const body = receivePackBody({ updates: [{ old: A, new: B, ref: "refs/heads/main" }], capabilities: ["report-status", cap], pushOptions: ["ci.skip", "fast_forward=yes"], pack: EMPTY_PACK });
      const r = parseReceivePackRequest(body);
      expect(r.ok && r.request.pushOptions, cap).toEqual(["ci.skip", "fast_forward=yes"]);
      expect(r.ok && r.request.pack && Buffer.from(r.request.pack).equals(EMPTY_PACK)).toBe(true);
    }
    // Without the capability the same lines are not options: they are not a pack either.
    const noCap = receivePackBody({ updates: [{ old: A, new: B, ref: "refs/heads/main" }], capabilities: ["report-status"], pushOptions: ["ci.skip"], pack: EMPTY_PACK });
    expect(errorOf(noCap)).toBe("pack-header");
    // Options section with no closing flush.
    const unclosed = Buffer.concat([pkt(`${A} ${B} refs/heads/main\0 push-options`), FLUSH, pkt("ci.skip")]);
    expect(errorOf(unclosed)).toBe("truncated");
  });

  it("refuses a push-cert section, wherever it starts", () => {
    const cert = Buffer.concat([pkt("push-cert\0 report-status\n"), pkt("certificate version 0.1\n"), pkt("push-cert-end\n"), FLUSH, EMPTY_PACK]);
    expect(errorOf(cert)).toBe("push-cert");
    const afterShallow = Buffer.concat([pkt(`shallow ${A}`), pkt("push-cert\n"), FLUSH]);
    expect(errorOf(afterShallow)).toBe("push-cert");
  });

  it("refuses uppercase or malformed pkt-line hex in the command section (row 44)", () => {
    const line = `${A} ${B} refs/heads/main\0 report-status atomic`; // 123 bytes: length 007b has a hex letter
    const good = pkt(line);
    const upper = Buffer.concat([Buffer.from(good.subarray(0, 4).toString("latin1").toUpperCase(), "latin1"), good.subarray(4)]);
    // Make sure the length actually has a hex letter to uppercase.
    expect(good.subarray(0, 4).toString("latin1")).toMatch(/[a-f]/);
    expect(errorOf(Buffer.concat([upper, FLUSH, EMPTY_PACK]))).toBe("pkt-length");
    expect(errorOf(Buffer.concat([Buffer.from("00zz", "latin1"), good.subarray(4), FLUSH]))).toBe("pkt-length");
    expect(errorOf(Buffer.concat([good, Buffer.from("0001", "latin1"), FLUSH]))).toBe("pkt-length");
    expect(errorOf(Buffer.concat([good, Buffer.from("0004", "latin1"), FLUSH]))).toBe("pkt-length");
  });

  it("refuses malformed commands: uppercase or short oids, a ref outside refs/, controls, a wrong-length oid for the format", () => {
    const one = (l: string) => errorOf(Buffer.concat([pkt(l), FLUSH, EMPTY_PACK]));
    expect(one(`${A.toUpperCase()} ${B} refs/heads/main\0 report-status`)).toBe("command");
    expect(one(`${A.slice(1)} ${B} refs/heads/main\0 report-status`)).toBe("command");
    expect(one(`${A} ${B} heads/main\0 report-status`)).toBe("command");
    expect(one(`${A} ${B} refs/heads/ma in\0 report-status`)).toBe("command");
    expect(one(`${A} ${B} refs/heads/m\tain\0 report-status`)).toBe("command");
    expect(one(`${A}  ${B} refs/heads/main\0 report-status`)).toBe("command");
    expect(one(`${A} ${B} refs/heads/main\0 report-status object-format=sha256`)).toBe("command");
    expect(one(`${A} ${B} refs/heads/m\x80ain\0 report-status`)).toBe("command");
  });

  it("reads sha256 object format from the capability list", () => {
    const a = "a".repeat(64);
    const b = "b".repeat(64);
    const r = parseReceivePackRequest(Buffer.concat([pkt(`${a} ${b} refs/heads/main\0 report-status object-format=sha256`), FLUSH, buildPack([], { algo: "sha256" })]));
    expect(r.ok && r.request.objectFormat).toBe("sha256");
    expect(errorOf(Buffer.concat([pkt(`${A} ${B} refs/heads/main\0 object-format=md5`), FLUSH, EMPTY_PACK]))).toBe("object-format");
    expect(errorOf(Buffer.concat([pkt(`${A} ${B} refs/heads/main\0 object-format=sha1 object-format=sha256`), FLUSH, EMPTY_PACK]))).toBe("object-format");
  });

  it("collects shallow lines sent before the commands (a shallow clone's push) and checks their oid format", () => {
    const r = parseReceivePackRequest(receivePackBody({ shallow: [C], updates: [{ old: A, new: B, ref: "refs/heads/main" }], pack: EMPTY_PACK }));
    expect(r.ok && r.request.shallow).toEqual([C]);
    expect(errorOf(receivePackBody({ shallow: [C.toUpperCase()], updates: [{ old: A, new: B, ref: "refs/heads/main" }], pack: EMPTY_PACK }))).toBe("command");
    expect(errorOf(Buffer.concat([pkt(`${A} ${B} refs/heads/main\0 report-status`), pkt(`shallow ${C}`), FLUSH, EMPTY_PACK]))).toBe("command");
    // Shallow lines and then no command at all.
    expect(errorOf(Buffer.concat([pkt(`shallow ${C}`), FLUSH]))).toBe("command");
  });

  it("a pack is required when any update is not a delete, and refused when every update is a delete", () => {
    expect(errorOf(receivePackBody({ updates: [{ old: A, new: B, ref: "refs/heads/main" }], pack: null }))).toBe("pack-missing");
    const del = receivePackBody({ updates: [{ old: A, new: ZERO, ref: "refs/heads/gone" }], pack: null });
    const r = parseReceivePackRequest(del);
    expect(r.ok && r.request.pack).toBe(null);
    expect(errorOf(receivePackBody({ updates: [{ old: A, new: ZERO, ref: "refs/heads/gone" }], pack: EMPTY_PACK }))).toBe("trailing-bytes");
  });

  it("checks only the pack header: magic and version 2 or 3; the body of the pack is fast-forward.ts's", () => {
    const upd = [{ old: A, new: B, ref: "refs/heads/main" }];
    expect(errorOf(receivePackBody({ updates: upd, pack: Buffer.from("PAC", "latin1") }))).toBe("pack-header");
    expect(errorOf(receivePackBody({ updates: upd, pack: Buffer.from("KCAP\0\0\0\x02\0\0\0\0", "latin1") }))).toBe("pack-header");
    expect(errorOf(receivePackBody({ updates: upd, pack: buildPack([], { version: 4 }) }))).toBe("pack-header");
    const v3 = parseReceivePackRequest(receivePackBody({ updates: upd, pack: buildPack([], { version: 3 }) }));
    expect(v3.ok).toBe(true);
  });

  it("refuses a command section without its closing flush", () => {
    expect(errorOf(pkt(`${A} ${B} refs/heads/main\0 report-status`))).toBe("truncated");
  });
});

// Moved from classify.test.ts when classify.ts dropped its own parser (F101): receive-pack.ts is the only one.
describe("parseReceivePackRequest: cases moved from classify.test.ts (F101)", () => {
  const SHA = (c: string) => c.repeat(40);
  const PACK = Buffer.from("PACK\x00\x00\x00\x02\x00\x00\x00\x00synthesized", "latin1");

  it("collects shallow lines before the first command and keeps the pack bytes", () => {
    const body = Buffer.concat([pkt(`shallow ${SHA("c")}\n`), pkt(`${SHA("a")} ${SHA("b")} refs/heads/x\0report-status\n`), FLUSH, PACK]);
    const r = parseReceivePackRequest(body);
    expect(r.ok).toBe(true);
    if (!r.ok) return;
    const { pack, ...rest } = r.request;
    expect(rest).toEqual({
      updates: [{ ref: "refs/heads/x", old: SHA("a"), new: SHA("b") }],
      capabilities: ["report-status"],
      pushOptions: [],
      shallow: [SHA("c")],
      objectFormat: "sha1",
    });
    expect(pack !== null && Buffer.from(pack).equals(PACK)).toBe(true);
  });

  it("a delete-only push has no pack: null, not empty", () => {
    const body = Buffer.concat([pkt(`${SHA("a")} ${SHA("0")} refs/heads/x\0report-status delete-refs\n`), FLUSH]);
    const r = parseReceivePackRequest(body);
    expect(r.ok).toBe(true);
    expect(r.ok && r.request.updates).toEqual([{ ref: "refs/heads/x", old: SHA("a"), new: SHA("0") }]);
    expect(r.ok && r.request.pack).toBeNull();
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Review of #13848 (pattern F-p9, F-p1): the push-option and ref limits are canonical.ts's, and the oid predicates agree with
// canonical.ts's `COMMIT_SHA_RE` and `isZeroCommitSha` (the shapes the action hash is built from).
// ---------------------------------------------------------------------------------------------------------------------------

describe("push options and refs are bounded exactly as canonical.ts bounds them (F-p9)", () => {
  const withOptions = (pushOptions: string[]) =>
    receivePackBody({ updates: [{ old: A, new: B, ref: "refs/heads/main" }], capabilities: ["report-status", "push-options"], pushOptions, pack: EMPTY_PACK });

  it("the limits are canonical.ts's, and canonical.ts's push schema enforces exactly them", () => {
    expect([VEND_PUSH_MAX_UPDATES, VEND_PUSH_MAX_OPTIONS, VEND_PUSH_OPTION_MAX_BYTES, VEND_REF_MAX_BYTES]).toEqual([100, 16, 256, 255]);
    const action = (o: { updates?: number; options?: string[]; ref?: string }) => () =>
      canonicalizeVendAction("git-push", "github.com", {
        repository: "acme/widgets",
        updates: Array.from({ length: o.updates ?? 1 }, (_, i) => ({ ref: o.ref ?? `refs/heads/b${i}`, old: A, new: B, fast_forward: "yes" })),
        capabilities: ["report-status"],
        push_options: o.options ?? [],
      });
    const refOf = (n: number) => `refs/heads/${"r".repeat(n - "refs/heads/".length)}`;
    expect(action({ updates: VEND_PUSH_MAX_UPDATES })).not.toThrow();
    expect(action({ updates: VEND_PUSH_MAX_UPDATES + 1 })).toThrow();
    expect(action({ options: Array.from({ length: VEND_PUSH_MAX_OPTIONS }, (_, i) => `o${i}`) })).not.toThrow();
    expect(action({ options: Array.from({ length: VEND_PUSH_MAX_OPTIONS + 1 }, (_, i) => `o${i}`) })).toThrow();
    expect(action({ options: ["o".repeat(VEND_PUSH_OPTION_MAX_BYTES)] })).not.toThrow();
    expect(action({ options: ["o".repeat(VEND_PUSH_OPTION_MAX_BYTES + 1)] })).toThrow();
    expect(action({ ref: refOf(VEND_REF_MAX_BYTES) })).not.toThrow();
    expect(action({ ref: refOf(VEND_REF_MAX_BYTES + 1) })).toThrow();
  });

  it("a push option with a space is refused (printable means no space)", () => {
    expect(errorOf(withOptions(["note with space"]))).toBe("push-options");
    expect(errorOf(withOptions([" ci.skip"]))).toBe("push-options");
  });

  it(`at most ${16} push options; ${17} is refused`, () => {
    const opts = (n: number) => Array.from({ length: n }, (_, i) => `o${i}`);
    expect(parseReceivePackRequest(withOptions(opts(VEND_PUSH_MAX_OPTIONS))).ok).toBe(true);
    expect(errorOf(withOptions(opts(VEND_PUSH_MAX_OPTIONS + 1)))).toBe("push-options");
  });

  it("a push option of the canonical maximum length parses; one byte more is refused", () => {
    expect(parseReceivePackRequest(withOptions(["o".repeat(VEND_PUSH_OPTION_MAX_BYTES)])).ok).toBe(true);
    expect(errorOf(withOptions(["o".repeat(VEND_PUSH_OPTION_MAX_BYTES + 1)]))).toBe("push-options");
  });

  it("a ref of the canonical maximum length parses; one byte more is refused", () => {
    const ref = (n: number) => `refs/heads/${"r".repeat(n - "refs/heads/".length)}`;
    const body = (r: string) => receivePackBody({ updates: [{ old: A, new: B, ref: r }], pack: EMPTY_PACK });
    expect(parseReceivePackRequest(body(ref(VEND_REF_MAX_BYTES))).ok).toBe(true);
    expect(errorOf(body(ref(VEND_REF_MAX_BYTES + 1)))).toBe("command");
  });
});

describe("the oid predicates agree with canonical.ts (F-p1)", () => {
  const CANDIDATES = [
    "0".repeat(40),
    "0".repeat(64),
    "0".repeat(39),
    "0".repeat(41),
    "0".repeat(63),
    `00a${"0".repeat(37)}`,
    `1${"0".repeat(39)}`,
    "a".repeat(40),
    "A".repeat(40),
    "a".repeat(64),
    `${"a".repeat(39)}g`,
    "",
  ];

  it.each(CANDIDATES)("an update's old oid %j parses iff COMMIT_SHA_RE accepts it (sha1 format: 40 hex)", (oid) => {
    const body = receivePackBody({ updates: [{ old: oid, new: B, ref: "refs/heads/main" }], pack: EMPTY_PACK });
    expect(parseReceivePackRequest(body).ok).toBe(COMMIT_SHA_RE.test(oid) && oid.length === 40);
  });

  it.each(CANDIDATES.filter((c) => COMMIT_SHA_RE.test(c) && c.length === 40))("a new oid %j needs no pack iff isZeroCommitSha (a delete)", (oid) => {
    const noPack = receivePackBody({ updates: [{ old: A, new: oid, ref: "refs/heads/main" }] });
    expect(parseReceivePackRequest(noPack).ok).toBe(isZeroCommitSha(oid));
  });
});
