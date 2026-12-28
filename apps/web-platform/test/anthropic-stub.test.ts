import { afterEach, describe, expect, it } from "vitest";

import { startAnthropicStub, type AnthropicStub, type AnthropicStubOptions } from "./helpers/anthropic-stub";

let stub: AnthropicStub | undefined;
afterEach(async () => {
  await stub?.close();
  stub = undefined;
});

async function start(opts?: AnthropicStubOptions) {
  stub = await startAnthropicStub("true", opts);
  const base = `http://127.0.0.1:${stub.port}`;
  const post = (body: unknown, path = "/v1/messages?beta=true") =>
    fetch(base + path, { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body) });
  return { stub, base, post };
}

describe("anthropic stub: what it records", () => {
  it("records method, path and parsed body of every request, in order", async () => {
    const s = await start();
    await (await s.post({ model: "claude-opus-5-5", max_tokens: 128000 })).text();
    await (await fetch(`${s.base}/api/hello`)).text();
    await (await s.post("not json")).text();
    expect(s.stub.recorded()).toEqual([
      { method: "POST", path: "/v1/messages?beta=true", body: { model: "claude-opus-5-5", max_tokens: 128000 } },
      { method: "GET", path: "/api/hello", body: undefined },
      { method: "POST", path: "/v1/messages?beta=true", body: undefined },
    ]);
    expect(s.stub.requests()).toBe(3);
  });
});

describe("anthropic stub: the token usage it reports", () => {
  it("reports 5 in and 5 out unless told otherwise", async () => {
    const s = await start();
    expect((await (await s.post({})).json()).usage).toEqual({ input_tokens: 5, output_tokens: 5 });
  });

  it("reports a fixed usage, streamed and not", async () => {
    const usage = { input_tokens: 7, output_tokens: 11, cache_read_input_tokens: 13 };
    const s = await start({ usage });
    expect((await (await s.post({})).json()).usage).toEqual(usage);
    const events = (await (await s.post({ stream: true })).text())
      .split("\n")
      .filter((l) => l.startsWith("data: "))
      .map((l) => JSON.parse(l.slice(6)));
    expect(events.find((e) => e.type === "message_start").message.usage).toEqual({ ...usage, output_tokens: 1 });
    expect(events.find((e) => e.type === "message_delta").usage).toEqual({ output_tokens: 11 });
  });

  it("can grow the usage from request to request, and sees the body it answers", async () => {
    const s = await start({
      usage: (n, body) => ({ input_tokens: body?.model === "big" ? 1000 * n : 1, output_tokens: 2 }),
    });
    const seen: number[] = [];
    for (const model of ["big", "small", "big"]) seen.push((await (await s.post({ model })).json()).usage.input_tokens);
    expect(seen).toEqual([1000, 1, 3000]);
  });
});
