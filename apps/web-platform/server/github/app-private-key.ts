import { createPrivateKey, createSign } from "crypto";
import { createChildLogger } from "../logger";
import { reportSilentFallback } from "../observability";

const log = createChildLogger("github-app-credentials");
const pemShapeWarned: Record<AppKind, boolean> = {
  ops: false,
  customer: false,
};

// Canonicalize the GitHub App private key to a clean LF-only PKCS#8 PEM BEFORE
// handing it to @octokit/app. Shared by every `new App({ privateKey })` site
// (createProbeOctokit / createAppJwtOctokit in probe-octokit.ts, and the
// founder-facing createGitHubAppClient in app-client.ts) so they all mint JWTs
// from the same normalized key.
//
// @octokit/app mints its App JWT via universal-github-app-jwt@2.2.2, whose
// getDERfromPEM() does `pem.trim().split("\n").slice(1,-1).join("")` + atob.
// That extraction corrupts the DER when the PEM carries CRLF line endings
// (every body line keeps a trailing \r) or arrives as a single line with
// literal `\n` separators (a common Doppler/Docker env-var encoding) —
// surfacing as GitHub's opaque "A JSON web token could not be decoded"
// (Sentry 4e6a3003…). On the Node runtime the library already auto-converts
// PKCS#1→PKCS#8 itself, so format is not the operative bug; line endings are.
//
// Node's createPrivateKey().export() is whitespace/format-tolerant (the same
// crypto module the sibling github-app.ts signs through) and re-emits exactly
// the one-header / body / one-footer single-trailing-LF PEM that slice(1,-1)
// expects — fixing CRLF and escaped-\n while harmlessly normalizing PKCS#1 too.
export function normalizeAppPrivateKey(raw: string): string {
  const pem = raw.replace(/\\n/g, "\n"); // expand escaped \n (env/Doppler)
  return createPrivateKey(pem)
    .export({ type: "pkcs8", format: "pem" })
    .toString();
}

// Canonicalize + validate the GitHub App ID before it becomes the JWT `iss`.
// Shared by every `new App({ appId })` site (createProbeOctokit /
// createAppJwtOctokit in probe-octokit.ts, createGitHubAppClient in
// app-client.ts) and by the hand-rolled signer's getAppId() in github-app.ts,
// so all App-JWT paths derive `iss` from the same validated value.
//
// @octokit/app and universal-github-app-jwt@2.2.2 accept `appId: number | string`
// and NEVER validate it (types: `appId?: number | string`); the library sets
// `iss: id` verbatim. So a whitespace-laden or client-id-shaped GITHUB_APP_ID is
// silently signed into the JWT, and GitHub is the only validator — it returns the
// opaque "A JSON web token could not be decoded" with no hint at the cause.
// Sentry 00bdfdf1… fired on a prod GITHUB_APP_ID of "3261325\n" (correct numeric
// App ID, trailing newline). normalizeAppPrivateKey fixes the KEY; this guard is
// the only pre-GitHub catch point for the APP ID.
//
// Whitespace surrounding an otherwise-numeric value is RECOVERABLE — trimmed and
// used (matching normalizeAppPrivateKey's silent \n-expansion). A non-numeric
// value (the client_id-confusion class) is UNRECOVERABLE — thrown loud and
// self-explaining so the next recurrence reads its own cause instead of GitHub's
// opaque error.
export function readAppId(raw: string, envName = "GITHUB_APP_ID"): string {
  const id = raw.trim();
  if (!/^[0-9]+$/.test(id)) {
    const shape = /^Iv\d/.test(id)
      ? "a client_id-shaped value — this looks like the GitHub App's client_id, not its numeric App ID"
      : id.length === 0
        ? "an empty/whitespace-only value"
        : "a non-numeric value";
    throw new Error(
      `${envName} must be the numeric GitHub App ID (e.g. "3261325"), got ${shape}. ` +
        `A non-numeric App ID is signed verbatim into the JWT \`iss\` and GitHub ` +
        `rejects it as the opaque "A JSON web token could not be decoded".`,
    );
  }
  return id;
}

/** Thrown when required credentials for a GitHub App kind are absent or collide. */
export class AppCredentialsMissingError extends Error {
  constructor(
    public readonly kind: AppKind,
    public readonly envVar: string,
    message: string,
  ) {
    super(message);
    this.name = "AppCredentialsMissingError";
  }
}

/** The two GitHub Apps whose credentials must never be substituted. */
export type AppKind = "ops" | "customer";

/** Static App slugs used where a network lookup would weaken fail-closed behavior. */
export const APP_SLUG_LITERAL: Record<AppKind, string> = {
  ops: "soleur-ai",
  customer: "soleur-customer",
};

/** Credentials for exactly one App kind. */
export interface AppCredentials {
  appId: string;
  privateKey: string;
}

const APP_ENV: Record<AppKind, { id: string; privateKey: string }> = {
  ops: { id: "GITHUB_APP_ID", privateKey: "GITHUB_APP_PRIVATE_KEY" },
  customer: {
    id: "CUSTOMER_GITHUB_APP_ID",
    privateKey: "CUSTOMER_GITHUB_APP_PRIVATE_KEY",
  },
};

function readRequiredEnv(kind: AppKind, name: string): string {
  const value = process.env[name];
  if (!value) {
    const err = new AppCredentialsMissingError(kind, name, `${name} is not set`);
    reportSilentFallback(
      { name: err.name, message: err.message },
      {
        feature: "github-app",
        op: "app-credentials-missing",
        tags: { kind },
        extra: { kind, envVar: name },
        message: "GitHub App credentials missing at call time",
      },
    );
    throw err;
  }
  return value;
}

/**
 * Read and normalize only the requested App kind's credentials.
 * @throws when either credential is absent, or customer and ops ids are equal.
 */
export function appCredentials(kind: AppKind): AppCredentials {
  const names = APP_ENV[kind];
  const appId = readAppId(readRequiredEnv(kind, names.id), names.id);
  const trimmedOpsId = process.env.GITHUB_APP_ID?.trim();
  if (kind === "customer" && trimmedOpsId && appId === trimmedOpsId) {
    const err = new AppCredentialsMissingError(
      kind,
      names.id,
      "CUSTOMER_GITHUB_APP_ID must differ from GITHUB_APP_ID",
    );
    reportSilentFallback(
      { name: err.name, message: err.message },
      {
        feature: "github-app",
        op: "app-credentials-missing",
        tags: { kind },
        extra: { kind, envVar: names.id },
        message: "Customer GitHub App ID collides with ops GitHub App ID",
      },
    );
    throw err;
  }
  const rawPrivateKey = readRequiredEnv(kind, names.privateKey);
  const pem = rawPrivateKey.replace(/\\n/g, "\n");
  if (!pemShapeWarned[kind] && !/^-----BEGIN (RSA )?PRIVATE KEY-----/.test(pem)) {
    pemShapeWarned[kind] = true;
    log.warn(
      { kind, rawLength: pem.length, hasBeginMarker: pem.includes("-----BEGIN") },
      "PEM does not start with expected header — key may be corrupted",
    );
  }
  return {
    appId,
    privateKey: normalizeAppPrivateKey(rawPrivateKey),
  };
}

function base64url(input: Buffer): string {
  return input
    .toString("base64")
    .replace(/=/g, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

/** Mint an RS256 App JWT using only the requested kind's credentials. */
export function createAppJwt(kind: AppKind): string {
  const { appId, privateKey } = appCredentials(kind);
  const now = Math.floor(Date.now() / 1000);
  const header = base64url(
    Buffer.from(JSON.stringify({ alg: "RS256", typ: "JWT" })),
  );
  const payload = base64url(
    Buffer.from(
      JSON.stringify({ iss: appId, iat: now - 60, exp: now + 9 * 60 }),
    ),
  );
  const signingInput = `${header}.${payload}`;
  const signer = createSign("RSA-SHA256");
  signer.update(signingInput);
  signer.end();
  return `${signingInput}.${base64url(signer.sign(privateKey))}`;
}
