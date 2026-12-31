// #15006 (Q7, R19): the one event of a copy that was brought up to the saved work, as the real Sentry SDK would send it. It names
// the host and the duration and nothing else, although the scope it is sent from belongs to a request of a user.
import * as Sentry from "@sentry/nextjs";
import { beforeAll, beforeEach, expect, it, vi } from "vitest";

const host = vi.hoisted(() => ({ resolveHostId: vi.fn(() => "web-2") }));
vi.mock("@/server/host-identity", () => host);
vi.mock("@/server/logger", async (original) => {
  const quiet = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn(), child: () => quiet };
  return { ...(await original<typeof import("@/server/logger")>()), default: quiet, createChildLogger: () => quiet };
});

import { reportCopyForwarded } from "@/server/git-data-availability";

/** Each event as it goes over the wire: the envelope's own header (it carries the sampling context) and the event. */
const sent: Array<{ header: unknown; event: Sentry.ErrorEvent }> = [];
beforeAll(() => {
  Sentry.init({
    dsn: "https://public@example.invalid/1",
    defaultIntegrations: false,
    tracesSampleRate: 0,
    transport: () => ({
      send: async (envelope: unknown) => {
        const [header, items] = envelope as [unknown, Array<[{ type: string }, unknown]>];
        for (const [item, payload] of items) {
          if (item.type === "event") sent.push(JSON.parse(JSON.stringify({ header, event: payload })));
        }
        return {};
      },
      flush: async () => true,
    }),
  });
});
beforeEach(() => {
  sent.length = 0;
});

async function sendFromARequest(): Promise<(typeof sent)[number]> {
  await Sentry.withIsolationScope(async (isolation) => {
    isolation.setUser({ id: "a-user-id" });
    isolation.addBreadcrumb({ message: "a-breadcrumb" });
    isolation.setSDKProcessingMetadata({ normalizedRequest: { url: "https://app.example/a-request" } });
    isolation.setTransactionName("a-transaction");
    Sentry.getCurrentScope().setTag("a_tag", "x").setExtra("an_extra", "x").setUser({ id: "a-user-id" });
    reportCopyForwarded(1234.6);
    Sentry.captureMessage("control");
    await Sentry.flush(2_000);
  });
  // The control shows that the scope did carry them.
  const control = sent.find(({ event }) => event.message === "control")?.event;
  expect([control?.user?.id, control?.breadcrumbs?.[0]?.message, control?.tags?.a_tag]).toEqual(["a-user-id", "a-breadcrumb", "x"]);
  const others = sent.filter(({ event }) => event.message !== "control");
  expect(others).toHaveLength(1);
  return others[0];
}

it("carries the host and the duration, and nothing of the user, the request or the session", async () => {
  const { header, event } = await sendFromARequest();
  expect(event.level).toBe("info");
  expect(event.tags).toEqual({ feature: "store-catch-up", op: "forwarded", host: "web-2" });
  expect(event.extra).toEqual({ duration_ms: 1235, err: null }); // `err: null`: the helper adds it when there is no error
  expect([event.user, event.request, event.transaction, event.breadcrumbs ?? []]).toEqual([undefined, undefined, undefined, []]);
  expect(JSON.stringify([header, event])).not.toMatch(/a-user-id|a-breadcrumb|a-request|a-transaction|a_tag|an_extra/);
});

it("a host that has no name does not stop it", async () => {
  host.resolveHostId.mockImplementationOnce(() => {
    throw new Error("no host id");
  });
  expect((await sendFromARequest()).event.tags?.host).toBe("unresolved");
});
