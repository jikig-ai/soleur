# Decision challenges: #13123

| Item | Class | Ruling |
|---|---|---|
| Client-hook deny-list vs required CI check for KB-archive enforcement | technical | Ruled by CTO agent, 2026-11-29: option 2b - enforce KB archival as a `kb-archive` member step of the existing required `guards-ruleset` umbrella (merge_group always, pull_request when non-draft, live-read `kb-archive-exempt` label as the only hatch), hook code unchanged, no ruleset write - since 2026-10-15, 8 of 820 merges landed live rows, all owner feature-PR additions, 0 bot and 0 modified-sibling rows, so a hard check has no measured false positive; Phase 5.8 is vacuous (#12686) and could not carry it. Dissent: a raw bypass-actor `--admin`/UI merge is not bound by any required check and remains a residual; the evidence that would flip hard to advisory is a legitimate live-landing class appearing in merged PRs |
| A. `--ignore-submodules=none` on the census diff | technical | Ruled by CTO agent, 2026-11-29: accept - a `.gitmodules` `ignore = all` hides a gitlink and a required suite reds without the flag; CI-only test row, hook hole stated |
| B. Base ref `refs/remotes/origin/main` instead of `origin/main` | technical | Ruled by CTO agent, 2026-11-29: accept - a tag named `origin/main` made the merge base equal the head |
| C. Fail when BASE equals HEAD | technical | Ruled by CTO agent, 2026-11-29: accept on merge_group only - a self-compare is vacuous; pull_request may legitimately be empty |
| D. Failure text differs per event | technical | Ruled by CTO agent, 2026-11-29: accept - merge_group says label then re-queue, pull_request says label then re-run the failed job |
| E. Three more residuals (dispatch SKIP masks a red PR head, label not bound to a sha, PR-edited earlier programs) | technical | Ruled by CTO agent, 2026-11-29: accept - ADR and hook header; no scope or event arm changes |
| F. Output rules: count-only annotations, plain prefixed rows, `%` and non-printable to `?`, `##[` to `#-[` | technical | Ruled by CTO agent, 2026-11-29: accept - replaces constraint 7 "with rows" and constraint 8 "control bytes to `?`" |
