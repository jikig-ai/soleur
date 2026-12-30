/**
 * The git-protocol replies of the two git POST legs on github.com (#11637 PR-3b1; review of #13848, CTO R1 as amended by T2
 * and T4). git drops the body of an error status on a POST, so a 403 text refusal there reaches the agent as a bare
 * `RPC failed; HTTP 403`. These replies are a 200 that git reads as the protocol answer:
 *
 * - receive-pack: `application/x-git-receive-pack-result`.
 *   - Side-band and report-status: the text on side-band 2, then on side-band 1 the report-status stream `unpack ok` and one
 *     `ng <ref> <reason>` per parsed ref update (git prints `remote: <text>` and `! [remote rejected] <ref> (<reason>)`).
 *   - Report-status without side-band: a plain report-status reply, no band byte. The deck text is not shown, only the short
 *     `ng` reason (T2, measured: git prints `! [remote rejected] <ref> (<reason>)`).
 *   - Side-band without report-status, or neither capability: null, so the caller's 403 text. Any 200 reply there makes git
 *     assume success and advance the tracking ref, which was measured (T2).
 *   - More than `VEND_PUSH_MAX_UPDATES` refs, or a ref name that is not one to echo: with side-band, the text alone on
 *     side-band 3 (git prints `remote: <text>`, then dies); without side-band, null (T4).
 *   - Not parsed, or no ref update (and so no capability list): side-band 3, assuming git's defaults. Real git always asks
 *     for report-status, and the flag-off-mid-session real-git run left `origin/main` unchanged.
 * - upload-pack: `application/x-git-upload-pack-result`, one pkt-line `ERR <text>` (git prints `fatal: remote error: <text>`).
 *
 * pkt-line lengths count bytes; side-band frames are split at the packet size the push asked for (`side-band-64k`: 65520,
 * `side-band`: 1000); the text is one line with no control character (security FR-S5); the `ng` reason is one short
 * printable-ASCII line, derived from the reason alone (simplicity S6); only ref names in the shape the receive-pack parser
 * validated are echoed (any other and nothing is echoed); receive-pack never carries a bare `ERR` (git: "bad band #69").
 *
 * A leaf of the core: pure, no I/O, no transport type. The verdict's outcome, reason, subreason, approval id, audit lines and
 * hash do not depend on it: only the reply's bytes do.
 */
import { VEND_PUSH_MAX_UPDATES, VEND_REF_MAX_BYTES } from "@/server/approval/canonical";

import type { BrokerReply } from "./intercept-contract";
import type { VendReason } from "./vend-audit-keys";

export const GIT_RECEIVE_PACK_RESULT = "application/x-git-receive-pack-result" as const;
export const GIT_UPLOAD_PACK_RESULT = "application/x-git-upload-pack-result" as const;

export type GitReply = Extract<BrokerReply, { body: Uint8Array }>;

/** What the reply needs of a parsed push: the capability list and the ref names, in the order sent. */
export interface PushReplyShape {
  capabilities: readonly string[];
  refs: readonly string[];
}

/** git's LARGE_PACKET_MAX: one pkt-line with its 4-byte length (and `side-band-64k`'s packet size). */
const PKT_MAX = 65520;
/** `side-band`'s packet size. */
const SIDE_BAND_MAX = 1000;
const FLUSH = new Uint8Array([0x30, 0x30, 0x30, 0x30]);
/** The reply's status: the protocol answer. The verdict, never this status, says the request was not forwarded. */
const STATUS = 200;
const UTF8 = new TextEncoder();
const PENDING_REASON = "waiting for the workspace Owner's approval";
/** An upload-pack `ERR` text is cut to fit one pkt-line with room to spare (the agent texts are far shorter). */
const MAX_TEXT_BYTES = 60_000;

/** One pkt-line: the payload's length in BYTES plus 4, as four lowercase hex digits, then the payload. */
export function pktLine(payload: Uint8Array): Uint8Array {
  const len = payload.length + 4;
  if (len > PKT_MAX) throw new RangeError("git-reply: pkt-line payload over 65516 bytes");
  const out = new Uint8Array(len);
  out.set(UTF8.encode(len.toString(16).padStart(4, "0")), 0);
  out.set(payload, 4);
  return out;
}

/** `data` on one side-band, split into frames of at most `packetMax` bytes each (length, band byte, data). */
function bandFrames(band: 1 | 2 | 3, data: Uint8Array, packetMax: number): Uint8Array[] {
  const chunk = packetMax - 5;
  const frames: Uint8Array[] = [];
  for (let off = 0; off < data.length; off += chunk) {
    const part = data.subarray(off, off + chunk);
    const payload = new Uint8Array(part.length + 1);
    payload[0] = band;
    payload.set(part, 1);
    frames.push(pktLine(payload));
  }
  return frames;
}

function concat(parts: readonly Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let off = 0;
  for (const p of parts) {
    out.set(p, off);
    off += p.length;
  }
  return out;
}

/**
 * Every C0 and C1 control, DEL and the Unicode line and paragraph separators (security FR-S5): git and a terminal would
 * read each as a line break or an escape, so one text could show as a second `remote:` line.
 */
// eslint-disable-next-line no-control-regex -- intentional: these are the characters a reply must not carry
const LINE_BREAKING = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g;

/** The text as one line of UTF-8 bytes, cut to `MAX_TEXT_BYTES`. */
function textLine(text: string): Uint8Array {
  const bytes = UTF8.encode(`${text.replace(LINE_BREAKING, " ")}\n`);
  return bytes.length <= MAX_TEXT_BYTES ? bytes : concat([bytes.subarray(0, MAX_TEXT_BYTES), UTF8.encode("\n")]);
}

const PRINTABLE = /^[\x21-\x7e]+$/;

/** Safe to echo: `refs/` and more, printable ASCII with no space, at most 255 bytes. `receive-pack.ts` is stricter (`isGitRefName`). */
function isEchoableRef(ref: string): boolean {
  return ref.startsWith("refs/") && ref.length > 5 && ref.length <= VEND_REF_MAX_BYTES && PRINTABLE.test(ref);
}

/** The short reason git shows after each rejected ref: printable ASCII, one line, at most 80 characters. */
export function gitRefReason(reason: VendReason): string {
  const why = reason === "pending" || reason === "no-approval" ? PENDING_REASON : `refused by Soleur: ${reason}`;
  return why.replace(/[^\x20-\x7e]/g, "?").slice(0, 80);
}

const reply = (contentType: GitReply["contentType"], parts: readonly Uint8Array[]): GitReply => ({ status: STATUS, contentType, body: concat(parts) });

/**
 * The receive-pack refusal or pending reply for `reason`. `push`: the parsed request, or null when it was not parsed (git's
 * defaults are assumed then: side-band-64k, and side-band 3). Null when the caller keeps the 403 text (see the header).
 */
export function receivePackReply(text: string, reason: VendReason, push: PushReplyShape | null): GitReply | null {
  const fatal = (packetMax: number) => reply(GIT_RECEIVE_PACK_RESULT, [...bandFrames(3, textLine(text), packetMax), FLUSH]);
  // Not parsed, or no ref update (so no capability list either: it rides on the first update): git's defaults.
  if (push === null || push.refs.length === 0) return fatal(PKT_MAX);
  const caps = new Set(push.capabilities);
  const packetMax = caps.has("side-band-64k") ? PKT_MAX : caps.has("side-band") ? SIDE_BAND_MAX : 0;
  // T2: without report-status, any 200 (band 3 included) advances the agent's tracking ref; the 403 does not.
  if (!(caps.has("report-status") || caps.has("report-status-v2"))) return null;
  // T4: past the update bound, one message, never one `ng` line per ref.
  const echo = push.refs.length <= VEND_PUSH_MAX_UPDATES && push.refs.every(isEchoableRef);
  if (packetMax === 0 && !echo) return null;
  if (!echo) return fatal(packetMax);
  const why = gitRefReason(reason);
  const status = concat([pktLine(UTF8.encode("unpack ok\n")), ...push.refs.map((ref) => pktLine(UTF8.encode(`ng ${ref} ${why}\n`))), FLUSH]);
  // T2: report-status without side-band: the plain stream, no band byte.
  if (packetMax === 0) return reply(GIT_RECEIVE_PACK_RESULT, [status]);
  return reply(GIT_RECEIVE_PACK_RESULT, [...bandFrames(2, textLine(text), packetMax), ...bandFrames(1, status, packetMax), FLUSH]);
}

/** The upload-pack refusal: one `ERR <text>` pkt-line. */
export function uploadPackReply(text: string): GitReply {
  return reply(GIT_UPLOAD_PACK_RESULT, [pktLine(concat([UTF8.encode("ERR "), textLine(text)]))]);
}
