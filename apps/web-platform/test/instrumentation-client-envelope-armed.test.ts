// @vitest-environment happy-dom
//
// #14616 Guard 2, the performance probe: with the marker set, one page load is traced.
//
// This file is also what gives the visitor file its meaning: the same SDK, the same page and the same
// `fetch` DO produce a transaction and a trace header here, so their absence there is a result.
import { expect, it, vi } from "vitest";
import {
  eventsOf,
  flushed,
  hidePage,
  loadPage,
  recorder,
  stubFetch,
} from "./helpers/sentry-envelope-harness";

vi.mock("@sentry/nextjs", async () =>
  (await import("./helpers/sentry-envelope-harness")).recordingSdk(),
);

it("traces the probe's page load although the server said not to sample it", async () => {
  const fetches = stubFetch();
  // The server renders this tag into most pages. `-0` means "not sampled", and the SDK reads it before
  // it reads a rate; only a sampler function overrides it.
  document.head.innerHTML =
    '<meta name="sentry-trace" content="11111111111111111111111111111111-2222222222222222-0">';
  sessionStorage.setItem("soleur.perf-probe", "1");

  const sdk = await loadPage("https://app.soleur.ai/invite/armedcanary?code=armedcanary");
  await fetch("/api/dashboard/today?q=armedcanary");
  expect(fetches[0].headers.get("sentry-trace")).toMatch(/^1{32}-/);
  // The SDK closes the page-load span by itself once the page has been quiet for a while.
  await vi.waitFor(() => expect(recorder.sent).not.toEqual([]), { timeout: 10_000 });
  await hidePage();
  const sent = await flushed(sdk);

  expect(sent.map((i) => i.type)).toEqual(["transaction"]);
  expect(sent[0].payload.contexts.trace.op).toBe("pageload");
  expect(sent[0].payload.contexts.culture).toBeUndefined();
  expect(JSON.stringify(sent[0].payload)).not.toContain("armedcanary");

  // Neither the marker nor anything derived from it goes on an event.
  sdk.captureException(new Error("probe failure"));
  const events = eventsOf(await flushed(sdk));
  expect(events).toHaveLength(1);
  expect(events[0].raw).not.toContain("perf-probe");
});
