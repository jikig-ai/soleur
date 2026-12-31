// The redeploy reap (`reap_worktrees_generations`, infra/ci-deploy.sh) copies the git-data marker layout as shell
// literals: `<gen>/worktrees` (the app's WORKTREE_ROOT), `.soleur-markers`, `backup-pending-*` and the `.erased`
// tombstone directory (#13975, CTO R4, CLO M1/M2). A rename on either side would make the reap read no markers and
// delete the only copy of unsaved work, or miss an erasure tombstone. This test pins each literal to the TS constant.

import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { basename, join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  CARRIED_MARKER_PREFIX,
  CARRY_PENDING_LIVE_MARKER_PREFIX,
  CARRY_PENDING_MARKER_PREFIX,
  CARRY_STRANDED_MARKER,
  GIT_DATA_ERASURE_TOMBSTONE_DIRNAME,
  GIT_DATA_MARKER_DIRNAME,
  GIT_DATA_MARKER_KINDS,
  LAST_SESSION_MARKER,
  workspaceErasureTombstoneName,
} from "../server/git-data-markers";
import { DSAR_EXPORT_TEMP_PREFIX } from "../server/dsar-workspace-source";
import { approvedPushRoot } from "../server/git-hardened-env";
import { WORKTREE_ROOT_DEFAULT } from "../server/worktree-root-default";

const CI_DEPLOY = readFileSync(join(__dirname, "..", "infra", "ci-deploy.sh"), "utf8");

/** The single-line `-c` script of the soleur-worktrees-reap container. */
function reapScript(src: string): string {
  const fn = src.slice(src.indexOf("reap_worktrees_generations() {"));
  const m = /"\$VERIFIED_REF" -c '([^']*)' 200>&-/.exec(fn);
  if (!m) throw new Error("reap -c script not found in ci-deploy.sh");
  return m[1]!;
}

/** Every literal the reap copies from the TS side, compared with the TS value. Returns the mismatches. */
function literalDrift(src: string): string[] {
  const s = reapScript(src);
  const drift: string[] = [];
  const want = (what: string, got: string | undefined, expected: string) => {
    if (got !== expected) drift.push(`${what}: ci-deploy.sh has ${JSON.stringify(got)}, TS has ${JSON.stringify(expected)}`);
  };

  const wtSub = /wt="\$d\/([^"]+)"/.exec(s)?.[1];
  for (const side of ["CANARY", "PROD"]) {
    const mount = new RegExp(`-v "\\$\\{${side}_WORKTREE_DIR\\}/([^:"]+):([^"]+)"`).exec(src);
    want(`${side} mount subdir vs reap <gen>/<subdir>`, mount?.[1], wtSub ?? "<reap wt missing>");
    want(`${side} mount target vs WORKTREE_ROOT_DEFAULT`, mount?.[2], WORKTREE_ROOT_DEFAULT);
  }
  want("reap marker dir (pm)", /pm="\$wt\/([^"]+)"/.exec(s)?.[1], GIT_DATA_MARKER_DIRNAME);

  const te = /te="\$g\/([^/"]+)\/([^/"]+)\/([^/"]+)"/.exec(s);
  want("tombstone path <gen>/<subdir>", te?.[1], wtSub ?? "<reap wt missing>");
  want("tombstone path marker dir", te?.[2], GIT_DATA_MARKER_DIRNAME);
  want("tombstone path tombstone dir", te?.[3], GIT_DATA_ERASURE_TOMBSTONE_DIRNAME);

  const kinds = [...s.matchAll(/-name "([a-z-]+)-\*"/g)].map((m) => m[1]);
  want("marker kind the reap retains on", kinds.length === 1 && (GIT_DATA_MARKER_KINDS as readonly string[]).includes(kinds[0]!) ? kinds[0] : kinds.join(","), "backup-pending");

  // Both retaining arms delete the export temp dirs and the private copies of approved pushes (#14597), whatever else they keep.
  const alwaysDeleted = [...s.matchAll(/case "\$n" in (\.[^)]+)\)/g)].map((m) => m[1]);
  const always = `${DSAR_EXPORT_TEMP_PREFIX}*|${basename(approvedPushRoot())}`;
  want("names deleted in both retaining arms", alwaysDeleted.join(" "), `${always} ${always}`);

  // Every dot name the reap special-cases inside a generation is one of the two TS directory names.
  const dotNames = new Set([...s.matchAll(/"\$n" !?= (\.[a-z-]+)/g)].map((m) => m[1]));
  want(
    "special-cased dot names",
    [...dotNames].sort().join(","),
    [GIT_DATA_MARKER_DIRNAME, GIT_DATA_ERASURE_TOMBSTONE_DIRNAME].sort().join(","),
  );
  if (!/tr "\[:upper:\]" "\[:lower:\]"/.test(s) || !/\| sha256sum \| cut -c1-64/.test(s)) {
    drift.push("tombstone hash: the reap no longer lowercases then sha256sums the ws name");
  }
  return drift;
}

/** The root helper that marks and moves the copies (#14806). */
function carryHelper(src: string): string {
  const m = /^readonly CARRY_HELPER_SH='\n([^']*)'$/m.exec(src);
  if (!m) throw new Error("CARRY_HELPER_SH not found in ci-deploy.sh");
  return m[1]!;
}

/** The names that the carry step and the application, or the carry step and the reap, have to spell alike. */
function carryDrift(src: string): string[] {
  const helper = carryHelper(src);
  const reap = reapScript(src);
  const needs: [string, string, string][] = [
    ["helper", helper, `/${GIT_DATA_MARKER_DIRNAME}/${GIT_DATA_ERASURE_TOMBSTONE_DIRNAME}"`],
    ["helper", helper, `pm=$w/${GIT_DATA_MARKER_DIRNAME}`],
    ["helper", helper, '"$m"/backup-pending-*'],
    ["helper", helper, `"$nm/${CARRIED_MARKER_PREFIX}$first"`],
    ["helper", helper, `/"$n"/${CARRIED_MARKER_PREFIX}*`],
    ["helper", helper, `"$nm/${LAST_SESSION_MARKER}"`],
    ["helper", helper, `there "$nr/.soleur-markers/$n/${CARRY_STRANDED_MARKER}"`],
    ["helper", helper, `mark=${CARRY_PENDING_MARKER_PREFIX.slice(0, -1)} `],
    ["helper", helper, `mark=${CARRY_PENDING_LIVE_MARKER_PREFIX.slice(0, -1)} `],
    ["helper", helper, `"$m/$mark-$CARRY_ID"`],
    ["reap", reap, `-name "${CARRY_PENDING_MARKER_PREFIX}\${CARRY_ID:-none}"`],
    ["reap", reap, `-name "${CARRY_PENDING_LIVE_MARKER_PREFIX}\${CARRY_ID:-none}"`],
    ["reap", reap, `"${CARRY_PENDING_LIVE_MARKER_PREFIX}$CARRY_ID"`],
  ];
  return needs.filter(([, text, want]) => !text.includes(want)).map(([where, , want]) => `${where}: ${want}`);
}

describe("the names of the carry step match the TS constants (#14806)", () => {
  it("every carry name is spelled alike", () => {
    expect(carryDrift(CI_DEPLOY)).toEqual([]);
  });

  it.each([".soleur-markers", ".erased", "backup-pending-", "carried-", "last-session", "carry-stranded", "carry-pending", "carry-pending-live"])(
    "goes red when %s is renamed in ci-deploy.sh only",
    (name) => {
      expect(carryDrift(CI_DEPLOY.split(name).join(`${name.slice(0, -2)}zz`))).not.toEqual([]);
    },
  );
});

describe("ci-deploy.sh reap literals match the TS marker constants (#13975)", () => {
  it("no drift", () => {
    expect(literalDrift(CI_DEPLOY)).toEqual([]);
  });

  it("the tombstone name is the sha256 hex of the lowercased id, as the reap computes it", () => {
    expect(workspaceErasureTombstoneName("WS-T")).toBe(createHash("sha256").update("ws-t").digest("hex"));
  });

  it.each([
    ["the marker dir", ".soleur-markers", ".soleur-markerz"],
    ["the tombstone dir", ".erased", ".erazed"],
    ["the marker kind", '"backup-pending-*"', '"backup-needed-*"'],
    ["the parent of the approved-push copies", "|.soleur-push)", "|.soleur-pusj)"],
    ["the <gen>/worktrees subdir", 'wt="$d/worktrees"', 'wt="$d/worktreez"'],
    ["the app mount target", ":/var/lib/soleur/worktrees", ":/var/lib/soleur/worktreez"],
  ])("goes red when %s is renamed in ci-deploy.sh only", (_what, from, to) => {
    expect(CI_DEPLOY.includes(from)).toBe(true);
    expect(literalDrift(CI_DEPLOY.split(from).join(to))).not.toEqual([]);
  });
});
