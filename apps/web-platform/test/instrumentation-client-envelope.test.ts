// @vitest-environment happy-dom
//
// #14616 Guard 2, the visitor: what leaves the browser when someone uses the app.
// See test/helpers/sentry-envelope-harness.ts for why this reads whole envelopes.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  eventsOf,
  flushed,
  hidePage,
  loadPage,
  recorder,
  setProperty,
  stubFetch,
  SHA,
  VERSION,
  type FetchCall,
} from "./helpers/sentry-envelope-harness";

vi.mock("@sentry/nextjs", async () =>
  (await import("./helpers/sentry-envelope-harness")).recordingSdk(),
);

// One distinct value for each kind of data that must never leave (conditions C1 to C8). All synthesized.
const JWT = "eyJhbGciOiJub25lIn0.eyJzdWIiOiJzeW50aGV0aWMifQ.c3ludGhlc2l6ZWQ"; // gitleaks:allow issue:#14616 synthesized fixture
const UUID = "0f3b7a52-1c2d-4e5f-8a9b-0c1d2e3f4a5b";
const PLANTED = {
  jwt: JWT,
  email: "jane.canary@example.com",
  unicodeEmail: "josé.canary@example.com",
  encodedEmail: "enc.canary%40example.com",
  query: "querycanary",
  hash: "hashcanary",
  invite: "invitecanaryAbC123",
  share: "sharecanaryAbC123",
  uuid: UUID,
  document: "Jane Doe? doccanary letter.md",
  legal: "legalcanary-terms",
  label: "labelcanary",
  consoleText: "consolecanary",
  chat: "chatcanary",
  assistant: "assistantcanary",
  fileName: "filecanary.pdf",
  account: "accountcanary",
} as const;
// What to look for: the telling part of each value, so that a partly cut value is still found.
const NEEDLES = [
  "eyJ", "canary", "Jane", "Doe", "josé", "%40", UUID, UUID.slice(0, 13),
];

const PAGE = `https://app.soleur.ai/invite/${PLANTED.invite}?code=${PLANTED.query}#t=${PLANTED.hash}`;
/** Every forbidden value in one string. The document path comes last: it takes the rest of the line. */
const MIXED = [
  PLANTED.jwt,
  PLANTED.email,
  `<${PLANTED.unicodeEmail}>`,
  PLANTED.encodedEmail,
  `https://app.soleur.ai/shared/${PLANTED.share}?q=${PLANTED.query}#${PLANTED.hash}`,
  `/api/kb/share/${PLANTED.share}`,
  `/invite/${PLANTED.invite}`,
  `https://app.soleur.ai/chat?code=${PLANTED.query}`,
  `/api/search?q=${PLANTED.query}#${PLANTED.hash}`,
  `/workspaces/${PLANTED.uuid}/x`,
  `/dashboard/approvals/legal/${PLANTED.legal}`,
].join(" ") + `\nGET /api/kb/content/legal/${PLANTED.document}`;

function expectClean(raw: string): void {
  for (const needle of NEEDLES) expect(raw).not.toContain(needle);
}

let fetches: FetchCall[];

beforeEach(() => {
  recorder.initError = null;
  fetches = stubFetch();
  setProperty(document, "referrer", "");
  document.head.innerHTML = "";
  document.body.innerHTML = "";
  vi.spyOn(console, "error").mockImplementation(() => {});
});

afterEach(() => {
  vi.restoreAllMocks();
});

describe("an ordinary report arrives", () => {
  it("sends exactly one event, with its message, frames and release, and nothing else", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    sdk.captureException(new Error("plain failure"));
    const sent = await flushed(sdk);

    expect(sent.map((i) => i.type)).toEqual(["event"]);
    const event = sent[0].payload;
    expect(event.exception.values[0].value).toBe("plain failure");
    expect(event.exception.values[0].stacktrace.frames.length).toBeGreaterThan(0);
    expect(event.release).toBe(`web-platform@${VERSION}+${SHA}`);
    expect(event.environment).toBe("production");
    expect(event.request.url).toBe("https://app.soleur.ai/dashboard");
    expect(event.sdk.settings.infer_ip).toBe("never");
    expect(event.contexts?.culture).toBeUndefined();
    expect(event.contexts?.trace?.data).toBeUndefined();
  });

  it("sends nothing on a visit without an error, and adds no trace header", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    await fetch("/api/dashboard/today");
    history.pushState({}, "", "/dashboard/chat");
    await hidePage();
    expect(await flushed(sdk)).toEqual([]);
    expect(fetches).toHaveLength(1);
    expect(fetches[0].headers.has("sentry-trace")).toBe(false);
    expect(fetches[0].headers.has("baggage")).toBe(false);
  });

  it("does not arm tracing by a rate of any value", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    const options = sdk.getClient()!.getOptions();
    expect("tracesSampleRate" in options && options.tracesSampleRate !== undefined).toBe(false);
    expect("tracesSampler" in options && options.tracesSampler !== undefined).toBe(false);
  });

  it("sends nothing outside production", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard", { NODE_ENV: "development" });
    sdk.captureException(new Error("local failure"));
    expect(await flushed(sdk)).toEqual([]);
  });
});

describe("no forbidden value leaves", () => {
  it("cleans every place in an event that can hold a string", async () => {
    setProperty(document, "referrer", `https://app.soleur.ai/shared/${PLANTED.share}?q=${PLANTED.query}`);
    const sdk = await loadPage(PAGE);
    sdk.setUser({ id: PLANTED.account, email: PLANTED.email, username: PLANTED.account, ip_address: "192.0.2.1" });
    sdk.setTag("route", MIXED);
    sdk.setTag("feature", "kept");
    sdk.setContext("custom", { text: MIXED, inner: { list: [MIXED], fileName: "kept-key", filename: PLANTED.fileName } });
    sdk.addBreadcrumb({ category: "app", message: MIXED, data: { note: MIXED, inner: { href: MIXED } } });
    sdk.addBreadcrumb({
      category: "ws",
      message: "frame after the page was left",
      data: { rawPrefix: PLANTED.chat, rawType: `${"t".repeat(64)}${PLANTED.chat}`, FILE_NAME: PLANTED.fileName },
    });

    const error = new Error(MIXED, { cause: new Error(MIXED) });
    sdk.captureException(error, {
      extra: {
        text: MIXED,
        inner: { text: MIXED, list: [MIXED], deep: { shape: PLANTED.assistant, newValue: PLANTED.assistant } },
        shape: PLANTED.assistant,
        filename: PLANTED.fileName,
        file_name: PLANTED.fileName,
        userId: PLANTED.account,
        [`key ${PLANTED.email}`]: 1,
        arguments: [PLANTED.label],
        __serialized__: { target: PLANTED.label },
      },
    });
    const sent = await flushed(sdk);

    expect(sent.map((i) => i.type)).toEqual(["event"]);
    expectClean(sent[0].raw);
    const event = sent[0].payload;
    expect(event.exception.values).toHaveLength(2);
    expect(event.request.url).toBe("https://app.soleur.ai/invite/<token>");
    expect(event.request.headers.Referer).toBe("https://app.soleur.ai/shared/<token>");
    expect(event.breadcrumbs).toHaveLength(2);
    expect(event.breadcrumbs[1].data.rawType).toBe("t".repeat(64));
  });

  it("cleans a message event, and the trail the SDK records by itself", async () => {
    const sdk = await loadPage(PAGE);
    console.log(PLANTED.consoleText);
    await fetch(`/api/kb/file/legal/${PLANTED.document}`);
    await fetch(`/api/search?q=${PLANTED.query} Jane Doe#${PLANTED.hash}`);
    await fetch(`/api/legal-acceptance/${PLANTED.legal}`);
    history.pushState({}, "", `/shared/${PLANTED.share}?q=${PLANTED.query}`);
    history.pushState({}, "", `/workspaces/${PLANTED.uuid}`);
    document.body.innerHTML = `<button aria-label="${PLANTED.label} ${PLANTED.email}" title="${PLANTED.label}">x</button>`;
    document.querySelector("button")!.click();
    sdk.captureMessage(MIXED);
    const sent = await flushed(sdk);

    expect(sent.map((i) => i.type)).toEqual(["event"]);
    expectClean(sent[0].raw);
    const crumbs = sent[0].payload.breadcrumbs as Array<{ category: string; message?: string }>;
    // The trail must be there, or the absence of the planted values proves nothing.
    expect(crumbs.map((c) => c.category)).toEqual([
      "fetch", "fetch", "fetch", "navigation", "navigation", "ui.click",
    ]);
    expect(crumbs[5].message).toBe("button");
  });

  it("cleans a frame that points at a page, and leaves built files alone", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    const built = "app:///_next/static/chunks/app/dashboard/kb/node_modules_%40sentry_core-1a2b.js";
    const library = "app:///node_modules/@sentry/core/build/index.js";
    sdk.getClient()!.addEventProcessor((event) => {
      event.exception!.values![0].stacktrace!.frames = [
        { filename: `app:///dashboard/kb/${PLANTED.document}`, function: "inline", lineno: 1 },
        { filename: built, function: "a", lineno: 1 },
        { filename: library, function: "b", lineno: 1 },
      ];
      event.debug_meta = { images: [{ type: "sourcemap", code_file: built, debug_id: UUID }] };
      return event;
    });
    sdk.captureException(new Error("Minified React error #418; see react.dev"));
    const [{ payload }] = await flushed(sdk);

    const frames = payload.exception.values[0].stacktrace.frames;
    expect(frames[0].filename).toBe("app:///dashboard/kb/<path>");
    expect(frames[1].filename).toBe(built);
    expect(payload.debug_meta.images[0].code_file).toBe(built);
    expect(payload.debug_meta.images[0].debug_id).toBe(UUID);
    expect(frames[2].filename).toBe(library);
    expect(payload.exception.values[0].value).toBe("Minified React error #418; see react.dev");
  });

  it("drops the text that a JSON error quotes, and element labels", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    let quoted = "";
    try {
      JSON.parse(`${PLANTED.chat} says "hello"`);
    } catch (error) {
      quoted = (error as Error).message;
    }
    expect(quoted).toContain("is not valid JSON");
    sdk.captureMessage(quoted);
    sdk.captureMessage(`bad target [HTMLElement: button[aria-label="${PLANTED.label}"]]`);
    const events = eventsOf(await flushed(sdk));
    expect(events).toHaveLength(2);
    for (const { raw } of events) expectClean(raw);
    expect(events[1].payload.message).toBe("bad target [HTMLElement]");
  });

  it("keeps a conversation id, and only as a whole value under that name", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    sdk.captureMessage("chat failed", {
      extra: { conversationId: UUID, inner: { conversationId: UUID }, other: UUID },
    });
    sdk.captureMessage("chat failed again", { extra: { conversationId: `x ${UUID}` } });
    const events = eventsOf(await flushed(sdk));
    expect(events[0].payload.extra).toEqual({
      conversationId: UUID,
      inner: { conversationId: UUID },
      other: "<uuid>",
    });
    expect(events[1].payload.extra.conversationId).toBe("x <uuid>");
  });

  it("does not send the labels of an element whose listener throws", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    const target = new EventTarget();
    target.addEventListener("poke", () => {
      throw new Error("listener failed");
    });
    const button = document.createElement("button");
    button.setAttribute("aria-label", PLANTED.label);
    const event = new CustomEvent("poke", { detail: button });
    const swallow = (e: Event) => e.preventDefault();
    window.addEventListener("error", swallow);
    try {
      target.dispatchEvent(event);
    } catch {
      // happy-dom may rethrow; the SDK has captured the error by then.
    }
    window.removeEventListener("error", swallow);
    sdk.captureException(new Error("direct"), {
      extra: { arguments: [{ target: `button[aria-label="${PLANTED.label}"]` }] },
    });
    const events = eventsOf(await flushed(sdk));
    expect(events.length).toBeGreaterThan(0);
    for (const { raw, payload } of events) {
      expectClean(raw);
      expect(payload.extra?.arguments).toBeUndefined();
    }
  });

  it("leaves the caller's own breadcrumb data untouched", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    const data = { "ui.component_name": "Badge", url: "/a?b=c" };
    sdk.addBreadcrumb({ category: "ui.click", message: PLANTED.label, data });
    expect(data).toEqual({ "ui.component_name": "Badge", url: "/a?b=c" });
    sdk.captureMessage("after");
    const [{ payload }] = await flushed(sdk);
    expect(payload.breadcrumbs[0].message).toBe("element");
    expect(JSON.stringify(payload.breadcrumbs)).not.toContain("Badge");
  });
});

describe("a failure in the clean-up itself", () => {
  it("drops the event instead of sending it raw", async () => {
    const sdk = await loadPage(PAGE);
    const odd = {
      get broken(): string {
        throw new Error(PLANTED.chat);
      },
    };
    sdk.captureException(new Error(MIXED), (scope) => {
      scope.addEventProcessor((event) => ({ ...event, tags: { odd: odd as unknown as string } }));
      return scope;
    });
    expect(await flushed(sdk)).toEqual([]);
    expect(console.error).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(vi.mocked(console.error).mock.calls)).not.toContain("canary");
  });

  it("strips the SDK's own report about an internal error", async () => {
    setProperty(document, "referrer", `https://app.soleur.ai/shared/${PLANTED.share}`);
    const sdk = await loadPage(PAGE);
    let thrown = false;
    sdk.getClient()!.addEventProcessor((event) => {
      if (thrown) return event;
      thrown = true;
      throw new Error(MIXED);
    });
    sdk.captureException(new Error("first"));
    const events = eventsOf(await flushed(sdk));
    expect(events).toHaveLength(1);
    expectClean(events[0].raw);
    for (const field of ["request", "transaction", "breadcrumbs", "extra", "contexts", "tags"]) {
      expect(events[0].payload[field]).toBeUndefined();
    }
  });

  it("ends, with at most one internal report, when that report cannot be edited", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    let calls = 0;
    sdk.getClient()!.addEventProcessor((event) => {
      calls += 1;
      if (calls === 1) throw new Error("processor failed");
      Object.defineProperty(event, "message", {
        configurable: false,
        get: () => undefined,
        set: () => {
          throw new Error("cannot be set");
        },
      });
      return event;
    });
    sdk.captureException(new Error("first"));
    expect(eventsOf(await flushed(sdk)).length).toBeLessThanOrEqual(1);
    expect(calls).toBeLessThanOrEqual(2);
  });

  it("does not stop the page when the SDK cannot start", async () => {
    recorder.initError = new Error("init failed");
    await expect(loadPage("https://app.soleur.ai/dashboard")).resolves.toBeDefined();
    expect(console.error).toHaveBeenCalledTimes(1);
  });

  it("starts without tracing when storage is blocked", async () => {
    const original = Object.getOwnPropertyDescriptor(globalThis, "sessionStorage");
    Object.defineProperty(globalThis, "sessionStorage", {
      configurable: true,
      get() {
        throw new Error("SecurityError");
      },
    });
    try {
      const sdk = await loadPage("https://app.soleur.ai/dashboard");
      expect(sdk.getClient()!.getIntegrationByName("BrowserTracing")).toBeUndefined();
      sdk.captureMessage("still reports");
      expect(eventsOf(await flushed(sdk))).toHaveLength(1);
    } finally {
      if (original) Object.defineProperty(globalThis, "sessionStorage", original);
    }
  });
});

describe("the caps", () => {
  const texts = (items: ReturnType<typeof eventsOf>) =>
    items.map((i) => i.payload.message ?? i.payload.exception.values.at(-1).value);

  it("sends 5 of each repeated report, counts text without its ids, and reports no drop", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    for (let i = 0; i < 10; i++) {
      sdk.captureException(new Error(`badge failed for ${UUID.slice(0, -2)}${10 + i}`));
      sdk.captureMessage("poll failed");
    }
    const sent = await flushed(sdk);
    expect(texts(sent).filter((t) => t.startsWith("badge"))).toHaveLength(5);
    expect(texts(sent).filter((t) => t === "poll failed")).toHaveLength(5);

    // The same text from another feature is another report. (An exception: the SDK's own `Dedupe` drops
    // a message that repeats the one before it.)
    sdk.captureException(new Error("poll failed"), { tags: { feature: "approval", op: "decide" } });
    expect(texts(await flushed(sdk))).toHaveLength(11);

    await hidePage();
    expect((await flushed(sdk)).map((i) => i.type)).toEqual(Array(11).fill("event"));
  });

  it("sends 50 events in one page load, and does not count what it dropped", async () => {
    const sdk = await loadPage("https://app.soleur.ai/dashboard");
    // One at a time: the SDK itself refuses more than 64 events that are still being processed.
    for (let i = 0; i < 100; i++) {
      sdk.captureMessage(i % 2 ? "the same" : "the same too");
      await sdk.flush(2000);
    }
    for (let i = 0; i < 60; i++) sdk.captureMessage(`different ${i}`);
    const sent = texts(await flushed(sdk));
    expect(sent).toHaveLength(50);
    expect(sent.filter((t) => t === "the same")).toHaveLength(5);
    expect(sent.at(-1)).toBe("different 39");
  });
});
