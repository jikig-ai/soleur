// Shared by the offline migration-shape tests that hold a replaced function body equal to its base body plus a reviewed
// edit list (198, 199). One copy, so a fix to the edit counting reaches every test at once. The SQL flattening and the
// top-level transaction-control scan (flat, topLevelTxControl) live with the lexer in ../helpers/sql-lex.ts.

import { expect } from "vitest";

/** One reviewed edit: [base text, new text, exact occurrence count in the base]. */
export type BodyEdit = readonly [from: string, to: string, count: number];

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
