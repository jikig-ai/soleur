/**
 * Canonical action + action hash for durable approval requests (#4672, Guard 1).
 *
 * `canonicalizeAction` builds, from the FULL tool input plus platform-derived fields, the one object that is
 * (a) hashed into `approval_request.action_sha256`, (b) stored in `approval_request.canonical_action`, and
 * (c) the only input of `renderApprovalView` (render.ts). Display and hash therefore cannot disagree (P6).
 *
 * Rules (the hashed bytes must be the executed bytes):
 *   - Every field a tool's handler reads is included. The field lists are confirmed against each tool's real zod
 *     schema by test/approval/canonical-schema-drift.test.ts.
 *   - Strings are hashed exactly as supplied: no Unicode normalisation, no trimming, no truncation, no length cap
 *     (the tool's own schema caps; a cap here would make the card disagree with what the handler receives).
 *   - zod defaults the handler applies (`force=false`, `base="main"`, `jurisdiction="unknown"`) are applied here too,
 *     so an omitted field and its default are the same action.
 *   - Keys the handler's zod object would strip are not part of the action (they cannot change what runs).
 *   - Server-derived fields the model cannot supply (the reply recipient, the repository, the HEAD commit being
 *     pushed) are REQUIRED and bound; a missing one is an error, never a silent omission.
 *   - Invalid input throws `ApprovalCanonicalError` with a static message that never echoes the input (the caller
 *     denies the tool call: fail closed).
 *
 * `action_sha256 = HMAC-SHA256(key, canonicalJson({tool_name, workspace_id, conversation_id, action}))` with
 * `key = HKDF-SHA256(ikm = SENTRY_USERID_PEPPER, salt = empty, info = "soleur:approval-request:action-sha256:v1", 32 bytes)`
 * (RFC 5869; a domain-separated derivation from the pepper that already exists for pseudonymising user ids: no new
 * secret). The pepper is the input keying material and the purpose label is the HKDF `info`, so no other use of the
 * pepper (for example `hashUserId`, which HMACs a literal under it) can produce this key or a value derived from it. The hash is a keyed fingerprint:
 * a reader of the database alone cannot recompute it or confirm a guessed action against it. It stays pseudonymous
 * (not anonymous) while the secret exists. An unset or empty pepper FAILS CLOSED (`key_unavailable`): there is never
 * a fallback to an unkeyed hash. The pepper must be stable for the life of a live row (at most 48 h); a rotation makes
 * live approvals fail closed as `hash_mismatch` ("needs a new approval").
 *
 * The credential broker's vend name (#11637) is not a tool call: `canonicalizeAction` and `handlerArgsKey` refuse it, and
 * its action is built only by `canonicalizeVendAction` (strict per-kind schemas, below), and hashed only in that shape. It
 * has no tool schema, so its caps and shapes live here; they refuse, never truncate. Hash outputs of the eight tool-call
 * names are unchanged.
 */

import { createHmac, hkdfSync } from "node:crypto";
import { z } from "zod/v4";
import { isUuid } from "@/lib/is-uuid";
// The one sanctioned import of the credential broker from server/approval/ (#11637): the import-free inject-host tuple.
import { isGithubInjectHost } from "@/server/credential-broker/inject-hosts";
import { CREDENTIAL_VEND_TOOL, type ApprovalToolName, isToolCallApprovalTool } from "./tools";

export const CANONICAL_VERSION = 1 as const;

export type CanonicalValue = string | number | boolean | null | CanonicalValue[] | { [k: string]: CanonicalValue };

export interface CanonicalAction {
  v: typeof CANONICAL_VERSION;
  tool: ApprovalToolName;
  fields: { [k: string]: CanonicalValue };
}

/** The two vend kinds that have a canonical schema (#11637). graphql and reads are refused upstream and have none. */
export type VendKind = "git-push" | "rest";

/**
 * The credential broker's vend action (#11637, CLO B-5): built ONLY by `canonicalizeVendAction`, never produced by the
 * tool-call entry points. Rendered by its own vend card since PR-3a (render.ts `renderVendView`).
 */
export interface VendCanonicalAction {
  v: typeof CANONICAL_VERSION;
  tool: typeof CREDENTIAL_VEND_TOOL;
  fields: { kind: VendKind; [k: string]: CanonicalValue };
}

export type ApprovalCanonicalCode =
  | "unsupported_tool"
  | "invalid_input"
  | "invalid_server_derived"
  | "bad_hash_input"
  | "not_canonical"
  | "key_unavailable";

export class ApprovalCanonicalError extends Error {
  readonly code: ApprovalCanonicalCode;
  constructor(code: ApprovalCanonicalCode) {
    // Static message per code: never interpolates the tool input (it can carry email bodies and recipients).
    super(`approval canonicalization failed: ${code}`);
    this.name = "ApprovalCanonicalError";
    this.code = code;
  }
}

/** Deterministic JSON: keys sorted by UTF-16 code unit, no whitespace, no undefined/NaN/function values. */
export function canonicalJson(value: unknown): string {
  return JSON.stringify(sortValue(value));
}

function sortValue(value: unknown): CanonicalValue {
  if (value === null) return null;
  switch (typeof value) {
    case "string":
    case "boolean":
      return value;
    case "number":
      if (!Number.isFinite(value)) throw new ApprovalCanonicalError("not_canonical");
      return value;
    case "object": {
      if (Array.isArray(value)) return value.map(sortValue);
      const out: { [k: string]: CanonicalValue } = {};
      for (const k of Object.keys(value as object).sort()) out[k] = sortValue((value as Record<string, unknown>)[k]);
      return out;
    }
    default:
      throw new ApprovalCanonicalError("not_canonical");
  }
}

// ---------------------------------------------------------------------------
// Per-tool schemas. These mirror the zod shapes the tools register (kept in sync by the drift test).
// ---------------------------------------------------------------------------

const art14 = z
  .object({
    identity: z.string().optional(),
    purpose: z.string().optional(),
    legalBasis: z.string().optional(),
    dataSource: z.string().optional(),
    retention: z.string().optional(),
    rights: z.string().optional(),
  })
  .optional();

const complianceFields = {
  jurisdiction: z.enum(["us", "eu_uk", "unknown"]).optional().default("unknown"),
  postalAddress: z.string().optional(),
  optOut: z.string().optional(),
  ftcDisclosure: z.string().optional(),
  art14,
};

const nonEmpty = z.string().min(1);
/** The one full-commit-sha pattern (SHA-1 or SHA-256 object format): the canonical schema, the gate resolver and `pushBranch` share it. */
export const COMMIT_SHA_RE = /^[0-9a-f]{40}$|^[0-9a-f]{64}$/;
const sha = z.string().regex(COMMIT_SHA_RE);

interface ToolSpec {
  input: z.ZodObject<z.ZodRawShape>;
  server: z.ZodObject<z.ZodRawShape> | null;
}

const SPECS: Record<ApprovalToolName, ToolSpec> = {
  mcp__soleur_platform__email_send: {
    input: z.object({
      to: z.string().min(3),
      subject: z.string().min(1),
      body: z.string().min(1),
      replyTo: z.string().optional(),
      ...complianceFields,
    }),
    server: null,
  },
  mcp__soleur_platform__email_reply: {
    input: z.object({
      messageId: z.string().uuid(),
      subject: z.string().min(1),
      body: z.string().min(1),
      ...complianceFields,
    }),
    // The recipient is the stored sender of the inbound item (P0-3): absent from the model's input, bound here.
    server: z.object({ recipient: nonEmpty }),
  },
  mcp__soleur_platform__email_suppress: {
    input: z.object({
      recipient: z.string().min(3),
      reason: z.enum(["opt_out", "decline", "bounce", "manual"]),
    }),
    server: null,
  },
  mcp__soleur_platform__github_push_branch: {
    input: z.object({ branch: nonEmpty, force: z.boolean().default(false) }),
    // `headSha` is the workspace HEAD that `pushBranch` pushes: binding it content-addresses the pushed commits.
    server: z.object({ repo: nonEmpty, headSha: sha }),
  },
  mcp__soleur_platform__create_pull_request: {
    input: z.object({
      head: nonEmpty,
      base: z.string().default("main"),
      title: z.string(),
      body: z.string().optional(),
    }),
    server: z.object({ repo: nonEmpty }),
  },
  mcp__soleur_platform__github_trigger_workflow: {
    input: z.object({
      workflow_id: z.number().refine(Number.isSafeInteger),
      ref: nonEmpty,
      inputs: z.record(z.string(), z.string()).optional(),
    }),
    server: z.object({ repo: nonEmpty }),
  },
  mcp__soleur_platform__kb_share_create: {
    input: z.object({ documentPath: nonEmpty }),
    server: null,
  },
  mcp__soleur_platform__workspace_set_autonomous: {
    input: z.object({ value: z.boolean() }),
    server: null,
  },
};

/** The server-derived fields each tool requires (consumed by the gate, which fills them). */
export type ServerDerived = Record<string, string>;

function dropUndefined(o: Record<string, unknown>): { [k: string]: CanonicalValue } {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined) continue;
    out[k] = v && typeof v === "object" && !Array.isArray(v) ? dropUndefined(v as Record<string, unknown>) : v;
  }
  return out as { [k: string]: CanonicalValue };
}

export function canonicalizeAction(tool: string, input: unknown, serverDerived?: unknown): CanonicalAction {
  // The eight tool-call names only: the vend name is never canonicalized from a tool input (`canonicalizeVendAction`).
  if (!isToolCallApprovalTool(tool)) throw new ApprovalCanonicalError("unsupported_tool");
  const spec = SPECS[tool];

  const parsedInput = spec.input.safeParse(input);
  if (!parsedInput.success) throw new ApprovalCanonicalError("invalid_input");

  let server: Record<string, unknown> = {};
  if (spec.server) {
    const parsedServer = spec.server.safeParse(serverDerived);
    if (!parsedServer.success) throw new ApprovalCanonicalError("invalid_server_derived");
    server = parsedServer.data as Record<string, unknown>;
  }

  const fields = dropUndefined({ ...(parsedInput.data as Record<string, unknown>), ...server });
  // Re-derive through sortValue so the stored object is plain canonical JSON (and non-canonical values throw here).
  const sorted = sortValue(fields) as { [k: string]: CanonicalValue };
  return { v: CANONICAL_VERSION, tool, fields: sorted };
}

/**
 * The arguments key a tool handler can recompute from the zod-parsed args it receives: `canonicalJson` of the tool's
 * model-supplied `input` shape, with the same zod defaults applied as at gate time. Used by the per-session
 * execution-grant side channel (#4672, ADR-309); contains no server-derived field.
 */
export function handlerArgsKey(tool: string, input: unknown): string {
  if (!isToolCallApprovalTool(tool)) throw new ApprovalCanonicalError("unsupported_tool");
  const parsed = SPECS[tool].input.safeParse(input);
  if (!parsed.success) throw new ApprovalCanonicalError("invalid_input");
  return canonicalJson(dropUndefined(parsed.data as Record<string, unknown>));
}

// ---------------------------------------------------------------------------
// The vend action (#11637, CLO B-5). Strict per-kind schemas: an unknown key is an error, never stripped. No body field
// exists in either kind (`body_sha256` binds a REST body; a push binds its ref updates). `kind` and `host` come from their
// own arguments and are refused inside `fields`, so the request host is the ONLY source of `fields.host`.
// ---------------------------------------------------------------------------

/** A ref update sha: a full commit sha (COMMIT_SHA_RE), which includes the all-zero sha of a create or a delete. */
const vendSha = z.string().regex(COMMIT_SHA_RE);

/** A query key Rack (and Rails' params parser) could read as the method override: `_method`, any case, bracketed or not. */
const isMethodOverrideKey = (k: string): boolean => /^_method(?![a-z0-9_])/i.test(k.replace(/^[\s\0]+/, ""));

/** Lowercase `owner/repo` (the shapes of the spike policy, test/infra/egress-injector-spike/policy.mjs). The repository is never `.` or `..`. */
const vendRepository = z.string().regex(/^[a-z0-9](?:[a-z0-9-]{0,38})\/(?!\.{1,2}$)[a-z0-9._-]{1,100}$/);
const printable = (max: number) => z.string().regex(/^[\x21-\x7e]*$/).max(max);
/**
 * The git capability list is a SET (CTO F8, AC-A7): the same capabilities in another order are the same action, so they are
 * stored sorted by UTF-16 code unit (`Array.prototype.sort` with no comparator, never a locale sort) and a duplicate is
 * refused, never collapsed. Re-parsing a stored action keeps it unchanged only when it is already in set order, so
 * `isHashableAction` refuses an unsorted or duplicated list. `push_options` stays an ordered list: the server sees its order.
 */
const capabilitySet = z
  .array(printable(256))
  .max(64)
  .refine((caps) => new Set(caps).size === caps.length)
  .transform((caps) => [...caps].sort());
const PATH_SEGMENT = /^[A-Za-z0-9._~!$&'()*+,;=:@%-]+$/;
/** An empty segment, `.` or `..`, also with a matrix parameter (`;x`, `..;x`): a server that strips it would see another path. */
const DOT_SEGMENT = /^\.{0,2}(?:;|$)/;
/** A malformed escape, or one that decodes to a control byte, `%`, `.`, `/` or `\`. */
const BANNED_ESCAPE = /%(?![0-9A-Fa-f]{2})|%(?:[01][0-9A-Fa-f]|25|2[EFef]|5[Cc]|7[Ff])/;

/** The path names something under the repository the card shows: never another repository, the bare repository, or `/graphql`. */
function pathInRepository(path: string, repository: string): boolean {
  const prefix = `/repos/${repository}/`;
  if (!path.startsWith(prefix) || BANNED_ESCAPE.test(path)) return false;
  const rest = path.slice(prefix.length);
  let decoded: string;
  try {
    decoded = decodeURIComponent(rest); // Throws on every overlong or otherwise invalid UTF-8 escape.
  } catch {
    return false;
  }
  return rest.split("/").every((s) => PATH_SEGMENT.test(s)) && !decoded.split("/").some((s) => DOT_SEGMENT.test(s));
}

/** The all-zero sha: as `old` the update creates the ref, as `new` it deletes it. */
export const isZeroCommitSha = (sha: string): boolean => /^0+$/.test(sha);

/**
 * Whether an update of an existing ref keeps its history (CTO F51): `yes` (old is an ancestor of new), `no` (a force-push) or
 * `unknown` (the server could not tell; the card shows it as a force-push). Computed by the server, never taken from the agent
 * (PR-3b). Required when old and new are both non-zero; forbidden on a create or a delete, which have no history to keep.
 */
export const VEND_FAST_FORWARD = ["yes", "no", "unknown"] as const;
const vendUpdate = z
  .strictObject({ ref: printable(255).startsWith("refs/"), old: vendSha, new: vendSha, fast_forward: z.enum(VEND_FAST_FORWARD).optional() })
  // An explicit `fast_forward: undefined` is refused here as `invalid_input`, never left for `sortValue` to throw on.
  .refine((u) => (Object.hasOwn(u, "fast_forward") ? u.fast_forward !== undefined : true))
  .refine((u) => (u.fast_forward !== undefined) === (!isZeroCommitSha(u.old) && !isZeroCommitSha(u.new)));

const VEND_SCHEMA = z.discriminatedUnion("kind", [
  z.strictObject({
    kind: z.literal("git-push"),
    host: z.literal("github.com"),
    repository: vendRepository,
    updates: z.array(vendUpdate).min(1).max(100),
    capabilities: capabilitySet,
    push_options: z.array(printable(256)).max(16),
  }),
  z
    .strictObject({
      kind: z.literal("rest"),
      method: z.enum(["POST", "PUT", "PATCH", "DELETE"]),
      host: z.enum(["api.github.com", "uploads.github.com"]),
      repository: vendRepository,
      // `abort` (AC-A7): an over-cap path or query stops here, so no later check (the in-repository decode, the method-override
      // parse) ever runs on an unbounded string.
      path: z.string().max(2048, { abort: true }),
      // No fragment, and no Rack-style method override: the approved method is the method. Any key that decodes to `_method`
      // in any case, bracketed (`_method[]`, `_method[x]`) or followed by any other non-word character (`_method+` decodes to
      // a trailing space) is an override; `_methods` and `x_method` are ordinary keys.
      query: z
        .string()
        .max(2048, { abort: true })
        .regex(/^[\x21-\x7e]*$/)
        .refine((q) => !q.includes("#") && ![...new URLSearchParams(q.replaceAll(";", "&")).keys()].some(isMethodOverrideKey)),
      body_sha256: z.string().regex(/^[0-9a-f]{64}$/),
    })
    .refine((f) => pathInRepository(f.path, f.repository)),
]);

const VEND_ACTION = z.strictObject({ v: z.literal(CANONICAL_VERSION), tool: z.literal(CREDENTIAL_VEND_TOOL), fields: VEND_SCHEMA });

const isVendKind = (k: unknown): k is VendKind => k === "git-push" || k === "rest";

/**
 * The only vend builder. Throws only `ApprovalCanonicalError` with a static message (`safeParse`, never a ZodError that
 * could echo a path or a query): `unsupported_tool` for any kind but the two, `invalid_server_derived` for a host outside
 * `GITHUB_INJECT_HOSTS` (exact match), `invalid_input` for anything else (a host the kind never writes to included).
 */
export function canonicalizeVendAction(kind: string, host: string, fields: unknown): VendCanonicalAction {
  if (!isVendKind(kind)) throw new ApprovalCanonicalError("unsupported_tool");
  if (typeof host !== "string" || !isGithubInjectHost(host)) throw new ApprovalCanonicalError("invalid_server_derived");
  if (typeof fields !== "object" || fields === null || Array.isArray(fields)) throw new ApprovalCanonicalError("invalid_input");
  if (Object.hasOwn(fields, "kind") || Object.hasOwn(fields, "host")) throw new ApprovalCanonicalError("invalid_input");
  const parsed = VEND_SCHEMA.safeParse({ ...(fields as Record<string, unknown>), kind, host });
  if (!parsed.success) throw new ApprovalCanonicalError("invalid_input");
  const sorted = sortValue(parsed.data) as VendCanonicalAction["fields"];
  return { v: CANONICAL_VERSION, tool: CREDENTIAL_VEND_TOOL, fields: sorted };
}

/**
 * A hashable action: a tool-call action, or a vend action in exactly the shape `canonicalizeVendAction` builds (Q2). The text
 * hashed is the parsed one: zod reads inherited properties, `canonicalJson` only own ones, so the two must agree. (An accessor
 * whose value changes between reads is out of scope; the only caller passes the builder's plain object.)
 */
function isHashableAction(action: CanonicalAction | VendCanonicalAction): boolean {
  if (isToolCallApprovalTool(action.tool)) return true;
  const parsed = VEND_ACTION.safeParse(action);
  return parsed.success && canonicalJson(parsed.data) === canonicalJson(action);
}

const HASH_KEY_INFO = "soleur:approval-request:action-sha256:v1";

/** Domain-separated HMAC key: HKDF-SHA256 over the pepper with the purpose label as `info`. Read at call time; unset/empty fails closed. */
export function deriveApprovalHashKey(pepper: string | undefined = process.env.SENTRY_USERID_PEPPER): Buffer {
  if (!pepper) throw new ApprovalCanonicalError("key_unavailable");
  return Buffer.from(hkdfSync("sha256", Buffer.from(pepper, "utf8"), Buffer.alloc(0), HASH_KEY_INFO, 32));
}

/** HMAC-SHA256 hex of the canonical text under the derived key (exported for the known-answer test). */
export function hmacActionText(text: string, pepper?: string): string {
  return createHmac("sha256", deriveApprovalHashKey(pepper)).update(text, "utf8").digest("hex");
}

export interface ActionHashInput {
  toolName: string;
  workspaceId: string;
  conversationId: string;
  action: CanonicalAction | VendCanonicalAction;
}

export function computeActionHash(input: ActionHashInput): string {
  if (!isUuid(input.workspaceId) || !isUuid(input.conversationId)) {
    throw new ApprovalCanonicalError("bad_hash_input");
  }
  if (input.toolName !== input.action.tool || !isHashableAction(input.action)) {
    throw new ApprovalCanonicalError("bad_hash_input");
  }
  const text = canonicalJson({
    tool_name: input.toolName,
    workspace_id: input.workspaceId,
    conversation_id: input.conversationId,
    action: input.action,
  });
  return hmacActionText(text);
}
