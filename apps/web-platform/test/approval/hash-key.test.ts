/**
 * #11637 PR-3b1 (F76, F81): the action-hash key seam.
 *
 * `canonical.ts` keeps the canonical text and the HMAC construction and takes the key as an argument
 * (`computeActionHashWithKey(input, key)`); the env-reading `deriveApprovalHashKey`, the env-default `hmacActionText` and
 * `computeActionHash` live in the dispatcher-side `hash-key.ts`, so the credential-broker core's import closure reads no
 * env and imports no `hkdfSync`.
 *
 * Known answers: the digests below were recorded from `computeActionHash` on the code BEFORE the move (PR-3a, HEAD
 * f6492e0f64) for PR-3a's own fixtures (every tool-call SAMPLE in ./fixtures plus the two vend fixtures of
 * canonical-vend.test.ts) under the synthesized pepper below. The move is a refactor, so both entry points must still
 * produce them byte for byte. Synthesized data only (`cq-test-fixtures-synthesized-only`): the pepper is not a secret.
 */
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import * as canonical from "@/server/approval/canonical";
import {
  ApprovalCanonicalError,
  canonicalizeAction,
  canonicalizeVendAction,
  computeActionHashWithKey,
  hmacActionTextWithKey,
  isVendRestEndpoint,
  type ActionHashInput,
} from "@/server/approval/canonical";
import { computeActionHash, deriveApprovalHashKey, hmacActionText } from "@/server/approval/hash-key";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { CONVERSATION_ID, SAMPLES, SHA40, TOOLS, WORKSPACE_ID } from "./fixtures";
import { stripComments } from "./source-scan";
import { restVend } from "../helpers/vend-rest-fixture";

const KAT_PEPPER = "synthesized-kat-pepper-pr3b1-not-a-secret";

const KAT: Readonly<Record<string, string>> = {
  [TOOLS.emailSend]: "51ecdd9a0798f20d084c24603c20975f889bee6c9353854f26df2dcf4a599ef3",
  [TOOLS.emailReply]: "44a57bbb9e19e21f45af37b2e1f5bcdde48e31c7bf831f95285ae81e3c02cdbd",
  [TOOLS.emailSuppress]: "5fb993f65a977aea85990d325bd4dc3a3912c7da8eff792fd8fa30645780056c",
  [TOOLS.pushBranch]: "b10eb3d7ec0c486d6791b04ea831c4e7344337e65b3b4d6ad560e8a98101e018",
  [TOOLS.createPr]: "7276ba8757cf4d83f09c38e6996497925417507604b8cd2fae55350f7dd48e8f",
  [TOOLS.triggerWorkflow]: "eafaa9d1f45680c105291c1e4292b76eeabb7973c6c740c691b2fc1a9a97b82f", // #14595: now binds the commit of `ref`
  [TOOLS.kbShareCreate]: "0bd74cf8ae8ce885dce3e5d9f294c517b939a8f80450e48fc5c99f8babe299c6",
  [TOOLS.setAutonomous]: "1edd098308cdd7c5dd873c02d3e66d0d8c514d56a00bff8652f894b5aa201265",
  // #14893: added after the move; computed outside this code, as below.
  [TOOLS.mergePr]: "5b7da8a96d72df712d9b2599ba6f96b0162fceefb0f7850a689e7bb299e863fe",
  "vend:git-push": "22cc286ee7c91c2810b2d92167bbae50b709c566c11401d8dedb7fa2dd41b00a",
  // #13872: a REST action now holds its body text, so this digest is not the pre-move one. Computed outside this code (Python
  // hmac/hashlib over the sorted JSON; the same script reproduces the old digest from the old fixture).
  "vend:rest": "f87d09e593b32e0ab5f6bb53425e548c1c23fd8ca47519d37825e8c00d7feb19",
};

/** PR-3a's fixtures, keyed like KAT. */
function fixtures(): Array<[string, ActionHashInput]> {
  const ids = { workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID };
  const out: Array<[string, ActionHashInput]> = Object.entries(SAMPLES).map(([tool, s]) => [
    tool,
    { toolName: tool, ...ids, action: canonicalizeAction(tool, s.input, s.server) },
  ]);
  out.push([
    "vend:git-push",
    {
      toolName: CREDENTIAL_VEND_TOOL,
      ...ids,
      action: canonicalizeVendAction("git-push", "github.com", {
        repository: "example-org/example-repo",
        updates: [{ ref: "refs/heads/feature-x", old: "0".repeat(40), new: SHA40 }],
        capabilities: ["report-status", "side-band-64k"],
        push_options: [],
      }),
    },
  ]);
  out.push([
    "vend:rest",
    {
      toolName: CREDENTIAL_VEND_TOOL,
      ...ids,
      action: canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint: "pull-request" }).fields),
    },
  ]);
  return out;
}

function expectCode(fn: () => unknown, code: string): void {
  let thrown: unknown;
  try {
    fn();
  } catch (err) {
    thrown = err;
  }
  expect(thrown, "expected a throw").toBeInstanceOf(ApprovalCanonicalError);
  expect((thrown as ApprovalCanonicalError).code).toBe(code);
}

afterEach(() => {
  vi.unstubAllEnvs();
});

describe("hash-key move: known answers recorded before the move (F81)", () => {
  it("covers every PR-3a fixture exactly once", () => {
    expect(fixtures().map(([k]) => k).sort()).toEqual(Object.keys(KAT).sort());
  });

  it.each(fixtures())("computeActionHash(%s) equals the pinned pre-move digest", (key, input) => {
    vi.stubEnv("SENTRY_USERID_PEPPER", KAT_PEPPER);
    expect(computeActionHash(input)).toBe(KAT[key]);
  });

  it.each(fixtures())("computeActionHashWithKey(%s, deriveApprovalHashKey()) equals the pinned pre-move digest", (key, input) => {
    vi.stubEnv("SENTRY_USERID_PEPPER", KAT_PEPPER);
    expect(computeActionHashWithKey(input, deriveApprovalHashKey())).toBe(KAT[key]);
  });

  it("hmacActionText keeps its env default and its explicit-pepper form", () => {
    vi.stubEnv("SENTRY_USERID_PEPPER", KAT_PEPPER);
    expect(hmacActionText('{"a":1}')).toBe(hmacActionText('{"a":1}', KAT_PEPPER));
  });
});

describe("computeActionHashWithKey: the key is exactly 32 bytes (F76)", () => {
  const input = () => fixtures()[0][1];

  // Non-zero bytes, so only the length check can refuse them (the G1-K9 mutation battery row names this title).
  it.each([1, 31, 33, 64])("a %i-byte non-zero key throws key_unavailable (length check)", (n) => {
    expectCode(() => computeActionHashWithKey(input(), Buffer.alloc(n, 7)), "key_unavailable");
  });

  it("an empty key throws key_unavailable", () => {
    expectCode(() => computeActionHashWithKey(input(), Buffer.alloc(0)), "key_unavailable");
  });

  // Review of #13848 (data P2, CTO R4): an all-zero buffer is no derived key (a zero-filled buffer before the subkey arrived).
  it("an all-zero 32-byte key throws key_unavailable; one non-zero byte hashes", () => {
    expectCode(() => computeActionHashWithKey(input(), Buffer.alloc(32, 0)), "key_unavailable");
    expectCode(() => hmacActionTextWithKey('{"a":1}', Buffer.alloc(32, 0)), "key_unavailable");
    const one = Buffer.alloc(32, 0);
    one[31] = 1;
    expect(computeActionHashWithKey(input(), one)).toMatch(/^[0-9a-f]{64}$/);
  });

  it("a non-Buffer key throws key_unavailable", () => {
    expectCode(() => computeActionHashWithKey(input(), "k".repeat(32) as unknown as Buffer), "key_unavailable");
    expectCode(() => computeActionHashWithKey(input(), undefined as unknown as Buffer), "key_unavailable");
  });

  it("a 32-byte key hashes, and reads no env (the pepper may be unset)", () => {
    vi.stubEnv("SENTRY_USERID_PEPPER", "");
    expect(computeActionHashWithKey(input(), Buffer.alloc(32, 7))).toMatch(/^[0-9a-f]{64}$/);
  });

  it("keeps the input checks of computeActionHash", () => {
    const i = input();
    expectCode(() => computeActionHashWithKey({ ...i, workspaceId: "ws-1" }, Buffer.alloc(32, 7)), "bad_hash_input");
    expectCode(() => computeActionHashWithKey({ ...i, toolName: TOOLS.emailReply }, Buffer.alloc(32, 7)), "bad_hash_input");
  });
});

describe("canonical.ts holds no key derivation and reads no env (F81, Guard 8's precondition)", () => {
  const src = stripComments(readFileSync(resolve(__dirname, "../../server/approval/canonical.ts"), "utf8"), "canonical.ts");

  it("does not export the moved functions", () => {
    const exported = Object.keys(canonical);
    for (const name of ["deriveApprovalHashKey", "hmacActionText", "computeActionHash"]) expect(exported).not.toContain(name);
  });

  it("has no process.env read and no hkdfSync", () => {
    expect(src).not.toMatch(/process\s*\.\s*env/);
    expect(src).not.toMatch(/\bhkdfSync\b/);
  });

  it("exports isVendRestEndpoint (F92)", () => {
    expect(isVendRestEndpoint("POST", "/repos/example-org/example-repo/pulls", "example-org/example-repo")).toBe(true);
    expect(isVendRestEndpoint("POST", "/repos/example-org/other/pulls", "example-org/example-repo")).toBe(false);
  });
});
