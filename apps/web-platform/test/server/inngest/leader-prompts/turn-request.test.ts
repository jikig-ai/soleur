// The one builder of a leader turn's request (ADR-042 §I5). The handler and the model comparison
// both call it, so what is pinned here is what production sends.

import { describe, expect, it, vi } from "vitest";

import { LEADER_MAX_TOKENS } from "@/server/inngest/leader-prompts/constants";
import {
  buildLeaderTurnRequest,
  type LeaderPromptPin,
} from "@/server/inngest/leader-prompts/turn-request";

const PIN: LeaderPromptPin = {
  systemPrompt: "You review. Tools: createComment.",
  tools: [
    {
      name: "createComment",
      description: "Post a comment.",
      input_schema: {
        type: "object",
        properties: { body: { type: "string" } },
        required: ["body"],
      },
    },
  ],
  promptVersion: "v9.8.7",
  userPrompt: "PR: acme/repo#7",
};
const MESSAGES = [{ role: "user" as const, content: PIN.userPrompt }];

const WITHOUT_OUTPUT_CONFIG = {
  model: "any-model-id",
  max_tokens: LEADER_MAX_TOKENS,
  cache_control: { type: "ephemeral" },
  system: [{ type: "text", text: PIN.systemPrompt, cache_control: { type: "ephemeral" } }],
  tools: PIN.tools,
  messages: MESSAGES,
};

describe("buildLeaderTurnRequest", () => {
  it("effort null: the whole request, with no output_config key", () => {
    const request = buildLeaderTurnRequest(PIN, "any-model-id", null, MESSAGES);
    // Serialized, so a stray `output_config: undefined` or a reordered key shows as well.
    expect(JSON.stringify(request)).toBe(JSON.stringify(WITHOUT_OUTPUT_CONFIG));
    expect(request).not.toHaveProperty("output_config");
  });

  it("an effort adds output_config and changes nothing else", () => {
    const request = buildLeaderTurnRequest(PIN, "any-model-id", "high", MESSAGES);
    expect(request).toEqual({ ...WITHOUT_OUTPUT_CONFIG, output_config: { effort: "high" } });
  });

  it("does not mutate its input, and equal input gives an equal request", () => {
    const before = structuredClone({ PIN, MESSAGES });
    const first = buildLeaderTurnRequest(PIN, "any-model-id", "high", MESSAGES);
    const second = buildLeaderTurnRequest(PIN, "any-model-id", "high", MESSAGES);
    expect(second).toEqual(first);
    expect({ PIN, MESSAGES }).toEqual(before);
  });

  it("imports without the Inngest keys the handler needs", async () => {
    vi.stubEnv("INNGEST_SIGNING_KEY", "");
    vi.stubEnv("INNGEST_EVENT_KEY", "");
    vi.stubEnv("NEXT_PHASE", "");
    vi.resetModules();
    try {
      await expect(import("@/server/inngest/leader-prompts/turn-request")).resolves.toBeDefined();
      // Control: under the same env the client, and so the handler, refuses to load.
      await expect(import("@/server/inngest/client")).rejects.toThrow(/INNGEST_SIGNING_KEY/);
    } finally {
      vi.unstubAllEnvs();
    }
  });
});
