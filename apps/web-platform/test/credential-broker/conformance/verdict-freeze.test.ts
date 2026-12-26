// #11637 (#13871; CLO L1, L13; PR-3e Guard 3): no conformance row's verdict moves unless `PR3E_CHANGES` lists its old and its new
// verdict. Two frozen tables hold every row main had: 87db69acd1 (the PR-3b1 merge) and ce197d96cf (the rows added since).
// `run.test.ts` holds both harnesses to `cases.ts`; this file holds `cases.ts` to the frozen tables. The CLO reads the map row
// by row in the PR-3e attestation: each entry is a read that was refused and now goes on, without the token but for `TO_INJECT`.
import { describe, expect, it } from "vitest";

import { CASES, type ConformanceRow } from "./cases";
import { VERDICTS_87DB69ACD1, type FrozenVerdict } from "./verdicts-87db69acd1";
import { VERDICTS_CE197D96CF } from "./verdicts-ce197d96cf";

type Frozen = Readonly<Record<string, readonly FrozenVerdict[]>>;
interface Change {
  readonly from: readonly FrozenVerdict[];
  readonly to: readonly FrozenVerdict[];
}

const FROZEN: Frozen = Object.freeze({ ...VERDICTS_87DB69ACD1, ...VERDICTS_CE197D96CF });

const refused = (reason: string, subreason: string | null): readonly FrozenVerdict[] => [["deny", reason, subreason, null, null, false, false, 0, 0]];
/** Sent upstream with no credential, no approval read or written. */
const FORWARDED: readonly FrozenVerdict[] = [["forward", null, null, null, null, false, true, 0, 0]];

/** An own-repository read, injected on the gate's answer: no approval read or written. */
const READ: readonly FrozenVerdict[] = [["inject", null, null, "read", null, true, true, 0, 0]];
/** The two own-repository reads refused only for a query value containing `_method` (CLO L2). No other row may turn into an inject. */
const TO_INJECT: readonly string[] = ["49g", "49h"];

/** Every verdict PR-3e changes, whole and exact. A row that is not here, or does not match its entry, reds. */
const PR3E_CHANGES: Readonly<Record<string, Change>> = Object.freeze({
  "10a": { from: refused("not-allowlisted", "outside-allowlist"), to: FORWARDED },
  // `from` is the frozen table's value. On main before this PR the subreason was already `no-repository` (#13871 split it).
  "10e": { from: refused("not-allowlisted", "outside-allowlist"), to: FORWARDED },
  "10f": { from: refused("not-allowlisted", "outside-allowlist"), to: FORWARDED },
  "42k": { from: refused("not-allowlisted", "outside-allowlist"), to: FORWARDED },
  "49a": { from: refused("not-allowlisted", "no-repository"), to: FORWARDED },
  "49b": { from: refused("not-allowlisted", "no-repository"), to: FORWARDED },
  "49c": { from: refused("not-allowlisted", "no-repository"), to: FORWARDED },
  "49e": { from: refused("invalid-action", "method-override"), to: FORWARDED },
  "49f": { from: refused("invalid-action", "method-override"), to: FORWARDED },
  "49g": { from: refused("invalid-action", "method-override"), to: READ },
  "49h": { from: refused("invalid-action", "method-override"), to: READ },
  "49j": { from: refused("unclassified", null), to: FORWARDED },
  "49k": { from: refused("unclassified", null), to: FORWARDED },
});

/** The rows PR-3e adds: they have no earlier verdict. */
const NEW_ROWS: readonly string[] = [
  ...["40f", "40g", "40h"],
  ...["55a", "55b", "55c", "55d", "55e", "55f", "55g", "55h", "55i", "55j", "55k", "55l"],
  ...["55m", "55n", "55o", "55p", "55q", "55r", "55s", "55t", "55u", "55v", "55w", "55x"],
  ...["51a", "51b", "51c", "51d", "51e", "51f", "52a", "52b", "52c"],
  ...["53a", "53b", "53c", "53d", "53e", "53f", "53g", "53h", "53i", "53j", "53k"],
  ...["23d", "54a", "54b", "54c", "54d", "54e", "54f"],
];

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
const same = (a: unknown, b: unknown): boolean => JSON.stringify(a) === JSON.stringify(b);

/** Every way `rows` leaves the frozen tables: a row missing or in no list, a changed observation, an allowance that is wrong or unused. */
function drift(rows: readonly ConformanceRow[], changes: Readonly<Record<string, Change>> = PR3E_CHANGES): string[] {
  const byId = new Map(rows.map((r) => [r.id, r]));
  const out: string[] = [];
  for (const [id, frozen] of Object.entries(FROZEN)) {
    const row = byId.get(id);
    const want = changes[id]?.to ?? frozen;
    if (!row) {
      out.push(`${id}: missing`);
      continue;
    }
    if (row.expected.length !== want.length) {
      out.push(`${id}: ${row.expected.length} observations, want ${want.length}`);
      continue;
    }
    row.expected.forEach((o, i) => {
      if (!same(tuple(o), want[i])) out.push(`${id}[${i}]: ${JSON.stringify(tuple(o))}, want ${JSON.stringify(want[i])}`);
    });
  }
  for (const [id, { from, to }] of Object.entries(changes)) {
    if (!same(from, FROZEN[id])) out.push(`${id}: the listed old verdict is not the frozen one`);
    if (same(from, to)) out.push(`${id}: listed, but its verdict did not change`);
  }
  for (const id of byId.keys()) if (!(id in FROZEN) && !NEW_ROWS.includes(id)) out.push(`${id}: in no list`);
  for (const id of NEW_ROWS) if (id in FROZEN || !byId.has(id)) out.push(`${id}: listed as new, but frozen or absent`);
  return out;
}

describe("every changed conformance verdict is listed (CLO L1, L13; PR-3e Guard 3)", () => {
  it("the frozen tables are the 178 rows of 87db69acd1 and the 17 added since, and share none", () => {
    expect(Object.keys(VERDICTS_87DB69ACD1)).toHaveLength(178);
    expect(Object.keys(VERDICTS_CE197D96CF)).toEqual(["12h", "12i", "12j", "12k", "29b", "49a", "49b", "49c", "49d", "49e", "49f", "49g", "49h", "49i", "49j", "49k", "49l"]);
    expect(Object.keys(FROZEN)).toHaveLength(195);
  });

  it("every frozen row is in cases.ts with its frozen verdict or its listed new one, and every other row is listed as new", () => {
    expect(drift(CASES)).toEqual([]);
  });

  it("a listed change only ever turns a refusal into a read without the token, or into an own-repository read for the two `_method` rows", () => {
    for (const [id, { from, to }] of Object.entries(PR3E_CHANGES)) {
      expect(from.map((v) => v[0]), id).toEqual(from.map(() => "deny"));
      expect(to.map((v) => [v[0], v[5]]), id).toEqual(to.map(() => (TO_INJECT.includes(id) ? ["inject", true] : ["forward", false])));
    }
  });

  describe("control: each way of drifting reds", () => {
    type Obs = ConformanceRow["expected"][number];
    const mutate = (id: string, f: (o: Obs, i: number) => Obs) => CASES.map((r) => (r.id === id ? { ...r, expected: r.expected.map(f) } : r));

    it.each<[string, string, Partial<Obs>]>([
      ["a refusal turned into an inject", "11g", { outcome: "inject", reason: null }],
      ["a changed reason", "37c", { reason: "not-allowlisted" }],
      ["an unlisted row turned into a forward", "49d", { outcome: "forward", reason: null, subreason: null, upstreamCalled: true }],
      ["the override header row turned into a forward", "49i", { outcome: "forward", reason: null, subreason: null, upstreamCalled: true }],
      ["a listed row with another new verdict", "10a", { outcome: "inject" }],
      ["a listed row with its old verdict", "10e", { outcome: "deny", reason: "not-allowlisted", subreason: "outside-allowlist", upstreamCalled: false }],
    ])("%s (row %s)", (_n, id, over) => {
      expect(drift(mutate(id, (o) => ({ ...o, ...over })))).toEqual([expect.stringMatching(new RegExp(`^${id}\\[0\\]: `))]);
    });

    it("the second observation of a two-observation row (13)", () => {
      expect(drift(mutate("13", (o, i) => (i === 1 ? { ...o, reason: "pending" } : o)))).toEqual([expect.stringMatching(/^13\[1\]: /)]);
    });

    it("a dropped row, a row in no list, a new row that is gone", () => {
      expect(drift(CASES.filter((r) => r.id !== "45a"))).toEqual(["45a: missing"]);
      expect(drift([...CASES, { ...CASES[0], id: "99z" }])).toEqual(["99z: in no list"]);
      expect(drift(CASES.filter((r) => r.id !== "55a"))).toEqual(["55a: listed as new, but frozen or absent"]);
    });

    it("an allowance whose verdict did not change, and one with a false old verdict", () => {
      expect(drift(CASES, { ...PR3E_CHANGES, "49d": { from: FROZEN["49d"], to: FROZEN["49d"] } })).toEqual(["49d: listed, but its verdict did not change"]);
      expect(drift(CASES, { ...PR3E_CHANGES, "10a": { from: refused("unclassified", null), to: FORWARDED } })).toEqual(["10a: the listed old verdict is not the frozen one"]);
    });
  });
});
