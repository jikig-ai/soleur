/**
 * A live broker session's two files in the tenant workspace (#11637 PR-3b2, F95; CTO fork 9; review B1, B2; CLO L22, L28(a)):
 *
 *   - the fixed-body askpass `.soleur-askpass.sh`. Shared by every session of the workspace on purpose: its body is
 *     byte-identical and token-free (it prints `GIT_INSTALLATION_TOKEN`, here the stand-in), so a rewrite by another session
 *     changes nothing;
 *   - the CA bundle: the system roots plus this session's CA, at a RANDOM name `.soleur-session-ca-<32 hex>.pem`. Each chain
 *     mints its own CA, so a shared name would let a second session in the workspace replace the first one's trust
 *     (data-integrity P2-1). The name carries no conversation, workspace or user id (CLO L28(a): without `.git` the file sits
 *     in the working tree and could be committed). It is recorded per session and removed at an orderly teardown (the
 *     conversation close hook, which an orderly deploy or restart also runs). The record is in process memory (on
 *     `globalThis`, like the chain registry), so only a forced exit (SIGKILL, OOM) skips that teardown: the workspace's next
 *     `prepareBrokerSessionFiles` sweeps bundles in the directory that no live session of this process holds and that are
 *     older than `BROKER_CA_ORPHAN_AGE_MS` (review D-N1). Until then a left bundle stays, holding public certificates only.
 *
 * The sweep (review fr2 PF2-1, DI2-2; CTO fr2 R4) is synchronous and bounded: it reads at most `BROKER_CA_SWEEP_MAX_ENTRIES`
 * directory entries and handles (lstat, maybe unlink) at most `BROKER_CA_SWEEP_MAX_MATCHES` names that match the bundle
 * shape and are not held, so an agent that plants many names costs each chain start about 2.5 ms at most. It reads in
 * directory order, so planted names can keep it from reaching a real orphan; the cost of that is a leftover file of public
 * certificates only. The held check compares basenames, not paths: a `.git` swapped for a link after `sessionFileDir`'s check
 * can steer the sweep into a directory it reaches under another path (session-file-write.ts), and each name carries 128
 * random bits, so the basename alone identifies a held bundle wherever it is reached.
 *
 * Why a bundle and not the session CA alone (design-architecture P2-1): `gh` is a Go binary and reads only `SSL_CERT_FILE` /
 * `SSL_CERT_DIR`, and `GIT_SSL_CAINFO` REPLACES libcurl's roots. Both must still trust every host that is not an inject host
 * (the forwarder sends those to the gateway untouched), so the file is the system store with the session CA appended. The same
 * path is `SSL_CERT_FILE`, `GIT_SSL_CAINFO` and `NODE_EXTRA_CA_CERTS` (`buildAgentEnv`'s brokerLive row).
 *
 * Those trust keys also reach the Claude Code CLI process itself, not only its sandboxed tool children (CTO R7): the SDK
 * session's env is the CLI's env. The bundle is the system roots plus the session CA, so while it is intact the CLI's trust in
 * its model endpoint is unchanged. The bundle directory belongs to the workspace, not to the user, and the agent can write it
 * (CTO fr2 R3): an agent can break the model and git calls of its own session and of any other concurrent conversation in
 * that workspace, including another member's. That is availability only, never a leak; it adds nothing beyond the shared
 * working tree and `.git` every member's agent can already rewrite; and no other workspace is reachable now that the sweep's
 * held check uses basenames (ADR-325 amendment "Trust keys reach the CLI process"; whether the CLI reads the file only at
 * start is a #13946 measurement).
 *
 * Both files go through `writeSessionFileSafely`: no symlink at the file's own name is followed (security F-1). Its residual
 * (a `.git` swapped for a symlink after the check is followed as a directory) is stated in session-file-write.ts.
 */
import { lstatSync, opendirSync, readFileSync } from "node:fs";
import { basename, join } from "node:path";
import { randomBytes } from "node:crypto";
import { errnoCode, errorClass } from "./errno-code";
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

// The live session's CA copy, keyed by (user, conversation), for teardown. On `globalThis` (review Q-N12): the custom-server
// bundle and a Next route bundle are two module instances (#12585), and a release through the other one must still find it.
const CA_COPIES_KEY = Symbol.for("soleur.brokerSessionCaCopies");
const caCopies: Map<string, string> = ((globalThis as unknown as Record<symbol, Map<string, string> | undefined>)[CA_COPIES_KEY] ??=
  new Map<string, string>());
const keyOf = (userId: string, conversationId: string) => `${userId}:${conversationId}`;

/**
 * An untracked bundle is swept only when older than this. A bundle lives as long as its session's Query, which has no fixed
 * bound (the chain's about 1 hour token is not the bundle's lifetime), so no age proves a bundle dead. What protects a live
 * bundle is this age together with the in-process held set: every live session of this process holds its own bundle, and
 * the sweep only ever has to reach files left behind by a forced exit (SIGKILL, OOM), since an orderly deploy or restart runs
 * the close hook that removes them.
 */
export const BROKER_CA_ORPHAN_AGE_MS = 2 * 60 * 60 * 1000;
/** Review fr2 PF2-1 (CTO fr2 R4): the most directory entries one sweep reads. */
export const BROKER_CA_SWEEP_MAX_ENTRIES = 512;
/** Review fr2 PF2-1 (CTO fr2 R4): the most matching, not-held names one sweep handles (lstat, then maybe unlink). */
export const BROKER_CA_SWEEP_MAX_MATCHES = 16;
const CA_BUNDLE_NAME = /^\.soleur-session-ca-[0-9a-f]{32}\.pem$/;

/**
 * Review D-N1: remove bundles in `dir` that no live session of this process holds (by basename, review fr2 DI2-2) and that
 * are older than `BROKER_CA_ORPHAN_AGE_MS`, within the two caps (see the header). `lstat`, a regular file only: a link, a
 * directory or anything else is left alone, and `unlink` never follows a link. Best effort: never throws, reports nothing.
 * Returns the entries read and the matching, not-held names handled.
 */
function sweepOrphanCaBundles(dir: string, now: number): { scanned: number; handled: number } {
  let scanned = 0;
  let handled = 0;
  let d: ReturnType<typeof opendirSync>;
  try {
    d = opendirSync(dir);
  } catch {
    return { scanned, handled };
  }
  try {
    const held = new Set([...caCopies.values()].map((p) => basename(p)));
    while (scanned < BROKER_CA_SWEEP_MAX_ENTRIES && handled < BROKER_CA_SWEEP_MAX_MATCHES) {
      const ent = d.readSync();
      if (ent === null) break;
      scanned++;
      const name = ent.name;
      if (!CA_BUNDLE_NAME.test(name) || held.has(name)) continue;
      handled++;
      // nosemgrep: path-join-resolve-traversal -- `name` matched the fixed bundle shape above; `dir` is sessionFileDir's.
      const path = join(dir, name);
      try {
        const st = lstatSync(path);
        if (!st.isFile() || now - st.mtimeMs < BROKER_CA_ORPHAN_AGE_MS) continue;
      } catch {
        continue;
      }
      removeSessionFile(path);
    }
  } catch {
    // A read that fails mid-directory ends this sweep; the next prepare tries again.
  } finally {
    try {
      d.closeSync();
    } catch {
      // Already closed.
    }
  }
  return { scanned, handled };
}

/** Test seam only (review fr2 PF2-1, CTO fr2 R4): the bounded sweep, with its counts. */
export const __sweepOrphanCaBundlesForTests = sweepOrphanCaBundles;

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
    sweepOrphanCaBundles(dir, Date.now());
    return { askpassPath, caBundlePath };
  } catch (err) {
    reportSilentFallback(null, {
      feature: "cc-dispatcher",
      op: "broker-session-files",
      extra: { workspaceId: s.workspaceId, code: errnoCode(err), error_class: errorClass(err) },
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

/** Test seam: forget every recorded copy (files are left to the test's own tmp cleanup). The record object itself stays. */
export function __resetBrokerSessionFilesForTests(): void {
  caCopies.clear();
}
