# Decisions: factory runner on cpx12 (#14503)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Q1 swap as is, with a companion change, or not at all | technical | Ruled by CTO agent, 2026-12-31: make the cx23 to cpx12 swap with a small companion change in the same PR - the 3g cap can never bind on 2 GB, and the fix is free before A2 |
| Q2 container memory and workspace size | technical | Ruled by CTO agent, 2026-12-31: --memory 1g, --memory-swap 1g, /workspaces size=512m, /tmp unchanged, plus a host.test.sh row capping --memory at 1 GiB - one set of values fits both allowed types and the cap can bind |
| Q3 maximum concurrent stages and its contract comment | technical | Ruled by CTO agent, 2026-12-31: keep ADMISSION_CAP at 4 and rewrite its comment now without naming a server type - memory is the bound, and after A2 the edit needs a commit bump |
| Q4 which documents change here | technical | Ruled by CTO agent, 2026-12-31: in are the ADR-352 addendum with inline pointers, model.c4 in two places with regenerated JSON, the expenses row at 10.25 and the runbook type sentence; out are the variable default, legal documents and a new ADR - each item that is in would otherwise be false at an attended apply |
| Q4a the runbook section 3.2 sentence that #15061 also rewrites | technical | Ruled by CTO agent, 2026-12-31: leave it to #15061, and that part of Q4 is withdrawn - editing it here only creates a conflict; if #15061 is abandoned, the PR that replaces it as the A1 PR carries the fix |
| Q5 when the sizing is revisited | technical | Ruled by CTO agent, 2026-12-31: at a non-synthetic or child-process engine, a higher ADMISSION_CAP, a type under 2 GB, or any container exit 137, recorded in the ADR-352 addendum with a pointer in factory-runner.service - the real-engine gate already exists, so no new issue |
| Q6 bootstrap unpacks its downloads in /run | technical | Ruled by CTO agent, 2026-12-31: move the work directory to /var/tmp and assert it statically in host.test.sh - unpacking needs about 180 MiB and /run on a 2 GB host is only about 186 to 195 MiB |
| Q7 nothing makes the A2 commit pin include this change | technical | Ruled by CTO agent, 2026-12-31: state in runbook section 3.3 and the ADR-352 addendum that runner_commit_sha must contain PR #15077, with a git grep check - the pin is chosen in a later reviewed PR, so a new gate in runner-apply.sh is not worth its upkeep |
| Q8 sizes in the contract comment | technical | Ruled by CTO agent, 2026-12-31: no size and no server type in it - copying them into contract/ would make a later resize need a pin bump |
| Q9 the factory-runner figure in cost-model.md | technical | Ruled by CTO agent, 2026-12-31: change $7.09 to $11.41, in scope - it is the sum of the three expenses rows and sits in the not-counted list, so no total changes |
| Q10 Article 30 register PA-42 row (f) states 2 GiB | technical | Ruled by CLO agent, 2026-12-31: append a dated Superseded marker, keep the original words, state no new size - the register is append-only and a tmpfs size is not a retention period |
| Q11 other legal files and the type change itself | technical | Ruled by CLO agent, 2026-12-31: no other legal file and nothing further - same vendor, DPA, location, retention and security measures on an unprovisioned synthetic-only host |
