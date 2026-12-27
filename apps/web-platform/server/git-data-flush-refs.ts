/**
 * The ref names of unsaved-work snapshots in the git-data store: the only builder and the only parser (ADR-357, #12870).
 *
 *   Snapshot  refs/soleur/worktrees/<F>/flush/<TS>/<HOST>.<GEN>/<SHA>
 *   Receipt   refs/soleur/worktrees/<F>/ended/<TS>/<HOST>.<GEN>/<KIND>-<SHA>
 *
 * `<F>` is `<uid>.flush` for a workspace proven to have one owner when it was captured, else `soleur-shared.flush`. The names
 * sit outside `heads/`, so a snapshot can never become a branch that is pushed to GitHub. `<HOST>.<GEN>` names the copy the
 * work was read from; neither part holds a dot, so the pair splits at its only dot. `<TS>` sets the expiry and nothing else.
 *
 * A name that does not parse is `null`, never a guess: the unflushed count treats it as no proof.
 */
import { HOST_KEY_RE } from "./host-identity";

export const FLUSH_SHARED_NAMESPACE = "soleur-shared.flush";
/** The `ls-remote` pattern that lists every namespace of a store repository. */
export const STORE_WORKTREES_PATTERN = "refs/soleur/worktrees/*";

export interface StoreRef {
  readonly sha: string;
  readonly name: string;
}
export type StoreListing =
  | { readonly kind: "listed"; readonly refs: readonly StoreRef[] }
  /** The store answered that it holds no repository for this workspace. */
  | { readonly kind: "absent" }
  | { readonly kind: "failed"; readonly reason: "store_unreadable" | "store_pin_fault" };

/** The output of `ls-remote`. A line of any other shape throws: a listing that is half understood proves nothing. */
export function parseFlushListing(text: string): StoreRef[] {
  return text
    .split("\n")
    .filter((l) => l !== "")
    .map((line) => {
      const m = /^([0-9a-f]{40})\t(refs\/.+)$/.exec(line);
      if (m === null) throw new Error("git-data listing: unexpected line");
      return { sha: m[1], name: m[2] };
    });
}

const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
// JavaScript's `$` without the `m` flag matches only at the very end, so a trailing newline is refused.
const USER_ID_RE = new RegExp(`^${UUID}$`);
const NAMESPACE_RE = new RegExp(`^(?:${UUID}\\.flush|soleur-shared\\.flush)$`);
const GENERATION_RE = /^(?:(?:prod|canary)-[0-9]{8}T[0-9]{6}Z-[0-9]+|first-boot|workspaces)$/;
const TIMESTAMP_RE = /^([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})Z$/;
const SHA_RE = /^[0-9a-f]{40}$/;
const RECEIPT_RE = /^(?:restored\.(.+)|(discarded|expired))-([0-9a-f]{40})$/;

/** One copy of a host's workspaces: a worktree generation, or the pre-flip `/workspaces` tree. */
export interface FlushCopy {
  readonly host: string;
  readonly generation: string;
}

export type FlushOutcome =
  | { readonly kind: "restored"; readonly dest: FlushCopy }
  | { readonly kind: "discarded" }
  | { readonly kind: "expired" };

interface FlushRefBase {
  readonly namespace: string;
  readonly ts: string;
  readonly source: FlushCopy;
  readonly sha: string;
}
export type FlushSnapshotRef = FlushRefBase & { readonly kind: "snapshot" };
export type FlushReceiptRef = FlushRefBase & { readonly kind: "receipt"; readonly outcome: FlushOutcome };
export type FlushRef = FlushSnapshotRef | FlushReceiptRef;

export function isFlushGeneration(value: string): boolean {
  return GENERATION_RE.test(value);
}

export function sameFlushCopy(a: FlushCopy, b: FlushCopy): boolean {
  return a.host === b.host && a.generation === b.generation;
}

export function flushNamespaceForUser(userId: string): string {
  if (!USER_ID_RE.test(userId)) throw new Error("git-data flush refs: not a user id");
  return `${userId}.flush`;
}

export function formatFlushTimestamp(at: Date): string {
  // `toISOString` throws a RangeError on an invalid date.
  return at.toISOString().replace(/[-:]/g, "").replace(/\.[0-9]{3}Z$/, "Z");
}

function isTimestamp(ts: string): boolean {
  const m = TIMESTAMP_RE.exec(ts);
  if (!m) return false;
  const at = new Date(`${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6]}Z`);
  // The round trip refuses dates the parser would roll over, such as 30 February.
  return !Number.isNaN(at.getTime()) && formatFlushTimestamp(at) === ts;
}

function isCopy(c: FlushCopy): boolean {
  return HOST_KEY_RE.test(c.host) && isFlushGeneration(c.generation);
}

function parseCopy(text: string): FlushCopy | null {
  const parts = text.split(".");
  if (parts.length !== 2) return null;
  const copy = { host: parts[0], generation: parts[1] };
  return isCopy(copy) ? copy : null;
}

function assertBase(ref: FlushRefBase): void {
  if (!NAMESPACE_RE.test(ref.namespace) || !isTimestamp(ref.ts) || !isCopy(ref.source) || !SHA_RE.test(ref.sha)) {
    throw new Error("git-data flush refs: a part is outside the grammar");
  }
}

export function buildSnapshotRef(ref: FlushRefBase): string {
  assertBase(ref);
  return `refs/soleur/worktrees/${ref.namespace}/flush/${ref.ts}/${ref.source.host}.${ref.source.generation}/${ref.sha}`;
}

export function buildReceiptRef(ref: FlushRefBase & { readonly outcome: FlushOutcome }): string {
  assertBase(ref);
  let kind: string = ref.outcome.kind;
  if (ref.outcome.kind === "restored") {
    const { dest } = ref.outcome;
    if (!isCopy(dest) || sameFlushCopy(dest, ref.source)) throw new Error("git-data flush refs: invalid restore target");
    kind = `restored.${dest.host}.${dest.generation}`;
  }
  return `refs/soleur/worktrees/${ref.namespace}/ended/${ref.ts}/${ref.source.host}.${ref.source.generation}/${kind}-${ref.sha}`;
}

export function parseFlushRef(name: string): FlushRef | null {
  const parts = name.split("/");
  if (parts.length !== 8 || parts[0] !== "refs" || parts[1] !== "soleur" || parts[2] !== "worktrees") return null;
  const [, , , namespace, section, ts, copy, tail] = parts;
  const source = parseCopy(copy);
  if (!NAMESPACE_RE.test(namespace) || !isTimestamp(ts) || source === null) return null;
  if (section === "flush") return SHA_RE.test(tail) ? { kind: "snapshot", namespace, ts, source, sha: tail } : null;
  if (section !== "ended") return null;
  const m = RECEIPT_RE.exec(tail);
  if (!m) return null;
  const base = { kind: "receipt", namespace, ts, source, sha: m[3] } as const;
  if (m[2] === "discarded" || m[2] === "expired") return { ...base, outcome: { kind: m[2] } };
  const dest = parseCopy(m[1]);
  if (dest === null || sameFlushCopy(dest, source)) return null;
  return { ...base, outcome: { kind: "restored", dest } };
}
