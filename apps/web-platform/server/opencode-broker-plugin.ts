import {
  OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
  OPENCODE_BROKER_PLACEHOLDER,
  type OpencodeBrokerErrorCode,
} from "./opencode-broker-contract";

/**
 * Self-contained structural TypeScript hook definitions for OpenCode v2.5.1
 * native plugin execution (`TS M4` / `ARCH-01`).
 *
 * Zero imports of `byok.ts`, Supabase, Sentry, Next.js, or application runtime
 * modules: compiled into `/usr/local/share/soleur/opencode-broker-plugin.mjs`
 * with a pinned `.sha256` digest verified before launch.
 */
export interface OpencodeModelRequestEvent {
  readonly providerId: string;
  readonly modelId: string;
  readonly baseUrl: string;
  readonly transport: "http" | "websocket" | (string & {});
  readonly apiKey: string;
}

export interface OpencodeHttpRequestEvent {
  readonly method: string;
  readonly url: string;
  readonly headers: Readonly<Record<string, string>>;
  readonly body: string | Uint8Array | undefined;
  response?: Response;
}

export interface OpencodeRetryEvent {
  readonly attempt: number;
  readonly statusCode?: number;
}

export interface OpencodeRetryDecision {
  readonly decision: { readonly retry: false };
}

export interface OpencodeBrokerPluginOptions {
  readonly pinnedProviderId: string;
  readonly pinnedModelId: string;
  readonly pinnedBaseUrl: string;
  readonly forwardToBroker: (event: OpencodeHttpRequestEvent) => Promise<Response>;
}

const ALLOWED_INFERENCE_PATHS = new Set<string>([
  "/api/v1/chat/completions",
  "/v1/chat/completions",
]);

function pluginError(code: OpencodeBrokerErrorCode, message: string): Error {
  return Object.assign(new Error(`${code}: ${message}`), { code });
}

export function createOpencodeBrokerPlugin(opts: OpencodeBrokerPluginOptions) {
  const pinnedBase = new URL(opts.pinnedBaseUrl);

  return {
    name: "soleur-opencode-broker-plugin",
    hooks: {
      "session.model.request"(event: OpencodeModelRequestEvent): void {
        if (
          event.providerId !== opts.pinnedProviderId ||
          event.providerId !== OPENCODE_BROKER_CUSTOM_PROVIDER_ID
        ) {
          throw pluginError(
            "provider_substitution_denied",
            `Provider '${event.providerId}' does not match pinned '${OPENCODE_BROKER_CUSTOM_PROVIDER_ID}'`,
          );
        }
        if (event.modelId !== opts.pinnedModelId) {
          throw pluginError(
            "model_substitution_denied",
            `Model '${event.modelId}' does not match pinned '${opts.pinnedModelId}'`,
          );
        }
        if (event.baseUrl !== opts.pinnedBaseUrl) {
          throw pluginError(
            "baseurl_substitution_denied",
            "Base URL does not match pinned route",
          );
        }
        if (event.transport !== "http") {
          throw pluginError(
            "websocket_transport_denied",
            `Transport '${event.transport}' is denied; only http via broker UDS is permitted`,
          );
        }
        if (event.apiKey !== OPENCODE_BROKER_PLACEHOLDER) {
          throw pluginError(
            "non_placeholder_key_denied",
            "Only soleur-broker-placeholder-v1 may appear in OpenCode config/runtime",
          );
        }
      },

      async "session.http.request"(
        event: OpencodeHttpRequestEvent,
      ): Promise<void> {
        let parsedUrl: URL;
        try {
          parsedUrl = new URL(event.url);
        } catch {
          throw pluginError("egress_path_denied", "Malformed request URL");
        }
        if (
          parsedUrl.origin !== pinnedBase.origin ||
          parsedUrl.search !== "" ||
          parsedUrl.hash !== "" ||
          parsedUrl.username !== "" ||
          parsedUrl.password !== "" ||
          event.method.toUpperCase() !== "POST" ||
          !ALLOWED_INFERENCE_PATHS.has(parsedUrl.pathname)
        ) {
          throw pluginError(
            "egress_path_denied",
            `Denied HTTP ${event.method} ${parsedUrl.pathname} (catalog/refresh/arbitrary egress forbidden)`,
          );
        }
        // Assign broker's streaming Response directly to event.response so
        // OpenCode's native handler(sent) never performs direct network I/O.
        event.response = await opts.forwardToBroker(event);
      },

      "session.retry"(_event: OpencodeRetryEvent): OpencodeRetryDecision {
        return { decision: { retry: false } };
      },
    },
  };
}
