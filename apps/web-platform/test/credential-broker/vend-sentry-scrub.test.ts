// #11637, deepen amendment 4: the beforeSend chokepoint rebuilds a vend refusal from an allowlist.
import { describe, expect, it } from "vitest";

import { VEND_AUDIT_KEYS, VEND_REFUSED_MESSAGE } from "@/server/credential-broker/vend-audit-keys";
import { scrubSentryEvent } from "@/server/sentry-scrub";

const CANARY = "canary-/repos/acme/secret-path";
const seeded = () => ({
  event_id: "e".repeat(32),
  timestamp: 1,
  platform: "node",
  level: "warning",
  environment: "test",
  release: "web-platform@0+0",
  message: VEND_REFUSED_MESSAGE,
  transaction: `GET ${CANARY}`,
  server_name: CANARY,
  user: { id: CANARY, email: "canary@example.test" },
  request: { url: `https://x.test${CANARY}`, headers: { cookie: CANARY }, data: CANARY },
  contexts: { trace: { data: CANARY }, workspace_context: { workspaceId: CANARY } },
  breadcrumbs: [{ message: CANARY }],
  fingerprint: [CANARY],
  exception: { values: [{ type: "Error", value: CANARY }] },
  logentry: { message: CANARY },
  tags: { reason: "flag-off", subreason: "off", workspace_id: CANARY, transaction: CANARY },
  extra: { reason: "flag-off", outcome: "refused", host: "github.com", session: "s", path: CANARY, workspaceId: CANARY },
});

describe("scrubSentryEvent on a credential-vend refusal", () => {
  it("keeps only the allowlist: no user, request, contexts, breadcrumb or foreign tag survives", () => {
    const input = seeded();
    expect(JSON.stringify(input)).toContain("canary");
    const out = scrubSentryEvent(input) as Record<string, unknown>;
    expect(JSON.stringify(out)).not.toContain("canary");
    expect(out).toEqual({
      event_id: "e".repeat(32), timestamp: 1, platform: "node", level: "warning", environment: "test", release: "web-platform@0+0",
      message: VEND_REFUSED_MESSAGE,
      tags: { reason: "flag-off", subreason: "off" },
      extra: { reason: "flag-off", outcome: "refused", host: "github.com", session: "s" },
    });
    for (const k of Object.keys(out.extra as object)) expect(VEND_AUDIT_KEYS).toContain(k);
  });

  it("an event with no tags or extra is still rebuilt", () => {
    expect(scrubSentryEvent({ message: VEND_REFUSED_MESSAGE, user: { id: CANARY } })).toEqual({ message: VEND_REFUSED_MESSAGE, tags: {}, extra: {} });
  });

  it("every other event is left to the ordinary scrub", () => {
    const other = { message: `${VEND_REFUSED_MESSAGE}!`, contexts: { a: { b: "kept" } } };
    expect(scrubSentryEvent(other)).toEqual(other);
    expect(scrubSentryEvent({ extra: { userId: null } })).toBeDefined();
  });
});
