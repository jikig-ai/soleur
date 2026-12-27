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
  readonly encoding: "raw" | "base64" | "url";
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
 * Generates all encoded variants of a secret needle (raw, base64, URL-encoded)
 * so an attacker or serializer cannot smuggle a secret past a literal-only scan.
 */
function expandNeedleVariants(needle: SecretNeedle): readonly {
  readonly label: string;
  readonly encoding: "raw" | "base64" | "url";
  readonly value: string;
}[] {
  const variants: { label: string; encoding: "raw" | "base64" | "url"; value: string }[] = [
    { label: needle.label, encoding: "raw", value: needle.raw },
  ];
  const b64 = Buffer.from(needle.raw, "utf8").toString("base64").replace(/=+$/, "");
  if (b64.length >= 12 && b64 !== needle.raw) {
    variants.push({ label: needle.label, encoding: "base64", value: b64 });
  }
  const urlEnc = encodeURIComponent(needle.raw);
  if (urlEnc !== needle.raw) {
    variants.push({ label: needle.label, encoding: "url", value: urlEnc });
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
