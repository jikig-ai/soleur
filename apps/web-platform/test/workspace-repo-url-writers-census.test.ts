// #14806 (cto-ruling-pr-1b-1.md Q2): the trigger of migration 215 takes any change of repository identity for a disconnect,
// and a session start then deletes the older copy with its unsaved work. That is right for setup and disconnect. Another
// writer, above all a handler that follows a GitHub rename or transfer (same repository, new name), would delete live work:
// change the trigger's rule before adding it to a list below.
//
// The lists fail closed: a new file that COULD write the column fails here and has to be read, also when its payload cannot
// be judged from the source. Not seen: a table name taken from a constant that another file defines.
import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { stripSqlComments } from "./helpers/sql-lex";

const APP = join(__dirname, "..");
const tracked = (...globs: string[]): string[] =>
  execFileSync("git", ["ls-files", "--", ...globs], { cwd: APP, encoding: "utf8" }).split("\n").filter(Boolean);
const read = (f: string): string => readFileSync(join(APP, f), "utf8");

/** The top-level arguments of the call that opens at `open`, the index of a "(". Skips strings and comments. */
function callArgs(src: string, open: number): string[] {
  const args: string[] = [];
  let depth = 0;
  let cur = "";
  for (let i = open; i < src.length; i++) {
    const two = src.slice(i, i + 2);
    if (two === "//" || two === "/*") {
      const end = src.indexOf(two === "//" ? "\n" : "*/", i + 2);
      if (end < 0) break;
      i = two === "//" ? end : end + 1;
      continue;
    }
    const c = src[i];
    if (c === '"' || c === "'" || c === "`") {
      const start = i++;
      while (i < src.length && src[i] !== c) i += src[i] === "\\" ? 2 : 1;
      cur += src.slice(start, i + 1);
      continue;
    }
    if ("([{".includes(c) && depth++ === 0) continue;
    if (")]}".includes(c) && --depth === 0) return [...args, cur.trim()];
    if (c === "," && depth === 1) {
      args.push(cur.trim());
      cur = "";
    } else cur += c;
  }
  return [...args, cur.trim()];
}

type Verdict = "writes" | "opaque" | "no";
/** Judges a payload: `opaque` unless it is an object literal whose keys can all be read. */
function judge(payload: string): Verdict {
  if (!payload.startsWith("{")) return "opaque";
  if (/\brepo_url\b\s*[:,}]/.test(payload)) return "writes";
  return /\.\.\.|[{,]\s*(?:["'`]|\[)/.test(payload) ? "opaque" : "no";
}

/** Every call that can change `workspaces`: the shared helper (patch is argument 3) and a direct write on the table. */
function verdicts(src: string): Set<Verdict> {
  const found = new Set<Verdict>();
  for (const m of src.matchAll(/(?<!function )\bwriteRepoColsToWorkspace\s*(?:<[^()]*>)?\s*\(/g)) {
    found.add(judge(callArgs(src, m.index + m[0].length - 1)[2] ?? ""));
  }
  const direct =
    /from\s*(?:<[^()]*>)?\(\s*["'`]workspaces["'`]\s*\)(?:\s+as\s+[^()]+\))?\s*\.(?:update|upsert|insert)\s*(?:<[^()]*>)?\(/g;
  for (const m of src.matchAll(direct)) found.add(judge(callArgs(src, m.index + m[0].length - 1)[0] ?? ""));
  return found;
}

/** Names the table, holds a write verb and mentions the column: worth a look, whatever the shape of the call. */
const couldWrite = (src: string): boolean =>
  /["'`]workspaces["'`]|rest\/v1\/workspaces|(?:update|into)\s+(?:only\s+)?"?(?:public"?\.)?"?workspaces\b/i.test(src) &&
  /\.(?:update|upsert|insert|rpc)\s*[(<]|\bPATCH\b|\bPUT\b|\b(?:update|insert)\s/i.test(src) &&
  /\brepo_url\b/.test(src);

/** The statement-independent form for SQL: any later migration that names both is read by a person. */
const sqlNamesBoth = (sql: string): boolean => {
  const code = stripSqlComments(sql);
  return /\brepo_url\b/i.test(code) && /\bworkspaces\b/i.test(code);
};

/** Read by a person on 2026-12-29: apart from the entries marked WRITES, none changes workspaces.repo_url. */
const REVIEWED = [
  "app/api/kb/upload/route.ts",
  "app/api/repo/detect-installation/route.ts",
  "app/api/repo/disconnect/route.ts", // WRITES
  "app/api/repo/install/route.ts",
  "app/api/repo/setup/route.ts", // WRITES
  "app/api/workspace/active-repo/route.ts",
  "scripts/seed-live-verify-user.sh", // WRITES: a fixed address on the synthetic test workspace, which has no copy
  "server/agent-runner.ts",
  "server/cc-dispatcher.ts",
  "server/kb-sync-held-refresh.ts",
  "server/session-sync.ts",
  "server/workspace-repo-mirror.ts", // the helper: passes its callers' payload on
];

describe("writers of workspaces.repo_url", () => {
  // A git pathspec `*` also crosses slashes; `**/` would skip the files directly under each folder.
  const files = tracked("*.ts", "*.tsx", "*.mts", "*.mjs", "*.cjs", "*.js", "*.sh", "*.py").filter(
    (f) => !/(?:^|\/)(?:test|e2e|__tests__)\//.test(f) && !f.includes(".test.") && !f.endsWith(".d.ts"),
  );
  const matching = (p: (src: string) => boolean): string[] => files.filter((f) => p(read(f))).sort();

  it("scans the whole app", () => {
    expect(files.length).toBeGreaterThan(1_000);
    for (const dir of ["app/", "server/", "lib/", "scripts/", "infra/", "components/", "hooks/"]) {
      expect(files.some((f) => f.startsWith(dir)), dir).toBe(true);
    }
  });

  it.each<[Verdict, string]>([
    ["writes", "await writeRepoColsToWorkspace(s, id, { repo_url: null })"],
    ["writes", 's.from("workspaces").update({ repo_url, repo_status: "ready" }).eq("id", id)'],
    ["writes", 's.from("workspaces").update({ a: f(")"), repo_url: x })'],
    ["writes", 's.from("workspaces").update({ /* ) */ repo_url: x })'],
    ["writes", '(s.from("workspaces") as Chain).update({ repo_url: x })'],
    ["writes", 's.from<Row>("workspaces").upsert({ repo_url: x })'],
    ["opaque", "writeRepoColsToWorkspace(s, id, cols)"],
    ["opaque", "writeRepoColsToWorkspace(s, id, { ...cols })"],
    ["opaque", 's.from("workspaces").update(patch)'],
    ["opaque", 's.from("workspaces").insert([row])'],
    ["opaque", 's.from("workspaces").update({ "repo_url": x })'],
    ["opaque", 's.from("workspaces").update({ [col]: x })'],
    ["no", "writeRepoColsToWorkspace(s, id, { a: 1 }, { match: { repo_url: null } })"],
    ["no", 's.from("workspaces").update({ name: x }).eq("repo_url", y)'],
  ])("the detector says %s for %s", (want, src) => {
    expect([...verdicts(src)]).toEqual([want]);
  });

  it("only setup and disconnect write it, and only the helper takes a payload that cannot be read", () => {
    expect(matching((s) => verdicts(s).has("writes"))).toEqual([
      "app/api/repo/disconnect/route.ts",
      "app/api/repo/setup/route.ts",
    ]);
    expect(matching((s) => verdicts(s).has("opaque"))).toEqual(["server/workspace-repo-mirror.ts"]);
  });

  it("every file that uses the helper was read", () => {
    expect(matching((s) => /\bwriteRepoColsToWorkspace\b/.test(s))).toEqual([
      "app/api/repo/detect-installation/route.ts", // installation id, guarded by the address
      "app/api/repo/disconnect/route.ts", // WRITES: null
      "app/api/repo/install/route.ts", // installation id
      "app/api/repo/setup/route.ts", // WRITES: the chosen repository
      "server/inngest/functions/cron-workspace-sync-health.ts", // installation id, guarded by the address
      "server/session-sync.ts", // sync time
      "server/workspace-repo-mirror.ts", // the helper
    ]);
  });

  it("every file that could write it was read", () => {
    expect(matching(couldWrite)).toEqual(REVIEWED);
  });

  it("no migration from 215 on names it, except 215", () => {
    expect(sqlNamesBoth("-- repo_url; workspaces\nSELECT 1;")).toBe(false);
    expect(sqlNamesBoth("UPDATE ONLY public.workspaces SET (repo_url) = ROW(1);")).toBe(true);
    const later = tracked("supabase/migrations/*.sql").filter((f) => Number(f.match(/(\d+)_/)?.[1]) >= 215);
    // A repeat of 163 (same repository, other spelling) is harmless: add it here after checking it against the trigger.
    expect(later.filter((f) => sqlNamesBoth(read(f)))).toEqual([
      "supabase/migrations/215_workspace_repo_disconnected_at.sql",
    ]);
  });
});
