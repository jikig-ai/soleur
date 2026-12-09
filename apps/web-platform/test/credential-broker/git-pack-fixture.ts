// #11637 PR-3b1 (F86, AC-B21): synthesized git pack and receive-pack bodies for the parser and fast-forward tests
// (`cq-test-fixtures-synthesized-only`). Objects are hashed with node:crypto exactly as git hashes them, so the oids are real.
import { createHash } from "node:crypto";
import { deflateSync } from "node:zlib";

export type Algo = "sha1" | "sha256";

const TYPE_CODE = { commit: 1, tree: 2, blob: 3, tag: 4, "ofs-delta": 6, "ref-delta": 7 } as const;

/** The oid git gives a loose object of `type` with `content`. */
export function objectOid(type: "commit" | "tree" | "blob" | "tag", content: Buffer, algo: Algo = "sha1"): string {
  return createHash(algo).update(`${type} ${content.length}\0`).update(content).digest("hex");
}

/** A fake tree oid: never in the pack (a tree is not walked). */
export const fakeTree = (algo: Algo = "sha1"): string => (algo === "sha1" ? "4b825dc642cb6eb9a060e54bf8d69288fbee4904" : "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321");

let seq = 0;
/** A commit object with `parents`, and its oid. Each call gets a distinct message, so two commits never share an oid. */
export function commit(parents: readonly string[], opts: { algo?: Algo; message?: string } = {}): { oid: string; content: Buffer } {
  const algo = opts.algo ?? "sha1";
  const lines = [`tree ${fakeTree(algo)}`, ...parents.map((p) => `parent ${p}`), "author A U Thor <author@example.test> 1700000000 +0000", "committer A U Thor <author@example.test> 1700000000 +0000", "", opts.message ?? `synthesized commit ${++seq}`, ""];
  const content = Buffer.from(lines.join("\n"), "utf8");
  return { oid: objectOid("commit", content, algo), content };
}

/** A linear chain of `n` commits on top of `base`; returns the oids in order (last is the tip) and their objects. */
export function chain(base: string, n: number, algo: Algo = "sha1"): { oids: string[]; objects: PackEntry[] } {
  const oids: string[] = [];
  const objects: PackEntry[] = [];
  let parent = base;
  for (let i = 0; i < n; i++) {
    const c = commit([parent], { algo });
    oids.push(c.oid);
    objects.push({ type: "commit", content: c.content });
    parent = c.oid;
  }
  return { oids, objects };
}

export type PackEntry =
  | { type: "commit" | "tree" | "blob" | "tag"; content: Buffer }
  | { type: "ofs-delta"; baseOffset: number; delta: Buffer }
  | { type: "ref-delta"; baseOid: string; delta: Buffer }
  | { type: "raw"; bytes: Buffer };

function typeSizeHeader(type: number, size: number): Buffer {
  const out: number[] = [];
  let c = (type << 4) | (size & 0x0f);
  size = Math.floor(size / 16);
  while (size > 0) {
    out.push(c | 0x80);
    c = size & 0x7f;
    size = Math.floor(size / 128);
  }
  out.push(c);
  return Buffer.from(out);
}

function ofsEncode(offset: number): Buffer {
  const bytes = [offset & 0x7f];
  offset = Math.floor(offset / 128);
  while (offset > 0) {
    offset -= 1;
    bytes.unshift(0x80 | (offset & 0x7f));
    offset = Math.floor(offset / 128);
  }
  return Buffer.from(bytes);
}

/** A pack (v2 unless given) of `entries` with its trailer; `count` overrides the header's object count. */
export function buildPack(entries: readonly PackEntry[], opts: { algo?: Algo; version?: number; count?: number } = {}): Buffer {
  const algo = opts.algo ?? "sha1";
  const header = Buffer.alloc(12);
  header.write("PACK", 0, "latin1");
  header.writeUInt32BE(opts.version ?? 2, 4);
  header.writeUInt32BE(opts.count ?? entries.length, 8);
  const parts: Buffer[] = [header];
  let offset = 12;
  for (const e of entries) {
    let part: Buffer;
    if (e.type === "raw") part = e.bytes;
    else if (e.type === "ofs-delta") part = Buffer.concat([typeSizeHeader(6, e.delta.length), ofsEncode(e.baseOffset), deflateSync(e.delta)]);
    else if (e.type === "ref-delta") part = Buffer.concat([typeSizeHeader(7, e.delta.length), Buffer.from(e.baseOid, "hex"), deflateSync(e.delta)]);
    else part = Buffer.concat([typeSizeHeader(TYPE_CODE[e.type], e.content.length), deflateSync(e.content)]);
    parts.push(part);
    offset += part.length;
  }
  const body = Buffer.concat(parts);
  return Buffer.concat([body, createHash(algo).update(body).digest()]);
}

/** One pkt-line with lowercase hex length. */
export function pkt(payload: string | Buffer): Buffer {
  const b = typeof payload === "string" ? Buffer.from(payload, "latin1") : payload;
  return Buffer.concat([Buffer.from((b.length + 4).toString(16).padStart(4, "0"), "latin1"), b]);
}
export const FLUSH = Buffer.from("0000", "latin1");

export const ZERO = "0".repeat(40);
export const DEFAULT_CAPS = ["report-status", "side-band-64k", "quiet", "object-format=sha1", "agent=git/2.47.0"];

/** A receive-pack request body as git's send-pack writes it over smart HTTP. */
export function receivePackBody(p: {
  updates: ReadonlyArray<{ old: string; new: string; ref: string }>;
  capabilities?: readonly string[];
  shallow?: readonly string[];
  pushOptions?: readonly string[];
  pack?: Buffer | null;
}): Buffer {
  const caps = p.capabilities ?? DEFAULT_CAPS;
  const parts: Buffer[] = [];
  for (const s of p.shallow ?? []) parts.push(pkt(`shallow ${s}`));
  p.updates.forEach((u, i) => {
    parts.push(pkt(i === 0 ? `${u.old} ${u.new} ${u.ref}\0 ${caps.join(" ")}` : `${u.old} ${u.new} ${u.ref}`));
  });
  parts.push(FLUSH);
  if (p.pushOptions) {
    for (const o of p.pushOptions) parts.push(pkt(o));
    parts.push(FLUSH);
  }
  if (p.pack) parts.push(p.pack);
  return Buffer.concat(parts);
}
