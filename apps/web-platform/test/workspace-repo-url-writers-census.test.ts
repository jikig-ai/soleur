// #14806 (cto-ruling-pr-1b-1.md Q2): the trigger of migration 215 takes any change of repository identity for a disconnect,
// and a session start then deletes the older copy with its unsaved work. That is right for the two writers below. A third
// one, above all a handler that follows a GitHub rename or transfer (same repository, new name), would delete live work:
// change the trigger's rule before adding it here.
import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const APP = join(__dirname, "..");
const tracked = (...globs: string[]): string[] =>
  execFileSync("git", ["ls-files", "--", ...globs], { cwd: APP, encoding: "utf8" }).split("\n").filter(Boolean);
const read = (f: string): string => readFileSync(join(APP, f), "utf8");
/** The balanced argument list that starts at `open`, the index of a "(". */
function argsAt(src: string, open: number): string {
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === "(") depth++;
    else if (src[i] === ")" && --depth === 0) return src.slice(open + 1, i);
  }
  return src.slice(open + 1);
}
const withoutFilters = (args: string): string => args.replace(/match:\s*\{[^}]*\}/g, "");

/** Calls that can change workspaces.repo_url: the shared helper, and a direct update/upsert/insert on the table. */
function writesRepoUrl(src: string): boolean {
  const calls = [
    ...src.matchAll(/writeRepoColsToWorkspace\s*\(/g),
    ...src.matchAll(/from\(\s*["'`]workspaces["'`]\s*\)\s*\.(?:update|upsert|insert)\s*\(/g),
  ];
  return calls.some((m) => /\brepo_url\b\s*[:,}]/.test(withoutFilters(argsAt(src, m.index + m[0].length - 1))));
}

describe("writers of workspaces.repo_url", () => {
  it("the detector sees a value, and not a filter", () => {
    expect(writesRepoUrl('await writeRepoColsToWorkspace(s, id, { repo_url: null })')).toBe(true);
    expect(writesRepoUrl('s.from("workspaces").update({ repo_url, repo_status: "ready" }).eq("id", id)')).toBe(true);
    expect(writesRepoUrl('writeRepoColsToWorkspace(s, id, { a: 1 }, { match: { repo_url: null } })')).toBe(false);
  });

  it("only setup and disconnect write it in the app", () => {
    // A git pathspec `*` also crosses slashes; `**/` would skip the files directly under each folder.
    const files = tracked("app/*.ts", "server/*.ts", "lib/*.ts", "scripts/*.ts");
    expect(files.length).toBeGreaterThan(500);
    expect(files.filter((f) => writesRepoUrl(read(f))).sort()).toEqual([
      "app/api/repo/disconnect/route.ts",
      "app/api/repo/setup/route.ts",
    ]);
  });

  it("no migration after 215 updates it", () => {
    const later = tracked("supabase/migrations/*.sql").filter((f) => Number(f.match(/(\d+)_/)?.[1]) >= 215);
    expect(later.length).toBeGreaterThan(0);
    expect(later.filter((f) => /UPDATE\s+(?:public\.)?workspaces\b[^;]*\bSET\b[^;]*\brepo_url\s*=/i.test(read(f)))).toEqual([]);
  });
});
