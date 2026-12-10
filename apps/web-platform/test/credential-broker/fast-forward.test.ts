// #11637 PR-3b1 (F86, AC-B21): `fast_forward` from the pack alone. A walk of commit parents inside the pack from `new` that
// reaches `old` is "yes"; anything else is "unknown". Synthesized packs only, with real git oids (node:crypto).
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { join } from "node:path";
import { deflateSync } from "node:zlib";
import { describe, expect, it } from "vitest";

import { COMMIT_SHA_RE, isZeroCommitSha } from "@/server/approval/canonical";
import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";
import {
  cacheWholePush,
  computeFastForward,
  FF_MAX_INFLATED_BYTES,
  FF_MAX_PACK_OBJECTS,
  FF_MAX_WALK_COMMITS,
  FF_MAX_WALK_EDGES,
  indexPackCommits,
  packFastForward,
  walkBudget,
} from "@/server/credential-broker/fast-forward";
import { buildPack, chain, commit, objectOid, type PackEntry } from "./git-pack-fixture";

const OLD = "1".repeat(40); // the tip the server already has: never in the pack
const yesOrUnknown = (old: string, neu: string, pack: Buffer | null, limits?: Parameters<typeof computeFastForward>[3]) =>
  computeFastForward(old, neu, pack, limits);

describe("computeFastForward", () => {
  it("a linear push on top of old is yes", () => {
    const { oids, objects } = chain(OLD, 3);
    expect(yesOrUnknown(OLD, oids[2], buildPack(objects))).toBe("yes");
    // Pack order does not matter.
    expect(yesOrUnknown(OLD, oids[2], buildPack([...objects].reverse()))).toBe("yes");
    // A tree and a blob alongside the commits are skipped.
    const withTrees: PackEntry[] = [...objects, { type: "tree", content: Buffer.from("100644 f\0" + "\x11".repeat(20), "latin1") }, { type: "blob", content: Buffer.from("x".repeat(5000)) }];
    expect(yesOrUnknown(OLD, oids[2], buildPack(withTrees))).toBe("yes");
  });

  it("a diverged push (history that does not contain old) is unknown, never no", () => {
    const other = "2".repeat(40);
    const { oids, objects } = chain(other, 2);
    expect(yesOrUnknown(OLD, oids[1], buildPack(objects))).toBe("unknown");
    // A root commit (no parent) is unknown too.
    const root = commit([]);
    expect(yesOrUnknown(OLD, root.oid, buildPack([{ type: "commit", content: root.content }]))).toBe("unknown");
  });

  it("new == old is yes (a zero-length walk)", () => {
    const c = commit([OLD]);
    expect(yesOrUnknown(c.oid, c.oid, buildPack([]))).toBe("yes");
    expect(yesOrUnknown(OLD, OLD, buildPack([]))).toBe("yes");
  });

  it("walks through merge commits: any parent path that reaches old is yes", () => {
    const outside = "3".repeat(40); // a parent the server has; not in the pack
    const side = chain(OLD, 2);
    // Merge with the out-of-pack parent first, so the walk must not stop at the first dead end.
    const merge = commit([outside, side.oids[1]]);
    const top = commit([merge.oid]);
    const objects: PackEntry[] = [{ type: "commit", content: top.content }, { type: "commit", content: merge.content }, ...side.objects];
    expect(yesOrUnknown(OLD, top.oid, buildPack(objects))).toBe("yes");
    // An octopus whose only path to old is its third parent.
    const octo = commit(["4".repeat(40), "5".repeat(40), side.oids[0]]);
    expect(yesOrUnknown(OLD, octo.oid, buildPack([{ type: "commit", content: octo.content }, side.objects[0]]))).toBe("yes");
    // A merge with no path to old is unknown.
    const lost = commit([outside, "6".repeat(40)]);
    expect(yesOrUnknown(OLD, lost.oid, buildPack([{ type: "commit", content: lost.content }]))).toBe("unknown");
  });

  it("a commit on the path that is missing from the pack is unknown", () => {
    const { oids, objects } = chain(OLD, 3);
    expect(yesOrUnknown(OLD, oids[2], buildPack([objects[0], objects[2]]))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[2], buildPack([]))).toBe("unknown");
  });

  it("a deltified commit (OFS_DELTA or REF_DELTA) is not read, so a path through it is unknown", () => {
    const { oids, objects } = chain(OLD, 2);
    const delta = Buffer.from([0x05, 0x05, 0x05, 0x68, 0x65, 0x6c, 0x6c, 0x6f]); // src 5, dst 5, insert "hello": any delta
    // The tip is sent as a delta against a base outside the pack (a thin pack).
    const ref = buildPack([{ type: "ref-delta", baseOid: "7".repeat(40), delta }, objects[0]]);
    expect(yesOrUnknown(OLD, oids[1], ref)).toBe("unknown");
    // The tip is sent as an OFS delta against the first object of the pack.
    const firstLen = buildPack([objects[0]]).length - 12 - 20;
    const ofs = buildPack([objects[0], { type: "ofs-delta", baseOffset: firstLen, delta }]);
    expect(yesOrUnknown(OLD, oids[1], ofs)).toBe("unknown");
    // An OFS delta whose base is not the start of an earlier object (before the pack, or mid-object) makes the whole pack
    // malformed, even though the path itself is intact.
    for (const baseOffset of [999, 1]) {
      const bad = buildPack([...objects, { type: "ofs-delta", baseOffset, delta }]);
      expect(yesOrUnknown(OLD, oids[1], bad), `ofs ${baseOffset}`).toBe("unknown");
    }
  });

  it("a truncated, corrupt or malformed pack is unknown", () => {
    const { oids, objects } = chain(OLD, 2);
    const good = buildPack(objects);
    expect(yesOrUnknown(OLD, oids[1], good)).toBe("yes");
    for (let cut = 1; cut < good.length; cut += 7) {
      expect(yesOrUnknown(OLD, oids[1], good.subarray(0, good.length - cut)), `cut ${cut}`).toBe("unknown");
    }
    // A flipped byte anywhere fails the trailer (or the inflate).
    const flipped = Buffer.from(good);
    flipped[20] ^= 0xff;
    expect(yesOrUnknown(OLD, oids[1], flipped)).toBe("unknown");
    // A wrong trailer alone (every object intact).
    const badTrailer = Buffer.from(good);
    badTrailer[badTrailer.length - 1] ^= 0x01;
    expect(yesOrUnknown(OLD, oids[1], badTrailer)).toBe("unknown");
    // Bad magic, bad version, an over-stated or under-stated object count, trailing bytes, no pack at all.
    const reTrail = (b: Buffer) => Buffer.concat([b, createHash("sha1").update(b).digest()]);
    const body = good.subarray(0, good.length - 20);
    const withByte = (i: number, v: number) => { const c = Buffer.from(body); c[i] = v; return reTrail(c); };
    expect(yesOrUnknown(OLD, oids[1], withByte(0, 0x51))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[1], withByte(7, 4))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[1], buildPack(objects, { count: 3 }))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[1], buildPack(objects, { count: 1 }))).toBe("unknown");
    // Under-stated with the path complete inside the counted objects: the bytes left over still make it malformed.
    expect(yesOrUnknown(OLD, oids[1], buildPack([...objects, { type: "blob", content: Buffer.from("tail") }], { count: 2 }))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[1], Buffer.concat([good, Buffer.from([0])]))).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[1], null)).toBe("unknown");
    // An object whose inflated size differs from its header (a blob next to an intact path), and a type-0 / type-5 object.
    const c = commit([OLD]);
    const lie = Buffer.concat([Buffer.from([0x80 | 0x30 | 0x0f, 0x7f]), deflateSync(Buffer.from("short blob"))]);
    expect(yesOrUnknown(OLD, c.oid, buildPack([{ type: "commit", content: c.content }]))).toBe("yes");
    expect(yesOrUnknown(OLD, c.oid, buildPack([{ type: "commit", content: c.content }, { type: "raw", bytes: lie }]))).toBe("unknown");
    for (const t of [0, 5]) {
      const raw = Buffer.concat([Buffer.from([(t << 4) | 1]), deflateSync(Buffer.from("x"))]);
      expect(yesOrUnknown(OLD, c.oid, buildPack([{ type: "commit", content: c.content }, { type: "raw", bytes: raw }]))).toBe("unknown");
    }
  });

  it("a commit object whose header is not a commit header is not read as a commit", () => {
    const bogus = Buffer.from(`parent ${OLD}\n\nno tree line\n`);
    const oid = objectOid("commit", bogus);
    expect(yesOrUnknown(OLD, oid, buildPack([{ type: "commit", content: bogus }]))).toBe("unknown");
    // An uppercase parent oid is not a parent.
    const upper = Buffer.from(`tree ${"4".repeat(40)}\nparent ${"A".repeat(40)}\n\nmsg\n`);
    expect(yesOrUnknown("a".repeat(40), objectOid("commit", upper), buildPack([{ type: "commit", content: upper }]))).toBe("unknown");
    // A "parent" line after the author line is not a parent (git reads parents only right after tree).
    const late = Buffer.from(`tree ${"4".repeat(40)}\nauthor x <x@example.test> 1 +0000\nparent ${OLD}\n\nmsg\n`);
    expect(yesOrUnknown(OLD, objectOid("commit", late), buildPack([{ type: "commit", content: late }]))).toBe("unknown");
  });

  it("bounds the walk: a path longer than maxWalkCommits is unknown", () => {
    const { oids, objects } = chain(OLD, 6);
    const pack = buildPack(objects);
    expect(yesOrUnknown(OLD, oids[5], pack, { maxWalkCommits: 6 })).toBe("yes");
    expect(yesOrUnknown(OLD, oids[5], pack, { maxWalkCommits: 5 })).toBe("unknown");
    expect(FF_MAX_WALK_COMMITS).toBeGreaterThanOrEqual(1000);
  });

  it("bounds inflation: a pack inflating past maxInflatedBytes is unknown", () => {
    const { oids, objects } = chain(OLD, 1);
    const pack = buildPack([...objects, { type: "blob", content: Buffer.alloc(100_000) }]);
    expect(yesOrUnknown(OLD, oids[0], pack)).toBe("yes");
    expect(yesOrUnknown(OLD, oids[0], pack, { maxInflatedBytes: 50_000 })).toBe("unknown");
  });

  it("visits a shared ancestor once (a diamond fits a walk bound of its distinct commits)", () => {
    // Real oids make a parent cycle impossible to build; the visited set that would stop one is exercised by a diamond.
    const base = commit([OLD]);
    const l = commit([base.oid]);
    const r = commit([base.oid]);
    const m = commit([l.oid, r.oid]);
    const pack = buildPack([m, l, r, base].map((c) => ({ type: "commit" as const, content: c.content })));
    expect(yesOrUnknown(OLD, m.oid, pack, { maxWalkCommits: 4 })).toBe("yes");
  });

  it("refuses bad inputs: zero, short or uppercase oids, or a format mismatch, are unknown", () => {
    const { oids, objects } = chain(OLD, 1);
    const pack = buildPack(objects);
    expect(yesOrUnknown("0".repeat(40), oids[0], pack)).toBe("unknown");
    expect(yesOrUnknown(OLD, "0".repeat(40), pack)).toBe("unknown");
    expect(yesOrUnknown(OLD, oids[0].toUpperCase(), pack)).toBe("unknown");
    expect(yesOrUnknown(OLD.slice(1), oids[0], pack)).toBe("unknown");
    expect(yesOrUnknown("1".repeat(64), oids[0], pack)).toBe("unknown");
  });

  it("sha256 repositories: oids and trailer use sha256", () => {
    const old = "1".repeat(64);
    const { oids, objects } = chain(old, 2, "sha256");
    expect(yesOrUnknown(old, oids[1], buildPack(objects, { algo: "sha256" }))).toBe("yes");
    // A sha1 trailer on a sha256 pack is corrupt.
    expect(yesOrUnknown(old, oids[1], buildPack(objects, { algo: "sha1" }))).toBe("unknown");
  });
});

describe("indexPackCommits / packFastForward (one parse per push)", () => {
  it("indexes once and answers each update; a malformed pack indexes to null and every answer is unknown", () => {
    const { oids, objects } = chain(OLD, 3);
    const index = indexPackCommits(buildPack(objects), "sha1");
    expect(index).not.toBeNull();
    expect(packFastForward(index, OLD, oids[2])).toBe("yes");
    expect(packFastForward(index, oids[0], oids[2])).toBe("yes");
    expect(packFastForward(index, oids[2], oids[0])).toBe("unknown");
    expect(indexPackCommits(Buffer.from("PACK"), "sha1")).toBeNull();
    expect(packFastForward(null, OLD, oids[2])).toBe("unknown");
  });
});

describe("source guarantees (F86, Guard 8)", () => {
  const src = readFileSync(join(__dirname, "../../server/credential-broker/fast-forward.ts"), "utf8");
  it("imports only node:zlib, node:crypto, canonical.ts (the shared oid predicates) and broker-local modules; reads no env, fs or network", () => {
    const specs = [...src.matchAll(/^\s*import\s[^;]*?from\s+"([^"]+)"/gm)].map((m) => m[1]);
    for (const s of specs) expect(["node:zlib", "node:crypto", "@/server/approval/canonical"].includes(s) || s.startsWith("./"), s).toBe(true);
    expect(src).not.toMatch(/process\.env|require\(|fetch\(|import\(/);
  });
  it("never reads an agent-supplied fast_forward (no push option is an input)", () => {
    expect(src).not.toMatch(/push_?options|pushOptions/i);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Review of #13848 (perf P1/P2, security S1, pattern F-p1): work budgets proportional to legitimate traffic, and the oid
// predicates agreeing with canonical.ts.
// ---------------------------------------------------------------------------------------------------------------------------

describe("the per-request parent-edge budget, shared across every walk of one push", () => {
  it("is 100k edges by default", () => {
    expect(FF_MAX_WALK_EDGES).toBe(100_000);
    expect(walkBudget()).toEqual({ edges: FF_MAX_WALK_EDGES });
  });

  it("a walk that needs more edges than the budget holds is unknown", () => {
    const { oids, objects } = chain(OLD, 6);
    const index = indexPackCommits(buildPack(objects), "sha1");
    expect(packFastForward(index, OLD, oids[5], {}, { edges: 6 })).toBe("yes");
    expect(packFastForward(index, OLD, oids[5], {}, { edges: 5 })).toBe("unknown");
  });

  it("one budget is spent across walks: once it is gone, every later walk of the request is unknown", () => {
    const { oids, objects } = chain(OLD, 6);
    const index = indexPackCommits(buildPack(objects), "sha1");
    const budget = { edges: 10 };
    expect(packFastForward(index, OLD, oids[5], {}, budget)).toBe("yes"); // 6 edges
    expect(packFastForward(index, OLD, oids[5], {}, budget)).toBe("unknown"); // 4 left
    expect(packFastForward(index, oids[4], oids[5], {}, budget)).toBe("unknown"); // nothing left
    // A fresh budget answers the same walk.
    expect(packFastForward(index, oids[4], oids[5], {}, walkBudget())).toBe("yes");
  });

  it("counts parent edges, not visited commits: an octopus commit's parents all count", () => {
    const parents = Array.from({ length: 50 }, (_, i) => objectOid("blob", Buffer.from(`p${i}`)));
    const octopus = commit([...parents, OLD]);
    const index = indexPackCommits(buildPack([{ type: "commit", content: octopus.content }]), "sha1");
    expect(packFastForward(index, OLD, octopus.oid, {}, { edges: 51 })).toBe("yes");
    expect(packFastForward(index, OLD, octopus.oid, {}, { edges: 50 })).toBe("unknown");
  });
});

describe("the pack object-count bound (perf P2, security S1; CTO T4)", () => {
  it("is 10k objects by default", () => {
    expect(FF_MAX_PACK_OBJECTS).toBe(10_000);
  });

  it("a pack holding more objects than maxPackObjects indexes to null (unknown); exactly the bound is read", () => {
    const { oids, objects } = chain(OLD, 1);
    const blobs: PackEntry[] = [0, 1, 2].map((i) => ({ type: "blob", content: Buffer.from(`b${i}`) }));
    const pack = buildPack([...blobs, ...objects]);
    expect(indexPackCommits(pack, "sha1", { maxPackObjects: 4 })).not.toBeNull();
    expect(indexPackCommits(pack, "sha1", { maxPackObjects: 3 })).toBeNull();
    expect(yesOrUnknown(OLD, oids[0], pack, { maxPackObjects: 3 })).toBe("unknown");
  });

  // Counts, never time: the host this runs on is too loaded for a wall-clock bound (CTO T4).
  it("the default bound applies: FF_MAX_PACK_OBJECTS objects are read (yes); one more is null (unknown)", () => {
    const { oids, objects } = chain(OLD, 1);
    const blobs = (n: number): PackEntry[] => Array.from({ length: n }, () => ({ type: "blob" as const, content: Buffer.alloc(0) }));
    const atBound = buildPack([...blobs(FF_MAX_PACK_OBJECTS - 1), ...objects]);
    expect(atBound.readUInt32BE(8)).toBe(FF_MAX_PACK_OBJECTS);
    expect(indexPackCommits(atBound, "sha1")).not.toBeNull();
    expect(yesOrUnknown(OLD, oids[0], atBound)).toBe("yes");
    const over = buildPack([...blobs(FF_MAX_PACK_OBJECTS), ...objects]);
    expect(over.readUInt32BE(8)).toBe(FF_MAX_PACK_OBJECTS + 1);
    expect(indexPackCommits(over, "sha1")).toBeNull();
    expect(yesOrUnknown(OLD, oids[0], over)).toBe("unknown");
  }, 60_000);
});

describe("the inflation bound (CTO T4)", () => {
  it("is 16 MiB by default", () => {
    expect(FF_MAX_INFLATED_BYTES).toBe(16 * 1024 * 1024);
  });

  it("a blob inflating to exactly FF_MAX_INFLATED_BYTES is read; one byte more is null (unknown)", () => {
    const { oids, objects } = chain(OLD, 1);
    const commitBytes = (objects[0] as { content: Buffer }).content.length;
    // Zeros compress: each pack stays small. The bound counts every object's inflated bytes, the commit's included.
    const at = buildPack([...objects, { type: "blob", content: Buffer.alloc(FF_MAX_INFLATED_BYTES - commitBytes) }]);
    expect(indexPackCommits(at, "sha1")).not.toBeNull();
    expect(yesOrUnknown(OLD, oids[0], at)).toBe("yes");
    const over = buildPack([...objects, { type: "blob", content: Buffer.alloc(FF_MAX_INFLATED_BYTES - commitBytes + 1) }]);
    expect(over.length).toBeLessThan(VEND_BODY_CAP_BYTES);
    expect(indexPackCommits(over, "sha1")).toBeNull();
    expect(yesOrUnknown(OLD, oids[0], over)).toBe("unknown");
  }, 60_000);
});

describe("the oid predicates agree with canonical.ts (pattern F-p1)", () => {
  const { oids, objects } = chain(OLD, 1);
  const sha1Index = indexPackCommits(buildPack(objects), "sha1");
  const sha256Index = indexPackCommits(buildPack([], { algo: "sha256" }), "sha256");
  const CANDIDATES = [
    "0".repeat(40),
    "0".repeat(64),
    "0".repeat(39),
    `00a${"0".repeat(37)}`,
    `1${"0".repeat(39)}`,
    `1${"0".repeat(63)}`,
    "a".repeat(40),
    "A".repeat(40),
    "a".repeat(64),
    `${"a".repeat(39)}g`,
    "",
  ];

  it.each(CANDIDATES)("%j walks (old == new is yes) iff COMMIT_SHA_RE accepts it at the format's length and isZeroCommitSha does not", (oid) => {
    for (const [index, len] of [[sha1Index, 40], [sha256Index, 64]] as const) {
      const valid = COMMIT_SHA_RE.test(oid) && oid.length === len && !isZeroCommitSha(oid);
      expect(packFastForward(index, oid, oid), `${len}`).toBe(valid ? "yes" : "unknown");
    }
    void oids;
  });
});

describe("cacheWholePush (verify seat N3): a push is cached whole or not at all", () => {
  it("caches every entry of a push that fits", () => {
    const cache = new Map<string, string>([["a", "yes"]]);
    expect(cacheWholePush(cache, [["b", "no"], ["c", "unknown"]], 3)).toBe(true);
    expect([...cache.keys()]).toEqual(["a", "b", "c"]);
  });

  it("caches none of a push whose entries would cross the bound, so a retry walks every update with the same budget", () => {
    const cache = new Map<string, string>([["a", "yes"], ["b", "yes"]]);
    expect(cacheWholePush(cache, [["c", "no"], ["d", "no"]], 3)).toBe(false);
    expect([...cache.keys()]).toEqual(["a", "b"]);
  });
});
