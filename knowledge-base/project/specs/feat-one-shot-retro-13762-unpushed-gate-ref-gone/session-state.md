---
status: review-fixed
pr: 13974
panel_sha: 8b20738e858fa1743b0965cca47adcb74b6312f4
risk_tier: none
seats: 9/9 (reviewed_coverage=full)
---

# Session state: PR #13974 review

## Dedup ledger

Each row: canonical key, the seats that raised it, then the planned fix.

| # | Canonical key | Seats (raw ids) | Sev | Disposition |
|---|---|---|---|---|
| K1 | orchestrated child reaches the inconclusive allow and bypasses the PR/head binding and scope gate | security-sentinel SS-1, structural-enumeration O1, code-quality CQA-2, architecture-strategist A1 | P1 | fixed b55d0e89ba (T-merged-7/7b) |
| K2 | allow and definite deny ignore unpushed local commits (stranded) | security-sentinel SS-2/SS-3, code-quality CQA-1, git-history HIST-2, test-design G3 | P2 | fixed b55d0e89ba (T-merged-1b/6/8) |
| K3 | pre-merge-rebase.sh sync push resurrects a deleted branch (state L) | architecture-strategist A2 | P2 | reproduced red (T-GONE1: origin/feat-x recreated), fixed in the pre-merge-rebase commit |
| K4 | lexer rc 0 definite + ref gone untested | test-design G1, structural-enumeration (untested cells) | P2 | fixed b55d0e89ba (T-merged-1c; mutant M4 killed) |
| K5 | ls-remote rc 0/124 untested (`-eq 2`→`-ne 128` or `-eq 2 \|\| -eq 0` survives) | test-design G2, code-quality CQA-6, structural-enumeration | P2 | fixed b55d0e89ba (T-merged-4b/4c; mutant M5 killed) |
| K6 | allow rows do not prove the new arm ran (stderr dropped; perl shim unlogged) | test-design G4, structural-enumeration O2 | P2 | fixed b55d0e89ba (assert_ref_gone_allow; mutant M8 killed) |
| K7 | timeout / GIT_TERMINAL_PROMPT deletion survives | test-design G5 | P2 | fixed b55d0e89ba + 024c349503 (mutants M6/M7 killed) |
| K8 | `_check` absent from the anti-vacuity self-test | test-design G6 | P2 | fixed b55d0e89ba |
| K9 | #13456 will rewrite the trigger section | git-history HIST-3 | P2 | contract posted on #13456 (issuecomment-7622219337) |
| K10 | `set +e/-e` idiom; timeout without `-k`/gtimeout/guarded expansion | pattern-recognition PR-P3-1/2, code-simplicity CS-01, architecture-strategist A4, git-history HIST-5 | P3 | fixed b55d0e89ba |
| K11 | false comments ("the fetch above", header "exit 0 silently", "not a merge" note, full-refname overclaim) | pattern-recognition PR-P3-3, code-quality CQA-3/CQA-8, architecture-strategist A5, security-sentinel P3 | P3 | fixed b55d0e89ba |
| K12 | ref-gone deny reuses the generic incident text; allow writes no incident | pattern-recognition PR-P3-4, code-simplicity CS-02, architecture-strategist A6, security-sentinel P3, structural-enumeration O2 | P3 | fixed b55d0e89ba |
| K13 | recovery text not canonical; closed-unmerged case | code-quality CQA-4, architecture-strategist A7 | P3 | fixed b55d0e89ba (also names "a merge of another PR", coverage-consult lead 3) |
| K14 | kb-archive gate retry advice can never succeed | architecture-strategist A3 | P3 | fixed in the sibling-hooks commit (T18b pins it) |
| K15 | test redundancy/vacuity (2 and 2a both lexer rc 3; T-merged-3 builds 3 fixtures and never reaches the arm; T-merged-4 shim; T-live-3 passes pre-PR; redundant checks) | code-simplicity CS-03..06, test-design P3, code-quality CQA-7 | P3 | fix: one fixture for T-merged-3; 2a becomes the bound arm distinct from 2's quote arm (kept: both are lexer rc 3 inputs by different routes, see note); T-live-3 kept as a regression pin |
| K16 | naming/placement nits (`_check`/`_reason`, `t_merged_*`, T17d order) | pattern-recognition PR-P3-5/6 | P3 | `_check`/`_reason` moved beside the assertion helpers (b55d0e89ba); `t_merged_*` naming and list order kept: they match the plan Guard 4 row ids |
| K17 | PJ row class should be `deliberate-fault some-arms:` | pattern-recognition PR-P3-7 | P3 | kept `pass-through`: the fault arm drains stdin with cat, so no writer can see a broken pipe; `deliberate-fault` is for stubs that exit before reading (row text says so) |
| K18 | the `origin/<b>` lookup also accepts a local branch or tag of that name | security-sentinel P3 | P3 | fixed b55d0e89ba (the new count reads refs/remotes/origin/<b>; the pre-existing :716 lookup is outside this arm) |
| K19 | fetch unbounded plus ls-remote ≤20 s against the hook timeout | code-quality CQA-9 | P3 | fixed b55d0e89ba (fetch 30 s, ls-remote 20 s) |
| K20 | git-history provenance notes (HIST-1, HIST-4) | git-history | P3 | informational, no action |

## Structural roll-up

- One cause, K1/K2: the allow was placed before the invariants that later arms enforce (orchestrated control plane, unpushed count). The fix moves the allow behind both.
- Test-harness vacuity, K4-K8 and K15: the rows assert outcomes that the pre-PR hook, or a mutant, also produces. The fix makes each row prove the arm it targets.

## Coverage consult (leads, verified)

1. "The allow checks the cwd branch, not the merge target": DROPPED. The gate is cwd-scoped by design (residual non-goals), and a live cwd branch already allowed the same command before this PR.
2. "ls-remote may name the wrong ref when the upstream name differs": DROPPED per CTO F1 (rejected (c)). A differing upstream name exits at the no-upstream pass-through before this arm.
3. "The definite deny text is false for an explicit other-PR target": VERIFIED (text only). The deny now says "post-merge steps, or a merge of another PR, from a fresh worktree on origin/main".

## Resume

Rulings: decision-challenges.md (F1-F4). Next: implement the fixes, run the suites and mutations, commit `review: ...`, then the fix-round from the panel sha.
