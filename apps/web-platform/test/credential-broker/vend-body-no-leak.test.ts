/**
 * #13872 (CTO T9, CLO L5): the text of a REST write goes to two places only, the bound `canonical_action` and the card frame of
 * a viewer who may see the action. One marker sits in every member that can hold free text; every other sink is read as
 * the bytes it receives: the REAL pino logger at `trace` (formatters and redaction included), a REAL Sentry client (events,
 * with their breadcrumbs), the vend audit lines, the push and email call, the stored inbox title, the enriched inbox title,
 * `inbox_list`, the agent's reply and the rows the hook receives. Synthesized data only.
 */
import { Writable } from "node:stream";
import * as Sentry from "@sentry/nextjs";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => {
  const prev = process.env.SENTRY_BREADCRUMB_LEVEL;
  process.env.SENTRY_BREADCRUMB_LEVEL = "trace";
  return { lines: [] as string[], prev, renderFault: { on: false } };
});
// The real pino with the logger's own options; only the level and the destination differ.
vi.mock("pino", async (orig) => {
  const real = await orig<typeof import("pino")>();
  const sink = new Writable({
    write(chunk, _enc, done) {
      h.lines.push(String(chunk));
      done();
    },
  });
  const pino = new Proxy(real.pino, {
    apply: (target, _self, args: unknown[]) => target({ ...((args[0] as object) ?? {}), level: "trace", transport: undefined }, sink),
  });
  return { ...real, default: pino, pino };
});
vi.mock("@/server/approval/render", async (orig) => {
  const real = await orig<typeof import("@/server/approval/render")>();
  return {
    ...real,
    renderApprovalView: (...a: Parameters<typeof real.renderApprovalView>) => {
      if (h.renderFault.on) throw new Error("synthesized render fault");
      return real.renderApprovalView(...a);
    },
  };
});

import type { WSMessage } from "@/lib/types";
import { canonicalizeVendAction } from "@/server/approval/canonical";
import { computeActionHash, deriveApprovalHashKey } from "@/server/approval/hash-key";
import { enrichApprovalInboxRows } from "@/server/approval/inbox-enrich";
import { reemitLiveApprovals } from "@/server/approval/reattach";
import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { createBrokerChannelDepsFactory } from "@/server/credential-broker/channel-deps";
import { createInterceptor } from "@/server/credential-broker/intercept";
import { resetVendRefusalReports } from "@/server/credential-broker/vend-audit";
import { fetchInboxSources } from "@/server/inbox-sources";
import logger from "@/server/logger";
import { __resetMirrorDebounceForTests } from "@/server/observability";
import { scrubSentryBreadcrumb, scrubSentryEvent } from "@/server/sentry-scrub";
import { restVend } from "../helpers/vend-rest-fixture";
import { CORE_CAPABILITIES } from "./conformance/harness-core";
import { STAND_IN } from "./conformance/world";

const MARK = "zqleakmarker";
const REPO = "acme/widgets";
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const [SESSION, WS, CONV, USER, OTHER_USER, APPROVAL] = [1, 2, 3, 4, 5, 10].map(id);
const PEPPER = "no-leak-" + "synthesized-pepper";
const BODY = `{"title":"${MARK}-title","head":"${MARK}-head","base":"${MARK}-base","body":"${MARK}-text"}`;
const PR = restVend({ endpoint: "pull-request", repository: REPO, bodyText: BODY });
const ACTION = canonicalizeVendAction("rest", "api.github.com", PR.fields);
const REQ = { kind: "rest", host: "api.github.com", fields: PR.fields, bodyBytes: PR.bodyBytes };

const events: Sentry.Event[] = [];
beforeAll(() => {
  Sentry.init({
    dsn: "https://public@sentry.invalid/1",
    defaultIntegrations: false,
    transport: () => ({ send: async () => ({}), flush: async () => true }),
    beforeSend: (e) => {
      events.push(scrubSentryEvent(e));
      return null;
    },
    beforeBreadcrumb: (b) => scrubSentryBreadcrumb(b),
  });
});
afterAll(async () => {
  await Sentry.close(0);
  vi.unstubAllEnvs();
  if (h.prev === undefined) delete process.env.SENTRY_BREADCRUMB_LEVEL;
  else process.env.SENTRY_BREADCRUMB_LEVEL = h.prev;
});
beforeEach(() => {
  vi.stubEnv("SENTRY_USERID_PEPPER", PEPPER);
  h.lines.length = 0;
  h.renderFault.on = false;
  events.length = 0;
  resetVendRefusalReports();
  __resetMirrorDebounceForTests();
  Sentry.getIsolationScope().clear();
  Sentry.getCurrentScope().clear();
});

/** Everything observability received, after one unrelated error that carries the scope's breadcrumbs along. */
async function observed(): Promise<string> {
  Sentry.captureException(new Error("a later, unrelated error"));
  await Sentry.flush(1000);
  expect(events.length).toBeGreaterThan(0);
  return JSON.stringify({ lines: h.lines, events });
}

const row = (over: Record<string, unknown> = {}) => ({
  id: APPROVAL,
  workspace_id: WS,
  conversation_id: CONV,
  requested_by_user_id: USER,
  tool_name: CREDENTIAL_VEND_TOOL,
  action_sha256: computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WS, conversationId: CONV, action: ACTION }),
  status: "pending",
  expires_at: "2099-01-01T00:00:00.000Z",
  decided_at: null,
  decided_by: null,
  consumed_at: null,
  expired_at: null,
  revoked_at: null,
  revoked_by: null,
  unanswered_flagged_at: null,
  created_at: "2026-12-26T10:00:00.000Z",
  canonical_action: ACTION,
  ...over,
});

/** The production channel deps with their own audit functions; only the client, the flag, the reads and the sends are fakes. */
function channel(rpc: (fn: string, args?: Record<string, unknown>) => Promise<RpcResult>, sendToClient?: (u: string, p: WSMessage) => boolean, clientFault?: Error) {
  const calls: Array<{ fn: string; args?: Record<string, unknown> }> = [];
  const sent: WSMessage[] = [];
  const notified: unknown[][] = [];
  const client: ApprovalRpcClient = {
    rpc: (fn, args) => {
      calls.push({ fn, args });
      return rpc(fn, args);
    },
  };
  const deps = createBrokerChannelDepsFactory({
    allowedRepositories: [REPO],
    sendToClient:
      sendToClient ??
      ((_u, p) => {
        sent.push(p);
        return true;
      }),
    readFlag: async () => ({ on: true as const }),
    readWebAccess: async () => true,
    serviceClient: () => {
      if (clientFault) throw clientFault;
      return client;
    },
    actionHashKey: () => deriveApprovalHashKey(PEPPER),
    viewerRole: async () => "owner" as const,
    notifyRequested: async (...a) => {
      notified.push(a);
      return true;
    },
  })({ sessionId: SESSION, workspaceId: WS, conversationId: CONV, requesterUserId: USER });
  return { deps, calls, sent, notified };
}
const created = async (_fn: string, args?: Record<string, unknown>): Promise<RpcResult> => ({
  data: {
    approval: { ...row(), action_sha256: args?.p_action_sha256 },
    created: true,
    request_count: 1,
    notify: true,
    expires_at: "2099-01-01T00:00:00.000Z",
    previous_status: null,
  },
  error: null,
});
/** One POST to the pull request endpoint, through the real interceptor over these deps. */
function decide(deps: ReturnType<typeof channel>["deps"], text: string, contentType: string) {
  const body = new TextEncoder().encode(text);
  return createInterceptor(
    { ...deps, now: () => Date.now(), randomId: () => id(20), actionHashKey: () => deriveApprovalHashKey(PEPPER) } as never,
    { binding: { sessionId: SESSION, workspaceId: WS, conversationId: CONV, requesterUserId: USER }, repositories: [REPO], repositoryIds: [4242], defaultBranch: "trunk", credentialStandIn: STAND_IN },
    CORE_CAPABILITIES,
  ).decide({
    method: "POST",
    connectTarget: "api.github.com:443",
    sni: "api.github.com",
    host: "api.github.com",
    requestTarget: `/repos/${REPO}/pulls`,
    headers: [
      ["Host", "api.github.com"],
      ["Authorization", `Bearer ${STAND_IN}`],
      ["Content-Type", contentType],
      ["Content-Length", String(body.length)],
    ],
    body: async () => ({ bytes: body, complete: true }),
  } as never);
}
const settle = () => new Promise((r) => setTimeout(r, 20));

describe("the text of a REST write reaches the row and the card, and nothing else (#13872)", () => {
  it("control: the instruments see a marker that IS logged, in pino and in a Sentry breadcrumb", async () => {
    logger.trace({ note: MARK }, "synthesized trace line");
    logger.warn({ note: MARK }, "synthesized warning");
    const seen = await observed();
    expect(h.lines.join("")).toContain("synthesized trace line");
    expect(h.lines.join("")).toContain(MARK);
    expect(seen).toContain(MARK);
    expect(JSON.stringify(events)).toContain(MARK);
  });

  it("a create: the card frame and the bound action hold it; the stored title, the push and email call, the outcome and the logs do not", async () => {
    const { deps, calls, sent, notified } = channel(created);
    const outcome = await deps.createVend(REQ);
    await settle();
    // Positive control: every member is in the one card frame and in the bound action.
    expect(sent).toHaveLength(1);
    expect(sent[0].type).toBe("approval_request");
    const { p_canonical_action, ...args } = calls[0].args as Record<string, unknown>;
    for (const m of ["title", "head", "base", "text"]) {
      expect(JSON.stringify(sent[0]), m).toContain(`${MARK}-${m}`);
      expect(JSON.stringify(p_canonical_action), m).toContain(`${MARK}-${m}`);
    }
    // Ids, the tool name and the hash: the database writes a fixed inbox title, no text of the request is passed for one.
    expect(Object.keys(args).sort()).toEqual(["p_action_sha256", "p_conversation_id", "p_requested_by", "p_workspace_id"]);
    expect(JSON.stringify(args)).not.toContain(MARK);
    expect(notified).toHaveLength(1);
    expect(JSON.stringify(notified)).not.toContain(MARK);
    expect(outcome).toMatchObject({ ok: true, approvalId: APPROVAL });
    expect(JSON.stringify(outcome)).not.toContain(MARK);
    expect(await observed()).not.toContain(MARK);
  });

  it("a database error whose message, details and hint quote the row", async () => {
    const { deps, sent } = channel(async () => ({
      data: null,
      error: { message: `violates check ${BODY}`, details: `Failing row contains (${BODY})`, hint: BODY, code: "57014" } as never,
    }));
    const out = await deps.createVend(REQ).catch((e: unknown) => ({ thrown: String(e), stack: (e as Error).stack, ...(e as object) }));
    await settle();
    expect(sent).toHaveLength(0);
    expect(JSON.stringify(out)).not.toContain(MARK);
    const seen = await observed();
    expect(seen).toContain("57014"); // the failure itself is reported
    expect(seen).not.toContain(MARK);
  });

  it("a create that throws an error quoting the row", async () => {
    const { deps, sent } = channel(created, undefined, Object.assign(new Error(`cannot save ${BODY}`), { details: BODY }));
    expect(await deps.createVend(REQ)).toEqual({ ok: false, reason: "approval-unavailable", subreason: "rpc_error" });
    expect(sent).toHaveLength(0);
    const seen = await observed();
    expect(seen).toContain("channel-dep-failed"); // the failure itself is reported
    expect(seen).not.toContain(MARK);
  });

  it.each<[string, () => ReturnType<typeof channel>]>([
    [
      "a render fault",
      () => {
        h.renderFault.on = true;
        return channel(created);
      },
    ],
    [
      "a send fault",
      () =>
        channel(created, () => {
          throw new Error("synthesized send fault");
        }),
    ],
  ])("%s while the card is sent", async (_name, open) => {
    const { deps, sent } = open();
    await deps.createVend(REQ);
    await settle();
    expect(sent).toHaveLength(0);
    expect(h.lines.length).toBeGreaterThan(0);
    expect(await observed()).not.toContain(MARK);
  });

  const json = "application/json";
  it.each<[string, string, string, string]>([
    ["not JSON (a parse error quotes its input)", `{"title":"${MARK}", nope`, json, "body-not-showable"],
    ["an unknown member", `{"title":"${MARK}","head":"a","base":"b","${MARK}":1}`, json, "body-not-showable"],
    ["a duplicate member", `{"title":"${MARK}","title":"x","head":"a","base":"b"}`, json, "body-not-showable"],
    ["a branch name with a space", `{"title":"t","head":"${MARK} x","base":"b"}`, json, "body-not-showable"],
    ["over the cap", `{"title":"t","head":"a","base":"b","body":"${MARK}${"x".repeat(65_536)}"}`, json, "body-over-card-cap"],
    ["another content type", BODY, "text/plain", "content-type"],
  ])("a refused body, %s: no approval read, no row, no card, and the reply and the audit line do not quote it", async (_name, text, contentType, subreason) => {
    const { deps, calls, sent } = channel(created);
    const verdict = await decide(deps, text, contentType);
    await settle();
    expect(JSON.stringify(verdict)).toContain(subreason);
    expect(JSON.stringify(verdict)).not.toContain(MARK);
    expect(calls).toEqual([]);
    expect(sent).toEqual([]);
    const seen = await observed();
    expect(seen).toContain(subreason); // the refusal is reported under its own subreason
    expect(seen).not.toContain(MARK);
  });

  it("an accepted write through the interceptor: one card, and neither the agent's reply nor the logs quote it", async () => {
    // The hook first asks for the live approvals (none), then creates one.
    const { deps, sent } = channel(async (fn, args) => (fn === "create_vend_approval_request" ? created(fn, args) : { data: [], error: null }));
    const verdict = await decide(deps, BODY, json);
    await settle();
    expect(sent).toHaveLength(1);
    expect(JSON.stringify(verdict)).toContain("pending");
    expect(JSON.stringify(verdict)).not.toContain(MARK);
    expect(await observed()).not.toContain(MARK);
  });

  it("the rows the hook receives never hold the action", async () => {
    const { deps } = channel(async () => ({ data: [{ approval: row(), request_count: 1 }], error: null }));
    const rows = await deps.listLive();
    expect(rows).toHaveLength(1);
    expect(JSON.stringify(rows)).not.toContain(MARK);
    expect(await observed()).not.toContain(MARK);
  });

  it.each([
    ["another member", OTHER_USER, "member" as const, false],
    ["the requester (control)", USER, "member" as const, true],
    ["an Owner (control)", OTHER_USER, "owner" as const, true],
  ])("a re-sent card for %s", async (_name, viewer, role, shown) => {
    const frames: WSMessage[] = [];
    await reemitLiveApprovals({
      userId: viewer,
      conversationId: CONV,
      workspaceId: WS,
      send: (_u, p) => {
        frames.push(p);
        return true;
      },
      client: () => ({ rpc: async () => ({ data: [{ approval: row(), request_count: 1 }], error: null }) }),
      viewerRole: async () => role,
      requesterLabel: async () => "a workspace member",
      isEnabled: async () => true,
      vendGate: (async () => ({ on: true })) as never,
    });
    expect(frames).toHaveLength(1);
    expect(JSON.stringify(frames).includes(MARK)).toBe(shown);
    expect(await observed()).not.toContain(MARK);
  });

  it("the inbox names the endpoint and the repository, never the content", async () => {
    const item = { id: "item-1", source: "approval_required", source_ref: { approvalId: APPROVAL }, title: "static" } as never;
    const client = { from: () => ({ select: () => ({ in: async () => ({ data: [row()], error: null }) }) }) };
    const out = await enrichApprovalInboxRows(client as never, [item]);
    expect((out[0] as unknown as { title: string }).title).toContain(REPO);
    expect(JSON.stringify(out)).not.toContain(MARK);
  });

  // The fake would hand the marker row to any reader of the approval table: the agent's inbox read must never ask for it.
  it("inbox_list reads the inbox item only, never the approval row", async () => {
    const tables: string[] = [];
    const client = {
      from: (table: string) => {
        tables.push(table);
        const data = table === "inbox_item" ? [{ id: "item-1", source: "approval_required", title: "static" }] : table === "approval_request" ? [row()] : [];
        const chain: Record<string, unknown> = {};
        for (const m of ["select", "or", "eq", "neq", "is", "not", "order", "limit", "in"]) chain[m] = () => chain;
        chain.then = (ok: (v: unknown) => unknown) => Promise.resolve({ data, error: null }).then(ok);
        return chain;
      },
    };
    const out = [await fetchInboxSources(client as never, { archived: false }), await fetchInboxSources(client as never, { archived: true })];
    expect(tables).toContain("inbox_item");
    expect(tables).not.toContain("approval_request");
    expect(JSON.stringify(out)).not.toContain(MARK);
  });
});
