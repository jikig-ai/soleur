/**
 * What git shows the agent for a smart-HTTP POST reply (#11637 PR-3b1, CTO R1; test side only). The conformance rows assert
 * these lines, never the raw body: a reply git cannot read (a bare `ERR` on receive-pack, a length that counts characters
 * instead of bytes, a missing flush) decodes to the error git prints, so the row fails.
 *
 * Measured against git 2.56.1 (review of #13848, agentnative seat E1, and `git-reply-real-git.test.ts`, which drives real git
 * against the core's replies and compares its output with this decoder):
 *
 * - receive-pack result, side-band: band 2 text is printed as `remote: <line>` per line (a line split across frames is joined,
 *   as git's demultiplexer keeps a partial line); band 3 is printed as `remote: <text>` and git then dies with
 *   `fatal: the remote end hung up unexpectedly`; band 1 carries the report-status stream, whose `ng <ref> <reason>` lines git
 *   prints as `! [remote rejected] <src> -> <dst> (<reason>)` (here: `! [remote rejected] <ref> (<reason>)`, the ref as the
 *   server named it); any other band is `send-pack: protocol error: bad band #<n>`.
 * - receive-pack result, no side-band (the push asked for report-status alone; CTO T2): the report-status stream itself, with
 *   no band byte, each `ng` line printed as above (the agentnative seat's srv2.py measurement). `sideBand` says which the push
 *   negotiated; unset, it is read from the first pkt-line (a plain stream starts `unpack `, a band frame with its band byte).
 * - upload-pack result: a first pkt-line `ERR <text>` is `fatal: remote error: <text>`.
 *
 * Synthesized data only; no I/O.
 */

export const GIT_RECEIVE_PACK_RESULT = "application/x-git-receive-pack-result";
export const GIT_UPLOAD_PACK_RESULT = "application/x-git-upload-pack-result";
export type GitResultType = typeof GIT_RECEIVE_PACK_RESULT | typeof GIT_UPLOAD_PACK_RESULT;
export const isGitResultType = (t: string): t is GitResultType => t === GIT_RECEIVE_PACK_RESULT || t === GIT_UPLOAD_PACK_RESULT;

const HUNG_UP = "fatal: the remote end hung up unexpectedly";

type Pkt = { kind: "flush" } | { kind: "data"; payload: Buffer };

/** Pkt-lines until the first flush (inclusive) or the end; an error line when git would refuse the framing. */
function readPkts(b: Buffer): { pkts: Pkt[]; error: string | null } {
  const pkts: Pkt[] = [];
  let off = 0;
  while (off < b.length) {
    const hex = b.subarray(off, off + 4).toString("latin1");
    if (hex.length < 4) return { pkts, error: HUNG_UP };
    if (!/^[0-9a-f]{4}$/.test(hex)) return { pkts, error: `fatal: protocol error: bad line length character: ${hex}` };
    const len = Number.parseInt(hex, 16);
    if (len === 0) {
      pkts.push({ kind: "flush" });
      return { pkts, error: null };
    }
    if (len < 4) return { pkts, error: `fatal: protocol error: bad line length ${len}` };
    if (off + len > b.length) return { pkts, error: HUNG_UP };
    pkts.push({ kind: "data", payload: b.subarray(off + 4, off + len) });
    off += len;
  }
  return { pkts, error: HUNG_UP };
}

const utf8 = (b: Buffer): string => b.toString("utf8");

/** The report-status stream (band 1): `unpack ok`, then `ng` / `ok` lines, then a flush. */
function reportLines(stream: Buffer): string[] {
  const { pkts, error } = readPkts(stream);
  if (error !== null) return [error];
  const lines = pkts.filter((p): p is Extract<Pkt, { kind: "data" }> => p.kind === "data").map((p) => utf8(p.payload).replace(/\n$/, ""));
  if (lines.length === 0) return [HUNG_UP];
  const out: string[] = [];
  if (lines[0] !== "unpack ok") out.push(`error: unpack failed: ${lines[0].replace(/^unpack /, "")}`);
  for (const l of lines.slice(1)) {
    const ng = /^ng (\S+) (.*)$/.exec(l);
    if (ng) out.push(`! [remote rejected] ${ng[1]} (${ng[2]})`);
    else if (!/^ok \S+$/.test(l) && !l.startsWith("option ")) out.push(`error: invalid ref status from remote: ${l}`);
  }
  return out;
}

function receivePack(body: Buffer): string[] {
  const shown: string[] = [];
  let partial: string | null = null;
  const progress = (text: string) => {
    const parts = text.split(/[\n\r]/);
    for (let i = 0; i < parts.length - 1; i++) {
      shown.push(`remote: ${(partial ?? "") + parts[i]}`.trimEnd());
      partial = null;
    }
    const last = parts[parts.length - 1];
    if (last !== "") partial = (partial ?? "") + last;
  };
  const endProgress = () => {
    if (partial !== null) shown.push(`remote: ${partial}`.trimEnd());
    partial = null;
  };
  const { pkts, error } = readPkts(body);
  const report: Buffer[] = [];
  for (const p of pkts) {
    if (p.kind === "flush") break;
    const band = p.payload[0];
    const data = p.payload.subarray(1);
    if (band === 1) report.push(data);
    else if (band === 2) progress(utf8(data));
    else if (band === 3) {
      endProgress();
      shown.push(`remote: ${utf8(data).replace(/\n$/, "")}`.trimEnd(), HUNG_UP);
      return shown;
    } else {
      endProgress();
      shown.push(`send-pack: protocol error: bad band #${band}`);
      return shown;
    }
  }
  endProgress();
  if (error !== null) return [...shown, error];
  return [...shown, ...reportLines(Buffer.concat(report))];
}

function uploadPack(body: Buffer): string[] {
  const { pkts, error } = readPkts(body);
  const first = pkts[0];
  if (first?.kind === "data" && first.payload.subarray(0, 4).toString("latin1") === "ERR ") {
    return [`fatal: remote error: ${utf8(first.payload.subarray(4)).replace(/\n$/, "")}`];
  }
  return [error ?? `fatal: unexpected upload-pack reply (${pkts.length} pkt-lines)`];
}

/** A plain report-status stream starts with the `unpack ` line; a side-band frame starts with its band byte. */
function looksPlain(b: Buffer): boolean {
  const first = readPkts(b).pkts[0];
  return first?.kind === "data" && first.payload.subarray(0, 7).toString("latin1") === "unpack ";
}

/** The lines git shows for a reply of `contentType` with `body`. `sideBand`: what the push negotiated (receive-pack only). */
export function gitShows(contentType: GitResultType, body: Uint8Array, opts: { sideBand?: boolean } = {}): string[] {
  const b = Buffer.from(body.buffer, body.byteOffset, body.byteLength);
  if (contentType !== GIT_RECEIVE_PACK_RESULT) return uploadPack(b);
  return (opts.sideBand ?? !looksPlain(b)) ? receivePack(b) : reportLines(b);
}
