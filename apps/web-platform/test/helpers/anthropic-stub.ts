// A scripted stand-in for the Anthropic Messages API, for tests that must drive
// the REAL Agent SDK / CLI through one tool call without a model, a credential
// or the network. EVERY request that carries tools and no tool_result answers
// with one `Bash` tool_use (the stub keeps no state, so keep the command
// side-effect free: `true`); every other request answers with plain text.
// Options (#12585): a listen `host`, a scripted subagent call first
// (`subagentPrompt`) and further commands per later tool turn (`followUps`).
// `recorded()` returns what each request sent, and `usage` sets the token counts
// the answers report.
//
// Point the CLI at it with ANTHROPIC_BASE_URL. The model is out of the
// assertion path (the sharp-edge rule for LLM-mediated security tests): what a
// test observes is the SDK's own behaviour, never the model's compliance.

import http from "node:http";

/** The request fields that tests read. The CLI sends more, and `recorded()` keeps all of it. */
export interface StubRequestBody {
  [key: string]: unknown;
  stream?: boolean;
  model?: string;
  max_tokens?: number;
  tools?: unknown[];
  messages?: unknown;
}

export interface RecordedRequest {
  method: string;
  /** As sent, with its query string. */
  path: string;
  /** undefined when the request had no JSON body. */
  body: StubRequestBody | undefined;
}

export interface StubUsage {
  input_tokens: number;
  output_tokens: number;
  cache_read_input_tokens?: number;
  cache_creation_input_tokens?: number;
}

export interface AnthropicStub {
  port: number;
  requests: () => number;
  /** Every request so far, in the order its body arrived in full. */
  recorded: () => readonly RecordedRequest[];
  close: () => Promise<void>;
}

export interface AnthropicStubOptions {
  /** Listen address (default 127.0.0.1). #12585 arm D binds a non-loopback alias so a proxy hop is observable. */
  host?: string;
  /**
   * #12585 arm G: when set, a tool turn whose `tools` offer a subagent tool (`Task` or `Agent`) answers with ONE call to
   * that tool carrying this prompt; the subagent's own tool turn (no subagent tool on offer) then gets the Bash call.
   */
  subagentPrompt?: string;
  /**
   * #12585 arm F: further Bash commands for the same session, one per later tool turn (the n-th tool_result in the
   * conversation gets `followUps[n-1]`), so one CLI session runs several separate commands. Default: none.
   */
  followUps?: string[];
  /**
   * The n-th tool turn of a session gets `script(results)`, where `results` holds the texts of the tool results so far. It replaces
   * `command` and `followUps`, may call any tool, and ends the session with undefined.
   */
  script?: (results: string[]) => { name: string; input: Record<string, unknown> } | undefined;
  /** Token usage to report: fixed, or computed per request (`n` counts from 1). Default: 5 in, 5 out. */
  usage?: StubUsage | ((n: number, body: StubRequestBody | undefined) => StubUsage);
}

const SUBAGENT_TOOLS = ["Task", "Agent"];

function toolNames(tools: unknown[] | undefined): string[] {
  return Array.isArray(tools)
    ? tools.map((t) => (t && typeof t === "object" ? String((t as { name?: unknown }).name ?? "") : "")).filter(Boolean)
    : [];
}

function toolResultTexts(messages: unknown): string[] {
  const blocks = (Array.isArray(messages) ? messages : []).flatMap((m: { content?: unknown }) => (Array.isArray(m.content) ? m.content : []));
  return (blocks as { type?: string; content?: unknown }[])
    .filter((b) => b.type === "tool_result")
    .map((b) => (Array.isArray(b.content) ? b.content.map((c: { text?: string }) => c.text ?? "").join("") : String(b.content ?? "")));
}

export async function startAnthropicStub(command: string, opts: AnthropicStubOptions = {}): Promise<AnthropicStub> {
  const recorded: RecordedRequest[] = [];
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => (body += chunk));
    req.on("end", () => {
      let sent: StubRequestBody | undefined;
      try {
        sent = JSON.parse(body);
      } catch {
        // no body, or not JSON: gets the plain-text answer
      }
      recorded.push({ method: req.method ?? "", path: req.url ?? "", body: sent });
      const parsed: StubRequestBody = sent ?? {};
      const usage =
        typeof opts.usage === "function" ? opts.usage(recorded.length, sent) : (opts.usage ?? { input_tokens: 5, output_tokens: 5 });
      const results = JSON.stringify(parsed.messages ?? []).split('"tool_result"').length - 1;
      const followUp = results > 0 ? opts.followUps?.[results - 1] : undefined;
      const tiny = typeof parsed.max_tokens === "number" && parsed.max_tokens <= 1;
      const scripted = opts.script && !tiny && parsed.stream ? opts.script(toolResultTexts(parsed.messages)) : undefined;
      const toolTurn =
        (opts.script ? scripted !== undefined : results === 0 || followUp !== undefined) && !tiny && Array.isArray(parsed.tools) && parsed.tools.length > 0;
      const toolUseId = `toolu_stub${results + 1}`;
      const model = parsed.model ?? "claude-haiku-5-5";
      const stop = toolTurn ? "tool_use" : "end_turn";
      const text = tiny ? "ok" : "done";
      // Which tool the tool turn calls: the subagent tool when one is offered and a subagent prompt is scripted.
      const subagentTool =
        opts.subagentPrompt !== undefined && results === 0
          ? toolNames(parsed.tools).find((n) => SUBAGENT_TOOLS.includes(n))
          : undefined;
      const callName = scripted?.name ?? subagentTool ?? "Bash";
      const callInput: Record<string, unknown> = scripted
        ? scripted.input
        : subagentTool
        ? { description: "run the scripted command", prompt: opts.subagentPrompt, subagent_type: "general-purpose" }
        : { command: followUp ?? command };

      if (!parsed.stream) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(
          JSON.stringify({
            id: "msg_stub",
            type: "message",
            role: "assistant",
            model,
            content: toolTurn
              ? [{ type: "tool_use", id: toolUseId, name: callName, input: callInput }]
              : [{ type: "text", text }],
            stop_reason: stop,
            stop_sequence: null,
            usage,
          }),
        );
        return;
      }

      res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" });
      const send = (event: string, data: unknown) =>
        res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
      send("message_start", {
        type: "message_start",
        message: {
          id: "msg_stub",
          type: "message",
          role: "assistant",
          model,
          content: [],
          stop_reason: null,
          stop_sequence: null,
          usage: { ...usage, output_tokens: 1 },
        },
      });
      if (toolTurn) {
        send("content_block_start", {
          type: "content_block_start",
          index: 0,
          content_block: { type: "tool_use", id: toolUseId, name: callName, input: {} },
        });
        send("content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "input_json_delta", partial_json: JSON.stringify(callInput) },
        });
      } else {
        send("content_block_start", {
          type: "content_block_start",
          index: 0,
          content_block: { type: "text", text: "" },
        });
        send("content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text },
        });
      }
      send("content_block_stop", { type: "content_block_stop", index: 0 });
      send("message_delta", {
        type: "message_delta",
        delta: { stop_reason: stop, stop_sequence: null },
        usage: { output_tokens: usage.output_tokens },
      });
      send("message_stop", { type: "message_stop" });
      res.end();
    });
  });

  const port = await new Promise<number>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, opts.host ?? "127.0.0.1", () => {
      const address = server.address();
      if (address && typeof address === "object") resolve(address.port);
      else reject(new Error("anthropic-stub: no port"));
    });
  });

  return {
    port,
    requests: () => recorded.length,
    recorded: () => recorded,
    close: () =>
      new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections?.();
      }),
  };
}
