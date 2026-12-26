// #11637 PR-3b2 Phase 9 (#13871; CLO L1, 2026-12-10): no conformance row's verdict moves from its value at 87db69acd1, the
// PR-3b1 merge. #13871 changes agent text and splits one subreason (`no-repository` out of `outside-allowlist` for a request
// that names no repository, CTO G1); it never refuses less, which would reopen the CLO 8.1 re-screen. `run.test.ts` holds
// both harnesses to `cases.ts`; this file holds `cases.ts` to the frozen 87db69acd1 table.
// #13872 (CLO L10, 2026-12-26) changed two inputs, never a verdict: row 19 is now a valid REST body at the card's 64 KiB cap (the
// old 3 MiB body is the refused row 50a), and row 7b is an incomplete body on an address that is no REST write.
import { describe, expect, it } from "vitest";

import { CASES, type ConformanceRow } from "./cases";
import { VERDICTS_87DB69ACD1, type FrozenVerdict } from "./verdicts-87db69acd1";

/**
 * The only subreason changes allowed since 87db69acd1, each `[from, to]` on the same outcome and reason. Row 10e is `GET /user`:
 * no `{owner}/{repo}` in the bytes, so `not-allowlisted` keeps its reason and gets the `no-repository` subreason (CTO G1).
 * Row 7a (#13872, CLO L10) is a REST body over the transport cap: still `body-too-large`, now naming the card's own cap. Rows 7b,
 * 19b and 20 keep no subreason.
 */
const SUBREASON_SPLITS: Readonly<Record<string, readonly [string | null, string]>> = Object.freeze({
  "10e": ["outside-allowlist", "no-repository"],
  "7a": [null, "body-over-card-cap"],
});

const tuple = (o: ConformanceRow["expected"][number]): FrozenVerdict => [
  o.outcome,
  o.reason,
  o.subreason,
  o.class,
  o.approvalId,
  o.credentialAttached,
  o.upstreamCalled,
  o.rowsCreated,
  o.rowsConsumed,
];

/** Each frozen row's drift in `rows`: a missing row, a changed observation count, or a changed column. */
function drift(rows: readonly ConformanceRow[]): string[] {
  const byId = new Map(rows.map((r) => [r.id, r]));
  const out: string[] = [];
  for (const [id, frozen] of Object.entries(VERDICTS_87DB69ACD1)) {
    const row = byId.get(id);
    if (!row) {
      out.push(`${id}: missing`);
      continue;
    }
    if (row.expected.length !== frozen.length) {
      out.push(`${id}: ${row.expected.length} observations, was ${frozen.length}`);
      continue;
    }
    row.expected.forEach((o, i) => {
      const now = [...tuple(o)];
      const was = [...frozen[i]];
      const split = SUBREASON_SPLITS[id];
      if (split && was[2] === split[0] && now[2] === split[1]) now[2] = split[0];
      if (JSON.stringify(now) !== JSON.stringify(was)) out.push(`${id}[${i}]: ${JSON.stringify(tuple(o))}, was ${JSON.stringify(frozen[i])}`);
    });
  }
  return out;
}

describe("the conformance verdict columns equal 87db69acd1 (CLO L1, #13871)", () => {
  it("the frozen table is the PR-3b1 table: 178 rows", () => {
    expect(Object.keys(VERDICTS_87DB69ACD1)).toHaveLength(178);
  });

  it("every frozen row is in cases.ts with the same verdict columns (only the listed subreason splits differ)", () => {
    expect(drift(CASES)).toEqual([]);
  });

  it("each allowed split is used: the split row really carries the new subreason", () => {
    for (const [id, [from, to]] of Object.entries(SUBREASON_SPLITS)) {
      expect(VERDICTS_87DB69ACD1[id]?.[0]?.[2], id).toBe(from);
      expect(CASES.find((r) => r.id === id)?.expected[0]?.subreason, id).toBe(to);
    }
  });

  it("control: a refusal turned into an inject, a changed reason, a dropped row and an unlisted subreason change each red", () => {
    const mutate = (id: string, f: (o: ConformanceRow["expected"][number]) => ConformanceRow["expected"][number]) =>
      CASES.map((r) => (r.id === id ? { ...r, expected: r.expected.map(f) } : r));
    expect(drift(mutate("11g", (o) => ({ ...o, outcome: "inject", reason: null })))).toHaveLength(1);
    expect(drift(mutate("37c", (o) => ({ ...o, reason: "not-allowlisted" })))).toHaveLength(1);
    expect(drift(CASES.filter((r) => r.id !== "45a"))).toEqual(["45a: missing"]);
    expect(drift(mutate("10a", (o) => ({ ...o, subreason: "no-repository" })))).toHaveLength(1);
    expect(drift(mutate("10e", (o) => ({ ...o, subreason: "host-spelling" })))).toHaveLength(1);
    expect(drift(mutate("7a", (o) => ({ ...o, subreason: "body-not-showable" })))).toHaveLength(1);
    expect(drift(mutate("7b", (o) => ({ ...o, subreason: "body-over-card-cap" })))).toHaveLength(1);
  });
});
