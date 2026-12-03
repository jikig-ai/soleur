import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, it, expect } from "vitest";
import { WORKSPACE_TREE_ERASURE_KINDS } from "../server/workspace-tree-erasure-reconciler";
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
const accountDelete = stripJs(read("server/account-delete.ts"));
const ledger = stripJs(read("server/workspace-tree-erasure-ledger.ts"));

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
  return [...set].sort();
})();

describe("art17_workspace_tree_erasure_incomplete routes every workspace-tree erasure kind", () => {
  it("the rule exists, is op-only on workspace-tree-erasure, re-pages per event and emails", () => {
    expect(block).not.toBe("");
    expect(routesEveryKindOf(block, WORKSPACE_TREE_ERASURE_OP)).toBe(true);
    expect(WORKSPACE_TREE_ERASURE_OP).toBe("workspace-tree-erasure");
  });

  it("the closed kind set is exactly the plan's nine plus the PR #13387 review's four", () => {
    expect([...WORKSPACE_TREE_ERASURE_KINDS].sort()).toEqual(
      [
        "escalation-20d",
        "escalation-28d",
        "identity-unverified",
        "ledger-write-failed",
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
    expect(accountDelete).toMatch(/export const ART17_WORKSPACE_TREE_ERASURE_OP = WORKSPACE_TREE_ERASURE_OP;/);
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
