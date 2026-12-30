/**
 * The vend audit's constants and its one value validator (#11637, CLO B-3/B-4, L10). A leaf on purpose: `server/sentry-scrub.ts`
 * (the `beforeSend` and `beforeBreadcrumb` chokepoint) imports it to rebuild a vend refusal with the same rules the emitter
 * uses. It may import only `./inject-hosts` and `@/lib/is-uuid`, both import-free (decision-challenges W3, F10).
 */
import { isUuid } from "@/lib/is-uuid";
import { isGithubInjectHost } from "./inject-hosts";

/** The marker of a refusal: the pino message and the Sentry message. Declared once, here. */
export const VEND_REFUSED_MESSAGE = "credential-vend refused";
/** The pino message of a vend. Declared once, here. */
export const VEND_VENDED_MESSAGE = "credential-vend vended";

export const VEND_REASONS = [
  "flag-off",
  "binding-invalid",
  "not-allowlisted",
  "graphql-refused",
  "read-not-supported",
  "unclassified",
  "invalid-action",
  "approval-unavailable",
  "no-approval",
  "ambiguous-approval",
  "pending",
  "consume-failed",
  "internal",
  // #11637 PR-3a (CTO F34, F57): the outcomes the vend create produces, each with agent text (vend-agent-text.ts). A cap or
  // a recent deny is never a paging reason (AC-A28). A denied or expired row is no producer's answer: the agent's retry
  // reads no-approval, or denied-recently from the create.
  "cap",
  "denied-recently",
  "body-too-large",
  // #11637 PR-3b1 (F79, F85): the interceptor's latch. Once a session observed the flag or web access off, every later
  // request is refused with this reason (subreason `flag-off` or `web-off`) until the session ends.
  "session-restart-required",
  // #11637 PR-3b2 (F34, CTO G14/G15, CPO P-d): the chain is down. The core never decides it (it is out of BrokerDenyReason);
  // its text is the forwarder's latched-route 503 body, armed by server/egress-chain.ts.
  "chain-dead",
] as const;
export type VendReason = (typeof VEND_REASONS)[number];

/** Flag answers that mean off. */
export const VEND_FLAG_SUBREASONS = ["off", "read-failed", "fell-back", "no-workspace"] as const;
/** The consume rejections. vend-decision.ts checks at compile time that they are exactly service.ts's. */
export const VEND_CONSUME_SUBREASONS = [
  "not_found",
  "hash_mismatch",
  "wrong_conversation",
  "expired",
  "decider_not_owner",
  "requester_not_member",
  "not_approved",
  "already_consumed",
  "rpc_error",
  "bad_request",
  "unknown",
] as const;
/** The RPC fault codes that may follow `list-failed:` and `rpc_error:`. Closed: any other code is dropped (CTO F4, CLO L2). */
export const VEND_RPC_CODES = [
  "57014", "57P01", "57P03", "08006", "42501", "42883", "40001", "40P01", "53300", "55P03",
  "PGRST000", "PGRST001", "PGRST002", "PGRST003", "PGRST202", "PGRST301", "PGRST303", "bad_payload",
] as const;
/**
 * Why a GraphQL request was refused (#14892): a change, a search, another repository or a link followed too far, project cards,
 * something else the field table does not have, or a request that could not be read or is over a limit. Each has its own agent text.
 */
export const VEND_GRAPHQL_SUBREASONS = ["graphql-write", "graphql-search", "graphql-repository", "graphql-projects", "graphql-field", "graphql-form"] as const;
export type GraphqlSubreason = (typeof VEND_GRAPHQL_SUBREASONS)[number];
/**
 * The interceptor's structural and gate subreasons (#11637 PR-3b1, F84, F85, F90, F95-F97): host binding and spelling, the
 * override header, content type and encoding, a repository outside the session allowlist, the latch's `flag-off` / `web-off`,
 * the credential stand-in outside the Authorization header, framing and a non-canonical request-target; a web-access read
 * that failed (`approval-unavailable` / `web-read-failed`: denied without latching, F85; conformance row 26); and the five
 * `internal` sites told apart (review of #13848, obs P2-4): a body the carrier answered in the wrong shape, a pending row
 * with no id, a create outcome no create produces, an exception inside the core, and a credential stand-in the scan cannot
 * vouch for (`stand-in`).
 */
export const VEND_INTERCEPT_SUBREASONS = [
  "host-mismatch",
  "host-spelling",
  "method-override",
  "content-type",
  "encoding",
  "outside-allowlist",
  "flag-off",
  "web-off",
  "placeholder-position",
  "framing",
  "request-target",
  "web-read-failed",
  "body-shape",
  "pending-no-id",
  "create-outcome",
  "exception",
  // Review of #13848 (CTO R4): after a `no-approval`, the create's conflict answered an APPROVED row, so the lookup's hash and
  // the row's disagree (a hook key that differs from the dispatcher's). Refused, never pending, never consumed.
  "hash-divergence",
  // Review of #13848 (CTO R6, security FR-S3): the session's credential stand-in is not a printable-ASCII string, so the
  // byte-level scan cannot vouch for it.
  "stand-in",
  // Review of #13848 fix round 2 (obs N2, CPO P6): `invalid-action` push refusals told apart. More than one ref update; any push
  // option (both #14893); a receive-pack body the parser refused, or one with no ref update.
  "too-many-updates",
  "push-option",
  "receive-pack",
  // #11637 PR-3b2 (#13871, CTO G1): `not-allowlisted` for a request that names no `{owner}/{repo}` (`/user/repos`, `/gists`,
  // `/repositories/<id>`), told apart from `outside-allowlist` for its own agent text (CPO P-b). Since PR-3e it is only
  // what `forwardOr` (`classify.ts`) does not send on without a credential, a write included.
  "no-repository",
  // #13872: a REST write whose JSON body the Owner's card cannot show whole: over 64 KiB (`body-too-large`), or not a plain
  // UTF-8 JSON object of the endpoint's known members (`invalid-action`). Neither carries any part or the size of the body.
  "body-over-card-cap",
  "body-not-showable",
  // #14893: the refs a broker push may never write, whatever is approved: the default branch, `main` or `master`; a ref outside
  // `refs/heads/`; a delete; and any ref at all while the session's default branch is unknown (the only one that emails).
  "default-branch",
  "ref-outside-heads",
  "delete",
  "default-branch-unknown",
  ...VEND_GRAPHQL_SUBREASONS,
] as const;
/**
 * Why a push is refused whatever is approved (#14893, Guard 4): what `pushRefusal` (`classify.ts`) answers, and the keys of the
 * agent's texts for it (`REFUSED_PUSH`, `vend-agent-text.ts`), so a refusal with no text of its own does not compile.
 */
export type PushRefusal = Extract<
  (typeof VEND_INTERCEPT_SUBREASONS)[number],
  "default-branch-unknown" | "too-many-updates" | "delete" | "ref-outside-heads" | "default-branch" | "push-option"
>;
/** The vend create's refusals that mean the call itself was wrong, never the store: `binding-invalid` / `create-refused:<code>` (CTO F58). */
export const VEND_CREATE_REFUSED_CODES = ["22023", "42501", "P0001"] as const;

/** The only keys a vend line or event may carry. Never workspace_id, a user id, a path, a query, a header or a body. */
export const VEND_AUDIT_KEYS = Object.freeze([
  "session",
  "request_id",
  "source",
  "host",
  "method",
  "class",
  "reason",
  "subreason",
  "outcome",
  "approval_id",
  "action_sha256",
] as const);
export type VendAuditKey = (typeof VEND_AUDIT_KEYS)[number];
export type VendAuditFields = Partial<Record<VendAuditKey, string>>;

/** The only Sentry tags of a refusal. */
export const VEND_AUDIT_TAGS = Object.freeze(["reason", "subreason"] as const);

/**
 * The Sentry fingerprint of a refusal (#11637 PR-3b2, CTO G9): one issue per (reason, subreason), so the
 * `credential-vend-refused` alert (issue-alerts.tf) throttles each pair on its own and one noisy pair cannot use up the
 * window of another. Built from already-validated values only (closed-set tokens, never an id); the emitter and the
 * `beforeSend` rebuild (sentry-scrub.ts) both call it, so the two cannot disagree. No reason, no fingerprint.
 */
export function vendRefusalFingerprint(safe: Pick<VendAuditFields, "reason" | "subreason">): string[] | undefined {
  if (!safe.reason) return undefined;
  return ["credential-vend-refused", safe.reason, safe.subreason ?? "none"];
}

const REASONS = new Set<string>(VEND_REASONS);
/** The decision's and the create's own subreasons (the flag, consume, interceptor and RPC-code ones are listed above). */
const VEND_OTHER_SUBREASONS = [
  "key-unavailable",
  "method-mismatch",
  "list-failed",
  // #11637 PR-3a (AC-A9): an approval RPC past its deadline (vend-limits.ts).
  "list-timeout",
  "consume-timeout",
  // #11637 PR-3a (CTO F54, F58, F60): the vend create's own subreasons.
  "create-timeout",
  "requester-mismatch",
  // A create payload that did not parse (review of #13848 obs P2-3).
  "bad_payload",
  // The create answered a row bound to another action, conversation or class (CTO F54), told apart from `bad_payload` (CTO R4).
  "create-mismatch",
] as const;

/**
 * Every subreason an audit line keeps, and `unknown` (what any other value becomes). Closed: a refusal's verdict and its audit
 * line carry a value of this type, filtered once by `vendSubreason` (review of #13848, obs P2-3, pattern F-p2).
 */
export type VendSubreason =
  | (typeof VEND_FLAG_SUBREASONS)[number]
  | (typeof VEND_CONSUME_SUBREASONS)[number]
  | (typeof VEND_OTHER_SUBREASONS)[number]
  | (typeof VEND_INTERCEPT_SUBREASONS)[number]
  | `create-refused:${(typeof VEND_CREATE_REFUSED_CODES)[number]}`
  | `list-failed:${(typeof VEND_RPC_CODES)[number]}`
  | `rpc_error:${(typeof VEND_RPC_CODES)[number]}`;

/** Every member of `VendSubreason`, listed (the egress chain protocol's `CHANNEL_SUBREASONS` is pinned equal to it). */
export const VEND_SUBREASONS: readonly VendSubreason[] = Object.freeze([
  ...VEND_FLAG_SUBREASONS,
  ...VEND_CONSUME_SUBREASONS,
  ...VEND_OTHER_SUBREASONS,
  ...VEND_CREATE_REFUSED_CODES.map((c) => `create-refused:${c}` as const),
  ...VEND_INTERCEPT_SUBREASONS,
  ...VEND_RPC_CODES.flatMap((c) => [`list-failed:${c}` as const, `rpc_error:${c}` as const]),
]);
const SUBREASONS = new Set<string>(VEND_SUBREASONS);
// `push-discovery` (#11637 PR-3b1, AC-L7): the receive-pack ref advertisement and the `0000` flush, injected without an approval.
const CLASSES = new Set(["git-push", "rest", "graphql", "read", "push-discovery", "unknown"]);
/** Who wrote the line: the vend decision, or the interceptor's own refusals (PR-3b1, F92). */
const SOURCES = new Set(["decision", "intercept"]);
const METHODS = new Set(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "other"]);
/** The full hash, or the 12-hex form an emitted line already carries. */
const HASH = /^(?:[0-9a-f]{64}|[0-9a-f]{12})$/;

const id = (v: string): string | undefined => (isUuid(v) ? v : undefined);
const oneOf = (set: ReadonlySet<string>, otherwise: string) => (v: string) => (set.has(v) ? v : otherwise);
/** Each key's rule: the value to emit, or undefined to drop it. An id or a hash of another shape is dropped. A UUID or a hex string in the right key passes as is: the caller must put the right id in the key. */
const RULE: Record<VendAuditKey, (v: string) => string | undefined> = {
  session: id,
  request_id: id,
  approval_id: id,
  source: (v) => (SOURCES.has(v) ? v : undefined),
  host: (v) => (isGithubInjectHost(v) ? v : "other"),
  method: oneOf(METHODS, "other"),
  class: oneOf(CLASSES, "unknown"),
  reason: oneOf(REASONS, "internal"),
  subreason: oneOf(SUBREASONS, "unknown"),
  outcome: (v) => (v === "vended" || v === "refused" ? v : undefined),
  action_sha256: (v) => (HASH.test(v) ? v.slice(0, 12) : undefined),
};

/** The audit's own subreason filter (the `subreason` rule of `safeVendFields`), for a caller that must show the same value. */
export function vendSubreason(v: unknown): VendSubreason {
  return RULE.subreason(typeof v === "string" ? v : "") as VendSubreason;
}

/** Rebuilds the fields through the allowlist: an unknown key is dropped, and so is every value outside its key's rule. */
export function safeVendFields(fields: unknown): VendAuditFields {
  const out: VendAuditFields = {};
  if (typeof fields !== "object" || fields === null) return out;
  for (const key of VEND_AUDIT_KEYS) {
    if (!Object.hasOwn(fields, key)) continue;
    const value = (fields as Record<string, unknown>)[key];
    if (value === undefined) continue;
    const safe = RULE[key](typeof value === "string" ? value : "");
    if (safe !== undefined) out[key] = safe;
  }
  return out;
}
