import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

/**
 * Guard 3 — DSH Hook Disposition Ledger Completeness (ADR-223, ADR-357).
 *
 * PROPERTY: Every `(event, script)` registration in `plugins/soleur/hooks/hooks.json` plus
 * `(SessionStart, .claude/hooks/session-rules-loader.sh)` appears EXACTLY ONCE as the leading
 * subject of `reason` in `.claude/hooks/dsh-dispositions.tsv` with a valid 7-column row and
 * closed disposition enum, with zero orphan rows.
 */

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const HOOKS_JSON_PATH = resolve(REPO_ROOT, "plugins/soleur/hooks/hooks.json");
const LEDGER_PATH = resolve(REPO_ROOT, ".claude/hooks/dsh-dispositions.tsv");

const VALID_DISPOSITIONS = new Set([
  "bind",
  "downgraded",
  "already-covered-by-config",
  "absent-with-reason",
]);

interface LedgerRow {
  lineNumber: number;
  registry: string;
  binding: string;
  event: string;
  tool: string;
  disposition: string;
  reason: string;
  evidence: string;
}

interface CanonicalRegistration {
  event: string;
  script: string;
}

function extractCanonicalRegistrations(hooksJsonText: string): CanonicalRegistration[] {
  const parsed = JSON.parse(hooksJsonText) as {
    hooks?: Record<string, Array<{ hooks?: Array<{ command?: string }> }>>;
  };
  const out: CanonicalRegistration[] = [];
  const seen = new Set<string>();
  const events = parsed.hooks ?? {};
  for (const [event, entries] of Object.entries(events)) {
    for (const entry of entries) {
      for (const hook of entry.hooks ?? []) {
        const cmd = hook.command ?? "";
        const match = cmd.match(/hooks\/([a-z0-9._-]+\.sh)\b/);
        if (match) {
          const script = `hooks/${match[1]}`;
          const key = `${event}|${script}`;
          if (!seen.has(key)) {
            seen.add(key);
            out.push({ event, script });
          }
        }
      }
    }
  }
  return out;
}

function parseDispositionLedger(tsvText: string): { rows: LedgerRow[]; errors: string[] } {
  const rows: LedgerRow[] = [];
  const errors: string[] = [];
  const lines = tsvText.split("\n");
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    const trimmed = raw.trim();
    if (trimmed === "" || trimmed.startsWith("#")) continue;
    const cols = raw.split("\t");
    if (cols.length !== 7) {
      errors.push(`line ${i + 1}: expected 7 TAB-separated columns, got ${cols.length}`);
      continue;
    }
    const [registry, binding, event, tool, disposition, reason, evidence] = cols;
    if (cols.some((c) => c.trim().length === 0)) {
      errors.push(`line ${i + 1}: empty column found (use '-' sentinel)`);
    }
    if (!VALID_DISPOSITIONS.has(disposition)) {
      errors.push(`line ${i + 1}: invalid disposition '${disposition}'`);
    }
    if (disposition === "absent-with-reason" && /\bmanual\b/i.test(reason)) {
      errors.push(`line ${i + 1}: absent-with-reason must explain why, never label 'manual'`);
    }
    rows.push({
      lineNumber: i + 1,
      registry,
      binding,
      event,
      tool,
      disposition,
      reason,
      evidence,
    });
  }
  return { rows, errors };
}

function validateDispositionCoverage(
  hooksJsonText: string,
  tsvText: string,
): { ok: boolean; errors: string[]; canonicalCount: number; rowCount: number } {
  const canonicalRegs = extractCanonicalRegistrations(hooksJsonText);
  const { rows, errors } = parseDispositionLedger(tsvText);

  if (canonicalRegs.length < 1) {
    errors.push("vacuous hooks.json parse: extracted 0 hook registrations (AP-023)");
  }
  if (rows.length < 1) {
    errors.push("vacuous ledger parse: extracted 0 disposition rows (AP-023)");
  }

  const required: CanonicalRegistration[] = [
    ...canonicalRegs,
    { event: "SessionStart", script: ".claude/hooks/session-rules-loader.sh" },
  ];

  const matchedRows = new Set<number>();
  for (const req of required) {
    const hits = rows.filter(
      (r) =>
        r.event === req.event &&
        (r.reason === req.script || r.reason.startsWith(`${req.script} `)),
    );
    if (hits.length === 0) {
      errors.push(`missing disposition row for (${req.event}, ${req.script})`);
    } else if (hits.length > 1) {
      errors.push(`duplicate disposition row for (${req.event}, ${req.script})`);
    } else {
      matchedRows.add(hits[0].lineNumber);
    }
  }

  for (const row of rows) {
    if (!matchedRows.has(row.lineNumber)) {
      errors.push(`orphan disposition row at line ${row.lineNumber}: (${row.event}) ${row.reason.slice(0, 60)}`);
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    canonicalCount: canonicalRegs.length,
    rowCount: rows.length,
  };
}

describe("DSH hook disposition ledger (Guard 3)", () => {
  test("repo ledger covers every canonical (event, script) registration plus session-rules-loader.sh 1:1 with valid 7-column rows", () => {
    const hooksJson = readFileSync(HOOKS_JSON_PATH, "utf8");
    const ledger = readFileSync(LEDGER_PATH, "utf8");
    const verdict = validateDispositionCoverage(hooksJson, ledger);

    // Non-empty floors (AP-023): 14 hooks.json registrations + 1 session-rules-loader.sh = 15 rows
    expect(verdict.canonicalCount).toBeGreaterThanOrEqual(14);
    expect(verdict.rowCount).toBe(verdict.canonicalCount + 1);
    expect(verdict.errors).toEqual([]);
    expect(verdict.ok).toBe(true);
  });

  test("mutation 1: appending a new hook entry to hooks.json missing from the ledger drives RED", () => {
    const hooksObj = JSON.parse(readFileSync(HOOKS_JSON_PATH, "utf8")) as {
      hooks: Record<string, Array<{ matcher?: string; hooks: Array<{ type: string; command: string }> }>>;
    };
    hooksObj.hooks.PreToolUse.push({
      matcher: "^Bash$",
      hooks: [{ type: "command", command: "${CLAUDE_PLUGIN_ROOT}/hooks/new-untracked-guard.sh" }],
    });
    const ledger = readFileSync(LEDGER_PATH, "utf8");
    const verdict = validateDispositionCoverage(JSON.stringify(hooksObj), ledger);
    expect(verdict.ok).toBe(false);
    expect(verdict.errors.some((e) => e.includes("hooks/new-untracked-guard.sh"))).toBe(true);
  });

  test("mutation 1b: deleting the session-rules-loader.sh row drives RED even if another row mentions it", () => {
    const hooksJson = readFileSync(HOOKS_JSON_PATH, "utf8");
    const ledgerWithoutLoader = readFileSync(LEDGER_PATH, "utf8")
      .split("\n")
      .filter((line) => !line.includes("\t.claude/hooks/session-rules-loader.sh "))
      .join("\n");
    const verdict = validateDispositionCoverage(hooksJson, ledgerWithoutLoader);
    expect(verdict.ok).toBe(false);
    expect(verdict.errors.some((e) => e.includes(".claude/hooks/session-rules-loader.sh"))).toBe(true);
  });

  test("mutation 2: vacuous empty hooks.json parse fails the non-empty floor (AP-023)", () => {
    const ledger = readFileSync(LEDGER_PATH, "utf8");
    const verdict = validateDispositionCoverage(JSON.stringify({ hooks: {} }), ledger);
    expect(verdict.ok).toBe(false);
    expect(verdict.errors.some((e) => e.includes("vacuous hooks.json"))).toBe(true);
  });

  test("mutation 3: adding a second malformed/unknown-disposition row after a compliant first row drives RED", () => {
    const hooksJson = readFileSync(HOOKS_JSON_PATH, "utf8");
    const ledger = readFileSync(LEDGER_PATH, "utf8");
    const badLedger = `${ledger}\nsoleur-dsh\t-\tPreToolUse\tBash\tunknown-enum\tsome reason\tsome evidence\n`;
    const verdict = validateDispositionCoverage(hooksJson, badLedger);
    expect(verdict.ok).toBe(false);
    expect(verdict.errors.some((e) => e.includes("invalid disposition 'unknown-enum'"))).toBe(true);
  });

  test("mutation 4 (harness row): disposition enum validator rejects non-canonical disposition values", () => {
    const parsed = parseDispositionLedger(
      "soleur-dsh\t-\tStop\t-\tignored-by-mistake\treason text\tevidence text\n",
    );
    expect(parsed.errors.some((e) => e.includes("invalid disposition"))).toBe(true);
  });

  test("mutation 5 (must-PASS non-canonical): extra hooks.json entry validly declared absent-with-reason passes", () => {
    const hooksObj = JSON.parse(readFileSync(HOOKS_JSON_PATH, "utf8")) as {
      hooks: Record<string, Array<{ matcher?: string; hooks: Array<{ type: string; command: string }> }>>;
    };
    hooksObj.hooks.PreToolUse.push({
      matcher: "^Bash$",
      hooks: [{ type: "command", command: "${CLAUDE_PLUGIN_ROOT}/hooks/future-custom-guard.sh" }],
    });
    const ledger = `${readFileSync(LEDGER_PATH, "utf8")}\nsoleur-dsh\t-\tPreToolUse\tBash\tabsent-with-reason\thooks/future-custom-guard.sh has no DSH hook surface yet\tmeasurements.md Anchor 4\n`;
    const verdict = validateDispositionCoverage(JSON.stringify(hooksObj), ledger);
    expect(verdict.errors).toEqual([]);
    expect(verdict.ok).toBe(true);
  });
});
