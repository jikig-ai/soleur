// #11637, deepen amendment 4: the beforeSend chokepoint rebuilds a vend refusal from an allowlist.
import { describe, expect, it } from "vitest";

import { VEND_AUDIT_KEYS, VEND_REFUSED_MESSAGE } from "@/server/credential-broker/vend-audit-keys";
import { scrubSentryEvent } from "@/server/sentry-scrub";

const CANARY = "canary-/repos/acme/secret-path";
const UUID = "00000000-0000-4000-8000-000000000009";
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
  sdk: { name: CANARY },
  modules: { [CANARY]: "1" },
  spans: [{ description: CANARY }],
  tags: { reason: "flag-off", subreason: "off", session: UUID, workspace_id: CANARY, transaction: CANARY },
  extra: { reason: "flag-off", outcome: "refused", host: "github.com", session: UUID, path: CANARY, workspaceId: CANARY },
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
      extra: { reason: "flag-off", outcome: "refused", host: "github.com", session: UUID },
      // CTO G9: rebuilt from the validated tags, never carried over (the seeded fingerprint is a canary).
      fingerprint: ["credential-vend-refused", "flag-off", "off"],
    });
    for (const k of Object.keys(out.extra as object)) expect(VEND_AUDIT_KEYS).toContain(k);
  });

  it("values are judged, not only keys: the emitter's own validator runs again", () => {
    const token = `ghs_${"a".repeat(36)}`;
    const out = scrubSentryEvent({
      ...seeded(),
      tags: { reason: CANARY, subreason: CANARY },
      extra: { session: { path: CANARY }, request_id: token, host: `/repos/${CANARY}?x=1`, method: CANARY, approval_id: UUID, action_sha256: "ab".repeat(6) },
    }) as Record<string, unknown>;
    expect(JSON.stringify(out)).not.toMatch(/canary|ghs_/);
    expect(out.tags).toEqual({ reason: "internal", subreason: "unknown" });
    expect(out.fingerprint).toEqual(["credential-vend-refused", "internal", "unknown"]);
    expect(out.extra).toEqual({ host: "other", method: "other", approval_id: UUID, action_sha256: "ab".repeat(6) });
  });

  it("an interceptor refusal (PR-3b1) keeps its reason, subreason, source and class through the rebuild", () => {
    const out = scrubSentryEvent({
      ...seeded(),
      tags: { reason: "session-restart-required", subreason: "flag-off", workspace_id: CANARY },
      extra: { reason: "session-restart-required", subreason: "flag-off", source: "intercept", class: "push-discovery", outcome: "refused", path: CANARY },
    }) as Record<string, unknown>;
    expect(JSON.stringify(out)).not.toContain("canary");
    expect(out.tags).toEqual({ reason: "session-restart-required", subreason: "flag-off" });
    expect(out.extra).toEqual({ reason: "session-restart-required", subreason: "flag-off", source: "intercept", class: "push-discovery", outcome: "refused" });
  });

  it("an event with no tags or extra is still rebuilt", () => {
    expect(scrubSentryEvent({ message: VEND_REFUSED_MESSAGE, user: { id: CANARY } })).toEqual({ message: VEND_REFUSED_MESSAGE, tags: {}, extra: {} });
  });

  it("a reason without a subreason fingerprints as `none`, as the emitter does (CTO G9)", () => {
    const out = scrubSentryEvent({ ...seeded(), tags: { reason: "approval-unavailable" } }) as Record<string, unknown>;
    expect(out.fingerprint).toEqual(["credential-vend-refused", "approval-unavailable", "none"]);
  });

  it("every other event is left to the ordinary scrub", () => {
    const other = { message: `${VEND_REFUSED_MESSAGE}!`, contexts: { a: { b: "kept" } } };
    expect(scrubSentryEvent(other)).toEqual(other);
    expect(scrubSentryEvent({ extra: { userId: null } })).toBeDefined();
  });
});
