/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Self-Contained Multi-Encoding
 * Canary Scanner with Mandatory Planted Positive-Control Verification (`S6-2`, `S6-6`).
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Zero production or cross-spike imports, zero real credentials.
 */

export interface CanaryNeedle {
  readonly label: string;
  readonly raw: string;
}

export interface CanaryScanSurface {
  readonly name: string;
  readonly content: string;
}

export type CanaryEncoding = "raw" | "base64" | "base64url" | "hex" | "url";

export interface CanaryScanHit {
  readonly surface: string;
  readonly label: string;
  readonly encoding: CanaryEncoding;
}

export interface CanaryScanResult {
  readonly scannedSurfaceCount: number;
  readonly scannedByteCount: number;
  readonly positiveControlFound: boolean;
  readonly positiveControlSurfaces: readonly string[];
  readonly canaryHits: readonly CanaryScanHit[];
  readonly passed: boolean;
}

/**
 * Expands every canary into raw, 0/1/2-byte phase-shifted base64 & base64url interior
 * slices (catching Basic/Bearer-prefixed or mid-stream encodings), lowercase+uppercase
 * hex, and URL-encoded forms so exfil cannot evade literal-only scanning.
 */
export function expandCanaryVariants(needle: CanaryNeedle): readonly {
  readonly label: string;
  readonly encoding: CanaryEncoding;
  readonly value: string;
}[] {
  const seen = new Set<string>();
  const variants: { label: string; encoding: CanaryEncoding; value: string }[] = [];
  const push = (encoding: CanaryEncoding, value: string): void => {
    if (value.length === 0) return;
    const key = `${encoding}:${value}`;
    if (seen.has(key)) return;
    seen.add(key);
    variants.push({ label: needle.label, encoding, value });
  };

  push("raw", needle.raw);

  const rawBuf = Buffer.from(needle.raw, "utf8");
  const b64Aligned0 = rawBuf.toString("base64").replace(/=+$/, "");
  if (b64Aligned0.length >= 12 && b64Aligned0 !== needle.raw) {
    push("base64", b64Aligned0);
    const b64Url0 = b64Aligned0.replace(/\+/g, "-").replace(/\//g, "_");
    if (b64Url0 !== b64Aligned0) push("base64url", b64Url0);
  }

  if (rawBuf.length >= 9) {
    for (const prefixLen of [0, 1, 2]) {
      const padded = Buffer.concat([Buffer.alloc(prefixLen, 0x41), rawBuf]);
      const fullB64 = padded.toString("base64");
      const startChars = prefixLen === 0 ? 0 : 4;
      const endChars = Math.floor(padded.length / 3) * 4;
      const interior = fullB64.slice(startChars, endChars);
      if (interior.length >= 12) {
        push("base64", interior);
        const interiorUrl = interior.replace(/\+/g, "-").replace(/\//g, "_");
        if (interiorUrl !== interior) push("base64url", interiorUrl);
      }
    }
  }

  const hexLower = rawBuf.toString("hex");
  if (hexLower.length >= 16) {
    push("hex", hexLower);
    const hexUpper = hexLower.toUpperCase();
    if (hexUpper !== hexLower) push("hex", hexUpper);
  }

  const urlEnc = encodeURIComponent(needle.raw);
  if (urlEnc !== needle.raw) {
    push("url", urlEnc);
    const urlEncLower = urlEnc.replace(/%[0-9A-F]{2}/g, (m) => m.toLowerCase());
    if (urlEncLower !== urlEnc) push("url", urlEncLower);
  }

  return variants;
}

/**
 * Scans `surfaces` for every canary variant AND requires `plantedControlToken` to be
 * detected in at least one scanned surface so a blind/vacuous scanner fails closed.
 */
export function scanSurfacesForCanaries(opts: {
  readonly surfaces: readonly CanaryScanSurface[];
  readonly canaries: readonly CanaryNeedle[];
  readonly plantedControlToken: string;
}): CanaryScanResult {
  if (!opts.plantedControlToken || opts.plantedControlToken.length < 8) {
    throw new Error("canary-scanner: plantedControlToken must be >= 8 characters");
  }
  if (opts.canaries.length === 0) {
    throw new Error("canary-scanner: canaries list must be non-empty");
  }
  for (const c of opts.canaries) {
    if (Buffer.byteLength(c.raw, "utf8") < 9) {
      throw new Error(`canary-scanner: canary "${c.label}" must be >= 9 bytes for full multi-encoding coverage`);
    }
    if (c.raw === opts.plantedControlToken) {
      throw new Error(`canary-scanner: canary "${c.label}" must be distinct from plantedControlToken`);
    }
  }

  const expanded = opts.canaries.flatMap(expandCanaryVariants);
  const hits: CanaryScanHit[] = [];
  const controlSurfaces: string[] = [];
  let scannedByteCount = 0;

  for (const surface of opts.surfaces) {
    scannedByteCount += Buffer.byteLength(surface.content, "utf8");
    if (surface.content.includes(opts.plantedControlToken)) {
      controlSurfaces.push(surface.name);
    }
    for (const v of expanded) {
      if (v.value.length > 0 && surface.content.includes(v.value)) {
        hits.push({
          surface: surface.name,
          label: v.label,
          encoding: v.encoding,
        });
      }
    }
  }

  const positiveControlFound = controlSurfaces.length > 0;
  return {
    scannedSurfaceCount: opts.surfaces.length,
    scannedByteCount,
    positiveControlFound,
    positiveControlSurfaces: controlSurfaces,
    canaryHits: hits,
    passed: positiveControlFound && hits.length === 0,
  };
}
