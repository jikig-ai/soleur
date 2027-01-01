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
 *   - Strings are hashed exactly as supplied: no Unicode normalisation, no trimming, no truncation.
 *   - Every free-text field has a cap (`TOOL_INPUT_CAPS`, #11534). A cap refuses, never truncates, and equals the tool's own
 *     cap, so the card cannot disagree with what the handler receives. String caps count code points; the `inputs` cap
 *     counts UTF-16 units of its JSON; the email card's stricter unit count (tool-tiers.ts) applies first. The PR title and
 *     body caps are our own review limits. The hash of an accepted input is the one it had before the caps.
 *   - zod defaults the handler applies (`force=false`, `base="main"`, `jurisdiction="unknown"`) are applied here too,
 *     so an omitted field and its default are the same action.
 *   - Keys the handler's zod object would strip are not part of the action (they cannot change what runs).
 *   - Server-derived fields the model cannot supply (the reply recipient, the repository, the commit being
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
 * a fallback to an unkeyed hash. The pepper must be stable for the life of a live row (at most 48 h; a vend row 1 h);
 * a rotation makes live approvals fail closed as `hash_mismatch` ("needs a new approval"). A rotation also makes the store
 * forget used vend approvals: `used_before` (migration 214) compares this hash with consumed rows, so the next answer no longer
 * says that an approval was already used (ADR-309), and a denial of the last hour no longer blocks the same request (AP431).
 *
 * Key seam (#11637 PR-3b1, F76/F81): this module keeps the canonical text and the HMAC construction and takes the key as
 * an argument (`computeActionHashWithKey`, exactly 32 bytes). It reads no environment and holds no key derivation: the
 * pepper read, the HKDF derivation (`deriveApprovalHashKey`), the env-default `hmacActionText` and `computeActionHash`
 * live in the dispatcher-side `./hash-key.ts`, so the credential-broker core can hash with an injected subkey.
 *
 * The credential broker's vend name (#11637) is not a tool call: `canonicalizeAction` and `handlerArgsKey` refuse it, and
 * its action is built only by `canonicalizeVendAction` (strict per-kind schemas, below), and hashed only in that shape. It
 * has no tool schema, so its caps and shapes live here; they refuse, never truncate. Hash outputs of the nine tool-call
 * names are unchanged.
 */

import { createHmac } from "node:crypto";
// Its own line: row G1-K3 of approval-guard1-mutation.test.sh edits the exact text of the line above.
import { createHash as bodyDigest } from "node:crypto";
import { z } from "zod/v4";
import { MERGE_AREAS, MERGE_CHECK_STATES, MERGE_METHODS, MERGE_NOTICES } from "@/lib/approval-merge";
import { isUuid } from "@/lib/is-uuid";
// The one sanctioned import of the credential broker from server/approval/ (#11637): the import-free inject-host tuple.
import { isGithubInjectHost } from "@/server/credential-broker/inject-hosts";
import { CREDENTIAL_VEND_TOOL, MERGE_PULL_REQUEST_TOOL, type ApprovalToolName, isToolCallApprovalTool } from "./tools";
import type { WorkspaceHeadReason } from "./workspace-head";
import { isStorable, parseVendRestBody, VEND_REST_BODY_CAP_BYTES } from "./vend-rest-body";

export const CANONICAL_VERSION = 1 as const;

export type CanonicalValue = string | number | boolean | null | CanonicalValue[] | { [k: string]: CanonicalValue };

export interface CanonicalAction {
  v: typeof CANONICAL_VERSION;
  tool: ApprovalToolName;
  fields: { [k: string]: CanonicalValue };
}

/** The two vend kinds that have a canonical schema (#11637). graphql and reads never get an approval, so they have none. */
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

/** Why the commit behind a workflow start's branch or tag could not be read (server/workflow-ref.ts, #14595). */
export type WorkflowRefCode = "ref_not_found" | "ref_ambiguous" | "no_installation" | "github_timeout" | "github_failed" | "aborted";
/** Where a `github_failed` read failed. */
export type WorkflowRefStage = "http" | "graphql" | "rate_limit" | "shape" | "transport";
type WorkflowRefFailure =
  | { code: Exclude<WorkflowRefCode, "github_failed"> }
  | { code: "github_failed"; stage: "http"; status: number }
  | { code: "github_failed"; stage: Exclude<WorkflowRefStage, "http"> };

/** Here, beside `ApprovalCanonicalError`, so the gate can match it without loading the GitHub client. */
export class WorkflowRefError extends Error {
  readonly code: WorkflowRefCode;
  readonly stage?: WorkflowRefStage;
  readonly status?: number;
  constructor(failure: WorkflowRefFailure) {
    // Static message per code: never the ref, the repository or GitHub's text.
    super(`workflow ref not resolved: ${failure.code}`);
    this.name = "WorkflowRefError";
    this.code = failure.code;
    if (failure.code === "github_failed") {
      this.stage = failure.stage;
      if (failure.stage === "http") this.status = failure.status;
    }
  }
}

/**
 * Why the branch a push names gives no commit (#12668). The first two are the agent's to correct; every other code is the
 * closed reason of a read that failed (`workspace-head.ts`).
 */
export type PushBranchRefCode = "branch_name_invalid" | "branch_not_found" | WorkspaceHeadReason;

/** Here, beside `WorkflowRefError`, so the gate flow can match it without loading `gate.ts`. */
export class PushBranchRefError extends Error {
  constructor(readonly code: PushBranchRefCode) {
    // Static message per code: never the branch name or a path.
    super(`branch to push not resolved: ${code}`);
    this.name = "PushBranchRefError";
  }
}

/** Why a pull request of a web conversation is refused before a card (#14893). All are the agent's to correct. */
export type PullRequestRefCode = "base_not_default" | "head_invalid" | "title_blank";

export class PullRequestRefError extends Error {
  constructor(readonly code: PullRequestRefCode) {
    // Static message per code: never a branch name.
    super(`pull request not usable: ${code}`);
    this.name = "PullRequestRefError";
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

/** The longest compliance text (postal address, opt-out, disclosure, each Art. 14 element): the email body's own cap. */
const COMPLIANCE_TEXT_MAX = 4_000;
const COMPLIANCE_CAPS = {
  postalAddress: COMPLIANCE_TEXT_MAX,
  optOut: COMPLIANCE_TEXT_MAX,
  ftcDisclosure: COMPLIANCE_TEXT_MAX,
  "art14.identity": COMPLIANCE_TEXT_MAX,
  "art14.purpose": COMPLIANCE_TEXT_MAX,
  "art14.legalBasis": COMPLIANCE_TEXT_MAX,
  "art14.dataSource": COMPLIANCE_TEXT_MAX,
  "art14.retention": COMPLIANCE_TEXT_MAX,
  "art14.rights": COMPLIANCE_TEXT_MAX,
} as const;

/**
 * The one table of input caps (#11534), read by the canonical specs below and by the tools' own schemas. The email tools
 * still read `EMAIL_*` (email-triage/outbound-compliance.ts) for the address, subject and body, so there the two sides are kept
 * equal by canonical-schema-drift.test.ts, not by construction (this module does not import that one). `inputs` is the length of its JSON.
 */
export const TOOL_INPUT_CAPS = {
  mcp__soleur_platform__email_send: { to: 320, subject: 200, body: 4_000, replyTo: 320, ...COMPLIANCE_CAPS },
  mcp__soleur_platform__email_reply: { subject: 200, body: 4_000, ...COMPLIANCE_CAPS },
  mcp__soleur_platform__email_suppress: { recipient: 320 },
  mcp__soleur_platform__github_push_branch: { branch: 255 },
  mcp__soleur_platform__create_pull_request: { head: 255, base: 255, title: 256, body: 65_536 },
  // A number and one of two words: nothing to cap.
  mcp__soleur_platform__github_merge_pull_request: {},
  mcp__soleur_platform__github_trigger_workflow: { ref: 255, inputs: 65_535 },
  mcp__soleur_platform__kb_share_create: { documentPath: 1_024 },
  mcp__soleur_platform__workspace_set_autonomous: {},
} as const satisfies Record<ApprovalToolName, Record<string, number>>;
export const WORKFLOW_INPUTS_MAX_KEYS = 25;

/** Whether a workflow's `inputs` fit: keys are counted first, so a record with very many entries is never stringified. */
function workflowInputsFit(inputs: object): boolean {
  if (Object.keys(inputs).length > WORKFLOW_INPUTS_MAX_KEYS) return false;
  try {
    return JSON.stringify(inputs).length <= TOOL_INPUT_CAPS.mcp__soleur_platform__github_trigger_workflow.inputs;
  } catch {
    return false;
  }
}
/** The limit in words, for the refusals and the tool description (a refine leaves no trace in the schema the model sees). */
export const WORKFLOW_INPUTS_LIMIT = `${WORKFLOW_INPUTS_MAX_KEYS} entries or ${TOOL_INPUT_CAPS.mcp__soleur_platform__github_trigger_workflow.inputs} characters as JSON`;
/** The `inputs` schema of `github_trigger_workflow`: the tool and the canonical spec use this one object. */
export const workflowInputsSchema = z.record(z.string(), z.string()).refine(workflowInputsFit, `inputs are over their limit of ${WORKFLOW_INPUTS_LIMIT}`);

const isPlainObject = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);

/** Longer than `cap` code points. Units are compared first, so only a string between one and two times the cap is counted. */
function overCodePoints(s: string, cap: number): boolean {
  if (s.length <= cap) return false;
  return s.length > cap * 2 || [...s].length > cap;
}

/**
 * The first field of a tool input that is over its cap, or null. Called before any card is built, with the approval queue on
 * or off, so nobody approves a card the tool would then refuse. It never throws, reads only the fields of `TOOL_INPUT_CAPS`,
 * and leaves a value of the wrong type to the schema. `field` is always a key of that table, never a path from the input.
 */
export function overCapField(tool: string, input: unknown): { field: string; limit: string } | null {
  if (!Object.hasOwn(TOOL_INPUT_CAPS, tool) || !isPlainObject(input)) return null;
  for (const [field, cap] of Object.entries(TOOL_INPUT_CAPS[tool as ApprovalToolName] as Record<string, number>)) {
    const [head, tail] = field.split(".");
    const top = input[head];
    if (field === "inputs") {
      if (isPlainObject(top) && !workflowInputsFit(top)) return { field, limit: WORKFLOW_INPUTS_LIMIT };
      continue;
    }
    const value = tail === undefined ? top : isPlainObject(top) ? top[tail] : undefined;
    if (typeof value === "string" && overCodePoints(value, cap)) return { field, limit: `${cap} characters` };
  }
  return null;
}

const {
  mcp__soleur_platform__email_send: SEND,
  mcp__soleur_platform__email_reply: REPLY,
  mcp__soleur_platform__email_suppress: SUPPRESS,
  mcp__soleur_platform__github_push_branch: PUSH,
  mcp__soleur_platform__create_pull_request: PR,
  mcp__soleur_platform__github_trigger_workflow: WORKFLOW,
  mcp__soleur_platform__kb_share_create: SHARE,
} = TOOL_INPUT_CAPS;

const art14 = z
  .object({
    identity: z.string().max(COMPLIANCE_CAPS["art14.identity"]).optional(),
    purpose: z.string().max(COMPLIANCE_CAPS["art14.purpose"]).optional(),
    legalBasis: z.string().max(COMPLIANCE_CAPS["art14.legalBasis"]).optional(),
    dataSource: z.string().max(COMPLIANCE_CAPS["art14.dataSource"]).optional(),
    retention: z.string().max(COMPLIANCE_CAPS["art14.retention"]).optional(),
    rights: z.string().max(COMPLIANCE_CAPS["art14.rights"]).optional(),
  })
  .optional();

const complianceFields = {
  jurisdiction: z.enum(["us", "eu_uk", "unknown"]).optional().default("unknown"),
  postalAddress: z.string().max(COMPLIANCE_CAPS.postalAddress).optional(),
  optOut: z.string().max(COMPLIANCE_CAPS.optOut).optional(),
  ftcDisclosure: z.string().max(COMPLIANCE_CAPS.ftcDisclosure).optional(),
  art14,
};

const nonEmpty = z.string().min(1);
/** The one full-commit-sha pattern (SHA-1 or SHA-256 object format): the canonical schema, the gate resolver and `pushBranch` share it. */
export const COMMIT_SHA_RE = /^[0-9a-f]{40}$|^[0-9a-f]{64}$/;
const sha = z.string().regex(COMMIT_SHA_RE);

const wholeNumber = z.number().int().nonnegative();
/**
 * A merge (#14893): the agent names the pull request and the method, and the server everything else the card shows
 * (`github-merge-state.ts`). No text of the agent or of the pull request is a field: no title, author, check name or file name (CLO K3).
 * A merge commit and a squash are the only methods, because a rebase leaves no commit that could name the approval.
 */
const MERGE_INPUT = z.object({ pull_number: z.number().int().positive().refine(Number.isSafeInteger), method: z.enum(MERGE_METHODS) });
const MERGE_SERVER = z.object({
  repo: nonEmpty,
  /** GitHub's number of the repository: a new repository under the same name is another one. */
  repoId: z.number().int().positive(),
  headSha: sha,
  /** The branch merged into, and the commit it was at. */
  base: nonEmpty.max(255),
  baseSha: sha,
  textVersion: wholeNumber,
  checks: z.object({ state: z.enum(MERGE_CHECK_STATES), total: wholeNumber, passed: wholeNumber }),
  files: z.object({ count: wholeNumber, added: wholeNumber, removed: wholeNumber }),
  /** Files per area. */
  areas: z.record(z.enum(MERGE_AREAS), wholeNumber),
  notices: z.array(z.enum(MERGE_NOTICES)),
});
/** A new action names every area. One that was stored before an area existed does not, and is still read. */
const MERGE_FIELDS = z.object({ ...MERGE_INPUT.shape, ...MERGE_SERVER.shape, areas: z.partialRecord(z.enum(MERGE_AREAS), wholeNumber) });
type MergeActionFields = z.infer<typeof MERGE_FIELDS>;

interface ToolSpec {
  input: z.ZodObject<z.ZodRawShape>;
  server: z.ZodObject<z.ZodRawShape> | null;
}

const SPECS: Record<ApprovalToolName, ToolSpec> = {
  mcp__soleur_platform__email_send: {
    input: z.object({
      to: z.string().min(3).max(SEND.to),
      subject: z.string().min(1).max(SEND.subject),
      body: z.string().min(1).max(SEND.body),
      replyTo: z.string().max(SEND.replyTo).optional(),
      ...complianceFields,
    }),
    server: null,
  },
  mcp__soleur_platform__email_reply: {
    input: z.object({
      messageId: z.string().uuid(),
      subject: z.string().min(1).max(REPLY.subject),
      body: z.string().min(1).max(REPLY.body),
      ...complianceFields,
    }),
    // The recipient is the stored sender of the inbound item (P0-3): absent from the model's input, bound here.
    server: z.object({ recipient: nonEmpty }),
  },
  mcp__soleur_platform__email_suppress: {
    input: z.object({
      recipient: z.string().min(3).max(SUPPRESS.recipient),
      reason: z.enum(["opt_out", "decline", "bounce", "manual"]),
    }),
    server: null,
  },
  mcp__soleur_platform__github_push_branch: {
    input: z.object({ branch: nonEmpty.max(PUSH.branch), force: z.boolean().default(false) }),
    // `headSha` is the tip of the local branch `branch` names (#12668), which an approved push sends: binding it content-addresses the pushed commits.
    server: z.object({ repo: nonEmpty, headSha: sha }),
  },
  mcp__soleur_platform__create_pull_request: {
    input: z.object({
      head: nonEmpty.max(PR.head),
      base: z.string().max(PR.base).default("main"),
      title: z.string().max(PR.title),
      body: z.string().max(PR.body).optional(),
    }),
    server: z.object({ repo: nonEmpty }),
  },
  mcp__soleur_platform__github_merge_pull_request: { input: MERGE_INPUT, server: MERGE_SERVER },
  mcp__soleur_platform__github_trigger_workflow: {
    input: z.object({
      workflow_id: z.number().refine(Number.isSafeInteger),
      ref: nonEmpty.max(WORKFLOW.ref),
      inputs: workflowInputsSchema.optional(),
    }),
    // headSha: the commit `ref` pointed to when the request was made (GitHub's own name for a run's commit).
    server: z.object({ repo: nonEmpty, headSha: sha }),
  },
  mcp__soleur_platform__kb_share_create: {
    input: z.object({ documentPath: nonEmpty.max(SHARE.documentPath) }),
    server: null,
  },
  mcp__soleur_platform__workspace_set_autonomous: {
    input: z.object({ value: z.boolean() }),
    server: null,
  },
};

/** The server-derived fields each tool requires (consumed by the gate, which fills them). */
export type ServerDerived = { readonly [k: string]: CanonicalValue };

function dropUndefined(o: Record<string, unknown>): { [k: string]: CanonicalValue } {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined) continue;
    out[k] = v && typeof v === "object" && !Array.isArray(v) ? dropUndefined(v as Record<string, unknown>) : v;
  }
  return out as { [k: string]: CanonicalValue };
}

/** Test-only: each spec's input object, so the drift test can walk the canonical side too. The runtime never reads it. */
export const __test_only__ = {
  specInputs: Object.freeze(Object.fromEntries(Object.entries(SPECS).map(([tool, spec]) => [tool, spec.input]))),
};

export function canonicalizeAction(tool: string, input: unknown, serverDerived?: unknown): CanonicalAction {
  // The nine tool-call names only: the vend name is never canonicalized from a tool input (`canonicalizeVendAction`).
  if (!isToolCallApprovalTool(tool)) throw new ApprovalCanonicalError("unsupported_tool");
  const spec = SPECS[tool];

  const parsedInput = spec.input.safeParse(input);
  if (!parsedInput.success) throw new ApprovalCanonicalError("invalid_input");
  // Checked on the input alone, so a server value is never blamed on the model.
  if (!isStorable(parsedInput.data)) throw new ApprovalCanonicalError("invalid_input");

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

/** The fields of a merge action, new or stored. Throws `not_canonical` for anything else. */
export function mergeFieldsOf(action: CanonicalAction): MergeActionFields {
  const parsed = MERGE_FIELDS.safeParse(action.fields);
  if (action.tool !== MERGE_PULL_REQUEST_TOOL || !parsed.success) throw new ApprovalCanonicalError("not_canonical");
  return parsed.data;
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
// The vend action (#11637, CLO B-5). Strict per-kind schemas: an unknown key is an error, never stripped. A REST
// write carries its exact body text beside `body_sha256` (#13872; `isVendRestWrite` ties the two together), so the card shows
// what the approval covers; a push has no body field and binds its ref updates. `kind` and `host` come from their
// own arguments and are refused inside `fields`, so the request host is the ONLY source of `fields.host`.
// ---------------------------------------------------------------------------

/** A ref update sha: a full commit sha (COMMIT_SHA_RE), which includes the all-zero sha of a create or a delete. */
const vendSha = z.string().regex(COMMIT_SHA_RE);

/** Lowercase `owner/repo` (matching the retired ADR-325 spike policy contract). The repository is never `.` or `..`. */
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

/**
 * The vend REST write set (CTO F52): deny-by-default, so a request is one of these templates exactly or it is refused.
 * `{repo}` is the action's own `repository`; `{n}` is an issue or pull number, `[1-9][0-9]{0,9}`. Host `api.github.com`
 * only, query empty. PR-3b AC-B17: the policy's REST write rules equal this table.
 * An endpoint that admits a free path or query is added only after (CTO F53): the path refuses `%3F`, `%23`, `%3B` and a raw
 * `;`; the query refuses `%25`; and a query key that, NFKC-normalised, matches `/^[^a-z0-9]+method(?![a-z0-9_])/i` is refused.
 */
export const VEND_REST_ENDPOINTS = [
  { method: "POST", path: "/repos/{repo}/pulls" },
  { method: "POST", path: "/repos/{repo}/issues/{n}/comments" },
] as const;

const escapeRegExp = (s: string): string => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** A path template of VEND_REST_ENDPOINTS: the key of the body's member tables (`vend-rest-body.ts`, #13872). */
export type VendRestTemplate = (typeof VEND_REST_ENDPOINTS)[number]["path"];

/** The template `method path` instantiates with this repository exactly (CTO F52), or null. */
export function vendRestTemplate(method: string, path: string, repository: string): VendRestTemplate | null {
  const row = VEND_REST_ENDPOINTS.find((e) => {
    const parts = e.path.split(/(\{repo\}|\{n\})/).map((p) => (p === "{repo}" ? escapeRegExp(repository) : p === "{n}" ? "[1-9][0-9]{0,9}" : escapeRegExp(p)));
    return e.method === method && new RegExp(`^${parts.join("")}$`).test(path);
  });
  return row?.path ?? null;
}

/** Whether `method path` is one template of VEND_REST_ENDPOINTS, instantiated with this repository exactly (CTO F52). Exported for the PR-3b1 egress policy (F92). */
export function isVendRestEndpoint(method: string, path: string, repository: string): boolean {
  return vendRestTemplate(method, path, repository) !== null;
}

/**
 * The one rule of a REST write (#13872): an allowlisted endpoint, a body within the cap, the body IS what `body_sha256` names,
 * and the card can show every member of it. It stops at the first failure, so nothing over the cap is hashed or parsed.
 */
function isVendRestWrite(f: { method: string; path: string; repository: string; body: string; body_sha256: string }): boolean {
  const template = vendRestTemplate(f.method, f.path, f.repository);
  if (template === null || Buffer.byteLength(f.body, "utf8") > VEND_REST_BODY_CAP_BYTES) return false;
  if (bodyDigest("sha256").update(f.body, "utf8").digest("hex") !== f.body_sha256) return false;
  return parseVendRestBody(template, f.body) !== null;
}

/** The all-zero sha: as `old` the update creates the ref, as `new` it deletes it. */
export const isZeroCommitSha = (sha: string): boolean => /^0+$/.test(sha);

/**
 * Whether an update of an existing ref keeps its history (CTO F51): `yes` (old is an ancestor of new), `no` (a force-push) or
 * `unknown` (the server could not tell; the card shows it as a force-push). Computed by the server, never taken from the agent
 * (PR-3b). Required when old and new are both non-zero; forbidden on a create or a delete, which have no history to keep.
 */
export const VEND_FAST_FORWARD = ["yes", "no", "unknown"] as const;

/**
 * The bounds of a push action, exported so the receive-pack parser refuses what this schema would refuse, before any walk
 * or approval read (review of #13848, perf P1 and pattern F-p9); the classifier allows one update (#14893). The push-option bounds are restated on the
 * `push_options` line below, which test/approval-guard1-mutation.test.sh anchors on (row G1-CV1);
 * test/credential-broker/receive-pack.test.ts pins that this schema enforces exactly these four values.
 */
export const VEND_PUSH_MAX_UPDATES = 100;
export const VEND_PUSH_MAX_OPTIONS = 16;
export const VEND_PUSH_OPTION_MAX_BYTES = 256;
export const VEND_REF_MAX_BYTES = 255;

const vendUpdate = z
  .strictObject({ ref: printable(VEND_REF_MAX_BYTES).startsWith("refs/"), old: vendSha, new: vendSha, fast_forward: z.enum(VEND_FAST_FORWARD).optional() })
  // An explicit `fast_forward: undefined` is refused here as `invalid_input`, never left for `sortValue` to throw on.
  .refine((u) => (Object.hasOwn(u, "fast_forward") ? u.fast_forward !== undefined : true))
  .refine((u) => (u.fast_forward !== undefined) === (!isZeroCommitSha(u.old) && !isZeroCommitSha(u.new)));

const VEND_SCHEMA = z.discriminatedUnion("kind", [
  z.strictObject({
    kind: z.literal("git-push"),
    host: z.literal("github.com"),
    repository: vendRepository,
    updates: z.array(vendUpdate).min(1).max(VEND_PUSH_MAX_UPDATES),
    capabilities: capabilitySet,
    push_options: z.array(printable(256)).max(16),
  }),
  z
    .strictObject({
      kind: z.literal("rest"),
      // The method is checked once, against VEND_REST_ENDPOINTS (CTO F52), below.
      method: z.string(),
      host: z.literal("api.github.com"),
      repository: vendRepository,
      path: z.string(),
      // Kept (always "") so the hashed shape is unchanged (CTO F52): no endpoint of the table takes a query.
      query: z.literal(""),
      body_sha256: z.string().regex(/^[0-9a-f]{64}$/),
      // The exact text of the request body (#13872), shown on the card and tied to `body_sha256` below.
      body: z.string(),
    })
    .refine(isVendRestWrite),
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

/** The HMAC key length: HKDF-SHA256's 32-byte output (`hash-key.ts`). Any other length is not a derived key. */
export const ACTION_HASH_KEY_BYTES = 32;

/**
 * HMAC-SHA256 hex of the canonical text under `key`. A key that is not a 32-byte Buffer fails closed (`key_unavailable`), and
 * so does an all-zero one (review of #13848, CTO R4): no HKDF output is all zero, but a zero-filled buffer handed over before the
 * real key arrived is.
 */
export function hmacActionTextWithKey(text: string, key: Buffer): string {
  if (!Buffer.isBuffer(key) || key.length !== ACTION_HASH_KEY_BYTES || key.every((b) => b === 0)) throw new ApprovalCanonicalError("key_unavailable");
  return createHmac("sha256", key).update(text, "utf8").digest("hex");
}

export interface ActionHashInput {
  toolName: string;
  workspaceId: string;
  conversationId: string;
  action: CanonicalAction | VendCanonicalAction;
}

/**
 * The exact text `action_sha256` is the HMAC of, after the input checks (UUID-shaped ids; the tool name is the action's;
 * a vend action is builder-shaped). Throws `bad_hash_input` before any key is read or derived, so an invalid input is
 * refused the same way whichever entry point hashes it.
 */
export function actionHashText(input: ActionHashInput): string {
  if (!isUuid(input.workspaceId) || !isUuid(input.conversationId)) {
    throw new ApprovalCanonicalError("bad_hash_input");
  }
  if (input.toolName !== input.action.tool || !isHashableAction(input.action)) {
    throw new ApprovalCanonicalError("bad_hash_input");
  }
  return canonicalJson({
    tool_name: input.toolName,
    workspace_id: input.workspaceId,
    conversation_id: input.conversationId,
    action: input.action,
  });
}

/**
 * `action_sha256` of a canonical action under an injected key (F76): the dispatcher's `computeActionHash` (`hash-key.ts`)
 * uses `deriveApprovalHashKey()`, the credential-broker core its `actionHashKey()` dep. A key that is not exactly 32 bytes
 * throws `key_unavailable`, never an unkeyed or short-keyed hash.
 */
export function computeActionHashWithKey(input: ActionHashInput, key: Buffer): string {
  return hmacActionTextWithKey(actionHashText(input), key);
}
