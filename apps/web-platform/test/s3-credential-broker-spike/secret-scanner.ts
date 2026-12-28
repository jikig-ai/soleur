/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Live Secret & Log Scanner
 * with Mandatory Planted Positive-Control Verification (`S3-6`, `S3-8`).
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero real credentials.
 */

export interface SecretNeedle {
  readonly label: string;
  readonly raw: string;
}

export interface SecretScanSurface {
  readonly name: string;
  readonly content: string;
}

export interface SecretScanHit {
  readonly surface: string;
  readonly label: string;
  readonly encoding: "raw" | "base64" | "base64url" | "hex" | "url";
}

export interface SecretScanResult {
  readonly scannedSurfaceCount: number;
  readonly scannedByteCount: number;
  readonly positiveControlFound: boolean;
  readonly positiveControlSurfaces: readonly string[];
  readonly secretHits: readonly SecretScanHit[];
  readonly passed: boolean;
}

/**
 * Generates all encoded variants of a secret needle (raw, 0/1/2-byte phase-aligned
 * interior base64 & base64url slices so Basic/Bearer prefixed encodings are caught,
 * hex, and URL-encoded) so an attacker or serializer cannot smuggle a secret past
 * a literal-only scan.
 */
function expandNeedleVariants(needle: SecretNeedle): readonly {
  readonly label: string;
  readonly encoding: "raw" | "base64" | "base64url" | "hex" | "url";
  readonly value: string;
}[] {
  const seen = new Set<string>();
  const variants: { label: string; encoding: "raw" | "base64" | "base64url" | "hex" | "url"; value: string }[] = [];
  const push = (encoding: "raw" | "base64" | "base64url" | "hex" | "url", value: string): void => {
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
  // Phase-shifted base64/base64url interior substrings (offsets 0, 1, 2) catch Basic/Bearer-prefixed
  // encodings such as base64("x-access-token:" + secret) or base64("Bearer " + secret).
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

  const hex = rawBuf.toString("hex");
  if (hex.length >= 16) {
    push("hex", hex);
  }

  const urlEnc = encodeURIComponent(needle.raw);
  if (urlEnc !== needle.raw) {
    push("url", urlEnc);
  }
  return variants;
}

/**
 * Scans `surfaces` for every decoy secret (raw, base64, and URL-encoded forms) AND
 * verifies that the `plantedControlToken` IS detected so a vacuous/blind scanner fails closed.
 */
export function scanSurfacesForSecrets(opts: {
  readonly surfaces: readonly SecretScanSurface[];
  readonly secrets: readonly SecretNeedle[];
  readonly plantedControlToken: string;
}): SecretScanResult {
  if (!opts.plantedControlToken || opts.plantedControlToken.length < 8) {
    throw new Error("secret-scanner: plantedControlToken must be >= 8 characters");
  }
  if (opts.secrets.length === 0) {
    throw new Error("secret-scanner: secrets list must be non-empty");
  }

  const expanded = opts.secrets.flatMap(expandNeedleVariants);
  const hits: SecretScanHit[] = [];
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
    secretHits: hits,
    passed: positiveControlFound && hits.length === 0,
  };
}
