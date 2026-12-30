/**
 * The adapter contract of the credential broker's interceptor (#11637 PR-3b1; CTO F67, F84, F92, F95, F98; ADR-325 Decision 1).
 * Types only: no value is exported and every import is `import type`, so this module adds nothing to any runtime closure.
 * `intercept.ts` re-exports these types, so an adapter imports only `@/server/credential-broker/intercept`.
 *
 * Shape of one hop: an adapter turns its carrier's request into an `InterceptedRequest`, the core decides a `BrokerVerdict`,
 * and the adapter turns the verdict back into its own wire. No verdict carries a token or a header value to inject: the
 * credential stays with the carrier, which attaches it only on `inject`. Only an `inject` of class `graphql` carries a body
 * (#14892): the query the core wrote, which goes on in place of the client's.
 *
 * What every adapter owes the core (the conformance table in `test/credential-broker/conformance/` is the executable half):
 *
 * - **Adapter obligation 1 - `complete` is honest.** `body()` reports `complete: false` whenever the carrier cut, truncated or
 *   could not read the whole body. It reads at most `VEND_BODY_CAP_BYTES + 1` bytes; `complete: true` promises the bytes are
 *   the entire body.
 * - **Adapter obligation 2 - `body()` is memoized and its bytes are the forwarded bytes (F98).** Every call returns the same
 *   bytes, and the carrier forwards exactly those bytes upstream, never a re-read of the client stream. On an `inject` of class
 *   `graphql` it forwards exactly the verdict's `body` instead, with that body's length, or refuses when it is empty (#14892).
 *   The request-target is forwarded exactly too, except that on `inject` the carrier may forward `repositoryCaseTarget` of it
 *   (PR-3e, CTO E6).
 * - **Adapter obligation 3 - the credential is attached only on `inject`, only to an inject host, only in the `Authorization`
 *   header (F95).** A `forward` and a `passthrough` go on with no credential and a refusal does not go on at all; nothing else
 *   in the request (another header, the request-target, the body) ever gets the credential. A carrier that substitutes a placeholder writes the placeholder
 *   itself, from its own session state, in place of whatever the client sent there (PR-3e, CTO E7).
 * - **Adapter obligation 4 - `stripHeaders` is removed.** On `inject` and on `forward` the carrier removes every request header whose name,
 *   lowercased with `_` read as `-` and trimmed, is in `stripHeaders`, before it forwards. A `forward` lists every header by
 *   which the upstream accepts an identity, so a carrier that cannot remove them refuses the request (PR-3e, CTO E4, O5).
 */
import type { VendCreateOutcome, VendCreateRequest } from "./vend-create";
import type { VendBinding, VendDeps } from "./vend-decision";
import type { VendReason, VendSubreason } from "./vend-audit-keys";

/** What the carrier can vouch for, declared once per adapter at `createInterceptor` (F84). */
export interface CarrierCapabilities {
  /** The carrier sees the CONNECT tunnel target: `connectTarget` is then required on every request. */
  connect: boolean;
  /** The carrier terminated TLS and saw the SNI: `sni` is then required on every request. */
  sni: boolean;
  /** The carrier keeps duplicate headers in order: `headers` then holds every copy, and exactly one `Host` is required. */
  duplicateHeaders: boolean;
}

/** The body as the carrier read it (adapter obligations 1 and 2). */
export interface InterceptedBody {
  bytes: Uint8Array;
  complete: boolean;
}

/** One request as the carrier will forward it. Raw: never a parsed URL, never folded or merged headers. */
export interface InterceptedRequest {
  /** As sent, case-sensitive: `get` is not `GET`. */
  method: string;
  /** The host the carrier vouches it will connect to. Required. */
  host: string;
  /** `host:port` of the tunnel; required when `connect` is declared, else null. */
  connectTarget: string | null;
  /** The TLS SNI the carrier terminated; required when `sni` is declared, else null. */
  sni: string | null;
  /** Exactly the origin-form `path?query` the carrier forwards. */
  requestTarget: string;
  /** Names as sent; order and duplicates kept when the carrier can (`duplicateHeaders`). */
  headers: ReadonlyArray<readonly [string, string]>;
  /** Reads at most cap + 1 bytes; memoized; called by the core at step 3 only, never for a passthrough. */
  body(): Promise<InterceptedBody>;
}

/** From the server's session registry (CLO B-7), never from a request field. */
export interface InterceptSession {
  binding: VendBinding;
  /** Lowercase `owner/repo`, from `sessionRepoScope` (F89). */
  repositories: readonly string[];
  /** GitHub's numeric ids of those repositories, from the mint's reply (PR-3e, CTO E8, N7): page 2 of a list names the id. */
  repositoryIds: readonly number[];
  /** The repository's default branch as GitHub spells it, read once at admission (#14893). Null: unknown, so every push is refused. */
  defaultBranch: string | null;
  /** The non-secret placeholder a substituting carrier injects against (F95). Refused anywhere but the one `Authorization` header. */
  credentialStandIn?: string;
}

/**
 * What an `inject` is for: an allowlisted read, the push discovery shapes (AC-L7), a write spent from a consumed approval, or a
 * GraphQL read in the core's own words (#14892).
 */
export type InjectClass = "read" | "push-discovery" | "git-push" | "rest" | "graphql";

/**
 * Rendered by the core; the adapter sends it as it is (status, `content-type`, body). JSON `{message, reason, approval_id?}` for
 * gh on the API hosts; `text/plain` for git's GET legs and archives on github.com and the archive host; on a Git LFS path of
 * github.com the LFS client's own type and `{message}`, the one form it prints (PR-3e, CTO N2). On the two git POST legs on
 * github.com (`/<repo>.git/git-receive-pack`, `/git-upload-pack`) a git-protocol reply, so git shows the agent the text (review
 * of #13848, CTO R1): `200 application/x-git-receive-pack-result` (side-band text, then `ng <ref> <reason>` per parsed ref) or
 * `200 application/x-git-upload-pack-result` (`ERR <text>`). Its body is bytes (pkt-lines). A 200 here is never a forwarded
 * request: whatever counts outcomes reads the verdict's `outcome`, never the status.
 */
export type BrokerReply =
  | { status: number; contentType: "text/plain" | "application/json" | "application/vnd.git-lfs+json"; body: string }
  | { status: number; contentType: "application/x-git-receive-pack-result" | "application/x-git-upload-pack-result"; body: Uint8Array };

/**
 * A refusal's reason: any vend reason but the two that mean "an approval is (or will be) waiting" (F92), and `chain-dead`,
 * which the core never decides (#11637 PR-3b2: the forwarder's latched route answers it, outside the core).
 */
export type BrokerDenyReason = Exclude<VendReason, "pending" | "no-approval" | "chain-dead">;

export type BrokerVerdict =
  | { outcome: "passthrough" }
  /** Send on without a credential (PR-3e, CTO E1): a read the session's token must not go with. */
  | { outcome: "forward"; stripHeaders: readonly string[] }
  | { outcome: "inject"; class: Exclude<InjectClass, "graphql">; approvalId: string | null; stripHeaders: readonly string[] }
  /** `body` goes on in place of the client's (obligation 2). */
  | { outcome: "inject"; class: "graphql"; approvalId: null; stripHeaders: readonly string[]; body: Uint8Array }
  | { outcome: "deny"; reason: BrokerDenyReason; subreason?: VendSubreason; reply: BrokerReply }
  | { outcome: "pending"; reason: "no-approval" | "pending"; approvalId: string; reply: BrokerReply };

/** The core's dependencies: the vend decision's (flag, list, consume, audit, ids, hash key) plus web access and the create. */
export interface InterceptDeps extends VendDeps {
  /** An uncached re-resolve of the workspace's web-access setting (CTO F4, F10). */
  readWebAccess(): Promise<boolean>;
  /** The vend create (F92): no hash crosses this seam; the dispatcher side hashes, creates and notifies. */
  createVend(p: VendCreateRequest): Promise<VendCreateOutcome>;
}

export interface Interceptor {
  decide(req: InterceptedRequest): Promise<BrokerVerdict>;
}

/** The signature `intercept.ts` implements. */
export type CreateInterceptor = (deps: InterceptDeps, session: InterceptSession, carrier: CarrierCapabilities) => Interceptor;
