/**
 * The git-receive-pack request body, parsed from its exact bytes (#11637 PR-3b1, plan item 1 step 5 and item 5; table rows
 * 9, 22, 44). Pure (Guard 8): the caller decodes any `Content-Encoding` first and passes the decoded bytes. Its one import is
 * canonical.ts, for the oid shape and the push bounds the canonical push action enforces (review of #13848, pattern F-p1,
 * F-p9), so a body this parser accepts is never one the action refuses for a ref, an oid or an option.
 *
 * Shape (git's send-pack over smart HTTP, protocol v0/v1):
 *
 *   *PKT-LINE("shallow" SP oid)                     a shallow clone's boundary commits (collected, not interpreted)
 *   PKT-LINE(old SP new SP ref NUL capabilities)    the first command carries the capability list
 *   *PKT-LINE(old SP new SP ref)
 *   flush-pkt
 *   [*PKT-LINE(push-option) flush-pkt]              only when `push-options` is in the capability list
 *   [packfile]                                      present iff some update is not a delete
 *
 * Stricter than git (the plan's "stricter than git requires; real clients send lowercase"): the pkt-line length is exactly four
 * LOWERCASE hex digits; `0001`-`0004` (v2 delimiters and an empty line) are refused; a `push-cert` section is refused (a
 * signed push is out of scope, and its commands would live inside the certificate); every command field, option and
 * capability is printable ASCII (no space); a ref is a name git allows, of at most `VEND_REF_MAX_BYTES`, and there are at most
 * `VEND_PUSH_MAX_OPTIONS` options of at most `VEND_PUSH_OPTION_MAX_BYTES` each; nothing may follow a delete-only command list. A bare `0000` is a valid request with zero
 * updates (the AC-L7 discovery probe shape); deciding what it means is the classifier's. The pack is checked only for its
 * header here; `fast-forward.ts` reads its objects. Push options are returned as sent: this module does not interpret any
 * of them (an agent-supplied `fast_forward` option is never read, F86).
 */

import { COMMIT_SHA_RE, isZeroCommitSha, VEND_PUSH_MAX_OPTIONS, VEND_PUSH_OPTION_MAX_BYTES, VEND_REF_MAX_BYTES } from "@/server/approval/canonical";

export type ObjectFormat = "sha1" | "sha256";

export interface ReceivePackUpdate {
  ref: string;
  old: string;
  new: string;
}

export interface ReceivePackRequest {
  /** In the order sent. Empty only for the bare `0000` body. */
  updates: ReceivePackUpdate[];
  /** The first command's capability list, in the order sent (`canonical.ts` sorts it and refuses a duplicate). */
  capabilities: string[];
  /** In the order sent; empty unless `push-options` was negotiated. */
  pushOptions: string[];
  /** The `shallow` oids sent before the commands. */
  shallow: string[];
  /** From `object-format=` in the capability list; `sha1` when absent. */
  objectFormat: ObjectFormat;
  /** The bytes after the command list (and push options): a pack whose 12-byte header was checked, or null on a delete-only push. */
  pack: Uint8Array | null;
}

export type ReceivePackError =
  | "truncated" // the body ends inside a pkt-line, or before a closing flush
  | "pkt-length" // a length that is not four lowercase hex digits, or is 0001-0004, or is over 65520
  | "push-cert" // a signed-push certificate section
  | "command" // a malformed shallow line, command or capability list, or a shallow-only list
  | "object-format" // an object format other than sha1 / sha256, or two of them
  | "push-options" // a push option that is not printable ASCII (a space included), over the length bound, or past the count
  | "pack-missing" // an update that needs a pack, and no bytes after the list
  | "pack-header" // bytes after the list that do not start with a v2 or v3 pack header
  | "trailing-bytes"; // bytes after a bare flush or a delete-only list

export type ReceivePackParse = { ok: true; request: ReceivePackRequest } | { ok: false; error: ReceivePackError };

export type PktLine = { kind: "flush" } | { kind: "data"; payload: Uint8Array };
export type PktRead = { ok: true; line: PktLine; next: number } | { ok: false; error: "truncated" | "pkt-length" };

/** git's LARGE_PACKET_MAX: the longest pkt-line, length prefix included. */
export const PKT_LINE_MAX = 65520;

const isLowerHex = (b: number): boolean => (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66);

/** One pkt-line at `offset`: a flush (`0000`) or a data line (length 5..65520). */
export function readPktLine(buf: Uint8Array, offset: number): PktRead {
  if (offset + 4 > buf.length) return { ok: false, error: "truncated" };
  let len = 0;
  for (let i = 0; i < 4; i++) {
    const b = buf[offset + i];
    if (!isLowerHex(b)) return { ok: false, error: "pkt-length" };
    len = len * 16 + (b <= 0x39 ? b - 0x30 : b - 0x61 + 10);
  }
  if (len === 0) return { ok: true, line: { kind: "flush" }, next: offset + 4 };
  if (len <= 4 || len > PKT_LINE_MAX) return { ok: false, error: "pkt-length" };
  if (offset + len > buf.length) return { ok: false, error: "truncated" };
  return { ok: true, line: { kind: "data", payload: buf.subarray(offset + 4, offset + len) }, next: offset + len };
}

/** Latin-1 text of `bytes` without one trailing LF (git's PACKET_READ_CHOMP_NEWLINE). */
function chomp(bytes: Uint8Array): string {
  const end = bytes.length > 0 && bytes[bytes.length - 1] === 0x0a ? bytes.length - 1 : bytes.length;
  let s = "";
  for (let i = 0; i < end; i++) s += String.fromCharCode(bytes[i]);
  return s;
}

const PRINTABLE = /^[\x21-\x7e]+$/;
/**
 * git's `check_refname_format` for a printable ref: no component that is empty, starts with `.` or ends with `.lock`; no `..`,
 * `@{`, trailing `.` or any of `~^:?*[\`. Stock git refuses these names, so without this check the Owner could be asked to approve
 * a push that cannot succeed, and `refs/heads//main` would pass the byte comparison with `main` (#14893).
 */
const isGitRefName = (ref: string): boolean =>
  !/[~^:?*[\\]|\.\.|@\{|\.$/.test(ref) && ref.split("/").every((c) => c !== "" && !c.startsWith(".") && !c.endsWith(".lock"));
const OID_LEN: Record<ObjectFormat, number> = { sha1: 40, sha256: 64 };

function objectFormatOf(capabilities: readonly string[]): ObjectFormat | null {
  const formats = capabilities.filter((c) => c.startsWith("object-format="));
  if (formats.length === 0) return "sha1";
  if (formats.length > 1) return null;
  const v = formats[0].slice("object-format=".length);
  return v === "sha1" || v === "sha256" ? v : null;
}

/** Parse a decoded receive-pack POST body. Never throws. */
export function parseReceivePackRequest(body: Uint8Array): ReceivePackParse {
  const fail = (error: ReceivePackError): ReceivePackParse => ({ ok: false, error });
  const shallow: string[] = [];
  const raw: Array<{ old: string; new: string; ref: string }> = [];
  let capabilities: string[] = [];
  let off = 0;

  // Shallow lines, then the command list, up to the first flush.
  for (;;) {
    const r = readPktLine(body, off);
    if (!r.ok) return fail(r.error);
    off = r.next;
    if (r.line.kind === "flush") break;
    let line = chomp(r.line.payload);
    if (/^push-cert(?:\0|$)/.test(line)) return fail("push-cert");
    if (raw.length === 0 && line.startsWith("shallow ")) {
      const oid = line.slice("shallow ".length);
      if (!COMMIT_SHA_RE.test(oid)) return fail("command");
      shallow.push(oid);
      continue;
    }
    const nul = line.indexOf("\0");
    if (nul !== -1) {
      if (raw.length > 0) return fail("command");
      const list = line.slice(nul + 1);
      line = line.slice(0, nul);
      // send-pack writes each capability with a leading space; split on single spaces and drop the empty tokens that leaves.
      capabilities = list.split(" ").filter((c) => c !== "");
      if (!capabilities.every((c) => PRINTABLE.test(c))) return fail("command");
    }
    const parts = line.split(" ");
    if (parts.length !== 3) return fail("command");
    const [old, neu, ref] = parts;
    if (!COMMIT_SHA_RE.test(old) || !COMMIT_SHA_RE.test(neu) || !ref.startsWith("refs/") || ref.length <= 5 || ref.length > VEND_REF_MAX_BYTES || !PRINTABLE.test(ref) || !isGitRefName(ref)) return fail("command");
    raw.push({ old, new: neu, ref });
  }

  if (raw.length === 0) {
    if (shallow.length > 0) return fail("command");
    if (off !== body.length) return fail("trailing-bytes");
    return { ok: true, request: { updates: [], capabilities: [], pushOptions: [], shallow: [], objectFormat: "sha1", pack: null } };
  }

  const objectFormat = objectFormatOf(capabilities);
  if (objectFormat === null) return fail("object-format");
  const n = OID_LEN[objectFormat];
  if (raw.some((u) => u.old.length !== n || u.new.length !== n) || shallow.some((s) => s.length !== n)) return fail("command");

  // git negotiates options with `push-options` (and the spike accepted `push-options=<v>`; review 2026-11-10).
  const pushOptions: string[] = [];
  if (capabilities.some((c) => c === "push-options" || c.startsWith("push-options="))) {
    for (;;) {
      const r = readPktLine(body, off);
      if (!r.ok) return fail(r.error);
      off = r.next;
      if (r.line.kind === "flush") break;
      const opt = chomp(r.line.payload);
      if (pushOptions.length === VEND_PUSH_MAX_OPTIONS || opt.length > VEND_PUSH_OPTION_MAX_BYTES || !PRINTABLE.test(opt)) return fail("push-options");
      pushOptions.push(opt);
    }
  }

  const rest = body.subarray(off);
  const needsPack = raw.some((u) => !isZeroCommitSha(u.new));
  let pack: Uint8Array | null = null;
  if (needsPack) {
    if (rest.length === 0) return fail("pack-missing");
    if (!hasPackHeader(rest)) return fail("pack-header");
    pack = rest;
  } else if (rest.length !== 0) {
    return fail("trailing-bytes");
  }
  return { ok: true, request: { updates: raw, capabilities, pushOptions, shallow, objectFormat, pack } };
}

/** `PACK`, then a big-endian version of 2 or 3, then a 4-byte object count. */
export function hasPackHeader(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  if (bytes[0] !== 0x50 || bytes[1] !== 0x41 || bytes[2] !== 0x43 || bytes[3] !== 0x4b) return false;
  const version = ((bytes[4] << 24) | (bytes[5] << 16) | (bytes[6] << 8) | bytes[7]) >>> 0;
  return version === 2 || version === 3;
}
