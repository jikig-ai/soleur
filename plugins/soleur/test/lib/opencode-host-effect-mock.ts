import { mock } from "bun:test";

/**
 * Test-only host shape for Bun runs outside OpenCode. Production imports the real host export;
 * the isolated host probe and direct final-head canary prove that constructor independently.
 */
export class SynthesizedToolError extends Error {
  override readonly name = "Tool.Error";

  constructor(input: { message: string }) {
    super(input.message);
  }
}

mock.module("@opencode/plugin/effect", () => ({ Tool: { Error: SynthesizedToolError } }));
