/**
 * A live broker session's two files in the tenant workspace (#11637 PR-3b2, F95; CTO fork 9; review B1, B2; CLO L22, L28(a)):
 *
 *   - the fixed-body askpass `.soleur-askpass.sh`. Shared by every session of the workspace on purpose: its body is
 *     byte-identical and token-free (it prints `GIT_INSTALLATION_TOKEN`, here the stand-in), so a rewrite by another session
 *     changes nothing;
 *   - the CA bundle: the system roots plus this session's CA, at a RANDOM name `.soleur-session-ca-<32 hex>.pem`. Each chain
 *     mints its own CA, so a shared name would let a second session in the workspace replace the first one's trust
 *     (data-integrity P2-1). The name carries no conversation, workspace or user id (CLO L28(a): without `.git` the file sits
 *     in the working tree and could be committed). It is kept here, per session, and removed at teardown.
 *
 * Why a bundle and not the session CA alone (design-architecture P2-1): `gh` is a Go binary and reads only `SSL_CERT_FILE` /
 * `SSL_CERT_DIR`, and `GIT_SSL_CAINFO` REPLACES libcurl's roots. Both must still trust every host that is not an inject host
 * (the forwarder sends those to the gateway untouched), so the file is the system store with the session CA appended. The same
 * path is `SSL_CERT_FILE`, `GIT_SSL_CAINFO` and `NODE_EXTRA_CA_CERTS` (`buildAgentEnv`'s brokerLive row).
 *
 * Both files go through `writeSessionFileSafely` (no symlink is ever followed; security F-1).
 */
import { readFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { writeAskpassScriptTo } from "./git-auth";
import { reportSilentFallback } from "./observability";
import { removeSessionFile, sessionFileDir, writeSessionFileSafely } from "./session-file-write";

/** Debian/Ubuntu (the runtime image is node:24-trixie-slim with `ca-certificates`), then the RHEL spelling. */
export const SYSTEM_CA_BUNDLE_PATHS: readonly string[] = ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt"];

/** The shared askpass name (see the header). */
export const BROKER_ASKPASS_NAME = ".soleur-askpass.sh";

/** The system roots followed by the session CA. Throws (code ENOENT) when no readable system bundle holds a certificate. */
export function brokerCaBundle(caCertPem: string, systemCaPaths: readonly string[] = SYSTEM_CA_BUNDLE_PATHS): string {
  for (const p of systemCaPaths) {
    let roots: string;
    try {
      roots = readFileSync(p, "utf8");
    } catch {
      continue;
    }
    if (roots.includes("-----BEGIN CERTIFICATE-----")) return `${roots.trimEnd()}\n${caCertPem.trim()}\n`;
  }
  throw Object.assign(new Error("no system CA bundle"), { code: "ENOENT" });
}

export interface BrokerSessionFiles {
  askpassPath: string;
  caBundlePath: string;
}

// The live session's CA copy, keyed by (user, conversation), for teardown.
const caCopies = new Map<string, string>();
const keyOf = (userId: string, conversationId: string) => `${userId}:${conversationId}`;

/**
 * Write the askpass and a fresh CA bundle for a live chain, and remember the bundle for teardown (an earlier copy of the
 * same session is removed). Null on any failure, reported as `broker-session-files` with the workspace id and the errno
 * name only (CLO L22: the raw error names a workspace file path, so it is never sent).
 */
export function prepareBrokerSessionFiles(s: {
  userId: string;
  conversationId: string;
  workspaceId: string;
  workspacePath: string;
  caCertPem: string;
  systemCaPaths?: readonly string[];
}): BrokerSessionFiles | null {
  try {
    const dir = sessionFileDir(s.workspacePath);
    const askpassPath = writeAskpassScriptTo(dir, BROKER_ASKPASS_NAME);
    const name = `.soleur-session-ca-${randomBytes(16).toString("hex")}.pem`;
    const caBundlePath = writeSessionFileSafely(dir, name, brokerCaBundle(s.caCertPem, s.systemCaPaths), 0o644);
    const key = keyOf(s.userId, s.conversationId);
    const earlier = caCopies.get(key);
    if (earlier !== undefined && earlier !== caBundlePath) removeSessionFile(earlier);
    caCopies.set(key, caBundlePath);
    return { askpassPath, caBundlePath };
  } catch (err) {
    const code = (err as NodeJS.ErrnoException)?.code;
    reportSilentFallback(null, {
      feature: "cc-dispatcher",
      op: "broker-session-files",
      extra: { workspaceId: s.workspaceId, code: typeof code === "string" ? code : null },
      message: "credential-broker: session askpass or CA copy could not be written; the chain is disposed",
    });
    return null;
  }
}

/** Teardown: remove this session's CA copy (the shared askpass stays). Idempotent, never throws. */
export function releaseBrokerSessionCa(userId: string, conversationId: string): void {
  const key = keyOf(userId, conversationId);
  const path = caCopies.get(key);
  if (path === undefined) return;
  caCopies.delete(key);
  removeSessionFile(path);
}

/** Test seam: forget every recorded copy (files are left to the test's own tmp cleanup). */
export function __resetBrokerSessionFilesForTests(): void {
  caCopies.clear();
}
