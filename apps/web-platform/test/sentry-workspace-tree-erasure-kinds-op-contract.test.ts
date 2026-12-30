import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, it, expect } from "vitest";
import { TICK_FAILED_REASONS, WORKSPACE_TREE_ERASURE_KINDS } from "../server/workspace-tree-erasure-reconciler";
import { WORKSPACE_TREE_ERASURE_OP } from "../server/workspace-reap-error";

// Cross-artifact contract (#13364, CTO B-2): every `kind` the cross-host workspace-tree erasure path emits
// rides the EXISTING op `workspace-tree-erasure`, which `sentry_alert.art17_workspace_tree_erasure_incomplete`
// emails on with an op-ONLY filter. No new rule. A rule edit that adds a feature/kind filter, or an emitter
// that moves a kind to another op, would dark the page while every handler test stays green. The kinds are
// DERIVED from the emitters' source, not restated.

const root = join(__dirname, "..");
const read = (rel: string): string => readFileSync(join(root, rel), "utf8");
const stripHcl = (t: string): string =>
  t
    .split("\n")
    .map((l) => {
      let inStr = false;
      for (let i = 0; i < l.length; i++) {
        const c = l[i];
        if (c === '"' && l[i - 1] !== "\\") inStr = !inStr;
        if (!inStr && (c === "#" || (c === "/" && l[i + 1] === "/"))) return l.slice(0, i);
      }
      return l;
    })
    .join("\n");
const stripJs = (t: string): string => t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|\s)\/\/.*$/gm, "$1");

function ruleBlock(tf: string, name: string): string {
  const start = tf.indexOf(`resource "sentry_alert" "${name}" {`);
  if (start < 0) return "";
  let depth = 0;
  for (let i = tf.indexOf("{", start); i < tf.length; i++) {
    if (tf[i] === "{") depth++;
    else if (tf[i] === "}" && --depth === 0) return tf.slice(start, i + 1);
  }
  return "";
}

/** The rule routes EVERY event with op=<op>: one filter, a single op-eq condition, an email action. */
function routesEveryKindOf(block: string, op: string): boolean {
  const conditions = [...block.matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => m[1].replace(/\s+/g, " ").trim());
  return (
    /enabled\s*=\s*true/.test(block) &&
    conditions.length === 1 &&
    conditions[0] === `key = "op", match = "eq", value = "${op}"` &&
    /event_frequency_count\s*=\s*\{\s*interval\s*=\s*"1h",\s*value\s*=\s*0\s*\}/.test(block) &&
    /email\s*=\s*\{/.test(block)
  );
}

const tf = stripHcl(read("infra/sentry/issue-alerts.tf"));
const block = ruleBlock(tf, "art17_workspace_tree_erasure_incomplete");
const reconciler = stripJs(read("server/workspace-tree-erasure-reconciler.ts"));
const orphanSweep = stripJs(read("server/workspace-tree-orphan-sweep.ts"));
const accountDelete = stripJs(read("server/account-delete.ts"));
const ledger = stripJs(read("server/workspace-tree-erasure-ledger.ts"));
const staleCopy = stripJs(read("server/stale-workspace-copy.ts"));

/** kind literals the emitters actually pass (`emit(deps, "<kind>"`, `emitOncePerProcess(deps, st, "<kind>"`, tier vars, `kind: "<kind>"`). */
const emittedKinds = (() => {
  const set = new Set<string>();
  for (const m of reconciler.matchAll(/\bemit\(deps,\s*"([a-z0-9-]+)"/g)) set.add(m[1]);
  for (const m of reconciler.matchAll(/emitOncePerProcess\(deps,\s*st,\s*"([a-z0-9-]+)"/g)) set.add(m[1]);
  for (const m of reconciler.matchAll(/emitAtMostEvery\([^)]*?,\s*"([a-z0-9-]+)",\s*"/g)) set.add(m[1]);
  for (const m of reconciler.matchAll(/\?\s*"(escalation-\d+d)"\s*:\s*"(escalation-\d+d)"/g)) {
    set.add(m[1]);
    set.add(m[2]);
  }
  for (const m of accountDelete.matchAll(/tags:\s*\{\s*kind:\s*"([a-z0-9-]+)"/g)) set.add(m[1]);
  for (const m of ledger.matchAll(/tags:\s*\{\s*kind:\s*"([a-z0-9-]+)"/g)) set.add(m[1]);
  for (const m of staleCopy.matchAll(/tags:\s*\{\s*kind:\s*"([a-z0-9-]+)"/g)) set.add(m[1]);
  for (const m of orphanSweep.matchAll(/emitSweepSentry\([^)]*?,\s*"([a-z0-9-]+)"\s*,/g)) set.add(m[1]);
  return [...set].sort();
})();

const orphanSweepKinds = (() => {
  const set = new Set<string>();
  for (const m of orphanSweep.matchAll(/emitSweepSentry\([^)]*?,\s*"([a-z0-9-]+)"\s*,/g)) set.add(m[1]);
  return [...set].sort();
})();

describe("art17_workspace_tree_erasure_incomplete routes every workspace-tree erasure kind", () => {
  it("the rule exists, is op-only on workspace-tree-erasure, re-pages per event and emails", () => {
    expect(block).not.toBe("");
    expect(routesEveryKindOf(block, WORKSPACE_TREE_ERASURE_OP)).toBe(true);
    expect(WORKSPACE_TREE_ERASURE_OP).toBe("workspace-tree-erasure");
  });

  it("the closed kind set is exactly the plan's nine, the PR #13387 review's four and the leftover of #14806", () => {
    expect([...WORKSPACE_TREE_ERASURE_KINDS].sort()).toEqual(
      [
        "escalation-20d",
        "escalation-28d",
        "identity-unverified",
        "ledger-write-failed",
        // #14806: a session start could not delete a leftover copy
        "leftover-not-deleted",
        // PR #13387 review: account-delete (CLO co-member ruling, E1), the ledger (E5) and the reconciler (E7)
        "membership-read-failed",
        "pepper-unset",
        "tick-failed",
        "request-stale-owner",
        // R4-5: finalize marked a request retained because a member joined after account-delete's last read
        "request-retained-late-member",
        "roster-empty",
        "roster-mismatch",
        "root-unverified",
        "table-absent",
      ].sort(),
    );
  });

  it("every kind is emitted by an emitter (none is dead), and no emitter uses a kind outside the set", () => {
    expect(emittedKinds).toEqual([...WORKSPACE_TREE_ERASURE_KINDS].sort());
  });

  it("every emitter sends its kind under the rule's op (never another op)", () => {
    expect(reconciler).toMatch(/op:\s*WORKSPACE_TREE_ERASURE_RECONCILER_OP,/);
    expect(reconciler).toMatch(/export const WORKSPACE_TREE_ERASURE_RECONCILER_OP = WORKSPACE_TREE_ERASURE_OP;/);
    for (const kind of ["ledger-write-failed", "membership-read-failed"]) {
      expect(accountDelete).toMatch(
        new RegExp(`op:\\s*ART17_WORKSPACE_TREE_ERASURE_OP,\\s*tags:\\s*\\{\\s*kind:\\s*"${kind}"\\s*\\}`),
      );
    }
    expect(ledger).toMatch(/op:\s*WORKSPACE_TREE_ERASURE_OP,\s*tags:\s*\{\s*kind:\s*"pepper-unset"\s*\}/);
    // `null`: an Error would be captured first by the logger, without these tags (#8629), and the rule could never match.
    expect(staleCopy).toMatch(
      /reportSilentFallback\(null,\s*\{\s*feature:\s*FEATURE,\s*op:\s*WORKSPACE_TREE_ERASURE_OP,\s*tags:\s*\{\s*kind:\s*"leftover-not-deleted"\s*\}/,
    );
    expect(accountDelete).toMatch(/export const ART17_WORKSPACE_TREE_ERASURE_OP = WORKSPACE_TREE_ERASURE_OP;/);
    expect(orphanSweep).toMatch(/op:\s*WORKSPACE_TREE_ERASURE_RECONCILER_OP,/);
    expect(orphanSweepKinds).toEqual(["root-unverified", "tick-failed"]);
  });

  it("retained-members-remain is an expected outcome: one plain stdout line only, never a kind under the paging op", () => {
    // The op-only rule emails on EVERY event under the op, so a Sentry event here would page an Art. 17 alarm on
    // every shared-workspace deletion.
    expect(WORKSPACE_TREE_ERASURE_KINDS as readonly string[]).not.toContain("retained-members-remain");
    expect(accountDelete).not.toMatch(/kind:\s*"retained-members-remain"\s*\}/);
    // A plain non-JSON stdout line: vector.toml drops pino JSON below level 40, so a log.info line never reached
    // Better Stack (review round 2).
    expect(accountDelete).toMatch(
      /process\.stdout\.write\(\s*`workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=\$\{idHashPrefix\(userId\)\} phase=\$\{phase\}\\n`/,
    );
    expect(accountDelete).not.toMatch(/log\.info\(\s*\{\s*kind:\s*"retained-members-remain"/);
  });

  it("negative controls: an added kind/feature filter, a wrong op or a dropped re-page trigger fail the helper", () => {
    const withKind = block.replace(
      /(conditions\s*=\s*\[)/,
      '$1\n        { tagged_event = { key = "kind", match = "eq", value = "escalation-20d" } },',
    );
    expect(routesEveryKindOf(withKind, WORKSPACE_TREE_ERASURE_OP)).toBe(false);
    expect(routesEveryKindOf(block, "workspace-tree-erasure-x")).toBe(false);
    expect(routesEveryKindOf(block.replace(/\{ event_frequency_count[^\n]*\n/, ""), WORKSPACE_TREE_ERASURE_OP)).toBe(false);
  });
});

// R5-11 (PR #13387 review round 5): the reconciler runbook is the operator's only key to a tick line, a Sentry event
// and its `extra.cause`. Every closed word the code can emit must appear backticked there, so a new reason, kind or
// cause cannot ship undocumented. The exported sets are imported; the rest are DERIVED from the emitters' source.
const runbookPath = join(root, "..", "..", "knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md");
const runbook = readFileSync(runbookPath, "utf8");
const statusProbe = read("scripts/workspace-tree-erasure-status.sh");
const quoted = (t: string): string[] => [...t.matchAll(/"([a-z0-9_-]+)"/g)].map((m) => m[1]);

/** `reasons=` words: the tick-failed set, every `reasons.add("<w>")`, the escalation pair, the unverified line's
 *  literal list, every quoted word of a root-proof `{ ok: false, reason: ... }` (ternaries included; added through
 *  `reasons.add(proof.reason)`), and the probe's own `${reasons:-<w>}` defaults. */
const reasonWords = (() => {
  const set = new Set<string>(TICK_FAILED_REASONS);
  for (const m of reconciler.matchAll(/reasons\.add\(\s*"([a-z0-9_]+)"\s*\)/g)) set.add(m[1]);
  for (const m of reconciler.matchAll(/\?\s*"(escalation_\d+d)"\s*:\s*"(escalation_\d+d)"/g)) {
    set.add(m[1]);
    set.add(m[2]);
  }
  for (const m of reconciler.matchAll(/lineReasons\s*=\s*\[([^\]]*)\]/g)) quoted(m[1]).forEach((w) => set.add(w));
  for (const m of reconciler.matchAll(/\{\s*ok:\s*false,\s*reason:\s*([^}]+)\}/g)) quoted(m[1]).forEach((w) => set.add(w));
  for (const m of statusProbe.matchAll(/\$\{reasons:-([a-z0-9_]+)\}/g)) set.add(m[1]);
  for (const m of orphanSweep.matchAll(/\breason=([a-z0-9_]+)\b/g)) set.add(m[1]);
  for (const m of orphanSweep.matchAll(/\b(?:reason|pauseReason)\s*=\s*([^;\n]+)/g)) quoted(m[1]).forEach((w) => set.add(w));
  for (const m of orphanSweep.matchAll(/reasons\.add\(\s*"([a-z0-9_]+)"\s*\)/g)) set.add(m[1]);
  for (const m of orphanSweep.matchAll(/emitAbort\([^,]+,\s*[^,]+,\s*[^,]+,\s*"([a-z0-9_]+)"\)/g)) set.add(m[1]);
  return [...set].sort();
})();

/** Closed `extra.cause` / `extra.phase` words: account-delete's membership-read causes and phases, the ledger's
 *  request-write causes, orphan-sweep's fs causes, and causeOf's one fixed word. */
const causeWords = (() => {
  const set = new Set<string>();
  for (const m of accountDelete.matchAll(/\bcause:\s*([^,}\n]+)/g)) quoted(m[1]).forEach((w) => set.add(w));
  for (const m of accountDelete.matchAll(/(?:refuseOnMembershipRead|logRetained)\(\s*userId,\s*(?:[a-zA-Z]+,\s*)?"([a-z-]+)"\s*\)/g)) {
    set.add(m[1]);
  }
  for (const m of ledger.matchAll(/\bcause:\s*("[a-z_]+"(?:\s*\|\s*"[a-z_]+")+)/g)) quoted(m[1]).forEach((w) => set.add(w));
  for (const m of reconciler.matchAll(/WorkspaceTreeLedgerAbsentError\)\s*return\s*"([a-z_]+)"/g)) set.add(m[1]);
  for (const m of orphanSweep.matchAll(/\bcause:\s*"([a-z0-9_]+)"/g)) set.add(m[1]);
  return [...set].sort();
})();

/** R6-13: the status probe's verdict words, every `RECONCILER_<WORD>` the script prints (comment lines stripped, so a
 *  header that names a retired verdict does not count). */
const verdictWords = (() => {
  const code = statusProbe
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");
  return [...new Set([...code.matchAll(/\bRECONCILER_[A-Z_]+\b/g)].map((m) => m[0]))].sort();
})();

const undocumented = (doc: string, words: readonly string[]): string[] => words.filter((w) => !doc.includes(`\`${w}\``));

describe("the reconciler runbook documents every closed word the erasure path emits (R5-11)", () => {
  it("the derivations see the words they must (non-vacuity)", () => {
    for (const w of ["retained_late_member", "identity_unverified", "escalation_20d", "escalation_28d", "stale_owner"]) {
      expect(reasonWords).toContain(w);
    }
    for (const w of ["workspaces_root_empty_unmapped", "workspaces_root_mountinfo_unreadable", "proof_threw", "root_skipped", "unknown", "paused"]) {
      expect(reasonWords).toContain(w);
    }
    for (const w of ["revoke_read_absent", "revoke_read_threw", "malformed", "threw", "pre-delete", "pre-reap", "timeout", "ledger_absent", "readdir_failed", "lstat_failed"]) {
      expect(causeWords).toContain(w);
    }
    expect(reasonWords.length).toBeGreaterThanOrEqual(26);
    expect(causeWords.length).toBeGreaterThanOrEqual(13);
    expect(verdictWords).toEqual(
      ["RECONCILER_DEGRADED", "RECONCILER_OK", "RECONCILER_PAUSED", "RECONCILER_ROOT_UNVERIFIED", "RECONCILER_STALE"].sort(),
    );
  });

  it("every status probe verdict word appears backticked (R6-13)", () => {
    expect(undocumented(runbook, verdictWords)).toEqual([]);
  });

  it("every Sentry kind appears backticked", () => {
    expect(undocumented(runbook, WORKSPACE_TREE_ERASURE_KINDS)).toEqual([]);
  });

  it("every reasons= word appears backticked", () => {
    expect(undocumented(runbook, reasonWords)).toEqual([]);
  });

  it("every closed cause and phase word appears backticked", () => {
    expect(undocumented(runbook, causeWords)).toEqual([]);
  });

  it("negative control: a runbook missing one word, or naming it unbackticked, fails the check", () => {
    const word = "retained_late_member";
    expect(undocumented(runbook.split(`\`${word}\``).join(""), reasonWords)).toEqual([word]);
    expect(undocumented(runbook.split(`\`${word}\``).join(word), reasonWords)).toEqual([word]);
    const verdict = "RECONCILER_DEGRADED";
    expect(undocumented(runbook.split(`\`${verdict}\``).join(verdict), verdictWords)).toEqual([verdict]);
  });
});

// R8-10 (PR #13387 review round 8): every DELETE the runbook prescribes against production carries its guard. A
// request row is removed only while its owner's rows still exist (the deletion did not complete) and, before
// 196.down, only while it is not retained; nothing else of the ledger is deleted on prd. The one unguarded,
// whole-table delete is the shared-dev cleanup, and it must run with `-c dev`.
const OWNER_ROWS_PRESENT = [
  "EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id)",
  "EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id)",
];
type RunbookDelete = { config: string; table: string; stmt: string };

function runbookDeletes(doc: string): RunbookDelete[] {
  const out: RunbookDelete[] = [];
  let fenced = false;
  for (const line of doc.split("\n")) {
    if (/^\s*```/.test(line)) {
      fenced = !fenced;
      continue;
    }
    if (!fenced) continue;
    const config = /doppler run -p soleur -c ([a-z_]+)/.exec(line)?.[1] ?? "";
    for (const m of line.matchAll(/DELETE FROM ([\w.]+)([^"]*)/g)) out.push({ config, table: m[1], stmt: m[0] });
  }
  return out;
}

function deleteGuardViolations(doc: string): string[] {
  const bad: string[] = [];
  for (const d of runbookDeletes(doc)) {
    const where = /\sWHERE\s/.test(d.stmt);
    if (d.config === "dev") continue; // the shared-dev block: dev's own test rows
    if (d.config !== "prd") bad.push(`not run against a named config: ${d.stmt}`);
    if (!where) bad.push(`unguarded: ${d.stmt}`);
    if (d.table === "public.workspace_tree_erasure_requests") {
      for (const g of OWNER_ROWS_PRESENT) if (!d.stmt.includes(g)) bad.push(`missing owner-rows-present check ${g}`);
      if (!d.stmt.includes("r.retained_reason IS NULL")) bad.push("missing r.retained_reason IS NULL");
      if (d.stmt.includes("workspace_members")) bad.push("co-member condition (R8-10 dropped it)");
    } else if (d.table === "public.workspace_tree_erasure_hosts") {
      if (!/WHERE host_key = '[^']+'/.test(d.stmt)) bad.push(`hosts delete not keyed by host: ${d.stmt}`);
    } else if (d.table === "public._schema_migrations") {
      if (!/WHERE filename = '\d+_[a-z_]+\.sql'/.test(d.stmt)) bad.push(`tracking-row delete not keyed by file: ${d.stmt}`);
    } else {
      bad.push(`no prd delete is prescribed for ${d.table}`);
    }
  }
  return bad;
}

describe("the runbook's production deletes carry their guards (R8-10)", () => {
  const deletes = runbookDeletes(runbook);

  it("non-vacuity: the derivation sees the prd request delete and the dev-only cleanup", () => {
    expect(deletes.some((d) => d.config === "prd" && d.table === "public.workspace_tree_erasure_requests")).toBe(true);
    expect(deletes.filter((d) => !/\sWHERE\s/.test(d.stmt)).map((d) => d.table).sort()).toEqual(
      ["public.workspace_tree_erasure_counts", "public.workspace_tree_erasure_done", "public.workspace_tree_erasure_requests"].sort(),
    );
  });

  it("every prd DELETE carries its guard conjuncts", () => {
    expect(deleteGuardViolations(runbook)).toEqual([]);
  });

  it("the whole-table cleanup runs only with -c dev", () => {
    for (const d of deletes.filter((x) => !/\sWHERE\s/.test(x.stmt))) expect(d.config).toBe("dev");
  });

  it("negative controls: a dropped guard, a co-member condition or the dev cleanup on prd fails the check", () => {
    const req = deletes.find((d) => d.config === "prd" && d.table === "public.workspace_tree_erasure_requests")!.stmt;
    expect(deleteGuardViolations(runbook.replace(req, req.replace("r.retained_reason IS NULL AND ", "")))).toEqual([
      "missing r.retained_reason IS NULL",
    ]);
    expect(deleteGuardViolations(runbook.replace(req, req.replace(`${OWNER_ROWS_PRESENT[0]} OR `, "")))).toEqual([
      `missing owner-rows-present check ${OWNER_ROWS_PRESENT[0]}`,
    ]);
    const withMember = req.replace(
      "r.retained_reason IS NULL AND ",
      "r.retained_reason IS NULL AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id) AND ",
    );
    expect(deleteGuardViolations(runbook.replace(req, withMember))).toEqual(["co-member condition (R8-10 dropped it)"]);
    const devLine = runbook.split("\n").find((l) => l.includes('-c "DELETE FROM public.workspace_tree_erasure_done"'))!;
    expect(deleteGuardViolations(runbook.replace(devLine, devLine.replace("-c dev", "-c prd")))).toEqual(
      expect.arrayContaining([
        "unguarded: DELETE FROM public.workspace_tree_erasure_done",
        "unguarded: DELETE FROM public.workspace_tree_erasure_counts",
      ]),
    );
  });
});
