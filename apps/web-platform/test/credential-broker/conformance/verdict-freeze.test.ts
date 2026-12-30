// #11637 (#13871; CLO L1, L13; PR-3e Guard 3): no conformance row's verdict moves unless `CHANGES` (`PR14747_CHANGES` and
// `PR3E_CHANGES`) lists its old and its new verdict. The frozen tables hold every row main had: 87db69acd1 (the PR-3b1 merge),
// ce197d96cf (the rows added since) and the three rows of PR #14747.
// `PR14893_CHANGES` (#14893) turns two waiting pushes into refusals, never the other way.
// `run.test.ts` holds both harnesses to `cases.ts`; this file holds `cases.ts` to the frozen tables. The CLO reads `PR3E_CHANGES`
// row by row in the PR-3e attestation: each entry is a read that was refused and now goes on, without the token but for `TO_INJECT`.
// #13872 (CLO L10, 2026-12-26) changed two inputs and one subreason (row 7a), never an outcome or a reason: row 19 is now a valid
// REST body at the card's 64 KiB cap (the old 3 MiB body is the refused row 50a), and row 7b is an incomplete body on an address
// that is no REST write.
import { describe, expect, it } from "vitest";

import { CASES, type ConformanceRow } from "./cases";
import { VERDICTS_87DB69ACD1, type FrozenVerdict } from "./verdicts-87db69acd1";
import { VERDICTS_CE197D96CF } from "./verdicts-ce197d96cf";

type Frozen = Readonly<Record<string, readonly FrozenVerdict[]>>;
interface Change {
  readonly from: readonly FrozenVerdict[];
  readonly to: readonly FrozenVerdict[];
}

const refused = (reason: string, subreason: string | null): readonly FrozenVerdict[] => [["deny", reason, subreason, null, null, false, false, 0, 0]];

/** The rows PR #14747 (#13872) added: a REST body the Owner's card can't show whole is refused. */
const VERDICTS_PR14747: Frozen = Object.freeze({
  "50a": refused("body-too-large", "body-over-card-cap"),
  "50b": refused("body-too-large", "body-over-card-cap"),
  "50c": refused("invalid-action", "body-not-showable"),
});

const FROZEN: Frozen = Object.freeze({ ...VERDICTS_87DB69ACD1, ...VERDICTS_CE197D96CF, ...VERDICTS_PR14747 });

/**
 * Row 7a (#13872, CLO L10), a REST body over the transport cap: still `body-too-large`, now naming the card's own cap. Rows 7b,
 * 19b and 20 keep no subreason.
 */
const PR14747_CHANGES: Readonly<Record<string, Change>> = Object.freeze({
  "7a": { from: refused("body-too-large", null), to: refused("body-too-large", "body-over-card-cap") },
});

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

/** A push waiting for the Owner's card number `n`. */
const waiting = (n: number): readonly FrozenVerdict[] => [["pending", "no-approval", null, null, `aaaaaaaa-0000-4000-8000-00000000000${n}`, false, false, 1, 0]];
/** #14893, phase 1: two pushes an approval could cover, of two refs and with a push option, are refused whatever is approved. */
const PR14893_CHANGES: Readonly<Record<string, Change>> = Object.freeze({
  "9e": { from: waiting(2), to: refused("invalid-action", "too-many-updates") },
  "22e": { from: waiting(1), to: refused("invalid-action", "push-option") },
});

/** #14892 PR 4: GraphQL is read, so a refusal says why. Both rows stay refused. */
const PR14894_CHANGES: Readonly<Record<string, Change>> = Object.freeze({
  "5": { from: refused("graphql-refused", null), to: refused("graphql-refused", "graphql-write") },
  "17": { from: refused("graphql-refused", null), to: refused("graphql-refused", "graphql-field") },
});

const CHANGES: Readonly<Record<string, Change>> = Object.freeze({ ...PR14747_CHANGES, ...PR3E_CHANGES, ...PR14893_CHANGES, ...PR14894_CHANGES });

/** The rows PR-3e, PR #14894 (56a on), PR #14924 (13b) and #14893 (57a on) add: they have no earlier verdict. */
const NEW_ROWS: readonly string[] = [
  "13b",
  ...["40f", "40g", "40h"],
  ...["55a", "55b", "55c", "55d", "55e", "55f", "55g", "55h", "55i", "55j", "55k", "55l"],
  ...["55m", "55n", "55o", "55p", "55q", "55r", "55s", "55t", "55u", "55v", "55w", "55x"],
  ...["51a", "51b", "51c", "51d", "51e", "51f", "52a", "52b", "52c"],
  ...["53a", "53b", "53c", "53d", "53e", "53f", "53g", "53h", "53i", "53j", "53k"],
  ...["23d", "23e", "23f", "23g", "54a", "54b", "54c", "54d", "54e", "54f"],
  ...["56a", "56b", "56c", "56d", "56e", "56f", "56g", "56h"],
  ...["57a", "57b", "57c", "57d", "57e", "57f", "57g", "57h"],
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
function drift(rows: readonly ConformanceRow[], changes: Readonly<Record<string, Change>> = CHANGES): string[] {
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
  it("the frozen tables are the 178 rows of 87db69acd1, the 17 added since and the 3 of PR #14747, and share none", () => {
    expect(Object.keys(VERDICTS_87DB69ACD1)).toHaveLength(178);
    expect(Object.keys(VERDICTS_CE197D96CF)).toEqual(["12h", "12i", "12j", "12k", "29b", "49a", "49b", "49c", "49d", "49e", "49f", "49g", "49h", "49i", "49j", "49k", "49l"]);
    expect(Object.keys(FROZEN)).toHaveLength(198);
  });

  it("every frozen row is in cases.ts with its frozen verdict or its listed new one, and every other row is listed as new", () => {
    expect(drift(CASES)).toEqual([]);
  });

  it("a change PR #14747 or PR #14894 lists is still a refusal for the same reason: only the subreason moves", () => {
    const rest = (v: FrozenVerdict) => v.filter((_, i) => i !== 2);
    // An id in both lists would take the PR-3e entry in `CHANGES`, and this test would read the other one.
    const lists = [PR14747_CHANGES, PR3E_CHANGES, PR14894_CHANGES].flatMap((changes) => Object.keys(changes));
    expect(new Set(lists).size).toBe(lists.length);
    for (const [id, { from, to }] of [...Object.entries(PR14747_CHANGES), ...Object.entries(PR14894_CHANGES)]) {
      expect(from.map((v) => v[0]), id).toEqual(from.map(() => "deny"));
      expect(to.map(rest), id).toEqual(from.map(rest));
    }
  });

  it("a change PR-3e lists only ever turns a refusal into a read without the token, or into an own-repository read for the two `_method` rows", () => {
    for (const [id, { from, to }] of Object.entries(PR3E_CHANGES)) {
      expect(from.map((v) => v[0]), id).toEqual(from.map(() => "deny"));
      expect(to.map((v) => [v[0], v[5]]), id).toEqual(to.map(() => (TO_INJECT.includes(id) ? ["inject", true] : ["forward", false])));
    }
  });

  it("a change #14893 lists only ever turns a waiting push into a refusal, with no credential and no card", () => {
    expect(Object.keys(PR14893_CHANGES).filter((id) => id in PR3E_CHANGES || id in PR14747_CHANGES)).toEqual([]);
    for (const [id, { from, to }] of Object.entries(PR14893_CHANGES)) {
      expect(from.map((v) => v[0]), id).toEqual(["pending"]);
      expect(to.map((v) => [v[0], ...v.slice(5)]), id).toEqual([["deny", false, false, 0, 0]]);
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
      ["the card-cap subreason on a row that keeps none", "7b", { subreason: "body-over-card-cap" }],
      ["another subreason on the card-cap row", "7a", { subreason: "body-not-showable" }],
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
      expect(drift(CASES, { ...CHANGES, "49d": { from: FROZEN["49d"], to: FROZEN["49d"] } })).toEqual(["49d: listed, but its verdict did not change"]);
      expect(drift(CASES, { ...CHANGES, "10a": { from: refused("unclassified", null), to: FORWARDED } })).toEqual(["10a: the listed old verdict is not the frozen one"]);
    });
  });
});
