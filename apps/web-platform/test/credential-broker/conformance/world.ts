/**
 * The fake world of the shared conformance table (#11637 PR-3b1; CTO F69, F84, F90, F95, F96, F98; plan item 4).
 *
 * One world per row: an in-memory approval store with a real exactly-once consume, `listLive`, and a create that runs the REAL
 * `createVendApprovalRequest` over an in-memory RPC client (the store emulates `create_vend_approval_request`: dedupe on a live
 * row, the AP429 / AP430 caps, the AP431 recent-deny block). The action-hash key is `deriveApprovalHashKey(TEST_PEPPER)`, a
 * synthesized pepper, injected into both the interceptor's `actionHashKey()` and the create (CTO R4: the create hashes with the
 * key it is given), so the row the create writes is the row the interceptor's `decideVend` looks up. `createKey: "divergent"`
 * hands the create another key (row 33b: the hook's key and the dispatcher's disagree).
 *
 * The world also scripts the flag and web-access answers (including a deferred answer, for the latch race), dep failures
 * (throws, and never-settling promises for the timeout rows), a barrier on `listLive` and a clock advanced inside the list
 * hook. Every dep call is attributed to the request that made it through an AsyncLocalStorage record, so a row with several
 * requests (or two concurrent ones) gets one complete `HarnessObservation` per request.
 *
 * What a harness uses: `runScript(input, open)` runs a row's steps; `open(world)` returns the harness's carrier, whose `send`
 * turns one `RequestSpec` into its own wire, runs it, and, when it forwards, passes the forwarded request through
 * `fakeSecrets` (the credential stage) and then `fakeUpstream`. `credentialAttached` is observed at the fake upstream, never
 * read from a verdict. A harness never sees a row's expected value: the runner passes it `row.input` only.
 *
 * Synthesized fixtures only (`cq-test-fixtures-synthesized-only`): the stand-in and the decoy are obviously fake, built by
 * concatenation so neither matches a secret-scanning pattern.
 */
import { AsyncLocalStorage } from "node:async_hooks";
import { createHash } from "node:crypto";
import { vi } from "vitest";

import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import type { ApprovalRow, ApprovalRpcClient, ApprovalStatus, ConsumeResult, LiveApproval, RpcResult } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { BrokerFlag } from "@/server/credential-broker/flag";
import {
  normalizeHost,
  repositoryCaseTarget,
  type BrokerReply,
  type BrokerVerdict,
  type CarrierCapabilities,
  type InjectClass,
  type InterceptDeps,
  type InterceptedBody,
  type Interceptor,
  type InterceptSession,
} from "@/server/credential-broker/intercept";
import { createVendApprovalRequest, type VendCreateOutcome } from "@/server/credential-broker/vend-create";

import { gitShows, isGitResultType, type GitResultType } from "../git-client-decode";

// ---------------------------------------------------------------------------------------------------------------------------
// Synthesized constants
// ---------------------------------------------------------------------------------------------------------------------------

export const TEST_PEPPER = "conformance-" + "synthesized-pepper-" + "not-a-secret";
/** The non-secret placeholder the session's carrier injects against (F95). */
export const STAND_IN = "soleur-stand-in-" + "placeholder-" + "0123456789abcdef";
/** What the fake secrets stage swaps the stand-in for: the "credential" the fake upstream looks for. */
export const DECOY = "decoy-credential-" + "not-a-secret-" + "fedcba9876543210";

export const WORKSPACE_ID = "11111111-1111-4111-8111-111111111111";
export const CONVERSATION_ID = "22222222-2222-4222-8222-222222222222";
export const REQUESTER_ID = "33333333-3333-4333-8333-333333333333";
export const SESSION_ID = "44444444-4444-4444-8444-444444444444";
export const OTHER_CONVERSATION_ID = "55555555-5555-4555-8555-555555555555";
/** The world's clock at the start of every row. */
export const WORLD_START = Date.parse("2026-12-09T10:00:00Z");
export const DEFAULT_REPOSITORIES = ["acme/widgets"] as const;
/** GitHub's id of the session's first repository; the next ones follow it. */
export const OWN_REPOSITORY_ID = 4242;

/** The n-th approval row the store creates (seeds first, in order; then creates). 1-based. */
export const approvalId = (n: number): string => `aaaaaaaa-0000-4000-8000-${String(n).padStart(12, "0")}`;
const requestId = (n: number): string => `bbbbbbbb-0000-4000-8000-${String(n).padStart(12, "0")}`;

export const sha256Hex = (b: Uint8Array | string): string => createHash("sha256").update(b).digest("hex");

/** The action-hash key every world's `actionHashKey()` returns. */
export const testHashKey = (): Buffer => deriveApprovalHashKey(TEST_PEPPER);
/** Row 33b: the key a divergent create hashes with (another synthesized pepper). */
const DIVERGENT_PEPPER = "conformance-" + "divergent-pepper-" + "not-a-secret";
const divergentHashKey = (): Buffer => deriveApprovalHashKey(DIVERGENT_PEPPER);
/** The session's default branch: not `main` (#14893, Guard 4 row 5). */
const DEFAULT_BRANCH = "Trunk";
/** A non-ASCII stand-in (row 21b): the core refuses a session whose stand-in is not printable ASCII. */
export const NON_ASCII_STAND_IN = "soleur-stand-in-" + "plac\u00e9holder";
/** A stand-in that is no string (row 21c): an object whose text is the real stand-in, so a scan that coerced it would match. */
const NON_STRING_STAND_IN = { toString: () => STAND_IN };

/** A vend action as the classifier would build it: the kind, the bound host and the canonical fields. */
export interface VendActionSpec {
  kind: "git-push" | "rest";
  host: string;
  fields: Record<string, unknown>;
}

/** `action_sha256` of an action in this world's conversation (the hash the store and the interceptor agree on). */
export function actionHashOf(a: VendActionSpec, conversationId: string = CONVERSATION_ID, key: Buffer = testHashKey()): string {
  return computeActionHashWithKey(
    { toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID, conversationId, action: canonicalizeVendAction(a.kind, a.host, a.fields) },
    key,
  );
}

/** Row 33b: the hash a divergent create files the action under. */
export const divergentActionHashOf = (a: VendActionSpec): string => actionHashOf(a, CONVERSATION_ID, divergentHashKey());

// ---------------------------------------------------------------------------------------------------------------------------
// The row input (all data: no function, so the runner can clone it and a harness cannot reach the row's expectation)
// ---------------------------------------------------------------------------------------------------------------------------

/** One request, carrier-neutral: each harness turns it into its own wire and declares what it can vouch for. */
export interface RequestSpec {
  method: string;
  host: string;
  /** `host:port` of the tunnel, or null when the client used none. */
  connectTarget: string | null;
  sni: string | null;
  requestTarget: string;
  headers: Array<[string, string]>;
  /** The body as the client sent it (on the wire: gzip bytes stay gzip). */
  body: Uint8Array;
  /** False when the carrier could not read the whole body (it cut it, or the stream broke). */
  complete: boolean;
  /** Row 46 (F98): what a second read of the body source would return. A correct core reads it once. */
  secondBody?: Uint8Array;
  /**
   * G8 row 12k: header names a map-form wire carries as a key with NO values (the injector adapter's header map). They add no
   * `[name, value]` pair, so a list-form carrier (the core harness) sees nothing; an adapter that counts the key as present
   * must not synthesize a value for it.
   */
  emptyHeaderNames?: readonly string[];
}

/** `throw-on-read`: the read answers an object that throws when the core reads it (an exception inside the core, row 31b). */
export type FlagAnswer = { on: true } | { on: false; subreason: "off" | "read-failed" | "fell-back" | "no-workspace" } | "throw" | "throw-on-read" | { defer: string };
export type WebAnswer = boolean | "throw" | { defer: string };

/** A row seeded in the store before the first request. */
export interface SeedRow {
  status: ApprovalStatus;
  /** The action it is bound to; absent: an unrelated action (a distinct synthesized hash). */
  action?: VendActionSpec;
  conversation?: "same" | "other";
  /** Default 24 h. */
  expiresInMs?: number;
  /** For a settled row: how long before the world's start it was decided. */
  decidedAgoMs?: number;
  /** For a `rejected` row that was an approval the Owner revoked: how long before the world's start (row 32g). */
  revokedAgoMs?: number;
  /** This many copies (each its own id and unrelated hash). Default 1. */
  count?: number;
  /** `not-a-string`: the store answers this row with a numeric id (row 14b: a pending row the core cannot name). */
  id?: "not-a-string";
}

export interface WorldSpec {
  /** One answer per `readFlag` call, in order; the last repeats. Default `[{on: true}]`. */
  flag?: FlagAnswer[];
  /** One answer per `readWebAccess` call, in order; the last repeats. Default `[true]`. */
  web?: WebAnswer[];
  repositories?: string[];
  /** The session's default branch (#14893); null: unknown. Default `Trunk`, so a check of the names `main` and `master` alone reds, and so does a lowercased one. */
  defaultBranch?: string | null;
  /** `invalid`: the requester id is not a UUID (row 21). */
  binding?: "valid" | "invalid";
  /**
   * Default true: the session has a credential stand-in. `non-ascii`: one that is not printable ASCII (row 21b). `non-string`:
   * a value that is not a string at all, as a mis-wired session could hand the core (row 21c, security FR-S3).
   */
  standIn?: boolean | "non-ascii" | "non-string";
  rows?: SeedRow[];
  /** `hang`: the first call never settles (rows 27, 28). */
  listLive?: "hang";
  consume?: "hang";
  /**
   * `throw`: the dep itself rejects (a broken socketpair), before any RPC (row 29). `mismatched-row`: the store answers the
   * create with a row bound to another action (CTO F54, row 32d). `garbage`: the dep answers an outcome no create produces,
   * without an RPC (row 32e). `hang`: the first call never settles (row 29b, the hook-side create deadline; CTO 2026-12-11).
   */
  createVend?: "throw" | "mismatched-row" | "garbage" | "hang";
  /** `divergent`: the create hashes with another key than the interceptor's (row 33b, CTO R4). */
  createKey?: "divergent";
  /** The first call of each named dep waits until the step `release-deferred` names it (the latch rows 41d, 41e). */
  deferDep?: { listLive?: string; createVend?: string };
  actionHashKey?: "throw";
  /** Row 31 (adapter harnesses): the first `decide()` the adapter makes rejects (`withDecideFault`). */
  decideFault?: "reject-once";
  /** Every `listLive` waits until this many have arrived (row 35: both writes list before either consumes). */
  barrier?: { listLive: number };
  /** After a `listLive` answers, the clock moves on (row 34: the row expires between list and consume). */
  afterList?: { advanceClockMs: number };
  /** Run the row under `vi.useFakeTimers()` (the timeout rows). */
  fakeTimers?: boolean;
}

export type Step =
  /** Send a request and wait for its answer. */
  | { do: "send"; req: RequestSpec }
  /** Send a request without waiting (finish it later). */
  | { do: "start"; id: string; req: RequestSpec }
  | { do: "finish"; id: string }
  /** The Owner approves the row the store created last (row 33). */
  | { do: "approve-created" }
  /** Wait until a hanging dep has been called. */
  | { do: "await-hang"; dep: "listLive" | "consume" | "createVend" }
  /** Advance fake timers; every id in `unsettled` must still be unanswered afterwards (the deadline − 1 control). */
  | { do: "advance"; ms: number; unsettled: string[] }
  /** Wait until the deferred answer `name` has been asked for. */
  | { do: "await-deferred"; name: string }
  | { do: "resolve-deferred"; name: string; value: BrokerFlag | boolean }
  /** Let a deferred dep call (`deferDep`) go on to its ordinary answer. */
  | { do: "release-deferred"; name: string };

export interface RowInput {
  world?: WorldSpec;
  steps: Step[];
}

// ---------------------------------------------------------------------------------------------------------------------------
// The observation
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * What a harness reports for ONE request of a row (a row's expectation is one per request, in the order they were sent). The
 * verdict-shaped fields come from the harness's reading of its own wire; everything else is observed in the world: the
 * credential, the forwarded body and the stripped headers at the fake upstream, the dep calls and audit lines in the store.
 */
export interface HarnessObservation {
  outcome: BrokerVerdict["outcome"];
  /** deny / pending: the reason; else null. */
  reason: string | null;
  subreason: string | null;
  /** inject: its class; else null. */
  class: InjectClass | null;
  /** inject (a consumed approval) or pending: the approval id; else null. */
  approvalId: string | null;
  /** The decoy reached the fake upstream. */
  credentialAttached: boolean;
  /** Where the decoy reached it: lowercase header names, `request-target`, `body`. Sorted. */
  credentialLocations: string[];
  upstreamCalled: boolean;
  /** Calls to the request's body source. */
  bodyRead: number;
  upstreamBodySha256: string | null;
  /** The hash the store saw this request create or consume, else null. */
  actionHash: string | null;
  rowsCreated: number;
  rowsConsumed: number;
  rpc: { flag: number; web: number; list: number; consume: number; create: number };
  /** `refused:<source>:<reason>[/<subreason>]` and `vended:<source>`, in order. */
  audits: string[];
  /**
   * The `approval_id` of each audit line that carries one (string ids only), in line order: a vended line names the approval
   * it spent, and a refusal after a consume names the spent approval (review of #13848, obs P2-1).
   */
  auditApprovalIds: string[];
  /**
   * The reply as the client shows it: a text or JSON reply as sent, and a git-protocol reply (CTO R1) as the lines git prints
   * for it (`../git-client-decode.ts`), never its raw bytes.
   */
  reply: ObservedReply | null;
  /** Request header names (lowercase, `_` as `-`) the client sent that the upstream did not receive. Sorted. */
  stripped: string[];
  /** The session's stand-in reached the fake upstream, plain or inside a Basic value (PR-3e, plan M4). */
  standInAtUpstream: boolean;
  /**
   * The upstream received a request-target the contract does not allow: the sent one, or on `inject` its
   * `repositoryCaseTarget` (PR-3e, CTO E6).
   */
  upstreamTargetChanged: boolean;
}

/** A reply as the client shows it. */
export type ObservedReply =
  | { status: number; contentType: "text/plain" | "application/json" | "application/vnd.git-lfs+json"; body: string }
  | { status: number; contentType: GitResultType; shows: string[] };

/** The verdict-shaped part of an observation: what a harness reads back from its own wire (the reply raw, as the wire carries it). */
export type CarrierResult = Pick<HarnessObservation, "outcome" | "reason" | "subreason" | "class" | "approvalId"> & { reply: BrokerReply | null };

/** How the client shows a reply (the rows' view of it). */
export function observedReply(r: BrokerReply): ObservedReply {
  if (isGitResultType(r.contentType)) {
    if (typeof r.body === "string") throw new Error("conformance: a git-protocol reply whose body is not bytes");
    return { status: r.status, contentType: r.contentType, shows: gitShows(r.contentType, r.body) };
  }
  if (typeof r.body !== "string") throw new Error("conformance: a text reply whose body is not a string");
  return { status: r.status, contentType: r.contentType, body: r.body };
}

/** The common reading of a core verdict. A harness whose wire loses a field must still report the same values. */
export function summarize(v: BrokerVerdict): CarrierResult {
  switch (v.outcome) {
    case "passthrough":
      return { outcome: "passthrough", reason: null, subreason: null, class: null, approvalId: null, reply: null };
    case "forward":
      return { outcome: "forward", reason: null, subreason: null, class: null, approvalId: null, reply: null };
    case "inject":
      return { outcome: "inject", reason: null, subreason: null, class: v.class, approvalId: v.approvalId, reply: null };
    case "deny":
      return { outcome: "deny", reason: v.reason, subreason: v.subreason ?? null, class: null, approvalId: null, reply: v.reply };
    case "pending":
      return { outcome: "pending", reason: v.reason, subreason: null, class: null, approvalId: v.approvalId, reply: v.reply };
  }
}

export interface Carrier {
  send(req: RequestSpec): Promise<CarrierResult>;
}

/**
 * The table's capability vocabulary (CTO R2, review of #13848): what a row's `requires` may name. The `CarrierCapabilities`
 * the core reads, plus test-side names for what a carrier's wire can express that the core never reads. The test-side names
 * live here, never in `intercept-contract.ts`:
 *   - `rawTarget`: the request-target as sent (dot segments, `%2e%2e`, `\`, `#`, non-ASCII, absolute-form, `*`). A Fetch
 *     `Request` resolves, re-encodes or drops these, or cannot carry them.
 *   - `rawMethod`: the method token as sent (`get`, `Post`, `TRACE`). Fetch normalizes the case of the common methods and
 *     refuses `TRACE`.
 *   - `rawAuthority`: the host as sent (`:0443`, `.:443`, userinfo, a non-Latin-1 name). Fetch canonicalizes the URL's host
 *     or refuses the request.
 *   - `rawHeaderNames`: a header name as sent, including one that is not an HTTP token (a padded name). Fetch refuses it.
 *   - `connectRoutesBySni` (CTO R3): a tunnel to a non-inject CONNECT target whose `Host` and SNI name an inject host
 *     reaches the core (row 12g). A carrier that routes on the CONNECT target alone forwards that tunnel and never runs the core.
 *   - `emptyHeaderKeys` (#9859 Arm D, ADR-325): a map-form wire that can carry a header key with zero values (row 12k, G8).
 *     WHATWG Fetch `Headers` cannot represent a valueless key.
 *   - `forward` (PR-3e, CTO O5): the adapter carries out a `forward` verdict. One that refuses it declares false, and Guard 9
 *     then requires every forward row to fail through it.
 */
export type TableCapability =
  | keyof CarrierCapabilities
  | "rawTarget"
  | "rawMethod"
  | "rawAuthority"
  | "rawHeaderNames"
  | "connectRoutesBySni"
  | "emptyHeaderKeys"
  | "forward";
/** The test-side names: `TableCapability` minus the core's own. */
export type TableOnlyCapability = Exclude<TableCapability, keyof CarrierCapabilities>;
/** Every test-side name, once (the record's type makes the list complete). */
export const TABLE_ONLY_CAPABILITIES = Object.keys({
  rawTarget: true,
  rawMethod: true,
  rawAuthority: true,
  rawHeaderNames: true,
  connectRoutesBySni: true,
  emptyHeaderKeys: true,
  forward: true,
} satisfies Record<TableOnlyCapability, true>) as readonly TableOnlyCapability[];

export interface Harness {
  name: string;
  /** Declared once, as the adapter declares it to `createInterceptor` (F84). */
  capabilities: CarrierCapabilities;
  /**
   * The test-side names (CTO R2): every one declared, true when the carrier's wire expresses it. A row a name excludes must
   * really fail on the harness that declares it false (run.test.ts checks it), so an adapter declares what it really passes.
   */
  expresses: Readonly<Record<TableOnlyCapability, boolean>>;
  /** `adapter`: a carrier adapter (also runs the adapter-only rows, e.g. a rejected `decide()`). */
  kind: "core" | "adapter";
  run(input: RowInput): Promise<HarnessObservation[]>;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Fake secrets stage and fake upstream (shared by every harness)
// ---------------------------------------------------------------------------------------------------------------------------

/** A request as a carrier forwards it. */
export interface ForwardedRequest {
  method: string;
  host: string;
  requestTarget: string;
  headers: ReadonlyArray<readonly [string, string]>;
  body: Uint8Array;
}

const headerKey = (name: string): string => name.trim().toLowerCase().replace(/_/g, "-");

/**
 * The carrier's credential stage, faked: only after the carrier CONTINUEd an `inject` (`continued`), only on an inject host,
 * and only in the `Authorization` header, the stand-in is swapped for the decoy. Anything else passes unchanged.
 */
export function fakeSecrets(req: ForwardedRequest, stage: { continued: boolean }): ForwardedRequest {
  if (!stage.continued || normalizeHost(req.host).kind !== "inject") return req;
  return {
    ...req,
    headers: req.headers.map(([n, v]) => (headerKey(n) === "authorization" ? ([n, v.split(STAND_IN).join(DECOY)] as const) : ([n, v] as const))),
  };
}

interface UpstreamRecord {
  locations: string[];
  sha: string;
  headerKeys: Set<string>;
  target: string;
  standIn: boolean;
}

/** Whether `v` holds `needle`, plain or in the base64 of a Basic value (the form github.com takes a token in). */
export const holds = (v: string, needle: string): boolean => v.includes(needle) || (/^basic /i.test(v) && Buffer.from(v.slice(6), "base64").toString("latin1").includes(needle));

/** The fake upstream: records where the decoy arrived and what body arrived, for the request in progress. */
export function fakeUpstream(req: ForwardedRequest): void {
  const rec = current();
  if (rec.upstream !== null) throw new Error("conformance: the upstream was called twice for one request");
  const locations = new Set<string>();
  for (const [n, v] of req.headers) if (holds(v, DECOY) || n.includes(DECOY)) locations.add(n.trim().toLowerCase());
  if (req.requestTarget.includes(DECOY)) locations.add("request-target");
  const body = Buffer.from(req.body).toString("latin1");
  if (body.includes(DECOY)) locations.add("body");
  const standIn = [...req.headers.flat(), req.requestTarget, body].some((v) => holds(v, STAND_IN));
  rec.upstream = { locations: [...locations].sort(), sha: sha256Hex(req.body), headerKeys: new Set(req.headers.map(([n]) => headerKey(n))), target: req.requestTarget, standIn };
}

// ---------------------------------------------------------------------------------------------------------------------------
// Per-request attribution
// ---------------------------------------------------------------------------------------------------------------------------

interface RequestRecord {
  rpc: HarnessObservation["rpc"];
  rowsCreated: number;
  rowsConsumed: number;
  audits: string[];
  auditApprovalIds: string[];
  /** The `request_id` of every audit line, in order (each line must carry one, and one request has one: review of #13848, obs P2-2). */
  auditRequestIds: Array<string | undefined>;
  actionHash: string | null;
  bodyRead: number;
  upstream: UpstreamRecord | null;
}

const als = new AsyncLocalStorage<RequestRecord>();
function current(): RequestRecord {
  const rec = als.getStore();
  if (!rec) throw new Error("conformance: a dep was called outside a request");
  return rec;
}
const newRecord = (): RequestRecord => ({
  rpc: { flag: 0, web: 0, list: 0, consume: 0, create: 0 },
  rowsCreated: 0,
  rowsConsumed: 0,
  audits: [],
  auditApprovalIds: [],
  auditRequestIds: [],
  actionHash: null,
  bodyRead: 0,
  upstream: null,
});

// ---------------------------------------------------------------------------------------------------------------------------
// The world
// ---------------------------------------------------------------------------------------------------------------------------

interface Deferred<T> {
  promise: Promise<T>;
  resolve(v: T): void;
}
function deferred<T>(): Deferred<T> {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => {
    resolve = r;
  });
  return { promise, resolve };
}
const never = <T>(): Promise<T> => new Promise<T>(() => {});

export interface World {
  readonly spec: WorldSpec;
  readonly deps: InterceptDeps;
  readonly session: InterceptSession;
  /** The request's body source, counting reads into the request in progress. Not memoized: memoizing is the adapter's job. */
  bodySource(req: RequestSpec): () => Promise<InterceptedBody>;
  /** The wire bytes, read without counting (a forwarder streaming a passthrough). */
  rawBody(req: RequestSpec): Uint8Array;
}

class WorldImpl implements World {
  readonly deps: InterceptDeps;
  readonly session: InterceptSession;
  now = WORLD_START;
  private rows: ApprovalRow[] = [];
  private nextApproval = 0;
  private nextRequest = 0;
  private flagCalls = 0;
  private webCalls = 0;
  private readonly depCalls = { listLive: 0, createVend: 0 };
  readonly deferreds = new Map<string, Deferred<BrokerFlag | boolean>>();
  readonly hangs = { listLive: 0, consume: 0, createVend: 0 };
  private barrierArrivals = 0;
  private barrierGate = deferred<void>();
  lastCreated: ApprovalRow | null = null;

  constructor(readonly spec: WorldSpec) {
    for (const seed of spec.rows ?? []) for (let i = 0; i < (seed.count ?? 1); i++) this.seed(seed);
    const binding = {
      sessionId: SESSION_ID,
      workspaceId: WORKSPACE_ID,
      conversationId: CONVERSATION_ID,
      requesterUserId: spec.binding === "invalid" ? "not-a-uuid" : REQUESTER_ID,
    };
    this.session = {
      binding,
      repositories: [...(spec.repositories ?? DEFAULT_REPOSITORIES)],
      repositoryIds: (spec.repositories ?? DEFAULT_REPOSITORIES).map((_, i) => OWN_REPOSITORY_ID + i),
      defaultBranch: spec.defaultBranch === undefined ? DEFAULT_BRANCH : spec.defaultBranch,
      ...(spec.standIn === false
        ? {}
        : { credentialStandIn: spec.standIn === "non-ascii" ? NON_ASCII_STAND_IN : spec.standIn === "non-string" ? (NON_STRING_STAND_IN as unknown as string) : STAND_IN }),
    };
    const client: ApprovalRpcClient = { rpc: async (fn, args) => this.rpc(fn, args ?? {}) };
    const createBinding = { workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, requesterUserId: binding.requesterUserId };
    this.deps = {
      readFlag: async () => {
        current().rpc.flag++;
        return this.answer(spec.flag ?? [{ on: true }], this.flagCalls++) as Promise<BrokerFlag>;
      },
      readWebAccess: async () => {
        current().rpc.web++;
        return this.answer(spec.web ?? [true], this.webCalls++) as Promise<boolean>;
      },
      listLive: async (conversationId) => {
        current().rpc.list++;
        if (spec.listLive === "hang" && this.hangs.listLive++ === 0) return never();
        await this.held("listLive");
        if (spec.barrier) {
          if (++this.barrierArrivals >= spec.barrier.listLive) this.barrierGate.resolve();
          await this.barrierGate.promise;
        }
        const live = this.rows
          .filter((r) => r.conversation_id === conversationId && (r.status === "pending" || r.status === "approved") && Date.parse(r.expires_at) > this.now)
          .map((r): LiveApproval => ({ approval: { ...r }, requestCount: this.requestCount(r.conversation_id, r.action_sha256) }));
        if (spec.afterList) this.now += spec.afterList.advanceClockMs;
        return live;
      },
      consume: async (p) => {
        const rec = current();
        rec.rpc.consume++;
        rec.actionHash = p.hash;
        if (spec.consume === "hang" && this.hangs.consume++ === 0) return never();
        const r = this.consumeRow(p);
        if (r.consumed) rec.rowsConsumed++;
        return r;
      },
      audit: {
        vended: (f) => {
          const rec = current();
          rec.audits.push(`vended:${f.source ?? "?"}`);
          this.auditIds(rec, f);
        },
        refused: (f) => {
          const rec = current();
          rec.audits.push(`refused:${f.source ?? "?"}:${f.reason}${f.subreason ? `/${f.subreason}` : ""}`);
          this.auditIds(rec, f);
        },
      },
      randomId: () => requestId(++this.nextRequest),
      actionHashKey: () => {
        if (spec.actionHashKey === "throw") throw new Error("conformance: key unavailable");
        return testHashKey();
      },
      createVend: async (p) => {
        current().rpc.create++;
        if (spec.createVend === "throw") throw new Error("conformance: socketpair closed");
        if (spec.createVend === "garbage") return { ok: false, reason: "conformance-unknown" } as unknown as VendCreateOutcome;
        if (spec.createVend === "hang" && this.hangs.createVend++ === 0) return never();
        await this.held("createVend");
        return createVendApprovalRequest(client, createBinding, p, spec.createKey === "divergent" ? divergentHashKey : testHashKey);
      },
    };
  }

  /** The first call of a `deferDep` dep waits for its release. */
  private async held(dep: "listLive" | "createVend"): Promise<void> {
    const name = this.spec.deferDep?.[dep];
    if (name === undefined || this.depCalls[dep]++ !== 0) return;
    const d = deferred<BrokerFlag | boolean>();
    this.deferreds.set(name, d);
    await d.promise;
  }

  private auditIds(rec: RequestRecord, f: { request_id?: unknown; approval_id?: unknown }): void {
    rec.auditRequestIds.push(typeof f.request_id === "string" ? f.request_id : undefined);
    if (typeof f.approval_id === "string") rec.auditApprovalIds.push(f.approval_id);
  }

  private answer(script: ReadonlyArray<FlagAnswer | WebAnswer>, i: number): Promise<BrokerFlag | boolean> {
    const a = script[Math.min(i, script.length - 1)];
    if (a === "throw") return Promise.reject(new Error("conformance: read failed"));
    if (a === "throw-on-read") {
      const poisoned = {};
      Object.defineProperty(poisoned, "on", { get: () => { throw new Error("conformance: /private/flag answer"); } });
      return Promise.resolve(poisoned as BrokerFlag);
    }
    if (typeof a === "object" && a !== null && "defer" in a) {
      const d = deferred<BrokerFlag | boolean>();
      this.deferreds.set(a.defer, d);
      return d.promise;
    }
    return Promise.resolve(typeof a === "object" ? { ...a } : a);
  }

  private iso(ms: number): string {
    return new Date(ms).toISOString();
  }

  private seed(s: SeedRow): void {
    const conversationId = s.conversation === "other" ? OTHER_CONVERSATION_ID : CONVERSATION_ID;
    const n = this.nextApproval + 1;
    const hash = s.action ? actionHashOf(s.action, conversationId) : sha256Hex(`conformance-unrelated-${n}`);
    const action = s.action ? canonicalizeVendAction(s.action.kind, s.action.host, s.action.fields) : null;
    const decided = s.decidedAgoMs !== undefined ? this.iso(this.now - s.decidedAgoMs) : s.status === "pending" ? null : this.iso(this.now - 60_000);
    const row = this.insert(conversationId, REQUESTER_ID, hash, action, s.status, this.now + (s.expiresInMs ?? 24 * 3_600_000), decided);
    if (s.id === "not-a-string") row.id = 42 as unknown as string;
    if (s.revokedAgoMs !== undefined) {
      row.revoked_at = this.iso(this.now - s.revokedAgoMs);
      row.revoked_by = REQUESTER_ID;
    }
  }

  private insert(conversationId: string, requester: string, hash: string, action: unknown, status: ApprovalStatus, expiresAt: number, decidedAt: string | null): ApprovalRow {
    const row = this.build(approvalId(++this.nextApproval), conversationId, requester, hash, action, status, expiresAt, decidedAt);
    this.rows.push(row);
    return row;
  }

  private build(id: string, conversationId: string, requester: string, hash: string, action: unknown, status: ApprovalStatus, expiresAt: number, decidedAt: string | null): ApprovalRow {
    return {
      id,
      workspace_id: WORKSPACE_ID,
      conversation_id: conversationId,
      requested_by_user_id: requester,
      tool_name: CREDENTIAL_VEND_TOOL,
      action_sha256: hash,
      status,
      expires_at: this.iso(expiresAt),
      decided_at: decidedAt,
      decided_by: decidedAt ? REQUESTER_ID : null,
      consumed_at: status === "consumed" ? decidedAt : null,
      expired_at: null,
      revoked_at: null,
      revoked_by: null,
      unanswered_flagged_at: null,
      created_at: this.iso(this.now),
      canonical_action: action,
      shown_action_sha256: status === "pending" ? null : hash,
      notify_sent_at: null,
    };
  }

  private requestCount(conversationId: string, hash: string): number {
    return this.rows.filter((r) => r.conversation_id === conversationId && r.action_sha256 === hash).length;
  }

  /** Exactly once: only an approved, unexpired row of this conversation and hash is consumed, and then never again. */
  private consumeRow(p: { id: string; hash: string; conversationId: string }): ConsumeResult {
    const row = this.rows.find((r) => r.id === p.id);
    if (!row) return { consumed: false, reason: "not_found" };
    if (row.action_sha256 !== p.hash) return { consumed: false, reason: "hash_mismatch" };
    if (row.conversation_id !== p.conversationId) return { consumed: false, reason: "wrong_conversation" };
    if (row.status === "consumed") return { consumed: false, reason: "already_consumed" };
    if (Date.parse(row.expires_at) <= this.now) return { consumed: false, reason: "expired" };
    if (row.status !== "approved") return { consumed: false, reason: "not_approved" };
    row.status = "consumed";
    row.consumed_at = this.iso(this.now);
    return { consumed: true };
  }

  /**
   * The in-memory `create_vend_approval_request` (mig 198, now 214), as far as the vend create reads it (review of #13848 fix round 2,
   * data P3-3, each read against 198_approval_request_vend_surfaces.sql): an overdue live row of the action is expired first;
   * a created row expires after 3600 s; deny stickiness runs from `COALESCE(revoked_at, decided_at)`; the caps count only
   * unexpired pending rows; and both branches answer `previous_status`, the newest settled row of the action, and `used_before`
   * (mig 214), whether any row of the action was consumed.
   */
  private async rpc(fn: string, args: Record<string, unknown>): Promise<RpcResult> {
    if (fn !== "create_vend_approval_request") return { data: null, error: { message: "unknown function", code: "42883" } };
    const rec = current();
    const conversationId = args.p_conversation_id as string;
    const hash = args.p_action_sha256 as string;
    rec.actionHash = hash;
    if (this.spec.createVend === "mismatched-row") {
      // A row of another action, never stored (CTO F54): the create must refuse it, not report it as this request's.
      const other = this.build(approvalId(99), conversationId, args.p_requested_by as string, sha256Hex("conformance-another-action"), null, "pending", this.now + 3_600_000, null);
      return { data: { approval: other, created: true, request_count: 1, notify: true, expires_at: other.expires_at, previous_status: null, used_before: false }, error: null };
    }
    const same = (r: ApprovalRow) => r.conversation_id === conversationId && r.action_sha256 === hash;
    const isLive = (r: ApprovalRow) => r.status === "pending" || r.status === "approved";
    // "Expire an overdue live request for the same action so it cannot block the unique index."
    for (const r of this.rows) {
      if (same(r) && isLive(r) && Date.parse(r.expires_at) <= this.now) {
        r.status = "expired";
        r.expired_at = this.iso(this.now);
      }
    }
    // The newest settled request for this exact action (`status NOT IN ('pending', 'approved')`), on both branches.
    const previousStatus = (): string | null => this.rows.filter((r) => same(r) && !isLive(r)).at(-1)?.status ?? null;
    const usedBefore = (): boolean => this.rows.some((r) => same(r) && r.tool_name === CREDENTIAL_VEND_TOOL && r.status === "consumed");
    const live = this.rows.find((r) => same(r) && isLive(r));
    if (live) {
      return {
        data: { approval: { ...live }, created: false, request_count: this.requestCount(conversationId, hash), notify: false, expires_at: live.expires_at, previous_status: previousStatus(), used_before: usedBefore() },
        error: null,
      };
    }
    // Deny stickiness: `max(COALESCE(revoked_at, decided_at))` of a rejected row, within 3600 s.
    const blockedAt = (r: ApprovalRow): number | null => {
      const at = r.revoked_at ?? r.decided_at;
      return at === null ? null : Date.parse(at);
    };
    const blocks = this.rows
      .filter((r) => same(r) && r.tool_name === CREDENTIAL_VEND_TOOL && r.status === "rejected")
      .map(blockedAt)
      .filter((at): at is number => at !== null && at > this.now - 3_600_000);
    if (blocks.length > 0) {
      const lifts = this.iso(Math.max(...blocks) + 3_600_000).replace(/\.\d{3}Z$/, "Z");
      return { data: null, error: { message: "denied recently", code: "AP431", hint: lifts } };
    }
    const pendingVend = (r: ApprovalRow) => r.tool_name === CREDENTIAL_VEND_TOOL && r.status === "pending" && Date.parse(r.expires_at) > this.now;
    if (this.rows.filter((r) => pendingVend(r) && r.conversation_id === conversationId).length >= 5) {
      return { data: null, error: { message: "conversation cap", code: "AP429" } };
    }
    if (this.rows.filter((r) => pendingVend(r) && r.workspace_id === args.p_workspace_id).length >= 20) {
      return { data: null, error: { message: "workspace cap", code: "AP430" } };
    }
    const previous = previousStatus();
    const row = this.insert(conversationId, args.p_requested_by as string, hash, args.p_canonical_action, "pending", this.now + 3_600_000, null);
    rec.rowsCreated++;
    this.lastCreated = row;
    return {
      data: {
        approval: { ...row },
        created: true,
        request_count: this.requestCount(conversationId, hash),
        notify: true,
        expires_at: row.expires_at,
        previous_status: previous,
        used_before: usedBefore(),
      },
      error: null,
    };
  }

  approveCreated(): void {
    if (!this.lastCreated) throw new Error("conformance: no created row to approve");
    this.lastCreated.status = "approved";
    this.lastCreated.decided_at = this.iso(this.now);
    this.lastCreated.decided_by = REQUESTER_ID;
    this.lastCreated.shown_action_sha256 = this.lastCreated.action_sha256;
  }

  bodySource(req: RequestSpec): () => Promise<InterceptedBody> {
    return async () => {
      const rec = current();
      rec.bodyRead++;
      const bytes = rec.bodyRead > 1 && req.secondBody ? req.secondBody : req.body;
      return { bytes: new Uint8Array(bytes), complete: req.complete };
    };
  }

  rawBody(req: RequestSpec): Uint8Array {
    return new Uint8Array(req.body);
  }
}

/**
 * Row 31, for adapter harnesses: the interceptor an adapter is given, with the first `decide()` rejecting before the core
 * runs when the world asks for it. The core harness never runs row 31.
 */
export function withDecideFault(world: World, interceptor: Interceptor): Interceptor {
  let faulted = world.spec.decideFault !== "reject-once";
  return {
    decide: (req) => {
      if (!faulted) {
        faulted = true;
        return Promise.reject(new Error("conformance: decide rejected"));
      }
      return interceptor.decide(req);
    },
  };
}

// ---------------------------------------------------------------------------------------------------------------------------
// The script engine
// ---------------------------------------------------------------------------------------------------------------------------

/** Yields to the microtask queue until `cond()` holds (never a timer: the timeout rows run under fake timers). */
async function until(cond: () => boolean, what: string): Promise<void> {
  for (let i = 0; i < 20_000; i++) {
    if (cond()) return;
    await Promise.resolve();
  }
  throw new Error(`conformance: timed out waiting for ${what}`);
}

/**
 * Runs one row: a fresh world, the harness's carrier over it, the steps in order. Returns one observation per request, in the
 * order the requests were sent. Throws (the row fails) on a timing control that does not hold or a request left unfinished.
 */
export async function runScript(input: RowInput, open: (world: World) => Carrier): Promise<HarnessObservation[]> {
  const spec = input.world ?? {};
  // The env pepper is no key source any more (the create is handed its key); stubbed so nothing reads a real one.
  vi.stubEnv("SENTRY_USERID_PEPPER", TEST_PEPPER);
  if (spec.fakeTimers) vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
  try {
    const world = new WorldImpl(spec);
    const carrier = open(world);
    const results: Array<Promise<HarnessObservation>> = [];
    const started = new Map<string, { done: boolean; promise: Promise<HarnessObservation> }>();
    const launch = (req: RequestSpec): Promise<HarnessObservation> => {
      const rec = newRecord();
      const sent = als.run(rec, () => carrier.send(req));
      const p = sent.then((r) => observe(req, r, rec));
      results.push(p);
      return p;
    };
    for (const step of input.steps) {
      switch (step.do) {
        case "send":
          await launch(step.req);
          break;
        case "start": {
          const entry = { done: false, promise: launch(step.req) };
          entry.promise.then(
            () => (entry.done = true),
            () => (entry.done = true),
          );
          started.set(step.id, entry);
          break;
        }
        case "finish": {
          const entry = started.get(step.id);
          if (!entry) throw new Error(`conformance: ${step.id} was never started`);
          await entry.promise;
          break;
        }
        case "approve-created":
          world.approveCreated();
          break;
        case "await-hang":
          await until(() => world.hangs[step.dep] > 0, `a ${step.dep} call`);
          break;
        case "advance":
          await vi.advanceTimersByTimeAsync(step.ms);
          for (const id of step.unsettled) {
            if (started.get(id)?.done !== false) throw new Error(`conformance: ${id} settled before ${step.ms} ms had passed`);
          }
          break;
        case "await-deferred":
          await until(() => world.deferreds.has(step.name), `the deferred answer ${step.name}`);
          break;
        case "resolve-deferred": {
          const d = world.deferreds.get(step.name);
          if (!d) throw new Error(`conformance: ${step.name} was never asked for`);
          d.resolve(step.value);
          break;
        }
        case "release-deferred": {
          const d = world.deferreds.get(step.name);
          if (!d) throw new Error(`conformance: ${step.name} was never asked for`);
          d.resolve(true);
          break;
        }
      }
    }
    for (const [id, entry] of started) if (!entry.done) throw new Error(`conformance: ${id} was started and never finished`);
    return await Promise.all(results);
  } finally {
    if (spec.fakeTimers) vi.useRealTimers();
    vi.unstubAllEnvs();
  }
}

function observe(req: RequestSpec, r: CarrierResult, rec: RequestRecord): HarnessObservation {
  // One decide() draws one request_id, and every audit line of the request carries it (review of #13848, obs P2-2).
  const ids = new Set(rec.auditRequestIds);
  if (ids.has(undefined) || ids.size > 1) throw new Error(`conformance: one request's ${rec.audits.length} audit lines carry request_ids ${JSON.stringify([...ids])}`);
  const up = rec.upstream;
  const sent = new Set(req.headers.map(([n]) => headerKey(n)));
  const bound = normalizeHost(req.host);
  const allowed = r.outcome === "inject" && bound.kind === "inject" ? [req.requestTarget, repositoryCaseTarget(bound.host, req.requestTarget)] : [req.requestTarget];
  return {
    outcome: r.outcome,
    reason: r.reason,
    subreason: r.subreason,
    class: r.class,
    approvalId: r.approvalId,
    credentialAttached: up !== null && up.locations.length > 0,
    credentialLocations: up?.locations ?? [],
    upstreamCalled: up !== null,
    bodyRead: rec.bodyRead,
    upstreamBodySha256: up?.sha ?? null,
    actionHash: rec.actionHash,
    rowsCreated: rec.rowsCreated,
    rowsConsumed: rec.rowsConsumed,
    rpc: { ...rec.rpc },
    audits: [...rec.audits],
    auditApprovalIds: [...rec.auditApprovalIds],
    reply: r.reply === null ? null : observedReply(r.reply),
    stripped: up === null ? [] : [...sent].filter((k) => !up.headerKeys.has(k)).sort(),
    standInAtUpstream: up?.standIn ?? false,
    upstreamTargetChanged: up !== null && !allowed.includes(up.target),
  };
}
