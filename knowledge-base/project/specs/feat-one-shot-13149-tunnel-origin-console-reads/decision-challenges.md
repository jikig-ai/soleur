# Decision challenges

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 two console sessions or one tuple expression | technical | Ruled by CTO agent, 2026-11-29: one tuple expression decoded with jq fromjson, both anchored regexes kept, one joint error naming both expressions - one state load and one doppler run, ports to #13006's wrapper, census rows unchanged |
| D2 add a real-terraform row to the infradir suite | technical | Ruled by CTO agent, 2026-11-29: yes, plus last-result-only doubles and a mutant restoring the two-line read; FAIL if absent under CI, skip locally, skippable rows not counted in G3_FLOOR - the doubles encoded the false behavior so only the real binary proves the contract |
| D3 merge during the #12931 freeze | technical | Ruled by CTO agent, 2026-11-29: may merge before the share-revoke 200 only with Ref #12931, the skip-apply token alone on its line in the squash body, no .tf file, no apply-deploy-pipeline-fix path and no other production apply - issue 12931 comment 7254443759 |
