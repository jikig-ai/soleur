// #13891 (review B17) — one reserved rescue-branch prefix. The writer (`rescueBranchName`, git-data-rescue.ts) and the
// kb-sync-held reader (which counts the files on set-aside store tips) must agree on the name, or rescued work drops out
// of the held count. The agent directive's own use of the prefix is pinned in workspace-storage-notice-dispatch.test.ts.

import { describe, expect, it } from "vitest";
import { RESCUE_BRANCH_PREFIX, rescueBranchName } from "@/server/git-data-rescue";
import { STORE_TIP_LEAF, STORE_TIP_REF, STORE_TIP_REF_PREFIX } from "@/server/kb-sync-held";

const SHA1 = "0123456789abcdef0123456789abcdef01234567";
const SHA256 = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

describe("rescue-branch prefix parity (writer vs kb-sync-held reader)", () => {
  it("the reader's ref prefix is refs/heads/ + the writer's prefix", () => {
    expect(STORE_TIP_REF_PREFIX).toBe(`refs/heads/${RESCUE_BRANCH_PREFIX}`);
  });

  it.each([SHA1, SHA256])("every name the writer makes is a store tip the reader counts (%s)", (sha) => {
    const name = rescueBranchName(sha);
    expect(STORE_TIP_LEAF.test(name)).toBe(true);
    expect(STORE_TIP_REF.test(`refs/heads/${name}`)).toBe(true);
  });

  it("the reader still refuses other flat names under the prefix", () => {
    expect(STORE_TIP_LEAF.test(`${RESCUE_BRANCH_PREFIX}nothex`)).toBe(false);
    expect(STORE_TIP_LEAF.test(`${RESCUE_BRANCH_PREFIX}${SHA1.slice(0, 11)}`)).toBe(false);
    expect(STORE_TIP_REF.test(`refs/heads/x${rescueBranchName(SHA1)}`)).toBe(false);
  });
});
