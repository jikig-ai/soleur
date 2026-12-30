// Review of #13848 fix round 2 (testdesign F3): the exact set of conformance row ids, pinned as a literal. The census in
// run.test.ts sees a row family only when it alone holds a reason or subreason, so deleting a family whose expectations other
// rows share (the latch races 41c-41f all expect `session-restart-required` / `flag-off`) left every guard green. Here any
// row added, removed or renamed reds until this list is edited with it.
import { describe, expect, it } from "vitest";

import { CASES, OPERATOR_ROW_IDS } from "./cases";

/** Every row id of `cases.ts`, in row order (number, then suffix). */
const ROW_IDS = [
  "1",
  "2",
  "3",
  "4",
  "5",
  "6",
  "7a", "7b",
  "8",
  "9a", "9b", "9c", "9d", "9e",
  "10a", "10b", "10c", "10d", "10e", "10f", "10g",
  "11a", "11b", "11c", "11d", "11e", "11f", "11g", "11h", "11i", "11j",
  "12a", "12b", "12c", "12d", "12e", "12f", "12g", "12h", "12i", "12j", "12k",
  "13",
  "13b",
  "14", "14b",
  "15",
  "16a", "16b", "16c", "16d", "16e", "16f", "16g", "16h", "16i",
  "17",
  "18a", "18b", "18c", "18d",
  "19", "19b",
  "20",
  "21", "21b", "21c",
  "22a", "22b", "22c", "22d", "22e", "22f", "22g", "22h",
  "23", "23b", "23c", "23d", "23e", "23f", "23g",
  "24a", "24b", "24c", "24d", "24e", "24f",
  "25", "25b",
  "26",
  "27",
  "28",
  "29", "29b",
  "30",
  "31", "31b",
  "32a", "32b", "32c", "32d", "32e", "32f", "32g",
  "33", "33b",
  "34",
  "35",
  "36",
  "37a", "37b", "37c",
  "38a", "38b", "38c", "38d", "38e", "38f", "38g", "38h", "38i", "38j",
  "39a", "39b", "39c", "39d", "39e", "39f", "39g", "39h", "39i", "39j", "39k", "39l",
  "40a", "40b", "40c", "40d", "40e", "40f", "40g", "40h",
  "41a", "41b", "41c", "41d", "41e", "41f",
  "42a", "42b", "42c", "42d", "42e", "42f", "42g", "42h", "42i", "42j", "42k",
  "43a", "43b", "43c", "43d", "43e",
  "44a", "44b", "44c", "44d", "44e", "44f", "44g", "44h", "44i", "44j", "44k", "44l", "44m",
  "45a", "45b", "45c", "45d", "45e", "45f",
  "46",
  "47a", "47b", "47c", "47d",
  "48a", "48b",
  "49a", "49b", "49c", "49d", "49e", "49f", "49g", "49h", "49i", "49j", "49k", "49l",
  "50a", "50b", "50c",
  "51a", "51b", "51c", "51d", "51e", "51f",
  "52a", "52b", "52c",
  "53a", "53b", "53c", "53d", "53e", "53f", "53g", "53h", "53i", "53j", "53k",
  "54a", "54b", "54c", "54d", "54e", "54f",
  "55a", "55b", "55c", "55d", "55e", "55f", "55g", "55h", "55i", "55j", "55k", "55l",
  "55m", "55n", "55o", "55p", "55q", "55r", "55s", "55t", "55u", "55v", "55w", "55x",
  "56a", "56b", "56c", "56d", "56e", "56f", "56g", "56h",
  "57a", "57b", "57c", "57d", "57e", "57f", "57g", "57h",
] as const;

/** Row order: the number, then the letter suffix ("9a" < "9e" < "10a"). */
const byRowId = (a: string, b: string): number => {
  const ma = /^(\d+)(.*)$/.exec(a);
  const mb = /^(\d+)(.*)$/.exec(b);
  const [na, sa] = ma ? [ma[1], ma[2]] : [a, ""];
  const [nb, sb] = mb ? [mb[1], mb[2]] : [b, ""];
  return Number(na) - Number(nb) || (sa < sb ? -1 : sa > sb ? 1 : 0);
};

describe("the conformance table's row ids (testdesign F3)", () => {
  const ids = CASES.map((r) => r.id);

  it("are unique", () => {
    expect(new Set(ids).size).toBe(ids.length);
  });

  it("are exactly the pinned set: a deleted, added or renamed row reds here", () => {
    expect([...ids].sort(byRowId)).toEqual([...ROW_IDS]);
  });

  it("hold the operator's seven and the latch-race family", () => {
    for (const id of [...OPERATOR_ROW_IDS, "41a", "41b", "41c", "41d", "41e", "41f"]) expect(ids, id).toContain(id);
  });

  // #14892, Guard 2 row 5: a run without a GraphQL read that goes on would prove nothing about its body.
  it("hold GraphQL reads that are sent on, with what GitHub gets", () => {
    const sent = CASES.flatMap((row) => row.expected).filter((o) => o.class === "graphql");
    expect(sent.length).toBeGreaterThanOrEqual(2);
    for (const o of sent) expect(o).toMatchObject({ outcome: "inject", credentialAttached: true, upstreamBodySha256: expect.stringMatching(/^[0-9a-f]{64}$/) });
  });

  it("control: the comparison sees one row removed", () => {
    const minus = ids.filter((id) => id !== "41f");
    expect([...minus].sort(byRowId)).not.toEqual([...ROW_IDS]);
  });
});
