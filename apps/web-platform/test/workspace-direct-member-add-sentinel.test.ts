// R4-2 (PR #13387 fix round 4): account-delete's step-3.0 call (revoke_invitations_and_read_members, migration
// 197) closes the INVITATION-ACCEPT path into a workspace whose owner is being erased. Two other paths add a member
// directly: invite_workspace_member (mig 058/063) and add_workspace_member_attestation. A member added through them
// after the step-3.0 read is caught only later, by finalize's retain mark. This sentinel keeps those paths narrow:
// the RPC names may appear only in their wrapper (server/workspace-membership.ts for invite_workspace_member;
// add_workspace_member_attestation has no wrapper, so no TS caller at all), and the invite wrapper itself has no
// caller yet. A new caller must be reviewed against the erasure race before it is allow-listed here.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative, resolve } from "node:path";
import { describe, expect, test } from "vitest";

const ROOT = resolve(__dirname, "..");
const DIRS = ["server", "app", "lib"];
const WRAPPERS: Record<string, string[]> = {
  invite_workspace_member: ["server/workspace-membership.ts"],
  add_workspace_member_attestation: [],
};
/** Callers of the invite wrapper reviewed against the erasure race (none today). */
const INVITE_WRAPPER_CALLERS: string[] = [];

const strip = (src: string) => src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/[^\n]*/g, "$1");

function sources(): { path: string; code: string }[] {
  const out: { path: string; code: string }[] = [];
  const walk = (dir: string) => {
    for (const name of readdirSync(dir)) {
      if (name === "node_modules" || name.startsWith(".")) continue;
      const p = join(dir, name);
      if (statSync(p).isDirectory()) walk(p);
      else if (/\.(ts|tsx|js|mjs)$/.test(name) && !/\.test\.tsx?$/.test(name)) {
        out.push({ path: relative(ROOT, p), code: strip(readFileSync(p, "utf8")) });
      }
    }
  };
  for (const d of DIRS) walk(join(ROOT, d));
  return out;
}

describe("R4-2: direct member-add RPCs are called only through their wrappers", () => {
  const files = sources();

  test("the scan sees the tree (positive control: the invite wrapper's own call is found)", () => {
    expect(files.length).toBeGreaterThan(50);
    const wrapper = files.find((f) => f.path === "server/workspace-membership.ts");
    expect(wrapper?.code).toMatch(/\.rpc\(\s*["'`]invite_workspace_member["'`]/);
  });

  for (const [rpc, allowed] of Object.entries(WRAPPERS)) {
    test(`${rpc} appears only in ${allowed.length ? allowed.join(", ") : "no TS file"}`, () => {
      const re = new RegExp(`["'\`]${rpc}["'\`]`);
      const callers = files.filter((f) => re.test(f.code)).map((f) => f.path);
      expect(callers.sort()).toEqual([...allowed].sort());
    });
  }

  test("inviteWorkspaceMember has no caller outside its own module (a new one is reviewed against the erasure race)", () => {
    const callers = files
      .filter((f) => f.path !== "server/workspace-membership.ts" && /\binviteWorkspaceMember\s*\(/.test(f.code))
      .map((f) => f.path);
    expect(callers.sort()).toEqual([...INVITE_WRAPPER_CALLERS].sort());
  });
});
