import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

/**
 * Guard 3 — DSH Hook Disposition Ledger Completeness (ADR-223, ADR-357).
 *
 * PROPERTY: Every hook registration in `plugins/soleur/hooks/hooks.json` plus
 * `.claude/hooks/session-rules-loader.sh` appears in `.claude/hooks/dsh-dispositions.tsv`
 * with a valid 7-column row and a closed disposition enum.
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

function extractCanonicalHookScripts(hooksJsonText: string): string[] {
  const parsed = JSON.parse(hooksJsonText) as {
    hooks?: Record<string, Array<{ hooks?: Array<{ command?: string }> }>>;
  };
  const scripts = new Set<string>();
  const events = parsed.hooks ?? {};
  for (const entries of Object.values(events)) {
    for (const entry of entries) {
      for (const hook of entry.hooks ?? []) {
        const cmd = hook.command ?? "";
        const match = cmd.match(/hooks\/([a-z0-9._-]+\.sh)\b/);
        if (match) {
          scripts.add(`hooks/${match[1]}`);
        }
      }
    }
  }
  return [...scripts].sort();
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
  const canonicalScripts = extractCanonicalHookScripts(hooksJsonText);
  const { rows, errors } = parseDispositionLedger(tsvText);

  if (canonicalScripts.length < 1) {
    errors.push("vacuous hooks.json parse: extracted 0 hook scripts (AP-023)");
  }
  if (rows.length < 1) {
    errors.push("vacuous ledger parse: extracted 0 disposition rows (AP-023)");
  }

  const searchable = rows.map((r) => `${r.reason}\t${r.evidence}`);
  for (const script of [...canonicalScripts, "session-rules-loader.sh"]) {
    const hits = searchable.filter((text) => text.includes(script)).length;
    if (hits === 0) {
      errors.push(`missing disposition row for ${script}`);
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    canonicalCount: canonicalScripts.length,
    rowCount: rows.length,
  };
}

describe("DSH hook disposition ledger (Guard 3)", () => {
  test("repo ledger covers every canonical hooks.json registration plus session-rules-loader.sh with valid 7-column rows", () => {
    const hooksJson = readFileSync(HOOKS_JSON_PATH, "utf8");
    const ledger = readFileSync(LEDGER_PATH, "utf8");
    const verdict = validateDispositionCoverage(hooksJson, ledger);

    // Non-empty floors (AP-023)
    expect(verdict.canonicalCount).toBeGreaterThanOrEqual(10);
    expect(verdict.rowCount).toBeGreaterThanOrEqual(10);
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
