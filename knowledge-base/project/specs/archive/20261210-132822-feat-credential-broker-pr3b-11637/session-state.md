# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-credential-broker-pr3b-11637/knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md
- Status: complete (amended in place; resumed sibling worktree, draft PR #13848)
- run_health_dir: .soleur/runs/feat-credential-broker-pr3b-11637-20261209T193623Z

### Errors
None

### Decisions
- Ruled by CTO agent, 2026-12-09 (F74, F87, F89, F93): PR-3b splits into PR-3b1 (this plan) and PR-3b2; PR-3b2 and PR-3c specs move to their own branch feat-credential-broker-pr3b2-11637 with a draft PR at PR-3b1 ship (blocking).
- Ruled by CTO agent, 2026-12-09 (F66-F68, F81, F83): core intercept.ts behind intercept-contract.ts; blocking import-closure test; hash key env read moves to server/approval/hash-key.ts; canonical hashing stays in canonical.ts.
- Ruled by CTO agent, 2026-12-09 (F84-F86, F90, F95-F99): carrier capabilities, lazy memoized body, latch re-check after every wait, placeholder refused outside Authorization, 46-row conformance table lands red first.
- Ruled by CLO agent, 2026-12-09 (L-f to L-j): plan re-screen satisfied; diff re-screen owed on PR-3b1 and PR-3b2.
- Technical-ruling gate: PASS (47 rows) after one row reshaped.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, cto, clo, dhh/kieran/simplicity/architecture/security/test-design reviewers, spec-flow-analyzer, cpo, learnings-researcher, Context7

## Operator Constraints

- constraint: The iron-proxy gRPC hook is a thin adapter. It turns a hook call into VendBinding, VendRequest, calls decideVend, and turns the VendDecision back into allow, inject, deny, pending. No iron-proxy types and no gRPC shapes go into server, credential-broker or server, approval.
- constraint: Define the adapter contract once, as a TypeScript interface plus a shared conformance test table. Run the iron-proxy adapter through it. A Cloudflare Worker handler must be able to pass the same table later without changing the core.
- constraint: Keep the parts that are specific to iron-proxy in the adapter or in infra, and list them in the PR body under does not carry to Cloudflare.
- constraint: Keep per-session installation tokens scoped to the session repo allowlist, and keep canonical action hashing in server, approval, canonical.ts, so both adapters share one policy.
- constraint: Ships dark, with no change to public or legal wording, ADR-311 Decision 6.

## Merge Freeze

- 2026-12-09 21:30 UTC: session soleur-e2 (PR #13684, J-a) froze the main merge queue. Do not queue or merge PR #13848 until soleur-e2 sends freeze lifted.
- 2026-12-10: soleur-e2 sent "freeze lifted" (J-a merged as 5071817a34; apply and probe green). The merge queue is open; #13848 still ships only after review, QA and the plan's Operator Hold.
cto_spawns=2 (plan-phase CTO spawns are inside the planning subagent; work-phase: 1)

## Review Synthesis (panel at e3e5bfe31, 2026-12-10)

Seats: design-simplicity, design-architecture, history, pattern, security, perf, data, agentnative, quality, testdesign, userimpact, sast, obs, structural (14). Reports: /var/tmp/review-13848-*.md. Rulings batch R1-R9 (CTO), L1-L3 (CLO), P1-P3 (CPO): /var/tmp/review-13848-rulings-batch.md.

### Dedup ledger

## Clusters (dedup ledger)

C1 git hides refusal text on POST receive-pack / upload-pack (bare 403, "Everything up-to-date"): agentnative P1, userimpact F-UI-3 P2. ADR-325 itself lists "a git-visible pending-approval signal" as a #11637 precondition. DISSENTS F67/F103 → CTO.
C2 CPU budgets on agent-controlled bytes:
  - looseName regex quadratic (perf P1) → linear scan + length cap → FIX
  - FF walk before 100-update cap, unbounded parent edges (perf P1) → cap updates in classify + edge budget → FIX
  - one inflate per pack object, no object bound (perf P2, sec S1) → object cap → FIX
  - pre-gate stand-in percent scan / gzip inflate (arch P3, perf P2, sec S1) → byte-level decode, move decoded scan after gate → DISSENTS F104 → FIX (move after gate satisfies F104 as written)
  - header passes × count (perf P3) → FIX if cheap
  - ffCache fills from refused pushes, no eviction (data P3, perf P3) → cache after cap passes → FIX
C3 latch re-check after web-access await / around createVend unkilled (structural P2) → add rows 41c + write variant → FIX
C4 multi-ref push: code hashes ALL updates (intercept.ts pushFields maps push.updates); the gap is only that no test kills a slice(0,1) mutant (testdesign P2) → add two-ref row + pinned two-ref hash → FIX
C5 conformance runner assertion deletable; row families deletable (testdesign P2 ×2) → shared assertRow + reason/subreason census → FIX
C6 audit signal collapse: bad_payload → unknown (obs P2-3, data P3), internal sites share one key (obs P2-4), request_id differs (obs P2-2), burned approval id missing on refused line (obs P2-1), handler reject branches dark (obs P2-5) → FIX 1-4 in core; P2-5 comment + carry
C7 hook key ≠ dispatcher key silent pending loop (data P2); vend-create env key (history P3) → hash-divergence subreason → CTO?
C8 guard windows: Guard 8 name scan only core dirs (arch P2, DISSENTS F68/F81); adapter import guard only credential-broker specifiers (arch P3); census literal not normalizeHost (structural P3); dark-boundary lacks infra/next.config (structural P3); Guard 9 self-declared (structural P3, testdesign P3) → FIX the cheap ones
C9 Fetch-Request adapter cannot pass table without contract edit (arch P2, DISSENTS F84) → test-side capability vocab or ADR reword → CTO
C10 core/router disagree on CONNECT target != Host/SNI (testdesign P3, structural P3) → row 12g + ADR or route → CTO
C11 agent text accuracy: web-off at start loops (agentnative P2, userimpact P3), outside-allowlist read text wrong (agentnative P2, userimpact P2 F-UI-1), read-failed says "not turned on" (P3), requesterIsMember never set (P3), push wording (P3) → copy deck + CPO?
C12 reads refused (off-allowlist public reads, LFS, releases) not in User-Brand Impact (userimpact P2 ×2) → doc lines
C13 F100 push-option near-miss (sec S2) → normalize name → FIX
C14 compare cross-fork read (sec S3) → deny ':' in basehead → FIX
C15 inject w/o strip trusts carrier bytes (sec S4, data P3) → carry to PR-3b2 measurement
C16 doc/prose: ADR "one harness file" (history P3), plan row 45 (history P3), plan fail_loud (obs P3-6), User-Brand window/Used/REST body (userimpact P3s) → FIX docs
C17 dark-boundary duplicate import (history P3); world.ts expiry/revoke drift (data P3); two-repo allowlist fixture (testdesign P3); FF cache key unpinned (userimpact P3) → FIX tests
C18 simplicity P3 trims (F-a1 AuditClass dup, F-g2 normalizeHeaderName dup = arch P3, F-c4 decode rounds) → FIX the dedups
C19 CI blockers (quality P1 ×3): iron-proxy-image-pin A-5 scope guard red (14 new files name iron-proxy; 5 under server/egress-adapters/iron-proxy/ cannot be listed) → carve-out + CLO A-5 re-check; repo-wide-containment red (vend-agent-text.test.ts reads copy deck) → add to REPO_WIDE_SUITES; lint no-irregular-whitespace egress-policy.ts:60 → escape. → FIX
C20 REST write with mixed-case owner/repo always unclassified (quality P2-b, sast side note) → lowercase owner/repo segments for match + hash, pinned row → FIX (CTO? hash shape changes path canonicalization)
C21 row 16d flag-off vs session-restart-required (quality P3-a); prose false claims P3-b..e; dead exports P3-f; zlib cast dup P3-g; dead latch checks P3-i → FIX docs/cleanup
C3 also: quality P2-a confirms latch checks at 275/320/327 unkilled (rows 41c/41d/41e)
C22 pattern seat: F-p1 zero-oid/commit-id copies → import canonical isZeroCommitSha/COMMIT_SHA_RE (+agreement test); F-p2 subreason typed VendSubreason (=C6); F-p3 strip-header variant rows; F-p4 runIf/fails markers + parser import scan (=testdesign P3; supports keeping F69 executed-ids); F-p5 Guard 8 comment-satisfiable import assertion; F-p6 census walks infra/scripts, pre-check "github"; F-p7 export binding check from vend-decision; F-p9 receive-pack limits from canonical; F-p10 one Content-Encoding reader → FIX

## Fix Round 1 (2026-12-10)

- Range e3e5bfe31..e3521bb373, 13 report-only seats (security, quality, history, pattern, architecture, perf, data, agentnative, userimpact, simplicity, testdesign, sast, obs); 0 P1; P2s: simplicity S1 (second walker), pattern/testdesign F1 (options-object skip), testdesign F6 (wall-clock bound), perf (50k object cap), quality (A-5 image pattern).
- Rulings batch 2: CTO T1-T7, CLO C1-C2, CPO P4-P8 (texts in rulings/review-2-*.md). T7 filed as #13887.
- Fixes committed 0dcfd324d7 (two fix agents, disjoint files): 2724/2724 unit + 345/345 repo-wide (--testTimeout=60000 under load), scoped tsc clean, guard1 anchors 432/432.
- Verification pass: verifier seat + test-all --affected + gh pr checks, then emit-review-trailer --fix-round --since e3e5bfe3109d8fbb5daeaa33e1da42623f105136.
