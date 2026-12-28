/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Fail-Closed TLS ClientHello SNI Parser
 * & Multi-Record / Multi-Chunk Reassembler.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Closes the legacy fail-open gaps in `apps/web-platform/infra/egress-forwarder.mjs`
 * and blocks TLS 1.3 Encrypted Client Hello (`0xfe0d`) / ESNI (`0xffce`) outer-SNI bypasses.
 */
import { normalizeCanonicalHost } from "./cidr-policy";

export const DEFAULT_MAX_CLIENT_HELLO_BYTES = 16_384;
const TLS_CONTENT_TYPE_HANDSHAKE = 0x16;
const TLS_HANDSHAKE_CLIENT_HELLO = 0x01;
const TLS_EXT_SERVER_NAME = 0x0000;
const TLS_EXT_ENCRYPTED_CLIENT_HELLO = 0xfe0d;
const TLS_EXT_LEGACY_ESNI = 0xffce;
const TLS_SNI_HOST_NAME_TYPE = 0x00;

export type ClientHelloSniErrorReason =
  | "sni_non_tls"
  | "sni_non_client_hello"
  | "sni_missing"
  | "sni_duplicate"
  | "sni_invalid"
  | "sni_ech_denied"
  | "sni_malformed"
  | "sni_oversized";

export type ClientHelloParseResult =
  | { readonly status: "need_more" }
  | { readonly status: "ok"; readonly sni: string }
  | { readonly status: "error"; readonly reason: ClientHelloSniErrorReason };

/** Reads 4 header bytes across `fragments` without allocating a full `Buffer.concat`. */
function readFirstFourBytes(fragments: readonly Buffer[]): readonly [number, number, number, number] {
  const out = [0, 0, 0, 0];
  let filled = 0;
  for (const frag of fragments) {
    for (let i = 0; i < frag.length && filled < 4; i += 1) {
      out[filled] = frag[i];
      filled += 1;
    }
    if (filled === 4) break;
  }
  return [out[0], out[1], out[2], out[3]];
}

/**
 * Incrementally parses raw TCP bytes into one or more contiguous TLS Handshake (`0x16`)
 * records, reassembles the ClientHello (`0x01`) handshake message across record boundaries,
 * rejects ECH (`0xfe0d`) / ESNI (`0xffce`), and strictly validates the single `server_name` entry.
 */
export function parseClientHelloBuffer(
  buf: Buffer,
  maxBytes: number = DEFAULT_MAX_CLIENT_HELLO_BYTES,
): ClientHelloParseResult {
  if (buf.length > maxBytes) {
    return { status: "error", reason: "sni_oversized" };
  }
  if (buf.length === 0) {
    return { status: "need_more" };
  }
  if (buf[0] !== TLS_CONTENT_TYPE_HANDSHAKE) {
    return { status: "error", reason: "sni_non_tls" };
  }
  if (buf.length < 5) {
    return { status: "need_more" };
  }

  let offset = 0;
  const fragments: Buffer[] = [];
  let totalFragmentBytes = 0;
  let declaredHandshakeTotal: number | null = null;

  while (offset < buf.length) {
    if (buf.length - offset < 5) {
      if (declaredHandshakeTotal !== null && totalFragmentBytes >= declaredHandshakeTotal) {
        break;
      }
      return { status: "need_more" };
    }
    const contentType = buf[offset];
    if (contentType !== TLS_CONTENT_TYPE_HANDSHAKE) {
      if (declaredHandshakeTotal !== null && totalFragmentBytes >= declaredHandshakeTotal) {
        break;
      }
      return { status: "error", reason: "sni_non_tls" };
    }
    const major = buf[offset + 1];
    const minor = buf[offset + 2];
    if (major !== 0x03 || minor > 0x04) {
      return { status: "error", reason: "sni_non_tls" };
    }
    const recordLen = buf.readUInt16BE(offset + 3);
    if (recordLen === 0 || recordLen > 16_384) {
      return { status: "error", reason: "sni_malformed" };
    }
    const recordEnd = offset + 5 + recordLen;
    if (recordEnd > buf.length) {
      return { status: "need_more" };
    }
    const frag = buf.subarray(offset + 5, recordEnd);
    fragments.push(frag);
    totalFragmentBytes += frag.length;
    offset = recordEnd;

    if (declaredHandshakeTotal === null && totalFragmentBytes >= 4) {
      const [h0, h1, h2, h3] = readFirstFourBytes(fragments);
      if (h0 !== TLS_HANDSHAKE_CLIENT_HELLO) {
        return { status: "error", reason: "sni_non_client_hello" };
      }
      const hsLen = (h1 << 16) | (h2 << 8) | h3;
      if (hsLen < 38 || hsLen > maxBytes) {
        return { status: "error", reason: "sni_malformed" };
      }
      declaredHandshakeTotal = 4 + hsLen;
    }

    if (declaredHandshakeTotal !== null && totalFragmentBytes >= declaredHandshakeTotal) {
      break;
    }
  }

  if (declaredHandshakeTotal === null || totalFragmentBytes < declaredHandshakeTotal) {
    return { status: "need_more" };
  }

  const handshake =
    fragments.length === 1
      ? fragments[0].subarray(0, declaredHandshakeTotal)
      : Buffer.concat(fragments, totalFragmentBytes).subarray(0, declaredHandshakeTotal);
  return parseClientHelloHandshakeBody(handshake.subarray(4));
}

function parseClientHelloHandshakeBody(body: Buffer): ClientHelloParseResult {
  if (body.length < 35) {
    return { status: "error", reason: "sni_malformed" };
  }
  let pos = 34;

  const sessionIdLen = body[pos];
  pos += 1 + sessionIdLen;
  if (pos + 2 > body.length) return { status: "error", reason: "sni_malformed" };

  const cipherSuitesLen = body.readUInt16BE(pos);
  pos += 2 + cipherSuitesLen;
  if (cipherSuitesLen < 2 || cipherSuitesLen % 2 !== 0 || pos + 1 > body.length) {
    return { status: "error", reason: "sni_malformed" };
  }

  const compressionLen = body[pos];
  pos += 1 + compressionLen;
  if (compressionLen < 1 || pos > body.length) {
    return { status: "error", reason: "sni_malformed" };
  }

  if (pos === body.length) {
    return { status: "error", reason: "sni_missing" };
  }
  if (pos + 2 > body.length) {
    return { status: "error", reason: "sni_malformed" };
  }

  const extensionsLen = body.readUInt16BE(pos);
  pos += 2;
  const extensionsEnd = pos + extensionsLen;
  if (extensionsEnd !== body.length) {
    return { status: "error", reason: "sni_malformed" };
  }

  let sniExtCount = 0;
  let extractedHost: string | null = null;

  while (pos < extensionsEnd) {
    if (pos + 4 > extensionsEnd) return { status: "error", reason: "sni_malformed" };
    const extType = body.readUInt16BE(pos);
    const extLen = body.readUInt16BE(pos + 2);
    pos += 4;
    if (pos + extLen > extensionsEnd) return { status: "error", reason: "sni_malformed" };

    if (extType === TLS_EXT_ENCRYPTED_CLIENT_HELLO || extType === TLS_EXT_LEGACY_ESNI) {
      return { status: "error", reason: "sni_ech_denied" };
    }

    if (extType === TLS_EXT_SERVER_NAME) {
      sniExtCount += 1;
      if (sniExtCount > 1) {
        return { status: "error", reason: "sni_duplicate" };
      }
      const extBuf = body.subarray(pos, pos + extLen);
      if (extBuf.length < 2) return { status: "error", reason: "sni_malformed" };
      const listLen = extBuf.readUInt16BE(0);
      if (listLen + 2 !== extBuf.length || listLen === 0) {
        return { status: "error", reason: "sni_malformed" };
      }
      let sPos = 2;
      let hostEntryCount = 0;
      while (sPos < extBuf.length) {
        if (sPos + 3 > extBuf.length) return { status: "error", reason: "sni_malformed" };
        const nameType = extBuf[sPos];
        const nameLen = extBuf.readUInt16BE(sPos + 1);
        sPos += 3;
        if (sPos + nameLen > extBuf.length || nameLen === 0) {
          return { status: "error", reason: "sni_malformed" };
        }
        if (nameType !== TLS_SNI_HOST_NAME_TYPE) {
          return { status: "error", reason: "sni_invalid" };
        }
        hostEntryCount += 1;
        if (hostEntryCount > 1) {
          return { status: "error", reason: "sni_duplicate" };
        }
        extractedHost = extBuf.subarray(sPos, sPos + nameLen).toString("latin1");
        sPos += nameLen;
      }
    }

    pos += extLen;
  }

  if (extractedHost === null) {
    return { status: "error", reason: "sni_missing" };
  }
  const norm = normalizeCanonicalHost(extractedHost);
  if (!norm.ok) {
    return { status: "error", reason: "sni_invalid" };
  }
  return { status: "ok", sni: norm.host };
}

/** One-shot helper for complete buffers (treats truncated buffer as `sni_malformed`). */
export function extractClientHelloSni(
  buf: Buffer,
  maxBytes: number = DEFAULT_MAX_CLIENT_HELLO_BYTES,
): Exclude<ClientHelloParseResult, { readonly status: "need_more" }> {
  const res = parseClientHelloBuffer(buf, maxBytes);
  if (res.status === "need_more") {
    return { status: "error", reason: "sni_malformed" };
  }
  return res;
}
