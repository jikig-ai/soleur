// The verdicts behind the carry step (#14806, ADR-358): a deploy deletes an older copy only when its line here says so. Folders and
// files are real; the owner, the disconnect time, the store and the reading of a copy are injected. The host's side, which reads the
// lines, is infra/ci-deploy-carry.test.sh.
import fs from "node:fs";
import { execFileSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import type { StoreListing } from "@/server/git-data-flush-refs";
import { CARRY_LINE_RE, checkCopies, recheckCopies, type CarryCheckDeps } from "@/server/worktree-carry";
import { COPY_CLOCK_MARGIN_MS } from "@/server/workspace-copy-age";
import { copyMark, WorktreeUnreadableError, type SnapshotUnit, type WorkspaceSnapshot } from "@/server/worktree-snapshot";

const MARK = "c".repeat(64);
const SHA = "a".repeat(40);
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const read = (units: SnapshotUnit[], extra: Partial<WorkspaceSnapshot> = {}): WorkspaceSnapshot => ({
  units, reflogOnlyCommits: 0, ignoredEntries: 0, outsideWorktrees: 0, indexLocks: 0, tmpPacks: 0, bytes: 1, changedWhileRead: false, edits: false, mark: MARK, ...extra,
});
const CLEAN = read([{ kind: "main", state: "clean" }]);
const UNSAVED = read([{ kind: "main", state: "unsaved", sha: SHA }]);

let root = "";
let lines: string[] = [];
beforeEach(() => {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "carry-"));
  lines = [];
});
afterEach(() => fs.rmSync(root, { recursive: true, force: true }));
const mk = (...names: string[]) => names.forEach((n) => fs.mkdirSync(path.join(root, n)));

const deps = (over: Partial<CarryCheckDeps> = {}): CarryCheckDeps => ({
  copy: { host: "web-3", generation: "prod-20261201T000000Z-1" },
  root,
  scratchDir: "/unused",
  rootProof: () => null,
  owner: async () => ({ gone: false, members: 1 }),
  disconnectedAt: async () => null,
  listStore: async (): Promise<StoreListing> => ({ kind: "listed", refs: [] }),
  snapshot: async () => CLEAN,
  deadline: Date.now() + 60_000,
  write: (l) => lines.push(l),
  ...over,
});
const verdict = async (over: Partial<CarryCheckDeps>): Promise<string> => {
  mk(id(1));
  expect(await checkCopies(deps(over))).toBeNull();
  expect(lines).toHaveLength(1);
  expect(lines[0]).toMatch(CARRY_LINE_RE);
  expect(lines[0].startsWith(`${id(1)} `)).toBe(true);
  return lines[0].slice(id(1).length + 1);
};
const boom = async (): Promise<never> => {
  throw new Error("x");
};

describe("the verdict of one copy", () => {
  test.each<[string, Partial<CarryCheckDeps>, string]>([
    ["nothing to save", {}, `saved ${MARK}`],
    ["the owner is gone", { owner: async () => ({ gone: true }), snapshot: async () => UNSAVED }, "gone"],
    ["the owner cannot be read", { owner: boom }, "move unproven"],
    ["work that the store lacks", { snapshot: async () => ({ ...UNSAVED, edits: true }) }, "move live edits"],
    ["a branch the store has no entry for", { snapshot: async () => UNSAVED }, "move live no-entry"],
    ["no repository in the store", { snapshot: async () => UNSAVED, listStore: async () => ({ kind: "absent" }) as StoreListing }, "move live no-entry"],
    ["the store fails", { listStore: boom }, "move live unread"],
    ["the store's identity fails", { listStore: async () => ({ kind: "failed", reason: "store_pin_fault" }) }, "move live unread"],
    ["the copy cannot be read", { snapshot: boom }, "move live unread"],
    ["the time limit of the copy", { snapshot: async () => { throw new WorktreeUnreadableError("timed_out"); } }, "move live unread"],
    ["one checkout cannot be read", { snapshot: async () => read([{ kind: "main", state: "clean" }, { kind: "linked", state: "unreadable", reason: "index_unreadable" }], { edits: true }) }, "move live unread"],
    ["it changed while it was read", { snapshot: async () => ({ ...CLEAN, changedWhileRead: true }) }, "move live unread"],
  ])("%s", async (_name, over, expected) => {
    expect(await verdict(over)).toBe(expected);
  });

  test("a leftover of a disconnect is not read, saved or not", async () => {
    const snapshot = vi.fn(async () => UNSAVED);
    expect(await verdict({ snapshot, disconnectedAt: async () => Date.now() + COPY_CLOCK_MARGIN_MS + 60_000 })).toBe(
      `disconnected ${execFileSync("stat", ["-c", "%W.%i", path.join(root, id(1))], { encoding: "utf8" }).trim()}`,
    );
    expect(snapshot).not.toHaveBeenCalled();
  });

  test.each<[string, CarryCheckDeps["disconnectedAt"]]>([
    ["within the clock margin", async () => Date.now() + COPY_CLOCK_MARGIN_MS - 60_000],
    ["before the copy was made", async () => Date.now() - 60_000],
    ["unreadable", boom],
    ["not a time", async () => Number.NaN],
  ])("a disconnect time %s leaves the ordinary finding", async (_name, disconnectedAt) => {
    expect(await verdict({ disconnectedAt, snapshot: async () => UNSAVED })).toBe("move live no-entry");
    fs.rmdirSync(path.join(root, id(1)));
    lines = [];
    expect(await verdict({ disconnectedAt })).toBe(`saved ${MARK}`);
  });
});

describe("the check of a generation", () => {
  test("only real folders named exactly as a workspace get a line", async () => {
    mk(id(1), `${id(2)}.orphaned-1`, ".dsar-export-x", ".soleur-push", ".soleur-markers", "notes", id(3).toUpperCase().replace("4000", "ABCD"), `${id(4)}\n${id(5)} gone`);
    fs.symlinkSync(path.join(root, id(1)), path.join(root, id(6)));
    fs.writeFileSync(path.join(root, id(7)), "");
    await checkCopies(deps());
    expect(lines).toEqual([`${id(1)} saved ${MARK}`]);
  });

  test("a root that is not proven gets no line at all, and its reason is returned", async () => {
    mk(id(1));
    expect(await checkCopies(deps({ rootProof: () => "root_not_mounted" }))).toBe("root_not_mounted");
    expect(await checkCopies(deps({ rootProof: () => { throw new Error("x"); } }))).toBe("root_proof_failed");
    expect(await checkCopies(deps({ root: path.join(root, "absent") }))).toBe("root_unreadable");
    expect(lines).toEqual([]);
  });

  test("each line is written before the next copy is read, and what the time does not reach has none", async () => {
    mk(id(1), id(2), id(3));
    const seen: number[] = [];
    let now = 0;
    const limits: (number | undefined)[] = [];
    const reason = await checkCopies(deps({
      deadline: 100_000,
      now: () => now,
      snapshot: async ({ timeoutMs }) => {
        seen.push(lines.length);
        limits.push(timeoutMs);
        now += 50_000;
        return CLEAN;
      },
    }));
    expect([reason, seen, limits, lines.length]).toEqual(["timed_out", [0, 1], [60_000, 50_000], 2]);
  });
});

describe("the second look", () => {
  const edit = (n: number) => fs.writeFileSync(path.join(root, id(n), "f"), "edited\n");
  const recheck = (verdicts: string, deadline = Date.now() + 10_000): string[] => {
    const same: string[] = [];
    recheckCopies({ root, verdicts, deadline, write: (l) => same.push(l) });
    return same;
  };
  const saved = (n: number) => `${id(n)} saved ${copyMark(path.join(root, id(n)), Date.now() + 10_000)}`;

  test("names only the saved copies that are as they were", () => {
    mk(id(1), id(2), id(3), id(4));
    const verdicts = `${[saved(1), saved(2), saved(3), `${id(4)} move live edits`].join("\n")}\n`;
    edit(2);
    fs.rmSync(path.join(root, id(3)), { recursive: true });
    expect(recheck(verdicts)).toEqual([id(1)]);
  });

  test("a copy with two lines, a broken line, or no time left is not named", () => {
    mk(id(1), id(2));
    expect(recheck(`${saved(1)}\n${saved(1)}\n`)).toEqual([]);
    expect(recheck(`${saved(1).slice(0, -1)}\n ${saved(2)}\n`)).toEqual([]);
    expect(recheck(`${saved(1)}\n`, Date.now() - 1)).toEqual([]);
  });
});

describe("the host script and the check agree", () => {
  const here = path.resolve(__dirname, "..");
  const host = fs.readFileSync(path.join(here, "infra/ci-deploy.sh"), "utf8");
  const entry = fs.readFileSync(path.join(here, "server/worktree-flush.ts"), "utf8");
  const counter = fs.readFileSync(path.join(here, "server/worktree-flush-count.ts"), "utf8");
  const only = (text: string, re: RegExp): string => {
    const all = [...text.matchAll(re)];
    expect(all, String(re)).toHaveLength(1);
    return all[0][1];
  };

  test("on the verdict lines", () => {
    // `saved ` and `disconnected ` with a value after them; `move unproven` needs no arm, because it is what the helper assumes.
    const forms = only(CARRY_LINE_RE.source, /\(\?:(saved .*)\)\$$/g)
      .replace(/(move live )\(\?:([^)]+)\)/, (_all, head: string, classes: string) => classes.split("|").map((c) => head + c).join("|"))
      .split("|")
      .map((form) => form.replace(/\[.*$/, ""));
    const arms = [...only(host, /\n {2}case "\$l" in\n([\s\S]*?)\n {2}esac\n/g).matchAll(/^ {4}"\$2 ([a-z -]+)"\??\*?\)/gm)].map((m) => m[1]);
    expect([...arms, "move unproven"].sort()).toEqual(forms.sort());
  });

  test("on the words, the output marker, the second file and the variables", () => {
    const listed = only(host, /\n {4}(3:root_not_mounted[^)]*)\) echo "\$word"/g).split(" | ").map((w) => w.replace(/^3:/, "")).sort();
    const reasons = [...only(counter, /export type CountUnknownReason =([^;]+);/g).matchAll(/"([a-z_]+)"/g)].map((m) => m[1]);
    // The check does not read the markers, and it lists the folder once.
    expect(listed).toEqual([...reasons.filter((r) => r !== "markers_unreadable" && r !== "listing_unstable"), "timed_out"].sort());
    expect(only(host, /sed -n 's\/\^(WORKTREE_CARRY_\w+) /g)).toBe(only(entry, /stdout\.write\(`(WORKTREE_CARRY_\w+) \$\{word\}/g));
    expect(only(host, /grep -qxF -- "\$2" "\$v\/\$1(\.\w+)"/g)).toBe(only(entry, /lineWriter\(carryFile\("(\.\w+)"\)\)/g));
    const vars = (text: string) => [...new Set([...text.matchAll(/SOLEUR_CARRY_[A-Z]+/g)].map((m) => m[0]))].sort();
    expect(vars(host)).toEqual(vars(entry));
  });
});
