---
status: review-fixing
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
| K1 | orchestrated child reaches the inconclusive allow and bypasses the PR/head binding and scope gate | security-sentinel SS-1, structural-enumeration O1, code-quality CQA-2, architecture-strategist A1 | P1 | fix: deny_orchestrated_state before the allow, plus a test row |
| K2 | allow and definite deny ignore unpushed local commits (stranded) | security-sentinel SS-2/SS-3, code-quality CQA-1, git-history HIST-2, test-design G3 | P2 | fix per CTO F1(a): fail-closed count; allow only at 0; deny names the count and the cherry-pick recovery |
| K3 | pre-merge-rebase.sh sync push resurrects a deleted branch (state L) | architecture-strategist A2 | P2 | fix per CTO F2(a), red row first |
| K4 | lexer rc 0 definite + ref gone untested | test-design G1, structural-enumeration (untested cells) | P2 | fix: test row |
| K5 | ls-remote rc 0/124 untested (`-eq 2`→`-ne 128` or `-eq 2 \|\| -eq 0` survives) | test-design G2, code-quality CQA-6, structural-enumeration | P2 | fix: shim rows rc 0 and 124 |
| K6 | allow rows do not prove the new arm ran (stderr dropped; perl shim unlogged) | test-design G4, structural-enumeration O2 | P2 | fix: assert the note/warn incident per row; shim logs its argv |
| K7 | timeout / GIT_TERMINAL_PROMPT deletion survives | test-design G5 | P2 | fix: shim records env and parent |
| K8 | `_check` absent from the anti-vacuity self-test | test-design G6 | P2 | fix: extend `_assert_selftest` |
| K9 | #13456 will rewrite the trigger section | git-history HIST-3 | P2 | no code change (safe failure mode): comment on #13456 with the class contract |
| K10 | `set +e/-e` idiom; timeout without `-k`/gtimeout/guarded expansion | pattern-recognition PR-P3-1/2, code-simplicity CS-01, architecture-strategist A4, git-history HIST-5 | P3 | fix |
| K11 | false comments ("the fetch above", header "exit 0 silently", "not a merge" note, full-refname overclaim) | pattern-recognition PR-P3-3, code-quality CQA-3/CQA-8, architecture-strategist A5, security-sentinel P3 | P3 | fix |
| K12 | ref-gone deny reuses the generic incident text; allow writes no incident | pattern-recognition PR-P3-4, code-simplicity CS-02, architecture-strategist A6, security-sentinel P3, structural-enumeration O2 | P3 | fix: distinct deny prefix; warn incident on allow |
| K13 | recovery text not canonical; closed-unmerged case | code-quality CQA-4, architecture-strategist A7 | P3 | fix per CTO F4 |
| K14 | kb-archive gate retry advice can never succeed | architecture-strategist A3 | P3 | fix per CTO F3 |
| K15 | test redundancy/vacuity (2 and 2a both lexer rc 3; T-merged-3 builds 3 fixtures and never reaches the arm; T-merged-4 shim; T-live-3 passes pre-PR; redundant checks) | code-simplicity CS-03..06, test-design P3, code-quality CQA-7 | P3 | fix: one fixture for T-merged-3; 2a becomes the bound arm distinct from 2's quote arm (kept: both are lexer rc 3 inputs by different routes, see note); T-live-3 kept as a regression pin |
| K16 | naming/placement nits (`_check`/`_reason`, `t_merged_*`, T17d order) | pattern-recognition PR-P3-5/6 | P3 | fix where cheap |
| K17 | PJ row class should be `deliberate-fault some-arms:` | pattern-recognition PR-P3-7 | P3 | verify against the census grammar, then fix |
| K18 | the `origin/<b>` lookup also accepts a local branch or tag of that name | security-sentinel P3 | P3 | fix: use `refs/remotes/origin/<b>` in the new arm's count |
| K19 | fetch unbounded plus ls-remote ≤20 s against the hook timeout | code-quality CQA-9 | P3 | fix: bound the fetch |
| K20 | git-history provenance notes (HIST-1, HIST-4) | git-history | P3 | informational, no action |

## Structural roll-up

- One cause, K1/K2: the allow was placed before the invariants that later arms enforce (orchestrated control plane, unpushed count). The fix moves the allow behind both.
- Test-harness vacuity, K4-K8 and K15: the rows assert outcomes that the pre-PR hook, or a mutant, also produces. The fix makes each row prove the arm it targets.

## Resume

Rulings: decision-challenges.md (F1-F4). Next: implement the fixes, run the suites and mutations, commit `review: ...`, then the fix-round from the panel sha.
