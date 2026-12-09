// Shared by the offline migration-shape tests that hold a replaced function body equal to its base body plus a reviewed
// edit list (198, 199) and by the 180 down's transaction-shape test. One copy, so a fix to the lexer handling or the edit
// counting reaches every test at once.

import { expect } from "vitest";
import { lexSql } from "../helpers/sql-lex";

/** One reviewed edit: [base text, new text, exact occurrence count in the base]. */
export type BodyEdit = readonly [from: string, to: string, count: number];

/** Comments removed; whitespace collapsed to one space OUTSIDE literals only. */
export const flat = (sql: string): string =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? t.text : t.text.replace(/\s+/g, " ")))
    .join("")
    .trim();

/** Top-level transaction-control statements (BEGIN, START TRANSACTION, COMMIT, END, ROLLBACK, ABORT, PREPARE
 *  TRANSACTION), with any options (AND CHAIN, TO SAVEPOINT, ISOLATION LEVEL). Quoted literals and
 *  dollar-quoted bodies are blanked first: lexSql keeps `$$`/`$fn$` bodies as code, and their PL/pgSQL `END;` is a
 *  block keyword, not a COMMIT. */
export const topLevelTxControl = (sql: string): string[] =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? "''" : t.text.replace(/\s+/g, " ")))
    .join("")
    .replace(/\$([A-Za-z_]\w*)?\$[\s\S]*?\$\1\$/g, "''")
    .match(/(?<=^|;)\s*(?:BEGIN|START TRANSACTION|COMMIT|END|ROLLBACK|ABORT|PREPARE TRANSACTION)\b[^;]*;/gi)
    ?.map((s) => s.trim()) ?? [];

/** The raw text from `start` through the first `end` after it ("" when absent). */
export function seg(src: string, start: string, end: string): string {
  const i = src.indexOf(start);
  if (i < 0) return "";
  const j = src.indexOf(end, i);
  return j < 0 ? "" : src.slice(i, j + end.length);
}

/** Apply each edit to every occurrence of its base text, asserting the base text occurs exactly `count` times first. */
export function applyEdits(body: string, edits: readonly BodyEdit[]): string {
  let s = body;
  for (const [from, to, n] of edits) {
    expect(s.split(from).length - 1, `edit anchor occurs ${n}x: ${from.slice(0, 60)}`).toBe(n);
    s = s.split(from).join(to);
  }
  return s;
}
