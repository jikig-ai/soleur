# Decision challenges

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 two console sessions or one tuple expression | technical | Ruled by CTO agent, 2026-11-29: one tuple expression decoded with jq fromjson, both anchored regexes kept, one joint error naming both expressions - one state load and one doppler run, ports to #13006's wrapper, census rows unchanged |
| D2 add a real-terraform row to the infradir suite | technical | Ruled by CTO agent, 2026-11-29: yes, plus last-result-only doubles and a mutant restoring the two-line read; FAIL if absent under CI, skip locally, skippable rows not counted in G3_FLOOR (built stricter: counted whenever terraform resolves or under CI) - the doubles encoded the false behavior so only the real binary proves the contract |
| D3 merge during the #12931 freeze | technical | Ruled by CTO agent, 2026-11-29: may merge before the share-revoke 200 only with Ref #12931, the skip-apply token alone on its line in the squash body, no .tf file, no apply-deploy-pipeline-fix path and no other production apply - issue 12931 comment 7254443759 |
| D4 review seats without a scan receipt for the 730 KB sweep file | technical | Ruled by CTO agent, 2026-11-29: hold #13155 before every seat until #13101 lands, then rebase, port the stub hunk to argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh and review on a full-list ok receipt - the gate's written stop has no waiver, and only the owner can exempt one PR |
| D5 design-validity dissent from D1: a template string matched by one bash regex | technical | Ruled by CTO agent, 2026-11-29: D1 upheld unamended - the interpolated form fixes no reachable fault, and both seats recommend no change |
| D6 decode strictness, annotation rc/size, echoed control characters | technical | Ruled by CTO agent, 2026-11-29: all three additions allowed under D1 and required in this PR - they only narrow acceptance; a nonzero console rc still refuses and CONSOLE_OUT is never printed |
| D7 does the app release this merge can cut count as a production apply under D3 | technical | Ruled by CTO agent, 2026-11-29: no, and the step 6 invariant does not forbid merging now - apply means an apply of apps/web-platform/infra; five pre-arm checks and the post-merge checks are in session-state.md |
| D8 name the re-enabled SSH stage backlog in User-Brand Impact | technical | Ruled by CTO agent, 2026-11-29: yes, one bullet, threshold unchanged - the stage is ungated and the section omitted it |
