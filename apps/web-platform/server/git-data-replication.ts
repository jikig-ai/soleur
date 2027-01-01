// Git-data replication transport — epic #5274 Phase 2 PR B part 2 / ADR-068
// (#5817). The app-server-side push of a workspace's refs to the shared git-data
// bare store over the private net, fenced by the git-data host's `pre-receive`
// CAS hook (ADR-068 §3). Every export here is a NO-OP when
// `isGitDataStoreEnabled()` is false — the whole transport is dark-launched and
// inert at flag-off (the flag ships OFF; PR C flips it at cutover).
//
// Two credentials, two authorities (ADR-068 §6 + the 2026-07-01 "bare-repo
// provisioning" amendment):
//   - GIT_PROVISION_SSH_PRIVATE_KEY → the FIXED forced command `git-data-provision.sh`
//     that idempotently `git init --bare`s the per-workspace repo (bare repos are
//     NOT auto-created by `git-receive-pack`, so provisioning MUST precede the
//     first push);
//   - GIT_TRANSPORT_SSH_PRIVATE_KEY → the git-shell transport that carries the
//     `git push` the fence guards.
// The push-options (`lease-gen`, `worktree-id`) attach to the git-data push ONLY,
// never to the GitHub `origin`/`syncPush` push (GitHub runs no fence hook).

import { execFileSync } from "child_process";
import { accessSync, constants as fsConstants } from "fs";
import { delimiter, join } from "path";
import { createHash } from "crypto";
import { createChildLogger } from "./logger";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { gitWithPrivateKeyAuth, sshWithPrivateKeyAuth } from "./git-auth";
import { ALLOW_PROTOCOL_NONE, HostGitRefusedError, hostGitInvocation } from "./host-git";
import { assertNoUrlRewrite, GitDataUrlRewriteError } from "./git-data-url-guard";
import { readGitDataKeyEnv, type GitDataKeyEnvName } from "./git-data-key";
import { GIT_DATA_HOST_KEY_PIN_RE } from "./git-data-host-key-pin-shape";
import { hashUserId, reportSilentFallback } from "./observability";
import {
  classifyGitDataPinFault,
  GitDataHostKeyPinError,
  reportGitDataPinFault,
  SSH_HOST_KEY_MISMATCH,
} from "./git-data-pin-fault";
import { assertSafeWorktreeId } from "./worktree-write-lease";
// D2 write-boundary sentinel (ADR-068 §6, epic #5274 Sub-PR 3.C). The membership
// authority is shared with the fetch side (git-data-client.ts) so a single check
// gates both directions. Imported for call-time use only — the two modules form a
// runtime-safe ESM cycle (git-data-client → gitDataRemoteUrl/assertSafeWorkspaceId
// here; here → checkGitDataMembership there); neither is referenced at module-eval.
import { checkGitDataMembership, GitDataAuthorizationError } from "./git-data-client";
import {
  createFreshRescueBranch,
  FULL_SHA_RE,
  GIT_DATA_MAX_DIFFERING_REFS,
  RESCUE_BRANCH_PREFIX,
  rescueNameHolds,
} from "./git-data-rescue";
import {
  clearGitDataMarker,
  hasGitDataMarker,
  hasWorkspaceErasureTombstone,
  writeGitDataMarker,
} from "./git-data-markers";
import { runWorkspaceLocalGit } from "./workspace-local-git";
import { gitErrorFacts } from "./git-error-facts";
import {
  helperCanCure,
  makeCarrier,
  planCarrier,
  pushRefusalOf,
  stopsTheSave,
  type PushRefusal,
} from "./git-data-push-carrier";
import {
  classifyGitDataUnavailable,
  reportGitDataStoreTipRescued,
  reportGitDataUnavailable,
} from "./git-data-availability";

const log = createChildLogger("git-data-replication");

// The bare-repo root on the git-data host, as an ABSOLUTE path. Git sends the path of an
// `ssh://host/<path>` URL to the server unchanged and absolute, and the transport wrapper
// (infra/git-data-transport-wrapper.sh) canonicalizes it with `readlink -f` and accepts only a
// direct `<root>/<id>.git` child of `/mnt/git-data/repositories` — the same root the provision and
// remove wrappers use. The earlier value `/repositories` was read as resolving "relative to
// /home/git" through the bootstrap's `/home/git/repositories` symlink; that holds only for a
// scp-style `host:repositories/<id>.git` URL. An ssh:// URL emits `'/repositories/<id>.git'`,
// which does not exist at the host's filesystem root, so every fetch and push was refused with
// `repo path does not resolve` (rehearsal R3, 2026-10-27, #8211). No env override on purpose: the
// host path is fixed in immutable cloud-init and a client cannot reach the wrapper's
// GIT_DATA_REPO_ROOT. Parity with the host-side literals is pinned by
// test/git-data-remote-url-wrapper.test.ts.
const GIT_DATA_REPO_PATH_PREFIX = "/mnt/git-data/repositories";

// --- (#6982, W6) Client-side concurrency limiter -------------------------------------
//
// The git-data host is 2 vCPU / 4 GB with no swap, and every session end fires a
// provision+push pair at it. sshd there is now bounded (MaxStartups/MaxSessions), but a
// server-side bound expresses itself as REFUSED CONNECTIONS — the client should not be
// the thing that discovers that. This caps what we send.
//
// `server/concurrency.ts`'s `acquireSlot` is deliberately NOT reused: it is a DB-backed
// workspace-slot primitive with its own lease semantics, not an in-process semaphore, and
// borrowing it would put a database round-trip on the session-end path to solve a
// process-local problem.
//
// FAIL-SOFT ON TIMEOUT, and that is the whole design. git-data is an OVERLAY
// (ensure-workspace-repo.ts: "an OVERLAY, not a hard dependency"), so a queue that BLOCKS
// session end would convert a capacity limit into a user-visible hang — strictly worse
// than the replication lag it is trying to prevent. On timeout we SHED, and the shed is
// reported so it is a measurable event rather than a silent gap.
const _mc = Number(process.env.GIT_DATA_MAX_CONCURRENT ?? "2");
const GIT_DATA_MAX_CONCURRENT = Math.max(1, Number.isFinite(_mc) ? _mc : 2);
// `?? "120000"` then Number(), with NO `|| default`: `Number("0")` is 0, which is falsy, so
// a `||` fallback makes 0 UNSETTABLE — in production and in tests, where "use a zero-length
// window" silently ran the full production timeout instead.
//
// 120 s, not 10 s. A slot is held for the whole provision+push. Every transport call is capped at 60 s
// (TRANSPORT_TIMEOUT_MS) and the provision dial at 30 s. The pre-push check makes one `ls-remote` and at most
// one fetch (120 s). A push STEP with its one transient retry is push + `ls-remote` + push, so 180 s at worst.
// Step 1 (the rescue heads) runs only when a rescue head is new or moved in the store (not merely because a
// local rescue branch exists: one already equal in the store is not pushed again). Step 2 (the leased heads
// and tags) is at most GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE steps of GIT_DATA_MAX_DIFFERING_REFS refs each
// (CTO F1); a larger backlog throws `push_backlog` and the next save sends the rest. While overlay-pending is
// set, fetchStoreOnlyHeads makes one more fetch (60 s) under the same slot. A save that needs the helper commit (#15060)
// adds at most five calls of 60 s: the helper, a listing, one repair, one head alone, and the helper ref's delete. So the
// bounded worst case is 30 s provision + 120 s check + 180 s rescue step + 4 x 180 s leased steps + 60 s store-only fetch
// + 300 s helper = 1410 s (~23.5 min), plus the local git calls (15 s each, CHECK_LOCAL_GIT_TIMEOUT_MS) and, when the
// store's refs are too many for one answer, one more listing.
// That is far longer than this 120 s queue window and is ACCEPTED (CTO F21): there is deliberately no
// shared deadline across the steps, so a queued caller may shed while a slow multi-push save holds its
// slot. A 10 s queue window meant the third concurrent session-end shed with near-certainty — the
// queue could essentially never grant a slot. That matters more here than latency: git-data
// holds the SOLE copy of the delta between a user's last GitHub push and their worktree, and
// replication is session-end-coupled, so a shed is not lag — it is that delta never being
// written unless the same user happens to open another session.
const _qt = Number(process.env.GIT_DATA_QUEUE_TIMEOUT_MS ?? "120000");
const GIT_DATA_QUEUE_TIMEOUT_MS = Number.isFinite(_qt) && _qt >= 0 ? _qt : 120_000;

let gitDataInFlight = 0;
const gitDataWaiters: Array<() => void> = [];

/** Test-only view of the live counter, so a test can assert the bound rather than infer it. */
export function __gitDataInFlightForTest(): number {
  return gitDataInFlight;
}

// (#11704, CTO F15) Per-process cap on the replication-success marker: at most one per
// SUCCESS_MARKER_WINDOW_MS per `transient_retried` value (index 0 / 1). `null` = never emitted.
const SUCCESS_MARKER_WINDOW_MS = 60_000;
const lastSuccessMarkerAt: [number | null, number | null] = [null, null];

/** Test-only: forget the last-emitted times so the next success emits regardless of the window. */
export function __resetGitDataSuccessMarkerCapForTest(): void {
  lastSuccessMarkerAt[0] = null;
  lastSuccessMarkerAt[1] = null;
}

/**
 * Acquire a replication slot. Resolves `true` when a slot was taken, `false` when the
 * caller should SHED (queue timed out). Never rejects and never blocks indefinitely.
 */
async function acquireGitDataSlot(): Promise<boolean> {
  if (gitDataInFlight < GIT_DATA_MAX_CONCURRENT) {
    gitDataInFlight++;
    return true;
  }
  return await new Promise<boolean>((resolve) => {
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      // Drop our waiter so a later release does not hand a slot to a caller that has
      // already given up — that would leak the counter and permanently shrink the pool.
      const i = gitDataWaiters.indexOf(grant);
      if (i !== -1) gitDataWaiters.splice(i, 1);
      resolve(false);
    }, GIT_DATA_QUEUE_TIMEOUT_MS);
    function grant() {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      gitDataInFlight++;
      resolve(true);
    }
    gitDataWaiters.push(grant);
  });
}

function releaseGitDataSlot(): void {
  gitDataInFlight = Math.max(0, gitDataInFlight - 1);
  const next = gitDataWaiters.shift();
  if (next) next();
}

// workspace_id names a repo path + a fence sidecar file on the git-data host, so
// it must be an opaque safe token. It is an app-generated UUID
// (`basename(workspacePath)`), but every boundary re-validates — the resource
// server never trusts the client (CWE-22, mirrors git-data-pre-receive.sh:92-96
// and git-data-provision.sh).
const WORKSPACE_ID_RE = /^[A-Za-z0-9._-]+$/;

/**
 * The web host's view of the git-data host address (private net). Surfaced as
 * app config (`GIT_DATA_SSH_HOST`) — the address otherwise lives only in
 * `infra/network.tf`. FAIL-LOUD in production when unset (mirrors
 * {@link resolveHostId} in host-identity.ts): silently defaulting could push a
 * workspace's objects at the wrong host. Dev/test returns the stable private-net
 * default so local runs need no env.
 */
export function resolveGitDataSshHost(): string {
  const host = process.env.GIT_DATA_SSH_HOST?.trim();
  if (host) return host;
  if (process.env.NODE_ENV === "production") {
    throw new Error(
      "GIT_DATA_SSH_HOST is unset in production — the git-data bare store " +
        "requires the git-data host's private-net address (10.0.1.20). Set it via " +
        "the Doppler prd secret; refusing to guess a replication target.",
    );
  }
  return "10.0.1.20"; // stable private-net default (network.tf); non-prod only
}

// --- (#7226 / #5914, ADR-237) git-data SSH host-key pin ---------------------------------
//
// The pin is the git-data host's Terraform-minted ED25519 public key, published to Doppler
// prd as GIT_DATA_SSH_HOST_KEY by the birth/replace job and loaded into this container at
// deploy time. It is passed to BOTH git-auth helpers, which always pin the host under the
// alias `git-data`; there is no unpinned arm (#5914).
//
// The shape (GIT_DATA_HOST_KEY_PIN_RE) lives in git-data-host-key-pin-shape.ts, shared
// with git-auth.ts's runtime guard so the two are exactly as strict as each other; its
// `# twin:` list names the non-TypeScript copies.

type GitDataHostKeyPinState =
  | { state: "present"; pin: string }
  | { state: "absent" }
  | { state: "invalid" };

/** Classify GIT_DATA_SSH_HOST_KEY without side effects and without echoing its value. */
function inspectGitDataHostKeyPin(): GitDataHostKeyPinState {
  const raw = process.env.GIT_DATA_SSH_HOST_KEY?.trim();
  if (!raw) return { state: "absent" };
  return GIT_DATA_HOST_KEY_PIN_RE.test(raw) ? { state: "present", pin: raw } : { state: "invalid" };
}

/**
 * Resolve the git-data host-key pin for one SSH invocation.
 *
 *   - valid pin → the pin;
 *   - wrong shape → THROWS (never dial on a pin we cannot trust);
 *   - absent → THROWS, whatever `isGitDataStoreEnabled()` says. The message names the
 *     flag state for the operator; it no longer changes the outcome.
 *
 * Callers resolve it in a DEDICATED guard before their ssh `try`: a throw inside the try
 * would be sorted by `e.code` and misread as `unreachable`.
 *
 * History: until #5914 an absent pin with the store disabled returned `null`, and the
 * helpers dialed through a transitional unpinned fallback arm. That arm was deleted by
 * #5914 (PR #9096, ADR-237 Addendum); "#5914 closed" was one of ADR-220's flag-flip
 * preconditions.
 */
export function resolveGitDataHostKeyPin(): string {
  const s = inspectGitDataHostKeyPin();
  if (s.state === "present") return s.pin;
  // The error class builds its own fixed messages, so the value is never interpolated:
  // it is only a public key, but a malformed secret can be anything (a pasted private key
  // included). A typed error lets the push classify it as a pin fault (#8572).
  throw new GitDataHostKeyPinError(s.state === "invalid" ? "pin_invalid" : "pin_absent", {
    storeEnabled: isGitDataStoreEnabled(),
  });
}

/**
 * Whether this process is armed for git-data: any of the three inputs removeGitDataRepo
 * and provisioning read is non-empty after trim. Dev carries none of them.
 */
function gitDataArmedInProcess(): boolean {
  return (
    !!readGitDataKeyEnv("GIT_REMOVE_SSH_PRIVATE_KEY") ||
    !!readGitDataKeyEnv("GIT_PROVISION_SSH_PRIVATE_KEY") ||
    !!process.env.GIT_DATA_SSH_HOST?.trim()
  );
}

/**
 * Whether an executable `ssh` is on PATH — checked by walking PATH, never by spawning at
 * boot. #5914 (CTO ruling 2026-09-28): node:22-slim + `--no-install-recommends` shipped NO
 * ssh client (git only Recommends openssh-client), so every git-data dial failed ENOENT.
 */
function sshClientOnPath(): boolean {
  for (const dir of (process.env.PATH ?? "").split(delimiter)) {
    if (!dir) continue;
    try {
      accessSync(join(dir, "ssh"), fsConstants.X_OK);
      return true;
    } catch {
      // not here; keep walking
    }
  }
  return false;
}

/** OpenSSH-style `SHA256:<base64, no padding>` fingerprint of a validated pin. */
function gitDataHostKeyFingerprint(pin: string): string {
  const blob = Buffer.from(pin.split(" ")[1], "base64");
  return `SHA256:${createHash("sha256").update(blob).digest("base64").replace(/=+$/, "")}`;
}

/**
 * Startup evidence for the pin (post-merge steps 3 and 5). Logs ONE line:
 * `git_data_pin=present fp=SHA256:<fp>`, `git_data_pin=absent` or `git_data_pin=invalid`.
 * Only the public-key fingerprint ever leaves the process. Never throws — an invalid pin
 * must not crash startup; it fails closed at the call sites instead.
 *
 * Deliberately `warn` (pino level 40), not `info`: Vector's `app_container_warn_filter`
 * (infra/vector.toml) ships only lines at level >= 40 to Better Stack, so an info line
 * would never arrive. Read back with
 * `scripts/betterstack-query.sh --since 30m --grep git_data_pin=`.
 */
export function logGitDataHostKeyPinAtStartup(): void {
  try {
    const s = inspectGitDataHostKeyPin();
    const line =
      s.state === "present"
        ? `git_data_pin=present fp=${gitDataHostKeyFingerprint(s.pin)}`
        : `git_data_pin=${s.state}`;
    log.warn({ gitDataPin: s.state }, line);
    // All three reports use the MESSAGE path (err === null): an Error-path report is
    // pre-captured by the pino mirror with only `feature=pino-mirror`, and the tagged
    // capture is dropped (#8629), so an alert rule keyed on a tag would never see it.
    // They go through reportGitDataPinFault, which adds the `pin_fault` tag that
    // `sentry_alert.git_data_host_key_pin_fault` pages on (#8572).
    if (s.state === "invalid") {
      // An invalid pin fails every git-data call closed, so it is an operator fault worth
      // an event at boot, not only a log line. The value is never included.
      reportGitDataPinFault("pin_invalid", {
        feature: "git_data_host_key_pin",
        op: "pin_invalid_at_startup",
        message: "git-data host-key pin invalid at startup",
      });
    } else if (s.state === "absent" && gitDataArmedInProcess()) {
      // Since #5914 an absent pin refuses every git-data dial (every Art. 17 erasure
      // returns `unconfigured` `pin_absent:`), so an armed container booting without one
      // is an event at boot, before any user's erasure is refused. Unarmed (dev) is silent.
      reportGitDataPinFault("pin_absent", {
        feature: "git_data_host_key_pin",
        op: "pin_absent_at_startup",
        message: "git-data host-key pin absent at startup",
      });
    }
    // A separate line, so the documented `git_data_pin=` line keeps its exact shape.
    const sshPresent = sshClientOnPath();
    log.warn({ gitDataSshClient: sshPresent }, `git_data_ssh_client=${sshPresent ? "present" : "absent"}`);
    if (!sshPresent && gitDataArmedInProcess()) {
      reportGitDataPinFault("ssh_client_absent", {
        feature: "git_data_ssh_client",
        op: "ssh_client_absent_at_startup",
        message: "git-data ssh client absent at startup",
      });
    }
    // #8211 PR2 — the cutover's per-host deploy proof. `git_data_store=` is the line the
    // flip asserts on every web host via Better Stack (`--grep git_data_store=` keyed on
    // Vector's host_name field): Doppler-says-on is not deploy proof, and web-2 has no
    // pinned SSH ingress, so this warn-level line is the load-bearing check. Reads the same
    // single source the workspace resolver branches on; a redeploy that never loaded the
    // flag emits `disabled` and the flip fails rather than misreporting.
    log.warn(
      { gitDataStore: isGitDataStoreEnabled() },
      `git_data_store=${isGitDataStoreEnabled() ? "enabled" : "disabled"}`,
    );
  } catch (err) {
    // review: swallowed — observability must never take down startup; leave a trace.
    console.warn("git-data: startup host-key pin inspection failed", err);
  }
}

/**
 * Assert `workspaceId` is a safe opaque token before it names a remote-URL path
 * or an `SSH_ORIGINAL_COMMAND` argument. Throws (fail-loud) on any unsafe value —
 * defense-in-depth at the app boundary, on top of the host-side validation.
 */
export function assertSafeWorkspaceId(workspaceId: string): void {
  if (
    workspaceId === "" ||
    workspaceId === "." ||
    // The transport wrapper refuses any PATH containing two dots in a row, and the path ends in
    // ".git": so "a..b" and also "a." (which becomes "a..git") would provision a repo that can
    // then never be fetched or pushed. This also subsumes the exact id "..".
    `${workspaceId}.git`.includes("..") ||
    workspaceId.includes("/") ||
    !WORKSPACE_ID_RE.test(workspaceId)
  ) {
    throw new Error(
      `git-data: refusing unsafe workspace_id '${workspaceId}' (must match ` +
        `${WORKSPACE_ID_RE}, not be a dot/slash path, and not make '<id>.git' contain '..' — CWE-22).`,
    );
  }
}

/**
 * The `ssh://` URL of a workspace's bare repo on the git-data host. The path is ABSOLUTE (git
 * sends it unchanged), so it must be the wrapper's own bare-repo root — see
 * {@link GIT_DATA_REPO_PATH_PREFIX}. Both the session-end push remote (`ensureGitDataRemote`)
 * and the session-start fetch (git-data-client.ts) build their URL here.
 */
export function gitDataRemoteUrl(workspaceId: string): string {
  assertSafeWorkspaceId(workspaceId);
  const host = resolveGitDataSshHost();
  return `ssh://git@${host}${GIT_DATA_REPO_PATH_PREFIX}/${workspaceId}.git`;
}

function requireEnvKey(name: GitDataKeyEnvName): string {
  const key = readGitDataKeyEnv(name);
  if (!key) {
    throw new Error(
      `git-data: ${name} is unset — cannot reach the git-data host. ` +
        `It is delivered to the container from Doppler prd.`,
    );
  }
  return key;
}

/**
 * Idempotently provision the per-workspace bare repo on the git-data host via the
 * dedicated provision key's forced command (`git-data-provision.sh`). The wrapper
 * ignores the requested command and reads `workspace_id` from
 * `SSH_ORIGINAL_COMMAND`; a re-provision is a server-side no-op. MUST run before
 * the first push (`git-receive-pack` never auto-creates its target).
 */
export async function provisionGitDataRepo(
  workspaceId: string,
  // A caller that already resolved the pin (replicateToGitData) passes it so the env is
  // read once per push; omitted (`undefined`), it is resolved here.
  preResolvedHostKeyPin?: string,
): Promise<void> {
  if (!isGitDataStoreEnabled()) return;
  assertSafeWorkspaceId(workspaceId);
  const host = resolveGitDataSshHost();
  const provisionKey = requireEnvKey("GIT_PROVISION_SSH_PRIVATE_KEY");
  // Guard: resolved before any ssh. A throw (absent/invalid pin) reaches
  // the caller's existing failure report; nothing is dialed unpinned.
  const hostKeyPin =
    preResolvedHostKeyPin === undefined ? resolveGitDataHostKeyPin() : preResolvedHostKeyPin;
  // The forced command receives `workspaceId` as SSH_ORIGINAL_COMMAND (one opaque
  // argv element); the requested command word is irrelevant.
  await sshWithPrivateKeyAuth(host, workspaceId, provisionKey, hostKeyPin, { timeout: 30_000 });
}

/**
 * Art. 17 (right to erasure) — tear down the per-workspace bare repo on the
 * git-data host (epic #5274 Sub-PR 3.D, CLO DL-1 / Kieran P0-1 / AC9). Dials the
 * dedicated REMOVE forced command (`git-data-remove.sh`, shipped by 3.A cloud-init)
 * with its own key — a THIRD authority distinct from provision/transport, so a
 * transport-key compromise cannot delete repos. The wrapper reads `workspaceId`
 * from `SSH_ORIGINAL_COMMAND` (one opaque argv element) and canonicalizes it
 * host-side (CWE-22). Gated on arming, NOT on the live store flag: a bare repo provisioned
 * during a flag-on window persists after a rollback, so an armed env attempts the erase even
 * at flag-off. With no REMOVE key and nothing armed the result is `skipped` (no ssh); the
 * working tree is purged separately by `deleteWorkspace`.
 *
 * Called from the account/workspace deletion path (best-effort, mirroring the
 * chat-attachments purge) so the shared-store copy is erased alongside the
 * host-local working tree — closing the DL-1 bare-repo erasure gap.
 */
export type GitDataErasureOutcome =
  /**
   * No REMOVE key AND no sibling git-data inputs — this env never had git-data.
   * The only outcome besides `erased` that is honest to report as "nothing owed".
   */
  | { status: "skipped" }
  /**
   * The remote forced command ran and exited 0.
   *
   * Scoped claim: rc 0 proves *a* mounted store was acted on, not *which* — the
   * wrong-store gap is tracked separately (#8101, Art. 30 register TOM (g)(4)).
   */
  | { status: "erased" }
  /** The host LOOKED and declined (non-zero from the remote command). Carries its own words. */
  | { status: "refused"; exitCode: number; detail: string }
  /**
   * ssh presented a key and the host DECLINED it (255 + an auth signature in stderr).
   *
   * Split out of `unreachable` deliberately. The REMOVE public key is baked into
   * `cloud-init-git-data.yml` authorized_keys, and `user_data` is ForceNew — so rotating
   * GIT_REMOVE_SSH_PRIVATE_KEY in Doppler WITHOUT a host replace yields `Permission
   * denied (publickey)` on every deletion, permanently. That is the opposite of "we
   * never got an answer": the host answered, refused the credential, and every repo is
   * definitively un-erased. Folding it into `unreachable` made the one failure mode that
   * is permanent, reproducible and fleet-wide read as a transient blip.
   */
  | { status: "unauthorized"; detail: string }
  /**
   * A configuration fault; `detail` starts with a fixed reason word:
   *   - `remove_key_absent` — the REMOVE key is absent while the sibling git-data inputs
   *     ARE set: a partial birth or a half-applied rotation, not a non-git-data env.
   *   - `pin_invalid` / `pin_absent` (#7226, #5914) — GIT_DATA_SSH_HOST_KEY is malformed,
   *     or absent (whatever the store flag says); nothing was dialed. Events before #5914
   *     read `pin_absent_store_enabled`, which `pin_absent` prefixes, so match the colon.
   *   - `ssh_client_absent` (#5914) — spawning `ssh` failed ENOENT: the image has no ssh
   *     client, so nothing was dialed.
   *
   * Without this, `skipped` silently absorbed it and reported "nothing to erase" for a
   * host that is actively provisioning repos: the #8094 defect through a second door.
   */
  | { status: "unconfigured"; detail: string }
  /** ssh never established a session at all. Says NOTHING about the repo's fate. */
  | { status: "unreachable"; detail: string }
  /**
   * (#7226) ssh reached a host whose key does not match the pin (255 + a host-key
   * signature in stderr: changed key, no key known under the alias, or no common host-key
   * algorithm). The repo is definitively NOT erased, and the remedy is not a key rotation:
   * the web app holds a stale or wrong pin (redeploy), or git-data was re-keyed outside the
   * replace job. Split from `unauthorized`, whose remedy (re-bake authorized_keys) is wrong
   * here.
   */
  | { status: "host_key_mismatch"; detail: string };

/**
 * Scrub the identifiers out of remote stderr before it is shipped anywhere.
 *
 * `workspace_id === auth.users.id` (mig-053 N2), and `git-data-remove.sh`'s `reject()`
 * interpolates it verbatim into its messages ("workspace_id has unsafe characters:
 * '<uuid>'", lock paths under /mnt/git-data/repositories/…). Node's own
 * `Command failed: …` fallback carries it too, because the remote command IS the raw id.
 *
 * Shipping that raw would route around two contracts at once: `reportSilentFallback`
 * pseudonymizes `extra.userId` by policy (ADR-029, Recital 26), and the git-data host's
 * own emitter redacts this exact byte class before it leaves the box. An event that both
 * pseudonymizes and de-pseudonymizes the same identifier is worse than one that does
 * neither, because it reads as compliant.
 */
function scrubErasureDetail(raw: string, workspaceId: string): string {
  // The id we are scrubbing is the one we were called with, so remove it BY VALUE first
  // rather than trusting it to match a canonical UUID shape. The regex below is the net
  // for ids this function was not handed (a lock path naming a different repo); it is not
  // the primary mechanism, because a workspace id that is not canonically formatted would
  // slip straight through a shape-based scrub.
  const byValue = workspaceId
    ? raw.split(workspaceId).join("WORKSPACE_ID_REDACTED")
    : raw;
  return byValue
    .replace(
      /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/g,
      "UUID_REDACTED",
    )
    .replace(/\/[^\s'"]*\/[^\s'"]*/g, "<path>")
    .slice(0, 2000);
}

/** ssh's own 255 covers both "could not connect" and "you may not in". Only stderr tells them apart. */
const SSH_AUTH_FAILURE = /permission denied|publickey|too many authentication failures|load key|invalid format/i;

/**
 * (#8094) WHY THIS RETURNS AN OUTCOME INSTEAD OF void.
 *
 * After #8043 F8 the host-side `git-data-remove.sh` REFUSES — named message, non-zero
 * exit — on an unmounted store, rather than reporting `not present (no-op)` and exiting
 * 0. The host stopped lying. This function kept the lie alive one level up: it was
 * `Promise<void>`, so "the repo is gone" and "the host refused to touch it" were the
 * same value to every caller, and the only caller treated both as done.
 *
 * `refused` and `unreachable` are split rather than folded into one failure, because
 * they warrant different responses and collapsing them is how a transport blip comes to
 * read as a compliance event (and vice versa). The discriminator is ssh's own
 * convention: 255 is ssh failing to establish the session; any other non-zero is the
 * REMOTE command's exit status, relayed through ssh.
 *
 * Erasure is still best-effort at the call site — a blip must not strand the auth-user
 * deletion — but "best-effort" now means the caller KNOWS the effort failed and can say
 * so, instead of reporting a success it never observed. See #8094.
 */
export async function removeGitDataRepo(workspaceId: string): Promise<GitDataErasureOutcome> {
  assertSafeWorkspaceId(workspaceId);
  // NOT gated on isGitDataStoreEnabled() (data-integrity review LOW): a bare repo
  // provisioned during a flag-ON window PERSISTS on the git-data host after a
  // rollback flips the flag OFF (dual-existence). Gating erasure on the LIVE flag
  // would silently strand that user's PII — an Art. 17 gap in exactly the
  // rollback/cutover window this epic introduces. Gate instead on whether the
  // REMOVE key is configured: absent ⇒ this env never had git-data (nothing to
  // erase, skip silently — no Sentry noise on every delete in a non-git-data env);
  // present ⇒ the store is (or was) in play, so attempt the erase regardless of the
  // flag. The host-side wrapper is idempotent — a remove of a non-existent repo is
  // a no-op — so an over-eager call is harmless.
  const removeKey = readGitDataKeyEnv("GIT_REMOVE_SSH_PRIVATE_KEY");
  if (!removeKey) {
    // "Never in play" is only supportable when the SIBLING arming inputs are absent too.
    // Provisioning arms on a DIFFERENT variable (GIT_PROVISION_SSH_PRIVATE_KEY), so a
    // half-applied rotation or a partial birth can leave repos being created while the
    // remove key is missing — and reporting that as `skipped` tells the user their data
    // is gone while their bare repo sits on the host. With the remove key absent, "armed"
    // is exactly "provision key or host set" — the same predicate the startup event uses.
    if (gitDataArmedInProcess()) {
      return {
        status: "unconfigured",
        detail:
          "remove_key_absent: GIT_REMOVE_SSH_PRIVATE_KEY is absent while the provision key " +
          "and/or GIT_DATA_SSH_HOST are set",
      };
    }
    return { status: "skipped" };
  }
  const host = resolveGitDataSshHost();
  // Guard OUTSIDE the ssh try (#7226): the catch below sorts by `e.code`, so a resolver
  // throw inside it would read as `unreachable`. An absent or malformed pin is a
  // configuration fault, and nothing is dialed. (git-auth's own runtime guard is a second
  // layer only a caller bypassing the resolver can reach; here it would throw inside the
  // try and read as `unreachable`, which is unreachable by construction because this
  // guard always runs first.)
  let hostKeyPin: string;
  try {
    hostKeyPin = resolveGitDataHostKeyPin();
  } catch (e) {
    // Same `unconfigured` status as a missing remove key, but a different fault with a
    // different remedy, so `detail` leads with a FIXED reason word an operator (or a
    // Sentry search) can key on: `pin_invalid` | `pin_absent`.
    const reason = inspectGitDataHostKeyPin().state === "invalid" ? "pin_invalid" : "pin_absent";
    return {
      status: "unconfigured",
      detail: `${reason}: ${e instanceof Error ? e.message : String(e)}`,
    };
  }
  try {
    await sshWithPrivateKeyAuth(host, workspaceId, removeKey, hostKeyPin, { timeout: 30_000 });
    return { status: "erased" };
  } catch (err) {
    // execFileAsync rejects with the child's exit status on `code` and its stderr on
    // `stderr`. sshWithPrivateKeyAuth does not catch (its `finally` only shreds the temp
    // key), so both reach us unchanged. Read them defensively anyway: a timeout rejects
    // with a `killed` error whose `code` is null, and that is an `unreachable`, not a
    // refusal by a host that never answered.
    const e = err as { code?: unknown; stderr?: unknown; syscall?: unknown };
    // spawn ENOENT: no ssh binary in the image. A configuration fault, nothing was dialed —
    // not `unreachable`, which would send the operator to the network (#5914).
    if (e.code === "ENOENT" && typeof e.syscall === "string" && e.syscall.startsWith("spawn")) {
      return { status: "unconfigured", detail: `ssh_client_absent: ${e.syscall} ENOENT, nothing dialed` };
    }
    const exitCode = typeof e.code === "number" ? e.code : null;
    const detail = scrubErasureDetail(
      String(
        typeof e.stderr === "string" && e.stderr.trim()
          ? e.stderr.trim()
          : err instanceof Error
            ? err.message
            : err,
      ),
      workspaceId,
    );
    // 255 is ssh's own status and covers two very different facts. Read the stderr to
    // tell them apart before defaulting to the benign one.
    if (exitCode === 255 && SSH_HOST_KEY_MISMATCH.test(detail)) {
      return { status: "host_key_mismatch", detail };
    }
    if (exitCode === 255 && SSH_AUTH_FAILURE.test(detail)) {
      return { status: "unauthorized", detail };
    }
    if (exitCode === null || exitCode === 255) return { status: "unreachable", detail };
    return { status: "refused", exitCode, detail };
  }
}

/**
 * Additively add (or re-point) the `git-data` remote on the workspace clone,
 * retaining `origin`→GitHub untouched (orphaning GitHub would collapse the
 * rehydration story — ADR-068 §1). Local-only git config; no network.
 */
export function ensureGitDataRemote(
  workspacePath: string,
  workspaceId: string,
): void {
  if (!isGitDataStoreEnabled()) return;
  const url = gitDataRemoteUrl(workspaceId);
  const opts = { cwd: workspacePath, stdio: "pipe" as const };
  try {
    // Idempotent: add if absent, else re-point (host address may change during
    // Phase-2 fence iteration).
    // Host-side git in a workspace an agent session may have authored: shared hardening + scrubbed env (host-git.ts).
    const run = (args: string[]): Buffer => {
      const h = hostGitInvocation(args, { cwd: workspacePath, allowProtocol: ALLOW_PROTOCOL_NONE });
      return execFileSync("git", h.args, { ...opts, env: h.env });
    };
    const existing = run(["-C", workspacePath, "remote"])
      .toString()
      .split("\n")
      .map((s) => s.trim());
    if (existing.includes("git-data")) {
      run(["-C", workspacePath, "remote", "set-url", "git-data", url]);
    } else {
      run(["-C", workspacePath, "remote", "add", "git-data", url]);
    }
  } catch (err) {
    // Surface (fail-loud) — an unconfigurable remote means the push below cannot
    // run; do not swallow. Scrub raw workspaceId/path from non-refusal stderr
    // messages and attach `cause` ONLY for path-free/UUID-free HostGitRefusedError
    // so downstream pino/Sentry LinkedErrors serializers never walk an unscrubbed cause.
    const rawDetail = err instanceof Error ? err.message : String(err);
    const scrubbedDetail = scrubErasureDetail(rawDetail, workspaceId);
    throw new Error(
      `git-data: failed to configure the git-data remote for ${hashUserId(workspaceId)}: ${scrubbedDetail}`,
      err instanceof HostGitRefusedError ? { cause: err } : undefined,
    );
  }
}

/**
 * Replicate the workspace's branch + tag refs to the shared git-data bare store:
 * provision → ensure remote → pre-push store check → fenced per-ref compare-and-swap push
 * carrying the lease generation. Called at the session-end sync points on BOTH lineages
 * (agent-runner `unregisterSession` finally; cc `handleCcCloseQuery`). NO-OP at flag-off.
 *
 * Session-end-coupled, NOT drain-coupled: the SIGTERM lease-drain deliberately
 * skips replication (it must fit the 8s shutdown budget). A crash/shutdown mid-
 * session leaves git-data at most one turn behind; the next session pushes
 * every head + tag that differs, so the replica self-heals. Safe because git-data is a
 * write-only replica here (the read-source flag defaults to the volume until PR C).
 *
 * FAIL-LOUD: a push failure — most importantly a **fence reject** (stale
 * `lease-gen < stored max`), which at replicas=1 can never arise but becomes
 * load-bearing at Phase 3's second writer — is mirrored to Sentry at ERROR under
 * `feature: "worktree_lease"`, never silently swallowed (cq-silent-fallback-must-
 * mirror-to-sentry). The error is re-thrown so the caller can decide; call sites
 * on the session-end path catch it so a replication failure never breaks the turn.
 */
/**
 * What actually happened to a replication attempt.
 *
 * B13 (#6982 review): this function used to return bare `void`, and BOTH callers `await` it
 * inside a `catch {}`. That made the three outcomes indistinguishable at the call site — a
 * completed push, a disabled-by-flag no-op, and a SHED all looked identical. The shed is the
 * one that matters: it means this session's delta was never replicated, and because
 * replication is session-end-coupled, "later" never comes for that delta. A caller that
 * cannot tell it happened cannot count it, retry it, or decide not to.
 *
 * The shed is already reported to Sentry and the app log; this makes it legible to CODE as
 * well, without changing any control flow — `void` was structurally incapable of carrying it.
 */
export type GitDataReplicationOutcome =
  | { status: "replicated" }
  | { status: "disabled" }
  | { status: "shed"; slotsBusy: number; queueTimeoutMs: number };

/** The user's own store namespace: `refs/soleur/worktrees/<worktreeId>/`. */
function storeNamespace(worktreeId: string): string {
  return `refs/soleur/worktrees/${worktreeId}/`;
}

/** Where the session-start overlay and the D5 fetch below land store heads: remote-tracking, never a local branch. */
const GIT_DATA_REMOTE_TRACKING_PREFIX = "refs/remotes/git-data/";

// --- (#13891, CTO V2/V3; review D2/D5/D6) The pre-push store check and the compare-and-swap push ----------------------
//
// WHY: the session-end push writes into the user's own store namespace, and the git-data host keeps no reflog
// (infra/git-data-gc.sh). When a session started on a stale GitHub clone (the overlay fetch failed while the store was
// down), a tree was rebased elsewhere, or another host's late push landed (the lease hand-over race), an unconditional
// overwrite would replace a NEWER store tip. So, on EVERY call (never gated on a marker, CTO V2):
//   1. ONE `ls-remote` of the user's store heads and tags and ONE local `for-each-ref` of refs/heads + refs/tags,
//      compared in memory (D6). A ref equal on both sides is neither checked nor pushed.
//   2. More than GIT_DATA_MAX_DIFFERING_REFS refs to CHECK (held by the store at another sha) plus rescue refs plus moved
//      rescue branches: GitDataPrePushCheckError("too_many_refs"), nothing pushed. Refs the store lacks do not count
//      (CTO R1): they need no check, and step 2 sends them in pushes of at most that many leases (at most
//      GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE pushes per save, CTO F1).
//   3. A differing ref the store also holds: a store object missing here comes in with ONE `--no-tags` fetch into
//      `refs/soleur-check/<W>/` (never `fetchFromGitData`, whose tags refspec force-overwrites live local tags), and
//      every landed sha must equal the listed one. A store tag that is here without its target counts as missing too, and
//      the fetch is then a `--refetch`: git skips an object it believes it has. Then a store head that is not an ancestor of the local sha
//      (`merge-base --is-ancestor <storeTip> <localSha>`: ANY non-zero exit, 1 or 128 on a shallow boundary, counts as
//      "not an ancestor"), or a store tag peeling to another commit, is kept on a local `soleur-store-tip-<hex>`
//      rescue branch. Never a reset. A store tag on a blob or tree holds no history and is not rescued (A6). A local
//      head strictly BEHIND its store head (`merge-base --is-ancestor <localSha> <storeTip>` exits 0) is neither
//      rescued nor pushed (CTO R2): pushing it would only rewind the store branch.
//   4. Step 1 pushes the rescue heads alone, NON-force (they are content-named, so a legitimate update is never
//      non-fast-forward), and only under a name that agrees with the tip: a rescue branch that was moved keeps its own
//      name local (D2), and its tip goes under a fresh content name instead (CTO R5). If step 1 fails, nothing else is
//      pushed, so the pre-outage tip stays referenced in the store.
//   5. Step 2 pushes each differing head or tag as `<localSha>:<storeRef>` under `--force-with-lease=<storeRef>:<listed
//      sha>` (`<storeRef>:` when the store had none). No `--force`, no `+`: a store ref that moved after the listing is
//      REJECTED ("stale info"), which surfaces as GitDataPrePushCheckError("store_moved") (backup-pending + page). The
//      explicit local sha also means a local ref that moved after the listing is not re-resolved at push time. Heads
//      go before tags, in pushes of at most GIT_DATA_MAX_DIFFERING_REFS leases each (CTO R1), and at most
//      GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE such pushes per save (CTO F1): refs left over throw
//      GitDataPrePushCheckError("push_backlog") (backup-pending + page) after those pushes, and the next save sends them.
// A failure of the check's own logic throws GitDataPrePushCheckError (op `git_data_prepush_check_failed`; `push_backlog`,
// which is not a failure of the check, reports on its own op `git_data_push_backlog`); a transport
// failure of its ls-remote or fetch propagates unchanged, so the catch classifies it like any other transport error.
// The outcome union is unchanged (CTO V3).

/** Why the pre-push store check stopped the push. */
export type GitDataPrePushCheckReason =
  | "fetch_mismatch"
  | "rescue_failed"
  | "local_git_failed"
  /** A tag object is here but what it points to is not, and (for a store tag) the fetch did not bring it back. */
  | "tag_target_missing"
  | "too_many_refs"
  | "store_moved"
  /** (CTO F1) Step 2 pushed its per-save maximum and refs remain; the pushed ones stay, the next save sends the rest. */
  | "push_backlog";

/** Path-free facts about the git failure behind a check error, for triage. Never argv, stderr or a path. */
export interface GitDataPrePushCheckCause {
  exitStatus?: number;
  errno?: string;
  signal?: string;
}

/** The check could not establish that the push is safe, or the store moved under it; the push did not complete. */
export class GitDataPrePushCheckError extends Error {
  constructor(
    readonly reason: GitDataPrePushCheckReason,
    readonly causeFacts: GitDataPrePushCheckCause = {},
    /** `push_backlog` only: refs pushed by this save, and refs left for the next save. Counts, never names. */
    readonly backlog?: { landed: number; remaining: number },
  ) {
    super(`git-data pre-push store check failed (${reason}); the push did not complete`);
    this.name = "GitDataPrePushCheckError";
  }
}

/** The one ref cap (git-data-rescue.ts), re-exported for the suites that pin it. */
export { GIT_DATA_MAX_DIFFERING_REFS };
/**
 * (CTO F1) At most this many step-2 pushes of GIT_DATA_MAX_DIFFERING_REFS leases per save (4 x 256 = 1024 refs), so one
 * save holds its slot for a bounded time. Heads are ordered before tags, so the heads always land first.
 */
export const GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE = 4;
const CHECK_LOCAL_GIT_TIMEOUT_MS = 15_000;
const TRANSPORT_TIMEOUT_MS = 60_000;
/**
 * Lines of `git push` stderr meaning a store ref is not where the listing saw it. Each is anchored on a whole line, so a
 * ref NAME cannot forge one (the agent chooses branch names; `x(non-fast-forward)` is a valid one, but a name holds no
 * space and git puts the reason last):
 *  - the client's per-ref status: a lease miss (`stale info`) or a non-force rescue push behind the store;
 *  - receive-pack's own lease check, when the ref moved after this push's advertisement: git 2.56 (measured) prints
 *    `[remote rejected] ... (incorrect old value provided)` / `(reference already exists)`, and every version relays the
 *    ref backend's `cannot lock ref '<ref>': is at <sha> but expected <sha>` / `reference already exists` line.
 */
const STORE_MOVED_LINE_RES = [
  /^ ! \[rejected\] +\S+ -> \S+ \((?:stale info|non-fast-forward|fetch first)\)\s*$/m,
  /^ ! \[remote rejected\] +\S+ -> \S+ \((?:incorrect old value provided|reference already exists)\)\s*$/m,
  /^remote: error: cannot lock ref '\S+': (?:is at [0-9a-f]{40,64} but expected [0-9a-f]{40,64}|reference already exists)\s*$/m,
];
/** (#8211 fix-forward 2) The positive-match transient class a push step retries once. */
const TRANSIENT_PUSH_RE = /remote failure|failed to report status/;

function pathFreeCause(err: unknown): GitDataPrePushCheckCause {
  if (err instanceof GitDataPrePushCheckError) return err.causeFacts;
  return gitErrorFacts(err);
}

const stderrOf = (err: unknown): string =>
  String((err as { stderr?: unknown } | null)?.stderr ?? (err as Error | null)?.message ?? "");

/**
 * A per-ref rejection of a moved store ref becomes GitDataPrePushCheckError("store_moved"); anything else is unchanged.
 * Only git's own stderr is read, never `err.message`: the message embeds the argv, whose refspecs carry ref names.
 */
function storeMovedOr(err: unknown): unknown {
  const stderr = (err as { stderr?: unknown } | null)?.stderr;
  if (typeof stderr !== "string") return err;
  return STORE_MOVED_LINE_RES.some((re) => re.test(stderr))
    ? new GitDataPrePushCheckError("store_moved", pathFreeCause(err))
    : err;
}

/**
 * What the saves of one PROCESS share (#14696). Anchored on globalThis via Symbol.for, as in `agent-session-registry.ts`:
 * the first sync after a repo setup saves in the Next.js bundle's copy of this module, chats and SIGTERM run in the custom
 * server's. (The replication slots above stay per copy: each copy may use GIT_DATA_MAX_CONCURRENT.)
 */
const SAVE_STATE_KEY = Symbol.for("soleur.gitDataSaveState");
interface GitDataSaveState {
  /** Saves that would leave no trace if the process ended now: see {@link failWaitingSavesForShutdown}. */
  unpushedSaves: Set<OpenSave>;
  /** The process is going down: no save may start another wait. Read it here every time, never through a copy. */
  shutdown: boolean;
  backupPendingEpochs: Map<string, number>;
  worktreeChains: Map<string, Promise<void>>;
  /** (#15060) Failed saves per workspace:worktree since its last complete one: whose turn it is, see {@link headOnTurn}. */
  failedSaves: Map<string, number>;
}
const saveGlobals = globalThis as typeof globalThis & { [SAVE_STATE_KEY]?: GitDataSaveState };
const saveState = (saveGlobals[SAVE_STATE_KEY] ??= {
  unpushedSaves: new Set<OpenSave>(),
  shutdown: false,
  backupPendingEpochs: new Map<string, number>(),
  worktreeChains: new Map<string, Promise<void>>(),
  failedSaves: new Map<string, number>(),
});

// Serialization per `${workspaceId}:${worktreeId}` (CTO V2 (6)): an IN-PROCESS keyed promise chain, so no second call
// in THIS process moves the user's namespace between this call's check and its push. It does not order calls on other
// hosts (a late push of a previous lease holder): the per-ref lease of step 2 is what catches those (review D2).
// `withWorkspacePermissionLock` is deliberately NOT used: it would be held across network I/O.
const worktreeChains = saveState.worktreeChains;

function worktreeKey(workspaceId: string, worktreeId: string): string {
  return `${workspaceId}:${worktreeId}`;
}

// (H1, esc panel 1) Bumped on every backup-pending write per workspace:worktree. A successful replication clears the
// marker only if no write happened since just before its pre-push check: a sibling call that recorded a failure after
// this call listed its refs (an indeterminate first membership check, which runs outside the chain, or a chain-timeout
// shed) must keep its marker, or a redeploy reaps commits the store never received. In-process, the same scope as
// withWorktreeChain. Entries are never deleted: one number per key that ever failed, bounded by users on the host.
const backupPendingEpochs = saveState.backupPendingEpochs;

/** One running save, from its first membership check until it settles (#14696). */
interface OpenSave extends Readonly<ReplicateToGitDataParams> {
  /**
   * Whether the erasure tombstone was there when the save started, read ONCE and never per retry. Such a tombstone can
   * belong to a live user (an account deletion that failed after writing it), whose saves must go on. A failed read
   * counts as "was there" for the same reason (CLO ruling 2026-12-26; the cost is recorded in #14711).
   */
  readonly erasedAtStart: boolean;
  /** This save has sent its `git-data-unavailable` page. */
  paged: boolean;
}

/** Test seam: the save state is per process. */
export function __resetSaveShutdownForTest(): void {
  saveState.shutdown = false;
  saveState.unpushedSaves.clear();
  saveState.failedSaves.clear();
}

/**
 * The waits between a save's three membership checks: 1 s and 4 s, each ±25% so two servers do not retry in step. No
 * further check after the third, nor once the process is going down.
 */
function saveMintRetryDelayMs(check: number): number | undefined {
  const baseMs = [1_000, 4_000][check - 1];
  if (baseMs === undefined || saveState.shutdown) return undefined;
  return baseMs * (0.75 + Math.random() * 0.5);
}

/**
 * Whether the workspace was erased while this save ran: the tombstone is there now and was not at the start. Such a save
 * must not put anything back: no marker, no store repository. Covers an erasure run by THIS host only.
 */
function erasedDuringSave(save: OpenSave, at: "marker" | "provision"): boolean {
  if (save.erasedAtStart || hasWorkspaceErasureTombstone(save.workspaceId) !== true) return false;
  log.warn(
    { op: "git-data-save-erased-workspace", workspaceIdHash: hashUserId(save.workspaceId), at },
    "git-data save stopped: the workspace was erased while the save was running",
  );
  return true;
}

/** At most one page per save: a save already paged at shutdown can still fail afterwards. */
function pageUnavailable(save: OpenSave, reason: Parameters<typeof reportGitDataUnavailable>[0]["reason"]): void {
  if (save.paged) return;
  save.paged = true;
  reportGitDataUnavailable({ reason, phase: "session_end", userId: save.userId });
}

/**
 * The save has not reached the store and nothing else will record that: keep the working copy (marker) and page, unless
 * the workspace was erased. Returns whether it did.
 */
function failUnpushedSave(save: OpenSave): boolean {
  if (erasedDuringSave(save, "marker")) return false;
  writeBackupPending(save.workspaceId, save.worktreeId);
  pageUnavailable(save, "other");
  return true;
}

/**
 * The process is going down (SIGTERM or a crash, server/index.ts). A save that is still being authorized or is queued has
 * its whole push ahead, and one whose push failed may still be waiting for the membership re-check that precedes its
 * marker. Mark and page each one now, synchronously, and let no save start another wait. One that still completes clears
 * its marker; its page stands. A save that pushes a helper commit takes longer, so it is covered too, from just before that
 * push until its marker clear ({@link HelperState}); marked here, it never clears the marker itself, because the mark bumps
 * the epoch its clear compares with. Not covered (#14713): any other save that has begun its store check or push, and one
 * that starts after this call. Returns how many were marked. Never throws.
 */
export function failWaitingSavesForShutdown(): number {
  saveState.shutdown = true;
  const pending = [...saveState.unpushedSaves];
  saveState.unpushedSaves.clear();
  return pending.filter(failUnpushedSave).length;
}

/** The ONLY backup-pending write: bumps the epoch first, so even a write that throws still blocks a sibling's clear. */
function writeBackupPending(workspaceId: string, worktreeId: string): void {
  const key = worktreeKey(workspaceId, worktreeId);
  backupPendingEpochs.set(key, (backupPendingEpochs.get(key) ?? 0) + 1);
  writeGitDataMarker("backup-pending", workspaceId, worktreeId);
}

/** Resolves true when `p` settles within `ms`, false when the bound elapses first. */
async function settlesWithin(p: Promise<void>, ms: number): Promise<boolean> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      p.then(() => true),
      new Promise<boolean>((resolve) => {
        timer = setTimeout(() => resolve(false), ms);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

/**
 * Run `fn` after every earlier call on `key` has finished. The wait is bounded by GIT_DATA_QUEUE_TIMEOUT_MS (review A5):
 * past it `onTimeout` runs instead (the shed path), so K session ends of one user queued behind each other cannot hold
 * their leases for K full replications. A caller that gives up still keeps its place: its successors wait for the
 * calls before it.
 */
async function withWorktreeChain<T>(key: string, fn: () => Promise<T>, onTimeout: () => Promise<T>): Promise<T> {
  const prev = worktreeChains.get(key) ?? Promise.resolve();
  // `!`: the Promise executor runs synchronously, so `release` is assigned before anything below can read it.
  let release!: () => void;
  const mine = new Promise<void>((r) => {
    release = r;
  });
  const tail = prev.then(() => mine);
  worktreeChains.set(key, tail);
  try {
    // `prev` never rejects: the chain holds only `mine`-derived promises, which only resolve.
    if (!(await settlesWithin(prev, GIT_DATA_QUEUE_TIMEOUT_MS))) return await onTimeout();
    return await fn();
  } finally {
    release();
    // The entry goes only once `tail` itself settles, i.e. once every call before this one has finished too. A caller
    // that timed out releases `mine` at once, but `tail` still waits for `prev`: deleting the entry here would let a
    // later caller see no entry and run beside a replication that is still running on this worktree (review).
    void tail.then(() => {
      if (worktreeChains.get(key) === tail) worktreeChains.delete(key);
    });
  }
}

/** A store ref from `ls-remote`: its own object id, and what a tag peels to (its `^{}` line), else the same id. */
type StoreRef = { kind: "heads" | "tags"; name: string; sha: string; peeled: string };
/** A local ref from `for-each-ref`: its object id, and what an annotated tag points at (`%(*objectname)`), else null. */
type LocalRef = { kind: "heads" | "tags"; name: string; sha: string; peeled: string | null };

/** `ls-remote` lines under `<prefix>heads/` and `<prefix>tags/`, keyed `heads/<b>` / `tags/<t>`. */
function parseStoreListing(out: string, prefix: string): Map<string, StoreRef> {
  const refs = new Map<string, StoreRef>();
  const peeledLines = new Map<string, string>();
  for (const line of out.split("\n")) {
    const m = /^([0-9a-f]{40,64})\t(\S+)$/.exec(line.trim());
    if (!m) continue;
    const [, sha, ref] = m;
    if (!ref.startsWith(prefix)) continue;
    const rest = ref.slice(prefix.length);
    const isPeeled = rest.endsWith("^{}");
    const tail = isPeeled ? rest.slice(0, -3) : rest;
    const kind = tail.startsWith("heads/") ? "heads" : tail.startsWith("tags/") ? "tags" : null;
    if (kind === null) continue;
    const name = tail.slice(kind.length + 1);
    if (name === "") continue;
    const key = `${kind}/${name}`;
    if (isPeeled) peeledLines.set(key, sha);
    else refs.set(key, { kind, name, sha, peeled: sha });
  }
  for (const [key, sha] of peeledLines) {
    const r = refs.get(key);
    if (r) r.peeled = sha;
  }
  return refs;
}

/** The object id an `ls-remote` answer shows for exactly `ref`, or `""`. */
function listedSha(out: string, ref: string): string {
  const line = out.split("\n").find((l) => l.endsWith(`\t${ref}`));
  const sha = line?.slice(0, line.indexOf("\t")) ?? "";
  return FULL_SHA_RE.test(sha) ? sha : "";
}

type LocalGitResult = { ok: true; out: string } | { ok: false; exit: number | null; err: unknown };

/**
 * Local, network-free git in the workspace, ASYNC (review D6: the check runs on the process that serves every socket):
 * the shared token-free runner (host-git hardening, scrubbed env, SIGKILL at the bound). `exit` is git's exit status, or
 * null when git did not run to an exit (a timeout, a signal, a spawn error). A refused workspace `.git` shape is
 * rethrown unchanged, so the catch labels it `git_data_replication_refused`.
 */
async function localGitTry(workspacePath: string, args: string[]): Promise<LocalGitResult> {
  try {
    const out = await runWorkspaceLocalGit(["-C", workspacePath, ...args], {
      cwd: workspacePath,
      timeout: CHECK_LOCAL_GIT_TIMEOUT_MS,
    });
    return { ok: true, out: out.toString() };
  } catch (err) {
    if (err instanceof HostGitRefusedError) throw err;
    const code = (err as { code?: unknown } | null)?.code;
    return { ok: false, exit: typeof code === "number" ? code : null, err };
  }
}

/** {@link localGitTry} that must succeed: any failure is GitDataPrePushCheckError("local_git_failed"). */
async function localGit(workspacePath: string, args: string[]): Promise<string> {
  const r = await localGitTry(workspacePath, args);
  if (!r.ok) throw new GitDataPrePushCheckError("local_git_failed", pathFreeCause(r.err));
  return r.out;
}

/** Is what `rev` (an object that is here) finally points to here as well? git exits 128 when it is not. */
async function tagTargetIsHere(workspacePath: string, rev: string): Promise<boolean> {
  const r = await localGitTry(workspacePath, ["cat-file", "-e", `${rev}^{}`]);
  if (!r.ok && r.exit !== 128) throw new GitDataPrePushCheckError("local_git_failed", pathFreeCause(r.err));
  return r.ok;
}

/**
 * The commit `rev` peels to, or null ONLY when `rev` exists here with its target and is not a commit (a blob or a tree).
 * `rev-parse --verify --quiet` exits 1 for that, but also for a tag whose own target is missing, so on exit 1 the target must
 * be read too: a missing one throws GitDataPrePushCheckError("tag_target_missing"). Everything else (a timeout, a signal, a
 * lock or I/O error, status 128) throws "local_git_failed": a null here skips a rescue, so it must never stand for "git
 * could not answer" (review A1).
 */
async function localCommitOf(workspacePath: string, rev: string): Promise<string | null> {
  const r = await localGitTry(workspacePath, ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`]);
  if (!r.ok) {
    if (r.exit !== 1) throw new GitDataPrePushCheckError("local_git_failed", pathFreeCause(r.err));
    if (!(await tagTargetIsHere(workspacePath, rev))) throw new GitDataPrePushCheckError("tag_target_missing", { exitStatus: 128 });
    return null;
  }
  const sha = r.out.trim();
  if (!FULL_SHA_RE.test(sha)) throw new GitDataPrePushCheckError("local_git_failed");
  return sha;
}

/** Object id of every ref under `pattern` (a `for-each-ref` prefix), keyed by refname. */
async function localRefShas(workspacePath: string, pattern: string): Promise<Map<string, string>> {
  const out = await localGit(workspacePath, ["for-each-ref", "--format=%(objectname) %(refname)", pattern]);
  const refs = new Map<string, string>();
  for (const line of out.split("\n")) {
    const m = /^([0-9a-f]{40,64}) (\S+)$/.exec(line.trim());
    if (m && m[2].startsWith(pattern)) refs.set(m[2], m[1]);
  }
  return refs;
}

/** Every local branch and tag, in ONE `for-each-ref` (review D6). */
async function listLocalRefs(workspacePath: string): Promise<LocalRef[]> {
  const out = await localGit(workspacePath, [
    "for-each-ref",
    "--format=%(objectname) %(*objectname) %(refname)",
    "refs/heads",
    "refs/tags",
  ]);
  const refs: LocalRef[] = [];
  for (const line of out.split("\n")) {
    const m = /^([0-9a-f]{40,64}) ([0-9a-f]{40,64})? refs\/(heads|tags)\/(\S+)$/.exec(line.trim());
    if (!m) continue;
    refs.push({ kind: m[3] as "heads" | "tags", name: m[4], sha: m[1], peeled: m[2] ?? null });
  }
  return refs;
}

async function clearCheckNamespace(workspacePath: string, checkNs: string): Promise<void> {
  for (const ref of (await localRefShas(workspacePath, checkNs)).keys()) {
    await localGit(workspacePath, ["update-ref", "-d", ref]);
  }
}

/**
 * One ref of a push: the local object id, the store ref it lands on, (step 2 only) the sha the listing saw, and for an
 * annotated tag what it points at.
 */
export type GitDataPushRef = { sha: string; storeRef: string; expect?: string; commit?: string };

/**
 * Step 1's argv (#11704 F12/F20, review D2/D3): the rescue heads ALONE, `--atomic`, NON-force (no `--force`, no `+`, no
 * lease): a rescue head is content-named, so a legitimate update is never non-fast-forward. One explicit
 * `<sha>:<store ref>` per ref. Exported so the real-git suites push with production's argv, not a copy.
 */
export function gitDataRescuePushArgv(
  target: string,
  refs: readonly GitDataPushRef[],
  pushOptions: readonly string[] = [],
): string[] {
  return ["push", "--atomic", target, ...refs.map((r) => `${r.sha}:${r.storeRef}`), ...pushOptions];
}

/**
 * Step 2's argv (review D2, F20): every differing head and tag as `<sha>:<store ref>`, each under its own
 * `--force-with-lease=<store ref>:<listed sha>` (`<store ref>:` when the store had none). No `--force`, no `+`, no
 * `--atomic`: a store ref that moved after the listing is rejected ("stale info"), and one rejected ref does not take the
 * others down with it. Exported so the real-git suites push with production's argv, not a copy.
 */
export function gitDataLeasedPushArgv(
  target: string,
  refs: readonly GitDataPushRef[],
  pushOptions: readonly string[] = [],
): string[] {
  return [
    "push",
    ...refs.map((r) => `--force-with-lease=${r.storeRef}:${r.expect ?? ""}`),
    target,
    ...refs.map((r) => `${r.sha}:${r.storeRef}`),
    ...pushOptions,
  ];
}

/** The helper ref of a member's namespace (#15060). Neither a head nor a tag, so the check and every restore ignore it. */
const carrierRef = (worktreeId: string): string => `${storeNamespace(worktreeId)}carry`;

/**
 * The helper push (#15060): one ref, alone, under a lease on what the newest listing shows (`""` = no such ref).
 * It is the only push that may run with a cut.
 */
export function gitDataCarrierPushArgv(
  target: string,
  ref: { sha: string; storeRef: string; expect: string },
  pushOptions: readonly string[] = [],
): string[] {
  return ["push", `--force-with-lease=${ref.storeRef}:${ref.expect}`, target, `${ref.sha}:${ref.storeRef}`, ...pushOptions];
}

/** The helper ref's delete. It runs with an EMPTY shallow file: in a shallow workspace git breaks off a delete otherwise. */
export function gitDataCarrierDeleteArgv(
  target: string,
  ref: { storeRef: string; expect: string },
  pushOptions: readonly string[] = [],
): string[] {
  return ["push", `--force-with-lease=${ref.storeRef}:${ref.expect}`, target, `:${ref.storeRef}`, ...pushOptions];
}

/** An `ls-remote` answer. `complete` = it covers every ref of the store, peers' included. */
type StoreListing = { out: string; complete: boolean };

type PushPlan = {
  /** How many store tips the check newly kept on rescue branches (paged as a count; an earlier set-aside is not, F6). */
  rescued: number;
  /** Step 1: rescue heads, pushed non-force. */
  rescueRefs: GitDataPushRef[];
  /** Step 2: the differing heads and tags, each compare-and-swapped against `expect` ("" = the store had none). */
  updates: GitDataPushRef[];
  /** Store heads with no same-name local branch (rescue heads excluded): the D5 fetch's input. */
  storeOnlyHeads: StoreRef[];
  /**
   * Local heads strictly BEHIND their store head (CTO R2): neither rescued nor pushed, since pushing one would only
   * rewind the store branch. While any exists the stale-workspace notice stays (the user is behind their saved work).
   */
  behind: number;
  /** What the check saw in the store, for the helper commit. */
  listing: StoreListing;
};

/** `shallowBoundaries`: the cut, for the helper push and the helper ref's delete only. */
type Transport = (gitArgs: string[], shallowBoundaries?: readonly string[]) => Promise<unknown>;
type HashedIds = { workspaceIdHash: string; worktreeIdHash: string };

/**
 * Lists the store. No patterns: git leaves out whatever ANY ref of the store reaches, so the helper commit must know the
 * peers' refs too (protocol v2 otherwise filters server-side). An answer over the 10 MiB limit is asked for again with the
 * member's own heads, tags and helper ref only, so one member's many refs cannot stop another member's save or orphan `carry`.
 */
async function listStore(
  transport: Transport,
  pushTarget: string,
  prefix: string,
  skipUnfiltered = false,
): Promise<StoreListing> {
  if (!skipUnfiltered) {
    try {
      return { out: String(await transport(["ls-remote", pushTarget])), complete: true };
    } catch (err) {
      const code = typeof err === "object" && err !== null && "code" in err ? (err as { code?: unknown }).code : undefined;
      if (code !== "ERR_CHILD_PROCESS_STDIO_MAXBUFFER") throw err;
    }
  }
  const own = await transport(["ls-remote", pushTarget, `${prefix}heads/*`, `${prefix}tags/*`, `${prefix}carry`]);
  return { out: String(own), complete: false };
}

async function prePushStoreCheck(args: {
  workspacePath: string;
  worktreeId: string;
  pushTarget: string;
  transport: Transport;
  ids: HashedIds;
}): Promise<PushPlan> {
  const { workspacePath, worktreeId, pushTarget, transport, ids } = args;
  const prefix = storeNamespace(worktreeId);
  const checkNs = `refs/soleur-check/${worktreeId}/`;

  const listing = await listStore(transport, pushTarget, prefix);
  const store = parseStoreListing(listing.out, prefix);
  const local = await listLocalRefs(workspacePath);

  const updates: GitDataPushRef[] = [];
  const rescueRefs = new Map<string, string>(); // store ref -> sha
  const toCheck: Array<{ l: LocalRef; s: StoreRef; storeRef: string }> = [];
  const movedRescues: LocalRef[] = [];
  for (const l of local) {
    const key = `${l.kind}/${l.name}`;
    const s = store.get(key);
    if (s?.sha === l.sha) continue; // equal: nothing to check, nothing to push
    const storeRef = `${prefix}${key}`;
    if (l.kind === "heads" && l.name.startsWith(RESCUE_BRANCH_PREFIX)) {
      if (rescueNameHolds(l.name, l.sha)) rescueRefs.set(storeRef, l.sha);
      else movedRescues.push(l);
      continue;
    }
    updates.push({ sha: l.sha, storeRef, expect: s?.sha ?? "", ...(l.peeled === null ? {} : { commit: l.peeled }) });
    if (s) toCheck.push({ l, s, storeRef });
  }
  // (CTO R1) The cap bounds what costs per-ref git or can add a step-1 ref: the refs the store holds at another sha
  // (each may also add one rescue ref), the rescue refs, and one fresh name per moved rescue branch (R5). A ref the store
  // lacks needs no check, so it does not count: step 2 carries any number of those, in pushes of at most N leases.
  if (toCheck.length + rescueRefs.size + movedRescues.length > GIT_DATA_MAX_DIFFERING_REFS) {
    throw new GitDataPrePushCheckError("too_many_refs");
  }
  if (movedRescues.length > 0) {
    log.warn(
      { ...ids, count: movedRescues.length },
      "git-data pre-push check: a local rescue branch no longer holds the commit its name records; its own name stays local and is not pushed",
    );
  }
  const localHeads = new Set(local.filter((l) => l.kind === "heads").map((l) => l.name));
  const storeOnlyHeads = [...store.values()].filter(
    (s) => s.kind === "heads" && !s.name.startsWith(RESCUE_BRANCH_PREFIX) && !localHeads.has(s.name),
  );

  const runner = async (gitArgs: string[], cwd: string) => ({ stdout: await localGit(cwd, gitArgs) });
  /** A name the STORE holds at another commit is skipped: its non-force push would be rejected. */
  const heldElsewhere = (sha: string) => (n: string) => {
    const held = store.get(`heads/${n}`);
    return held !== undefined && held.sha !== sha;
  };
  let rescued = 0;
  const behindRefs = new Set<string>();
  let usedCheckNs = false;
  try {
    // (CTO R5) A moved rescue branch's tip (the agent committed on it) goes to the store under its OWN content name, in
    // step 1, non-force. The moved name itself is never pushed, so the store's rescue head of that name stays intact.
    // Not a rescue of a store tip: not counted in `rescued` (no page).
    for (const l of movedRescues) {
      let name: string;
      try {
        name = await createFreshRescueBranch(runner, workspacePath, l.sha, heldElsewhere(l.sha));
      } catch (err) {
        throw new GitDataPrePushCheckError("rescue_failed", pathFreeCause(err));
      }
      if (store.get(`heads/${name}`)?.sha !== l.sha) rescueRefs.set(`${prefix}heads/${name}`, l.sha);
    }
    // Which listed store objects are missing here: exit 1 is "missing"; anything else is a local fault (fail closed). A tag
    // that is here without its target is missing too (tagTargetIsHere, exit 128).
    const missing: typeof toCheck = [];
    let refetch = false;
    for (const c of toCheck) {
      const r = await localGitTry(workspacePath, ["cat-file", "-e", c.s.sha]);
      if (r.ok) {
        if (c.s.kind !== "tags" || (await tagTargetIsHere(workspacePath, c.s.sha))) continue;
        refetch = true;
      } else if (r.exit !== 1) throw new GitDataPrePushCheckError("local_git_failed", pathFreeCause(r.err));
      missing.push(c);
    }
    if (missing.length > 0) {
      // ONE clear (a crashed earlier call's leftovers) and ONE fetch for every missing ref (review A5).
      await clearCheckNamespace(workspacePath, checkNs);
      usedCheckNs = true;
      const dest = (c: (typeof toCheck)[number]) => `${checkNs}${c.s.kind}/${c.s.name}`;
      await transport([
        "fetch",
        // `--refetch` asks for a pack consolidation afterwards: not in a live workspace, in the middle of a save.
        ...(refetch ? ["--refetch", "--no-auto-maintenance"] : []),
        "--no-tags",
        "--update-shallow",
        pushTarget,
        ...missing.map((c) => `+${c.storeRef}:${dest(c)}`),
      ]);
      const landed = await localRefShas(workspacePath, checkNs);
      for (const c of missing) {
        if (landed.get(dest(c)) !== c.s.sha) throw new GitDataPrePushCheckError("fetch_mismatch");
      }
    }
    for (const c of toCheck) {
      const storeCommit = await localCommitOf(workspacePath, c.s.sha);
      if (storeCommit === null) continue; // a store tag on a blob or tree: no history to rescue (A6)
      if (c.l.kind === "heads") {
        // `<storeTip>` FIRST: the reverse order misses a store tip strictly ahead of the local ref. The listed local
        // sha, not the ref name: that sha is what step 2 pushes.
        if ((await localGitTry(workspacePath, ["merge-base", "--is-ancestor", storeCommit, c.l.sha])).ok) continue;
        // (CTO R2) The local head strictly BEHIND the store (exit 0 only; any other exit keeps the rescue path): the
        // store already holds all of it. No rescue, no push: pushing would only rewind the store branch.
        if ((await localGitTry(workspacePath, ["merge-base", "--is-ancestor", c.l.sha, storeCommit])).ok) {
          behindRefs.add(c.storeRef);
          continue;
        }
      } else {
        if ((c.l.peeled ?? c.l.sha) === storeCommit) continue;
        // A local tag on a blob or tree peels to no commit (null): it differs, so the store's commit is rescued (A6).
        if ((await localCommitOf(workspacePath, c.l.sha)) === storeCommit) continue;
      }
      // (CTO F6) A tip the session-start set-aside already keeps on a local rescue branch whose name holds it was paged
      // then: it is not counted again (no second page), so this save can clear overlay-pending. The branch is still
      // ensured (idempotent) and its rescue head pushed when the store lacks it.
      const alreadySetAside = local.some(
        (r) => r.kind === "heads" && r.sha === storeCommit && rescueNameHolds(r.name, storeCommit),
      );
      let name: string;
      try {
        name = await createFreshRescueBranch(runner, workspacePath, storeCommit, heldElsewhere(storeCommit));
      } catch (err) {
        throw new GitDataPrePushCheckError("rescue_failed", pathFreeCause(err));
      }
      if (!alreadySetAside) rescued += 1;
      if (store.get(`heads/${name}`)?.sha !== storeCommit) rescueRefs.set(`${prefix}heads/${name}`, storeCommit);
    }
  } finally {
    if (usedCheckNs) {
      try {
        await clearCheckNamespace(workspacePath, checkNs);
      } catch (err) {
        // A leftover is harmless (the next check clears it first), but it must be visible. Message path, path-free.
        reportSilentFallback(null, {
          feature: "worktree_lease",
          op: "git_data_prepush_check_ns_clear",
          extra: { ...ids, ...pathFreeCause(err) },
          message: "git-data pre-push check: could not clear the check namespace (the next check clears it first)",
        });
      }
    }
  }
  return {
    rescued,
    rescueRefs: [...rescueRefs].map(([storeRef, sha]) => ({ storeRef, sha })),
    updates: updates.filter((u) => !behindRefs.has(u.storeRef)),
    storeOnlyHeads,
    behind: behindRefs.size,
    listing,
  };
}

/** What one save's helper commit did (#15060). */
interface HelperState {
  /** The helper ref in the store, as the newest listing shows it or as this save last pushed it. `""` = absent. */
  at: string;
  /** For the failure reports: the helper that the pushes now running rely on. */
  carrier: "none" | "landed_with_cut" | "landed_without_cut" | "failed";
  /** A helper with a cut landed in this save. */
  cutLanded: boolean;
  /** This save went back into `unpushedSaves` before its first helper push. */
  covered: boolean;
  /** Why the store refused the refs that end in `push_backlog`. */
  backlogRefusal?: PushRefusal;
}

/** The checked-out branch first, then by name; saves that fail take turns, so one head that always fails cannot block the rest. */
async function headOnTurn(save: OpenSave, heads: readonly GitDataPushRef[]): Promise<GitDataPushRef | undefined> {
  const { workspacePath, workspaceId, worktreeId } = save;
  if (heads.length === 0) return undefined;
  const at = await localGitTry(workspacePath, ["symbolic-ref", "--quiet", "HEAD"]); // fails on a detached HEAD
  const current = at.ok ? `${storeNamespace(worktreeId)}${at.out.trim().replace(/^refs\//, "")}` : undefined;
  const rest = heads.filter((h) => h.storeRef !== current).sort((a, b) => (a.storeRef < b.storeRef ? -1 : 1));
  const inTurn = [...heads.filter((h) => h.storeRef === current), ...rest];
  return inTurn[(saveState.failedSaves.get(worktreeKey(workspaceId, worktreeId)) ?? 0) % inTurn.length];
}

/**
 * Sends the refs of one save and answers whether a push took its transient retry.
 *
 * First the helper commit, if the save needs one (git-data-push-carrier.ts), then step 1 (the rescue heads), then step 2
 * (heads, then tags, in groups). A save has ONE repair, used at its first failure:
 *  - a push of step 1 or 2 that the store refused for missing objects or a lock: one helper for every ref still missing, old
 *    refs included, then that push once more;
 *  - a helper refused with a lock text: the same helper once more;
 *  - a helper that failed otherwise: a helper for any missing rescue heads plus one head, and that head alone right after the rescue heads.
 * When the repair fails too the save goes on as it would without a helper: the store checks every ref it accepts.
 */
async function sendRefs(args: {
  save: OpenSave;
  plan: PushPlan;
  helper: HelperState;
  pushTarget: string;
  pushOptions: readonly string[];
  transport: Transport;
  ids: HashedIds;
}): Promise<boolean> {
  const { save, plan, helper, pushTarget, pushOptions, transport, ids } = args;
  const { workspacePath, worktreeId, leaseGeneration } = save;
  const prefix = storeNamespace(worktreeId);
  const isHead = (r: GitDataPushRef) => r.storeRef.startsWith(`${prefix}heads/`);
  const leased = (refs: GitDataPushRef[]) => gitDataLeasedPushArgv(pushTarget, refs, pushOptions);
  const rescue = (refs: GitDataPushRef[]) => gitDataRescuePushArgv(pushTarget, refs, pushOptions);

  // Step 2's refs: heads before tags, at most GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE pushes of at most N leases per save.
  const ordered = [...plan.updates.filter(isHead), ...plan.updates.filter((r) => !isHead(r))];
  const thisSave = ordered.slice(0, GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE * GIT_DATA_MAX_DIFFERING_REFS);
  const heads = thisSave.filter(isHead);
  // Rescue heads lead `sent` so >100 old local heads cannot evict Step 1 rescue heads from the repair cap.
  const sent = [...plan.rescueRefs, ...heads, ...thisSave.filter((r) => !isHead(r))];

  let listing = plan.listing;
  let repairLeft = true;
  let reported = false;
  let retried = false;
  let leftOut = new Set<GitDataPushRef>();

  const listAgain = async (): Promise<(r: GitDataPushRef) => boolean> => {
    listing = await listStore(transport, pushTarget, prefix, !listing.complete);
    helper.at = listedSha(listing.out, carrierRef(worktreeId));
    const now = parseStoreListing(listing.out, prefix);
    return (r) => now.get(r.storeRef.slice(prefix.length))?.sha !== r.sha;
  };

  type Helper = { commit: string; boundaries?: readonly string[]; leftOut: GitDataPushRef[] };
  const buildHelper = async (refs: readonly GitDataPushRef[], withOldRefs: boolean): Promise<Helper | null> => {
    if (!listing.complete) throw new Error("git-data: the store has too many refs to compute a cut");
    const git = (a: string[]) => localGit(workspacePath, a);
    const gitDir = join(workspacePath, ".git");
    const p = await planCarrier(git, { gitDir, listing: listing.out, ownPrefix: prefix, refs, withOldRefs });
    if (p.kind === "not-needed") return null;
    return { commit: await makeCarrier(git, p.parents), boundaries: p.boundaries, leftOut: p.leftOut };
  };
  const helperLanded = (h: Helper): void => {
    helper.at = h.commit;
    helper.carrier = h.boundaries === undefined ? "landed_without_cut" : "landed_with_cut";
    if (h.boundaries !== undefined) helper.cutLanded = true;
  };
  const pushHelper = async (h: Helper): Promise<void> => {
    if (!helper.covered) {
      // From here the save takes longer than one that a shutdown may miss (#14713). If the shutdown has begun, mark now.
      helper.covered = true;
      if (saveState.shutdown) failUnpushedSave(save);
      else saveState.unpushedSaves.add(save);
    }
    const ref = { sha: h.commit, storeRef: carrierRef(worktreeId), expect: helper.at };
    await transport(gitDataCarrierPushArgv(pushTarget, ref, pushOptions), h.boundaries);
    helperLanded(h);
  };
  const isLock = (err: unknown) => pushRefusalOf(err) === "shallow_lock";
  /** A refused `.git` shape, no connection, no sign-in, or the fence: the save stops, with or without a helper. */
  const throwIfFinal = (err: unknown): void => {
    if (err instanceof HostGitRefusedError || stopsTheSave(err)) throw err;
  };
  /** The helper failed (`h` null: before its push) and the save goes on. One report per save. */
  const helperFailed = (err: unknown, h: Helper | null): void => {
    throwIfFinal(err);
    helper.carrier = "failed";
    if (reported) return;
    reported = true;
    reportSilentFallback(null, {
      feature: "worktree_lease",
      op: "git_data_push_cut_failed",
      extra: {
        ...ids,
        leaseGeneration,
        reason: h === null ? "plan_failed" : isLock(err) ? "store_shallow_locked" : "push_failed",
        ...pathFreeCause(err),
      },
      message: "git-data: the helper commit of a save could not be used; the save goes on without it",
    });
  };
  /** Builds and pushes a repair helper for `refs`; answers it once it is in the store, `null` when none is needed or it failed. */
  const useHelper = async (refs: readonly GitDataPushRef[]): Promise<Helper | null> => {
    let h: Helper | null = null;
    try {
      h = await buildHelper(refs, true);
      if (h !== null) await pushHelper(h);
      return h;
    } catch (err) {
      helperFailed(err, h);
      return null;
    }
  };

  /** The helper of the whole save, and its repair. Answers the head to push alone when the repair went to one head. */
  const firstHelper = async (): Promise<GitDataPushRef | undefined> => {
    let h: Helper | null = null;
    let failure: unknown;
    try {
      h = await buildHelper(sent, false);
      if (h !== null) await pushHelper(h);
      return undefined;
    } catch (err) {
      failure = err;
    }
    throwIfFinal(failure);
    repairLeft = false;
    if (!listing.complete) {
      helperFailed(failure, h); // listing again would give the same answer, so there is no repair to make
      return undefined;
    }
    const isMissing = await listAgain();
    if (h !== null && helper.at === h.commit) {
      helperLanded(h); // the store took it although our side gave up (a timeout)
      return undefined;
    }
    if (h !== null && isLock(failure)) {
      try {
        await pushHelper(h);
      } catch (err) {
        helperFailed(err, h);
      }
      return undefined;
    }
    helperFailed(failure, h);
    const head = await headOnTurn(save, heads.filter(isMissing));
    if (head !== undefined) await useHelper([...plan.rescueRefs.filter(isMissing), head]);
    return head;
  };

  /**
   * One push. (#8211 fix-forward 2) ONE retry on a POSITIVE-MATCH transient class: a first push of 2+ refs from
   * a shallow clone can hit `remote failure` / `failed to report status`. The deterministic refusals — `shallow
   * update not allowed`, fence rejects (`stale lease generation` / `remote: git-data fence:`) and lease rejections —
   * are never retried. The execFile rejection carries git's stderr on `err.stderr`; `err.message` is the fallback.
   * Before the retry the store is listed again and only the refs not yet at their new sha are resent: a ref the
   * failed attempt did land would otherwise fail its own lease ("stale info") against our own write.
   */
  const pushStep = async (refs: GitDataPushRef[], build: (refs: GitDataPushRef[]) => string[]): Promise<void> => {
    try {
      await transport(build(refs));
      return;
    } catch (pushErr) {
      if (!TRANSIENT_PUSH_RE.test(stderrOf(pushErr))) throw storeMovedOr(pushErr);
      // Observability (review P3): the transient class this retry exists for must stay measurable. The phrase is
      // deliberately disjoint from the Better Stack failure queries (`git-data replication push failed`,
      // `git-data replication shed`).
      log.warn({ ...ids, leaseGeneration }, "git-data replication push transient — retrying once");
      retried = true;
    }
    const remaining = refs.filter(await listAgain());
    if (remaining.length === 0) return;
    await pushOnce(remaining, build);
  };
  const pushOnce = async (refs: GitDataPushRef[], build: (refs: GitDataPushRef[]) => string[]): Promise<void> => {
    try {
      await transport(build(refs));
    } catch (err) {
      throw storeMovedOr(err);
    }
  };
  /** {@link pushStep}, with the save's one repair when the store lacks something. The leases of heads and tags never change. */
  const pushOrRepair = async (refs: GitDataPushRef[], build: (refs: GitDataPushRef[]) => string[]): Promise<void> => {
    try {
      return await pushStep(refs, build);
    } catch (err) {
      if (!repairLeft || !listing.complete || !helperCanCure(err)) throw err;
      repairLeft = false;
      const isMissing = await listAgain();
      const h = await useHelper(sent.filter(isMissing));
      if (h === null) throw err;
      leftOut = new Set(h.leftOut);
      // A rescue head is never left behind: the heads that follow would overwrite the only ref to that tip.
      const again = refs.filter((r) => isMissing(r) && (build === rescue || !leftOut.has(r)));
      if (again.length > 0) await pushOnce(again, build);
    }
  };

  const alone = sent.length > 0 ? await firstHelper() : undefined;

  // Step 1 (only when a rescue head is new or moved in the store): non-force, alone, before any head or tag.
  if (plan.rescueRefs.length > 0) await pushOrRepair(plan.rescueRefs, rescue);
  if (alone !== undefined) {
    await pushOnce([alone], leased);
    helper.carrier = "failed"; // that helper covered this head only: a refusal below says nothing about the cut
  }
  // Step 2: every differing head and tag, compare-and-swap per ref (review D2), no --atomic (F20). Heads before tags,
  // in sequential pushes of at most N leases (CTO R1), each its own step with its own transient retry, and at most
  // GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE pushes per save (CTO F1): a larger backlog (an agent's `git fetch --tags`) throws
  // `push_backlog` after those pushes, so the catch writes backup-pending and pages. A failed push throws as before.
  // Either way the pushes already made stay, and the next save compares again and sends only what is left.
  // Step 2 and the `plain` overflow loop share the chunk budget so worst-case slot hold stays within 1,410 s (E5).
  const rest = thisSave.filter((r) => r !== alone);
  let chunksUsed = 0;
  let deferredStep2 = 0;
  for (let i = 0; i < rest.length; i += GIT_DATA_MAX_DIFFERING_REFS) {
    const chunk = rest.slice(i, i + GIT_DATA_MAX_DIFFERING_REFS).filter((r) => !leftOut.has(r));
    if (chunk.length === 0) continue;
    if (chunksUsed >= GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE) {
      deferredStep2 += chunk.length;
      continue;
    }
    chunksUsed++;
    await pushOrRepair(chunk, leased);
  }
  // (#15060) Old refs the repair had no room for: a plain try in groups of their own (within the shared chunk budget),
  // since a store with full history takes them. A refusal here does not stop the next group; the save ends as
  // `push_backlog` and the next one takes more.
  const plain = rest.filter((r) => leftOut.has(r));
  let refused = deferredStep2;
  for (let i = 0; i < plain.length; i += GIT_DATA_MAX_DIFFERING_REFS) {
    const chunk = plain.slice(i, i + GIT_DATA_MAX_DIFFERING_REFS);
    if (chunksUsed >= GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE) {
      refused += chunk.length;
      continue;
    }
    chunksUsed++;
    try {
      await pushOnce(chunk, leased);
    } catch (err) {
      if (!helperCanCure(err)) throw err;
      helper.backlogRefusal = pushRefusalOf(err);
      refused += chunk.length;
    }
  }
  const remaining = ordered.length - thisSave.length + refused;
  if (remaining > 0) throw new GitDataPrePushCheckError("push_backlog", {}, { landed: ordered.length - remaining, remaining });
  return retried;
}

/**
 * (review D5) While overlay-pending is present: bring the store heads this tree has no branch for into
 * `refs/remotes/git-data/<b>` (`--no-tags`; rescue heads never), so the user can still reach them, and answer whether
 * every one landed at its listed sha. A failure answers false (the marker stays) and never fails the replication.
 */
async function fetchStoreOnlyHeads(args: {
  workspacePath: string;
  worktreeId: string;
  pushTarget: string;
  transport: Transport;
  heads: StoreRef[];
  ids: HashedIds;
  userId: string;
}): Promise<boolean> {
  const { workspacePath, worktreeId, pushTarget, transport, heads, ids } = args;
  if (heads.length === 0) return true;
  if (heads.length > GIT_DATA_MAX_DIFFERING_REFS) {
    // Message path, counts and hashed ids only; paged like the fresh-clone cap, so the card's "We've been alerted"
    // stays true and the all-clear's `lastSeen` read sees it (review).
    reportSilentFallback(null, {
      feature: "worktree_lease",
      op: "git_data_store_heads_over_cap",
      extra: { ...ids, count: heads.length, max: GIT_DATA_MAX_DIFFERING_REFS },
      message: "git-data: too many store-only heads to fetch; the stale-workspace notice stays",
    });
    reportGitDataUnavailable({ reason: "other", phase: "session_end", userId: args.userId });
    return false;
  }
  const prefix = storeNamespace(worktreeId);
  const dest = (b: string) => `${GIT_DATA_REMOTE_TRACKING_PREFIX}${b}`;
  try {
    await transport([
      "fetch",
      "--no-tags",
      "--update-shallow",
      pushTarget,
      ...heads.map((h) => `+${prefix}heads/${h.name}:${dest(h.name)}`),
    ]);
    const landed = await localRefShas(workspacePath, GIT_DATA_REMOTE_TRACKING_PREFIX);
    return heads.every((h) => landed.get(dest(h.name)) === h.sha);
  } catch (err) {
    reportSilentFallback(null, {
      feature: "worktree_lease",
      op: "git_data_store_heads_fetch",
      extra: { ...ids, ...pathFreeCause(err) },
      message: "git-data: could not fetch the store-only heads after a save; the stale-workspace notice stays",
    });
    return false;
  }
}

/**
 * A copy of `err` for a report, with the raw ids replaced (review A7): the transport's error embeds its argv and stderr,
 * which name the user's namespace (`refs/soleur/worktrees/<user id>/`), the repository (`<workspace id>.git`) and the
 * `worktree-id` push option. The thrown error is unchanged.
 */
function withoutRawIds(err: unknown, ids: string[]): unknown {
  if (!(err instanceof Error)) return err;
  const live = ids.filter((id) => id.length > 0);
  const scrub = (s: string) => live.reduce((acc, id) => acc.split(id).join("<redacted-id>"), s);
  const copy = new Error(scrub(err.message));
  copy.name = err.name;
  copy.stack = err.stack === undefined ? undefined : scrub(err.stack);
  const e = err as { code?: unknown; stderr?: unknown };
  if (typeof e.code === "number" || typeof e.code === "string") Object.assign(copy, { code: e.code });
  if (typeof e.stderr === "string") Object.assign(copy, { stderr: scrub(e.stderr) });
  return copy;
}

/**
 * Write backup-pending unless the user is DEFINITELY no longer a member (review A8, CLO F2). An erasure (account
 * deletion, member removal) that ran while this call was in flight has already removed the markers, and writing one now
 * would bring it back. But the marker is also what keeps the redeploy reap from deleting this workspace's working copy,
 * the only copy of the unsaved work (CTO D1), so the re-check is three-state: only a definite non-member skips the
 * write; an indeterminate answer (a Supabase blip) writes it. A workspace erased on this host since the save started
 * skips it too (#14696), checked after the re-check's await. The page is sent either way, also for an erased
 * workspace: here a push or a queue failed, which says something about the store.
 */
async function markBackupPending(save: OpenSave): Promise<void> {
  const { workspaceId, worktreeId, userId } = save;
  // Until the answer, a shutdown must find this save; after it, a shutdown must not mark a user who is no longer a member.
  saveState.unpushedSaves.add(save);
  const membership = await checkGitDataMembership({ userId, workspaceId, op: "write" }).finally(() =>
    saveState.unpushedSaves.delete(save),
  );
  if (membership === "non-member") return;
  if (!erasedDuringSave(save, "marker")) writeBackupPending(workspaceId, worktreeId);
}

/** The SHED outcome: this session's changes were not replicated, so the card says so, and the shed is reported. */
async function shedReplication(save: OpenSave, queue: "slot" | "worktree"): Promise<GitDataReplicationOutcome> {
  const { workspaceId, worktreeId } = save;
  // (#13891, CTO V1/V4) A shed leaves this session's changes un-replicated: the user's card says so.
  await markBackupPending(save);
  pageUnavailable(save, "other");
  // SHED — do not block session end. Reported rather than silently dropped: a shed is a
  // real capacity signal, and a gap nobody can see is indistinguishable from a bug
  // (cq-silent-fallback-must-mirror-to-sentry).
  reportSilentFallback(
    new Error(
      queue === "slot"
        ? `git-data replication shed: ${GIT_DATA_MAX_CONCURRENT} slots busy for ${GIT_DATA_QUEUE_TIMEOUT_MS}ms`
        : `git-data replication shed: an earlier replication of the same worktree held it for ${GIT_DATA_QUEUE_TIMEOUT_MS}ms`,
    ),
    {
      feature: "git_data_replication",
      op: "queue_shed",
      tags: { limit: String(GIT_DATA_MAX_CONCURRENT), queue },
    },
  );
  // PSEUDONYMISED, never the raw ids (#6982 review). workspace_id === auth.users.id
  // (mig-053 N2), so a bare workspaceId here is a raw user identifier on the app log
  // sink — and Vector's `pii_scrub_string` does not scrub a bare UUID in free text.
  // That is the same reasoning that put a UUID redactor in the git-data HOST emitter in
  // this PR; this module was the app-side outlier. Matches the sibling git-data-client.ts,
  // which already logs `workspaceIdHash`. worktreeId rides the same treatment: it is a
  // stable PER-USER identifier, so leaving it bare would defeat the point.
  log.warn(
    {
      workspaceIdHash: hashUserId(workspaceId),
      worktreeIdHash: hashUserId(worktreeId),
      limit: GIT_DATA_MAX_CONCURRENT,
      queue,
    },
    "git-data replication shed — queue timeout; session end is not blocked",
  );
  return {
    status: "shed",
    slotsBusy: GIT_DATA_MAX_CONCURRENT,
    queueTimeoutMs: GIT_DATA_QUEUE_TIMEOUT_MS,
  };
}

interface ReplicateToGitDataParams {
  workspacePath: string;
  workspaceId: string;
  /**
   * The PER-USER worktree id (ADR-068 D0 amendment) that owns this push's ref
   * namespace + fence generation stream. Each user pushes ONLY to
   * `refs/soleur/worktrees/<worktreeId>/…`, so a push never touches a peer
   * user's commits under a 2nd writer. Required — a missing/hardcoded worktree
   * id would re-pin the workspace to one fence stream (Sharp Edge).
   */
  worktreeId: string;
  leaseGeneration: number;
  /**
   * The session user on whose behalf the push runs. MANDATORY + authorizing when
   * `isGitDataStoreEnabled()` (D2 resolution, `hr-write-boundary-sentinel-sweep-all-write-sites`):
   * the push is refused unless this user is a member of `workspaceId`, keyed on the
   * EXACT `workspaceId` that builds the push URL (no re-derivation). Closes the
   * logic-bug cross-tenant WRITE (TS-1). Both call sites (agent-runner,
   * cc-dispatcher) already thread the session userId.
   */
  userId: string;
}

export async function replicateToGitData(params: ReplicateToGitDataParams): Promise<GitDataReplicationOutcome> {
  if (!isGitDataStoreEnabled()) return { status: "disabled" };
  const { workspaceId, worktreeId } = params;
  assertSafeWorkspaceId(workspaceId);
  assertSafeWorktreeId(worktreeId);
  const save: OpenSave = {
    ...params,
    erasedAtStart: hasWorkspaceErasureTombstone(workspaceId) !== false,
    paged: false,
  };
  saveState.unpushedSaves.add(save);
  try {
    return await authorizeAndReplicate(save);
  } finally {
    saveState.unpushedSaves.delete(save);
  }
}

async function authorizeAndReplicate(save: OpenSave): Promise<GitDataReplicationOutcome> {
  const { workspaceId, worktreeId, userId } = save;

  // D2 write-boundary sentinel — authorize BEFORE any provision/remote/push so a
  // cross-tenant write never touches the transport. Fail-closed: a non-member,
  // an indeterminate RPC, or a missing userId denies. The deny telemetry (security
  // vs error) is emitted inside checkGitDataMembership; throw here so the push is
  // skipped. Placed OUTSIDE the push try/catch below so a DENY is not mislabeled
  // as a generic "git_data_replication_push" transport failure.
  // (fix round 2, data-integrity DISSENT-V4) Three-state, like markBackupPending: an INDETERMINATE answer (a Supabase
  // blip) still refuses the push, but first writes backup-pending and pages, because the marker is what keeps a
  // redeploy from deleting the only copy of this session's work (CTO D1). Only a DEFINITE non-member skips the marker.
  // (#14696) A failed token mint is retried here, before the chain and the slot, so a waiting save holds neither (ADR-068,
  // 2026-12-25 addendum). No marker is written while it waits, so the card never shows an unfinished state.
  const membership = await checkGitDataMembership({
    userId,
    workspaceId,
    op: "write",
    mintRetryDelayMs: saveMintRetryDelayMs,
  });
  if (membership !== "member") {
    if (membership === "indeterminate") failUnpushedSave(save);
    throw new GitDataAuthorizationError(
      "write",
      membership === "indeterminate" ? "indeterminate" : "not-member",
      `git-data push refused for workspace ${workspaceId} (membership denied — D2)`,
    );
  }

  // (#13891, CTO V2 (6)) One call per worktree at a time in this process, from the slot wait through the push, so the
  // pre-push check's view of the store cannot go stale under a second call on the same worktree. The chain is entered
  // BEFORE the slot so a call queued behind its sibling does not hold a slot; its wait is bounded (review A5), so the
  // worst case is two queue windows (the chain's, then the slot's) before the shed.
  return withWorktreeChain(
    worktreeKey(workspaceId, worktreeId),
    () => replicateUnderChain(save),
    () => shedReplication(save, "worktree"),
  );
}

async function replicateUnderChain(save: OpenSave): Promise<GitDataReplicationOutcome> {
  const { workspacePath, workspaceId, worktreeId, leaseGeneration, userId } = save;
  // (#6982, W6) Bound what we send at a 2 vCPU host. Acquired AFTER the authorization
  // check so a denied write never consumes a slot, and released in `finally` below so a
  // throwing push cannot leak one.
  const slot = await acquireGitDataSlot();
  if (!slot) return shedReplication(save, "slot");

  const ids: HashedIds = { workspaceIdHash: hashUserId(workspaceId), worktreeIdHash: hashUserId(worktreeId) };
  // Which transport was running when a failure landed in the catch: `ssh` for the pin
  // resolution and the provision dial, `git` for the push. The pin-fault classifier reads
  // transport exit codes per transport (ssh 255, git 128) — #8572.
  let via: "ssh" | "git" = "ssh";
  const helper: HelperState = { at: "", carrier: "none", cutLanded: false, covered: false };
  try {
    // (#7226) Resolved first, so a store-enabled run without a valid pin performs NO ssh
    // (neither the provision below nor the push) and lands in this catch's existing report.
    const hostKeyPin = resolveGitDataHostKeyPin();
    // Provision MUST stay before the push (#8572): a missing ssh client reads as
    // `spawn ssh` ENOENT only here. Under git it surfaces as `sh: ssh: not found`, which
    // the classifier does not (and should not) treat as a pin fault.
    // (#14696) Checked right before the dial, after the queue waits: provisioning would re-create an erased repository.
    if (erasedDuringSave(save, "provision")) {
      throw new GitDataAuthorizationError(
        "write",
        "not-member",
        "git-data push refused: the workspace was erased while the save was running",
      );
    }
    await provisionGitDataRepo(workspaceId, hostKeyPin);
    ensureGitDataRemote(workspacePath, workspaceId);

    const transportKey = requireEnvKey("GIT_TRANSPORT_SSH_PRIVATE_KEY");
    // PER-USER NAMESPACE (ADR-068 D0-ref, epic #5274 Phase 3). Heads + tags land under
    // `refs/soleur/worktrees/<worktreeId>/`; the git-data host's pre-receive enforces that worktree-id=W may only write
    // `refs/soleur/worktrees/W/` (namespace ownership), and the fence's monotonic lease generation orders writers.
    // Cross-user visibility is `git fetch <peer namespace>`; GitHub `origin/main` stays canonical (rehydration intact).
    // Both heads and tags are carried so a local-only tag (never pushed to GitHub origin, so uncovered by GitHub
    // rehydration) still reaches the durable replica (#5817 review F1). NOT `--mirror`: a store-only ref is never
    // deleted. Push-options ride THIS push only, never origin/syncPush.
    //
    // TWO STEPS (#11704 CTO F12/T1b/F20, review D2/D3). Step 1 pushes the rescue heads ALONE (`--atomic`, non-force,
    // the same push-options and lease generation: the fence accepts an equal generation); if it fails (after its one
    // transient retry) this function THROWS before any head or tag moves, so the old tip stays referenced in the store.
    // The local rescue branches are KEPT after the push (review D3: the next session's agent must still see them), and
    // a rescue head already equal in the store is not pushed again. What `--atomic` does (F20): it protects a ref
    // REJECTED inside the ref transaction; it does not protect the transient `remote failure` / `failed to report
    // status` class, which is what rescue-first covers.
    //
    // STEP 2 IS PER-REF, NOT ATOMIC (F20): under `--atomic` one stale store head plus a later local ref that
    // refname-conflicts with it (store `heads/fix/x`, local `fix`) rejected every ref of every later push forever. A
    // partial rejection makes git exit non-zero and the outer catch reports it loudly (a lease rejection as
    // `store_moved`); it is not retried, and the success marker does not fire.
    via = "git";
    const pushOptions = [
      `--push-option=lease-gen=${leaseGeneration}`,
      `--push-option=worktree-id=${worktreeId}`,
    ];
    // Push to the EXPLICIT server-derived URL, never the remote NAME `git-data`: the name resolves through the agent-writable
    // `.git/config` (`remote.git-data.pushurl`, `url.<base>.insteadOf`), which could aim the key-auth push at another tenant's
    // repository on the same host (the host-key pin does not bind the repository path). `assertNoUrlRewrite` is a
    // preflight for the `url.*` keys (git-data-url-guard.ts); it is not a structural control.
    assertNoUrlRewrite(workspacePath);
    const pushTarget = gitDataRemoteUrl(workspaceId);
    const carryRef = carrierRef(worktreeId);
    const transport: Transport = (gitArgs, shallowBoundaries) => {
      // Guard 2 chokepoint: shallowBoundaries may ride ONLY a single-ref push/delete of this worktree's `carry` ref
      // with safe lease/push-option flags and explicit pushTarget.
      if (shallowBoundaries !== undefined) {
        const positionals: string[] = [];
        let afterDashDash = false;
        let badFlag = gitArgs[0] !== "push";
        for (const tok of gitArgs.slice(1)) {
          if (!afterDashDash && tok === "--") {
            afterDashDash = true;
            continue;
          }
          if (!afterDashDash && tok.startsWith("-")) {
            if (!/^--(?:force-with-lease|push-option)=[^\s\u0000]+$/.test(tok)) {
              badFlag = true;
              break;
            }
            continue;
          }
          positionals.push(tok);
        }
        const refspec = positionals[1] ?? "";
        const validRefspec =
          shallowBoundaries.length === 0
            ? refspec === `:${carryRef}`
            : /^[0-9a-f]{40}:/.test(refspec) && refspec.slice(41) === carryRef;
        if (badFlag || positionals.length !== 2 || positionals[0] !== pushTarget || !validRefspec) {
          throw new Error("git-data: shallowBoundaries is permitted on a single-ref helper push or delete only");
        }
      }
      return gitWithPrivateKeyAuth(gitArgs, transportKey, hostKeyPin, {
        cwd: workspacePath,
        timeout: TRANSPORT_TIMEOUT_MS,
        ...(shallowBoundaries === undefined ? {} : { shallowBoundaries }),
      });
    };
    // (#13891, CTO V2) The unconditional pre-push store check: on EVERY call, after provisioning and the url guard.
    // (H1) The backup-pending epoch is read just before the check lists the store, so any failure a sibling records
    // from here on (it may cover commits this call's listing did not see) blocks this call's clear below. A shutdown
    // from here on must not mark THIS save either: it would block the clear too (#14696), so both happen in one tick.
    saveState.unpushedSaves.delete(save);
    const epochBeforeCheck = backupPendingEpochs.get(worktreeKey(workspaceId, worktreeId)) ?? 0;
    const plan = await prePushStoreCheck({ workspacePath, worktreeId, pushTarget, transport, ids });
    // (#13891, CTO U6) Newer store history was kept on rescue branches: page (the count only, never a sha).
    if (plan.rescued > 0) reportGitDataStoreTipRescued({ phase: "session_end", userId, count: plan.rescued });

    helper.at = listedSha(plan.listing.out, carrierRef(worktreeId));
    // (#15060) A helper ref left by a save that was stopped. Held here: that save came from this copy of the workspace.
    const leftoverIsOurs =
      helper.at !== "" && (await localGitTry(workspacePath, ["cat-file", "-e", `${helper.at}^{commit}`])).ok;
    // True if a push took its single transient retry; reported as a bit on the success marker.
    const retried = await sendRefs({ save, plan, helper, pushTarget, pushOptions, transport, ids });
    // (#15060) In one tick with the clear: a shutdown during the delete below must not mark a save that has landed.
    saveState.unpushedSaves.delete(save);
    saveState.failedSaves.delete(worktreeKey(workspaceId, worktreeId));
    // (#13891, CTO V1/V2 (7)) The store now holds this session's changes. (H1) Compare-and-clear in one synchronous
    // tick (no await between the read and the unlink): a sibling that wrote backup-pending since the check keeps it.
    // No page here: the sibling already paged (the indeterminate branch and shedReplication both report).
    if ((backupPendingEpochs.get(worktreeKey(workspaceId, worktreeId)) ?? 0) === epochBeforeCheck) {
      clearGitDataMarker("backup-pending", workspaceId, worktreeId);
    } else {
      log.warn(
        { ...ids, leaseGeneration, op: "git_data_backup_pending_kept" },
        "git-data replication: backup-pending kept, a sibling call or a shutdown recorded a failure during this push",
      );
    }
    // (#15060) The proof that a workspace whose saves the store refused is saved again: read per workspace and worktree by
    // scripts/followthroughs/git-data-refused-saves-recovered-15060.sh. Exactly these two hashes (CLO, 2027-01-01). Remove
    // the line when that script has passed.
    if (helper.cutLanded || leftoverIsOurs) log.warn({ ...ids }, "git-data store save confirmed");
    if (helper.at !== "") {
      try {
        const ref = { storeRef: carrierRef(worktreeId), expect: helper.at };
        await transport(gitDataCarrierDeleteArgv(pushTarget, ref, pushOptions), []);
      } catch (err) {
        // Never a failed save: the next complete one deletes it.
        log.warn(
          { ...ids, op: "git_data_helper_ref_delete_failed", reason: pushRefusalOf(err) },
          "git-data: the helper ref of a completed save could not be deleted; the next save tries again",
        );
      }
    }
    // (review D5) The stale-workspace marker clears only when the check rescued nothing AND every store head this tree
    // has no branch for landed in refs/remotes/git-data/ (so the user can still reach it). After a rescue the card stays
    // one more session (V5).
    if (hasGitDataMarker("overlay-pending", workspaceId, worktreeId)) {
      const landed = await fetchStoreOnlyHeads({
        workspacePath,
        worktreeId,
        pushTarget,
        transport,
        heads: plan.storeOnlyHeads,
        ids,
        userId,
      });
      // (CTO R2) ... and no local head is still behind its store head.
      if (plan.rescued === 0 && plan.behind === 0 && landed) clearGitDataMarker("overlay-pending", workspaceId, worktreeId);
    }
    log.info({ ...ids, leaseGeneration }, "git-data replication push complete");
    // (#11704, CTO F6/F15) Replication-success marker. WARN, because the container shipper forwards
    // WARN and above only: the info line above never reaches Better Stack, so a success was
    // invisible off-box. Closed grammar, counts and bits only — NO workspace id, worktree id,
    // repo name, sha or lease generation (workspace_id === auth.users.id). The read side
    // (scripts/followthroughs/git-data-replication-signal.sh) matches it with its MARKER_RE
    // regex (a test extracts that regex and runs it against this message), so the phrase must
    // occur ONLY here, on the success branch.
    //
    // CAPPED (F15): at most ONE marker per 60 s per process per `transient_retried` value, so
    // the volume is bounded by process uptime rather than by pushes (this fires once per
    // successful replication, i.e. per leader completion). The first success after idle always
    // emits, so `markers > 0` in a window still proves "at least one replication"; the marker is
    // PRESENCE evidence, not a count, and not per-user coverage. The `push complete` info line
    // above is not capped.
    const transientRetried = retried ? 1 : 0;
    const now = Date.now();
    const last = lastSuccessMarkerAt[transientRetried];
    // `now < last`: a wall clock stepped backwards must not silence the marker until it catches up.
    if (last === null || now < last || now - last >= SUCCESS_MARKER_WINDOW_MS) {
      lastSuccessMarkerAt[transientRetried] = now;
      log.warn(
        { gitDataReplicationSuccess: 1, transientRetried },
        `git_data_replication_success=1 transient_retried=${transientRetried}`,
      );
    }

    return { status: "replicated" };
  } catch (err) {
    // The erased-workspace stop above, and nothing else in this block, throws this type: no marker and no page.
    if (err instanceof GitDataAuthorizationError) throw err;
    const turnKey = worktreeKey(workspaceId, worktreeId);
    saveState.failedSaves.set(turnKey, (saveState.failedSaves.get(turnKey) ?? 0) + 1);
    // (#15060) Two closed values for the reports below. `landed_with_cut` with `missing_objects` would disprove the fix.
    const isBacklog = err instanceof GitDataPrePushCheckError && err.reason === "push_backlog";
    const facts = { carrier: helper.carrier, refusal: isBacklog ? (helper.backlogRefusal ?? "other") : pushRefusalOf(err) };
    // (#13891, CTO V1/V3/V4) Any failure leaves this session's changes un-replicated: the user's card
    // says so at the next session start (and live at session end, sent by the caller).
    await markBackupPending(save);
    // (#8572) A pin fault (absent or invalid pin, no ssh client, host identity not
    // established on the provision dial) goes to the message path with the `pin_fault` tag that
    // `sentry_alert.git_data_host_key_pin_fault` pages on. The reason leads the message, so
    // each reason is its own Sentry issue. No stderr and no err.message is sent. Exactly one
    // capture per failure either way: the message path logs `{ err: null }`, so the pino
    // mirror has nothing to capture a second time.
    const pinFault = classifyGitDataPinFault(err, via);
    if (pinFault !== null) {
      reportGitDataPinFault(pinFault, {
        feature: "worktree_lease",
        op: "git_data_replication_push",
        message:
          `git-data replication push pin fault (${pinFault}): the workspace's objects were ` +
          "NOT replicated to the shared store",
        extra: {
          ...ids,
          leaseGeneration,
          // Hashed here, not at the emit boundary: GitDataPinFaultExtra refuses a raw userId.
          userIdHash: hashUserId(userId),
          via,
        },
      });
      throw err instanceof Error ? err : new Error(String(err));
    }
    // (#13891, CTO V4) Every backup-pending write except a pin fault pages, so the card's "We've been
    // alerted" is true by construction. The classifier only names the reason tag.
    pageUnavailable(save, classifyGitDataUnavailable(err, via) ?? "other");
    // (#13891, CTO V3) The pre-push store check could not prove the push safe, or the store moved under it.
    // Its own op, so triage reads "the check stopped a push", not "the push failed". MESSAGE PATH (err null), as in
    // git-data-pin-fault.ts (#8629): with an Error, the pino mirror captures it first and the op-tagged capture is
    // dropped. The reason and the path-free cause ride in `extra`.
    // (review) `push_backlog` is not a failed check: the check passed and this save's refs landed. Its own op and message,
    // so triage does not read "NOT replicated" for a save that sent up to 1024 refs.
    if (err instanceof GitDataPrePushCheckError && err.reason === "push_backlog") {
      reportSilentFallback(null, {
        feature: "worktree_lease",
        op: "git_data_push_backlog",
        extra: { ...ids, leaseGeneration, reason: err.reason, ...err.backlog, ...facts },
        message:
          "git-data push backlog: this save's refs landed in the shared store (count in extra.landed); the rest go " +
          "out on the next save, and the backup-pending marker stays until then",
      });
      throw err;
    }
    if (err instanceof GitDataPrePushCheckError) {
      reportSilentFallback(null, {
        feature: "worktree_lease",
        op: "git_data_prepush_check_failed",
        extra: { ...ids, leaseGeneration, reason: err.reason, ...err.causeFacts, ...facts },
        message:
          "git-data pre-push store check failed: the push did not complete so a newer store tip is not " +
          "overwritten; the workspace's objects were NOT replicated to the shared store",
      });
      throw err;
    }
    // A refused workspace (`.git` shape, or a `url.*` / unexpected `remote.*` rewrite) is not a fence reject or a transport
    // error: label it so triage does not chase the store. Unwrap a HostGitRefusedError attached via `cause` (e.g. from
    // ensureGitDataRemote) so Sentry and callers receive the path-free/UUID-free refusal with its closed `detail`.
    const hostGitRefusal =
      err instanceof HostGitRefusedError
        ? err
        : err instanceof Error && err.cause instanceof HostGitRefusedError
          ? err.cause
          : undefined;
    const refusal: HostGitRefusedError | GitDataUrlRewriteError | undefined =
      hostGitRefusal ?? (err instanceof GitDataUrlRewriteError ? err : undefined);
    if (refusal !== undefined) {
      reportSilentFallback(refusal, {
        feature: "worktree_lease",
        op: "git_data_replication_refused",
        extra: {
          ...ids,
          leaseGeneration,
          ...(hostGitRefusal?.detail ? { detail: hostGitRefusal.detail } : {}),
        },
        message:
          "git-data replication refused: the workspace config redirects git (a url/remote rewrite or a redirecting .git); " +
          "the workspace's objects were NOT replicated to the shared store",
      });
      throw refusal;
    }
    reportSilentFallback(withoutRawIds(err, [workspaceId, worktreeId, userId]), {
      feature: "worktree_lease",
      op: "git_data_replication_push",
      // Hashed here too. `hashExtraUserId` renames `userId` ONLY, so a bare workspaceId
      // (=== auth.users.id) reached BOTH sinks reportSilentFallback mirrors to. The commit
      // that hashed the two log.* calls above stopped one site short of its own title.
      extra: {
        ...ids,
        leaseGeneration,
        userId,
        ...facts,
      },
      message:
        "git-data replication push failed — a fence reject (stale lease-gen) or " +
        "transport error; the workspace's objects were NOT replicated to the shared store",
    });
    throw err instanceof Error ? err : new Error(String(err));
  } finally {
    // `finally`, not the end of `try`: the push above RE-THROWS on a fence reject or a
    // transport error, and a slot leaked on that path would permanently shrink the pool
    // until the process restarted — the failure mode being that replication silently
    // stops after N failures.
    releaseGitDataSlot();
  }
}
