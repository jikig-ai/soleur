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
import { VEND_REASONS } from "@/server/credential-broker/vend-audit-keys";

import { gitShows } from "./git-client-decode";

const HUNG_UP = "fatal: the remote end hung up unexpectedly";
const TEXT = "The Owner's GitHub access was not used for this push. Such as `npm install github:…`.";
const CAPS_64K = ["report-status", "side-band-64k", "object-format=sha1"];
const CAPS_SB = ["report-status", "side-band", "object-format=sha1"];
const WHY = "waiting for the workspace Owner's approval";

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
    const r = receivePackReply(TEXT, WHY, { capabilities: CAPS_64K, refs: ["refs/heads/feature", "refs/heads/main"] });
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
    const r = receivePackReply(long, WHY, { capabilities: CAPS_SB, refs });
    for (const [len] of pkts(r!.body).slice(0, -1)) expect(len).toBeLessThanOrEqual(1000);
    expect(pkts(r!.body).length).toBeGreaterThan(30);
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${long}`, ...refs.map((ref) => `! [remote rejected] ${ref} (${WHY})`)]);
  });

  it("parsed capabilities without side-band: null (the caller keeps the 403 text reply)", () => {
    expect(receivePackReply(TEXT, WHY, { capabilities: ["report-status", "object-format=sha1"], refs: ["refs/heads/main"] })).toBeNull();
    expect(receivePackReply(TEXT, WHY, { capabilities: ["report-status-v2"], refs: ["refs/heads/main"] })).toBeNull();
  });

  it("side-band without report-status: band 3, no `ng` line", () => {
    const r = receivePackReply(TEXT, WHY, { capabilities: ["side-band-64k"], refs: ["refs/heads/main"] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
    expect(Buffer.from(r!.body).toString("latin1")).not.toContain("ng refs/");
  });

  it("report-status-v2 reads as report-status", () => {
    const r = receivePackReply(TEXT, WHY, { capabilities: ["report-status-v2", "side-band-64k"], refs: ["refs/heads/main"] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, `! [remote rejected] refs/heads/main (${WHY})`]);
  });

  it("nothing parsed, or no ref update: band 3 at git's default frame size", () => {
    for (const push of [null, { capabilities: CAPS_64K, refs: [] }]) {
      const r = receivePackReply(TEXT, WHY, push);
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
    const r = receivePackReply(TEXT, WHY, { capabilities: CAPS_64K, refs: ["refs/heads/main", ref] });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r!.body)).toEqual([`remote: ${TEXT}`, HUNG_UP]);
    expect(Buffer.from(r!.body).toString("latin1")).not.toContain("ng ");
  });

  it("never a bare ERR packet on receive-pack (git reports `bad band #69`)", () => {
    for (const push of [null, { capabilities: CAPS_64K, refs: ["refs/heads/main"] }, { capabilities: ["side-band"], refs: ["refs/heads/main"] }]) {
      for (const [len, payload] of pkts(receivePackReply(TEXT, WHY, push)!.body)) if (len !== 0) expect([1, 2, 3]).toContain(payload[0]);
    }
  });
});

describe("gitRefReason", () => {
  it.each([...VEND_REASONS])("%s: one short printable-ASCII line, for a refusal and a pending reply", (reason) => {
    for (const outcome of ["deny", "pending"] as const) {
      const why = gitRefReason(outcome, reason);
      expect(why).toMatch(/^[\x20-\x7e]{1,80}$/);
    }
  });

  it("pending reads as waiting for the Owner; a refusal names its reason", () => {
    expect(gitRefReason("pending", "no-approval")).toBe(WHY);
    expect(gitRefReason("pending", "pending")).toBe(WHY);
    expect(gitRefReason("deny", "cap")).toBe("refused by Soleur: cap");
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
