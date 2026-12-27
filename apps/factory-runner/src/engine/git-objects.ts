/**
 * A minimal pure-JS git object writer (ADR-352 D1, CTO ruling T3). It writes SHA-1 loose
 * objects (blob, tree, commit) zlib-deflated with `node:zlib`, plus `HEAD` and one branch ref,
 * so the synthetic engine makes a real, fsck-clean commit with no child process and nothing
 * executed on the `noexec` workspace tmpfs. `test/git-objects.test.ts` checks every id against
 * the `git` binary (`hash-object`, `mktree`, `commit-tree`, `fsck --strict`).
 */

import { createHash, randomUUID } from "node:crypto";
import { mkdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { deflateSync } from "node:zlib";

import { HEAD_SHA_RE } from "../../../factory-orchestrator/contract/runner-wire.ts";
import { UTF8_ENCODER } from "../../../factory-orchestrator/contract/bytes.ts";

/** Loose object types this writer produces. */
export type GitObjectType = "blob" | "tree" | "commit";

/** A tree entry (regular files and subtrees only). */
export interface GitTreeEntry {
  readonly mode: "100644" | "100755" | "40000";
  readonly name: string;
  /** 40-character lowercase hex object id. */
  readonly id: string;
}

/** A git identity line: `Name <email> <unix seconds> <+hhmm>`. */
export interface GitIdentity {
  readonly name: string;
  readonly email: string;
  readonly epochSec: number;
  readonly tz: string;
}

/** Fields of a commit object. */
export interface GitCommitFields {
  readonly tree: string;
  readonly parents: ReadonlyArray<string>;
  readonly author: GitIdentity;
  readonly committer: GitIdentity;
  /** The message, which should end with a newline. */
  readonly message: string;
}

/**
 * Frames object content as git hashes it: `<type> <size>\0<content>`.
 *
 * @param type - Object type.
 * @param content - Raw content bytes.
 * @returns The framed bytes.
 */
export function frameObject(type: GitObjectType, content: Uint8Array): Uint8Array {
  const header = UTF8_ENCODER.encode(`${type} ${content.byteLength}\0`);
  const out = new Uint8Array(header.byteLength + content.byteLength);
  out.set(header, 0);
  out.set(content, header.byteLength);
  return out;
}

/**
 * The object id git assigns to `content` of `type` (SHA-1 of the framed bytes).
 *
 * @returns 40 lowercase hex characters.
 */
export function hashObject(type: GitObjectType, content: Uint8Array): string {
  return createHash("sha1").update(frameObject(type, content)).digest("hex");
}

function assertId(id: string): void {
  if (!HEAD_SHA_RE.test(id)) throw new TypeError("git object id must be 40 lowercase hex characters");
}

function hexToRaw(id: string): Uint8Array {
  assertId(id);
  const out = new Uint8Array(20);
  for (let i = 0; i < 20; i += 1) out[i] = Number.parseInt(id.slice(i * 2, i * 2 + 2), 16);
  return out;
}

/** Git's tree order: byte-wise by name, with a subtree compared as if its name ended in `/`. */
function treeSortKey(entry: GitTreeEntry): Uint8Array {
  return UTF8_ENCODER.encode(entry.mode === "40000" ? `${entry.name}/` : entry.name);
}

function compareBytes(a: Uint8Array, b: Uint8Array): number {
  const n = Math.min(a.byteLength, b.byteLength);
  for (let i = 0; i < n; i += 1) {
    const d = (a[i] ?? 0) - (b[i] ?? 0);
    if (d !== 0) return d;
  }
  return a.byteLength - b.byteLength;
}

/**
 * Encodes tree content: entries sorted in git order, each `<mode> <name>\0<20-byte id>`.
 *
 * @throws {TypeError} On an empty, `/`- or NUL-bearing, `.`/`..` name, a duplicate or a bad id.
 */
export function encodeTree(entries: ReadonlyArray<GitTreeEntry>): Uint8Array {
  const seen = new Set<string>();
  for (const e of entries) {
    if (e.name.length === 0 || e.name === "." || e.name === ".." || /[/\0]/.test(e.name) || seen.has(e.name)) {
      throw new TypeError("invalid or duplicate tree entry name");
    }
    seen.add(e.name);
    assertId(e.id);
  }
  const sorted = [...entries].sort((a, b) => compareBytes(treeSortKey(a), treeSortKey(b)));
  const parts: Uint8Array[] = [];
  for (const e of sorted) {
    parts.push(UTF8_ENCODER.encode(`${e.mode} ${e.name}\0`), hexToRaw(e.id));
  }
  const total = parts.reduce((n, p) => n + p.byteLength, 0);
  const out = new Uint8Array(total);
  let off = 0;
  for (const p of parts) {
    out.set(p, off);
    off += p.byteLength;
  }
  return out;
}

function identityLine(role: "author" | "committer", who: GitIdentity): string {
  if (/[<>\n\0]/.test(who.name) || /[<>\n\0]/.test(who.email) || !/^[+-]\d{4}$/.test(who.tz) || !Number.isSafeInteger(who.epochSec)) {
    throw new TypeError("invalid git identity");
  }
  return `${role} ${who.name} <${who.email}> ${who.epochSec} ${who.tz}\n`;
}

/** Encodes commit content. */
export function encodeCommit(fields: GitCommitFields): Uint8Array {
  assertId(fields.tree);
  let text = `tree ${fields.tree}\n`;
  for (const parent of fields.parents) {
    assertId(parent);
    text += `parent ${parent}\n`;
  }
  text += identityLine("author", fields.author);
  text += identityLine("committer", fields.committer);
  text += `\n${fields.message}`;
  return UTF8_ENCODER.encode(text);
}

/**
 * Writes `data` to a new temp file in `gitDir`, then renames it over `target`, so a reader sees
 * the old bytes or all of the new ones and a write that fails part way leaves the target as it was.
 * There is no fsync: the workspace is a tmpfs, so nothing here outlives a crash of the host. A crash
 * of the process can leave a `.tmp-` file, which goes with the workspace. A symlinked parent
 * directory is followed, so `gitDir` and what is under it must be directories the runner made.
 */
function replaceFile(gitDir: string, target: string, data: string | Uint8Array, mode: number): void {
  const temp = join(gitDir, `.tmp-${randomUUID()}`);
  try {
    writeFileSync(temp, data, { flag: "wx", mode });
    renameSync(temp, target);
  } catch (err) {
    rmSync(temp, { force: true });
    throw err;
  }
}

/**
 * Creates an empty repository layout under `gitDir` (`objects/`, `refs/heads/`, `refs/tags/`,
 * a minimal `config` and `HEAD` pointing at `refs/heads/main`).
 */
export function initGitDir(gitDir: string): void {
  mkdirSync(join(gitDir, "objects"), { recursive: true, mode: 0o700 });
  mkdirSync(join(gitDir, "refs", "heads"), { recursive: true, mode: 0o700 });
  mkdirSync(join(gitDir, "refs", "tags"), { recursive: true, mode: 0o700 });
  replaceFile(gitDir, join(gitDir, "config"), "[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = false\n", 0o600);
  replaceFile(gitDir, join(gitDir, "HEAD"), "ref: refs/heads/main\n", 0o600);
}

/**
 * Writes one loose object (`objects/xx/yyyy...`, zlib-deflated framed bytes). An object already
 * at that path is replaced, so a damaged one does not survive a retry.
 *
 * @returns The object id.
 */
export function writeLooseObject(gitDir: string, type: GitObjectType, content: Uint8Array): string {
  const framed = frameObject(type, content);
  const id = createHash("sha1").update(framed).digest("hex");
  const dir = join(gitDir, "objects", id.slice(0, 2));
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  replaceFile(gitDir, join(dir, id.slice(2)), deflateSync(framed), 0o400);
  return id;
}

/** Points `refs/heads/<branch>` at `id`. */
export function writeBranchRef(gitDir: string, branch: string, id: string): void {
  assertId(id);
  if (!/^[a-z][a-z0-9-]{0,63}$/.test(branch)) throw new TypeError("invalid branch name");
  replaceFile(gitDir, join(gitDir, "refs", "heads", branch), `${id}\n`, 0o600);
}
