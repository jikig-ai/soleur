// What a row's verdict means for the exit code of premise-probe.mjs and session-rows.ts (#14436). Plain Node ESM, zero dependencies.

/**
 * 0: measured and as expected. 1: not. 2: the harness failed. A word this function does not know is never a pass, and a row that
 * measured nothing is none either where every row is required (`EGRESS_MEASURE_REQUIRE_REAL=1`, which the workflow sets).
 * @param {unknown} verdict
 * @param {boolean} requireReal
 * @returns {0 | 1 | 2}
 */
export function exitCodeOf(verdict, requireReal) {
  if (verdict === "pass") return 0;
  if (verdict === "error") return 2;
  return (verdict === "skipped" || verdict === "inconclusive") && !requireReal ? 0 : 1;
}

/**
 * The last line of a suite. The workflow asks for `passed` equal to the total, so a row that was left out, skipped or never
 * reached makes the job red whatever became of the exit code on the way.
 * @param {"premise" | "session"} suite
 * @param {Record<string, { verdict?: unknown } | undefined>} rows
 * @param {readonly string[]} all every row of the suite, also when fewer were asked for
 */
export const rowsLine = (suite, rows, all) => `EGRESS_ROWS suite=${suite} passed=${all.filter((id) => rows[id]?.verdict === "pass").length}/${all.length}`;
