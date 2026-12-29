// #11637 PR-3b1: the pre-review `decodePercent` (e3e5bfe310 on the PR #13848 branch; counsel audit
// knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b1.md, condition C1), kept word for word as a TEST ORACLE.
// One regex callback and one TextDecoder per escape run, so a byte-order mark opening a run is dropped.
//
// It is an independent copy on purpose: the production floor (`decodePercentRunsLegacy` in classify.ts) must not be
// imported here, or the differential tests would compare the production code with itself. egress-policy.test.ts uses it
// as the equivalence oracle for the single-pass decoder; classify.test.ts uses it as the floor of the `_method` refusal.
export function legacyDecodePercent(s: string): string {
  return s.replace(/(?:%[0-9a-fA-F]{2})+/g, (run) => {
    const bytes = new Uint8Array(run.length / 3);
    for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(run.slice(i * 3 + 1, i * 3 + 3), 16);
    return new TextDecoder("utf-8").decode(bytes);
  });
}
