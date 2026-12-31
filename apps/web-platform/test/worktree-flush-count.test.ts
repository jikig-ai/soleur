// Guard 1 of ADR-358 (#12870): the unflushed count prints zero only when every tree under the root was read and each one's
// work was found in the store. Directories are real; what each holds, its owner and the store listing are injected here (the
// real reader has its own suite, worktree-snapshot-real-git.test.ts).
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import fc from "fast-check";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { buildReceiptRef, buildSnapshotRef, type FlushCopy, type FlushOutcome, type StoreListing } from "@/server/git-data-flush-refs";
import { approvedPushRoot } from "@/server/git-hardened-env";
import { countRoot, type CountDeps, type TreeRow } from "@/server/worktree-flush-count";
import { WorktreeUnreadableError, type SnapshotUnit, type WorkspaceSnapshot } from "@/server/worktree-snapshot";

const COPY: FlushCopy = { host: "web-3", generation: "prod-20261201T000000Z-1" };
const OLDER: FlushCopy = { host: "web-3", generation: "prod-20261130T000000Z-9" };
const WEB2: FlushCopy = { host: "web-2", generation: COPY.generation };
const TS = "20261227T101112Z";
const F = "soleur-shared.flush";
const SHA = "a".repeat(40);
const SHA2 = "b".repeat(40);
const EMPTY = "e".repeat(40);
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const snapshot = (sha: string, source = COPY, ts = TS) => ({ sha, name: buildSnapshotRef({ namespace: F, ts, source, sha }) });
const receipt = (outcome: FlushOutcome, sha: string, source = COPY, ts = TS) => ({
  sha: EMPTY,
  name: buildReceiptRef({ namespace: F, ts, source, sha, outcome }),
});
const read = (units: SnapshotUnit[], extra: Partial<WorkspaceSnapshot> = {}): WorkspaceSnapshot => ({
  units, reflogOnlyCommits: 0, ignoredEntries: 0, outsideWorktrees: 0, indexLocks: 0, tmpPacks: 0, bytes: 4096, changedWhileRead: false, edits: false, mark: "c".repeat(64), ...extra,
});
const CLEAN = read([{ kind: "main", state: "clean" }]);
const dirty = (sha = SHA) => read([{ kind: "main", state: "unsaved", sha }]);

let root = "";
let rows: TreeRow[] = [];
beforeEach(() => {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "flush-count-"));
  rows = [];
});
afterEach(() => fs.rmSync(root, { recursive: true, force: true }));
const mk = (...names: string[]) => names.forEach((n) => fs.mkdirSync(path.join(root, n), { recursive: true }));

const count = (over: Partial<CountDeps> = {}) =>
  countRoot({
    copy: COPY,
    root,
    scratchDir: "/unused",
    rootProof: () => null,
    owner: async () => ({ gone: false, members: 1 }),
    tombstoned: () => false,
    listStore: async (): Promise<StoreListing> => ({ kind: "listed", refs: [] }),
    snapshot: async () => CLEAN,
    emitRow: (r) => rows.push(r),
    ...over,
  });
const listed = (...refs: { sha: string; name: string }[]) => async (): Promise<StoreListing> => ({ kind: "listed", refs });
const totals = async (over: Partial<CountDeps> = {}) => {
  const r = await count(over);
  if (r.status !== "complete") throw new Error(`unknown: ${r.reason}`);
  return r.totals;
};

describe("the total", () => {
  test("a second dirty tree after a clean first one is counted", async () => {
    mk(id(1), id(2));
    const t = await totals({ snapshot: async ({ treeDir }) => (treeDir.endsWith(id(1)) ? CLEAN : dirty()) });
    expect(t).toMatchObject({ listed: 2, clean: 1, unflushed: 1 });
    expect(rows.map((r) => r.reason)).toEqual([null, "not_in_store"]);
  });

  test("a snapshot of this copy in the listing is the only proof of a flush", async () => {
    mk(id(1));
    expect(await totals({ snapshot: async () => dirty(), listStore: listed(snapshot(SHA)) })).toMatchObject({ flushed: 1, unflushed: 0 });
    for (const [why, ref] of [
      ["another sha", snapshot(SHA2)],
      ["another generation", snapshot(SHA, OLDER)],
      ["another host", snapshot(SHA, WEB2)],
      ["a ref that points elsewhere", { ...snapshot(SHA), sha: SHA2 }],
      ["a plain branch", { sha: SHA, name: "refs/soleur/worktrees/u/heads/main" }],
    ] as const) {
      expect(await totals({ snapshot: async () => dirty(), listStore: listed(ref) }), why).toMatchObject({ flushed: 0, unflushed: 1 });
    }
  });

  test("a restore or a discard settles the copy the work came from, and no other", async () => {
    mk(id(1));
    const at = (r: { sha: string; name: string }) => totals({ snapshot: async () => dirty(), listStore: listed(r) });
    expect(await at(receipt({ kind: "restored", dest: WEB2 }, SHA))).toMatchObject({ settled: 1, unflushed: 0 });
    expect(await at(receipt({ kind: "discarded" }, SHA))).toMatchObject({ settled: 1, unflushed: 0 });
    // web-2's receipt, and the receipt of the older copy whose work was restored into this one
    expect(await at(receipt({ kind: "discarded" }, SHA, WEB2))).toMatchObject({ settled: 0, unflushed: 1 });
    expect(await at(receipt({ kind: "restored", dest: COPY }, SHA, OLDER))).toMatchObject({ settled: 0, unflushed: 1 });
  });

  test("a copy that changed during the read is not clean, flushed or settled; a reason of its own stays", async () => {
    mk(id(1));
    for (const [read, reason, ...refs] of [
      [CLEAN, "changed_while_read"],
      [dirty(), "changed_while_read", snapshot(SHA)],
      [dirty(), "changed_while_read", receipt({ kind: "discarded" }, SHA)],
      [dirty(), "not_in_store"],
    ] as const) {
      const t = await totals({ snapshot: async () => ({ ...read, changedWhileRead: true }), listStore: listed(...refs) });
      expect([t.unflushed, rows.at(-1)?.reason]).toEqual([1, reason]);
    }
  });

  test("expired work is not settled, even while its snapshot is still listed", async () => {
    mk(id(1));
    const over = { snapshot: async () => dirty(), listStore: listed(snapshot(SHA), receipt({ kind: "expired" }, SHA)) };
    expect(await totals(over)).toMatchObject({ flushed: 0, unflushed: 1 });
    expect(rows[0].reason).toBe("expired");
    const recaptured = listed(receipt({ kind: "expired" }, SHA), snapshot(SHA, COPY, "20270101T000000Z"));
    expect(await totals({ ...over, listStore: recaptured })).toMatchObject({ flushed: 1, unflushed: 0 });
  });

  test("every working tree of a copy needs its own proof", async () => {
    mk(id(1));
    const two = read([{ kind: "main", state: "clean" }, { kind: "linked", state: "unsaved", sha: SHA }, { kind: "nested", state: "unsaved", sha: SHA2 }]);
    expect(await totals({ snapshot: async () => two, listStore: listed(snapshot(SHA)) })).toMatchObject({ unflushed: 1 });
    expect(await totals({ snapshot: async () => two, listStore: listed(snapshot(SHA), snapshot(SHA2)) })).toMatchObject({ flushed: 1, unflushed: 0 });
  });
});

describe("a failed read is never zero", () => {
  test.each<[string, Partial<CountDeps>, string]>([
    ["the store", { listStore: async () => ({ kind: "failed", reason: "store_unreadable" }) }, "store_unreadable"],
    ["the store's identity", { listStore: async () => ({ kind: "failed", reason: "store_pin_fault" }) }, "store_pin_fault"],
    ["the store, by throwing", { listStore: async () => { throw new Error("x"); } }, "store_unreadable"],
    ["the owner", { owner: async () => { throw new Error("x"); } }, "owner_unreadable"],
    ["the tree", { snapshot: async () => { throw new Error("x"); } }, "read_failed"],
    ["the tree, for a known reason", { snapshot: async () => { throw new WorktreeUnreadableError("git_dir_not_plain"); } }, "git_dir_not_plain"],
    ["one checkout", { snapshot: async () => read([{ kind: "main", state: "unreadable", reason: "index_unreadable" }]) }, "index_unreadable"],
    ["a tree with no checkout at all", { snapshot: async () => read([]) }, "read_failed"],
  ])("%s", async (_label, over, reason) => {
    mk(id(1));
    expect(await totals(over)).toMatchObject({ listed: 1, clean: 0, unflushed: 1 });
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ class: "unflushed", reason });
  });

  test("a workspace the store never held is unflushed when it has work", async () => {
    mk(id(1));
    expect(await totals({ listStore: async () => ({ kind: "absent" }), snapshot: async () => dirty() })).toMatchObject({ unflushed: 1 });
    expect(rows[0].reason).toBe("store_repo_absent");
  });

  test("an unproven root gives no number", async () => {
    mk(id(1));
    expect(await count({ rootProof: () => "root_not_mounted" })).toEqual({ status: "unknown", copy: COPY, reason: "root_not_mounted" });
    expect(await count({ rootProof: () => { throw new Error("x"); } })).toMatchObject({ status: "unknown", reason: "root_proof_failed" });
    fs.rmSync(root, { recursive: true });
    expect(await count()).toMatchObject({ status: "unknown", reason: "root_unreadable" });
  });

  test("an empty root counts zero only behind the proof", async () => {
    expect(await totals()).toMatchObject({ listed: 0, unflushed: 0 });
  });

  test("a tree that appears during the count is counted too", async () => {
    mk(id(1));
    const t = await totals({ snapshot: async ({ treeDir }) => (mk(id(2)), treeDir.endsWith(id(2)) ? dirty() : CLEAN) });
    expect(t).toMatchObject({ listed: 2, unflushed: 1 });
  });

  test("a root that never holds still gives no number", async () => {
    mk(id(1));
    let n = 1;
    expect(await count({ snapshot: async () => (mk(id(++n)), CLEAN) })).toMatchObject({ status: "unknown", reason: "listing_unstable" });
  });
});

test("unreadable markers give no number, not zero pending saves", async () => {
  mk(id(1));
  fs.writeFileSync(path.join(root, ".soleur-markers"), "not a folder");
  expect(await count()).toMatchObject({ status: "unknown", reason: "markers_unreadable" });
});

describe("what sits beside the workspaces", () => {
  test("known service entries are not trees; anything else is unflushed", async () => {
    expect(path.basename(approvedPushRoot())).toBe(".soleur-push");
    mk(".soleur-markers", ".soleur-push", "lost+found", `.dsar-export-${id(1)}-${id(2)}`, "notes", ".cron", "ABCDEF00-0000-4000-8000-000000000003");
    fs.writeFileSync(path.join(root, id(4)), "a file");
    fs.symlinkSync("/etc", path.join(root, id(5)));
    const t = await totals();
    expect(t).toMatchObject({ listed: 6, system: 3, unflushed: 6 });
    expect(new Set(rows.map((r) => r.reason))).toEqual(new Set(["unrecognised"]));
  });

  test("the cron clones are a service entry of /workspaces only", async () => {
    mk(".cron");
    expect(await totals({ copy: { host: "web-3", generation: "workspaces" } })).toMatchObject({ listed: 0, system: 1 });
  });

  test("a moved-aside copy is read as a tree of the same workspace", async () => {
    mk(`${id(1)}.orphaned-1798375708`);
    const asked: string[] = [];
    await totals({ listStore: async (w) => (asked.push(w), { kind: "listed", refs: [] }) });
    expect(asked).toEqual([id(1)]);
  });

  test("a tree without a live workspace is unflushed and its files are not read", async () => {
    mk(id(1), id(2));
    const t = await totals({
      owner: async () => ({ gone: true }),
      tombstoned: (w) => w === id(1),
      snapshot: async () => { throw new Error("must not be read"); },
    });
    expect(t).toMatchObject({ unflushed: 2 });
    expect(rows.map((r) => r.reason)).toEqual(["tombstoned", "unowned"]);
  });
});

describe("what is reported", () => {
  test("numbers outside the total, markers and sizes", async () => {
    mk(id(1), ".soleur-markers/.erased", `.soleur-markers/${id(1)}`);
    for (const f of [".erased/x", `${id(1)}/backup-pending-1`, `${id(1)}/backup-pending-2`, `${id(1)}/overlay-pending-1`]) {
      fs.writeFileSync(path.join(root, ".soleur-markers", f), "");
    }
    const t = await totals({ snapshot: async () => ({ ...CLEAN, reflogOnlyCommits: 3, ignoredEntries: 7, outsideWorktrees: 2, indexLocks: 1, tmpPacks: 2, bytes: 5_000_000 }) });
    expect(t).toMatchObject({
      unflushed: 0, reflog_only_commits: 3, outside_worktrees: 2, ignored_trees: 1, index_locks: 1, tmp_packs: 2, backup_pending: 2, overlay_pending: 1, bytes: 5_000_000,
    });
    expect(rows[0]).toMatchObject({ size: "1MB-10MB", members: "one" });
  });

  test("a row holds no id, path or sha", async () => {
    mk(id(1), "secret-folder");
    await totals({ snapshot: async () => dirty() });
    const text = JSON.stringify(rows);
    for (const s of [id(1), "secret-folder", SHA, root]) expect(text).not.toContain(s);
  });

  test("the classes add up to the trees listed, whatever they hold", async () => {
    const state = fc.constantFrom("clean", "flushed", "settled", "dirty", "unreadable", "throws", "gone", "stray");
    await fc.assert(
      fc.asyncProperty(fc.array(state, { maxLength: 12 }), async (states) => {
        for (const e of fs.readdirSync(root)) fs.rmSync(path.join(root, e), { recursive: true });
        rows = [];
        const by = new Map(states.map((s, i) => [id(i), s]));
        for (const [k, s] of by) mk(s === "stray" ? `x${k}` : k);
        const of = (p: string) => by.get(path.basename(p));
        const t = await totals({
          owner: async (w) => (by.get(w) === "gone" ? { gone: true } : { gone: false, members: 2 }),
          snapshot: async ({ treeDir }) => {
            const s = of(treeDir);
            if (s === "throws") throw new Error("x");
            if (s === "clean") return CLEAN;
            return s === "unreadable" ? read([{ kind: "main", state: "unreadable", reason: "git_failed" }]) : dirty(s === "settled" ? SHA2 : SHA);
          },
          listStore: async (w) => ({
            kind: "listed",
            refs: by.get(w) === "flushed" ? [snapshot(SHA)] : by.get(w) === "settled" ? [receipt({ kind: "discarded" }, SHA2)] : [],
          }),
        });
        const n = (...s: string[]) => states.filter((x) => s.includes(x)).length;
        expect(t.listed).toBe(states.length);
        expect(t.clean + t.flushed + t.settled + t.unflushed).toBe(states.length);
        expect([t.clean, t.flushed, t.settled]).toEqual([n("clean"), n("flushed"), n("settled")]);
        expect(rows).toHaveLength(states.length);
      }),
      { numRuns: 60 },
    );
  });
});

describe("the store listing", () => {
  test("only saved branches and tags count as saved work", async () => {
    mk(id(1));
    let saved: readonly string[] = [];
    const ns = "refs/soleur/worktrees/u";
    await totals({
      listStore: listed({ sha: SHA, name: `${ns}/heads/x` }, { sha: SHA2, name: `${ns}/tags/v1^{}` }, { sha: EMPTY, name: `${ns}/other/x` }, snapshot("c".repeat(40))),
      snapshot: async (o) => ((saved = o.savedTips), CLEAN),
    });
    expect(saved).toEqual([SHA, SHA2]);
  });
});

// ci-deploy.sh accepts a result only with exactly these fields and reasons, and the two ship separately.
test("the host script and the executor agree on fields, reasons, marker and variables", async () => {
  const here = path.resolve(__dirname, "..");
  const host = fs.readFileSync(path.join(here, "infra/ci-deploy.sh"), "utf8");
  const entry = fs.readFileSync(path.join(here, "server/worktree-flush.ts"), "utf8");
  const counter = fs.readFileSync(path.join(here, "server/worktree-flush-count.ts"), "utf8");
  const words = (text: string) => [...text.matchAll(/"([a-z_]+)"/g)].map((m) => m[1]).sort();
  const only = (text: string, re: RegExp) => {
    const all = [...text.matchAll(re)];
    expect(all, String(re)).toHaveLength(1);
    return all[0][1];
  };
  expect(words(only(host, /\(\.totals \| keys\) == \((\[[^\]]+\]) \| sort\)/g))).toEqual(Object.keys(await totals()).sort());
  expect(words(only(host, /\(\.reason \| select\(IN\(([^)]+)\)\)\)/g))).toEqual(words(only(counter, /export type CountUnknownReason =([^;]+);/g)));
  expect(only(host, /sed -n 's\/\^(\w+) \/\/p'/g)).toBe(only(entry, /stdout\.write\(`(\w+) \$\{JSON/g));
  const vars = (text: string) => [...new Set([...text.matchAll(/SOLEUR_FLUSH_(?:HOST|GENERATION|SCRATCH)\b/g)].map((m) => m[0]))].sort();
  expect(vars(host)).toEqual(vars(entry));
});
