import { createHash } from "node:crypto";
import { inflateSync } from "node:zlib";

import { isZeroCommitSha } from "@/server/approval/canonical";

import { hasPackHeader, type ObjectFormat } from "./receive-pack";

/**
 * Server-side `fast_forward` of a receive-pack ref update (#11637 PR-3b1; CTO F51, F86; AC-B21), from the pack alone.
 *
 * Walk commit parents inside the pack, starting at `new`. A walk that reaches `old` exactly is `"yes"`. Anything else is
 * `"unknown"` (the approval card shows it as a force-push): a diverged history, a commit on the path missing from the pack,
 * a deltified commit (its type and parents are not read: OFS_DELTA and REF_DELTA objects are skipped, so a path through
 * one ends), a malformed, truncated or corrupt pack (the trailer checksum is verified), an inflate error, a pack of more
 * objects than `FF_MAX_PACK_OBJECTS`, or a walk or inflation past its bound. The parent edges one request's walks may follow
 * are bounded together (`WalkBudget`, review of #13848 perf P1): up to 100 updates each walking the same pack share it. `"no"` is never returned: proving a force-push needs history the pack does not carry, and the
 * ruling forbids reading it (F86 dropped `compareCommits`: no network read, no repository read, no fs).
 *
 * The oids are computed here (node:crypto, `<type> <size>\0<content>`), never taken from the pack, so a commit the walk
 * passes through is the commit with that oid. The agent never supplies this value: an agent-sent `fast_forward` (a push
 * option or anything else) is not an input of this module (F86; conformance row 22). Pure: node:zlib, node:crypto and
 * canonical.ts's oid predicates only (Guard 8). Caching per (repository, old, new) for the interceptor's lifetime is the interceptor's (AC-B21).
 */

export type ServerFastForward = "yes" | "unknown";

export interface FastForwardLimits {
  /** Distinct in-pack commits the walk may visit; one more is `unknown`. */
  maxWalkCommits?: number;
  /** Total bytes all objects of the pack may inflate to; more is a malformed pack. */
  maxInflatedBytes?: number;
  /** Objects the pack header may declare; more is not indexed (null: every update `unknown`). */
  maxPackObjects?: number;
}

/**
 * The parent edges the walks of ONE request may still follow (review of #13848, perf P1: 100 updates walking one pack each
 * up to `FF_MAX_WALK_COMMITS` commits, with octopus merges, cost hundreds of thousands of edges). Every walk of the request
 * spends from the same object; once it is spent, every later walk is `unknown`.
 */
export interface WalkBudget {
  edges: number;
}

/** A pack under the 3 MiB body cap holds well under this many commits; a longer history is `unknown`. */
export const FF_MAX_WALK_COMMITS = 10_000;
/**
 * Inflation budget for one pack (CTO T4): about 5x `VEND_BODY_CAP_BYTES`, so one object allocates at most 16 MiB. A 3 MiB pack
 * of ordinary source inflates far below this; a zip bomb does not. Past it the pack is not indexed: every update is `unknown`.
 */
export const FF_MAX_INFLATED_BYTES = 16 * 1024 * 1024;
/** Parent edges all walks of one request may follow together. */
export const FF_MAX_WALK_EDGES = 100_000;
/**
 * Objects one pack may declare (review of #13848, perf P2; CTO T4): a 3 MiB pack of empty objects declares hundreds of
 * thousands, each one an inflate and a hash (about 35 us each, so 10,000 is about 350 ms); an ordinary push is far below this.
 * Past it the pack is not indexed: every update is `unknown`.
 */
export const FF_MAX_PACK_OBJECTS = 10_000;

/** A fresh budget for one request's walks. */
export const walkBudget = (): WalkBudget => ({ edges: FF_MAX_WALK_EDGES });

/**
 * Pins one push's computed `fast_forward` values all together, or none of them when they would take the cache past `max`.
 * A partly cached push would walk its uncached updates with more of the shared walk budget on a retry, and could compute a
 * different `fast_forward` and miss its own approval (CTO T5, verify seat N3). Returns whether it cached.
 */
export function cacheWholePush<K, V>(cache: Map<K, V>, entries: ReadonlyArray<readonly [K, V]>, max: number): boolean {
  if (cache.size + entries.length > max) return false;
  for (const [key, value] of entries) cache.set(key, value);
  return true;
}

/** The commits of one pack, by their computed oid. Build once per push with `indexPackCommits`, then ask per update. */
export interface PackCommitIndex {
  readonly objectFormat: ObjectFormat;
  readonly parents: ReadonlyMap<string, readonly string[]>;
}

const HASH_BYTES: Record<ObjectFormat, number> = { sha1: 20, sha256: 32 };
const OID_RE: Record<ObjectFormat, RegExp> = { sha1: /^[0-9a-f]{40}$/, sha256: /^[0-9a-f]{64}$/ };
const COMMIT_HEADER_RE: Record<ObjectFormat, RegExp> = {
  sha1: /^tree [0-9a-f]{40}\n((?:parent [0-9a-f]{40}\n)*)/,
  sha256: /^tree [0-9a-f]{64}\n((?:parent [0-9a-f]{64}\n)*)/,
};

const OBJ_COMMIT = 1;
const OBJ_OFS_DELTA = 6;
const OBJ_REF_DELTA = 7;
const VALID_TYPES = new Set([1, 2, 3, 4, OBJ_OFS_DELTA, OBJ_REF_DELTA]);

type Inflated = { buffer: Buffer; engine: { bytesWritten: number } };

/** The parents of a commit object's content, or null when its header is not `tree`, then `parent` lines. */
function commitParents(content: Buffer, format: ObjectFormat): string[] | null {
  const m = COMMIT_HEADER_RE[format].exec(content.toString("latin1"));
  if (!m) return null;
  return m[1] === "" ? [] : m[1].slice(0, -1).split("\n").map((l) => l.slice("parent ".length));
}

function equalBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

/**
 * Read every object of a pack (v2 or v3) and index its non-deltified commits. Null for any malformed pack: no pack, a bad
 * header or trailer, an object type of 0 or 5, an OFS_DELTA base that is not an earlier object of the pack, an inflate error,
 * an inflated size that differs from the object header, bytes left over, or the inflation budget exceeded. Never throws.
 */
export function indexPackCommits(pack: Uint8Array | null, objectFormat: ObjectFormat, limits: FastForwardLimits = {}): PackCommitIndex | null {
  try {
    return indexPack(pack, objectFormat, limits.maxInflatedBytes ?? FF_MAX_INFLATED_BYTES, limits.maxPackObjects ?? FF_MAX_PACK_OBJECTS);
  } catch {
    return null;
  }
}

function indexPack(pack: Uint8Array | null, format: ObjectFormat, budget: number, maxObjects: number): PackCommitIndex | null {
  const hashLen = HASH_BYTES[format];
  if (pack === null || pack.length < 12 + hashLen || !hasPackHeader(pack)) return null;
  const end = pack.length - hashLen;
  const trailer = createHash(format).update(pack.subarray(0, end)).digest();
  if (!equalBytes(trailer, pack.subarray(end))) return null;

  const count = ((pack[8] << 24) | (pack[9] << 16) | (pack[10] << 8) | pack[11]) >>> 0;
  if (count > maxObjects) return null;
  const parents = new Map<string, readonly string[]>();
  const starts = new Set<number>();
  let off = 12;
  let inflated = 0;
  for (let i = 0; i < count; i++) {
    if (off >= end) return null;
    const start = off;
    starts.add(start);
    let c = pack[off++];
    const type = (c >> 4) & 0x07;
    let size = c & 0x0f;
    let scale = 16;
    while (c & 0x80) {
      if (off >= end || scale > 2 ** 35) return null;
      c = pack[off++];
      size += (c & 0x7f) * scale;
      scale *= 128;
    }
    if (!VALID_TYPES.has(type)) return null;
    if (type === OBJ_OFS_DELTA) {
      if (off >= end) return null;
      c = pack[off++];
      let distance = c & 0x7f;
      while (c & 0x80) {
        if (off >= end || distance > 2 ** 40) return null;
        c = pack[off++];
        distance = (distance + 1) * 128 + (c & 0x7f);
      }
      if (distance === 0 || !starts.has(start - distance)) return null;
    } else if (type === OBJ_REF_DELTA) {
      off += hashLen;
      if (off > end) return null;
    }
    if (size > budget - inflated) return null;
    // `info` exposes the engine, whose `bytesWritten` is the input zlib consumed: where this object's stream ends.
    const r = inflateSync(pack.subarray(off, end), { info: true, maxOutputLength: Math.max(1, size) }) as unknown as Inflated;
    const consumed = r.engine.bytesWritten;
    if (r.buffer.length !== size || !(consumed > 0) || off + consumed > end) return null;
    off += consumed;
    inflated += size;
    if (type === OBJ_COMMIT) {
      const ps = commitParents(r.buffer, format);
      if (ps !== null) {
        const oid = createHash(format).update(`commit ${size}\0`).update(r.buffer).digest("hex");
        parents.set(oid, ps);
      }
    }
  }
  if (off !== end) return null;
  return { objectFormat: format, parents };
}

/**
 * `fast_forward` of one update (`old` and `new` both non-zero) against an indexed pack. Never throws. `budget` is the
 * request's shared edge budget (each parent edge followed spends one); by default a fresh one for this walk alone.
 */
export function packFastForward(
  index: PackCommitIndex | null,
  old: string,
  neu: string,
  limits: FastForwardLimits = {},
  budget: WalkBudget = walkBudget(),
): ServerFastForward {
  if (index === null) return "unknown";
  const re = OID_RE[index.objectFormat];
  if (!re.test(old) || !re.test(neu) || isZeroCommitSha(old) || isZeroCommitSha(neu)) return "unknown";
  if (old === neu) return "yes";
  const max = limits.maxWalkCommits ?? FF_MAX_WALK_COMMITS;
  const seen = new Set<string>([neu]);
  const queue: string[] = [neu];
  let visited = 0;
  for (let head = 0; head < queue.length; head++) {
    const ps = index.parents.get(queue[head]);
    if (ps === undefined) continue; // not a commit of this pack: a dead end, not a failure (a merge's other parent)
    if (++visited > max) return "unknown";
    for (const p of ps) {
      if (--budget.edges < 0) return "unknown";
      if (p === old) return "yes";
      if (!seen.has(p)) {
        seen.add(p);
        queue.push(p);
      }
    }
  }
  return "unknown";
}

/** One-shot form: the object format follows the oid length (40 sha1, 64 sha256). Prefer `indexPackCommits` once per push. */
export function computeFastForward(old: string, neu: string, pack: Uint8Array | null, limits: FastForwardLimits = {}): ServerFastForward {
  const format: ObjectFormat | null = old.length === 40 ? "sha1" : old.length === 64 ? "sha256" : null;
  if (format === null) return "unknown";
  return packFastForward(indexPackCommits(pack, format, limits), old, neu, limits);
}
