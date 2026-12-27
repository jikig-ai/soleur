// #11637, CLO L7: a vend line never becomes a Sentry breadcrumb. The REAL logger and a REAL Sentry client and scope; the
// transport is a capture-only stub. A breadcrumb on a later event would join the vend ids to that event's user and workspace.
import * as Sentry from "@sentry/nextjs";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const sentry = vi.hoisted(() => ({ level: process.env.SENTRY_BREADCRUMB_LEVEL }));
// The logger reads the level at import: `info`, so the vended (info) line is admitted too.
vi.hoisted(() => {
  process.env.SENTRY_BREADCRUMB_LEVEL = "info";
});

import logger from "@/server/logger";
import { emitCredentialVendLine, reportVendRefusal, resetVendRefusalReports } from "@/server/credential-broker/vend-audit";
import { VEND_REFUSED_MESSAGE, VEND_VENDED_MESSAGE } from "@/server/credential-broker/vend-audit-keys";
import { scrubSentryBreadcrumb, scrubSentryEvent } from "@/server/sentry-scrub";

const VEND = "0000beef-0000-4000-8000-00000000beef";
const FIELDS = { session: VEND, request_id: VEND, approval_id: VEND, host: "github.com", source: "decision" } as const;
const events: Sentry.Event[] = [];

beforeAll(() => {
  Sentry.init({
    dsn: "https://public@sentry.invalid/1",
    defaultIntegrations: false,
    transport: () => ({ send: async () => ({}), flush: async () => true }),
    beforeSend: (e) => {
      const out = scrubSentryEvent(e);
      events.push(out);
      return null;
    },
    beforeBreadcrumb: (b) => scrubSentryBreadcrumb(b),
  });
});
afterAll(async () => {
  await Sentry.close(0);
  if (sentry.level === undefined) delete process.env.SENTRY_BREADCRUMB_LEVEL;
  else process.env.SENTRY_BREADCRUMB_LEVEL = sentry.level;
});
beforeEach(() => {
  events.length = 0;
  resetVendRefusalReports();
  Sentry.getIsolationScope().clear();
  Sentry.getCurrentScope().clear();
});

describe("a later, unrelated error after a vend line", () => {
  it.each([
    ["refused", () => reportVendRefusal({ ...FIELDS, reason: "pending" })],
    ["vended", () => emitCredentialVendLine(FIELDS)],
  ])("%s: carries no vend id and no vend breadcrumb; a neighbouring line's breadcrumb is kept", async (_n, emit) => {
    Sentry.getIsolationScope().setUser({ id: "user-synthesized" });
    emit();
    // Info level, like the vended line: the neighbour's breadcrumb proves this level is admitted.
    logger.info({ note: "neighbour" }, "an ordinary warning");
    events.length = 0;
    Sentry.captureException(new Error("later"));
    await Sentry.flush(1000);
    expect(events).toHaveLength(1);
    const text = JSON.stringify(events[0]);
    expect(text).toContain("user-synthesized");
    expect(events[0]?.breadcrumbs?.map((b) => b.message)).toEqual(["an ordinary warning"]);
    expect(text).not.toContain(VEND);
  });

  it("the rule drops exactly the two messages, and keeps a near miss", () => {
    for (const message of [VEND_REFUSED_MESSAGE, VEND_VENDED_MESSAGE]) {
      expect(scrubSentryBreadcrumb({ category: "pino", message, data: FIELDS })).toBeNull();
      expect(scrubSentryBreadcrumb({ category: "pino", message: `${message}!`, data: { note: "kept" } })).toEqual({ category: "pino", message: `${message}!`, data: { note: "kept" } });
    }
    expect(scrubSentryBreadcrumb({ category: "pino" })).toEqual({ category: "pino" });
    expect(scrubSentryBreadcrumb(null)).toBeNull();
  });
});
