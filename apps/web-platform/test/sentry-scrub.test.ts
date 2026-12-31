import { describe, test, expect, vi } from "vitest";
import { createHmac } from "node:crypto";

// sentry-scrub rename special-case — #3710 PR-B deliverable 3.
//
// The scrubber walks Sentry event payloads at the `beforeSend` /
// `beforeBreadcrumb` boundary. The rename special-case rewrites
// `userId` / `user_id` keys (case-insensitive, at any nesting depth) to
// `userIdHash`, computing the hash via the shared `hashUserIdValue`
// primitive (ADR-029 I4). The rename WINS over the redact branch
// (`SENSITIVE_LOWER.has`) so a future addition of `userId` to
// `SENSITIVE_KEY_NAMES` does not bury the pseudonymous identifier under
// `[Redacted]`.

vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper";
});

const TEST_PEPPER = "test-pepper";
const expectedHashFor = (userId: string) =>
  createHmac("sha256", TEST_PEPPER).update(userId).digest("hex");

import { scrubSentryEvent, scrubSentryBreadcrumb } from "../server/sentry-scrub";

describe("scrubSentryEvent — userId / user_id rename to userIdHash", () => {
  test("top-level `userId` in extras → renamed to `userIdHash` with hashed value", () => {
    const event = { extra: { userId: "abc" } };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, unknown>;
    };
    expect(result.extra).toEqual({ userIdHash: expectedHashFor("abc") });
    expect(result.extra).not.toHaveProperty("userId");
  });

  test("snake_case `user_id` in tags → renamed to `userIdHash`", () => {
    const event = { tags: { user_id: "abc" } };
    const result = scrubSentryEvent(event) as {
      tags: Record<string, unknown>;
    };
    expect(result.tags).toEqual({ userIdHash: expectedHashFor("abc") });
    expect(result.tags).not.toHaveProperty("user_id");
  });

  test("mixed: rename + redact both apply in same extra object", () => {
    const event = { extra: { userId: "abc", apiKey: "secret" } };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, unknown>;
    };
    expect(result.extra).toEqual({
      userIdHash: expectedHashFor("abc"),
      apiKey: "[Redacted]",
    });
  });

  test("case-insensitive: `UserId` / `USER_ID` / `User_Id` all renamed", () => {
    const event = {
      extra: { UserId: "a" },
      tags: { USER_ID: "b" },
      contexts: { x: { User_Id: "c" } },
    };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, unknown>;
      tags: Record<string, unknown>;
      contexts: { x: Record<string, unknown> };
    };
    expect(result.extra).toEqual({ userIdHash: expectedHashFor("a") });
    expect(result.tags).toEqual({ userIdHash: expectedHashFor("b") });
    expect(result.contexts.x).toEqual({ userIdHash: expectedHashFor("c") });
  });

  test("nested: contexts.request.extra.userId is renamed (recursive walk)", () => {
    const event = {
      contexts: { request: { extra: { userId: "deep" } } },
    };
    const result = scrubSentryEvent(event) as {
      contexts: { request: { extra: Record<string, unknown> } };
    };
    expect(result.contexts.request.extra).toEqual({
      userIdHash: expectedHashFor("deep"),
    });
  });

  test("cycle / shared-DAG: object referenced from two sub-trees is renamed consistently via memo", () => {
    const shared = { userId: "shared" } as Record<string, unknown>;
    const event = { extra: { a: shared, b: shared } };
    const result = scrubSentryEvent(event) as {
      extra: { a: Record<string, unknown>; b: Record<string, unknown> };
    };
    expect(result.extra.a).toEqual({ userIdHash: expectedHashFor("shared") });
    expect(result.extra.b).toEqual({ userIdHash: expectedHashFor("shared") });
    // Memo guarantees identity preservation across the shared reference.
    expect(result.extra.a).toBe(result.extra.b);
  });

  test("both `userId` and `userIdHash` present → preserve preset `userIdHash`, drop raw `userId`", () => {
    // Defensive precedence: when a caller has already emitted a pseudonymous
    // `userIdHash`, the scrubber MUST NOT overwrite it with a fresh hash of
    // the raw `userId` (which would be a double-hash if the raw value were
    // actually already a hash, and would otherwise discard the caller's
    // explicit hash choice). Drop the raw `userId` key and preserve the
    // existing `userIdHash`.
    const event = { extra: { userId: "raw", userIdHash: "preset" } };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, unknown>;
    };
    expect(result.extra).toEqual({ userIdHash: "preset" });
    expect(result.extra).not.toHaveProperty("userId");
  });

  test("both actorUserId/credentialOwnerUserId and preset hashes present → preserve preset hashes and drop raw keys", () => {
    const event = {
      extra: {
        actorUserId: "raw-actor",
        actorUserIdHash: "preset-actor",
        credential_owner_user_id: "raw-owner",
        credentialOwnerUserIdHash: "preset-owner",
      },
    };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, unknown>;
    };
    expect(result.extra).toEqual({
      actorUserIdHash: "preset-actor",
      credentialOwnerUserIdHash: "preset-owner",
    });
    expect(result.extra).not.toHaveProperty("actorUserId");
    expect(result.extra).not.toHaveProperty("credential_owner_user_id");
  });

  test("null/undefined userId values resolve to the `pepper_unset_null` sentinel", () => {
    const eventNull = { extra: { userId: null } };
    const resultNull = scrubSentryEvent(eventNull) as {
      extra: Record<string, unknown>;
    };
    expect(resultNull.extra).toEqual({ userIdHash: "pepper_unset_null" });

    // Verify the loose-equality `rawValue == null` branch in hashUserIdValue
    // catches both null AND undefined. A strict-equality regression would
    // silently hash the string "undefined" and this assertion would catch it.
    const eventUndef = { extra: { userId: undefined } };
    const resultUndef = scrubSentryEvent(eventUndef) as {
      extra: Record<string, unknown>;
    };
    expect(resultUndef.extra).toEqual({ userIdHash: "pepper_unset_null" });
  });

  test("scrubSentryBreadcrumb applies the rename to breadcrumb.data", () => {
    const breadcrumb = { data: { userId: "bc" } };
    const result = scrubSentryBreadcrumb(breadcrumb) as {
      data: Record<string, unknown>;
    };
    expect(result.data).toEqual({ userIdHash: expectedHashFor("bc") });
  });
});

describe("scrubSentryEvent — founderId in Inngest event data (#8719)", () => {
  test("`inngest.event_data.founderId` → `founderIdHash`, raw id gone", () => {
    const raw = "0f4c1d2e-3a5b-4c6d-8e9f-a0b1c2d3e4f5";
    const event = { extra: { "inngest.event_data": { founderId: raw, actionSendId: "row-1" } } };
    const result = scrubSentryEvent(event) as {
      extra: Record<string, Record<string, unknown>>;
    };
    expect(result.extra["inngest.event_data"]).toEqual({
      founderIdHash: expectedHashFor(raw),
      actionSendId: "row-1",
    });
    expect(JSON.stringify(result)).not.toContain(raw);
  });

  // #8803: a lifecycle envelope (inngest/function.failed, inngest/function.cancelled,
  // agent.spawn.orphaned) nests the ORIGINAL event, so the founder id sits two
  // levels down, and once more inside `events[]`.
  test("a lifecycle envelope's nested `event.data.founderId` is hashed at every depth", () => {
    const raw = "7a1b2c3d-4e5f-4061-8a7b-9c0d1e2f3a4b";
    const original = { name: "agent.spawn.requested", data: { founderId: raw, actionSendId: "row-1" } };
    const event = {
      extra: {
        "inngest.event_data": {
          function_id: "soleur-runtime-agent-on-spawn-requested",
          run_id: "01M3C0B5Z6VQSF5930F1K8GQTN",
          event: original,
          events: [original],
        },
      },
    };
    const result = scrubSentryEvent(event);
    const text = JSON.stringify(result);
    expect(text).not.toContain(raw);
    expect(text.split(expectedHashFor(raw)).length - 1).toBe(2);
  });
});

describe("scrubSentryEvent — inbound-email attachment metadata (S1)", () => {
  test("`attachments` and `filename` keys are redacted (middleware ships event_data via setExtra)", () => {
    // Attachment filenames are third-party-controlled PII (e.g.
    // "DSAR_jane_doe.pdf") riding along in ctx.event.data — both the array
    // key and the per-item key must scrub.
    const event = {
      extra: {
        event_data: {
          attachments: [
            { filename: "DSAR_jane_doe.pdf", contentType: "application/pdf" },
          ],
        },
        filename: "court_summons_acme.pdf",
      },
    };
    const result = scrubSentryEvent(event) as {
      extra: { event_data: Record<string, unknown>; filename: unknown };
    };
    expect(result.extra.event_data.attachments).toBe("[Redacted]");
    expect(result.extra.filename).toBe("[Redacted]");
    expect(JSON.stringify(result)).not.toContain("DSAR_jane_doe");
    expect(JSON.stringify(result)).not.toContain("court_summons_acme");
  });
});

describe("scrubSentryEvent — inbound-email routing recipients (ADR-269)", () => {
  test("`recipients` in Inngest event_data is redacted (co-addressees are third-party PII)", () => {
    const event = {
      extra: {
        event_data: {
          recipients: ["cro@inbound.soleur.ai", "jane.doe@example.org"],
        },
      },
    };
    const result = scrubSentryEvent(event) as {
      extra: { event_data: Record<string, unknown> };
    };
    expect(result.extra.event_data.recipients).toBe("[Redacted]");
    expect(JSON.stringify(result)).not.toContain("jane.doe");
  });
});

describe("scrubSentryEvent — manual erasure seed ids (#8211 PR-B2)", () => {
  test("`ids` in Inngest event_data is redacted; requested_at and other keys survive", () => {
    const seeded = "3f2504e0-4f89-41d3-9a0c-0305e82c3301";
    const event = {
      extra: {
        "inngest.event_data": { ids: [seeded, "not-a-uuid"], requested_at: "2026-10-01T00:00:00Z" },
      },
    };
    const result = scrubSentryEvent(event) as {
      extra: { "inngest.event_data": Record<string, unknown> };
    };
    expect(result.extra["inngest.event_data"].ids).toBe("[Redacted]");
    expect(result.extra["inngest.event_data"].requested_at).toBe("2026-10-01T00:00:00Z");
    expect(JSON.stringify(result)).not.toContain(seeded);
    expect(JSON.stringify(result)).not.toContain("not-a-uuid");
  });
});

describe("scrubSentryEvent — request URL/query sanitization (#8984 tx envelopes)", () => {
  test("transaction request.url loses query + hash; query_string key dropped", () => {
    // OAuth `?code=` and implicit-flow `#access_token=` ride request.url;
    // Sentry mirrors it into request.query_string. The 0.02 tracesSampler
    // floor made transactions live — previously nothing traced.
    const event = {
      type: "transaction",
      request: {
        url: "https://app.soleur.ai/callback?code=oauthcode123&state=abc",
        query_string: "code=oauthcode123&state=abc",
        headers: { "content-type": "text/html" },
      },
    };
    const result = scrubSentryEvent(event) as {
      request: { url: string; query_string?: unknown };
    };
    expect(result.request.url).toBe("https://app.soleur.ai/callback");
    expect(result.request.query_string).toBeUndefined();
    expect(JSON.stringify(result)).not.toContain("oauthcode123");
  });

  test.each([
    "https://app.soleur.ai/invite/tokenABCdef123",
    "https://app.soleur.ai/shared/secretShareToken999",
    "https://app.soleur.ai/api/shared/sharetok_f1sh",
    "https://app.soleur.ai/api/account/export/job-uuid-here-1234",
  ])("token-bearing path %s → tail reduced to <token>", (url) => {
    const event = { request: { url } };
    const result = scrubSentryEvent(event) as { request: { url: string } };
    expect(result.request.url).toContain("<token>");
    // The raw credential segment must not survive.
    const tail = url.split("/").pop()!;
    expect(JSON.stringify(result)).not.toContain(tail);
  });

  test("ordinary paths keep their pathname (only query/hash stripped)", () => {
    const event = {
      request: { url: "https://app.soleur.ai/api/dashboard/today?foo=bar" },
    };
    const result = scrubSentryEvent(event) as { request: { url: string } };
    expect(result.request.url).toBe("https://app.soleur.ai/api/dashboard/today");
  });

  test("no request object → event returned unchanged", () => {
    const event = { message: "boom" };
    expect(scrubSentryEvent(event)).toEqual({ message: "boom" });
  });
});

describe("GitHub API addresses (#14893): the route shape stays, the names in it do not", () => {
  const R = "https://api.github.com/repos/o/r";
  const crumb = (url: string) =>
    scrubSentryBreadcrumb({ category: "http", data: { url, method: "GET", status_code: 422, "http.query": "?head=o:planted" } }) as { data: Record<string, unknown> };

  test.each([
    [`${R}/pulls?head=o%3Aplanted&base=planted`, `${R}/pulls`],
    [`${R}/pulls/12/merge`, `${R}/pulls/{id}/merge`],
    [`${R}/git/ref/heads/planted/pulls`, `${R}/git/ref/heads/{name}`],
    [`${R}/git/matching-refs/heads/merge`, `${R}/git/matching-refs/heads/{name}`],
    [`${R}/branches/planted/protection`, `${R}/branches/{name}`],
    [`${R}/compare/main...planted`, `${R}/compare/{name}`],
    [`${R}/contents/planted/file.md?ref=planted`, `${R}/contents/{name}`],
    [`${R}/commits/${"a".repeat(40)}/check-runs`, `${R}/commits/{id}/check-runs`],
    [`${R}/commits/planted/check-runs`, `${R}/commits/{name}`],
    [`${R}/rules/branches/planted`, `${R}/rules/branches/{name}`],
    [`${R}/planted`, `${R}/{name}`],
    [`${R}/main`, `${R}/{name}`],
    [`${R}/pages/health`, `${R}/pages/health`],
    [`${R}/milestones/3`, `${R}/milestones/{id}`],
    [`${R}/tarball/planted`, `${R}/tarball/{name}`],
    // A name that equals a route word is still a name.
    ...["tags", "branches", "compare", "contents", "labels", "collaborators", "commits", "statuses", "trees"].map((w) => [`${R}/${w}/merge/pulls`, `${R}/${w}/{name}`]),
    [R, R],
    ["https://api.github.com/app/installations/42/access_tokens", "https://api.github.com/app/installations/42/access_tokens"],
    ["https://api.github.com/search/issues?q=planted", "https://api.github.com/search/issues"],
  ])("breadcrumb %s", (url, shape) => {
    expect(crumb(url).data).toEqual({ url: shape, method: "GET", status_code: 422 });
  });

  test("an address inside a breadcrumb message is reduced too, and what follows it stays", () => {
    const out = scrubSentryBreadcrumb({ message: `GET ${R}/pulls?head=planted failed (422)` }) as { message: string };
    expect(out.message).toBe(`GET ${R}/pulls failed (422)`);
  });

  test("other hosts are untouched, a look-alike host included", () => {
    for (const url of ["https://api.stripe.com/v1/x?planted=1", "https://api.github.com.example/repos/o/r/planted"]) {
      expect(crumb(url).data).toMatchObject({ url, "http.query": "?head=o:planted" });
    }
  });

  test("a transaction's outgoing request spans are reduced the same way", () => {
    const span = {
      description: `GET ${R}/branches/planted`,
      data: {
        "http.url": `${R}/branches/planted?q=planted`, "url.full": `${R}/branches/planted?q=planted`, "http.method": "GET",
        ...Object.fromEntries(["http.query", "http.fragment", "http.target", "url.query", "url.fragment", "url.path"].map((k) => [k, "planted"])),
      },
    };
    const other = { description: "db", data: { "http.query": "kept" } };
    const out = scrubSentryEvent({ type: "transaction", spans: [span, other] }) as { spans: unknown[] };
    const shape = `${R}/branches/{name}`;
    expect(out.spans[0]).toEqual({ description: `GET ${shape}`, data: { "http.url": shape, "url.full": shape, "http.method": "GET" } });
    expect(out.spans[1]).toEqual(other);
  });
});

describe("scrubSentryEvent — transaction name token reduction", () => {
  test("GET /invite/<token> transaction name is reduced", () => {
    const event = { transaction: "GET /invite/rawtokenVALUE9" };
    const result = scrubSentryEvent(event) as { transaction: string };
    expect(result.transaction).toBe("GET /invite/<token>");
    expect(JSON.stringify(result)).not.toContain("rawtokenVALUE9");
  });

  test("unparsable request.url still loses its query tail", () => {
    const event = { request: { url: "notaurl?code=abc123" } };
    const result = scrubSentryEvent(event) as { request: { url: string } };
    expect(result.request.url).toBe("notaurl");
    expect(JSON.stringify(result)).not.toContain("abc123");
  });
});
