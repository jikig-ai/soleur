# Decision challenges

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1. #14555: build the endless stand-in writer the brief names, or fix the recorder | technical | Ruled by CTO agent, 2026-12-26: fix the recorder only (one read of `/proc/$$/status`, one record per call or `unknown`, `pipe_ok` needs exactly two clean records); no endless writer - the fault is the lost record, not when the writer dies. With the endless writer and the same verdict, 2, 3 and 4 of 15 runs were still wrong under load (lookup mutant, read mutant, unmutated row); with this fix, 0 of 60 for each. Dissent: the mask is a proxy; no row proves the real lookup ends early on a large journal |
| T2. #14550 item 1: how `lint-guard-contract.py` enforces `**Threat model.**` | technical | Ruled by CTO agent, 2026-12-26: a missing field fails only when plan paths are passed (deepen-plan 4.11); a placeholder fails in every mode - this enforces at authoring time and cannot turn main or a sibling branch red for a plan that never had the field. Dissent: the same file can pass the sweep and fail by explicit path; a plan that skips deepen-plan is not checked |
| O1. The brief asks for a stand-in writer that keeps writing until it is killed; this PR does not build it | operator (scope) | Accept the PR without that writer; the stated outcome (both rows deterministic, unmutated row bounded) is met another way (see T1) |
| PR body facts for #14555 and #14550 | taste | Jitter runs, 60 each (lookup mutant, read mutant, unmutated row): 12, 15 and 6 wrong before; 0, 0 and 0 after. #14550 item 3 needed no edit: expenses.md already reads 2026-12-25. The merge starts a normal release; the terraform apply is skipped by `[skip-web-platform-apply]` |
