// #11637 PR-3b1, CTO R1: the core's git-protocol replies on the two git POST legs. pkt-line lengths count bytes, frames are
// split at the band size the push asked for, `ng` reasons are short ASCII with no LF, only parsed ref names are echoed, and
// receive-pack never carries a bare `ERR`. Read back with the test-side decoder (`git-client-decode.ts`), which
// `git-reply-real-git.test.ts` holds to real git. Synthesized data only.
import { describe, expect, it } from "vitest";

import {
  GIT_RECEIVE_PACK_RESULT,
  GIT_UPLOAD_PACK_RESULT,
  gitRefReason,
  pktLine,
  receivePackReply,
  uploadPackReply,
} from "@/server/credential-broker/git-reply";
import { VEND_PUSH_MAX_UPDATES, VEND_REF_MAX_BYTES } from "@/server/approval/canonical";
import { VEND_REASONS, type VendReason } from "@/server/credential-broker/vend-audit-keys";

import { gitShows } from "./git-client-decode";

const HUNG_UP = "fatal: the remote end hung up unexpectedly";
const TEXT = "The Owner's GitHub access was not used for this push. Such as `npm install github:…`.";
const CAPS_64K = ["report-status", "side-band-64k", "object-format=sha1"];
const CAPS_SB = ["report-status", "side-band", "object-format=sha1"];
const WHY = "waiting for the workspace Owner's approval";
/** The pending reason: its `ng` line reads WHY (S6: the reply derives the short reason from the reason alone). */
const PENDING: VendReason = "pending";

/** Every pkt-line of a body up to and including the first flush: [declared length, payload]. */
function pkts(body: Uint8Array): Array<[number, Buffer]> {
  const b = Buffer.from(body);
  const out: Array<[number, Buffer]> = [];
  let off = 0;
  while (off < b.length) {
    const len = Number.parseInt(b.subarray(off, off + 4).toString("latin1"), 16);
    out.push([len, b.subarray(off + 4, off + Math.max(len, 4))]);
    if (len === 0) break;
    off += len;
  }
  return out;
}

describe("pktLine", () => {
  it("counts bytes, not characters", () => {
    const p = pktLine(new Uint8Array(Buffer.from("…\n", "utf8")));
    expect(Buffer.from(p).toString("latin1", 0, 4)).toBe("0008");
    expect(p.length).toBe(8);
  });

  it("refuses a payload over one pkt-line (65516 bytes)", () => {
    expect(pktLine(new Uint8Array(65516)).length).toBe(65520);
    expect(() => pktLine(new Uint8Array(65517))).toThrow();
  });
});

describe("receivePackReply", () => {
  it("side-band-64k and report-status: the text on band 2, then `unpack ok` and one `ng` per parsed ref on band 1", () => {
    const r = receivePackReply(TEXT, PENDING, { capabilities: CAPS_64K, refs: ["refs/heads/feature", "refs/heads/main"] });
    expect(r).not.toBeNull();
    expect(r?.status).toBe(200);
    expect(r?.contentType).toBe(GIT_RECEIVE_PACK_RESULT);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([
      `remote: ${TEXT}`,
      `! [remote rejected] refs/heads/feature (${WHY})`,
      `! [remote rejected] refs/heads/main (${WHY})`,
    ]);
    const frames = pkts(r!.body);
    expect(frames.at(-1)?.[0]).toBe(0);
    for (const [len, payload] of frames.slice(0, -1)) {
      expect(len).toBeLessThanOrEqual(65520);
      expect([1, 2]).toContain(payload[0]);
    }
  });

  it("side-band (1000-byte packets): a long text and a long report are split into frames git joins back", () => {
    const long = `${"Long text … ".repeat(200)}end.`;
    const refs = Array.from({ length: 100 }, (_, i) => `refs/heads/${"b".repeat(200)}${i}`);
    const r = receivePackReply(long, PENDING, { capabilities: CAPS_SB, refs });
    for (const [len] of pkts(r!.body).slice(0, -1)) expect(len).toBeLessThanOrEqual(1000);
    expect(pkts(r!.body).length).toBeGreaterThan(30);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${long}`, ...refs.map((ref) => `! [remote rejected] ${ref} (${WHY})`)]);
  });

  // CTO T2 (amends R1): report-status without side-band is a plain report-status reply (no band byte, no deck text); side-band
  // without report-status, or neither, is null (the caller's 403): a 200 there makes git advance the tracking ref (measured).
  it.each([["report-status"], ["report-status-v2"]])("%s without side-band: exactly `unpack ok`, one `ng` per ref and a flush, no band byte", (cap) => {
    const r = receivePackReply(TEXT, PENDING, { capabilities: [cap, "object-format=sha1"], refs: ["refs/heads/feature", "refs/heads/main"] });
    expect(r).toMatchObject({ status: 200, contentType: GIT_RECEIVE_PACK_RESULT });
    const want = Buffer.concat([
      Buffer.from(pktLine(Buffer.from("unpack ok\n"))),
      Buffer.from(pktLine(Buffer.from(`ng refs/heads/feature ${WHY}\n`))),
      Buffer.from(pktLine(Buffer.from(`ng refs/heads/main ${WHY}\n`))),
      Buffer.from("0000"),
    ]);
    expect(Buffer.from(r!.body).equals(want)).toBe(true);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body, { sideBand: false })).toEqual([
      `! [remote rejected] refs/heads/feature (${WHY})`,
      `! [remote rejected] refs/heads/main (${WHY})`,
    ]);
  });

  it("side-band without report-status: null (the 403; band 3 would advance the tracking ref)", () => {
    expect(receivePackReply(TEXT, PENDING, { capabilities: ["side-band-64k"], refs: ["refs/heads/main"] })).toBeNull();
    expect(receivePackReply(TEXT, PENDING, { capabilities: ["side-band", "object-format=sha1"], refs: ["refs/heads/main"] })).toBeNull();
  });

  it("neither side-band nor report-status: null", () => {
    expect(receivePackReply(TEXT, PENDING, { capabilities: ["object-format=sha1"], refs: ["refs/heads/main"] })).toBeNull();
  });

  // CTO T4: more than VEND_PUSH_MAX_UPDATES refs is one band-3 message, never one `ng` per ref.
  it("a 101-ref push (side-band, report-status): one band-3 frame, no `ng` line, under 1 KiB; 100 refs still lists 100 `ng` lines", () => {
    expect(VEND_PUSH_MAX_UPDATES).toBe(100);
    const refs = (n: number) => Array.from({ length: n }, (_, i) => `refs/heads/${"b".repeat(200)}${i}`);
    const over = receivePackReply(TEXT, "invalid-action", { capabilities: CAPS_64K, refs: refs(101) });
    const frames = pkts(over!.body);
    expect(frames.filter(([len]) => len !== 0).map(([, p]) => p[0])).toEqual([3]);
    expect(Buffer.from(over!.body).toString("latin1")).not.toContain("ng ");
    expect(over!.body.length).toBeLessThan(1024);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, over!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
    const at = receivePackReply(TEXT, "invalid-action", { capabilities: CAPS_64K, refs: refs(100) });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, at!.body).filter((l) => l.startsWith("! [remote rejected] "))).toHaveLength(100);
    // Without side-band, past the bound: null (the 403).
    expect(receivePackReply(TEXT, "invalid-action", { capabilities: ["report-status"], refs: refs(101) })).toBeNull();
  });

  // testdesign F5: the 255-byte bound receive-pack.ts accepts is echoed; one byte more is not.
  it("a ref of exactly 255 bytes is echoed; 256 bytes is not (band 3)", () => {
    expect(VEND_REF_MAX_BYTES).toBe(255);
    const at = `refs/heads/${"x".repeat(255 - "refs/heads/".length)}`;
    const over = `${at}y`;
    expect([at.length, over.length]).toEqual([255, 256]);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, receivePackReply(TEXT, PENDING, { capabilities: CAPS_64K, refs: [at] })!.body)).toEqual([
      `remote: ${TEXT}`,
      `! [remote rejected] ${at} (${WHY})`,
    ]);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, receivePackReply(TEXT, PENDING, { capabilities: CAPS_64K, refs: [over] })!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
  });

  // security FR-S5: the text is one line on the wire: every C0 and C1 control, DEL and the two Unicode line separators are
  // replaced, so no agent-facing text can start a second `remote:` line or carry a terminal escape.
  it("the text loses every C0 / C1 control, DEL, U+2028 and U+2029 (each becomes a space)", () => {
    const controls = [...Array.from({ length: 0x20 }, (_, i) => i), 0x7f, ...Array.from({ length: 0x20 }, (_, i) => 0x80 + i), 0x2028, 0x2029];
    const dirty = controls.map((c) => `a${String.fromCharCode(c)}`).join("") + "z";
    const want = `${"a ".repeat(controls.length)}z`.replace(/ +/g, " ");
    for (const r of [receivePackReply(dirty, PENDING, { capabilities: CAPS_64K, refs: ["refs/heads/main"] })!, receivePackReply(dirty, PENDING, null)!, uploadPackReply(dirty)]) {
      const shown = gitShows(r.contentType, r.body)[0].replace(/^(remote: |fatal: remote error: )/, "");
      expect(shown.replace(/ +/g, " ")).toBe(want);
      // eslint-disable-next-line no-control-regex -- intentional: asserts no control character reaches the agent's terminal
      expect(shown).not.toMatch(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/);
    }
  });

  it("report-status-v2 reads as report-status", () => {
    const r = receivePackReply(TEXT, PENDING, { capabilities: ["report-status-v2", "side-band-64k"], refs: ["refs/heads/main"] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, `! [remote rejected] refs/heads/main (${WHY})`]);
  });

  it("nothing parsed, or no ref update: band 3 at git's default frame size", () => {
    for (const push of [null, { capabilities: CAPS_64K, refs: [] }]) {
      const r = receivePackReply(TEXT, PENDING, push);
      expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
      expect(pkts(r!.body)[0][1][0]).toBe(3);
    }
  });

  it.each([
    ["a space", "refs/heads/a b"],
    ["a LF", "refs/heads/a\nng refs/heads/evil x"],
    ["a non-ASCII byte", "refs/heads/é"],
    ["no refs/ prefix", "heads/main"],
    ["more than 255 bytes", `refs/heads/${"x".repeat(250)}`],
  ])("a ref name with %s is never echoed: band 3", (_n, ref) => {
    const r = receivePackReply(TEXT, PENDING, { capabilities: CAPS_64K, refs: ["refs/heads/main", ref] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
    expect(Buffer.from(r!.body).toString("latin1")).not.toContain("ng ");
  });

  it("never a bare ERR packet on receive-pack (git reports `bad band #69`)", () => {
    for (const push of [null, { capabilities: CAPS_64K, refs: ["refs/heads/main"] }, { capabilities: ["side-band", "report-status"], refs: ["refs/heads/a b"] }]) {
      for (const [len, payload] of pkts(receivePackReply(TEXT, PENDING, push)!.body)) if (len !== 0) expect([1, 2, 3]).toContain(payload[0]);
    }
  });
});

describe("gitRefReason (simplicity S6: the reason alone decides it)", () => {
  it.each([...VEND_REASONS])("%s: one short printable-ASCII line", (reason) => {
    expect(gitRefReason(reason)).toMatch(/^[\x20-\x7e]{1,80}$/);
  });

  it("pending and no-approval read as waiting for the Owner; a refusal names its reason", () => {
    expect(gitRefReason("no-approval")).toBe(WHY);
    expect(gitRefReason("pending")).toBe(WHY);
    expect(gitRefReason("cap")).toBe("refused by Soleur: cap");
  });

  it("the `ng` line of a receive-pack reply is the reason's gitRefReason", () => {
    const r = receivePackReply(TEXT, "cap", { capabilities: CAPS_64K, refs: ["refs/heads/main"] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, "! [remote rejected] refs/heads/main (refused by Soleur: cap)"]);
  });
});

describe("uploadPackReply", () => {
  it("one `ERR <text>` pkt-line, its length in bytes", () => {
    const r = uploadPackReply(TEXT);
    expect(r).toMatchObject({ status: 200, contentType: GIT_UPLOAD_PACK_RESULT });
    expect(gitShows(GIT_UPLOAD_PACK_RESULT, r.body)).toEqual([`fatal: remote error: ${TEXT}`]);
    const [[len]] = pkts(r.body);
    expect(len).toBe(r.body.length);
    expect(len).toBe(4 + Buffer.byteLength(`ERR ${TEXT}\n`, "utf8"));
  });
});
