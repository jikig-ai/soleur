# CLO rulings, PR #13848 review, batch 2 (2026-12-10)

Earlier ruling: /var/tmp/review-13848-clo-ruling.md (L1-L3, 8.1). Read at HEAD e3521bb373. I checked the regex below in node against the five adapter files at HEAD, against 14 planted positives and against 9 planted negatives. Result: 0 misses and 0 false positives, and all five files return null.

## C1

C1: Ruled by CLO agent, 2026-12-10: APPROVED WITH CHANGES. Widen the pattern by keeping L1's two alternatives verbatim and adding three more. A Go module source path is not a "registry path". Fix P3-7a with the two-sided predicate below. Correct the memo marker sentence in place. - L1's pattern is the only content check on the five admitted files. It misses `ironsh/iron-proxy:0.56.0`, which is the real upstream spelling, so the marker's sentence "a guard assertion fails if one does" is false today. That is a record saying a control exists that does not. Keeping L1's alternatives verbatim means the widening can only add matches and never loses one.

Is a Go module path a registry path? No. `github.com/ironsh/iron-proxy/...` (go_package) and `github.com/paradigmxyz/iron-proxy` (the vendoring citation) name the source repository that the vendored proto came from. No container runtime pulls an image by those names: GitHub's registry is `ghcr.io`, not `github.com`. Naming them does not configure a host to pull or run the image, which is the property A-5 protects. The exemption is limited to the source-code hosts named in the lookahead and to slash-continued paths. A tagged or digested spelling still goes red on any host, `github.com` included.

**Approved pattern.** Replace the `IMAGE_REF` construction in the test "no iron-proxy adapter source file names an image reference, a registry path or the pin digest" with exactly this:

```ts
const IMAGE_REF = new RegExp(
  // CLO L1 (verbatim): a known registry or namespace path to the name; the name with a v-tag or a digest
  "(?:docker\\.io|ghcr\\.io|jikig-ai)\\/[^\\s\"'`]*iron[^a-z0-9]{0,3}proxy" +
    "|iron[^a-z0-9]{0,3}proxy[^\\s\"'`]*(?:@sha256:|:v[0-9])" +
    // CLO C1: any tag or digest on the name (`:0.56.0`, `:latest`, `@sha256:`)
    "|iron[^a-z0-9]{0,3}proxy[\\w.-]*(?::\\w[\\w.-]{0,127}|@sha256:)" +
    // CLO C1: the name under any registry host (a dotted name, optional port); source-code hosts are not registries
    "|(?<![\\w.-])(?!(?:www\\.)?(?:github\\.com|gitlab\\.com|pkg\\.go\\.dev)[:/])(?:[a-z0-9-]+\\.)+[a-z]{2,}(?::[0-9]{1,5})?\\/[^\\s\"'`]*iron[^a-z0-9]{0,3}proxy" +
    // CLO C1: the Docker Hub short form, untagged (`FROM ironsh/iron-proxy`); a slash-continued path is a source path
    "|(?<![\\w./-])ironsh\\/iron[^a-z0-9]{0,3}proxy(?![\\w.-]*\\/)" +
    `|${hex}`,
  "i",
);
```

**Positive controls.** Replace the existing planted list with this one. Each entry must match:

```ts
[`ghcr.io/jikig-ai/iron-proxy@sha256:${hex}`, "docker.io/ironsh/iron-proxy", "iron-proxy:v0.1.0", hex,
 "ironsh/iron-proxy:0.56.0", "FROM ironsh/iron-proxy", "ironsh/iron-proxy:latest", "quay.io/ironsh/iron-proxy:0.4.2",
 "quay.io/ironsh/iron-proxy", "registry.example.com:5000/iron-proxy@sha256:abc", "jikig-ai/iron-proxy:v0.56.0",
 '"iron_proxy:0.56.0"']
```

**Negative controls (new).** Each entry must NOT match, so the exemption is pinned:

```ts
["// Vendored verbatim from github.com/paradigmxyz/iron-proxy proto/transform/v1/transform.proto at v0.56.0",
 'option go_package = "github.com/ironsh/iron-proxy/gen/transform/v1;transformv1";',
 "https://github.com/ironsh/iron-proxy", "pkg.go.dev/github.com/ironsh/iron-proxy/gen/transform/v1",
 "export const IRON_PROXY_CAPABILITIES: Readonly<CarrierCapabilities> = x",
 "`test/egress-adapters/iron-proxy/types.test.ts`", "iron-proxy's secrets transform"]
```

**Mutation check before push.**
1. Append `// ironsh/iron-proxy:0.56.0` to `route.ts`. The test must go red.
2. Remove the plant and `cmp` the file.
3. Repeat with `quay.io/ironsh/iron-proxy` in `handler.ts`.

**P3-7a.** Replace `for (const p of ALLOWED_PREFIXES) expect(p.startsWith("apps/web-platform/server/"), p).toBe(false);` with:

```ts
// A prefix reaches into server/ if it starts below server/ OR is itself a prefix of server/ (an ancestor admits all of it).
const reachesServer = (p: string): boolean => "apps/web-platform/server/".startsWith(p) || p.startsWith("apps/web-platform/server/");
for (const planted of ["apps/web-platform/server", "apps/web-platform/", "apps/", "", "apps/web-platform/server/egress-adapters/"]) {
  expect(reachesServer(planted), planted).toBe(true);
}
expect(reachesServer("apps/web-platform/serverless/")).toBe(false);
for (const p of ALLOWED_PREFIXES) expect(reachesServer(p), p).toBe(false);
```

This is the property in my L1 wording: no directory prefix may admit any file under `server/`. Census matching is `f.startsWith(p)`, so a prefix admits a server file exactly when this predicate is true.

**Memo marker: correct in place, no Superseded marker.** The marker was written in this PR and is not merged, so the append-only rule does not apply yet. In `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 14 item 3, replace:

> None names an image reference, a registry path or the pin digest, a guard assertion fails if one does, and no production module imports them.

with:

> None names an image reference, a registry path or the pin digest. A guard assertion fails if one does, in any of the spellings it checks: the image name with any tag or digest, the image name under any registry host or Docker Hub's `ironsh/` namespace, and the pin digest. The vendored proto's citation of its Go source module (`github.com/…/iron-proxy`) is a source path, not a registry path. No production module imports the five files.

Why: the old sentence claimed full coverage that no regex can give. The new one says what the assertion actually checks, which is the summary-versus-table rule. The `addendum_2026_12_10` frontmatter key stays as written, because it makes no claim about the guard. Optional, not a condition: the test's Guard 3 comment "(asserted below)" can read "(asserted below, for the spellings the pattern names)".

## C2

C2: Ruled by CLO agent, 2026-12-10: L2 (the AC-L7 rewording) STAYS AS RULED. The memo marker stays except for the C1 sentence. Condition 5 of 8.1 is CONFIRMED IN PART and DENIED IN ONE PLACE. Most listed changes only refuse more, R5 and the walk budget are cleared on other grounds, and one change (the `decodePercent` byte-order-mark change) narrows a refusal. That one must be restored before merge. The re-screen stays DISCHARGED on that condition. - Condition 5 said any change to classification, the latch or hashing outside L3 reopens the re-screen, so I re-screened the fix-round diffs instead of accepting the "fail closed" label. I read the production diff from e3e5bfe310 to HEAD, commits bccf23a97e, 42af2589ed and b80ded6481.

**Confirmed refuse-only. No further legal action.**
- **More than 100 ref updates refused at step 3.** The canonical push schema already refused them when hashing. They are now refused before any walk or approval read.
- **Push-option names containing `fastforward`.** The new rule (`isFastForwardPushOption`: non-alphanumerics stripped, then a substring match) catches every name the old exact match caught, plus more.
- **Compare with `owner:` → `not-allowlisted`.** These requests used to be injected as reads. `isCrossRepositoryCompare` now refuses them before any approval read.
- **Receive-pack limits from canonical.** The new limits are `VEND_REF_MAX_BYTES`, `VEND_PUSH_MAX_OPTIONS`, `VEND_PUSH_OPTION_MAX_BYTES` and no space in an option (`PRINTABLE`). Each was either already refused at hashing or is a new refusal.
- **R6, post-gate decoded scan.** It adds a scan of the decoded gzip body. A non-identity body that classify did not decode is refused (`encoding`), and a stand-in that cannot be scanned is refused (`internal`, `stand-in`). The byte-level rewrite of the scan reads as equivalent for the ASCII stand-ins it now admits. I did not mutation-test it.
- **R7, latch on `decideVend`'s flag-off.** Only the refusal reason changes (`flag-off` → `session-restart-required`). No inject path was added.
- **Other refuse-only changes.**
  - `normalizeHost` treats a name over 1,024 characters as `host-spelling`.
  - `hmacActionTextWithKey` refuses an all-zero key (`key_unavailable`).
  - The hash-divergence branch (`created === false && status === "approved"`) refuses with `approval-unavailable` / `hash-divergence` and never consumes or allows. This meets the L3 R4 condition.
- **Latch re-checks removed before `decideVend` and before a read inject.** These sit on synchronous stretches with no await since the gate's last check, so nothing can interleave there. The quality seat mutation-killed all six remaining sites.
- **Pre-cleared:** the 1-line fix for quality P3-1 (`if (latch) return latched(st, latch);` before the `pending` return, plus row 41f). It turns a `pending` into `session-restart-required`, and neither injects.

**Not refuse-only, but cleared on other grounds.**
- **R5, lowercased REST paths.** This turns a mixed-case REST write that used to be refused (`unmatched` → `unclassified`) into an approval-gated write. It is a widening, cleared under L3 R5, and its three conditions hold in code:
  - `repositoryCasePath` lowercases only the owner and repo segment indices.
  - `body_sha256` is unchanged.
  - The adapter forwards `msg.request` (with R8's `modified_request` carrying the original target and the hashed bytes), never `match.path`.
- **Walk budget and pack-object cap (`WalkBudget`, `FF_MAX_WALK_EDGES`, `FF_MAX_PACK_OBJECTS`).** These change the value of a hashed field, `fast_forward`, from `yes` to `unknown` for extreme packs. That is a change to hashing input, but in the conservative direction: the approval card shows a possible force-push, so it overstates the risk to the Owner. No credential is injected without approval, so no legal action is needed.

**DENIED: one change narrows a refusal. Condition for merge.**
- **The change.** `decodePercent` now decodes with `ignoreBOM: true`, so a decoded U+FEFF is kept. Before, the run decoder dropped a leading BOM.
- **The effect.** `classify.ts › isMethodOverrideQuery` no longer refuses an override name split by an encoded BOM. I ran the old and new decoders through its logic in node:

  | Query | Old | New |
  |---|---|---|
  | `_meth%EF%BB%BFod=DELETE` | refused | **passes** |
  | `%EF%BB%BF_method=x` | refused | refused |
  | `_%EF%BB%BFmethod=x` | refused | refused |

- **Exposure.** A GET or HEAD with that query on an allowlisted repository is injected as a read. It becomes a write only if a server reads a parameter name containing U+FEFF as `_method`. I have no evidence GitHub does, so the practical exposure is low. But this is a refusal that existed and no longer does, which is exactly what condition 5 excludes. I will not record "only refuse more" while one path refuses less.
- **Requirement.** Before merge, restore the old refusal so the function is again a superset of what it refused at e3e5bfe310:
  - In `isMethodOverrideQuery`, after `normalize("NFKC").toLowerCase()`, remove the invisible set `looseName` already strips (`/[­​-‏⁠﻿]/g`) before both checks.
  - Add classify rows for `_meth%EF%BB%BFod=DELETE` and `_meth%E2%80%8Bod=DELETE`, both expected refused.
  - The code shape is the CTO's to choose. The legal requirement is only that this refusal comes back.
- **Referred to the CTO (not a legal condition):** check whether canonical.ts's CTO F53 override rule shares this decoder dependency.

## 8.1 disposition after batch 2

DISCHARGED, on these conditions before merge:
1. Conditions 1-4 of the earlier ruling.
2. C1 as above: the widened `IMAGE_REF` with its positive and negative controls, the `reachesServer` predicate with its planted controls, the mutation check, and the memo sentence correction.
3. C2: the `isMethodOverrideQuery` refusal restored, with its rows.

Condition 5 now reads: the fix-round changes listed under C2 are re-screened and cleared, the byte-order-mark narrowing excepted, and that exception is closed by condition 3. Any further change to classification, the latch or hashing that refuses less or injects more reopens the re-screen. A change that only refuses more does not.

Carried to PR-3b2, unchanged: AC-L7's "the token must be the session token" is enforced by the carrier and measured with AC-L15 and B-9.
