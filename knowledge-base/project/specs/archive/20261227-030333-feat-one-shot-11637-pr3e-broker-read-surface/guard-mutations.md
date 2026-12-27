# PR-3e: each guard row and the test that went red

Every row below was seen red once: the code was changed as the Guard Contract row says, the named test failed, and the change was
taken back. Paths are under `apps/web-platform/test/`. AC 3 asks for this list in the PR body.

## Guard 1: a forward carries no credential

| Row | Test that went red |
|---|---|
| 1 | `egress-adapters/iron-proxy/handler.test.ts` "a forward carries no credential", and 24 rows of `credential-broker/conformance/run.test.ts` |
| 2, 3, 6 | `egress-chain.test.ts`, the rendered `secrets` rules (`replace` mode, `match_headers`, paths) |
| 4, 13 | `egress-adapters/iron-proxy/hook-service.test.ts` |
| 5, 7, 9, 10 | `egress-adapters/iron-proxy/handler.test.ts` |
| 11 (five headers, one at a time) | `credential-broker/intercept.test.ts` "a GET of an own archive is a forward naming the five headers to drop, unaudited" |
| 12 | Phase 1 red and green: the WebSocket upgrade refusal |
| 14, 15 | `credential-broker/conformance/run.test.ts` |
| 16 | `egress-adapters/cloudflare/handler.test.ts` "a forward verdict -> reject with the unsupported-outcome fault" |
| 1, live | `forward-foreign-api-read`, `off-allowlist-refused` and `forward-foreign-clone` of `infra/egress-chain/session-rows.ts` |
| 2, live | `forward-no-credential-targets`: with `inject` mode the token arrived on `/repos/o/%72/issues/1` and on a cross-repository compare |
| 8 | the pinned id list of `session-rows.ts`: `ORDER differs from PINNED_ROWS` (row dropped from both lists), `rows missing from ORDER` (from the order only) |

## Guard 2: the token goes out on the session's own paths only

| Row | Test that went red |
|---|---|
| 1 to 4 | `egress-chain.test.ts` "secretsPathRules" |
| 3, on the real binary | the premise row `replace-other-paths`. `replace-empty-paths` only records that the binary reads an empty list as every path |
| 5, 7 (rule) | `egress-chain.test.ts` "secretsPathRules" |
| 7 (leading zero) | `credential-broker/egress-policy.test.ts` |
| 7 (foreign id, PATCH, number), 9 (id) | `credential-broker/classify.test.ts` "/repositories/<id>" |
| 7 (no rule), 9 (name) | `credential-broker/conformance/run.test.ts` |
| 8 | `credential-broker/egress-policy.test.ts`, the canonical path |
| 10 (LFS path missing from the rules) | `credential-broker/conformance/run.test.ts`, iron-proxy harness |
| 6 | Moved to #14436 (CTO, 2026-12-26): it adds `require_tls` and must keep the path rules of this PR |

## Guard 3: the verdict freeze

| Row | Test that went red |
|---|---|
| 1 to 5 | `credential-broker/conformance/verdict-freeze.test.ts` |
| harness, replace stage | `credential-broker/conformance/harness-secrets-stage.test.ts` |
| harness, raw path | `credential-broker/conformance/path-match.test.ts` |

## Guards 4 to 7

| Guard | Test that went red |
|---|---|
| 4 (the hosts sandboxed commands reach) | `cc-dispatcher-real-factory.test.ts`, `agent-runner-query-options.test.ts`, `infra/cron-egress-firewall.test.sh`; row 2 by `tsc`. Part of the 35 mutations in the report of the agent that built it |
| 5 (`_method` refuses in every key) | `credential-broker/classify.test.ts` "isMethodOverrideQuery (AC-A8)", 9 of 9 |
| 6 (a real injector line), rows 1 to 3 | `egress-chain/line-scrub.test.ts`, part of the same 35. Live: `b3-real-output-scrub` |
| 6, rows 4, 5 and "any 4xx" | `egress-chain.test.ts` "a 401 from an inject host is logged at warn" |
| 7, row 1 (a blocked command, a login, a found credential, an empty command list) | `credential-broker/vend-agent-text.test.ts` "PR-3e: the agent prompt sections, and rules for every text" |
| 7, row 2 (the wrong state: open, web access off, fork network) | `egress-chain-notice-hook.test.ts`; the dispatcher's two uses of `publicReads` by `cc-dispatcher-real-factory.test.ts` |
| 7, row 3 (an LFS refusal as `text/plain`) | `credential-broker/intercept.test.ts`, `credential-broker/conformance/run.test.ts` |

## Rules without a guard number

| Rule | Mutations | Test that went red |
|---|---|---|
| The Git LFS download batch (CTO E9, O3; CLO L4) | 16 of 16 | `credential-broker/classify.test.ts` "classifyRequest: the Git LFS download batch" |
| The Git LFS API never forwards (CTO, 2026-12-26) | 3 of 3 | `credential-broker/classify.test.ts` "a GET on the Git LFS API never forwards" and "a page that only has `info/lfs` in its path still forwards" |
| The reply an LFS client can read (CTO N2) | 3 of 3 | `credential-broker/intercept.test.ts`, `credential-broker/conformance/run.test.ts` |
| An inbox title that leaves its signed deck row | 3 of 3 | `approval/copy-deck.test.ts` "credential vend inbox titles equal their copy deck rows" |
| What never forwards, a body on a read with the token, identity headers, GraphQL spelling (CTO, review) | 12 of 12 | `credential-broker/classify.test.ts`, `credential-broker/conformance/run.test.ts`, `credential-broker/intercept.test.ts` |
| The 401 line is bounded; no name, id, token or directory in the chain's own lines (CTO, review) | 7 of 7 | `egress-chain.test.ts` "the 401 line, bounded per chain", its `afterEach`, and "hold exactly these fields" |
| A verdict the hook cannot carry out is reported (review) | 3 of 3 | `egress-adapters/iron-proxy/handler.test.ts`; seen red before the code was written |
| `lfs-get` limit and reuse, the shared path rules, the diff command (CTO and CPO, review) | 4 of 4 | `infra/lfs-get.test.ts` (limit back to 120: 15 tests; reuse without the hash check: the corrupt-file test), premise row `replace-own-paths`, session row `sdk-read-commands` |
| No signed link on disk | control planted | `lfs-get-through-chain`: the first form searched nothing, because the CLI's `grep` function skips `.git`; it now runs `command grep` and first finds a planted link |
| `lfs-get` ends when GitHub answers 401 (a revoked token) | 1 of 1, live | `lfs-get-through-chain` of `infra/egress-chain/session-rows.ts`: 1 request, 51 without the fix |
| `lfs-get` writes only below an absolute git directory | 1 of 1 | `infra/lfs-get.test.ts` "writes nothing when git answers ..." |
| Git and LFS endpoints never forward at any repository depth (CTO, row 6 as amended) | 5 of 5 | `credential-broker/classify.test.ts` "never forwards, though no repository stands right before it"; the LFS reply only on LFS paths: `credential-broker/intercept.test.ts` "internalReply on a Git LFS path" |
| The 401 window does not slide and does not close for good (fix round 1) | 2 of 2 | `egress-chain.test.ts` "a client that never stops still gets one line per window" |
| No token, owner or repository name in a revoke report, a breadcrumb, the dead-chain line or the dispatcher's `web-egress*` lines (fix round 1) | 7 of 7 | `egress-chain.test.ts` "a revoke that fails is reported without the token" and its `afterEach`; `cc-dispatcher-real-factory.test.ts` "the forwarder's own line" |
| `rejectWithFault`: a throwing sink changes no answer, every refusal reports, a passthrough never goes upstream (fix round 1) | 4 of 4 | `egress-adapters/iron-proxy/handler.test.ts` |
| A text that recommends a `gh` command outside the allowed groups (fix round 1) | 1 of 1 | `credential-broker/vend-agent-text.test.ts` "a `gh` command that needs GraphQL is named ..." |
| A Git LFS address that ends in `info/refs` never forwards, not even with the query of a fetch (verification pass, VER-1) | 1 of 1 | `credential-broker/classify.test.ts` "never forwards, though no repository stands right before it", 4 rows; seen red before the fix |
| `lfs-get` does not call a copy changed when a parallel call wrote the same object (VER-2) | 1 of 1 | `infra/lfs-get.test.ts` "is not called changed when a parallel call has just written the same object"; seen red before the fix |
| A new injector pin must be measured: the digest the rows ran on equals the pin, and a pull request that changes the pin starts the measurement (CTO, 2026-12-26) | 2 of 2 | `infra/iron-proxy-image-pin.test.ts` "Guard 4" |
| A git or Git LFS address does not forward when an escaped blank, `;`, `?`, `#` or control character stands at the end of any part of its path, and a page with such a name still does (second review, SEC-E1, and its panel: SE3-F1, SEC-E2-1, UIE2-1): each mark, the blanks, empty segments, each of the two readings, `endsWith`, `{0,2}`, the `.git` group, the `s` flag | 17 of 17 | `credential-broker/classify.test.ts` "never forwards with an escaped blank, mark or control character", "a blank, mark or control character ends any segment", "still forwards: the exact fetch address, or a page"; the reply shape: `credential-broker/intercept.test.ts` |
| A body of `0000` that says it is gzip is no push discovery (second review, SE2-F1) | 1 of 1 | `credential-broker/classify.test.ts` "a body of 0000 that says it is gzip is not discovery" |
| A change that PR #14747 lists moves only the subreason (second review, TD-1), and no row is in both lists (SE3-F2) | 2 of 2 | `conformance/verdict-freeze.test.ts` "is still a refusal for the same reason" |
| The refusals name the retry for a read, and the request instead of commits (second review, AN-E1, AN-E3) | 2 of 2 | `credential-broker/vend-agent-text.test.ts` |
| The force-push line equals its deck row (second review, TD-2); `lfs-get` says "had changed" only for other content | 3 of 3 | `approval/copy-deck.test.ts`, `infra/lfs-get.test.ts` |

The LFS battery ran again on 2026-12-26 after the host restarted. One mutation survived (the reply shape of a request refused at
the host check); a test was added and it is red now. In the text battery the inbox titles survived in the same way, and got the test named above.

Fix round 1, 2026-12-26: 18 of 19 mutations were red on the first run. The one that survived gave git's pack endpoints the LFS
client's reply; `credential-broker/intercept.test.ts` got the two pack rows for it.

Second review, 2026-12-27: 9 of 9 mutations were red on the first run.
