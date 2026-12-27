import { describe, expect, it, vi } from "vitest";
import {
  OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
  OPENCODE_BROKER_PLACEHOLDER,
} from "../server/opencode-broker-contract";
import {
  createOpencodeBrokerPlugin,
  type OpencodeHttpRequestEvent,
  type OpencodeModelRequestEvent,
  type OpencodeRetryEvent,
} from "../server/opencode-broker-plugin";

describe("opencode-broker-plugin (W08 / ARCH-01 native hooks)", () => {
  const PINNED_BASE_URL = "https://openrouter.ai/api/v1";
  const PINNED_MODEL = "openrouter/deepseek/deepseek-v4.1-flash";

  it("session.model.request refuses provider/model/baseURL/header substitution and non-placeholder keys", () => {
    const plugin = createOpencodeBrokerPlugin({
      pinnedProviderId: OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
      pinnedModelId: PINNED_MODEL,
      pinnedBaseUrl: PINNED_BASE_URL,
      forwardToBroker: vi.fn(),
    });

    const valid: OpencodeModelRequestEvent = {
      providerId: OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
      modelId: PINNED_MODEL,
      baseUrl: PINNED_BASE_URL,
      transport: "http",
      apiKey: OPENCODE_BROKER_PLACEHOLDER,
    };
    expect(() => plugin.hooks["session.model.request"](valid)).not.toThrow();

    // Canonical openrouter or substituted model or real sk-or key or websocket transport all fail closed
    expect(() =>
      plugin.hooks["session.model.request"]({ ...valid, providerId: "openrouter" }),
    ).toThrow(/provider_substitution_denied/);
    expect(() =>
      plugin.hooks["session.model.request"]({ ...valid, modelId: "openrouter/other/model" }),
    ).toThrow(/model_substitution_denied/);
    expect(() =>
      plugin.hooks["session.model.request"]({ ...valid, baseUrl: "https://evil.example/v1" }),
    ).toThrow(/baseurl_substitution_denied/);
    expect(() =>
      plugin.hooks["session.model.request"]({ ...valid, transport: "websocket" }),
    ).toThrow(/websocket_transport_denied/);
    expect(() =>
      plugin.hooks["session.model.request"]({ ...valid, apiKey: "sk-or-v1-real-key" }),
    ).toThrow(/non_placeholder_key_denied/);
  });

  it("session.http.request assigns broker streaming Response to event.response so handler(sent) is never called", async () => {
    const brokerResponse = new Response("data: ok\n\n", {
      status: 200,
      headers: { "content-type": "text/event-stream" },
    });
    const forwardToBroker = vi.fn(async () => brokerResponse);
    const plugin = createOpencodeBrokerPlugin({
      pinnedProviderId: OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
      pinnedModelId: PINNED_MODEL,
      pinnedBaseUrl: PINNED_BASE_URL,
      forwardToBroker,
    });

    const event: OpencodeHttpRequestEvent = {
      method: "POST",
      url: `${PINNED_BASE_URL}/chat/completions`,
      headers: { authorization: `Bearer ${OPENCODE_BROKER_PLACEHOLDER}` },
      body: JSON.stringify({ model: PINNED_MODEL }),
      response: undefined,
    };

    await plugin.hooks["session.http.request"](event);
    expect(forwardToBroker).toHaveBeenCalledTimes(1);
    expect(event.response).toBe(brokerResponse);

    // Provider catalog/refresh GET or unapproved path must be denied fail-closed
    const catalogEvent: OpencodeHttpRequestEvent = {
      method: "GET",
      url: `${PINNED_BASE_URL}/models`,
      headers: {},
      body: undefined,
      response: undefined,
    };
    await expect(plugin.hooks["session.http.request"](catalogEvent)).rejects.toThrow(
      /egress_path_denied/,
    );

    // Query string, fragment, and userinfo smuggling must be denied fail-closed
    for (const badUrl of [
      `${PINNED_BASE_URL}/chat/completions?foo=bar`,
      `${PINNED_BASE_URL}/chat/completions#frag`,
      "https://user:pass@openrouter.ai/api/v1/chat/completions",
    ]) {
      await expect(
        plugin.hooks["session.http.request"]({
          method: "POST",
          url: badUrl,
          headers: { authorization: `Bearer ${OPENCODE_BROKER_PLACEHOLDER}` },
          body: JSON.stringify({ model: PINNED_MODEL }),
          response: undefined,
        }),
      ).rejects.toThrow(/egress_path_denied|baseurl_substitution_denied/);
    }
  });

  it("session.retry unconditionally returns { retry: false } (zero automatic upstream retries)", () => {
    const plugin = createOpencodeBrokerPlugin({
      pinnedProviderId: OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
      pinnedModelId: PINNED_MODEL,
      pinnedBaseUrl: PINNED_BASE_URL,
      forwardToBroker: vi.fn(),
    });
    const retryEvent: OpencodeRetryEvent = { attempt: 2, statusCode: 429 };
    expect(plugin.hooks["session.retry"](retryEvent)).toEqual({
      decision: { retry: false },
    });
  });
});
