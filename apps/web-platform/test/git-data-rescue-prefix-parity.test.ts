// #13891 (review B17) — one reserved rescue-branch prefix and one rescue-name rule. The writer (`rescueBranchNames`,
// git-data-rescue.ts: 12, 16, ... hex, up to the full id) and the kb-sync-held reader (which counts the files on
// set-aside store tips) must agree on every name, or rescued work drops out of the held count. The agent directive's own
// use of the prefix is pinned in workspace-storage-notice-dispatch.test.ts.

import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { gitDataFetchRefspecs, gitDataRescueFetchRefspec } from "@/server/git-data-client";
import { isRescueBranchName, RESCUE_BRANCH_PREFIX, rescueBranchNames } from "@/server/git-data-rescue";
import { isStoreTipRef, STORE_TIP_REF_PREFIX } from "@/server/kb-sync-held";
import { codeTree, stripComments } from "./approval/source-scan";
import { fixtureStorePushRefspecs } from "./helpers/git-data-real-git-fixture";

const APP = resolve(__dirname, "..");
const WT = "55555555-5555-4555-8555-555555555555";

const SHA1 = "0123456789abcdef0123456789abcdef01234567";
const SHA256 = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

describe("rescue-branch prefix parity (writer vs kb-sync-held reader)", () => {
  it("the reader's ref prefix is refs/heads/ + the writer's prefix", () => {
    expect(STORE_TIP_REF_PREFIX).toBe(`refs/heads/${RESCUE_BRANCH_PREFIX}`);
  });

  // Every name `rescueBranchNames` can give (12, 16, ... hex, then the full id), not only the 12-hex first choice: a
  // longer name is taken when a shorter one is held by another commit, and its files must still be counted.
  const everyName = [SHA1, SHA256].flatMap((sha) =>
    rescueBranchNames(sha).map((name): [number, string] => [name.length - RESCUE_BRANCH_PREFIX.length, name]),
  );
  it.each(everyName)(
    "every name the writer makes is a store tip the reader counts (%i hex)",
    (_hex, name) => {
      expect(isRescueBranchName(name)).toBe(true);
      expect(isStoreTipRef(`refs/heads/${name}`)).toBe(true);
    },
  );

  it("the reader still refuses other flat names under the prefix", () => {
    expect(isRescueBranchName(`${RESCUE_BRANCH_PREFIX}nothex`)).toBe(false);
    expect(isRescueBranchName(`${RESCUE_BRANCH_PREFIX}${SHA1.slice(0, 11)}`)).toBe(false);
    expect(isRescueBranchName(`${RESCUE_BRANCH_PREFIX}${SHA256}0`)).toBe(false);
    expect(isRescueBranchName(`${RESCUE_BRANCH_PREFIX}${SHA1.toUpperCase()}`)).toBe(false);
    expect(isStoreTipRef(`refs/heads/x${rescueBranchNames(SHA1)[0]}`)).toBe(false);
    expect(isStoreTipRef(`refs/heads/soleur/${rescueBranchNames(SHA1)[0]}`)).toBe(false);
    expect(isStoreTipRef(rescueBranchNames(SHA1)[0])).toBe(false);
  });

  // The copies outside the reader: the overlay fetch's negative refspec, the fresh-clone rescue fetch and the fixtures'
  // rescue glob all name the writer's prefix.
  it("the overlay fetch, the rescue fetch and the fixture glob all use the writer's prefix", () => {
    const ns = `refs/soleur/worktrees/${WT}/heads/`;
    expect(gitDataFetchRefspecs(WT).negativeRescue).toBe(`^${ns}${RESCUE_BRANCH_PREFIX}*`);
    expect(gitDataRescueFetchRefspec(WT)).toBe(`${ns}${RESCUE_BRANCH_PREFIX}*:refs/heads/${RESCUE_BRANCH_PREFIX}*`);
    expect(fixtureStorePushRefspecs(WT).rescue).toBe(`refs/heads/${RESCUE_BRANCH_PREFIX}*:${ns}${RESCUE_BRANCH_PREFIX}*`);
  });

  // Structural: the prefix is spelled ONCE in production code (comments aside), so a new copy cannot drift from it.
  it("no production code outside git-data-rescue.ts spells the prefix (it builds from RESCUE_BRANCH_PREFIX)", () => {
    const spelled = ["server", "lib", "app", "components"]
      .flatMap((dir) => codeTree(APP, dir))
      .filter((f) => !/\.test\.[cm]?[jt]sx?$/.test(f))
      .map((f) => [f, readFileSync(join(APP, f), "utf8")] as const)
      // a cheap raw filter first; only the files that mention the prefix at all are parsed to drop their comments
      .filter(([f, src]) => src.includes(RESCUE_BRANCH_PREFIX) && stripComments(src, f).includes(RESCUE_BRANCH_PREFIX))
      .map(([f]) => f);
    expect(spelled).toEqual(["server/git-data-rescue.ts"]);
  });
});
