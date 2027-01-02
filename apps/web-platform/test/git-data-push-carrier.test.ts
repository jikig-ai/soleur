// Unit tests for the helper commit planner, builder and push-refusal classifier (#15060).
// Covers `apps/web-platform/server/git-data-push-carrier.ts` without touching the network.

import { afterEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  CARRIER_MAX_OLD_COMMITS,
  CARRIER_MAX_QUERY_IDS,
  helperCanCure,
  makeCarrier,
  planCarrier,
  pushRefusalOf,
  stopsTheSave,
  type CarrierGit,
  type CarrierRef,
} from "../server/git-data-push-carrier";

const sha = (n: number): string => n.toString(16).padStart(40, "0");
const OWN_PREFIX = "refs/soleur/worktrees/wt-1/";
const PEER_PREFIX = "refs/soleur/worktrees/wt-2/";

const tmpDirs: string[] = [];
function makeGitDir(shallowLines?: string[]): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "carrier-unit-"));
  tmpDirs.push(dir);
  if (shallowLines !== undefined) {
    fs.writeFileSync(path.join(dir, "shallow"), shallowLines.length ? `${shallowLines.join("\n")}\n` : "");
  }
  return dir;
}

afterEach(() => {
  while (tmpDirs.length > 0) fs.rmSync(tmpDirs.pop()!, { recursive: true, force: true });
});

describe("planCarrier", () => {
  it("returns not-needed when no ref resolves to a commit in the workspace (e.g. blob tags only)", async () => {
    const git = vi.fn<CarrierGit>(async () => "");
    const plan = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing: `${sha(1)}\t${OWN_PREFIX}heads/main\n`,
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: sha(99), storeRef: `${OWN_PREFIX}tags/blob` }],
      withOldRefs: false,
    });
    expect(plan).toEqual({ kind: "not-needed" });
    expect(git).toHaveBeenCalledTimes(1);
    expect(git.mock.calls[0][0].slice(0, 6)).toEqual([
      "-c", "core.commitGraph=false", "-c", "i18n.commitEncoding=UTF-8", "rev-list", "--no-walk",
    ]);
  });

  it("batches --no-walk lookups in chunks of 5,000 ids", async () => {
    const wanted = sha(1);
    const listing = Array.from({ length: 5_002 }, (_, i) => `${sha(i + 10)}\t${PEER_PREFIX}heads/b${i}\n`).join("");
    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk") && args.includes(wanted)) return `${wanted}\n`;
      return "";
    });
    const plan = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing,
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: wanted }],
      withOldRefs: false,
    });
    expect(plan).toEqual({ kind: "not-needed" });
    // 1 call for wanted + 2 calls (5000 + 2) for remainingTips
    expect(git).toHaveBeenCalledTimes(3);
  });

  it("throws early without reading remaining batches when commits + held exceed CARRIER_MAX_QUERY_IDS", async () => {
    const total = CARRIER_MAX_QUERY_IDS + 10_000;
    const listing = Array.from({ length: total }, (_, i) => `${sha(i + 100)}\t${PEER_PREFIX}heads/b${i}\n`).join("");
    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk")) {
        const idx = args.indexOf("--ignore-missing");
        return `${args.slice(idx + 1).join("\n")}\n`;
      }
      return "";
    });
    await expect(
      planCarrier(git, {
        gitDir: makeGitDir(),
        listing,
        ownPrefix: OWN_PREFIX,
        refs: [{ sha: sha(1) }],
        withOldRefs: false,
      }),
    ).rejects.toThrow(/too many ids/);
    // 1 batch for wanted (1 id) + 4 batches of 5,000 tips (= 20,000 > 19,999); never reads batch 5/6 or --boundary.
    expect(git).toHaveBeenCalledTimes(5);
    expect(git.mock.calls.some((c) => c[0].includes("--boundary"))).toBe(false);
  });

  it("when workspace holds no store tips: needs helper only on 2+ refs hitting own shallow (or withOldRefs), with no boundaries file", async () => {
    const c1 = sha(1);
    const c2 = sha(2);
    const ownBoundary = sha(3);
    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk")) return `${c1}\n${c2}\n`;
      if (args.includes("--max-parents=0")) return `${ownBoundary}\n`;
      return "";
    });

    // Single ref against empty store: lands today without helper
    const single = await planCarrier(git, {
      gitDir: makeGitDir([ownBoundary]),
      listing: "",
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: c1 }],
      withOldRefs: false,
    });
    expect(single).toEqual({ kind: "not-needed" });

    // Two refs hitting own shallow boundary: helper without a cut file, using --max-parents=0
    git.mockClear();
    const multi = await planCarrier(git, {
      gitDir: makeGitDir([ownBoundary]),
      listing: "",
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: c1 }, { sha: c2 }],
      withOldRefs: false,
    });
    expect(multi).toEqual({ kind: "carry", parents: [c1, c2], leftOut: [] });
    expect(multi).not.toHaveProperty("boundaries");
    expect(git.mock.calls.some((c) => c[0].includes("--max-parents=0"))).toBe(true);

    // withOldRefs on single ref with no held tips: still carries without boundaries file
    const repair = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing: "",
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: c1, storeRef: `${OWN_PREFIX}heads/main` }],
      withOldRefs: true,
    });
    expect(repair).toEqual({ kind: "carry", parents: [c1], leftOut: [] });
  });

  it("needs helper when an edge is a peeled annotated tag (peer or own namespace, since ownObjects holds the tag object, not the peeled commit)", async () => {
    const tagObj = sha(10);
    const tagCommit = sha(11);
    const newCommit = sha(12);
    for (const prefix of [PEER_PREFIX, OWN_PREFIX]) {
      const git = vi.fn<CarrierGit>(async (args) => {
        if (args.includes("--no-walk")) return `${newCommit}\n${tagCommit}\n`;
        if (args.includes("--boundary")) return `${newCommit}\n-${tagCommit}\n`;
        return "";
      });
      const listing = `${tagObj}\t${prefix}tags/v1\n${tagCommit}\t${prefix}tags/v1^{}\n`;
      const plan = await planCarrier(git, {
        gitDir: makeGitDir(),
        listing,
        ownPrefix: OWN_PREFIX,
        refs: [{ sha: newCommit }],
        withOldRefs: false,
      });
      expect(plan, prefix).toEqual({
        kind: "carry",
        parents: [newCommit],
        boundaries: [tagCommit],
        leftOut: [],
      });
    }
  });

  it("withOldRefs: false excludes old refs from parents and honours peeled CarrierRef.commit", async () => {
    const heldTip = sha(30);
    const forkEdge = sha(31);
    const freshTagObj = sha(32);
    const freshCommit = sha(33);
    const oldTagObj = sha(34);
    const oldCommit = sha(35);
    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk")) {
        const idx = args.indexOf("--ignore-missing");
        return `${args.slice(idx + 1).filter((id) => id !== oldTagObj && id !== freshTagObj).join("\n")}\n`;
      }
      if (args.includes("--boundary")) return `${freshCommit}\n-${heldTip}\n-${forkEdge}\n`;
      return "";
    });
    const plan = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing: `${heldTip}\t${OWN_PREFIX}heads/main\n`,
      ownPrefix: OWN_PREFIX,
      refs: [
        { sha: freshTagObj, commit: freshCommit },
        { sha: oldTagObj, commit: oldCommit },
      ],
      withOldRefs: false,
    });
    expect(plan).toEqual({
      kind: "carry",
      parents: [freshCommit],
      boundaries: [heldTip, forkEdge],
      leftOut: [],
    });
    // Pin commitOf(r): git queries must receive peeled commits, never the tag objects.
    const noWalkCall = git.mock.calls[0][0];
    expect(noWalkCall).toContain(freshCommit);
    expect(noWalkCall).toContain(oldCommit);
    expect(noWalkCall).not.toContain(freshTagObj);
    expect(noWalkCall).not.toContain(oldTagObj);
    const boundaryCall = git.mock.calls.find((c) => c[0].includes("--boundary"))![0];
    expect(boundaryCall).toContain(freshCommit);
    expect(boundaryCall).toContain(oldCommit);
    expect(boundaryCall).not.toContain(freshTagObj);
    expect(boundaryCall).not.toContain(oldTagObj);
  });

  it("returns not-needed for a linear save whose only edge is in ownObjects and no own boundary is fresh", async () => {
    const ownTip = sha(20);
    const next = sha(21);
    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk")) return `${next}\n${ownTip}\n`;
      if (args.includes("--boundary")) return `${next}\n-${ownTip}\n`;
      return "";
    });
    const plan = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing: `${ownTip}\t${OWN_PREFIX}heads/main\n`,
      ownPrefix: OWN_PREFIX,
      refs: [{ sha: next, storeRef: `${OWN_PREFIX}heads/main` }],
      withOldRefs: false,
    });
    expect(plan).toEqual({ kind: "not-needed" });
  });

  it("caps old refs at CARRIER_MAX_OLD_COMMITS in repair mode, puts carried old commits in boundaries, and returns leftOut", async () => {
    const heldTip = sha(900);
    const freshCommit = sha(901);
    const oldCount = CARRIER_MAX_OLD_COMMITS + 7;
    const oldRefs: Array<CarrierRef & { storeRef: string }> = Array.from({ length: oldCount }, (_, i) => ({
      sha: sha(1_000 + i),
      storeRef: `${OWN_PREFIX}tags/t${i}`,
    }));
    const allRefs: Array<CarrierRef & { storeRef: string }> = [{ sha: freshCommit, storeRef: `${OWN_PREFIX}heads/main` }, ...oldRefs];

    const git = vi.fn<CarrierGit>(async (args) => {
      if (args.includes("--no-walk")) {
        return [freshCommit, heldTip, ...oldRefs.map((r) => r.sha)].join("\n");
      }
      if (args.includes("--boundary")) return `${freshCommit}\n-${heldTip}\n`;
      return "";
    });

    const plan = await planCarrier(git, {
      gitDir: makeGitDir(),
      listing: `${heldTip}\t${OWN_PREFIX}heads/main\n`,
      ownPrefix: OWN_PREFIX,
      refs: allRefs,
      withOldRefs: true,
    });
    expect(plan.kind).toBe("carry");
    if (plan.kind !== "carry") throw new Error("unreachable");
    expect(plan.parents).toHaveLength(1 + CARRIER_MAX_OLD_COMMITS);
    expect(plan.parents[0]).toBe(freshCommit);
    expect(plan.leftOut).toHaveLength(7);
    expect(plan.leftOut.map((r) => r.storeRef)).toEqual(oldRefs.slice(CARRIER_MAX_OLD_COMMITS).map((r) => r.storeRef));
    // Carried old commits are in boundaries; left-out old commits are not in parents or boundaries
    expect(plan.boundaries).toContain(oldRefs[0].sha);
    expect(plan.boundaries).toContain(oldRefs[CARRIER_MAX_OLD_COMMITS - 1].sha);
    expect(plan.boundaries).not.toContain(oldRefs[CARRIER_MAX_OLD_COMMITS].sha);
    expect(plan.parents).not.toContain(oldRefs[CARRIER_MAX_OLD_COMMITS].sha);
  });
});

describe("makeCarrier", () => {
  it("invokes commit-tree with fixed neutral identity, commitGraph=false, UTF-8 encoding and every parent", async () => {
    const p1 = sha(1);
    const p2 = sha(2);
    const outSha = sha(3);
    const git = vi.fn<CarrierGit>(async () => `${outSha}\n`);

    const result = await makeCarrier(git, [p1, p2]);
    expect(result).toBe(outSha);
    expect(git).toHaveBeenCalledWith([
      "-c", "core.commitGraph=false",
      "-c", "i18n.commitEncoding=UTF-8",
      "-c", "author.name=soleur",
      "-c", "author.email=noreply@localhost",
      "-c", "committer.name=soleur",
      "-c", "committer.email=noreply@localhost",
      "commit-tree",
      `${p1}^{tree}`,
      "-p", p1,
      "-p", p2,
      "-m", "soleur: helper commit of a save",
    ]);
  });

  it("throws when commit-tree does not return a 40-hex commit id", async () => {
    const git = vi.fn<CarrierGit>(async () => "not-a-sha\n");
    await expect(makeCarrier(git, [sha(1)])).rejects.toThrow(/commit id/);
  });

  it("throws at runtime when passed an empty parent list", async () => {
    const git = vi.fn<CarrierGit>(async () => `${sha(1)}\n`);
    await expect(makeCarrier(git, [] as unknown as [string, ...string[]])).rejects.toThrow(/at least one parent/);
    expect(git).not.toHaveBeenCalled();
  });
});

describe("pushRefusalOf, stopsTheSave, helperCanCure", () => {
  const errWith = (stderr: string, extra: Record<string, unknown> = {}) =>
    Object.assign(new Error("Command failed: git push"), { stderr, code: 1, ...extra });

  it("classifies execFile timeout (killed: true, code: null) as timeout", () => {
    const e = errWith("", { killed: true, code: null, signal: "SIGTERM" });
    expect(pushRefusalOf(e)).toBe("timeout");
    expect(stopsTheSave(e)).toBe(false);
    expect(helperCanCure(e)).toBe(false);
  });

  it("classifies ssh connection error as connection, never missing_objects, and stops the save", () => {
    const e = errWith("ssh: connect to host 10.0.1.20 port 22: Connection refused\nfatal: Could not read from remote repository.\n");
    expect(pushRefusalOf(e)).toBe("connection");
    expect(stopsTheSave(e)).toBe(true);
    expect(helperCanCure(e)).toBe(false);
  });

  it("classifies fence / pre-receive decline as other and stops the save", () => {
    for (const stderr of ["remote: git-data fence: stale lease generation\n", " ! [remote rejected] x -> y (pre-receive hook declined)\n"]) {
      const e = errWith(stderr);
      expect(pushRefusalOf(e)).toBe("other");
      expect(stopsTheSave(e)).toBe(true);
      expect(helperCanCure(e)).toBe(false);
    }
  });

  it("treats pack-size limit and local unable-to-read as non-curable even alongside unpacker error", () => {
    for (const stderr of [
      "remote: fatal: pack exceeds maximum allowed size\nerror: remote unpack failed: unpacker error\n",
      "fatal: unable to read 0123456789abcdef0123456789abcdef01234567\n",
      "error: unable to read sha1 file\n",
    ]) {
      const e = errWith(stderr);
      expect(pushRefusalOf(e)).toBe("other");
      expect(stopsTheSave(e)).toBe(false);
      expect(helperCanCure(e)).toBe(false);
    }
  });

  it("classifies both shallow lock texts as shallow_lock and curable (including SSH disconnect-first ordering and error: prefix)", () => {
    for (const stderr of [
      "remote: fatal: shallow file has changed since we read it\n",
      "fatal: Unable to create '/mnt/git-data/repositories/x.git/shallow.lock': File exists.\n",
      "error: shallow file has changed since we read it\nfatal: the remote end hung up unexpectedly\n",
      "fatal: the remote end hung up unexpectedly\nfatal: Unable to create '/mnt/git-data/repositories/x.git/shallow.lock': File exists.\n",
      "fatal: send-pack: unexpected disconnect while reading sideband packet\nremote: fatal: shallow file has changed since we read it\n",
      `error: Could not read ${sha(41)}\nfatal: Unable to create '/mnt/git-data/repositories/x.git/shallow.lock': File exists.\n`,
    ]) {
      const e = errWith(stderr);
      expect(pushRefusalOf(e), stderr).toBe("shallow_lock");
      expect(stopsTheSave(e), stderr).toBe(false);
      expect(helperCanCure(e), stderr).toBe(true);
    }
  });

  it("classifies all four missing-objects texts as missing_objects and curable", () => {
    for (const stderr of [
      "remote: fatal: pack has 4 unresolved deltas\n",
      " ! [remote rejected] main -> refs/soleur/worktrees/w/heads/main (missing necessary objects)\n",
      `remote: error: Could not read ${sha(42)}\n`,
      "error: remote unpack failed: unpacker error\n",
    ]) {
      const e = errWith(stderr);
      expect(pushRefusalOf(e)).toBe("missing_objects");
      expect(stopsTheSave(e)).toBe(false);
      expect(helperCanCure(e)).toBe(true);
    }
  });

  it("ignores err.message (which embeds argv) and reads only stderr (string or Buffer)", () => {
    const e = Object.assign(new Error("Command failed: git push refs/heads/unresolved-delta Could not read " + sha(1)), {
      stderr: "remote: fatal: something unrelated\n",
      code: 1,
    });
    expect(pushRefusalOf(e)).toBe("other");
    expect(helperCanCure(e)).toBe(false);

    const bufErr = Object.assign(new Error("Command failed: git push"), {
      stderr: Buffer.from("remote: fatal: pack has 2 unresolved deltas\n"),
      code: 1,
    });
    expect(pushRefusalOf(bufErr)).toBe("missing_objects");
    expect(helperCanCure(bufErr)).toBe(true);
  });

  it("rejects spoofed refusal phrases inside single-line and multiline local .git/config parse errors", () => {
    for (const stderr of [
      "fatal: bad config line 4 in file .git/config: git-data fence: stale\n",
      "fatal: bad config line 4 in file .git/config: unresolved delta\n",
      "fatal: bad config line 4 in file .git/config: shallow file has changed since we read it\n",
      "fatal: bad boolean config value 'x\nremote: fatal: pack has 4 unresolved deltas' for 'push.autosetupremote'\n",
      "fatal: unknown value for config 'protocol.version': x\nremote: fatal: pack has 4 unresolved deltas\n",
      "fatal: bad push.recursesubmodules argument: x\nremote: fatal: pack has 4 unresolved deltas\n",
      "fatal: unknown fetch negotiation algorithm 'x\nremote: fatal: pack has 4 unresolved deltas'\n",
      "fatal: unrecognized value transfer.credentialsInUrl: 'x\nremote: git-data fence: stale'\n",
      "fatal: bad boolean config value 'x\u2028fatal: Could not read from remote repository.' for 'push.autosetupremote'\n",
      "fatal: bad boolean config value 'x\u2028remote: fatal: shallow file has changed since we read it' for 'push.autosetupremote'\n",
      "error: invalid color value: x\nremote: fatal: pack has 4 unresolved deltas\nfatal: unable to parse 'color.push.error' from file '.git/config'\n",
      "error: unknown hint type for 'core.disambiguate': x\nremote: fatal: pack has 4 unresolved deltas\nfatal: bad config line 4 in file .git/config\n",
      "error: malformed value for push.default: x\nremote: git-data fence: stale lease generation\n",
      "fatal: unable to parse 'x\nfatal: Could not read from remote repository.'\n",
    ]) {
      const e = errWith(stderr);
      expect(pushRefusalOf(e), stderr).toBe("other");
      expect(stopsTheSave(e), stderr).toBe(false);
      expect(helperCanCure(e), stderr).toBe(false);
    }
  });
});
