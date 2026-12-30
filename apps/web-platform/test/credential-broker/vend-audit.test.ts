// #11637, CLO B-3/B-4: what a vend line or event may carry. Canaries stand in for paths, queries, headers and bodies.
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => {
  const scope = { clear: vi.fn() };
  const order: string[] = [];
  scope.clear.mockImplementation(() => void order.push("clear"));
  return {
    order,
    scope,
    info: vi.fn(),
    warn: vi.fn(),
    captureMessage: vi.fn((..._a: unknown[]) => void order.push("capture")),
    captureException: vi.fn(),
    setUser: vi.fn(),
    withScope: vi.fn((fn: (s: unknown) => void) => fn(scope)),
  };
});
vi.mock("@sentry/nextjs", () => ({ withScope: h.withScope, captureMessage: h.captureMessage, captureException: h.captureException, setUser: h.setUser }));
vi.mock("@/server/logger", () => ({ default: { info: h.info, warn: h.warn }, createChildLogger: vi.fn() }));

import {
  VEND_REFUSAL_REPORT_TTL_MS,
  emitCredentialVendLine,
  reportVendRefusal,
  resetVendRefusalReports,
} from "@/server/credential-broker/vend-audit";
import { VEND_AUDIT_KEYS, VEND_AUDIT_TAGS, VEND_INTERCEPT_SUBREASONS, VEND_REASONS, VEND_REFUSED_MESSAGE, VEND_RPC_CODES, VEND_VENDED_MESSAGE, safeVendFields, vendSubreason, type VendAuditFields, type VendReason } from "@/server/credential-broker/vend-audit-keys";
import { stripComments } from "../approval/source-scan";

const HASH = "ab".repeat(32);
const UUID = "00000000-0000-4000-8000-000000000009";
const FULL: Record<(typeof VEND_AUDIT_KEYS)[number], string> = {
  session: UUID, request_id: UUID, source: "decision", host: "github.com", method: "POST", class: "git-push",
  reason: "pending", subreason: "expired", outcome: "refused", approval_id: UUID, action_sha256: HASH,
};
const CANARIES = {
  path: "/repos/canary-path", query: "?canary-query=1", header: "Bearer canary-header", body: "canary-body {}",
  workspace_id: "canary-workspace", user_id: "canary-user", err: "canary-err", feature: "canary-feature",
};
const withCanaries = (f: object) => ({ ...f, ...CANARIES }) as unknown as VendAuditFields & { reason: VendReason };
const emitted = () => JSON.stringify([h.info.mock.calls, h.warn.mock.calls, h.captureMessage.mock.calls]);

beforeEach(() => {
  vi.useRealTimers();
  for (const m of [h.info, h.warn, h.captureMessage, h.captureException, h.setUser, h.withScope, h.scope.clear]) m.mockClear();
  h.order.length = 0;
  resetVendRefusalReports();
});

describe("the allowlist", () => {
  it("is exactly the B-4 keys", () => {
    expect([...VEND_AUDIT_KEYS]).toEqual(["session", "request_id", "source", "host", "method", "class", "reason", "subreason", "outcome", "approval_id", "action_sha256"]);
    expect(Object.isFrozen(VEND_AUDIT_KEYS)).toBe(true);
  });

  it.each(VEND_REASONS)("refusal %s: one warn line and one Sentry event, allowlisted keys only, no canary", (reason) => {
    const input = withCanaries({ ...FULL, reason });
    expect(JSON.stringify(input)).toContain("canary-path");
    reportVendRefusal(input);
    expect(h.warn).toHaveBeenCalledTimes(1);
    const [line, msg] = h.warn.mock.calls[0] as [Record<string, unknown>, string];
    expect(msg).toBe(VEND_REFUSED_MESSAGE);
    expect(Object.keys(line).sort()).toEqual([...VEND_AUDIT_KEYS].sort());
    expect(line).toMatchObject({ reason, outcome: "refused", action_sha256: HASH.slice(0, 12) });
    expect(h.captureMessage).toHaveBeenCalledTimes(1);
    const [m, ctx] = h.captureMessage.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(m).toBe(VEND_REFUSED_MESSAGE);
    expect(Object.keys(ctx).sort()).toEqual(["extra", "fingerprint", "level", "tags"]);
    expect(ctx.level).toBe("warning");
    expect(ctx.tags).toEqual({ reason, subreason: "expired" });
    // CTO G9: one Sentry issue per (reason, subreason), so the credential-vend-refused rule throttles each pair on its own.
    expect(ctx.fingerprint).toEqual(["credential-vend-refused", reason, "expired"]);
    expect(Object.keys(ctx.tags as object).sort()).toEqual([...VEND_AUDIT_TAGS].sort());
    expect(Object.keys(ctx.extra as object).sort()).toEqual([...VEND_AUDIT_KEYS].sort());
    expect(emitted()).not.toContain("canary");
    expect(emitted()).not.toContain(HASH);
    expect(h.info).not.toHaveBeenCalled();
    expect(h.setUser).not.toHaveBeenCalled();
    expect(h.captureException).not.toHaveBeenCalled();
  });

  it("vended: one info line with the approval id, no hash, no reason, and no Sentry event", () => {
    emitCredentialVendLine(withCanaries(FULL));
    expect(h.info).toHaveBeenCalledTimes(1);
    const [line, msg] = h.info.mock.calls[0] as [Record<string, unknown>, string];
    expect(msg).toBe(VEND_VENDED_MESSAGE);
    expect(line).toEqual({ session: UUID, request_id: UUID, source: "decision", host: "github.com", method: "POST", class: "git-push", approval_id: UUID, outcome: "vended" });
    expect(emitted()).not.toContain("canary");
    expect(h.warn).not.toHaveBeenCalled();
    expect(h.captureMessage).not.toHaveBeenCalled();
  });

  it("an allowlisted key cannot carry a path, a query, a header or free text; a foreign host is `other`", () => {
    for (const bad of ["/repos/canary", "a?canary=1", "Bearer canary", "canary\nline", "canary@example.test", `canary${"x".repeat(64)}`]) {
      reportVendRefusal(Object.fromEntries(VEND_AUDIT_KEYS.map((k) => [k, bad])) as never);
      emitCredentialVendLine(Object.fromEntries(VEND_AUDIT_KEYS.map((k) => [k, bad])));
    }
    expect(emitted()).not.toContain("canary");
    expect(emitted()).toContain('"host":"other"');
  });

  it.each([`ghs_${"a".repeat(36)}`, `ghp_${"A1".repeat(18)}`, "github_pat_11AAAA_bbbb", "eyJhbGciOi.eyJzdWIi.c2ln", "a".repeat(64), `x${UUID}`, `${UUID}x`])(
    "a credential-shaped value (%s) reaches no line and no event, in any key but action_sha256",
    (token) => {
      const all = Object.fromEntries(VEND_AUDIT_KEYS.filter((k) => k !== "action_sha256").map((k) => [k, token]));
      reportVendRefusal(all as never);
      emitCredentialVendLine(all);
      expect(h.warn).toHaveBeenCalledTimes(1);
      expect(h.info).toHaveBeenCalledTimes(1);
      expect(emitted()).not.toContain(token);
      expect((h.warn.mock.calls[0] as [object])[0]).toEqual({ reason: "internal", subreason: "unknown", host: "other", method: "other", class: "unknown", outcome: "refused" });
    },
  );

  it("every class and method of the closed sets is kept", () => {
    const classes = ["git-push", "rest", "graphql", "read", "unknown"];
    const methods = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "other"];
    for (const c of classes) reportVendRefusal({ reason: "pending", class: c });
    for (const m of methods) reportVendRefusal({ reason: "pending", method: m });
    const lines = h.warn.mock.calls.map(([l]) => l as { class?: string; method?: string });
    expect(lines.flatMap((l) => l.class ?? [])).toEqual(classes);
    expect(lines.flatMap((l) => l.method ?? [])).toEqual(methods);
  });

  it("a subreason outside the closed set is `unknown`; a listed RPC code is kept", () => {
    reportVendRefusal({ reason: "consume-failed", subreason: "rpc_error:XX000" });
    for (const c of VEND_RPC_CODES) reportVendRefusal({ reason: "consume-failed", subreason: `rpc_error:${c}` });
    expect(h.warn.mock.calls.map(([l]) => (l as { subreason: string }).subreason)).toEqual(["unknown", ...VEND_RPC_CODES.map((c) => `rpc_error:${c}`)]);
  });

  it("a non-string id is dropped; a non-string value of a closed set reads as its fallback", () => {
    reportVendRefusal({ reason: "internal", session: { toString: () => "canary" } as unknown as string, host: 1 as unknown as string });
    expect(emitted()).not.toContain("canary");
    expect((h.warn.mock.calls[0] as [object])[0]).toEqual({ reason: "internal", host: "other", outcome: "refused" });
  });
});

// #11637 PR-3b1 (F79, F85, F92): the interceptor's values join the closed sets; anything else still falls back.
describe("the PR-3b1 widening of the closed sets", () => {
  const INTERCEPT_SUBREASONS = [
    "host-mismatch", "host-spelling", "method-override", "content-type", "encoding", "outside-allowlist",
    "flag-off", "web-off", "placeholder-position", "framing", "request-target", "web-read-failed",
    // Review of #13848 (obs P2-4): the core's four `internal` sites, told apart.
    "body-shape", "pending-no-id", "create-outcome", "exception",
    // Review of #13848 (CTO R4, R6): the create's conflict answered an approved row the lookup missed; a stand-in that is not ASCII.
    "hash-divergence", "stand-in",
    // Review of #13848 fix round 2 (obs N2, CPO P6): `invalid-action` push refusals told apart (#14893 adds four more below).
    "too-many-updates", "push-option", "receive-pack",
    // #11637 PR-3b2 (#13871, CTO G1): a request naming no repository, told apart from outside-allowlist.
    "no-repository",
    "body-over-card-cap",
    "body-not-showable",
    // #14893: the refs a broker push may never write.
    "default-branch", "ref-outside-heads", "delete", "default-branch-unknown",
    // #14892 PR 4: why a GraphQL request was refused.
    "graphql-write", "graphql-search", "graphql-repository", "graphql-projects", "graphql-field", "graphql-form",
  ];

  it("exports exactly the interceptor's subreasons", () => {
    expect([...VEND_INTERCEPT_SUBREASONS]).toEqual(INTERCEPT_SUBREASONS);
  });

  it.each(INTERCEPT_SUBREASONS)("subreason %s is kept on a line and an event", (subreason) => {
    reportVendRefusal({ reason: "invalid-action", subreason });
    expect((h.warn.mock.calls[0] as [object])[0]).toEqual({ reason: "invalid-action", subreason, outcome: "refused" });
    expect(h.captureMessage.mock.calls[0]?.[1]).toMatchObject({ tags: { reason: "invalid-action", subreason } });
  });

  it("the vend create's bare bad_payload (a create payload that did not parse; a row for another action is create-mismatch, CTO R4) is kept, not `unknown` (review #13848 obs P2-3)", () => {
    expect(safeVendFields({ subreason: "bad_payload" })).toEqual({ subreason: "bad_payload" });
    reportVendRefusal({ reason: "approval-unavailable", subreason: "bad_payload" });
    expect(h.captureMessage.mock.calls[0]?.[1]).toMatchObject({ tags: { reason: "approval-unavailable", subreason: "bad_payload" } });
  });

  it("every subreason the vend create can answer is kept: create-mismatch (CTO R4) told apart from bad_payload", () => {
    for (const v of ["create-mismatch", "bad_payload", "key-unavailable", "create-timeout", "rpc_error", "requester-mismatch", "create-refused:22023"]) {
      expect(safeVendFields({ subreason: v }), v).toEqual({ subreason: v });
    }
  });

  it("vendSubreason is the audit's own filter: a kept value passes as it is, anything else is `unknown`", () => {
    for (const v of ["bad_payload", "rpc_error:PGRST000", "list-failed", "create-refused:22023", "exception", "off", "already_consumed"]) {
      expect(vendSubreason(v), v).toBe(v);
      expect(safeVendFields({ subreason: v }), v).toEqual({ subreason: v });
    }
    for (const v of ["PGRST116-not-listed", "rpc_error:XX000", "/private/path", "", 7, null, undefined]) expect(vendSubreason(v), String(v)).toBe("unknown");
  });

  it("class push-discovery is kept; an unlisted class is still unknown", () => {
    expect(safeVendFields({ class: "push-discovery" })).toEqual({ class: "push-discovery" });
    expect(safeVendFields({ class: "push-discovery-x" })).toEqual({ class: "unknown" });
  });

  it("source keeps decision and intercept and drops anything else", () => {
    expect(safeVendFields({ source: "decision" })).toEqual({ source: "decision" });
    expect(safeVendFields({ source: "intercept" })).toEqual({ source: "intercept" });
    for (const v of ["Intercept", "intercept ", "create", "", "canary"]) expect(safeVendFields({ source: v })).toEqual({});
  });

  it("session-restart-required is a reason; a latched refusal's line carries it with its subreason", () => {
    reportVendRefusal({ reason: "session-restart-required", subreason: "web-off", source: "intercept", class: "push-discovery" });
    expect((h.warn.mock.calls[0] as [object])[0]).toEqual({
      reason: "session-restart-required", subreason: "web-off", source: "intercept", class: "push-discovery", outcome: "refused",
    });
  });
});

// #11637 PR-3a task 5.3 (plan item 9, AC-A13): the validator's outcome rule and the hash pattern's two anchors, each proven RED
// against its mutant in test/approval-guard1-mutation.test.sh (rows G1-CV*).
describe("safeVendFields: the outcome rule and the hash anchors", () => {
  it("outcome keeps only vended and refused; any other value is dropped", () => {
    expect(safeVendFields({ outcome: "vended" })).toEqual({ outcome: "vended" });
    expect(safeVendFields({ outcome: "refused" })).toEqual({ outcome: "refused" });
    for (const v of ["allowed", "denied", "pending", "Vended", "refused ", "", "canary"]) expect(safeVendFields({ outcome: v })).toEqual({});
  });

  it.each([
    ["a prefix character", `x${HASH}`],
    ["a suffix character", `${HASH}x`],
    ["13 hex", "a".repeat(13)],
    ["65 hex", "a".repeat(65)],
  ])("action_sha256 with %s is dropped", (_n, value) => {
    expect(safeVendFields({ action_sha256: value })).toEqual({});
  });

  it("must-pass: a 64-hex and a 12-hex action_sha256 are kept as their 12-hex prefix", () => {
    expect(safeVendFields({ action_sha256: HASH })).toEqual({ action_sha256: HASH.slice(0, 12) });
    expect(safeVendFields({ action_sha256: HASH.slice(0, 12) })).toEqual({ action_sha256: HASH.slice(0, 12) });
  });
});

describe("the Sentry capture", () => {
  it("runs in its own scope, cleared before the capture", () => {
    reportVendRefusal({ ...FULL, reason: "pending" });
    expect(h.withScope).toHaveBeenCalledTimes(1);
    expect(h.order).toEqual(["clear", "capture"]);
  });

  it("is debounced per (reason, subreason); the pino line never is; a window later it reports again", () => {
    vi.useFakeTimers();
    const at = (reason: VendReason, subreason?: string) => reportVendRefusal({ reason, ...(subreason ? { subreason } : {}) });
    at("flag-off", "off");
    at("flag-off", "off");
    expect(h.captureMessage).toHaveBeenCalledTimes(1);
    at("flag-off", "read-failed");
    at("pending");
    expect(h.captureMessage).toHaveBeenCalledTimes(3);
    vi.advanceTimersByTime(VEND_REFUSAL_REPORT_TTL_MS - 1);
    at("flag-off", "off");
    expect(h.captureMessage).toHaveBeenCalledTimes(3);
    vi.advanceTimersByTime(1);
    at("flag-off", "off");
    expect(h.captureMessage).toHaveBeenCalledTimes(4);
    expect(h.warn).toHaveBeenCalledTimes(6);
  });

  it("fingerprints per (reason, subreason) from the validated values; no subreason reads `none`, an unknown one `unknown` (CTO G9)", () => {
    const fp = () => (h.captureMessage.mock.calls.at(-1)?.[1] as { fingerprint?: unknown }).fingerprint;
    reportVendRefusal({ reason: "consume-failed", subreason: "rpc_error:57014" });
    expect(fp()).toEqual(["credential-vend-refused", "consume-failed", "rpc_error:57014"]);
    reportVendRefusal({ reason: "internal" });
    expect(fp()).toEqual(["credential-vend-refused", "internal", "none"]);
    reportVendRefusal({ reason: "consume-failed", subreason: "rpc_error:/repos/canary" });
    expect(fp()).toEqual(["credential-vend-refused", "consume-failed", "unknown"]);
    expect(emitted()).not.toContain("canary");
  });
});

describe("a capture that fails is tried again, not counted as reported", () => {
  it("the next refusal of the same kind captures", () => {
    h.captureMessage.mockImplementationOnce(() => { throw new Error("sentry down"); });
    expect(() => reportVendRefusal({ reason: "pending" })).toThrow();
    reportVendRefusal({ reason: "pending" });
    expect(h.captureMessage).toHaveBeenCalledTimes(2);
  });
});

describe("one emitter", () => {
  const DIR = join(__dirname, "..", "..", "server", "credential-broker");
  const emits = (src: string) => /\blogger\b|\bSentry\b|@sentry\/|console\.|observability/.test(stripComments(src));
  it("no other file in server/credential-broker/ logs or captures", () => {
    const files = readdirSync(DIR, { recursive: true }).map(String).filter((f) => f.endsWith(".ts"));
    // PR-3b1 (#11637) adds the interceptor and its pure leaves; none of them logs or captures (the second assertion).
    expect(files.sort()).toEqual([
      // PR-3c (#11637, CTO T2/T3): B-11 notice version leaf, B-1 store reader, and production channelDepsFactory.
      "b1-notice-version.ts",
      // PR-3b2 Phase 6 (#11637): the B-1 seam and the posture; its refusals report through egress-chain.ts.
      "b1-seam.ts",
      "b1-store.ts",
      "channel-deps.ts",
      "classify.ts",
      "egress-policy.ts",
      "fast-forward.ts",
      "flag.ts",
      // Review of #13848 (CTO R1): the git-protocol reply encoder, a pure leaf.
      "git-reply.ts",
      // #14892 PR 4: the GraphQL read check, its field table, and the two checks it shares with classify.ts.
      "graphql-fields.ts",
      "graphql-read.ts",
      "inject-hosts.ts",
      "intercept-contract.ts",
      "intercept.ts",
      "receive-pack.ts",
      "request-checks.ts",
      "session-scope.ts",
      "vend-agent-text.ts",
      "vend-audit-keys.ts",
      "vend-audit.ts",
      "vend-create.ts",
      "vend-decision.ts",
      "vend-limits.ts",
      "vend-rpc.ts",
    ]);
    // CTO fix-round R2 (2026-12-11) & PR-3c (CTO T3/R6): b1-seam reports unreadable broker flag reads and channel-deps reports
    // closed-set non-timeout channel dep failures through the debounced observability mirrors, with no vend field and literal
    // null first arg. Nothing else in server/credential-broker/ emits except vend-audit.ts.
    expect(files.filter((f) => emits(readFileSync(join(DIR, f), "utf8")))).toEqual(["b1-seam.ts", "channel-deps.ts", "vend-audit.ts"]);
    const seam = stripComments(readFileSync(join(DIR, "b1-seam.ts"), "utf8"));
    expect(seam).not.toMatch(/\blogger\b|\bSentry\b|@sentry\/|console\./);
    expect([...seam.matchAll(/\b(\w+)\(null, ctx,/g)].map((m) => m[1]).sort()).toEqual(["mirrorWarnWithDebounce", "mirrorWithDebounce"]);
    expect(seam.match(/\bop: "[a-z-]+"/g)).toEqual(['op: "flag-unreadable"']);
    expect(seam.match(/^import \{[^}]*\} from "@\/server\/observability";$/gm)).toEqual(['import { mirrorWarnWithDebounce, mirrorWithDebounce } from "@/server/observability";']);
    const chDeps = stripComments(readFileSync(join(DIR, "channel-deps.ts"), "utf8"));
    expect(chDeps).not.toMatch(/\blogger\b|\bSentry\b|@sentry\/|console\./);
    expect(chDeps.match(/\bop: "[a-z-]+"/g)).toEqual(['op: "channel-dep-failed"']);
    expect(chDeps.match(/^import \{[^}]*\} from "@\/server\/observability";$/gm)).toEqual(['import { mirrorWithDebounce } from "@/server/observability";']);
    expect(chDeps).toMatch(/mirrorWithDebounce\(\s*null,/);
    expect(emits('import logger from "@/server/logger";')).toBe(true);
    expect(emits("// logger is not used here")).toBe(false);
  });
  it("each marker is declared once", () => {
    const all = readdirSync(DIR).map((f) => readFileSync(join(DIR, f), "utf8")).join("\n");
    for (const m of [VEND_REFUSED_MESSAGE, VEND_VENDED_MESSAGE]) expect(all.split(`"${m}"`)).toHaveLength(2);
  });
});
