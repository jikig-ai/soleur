# Decision challenges

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 two console sessions or one tuple expression | technical | Ruled by CTO agent, 2026-11-29: one tuple expression decoded with jq fromjson, both anchored regexes kept, one joint error naming both expressions - one state load and one doppler run, ports to #13006's wrapper, census rows unchanged |
| D2 add a real-terraform row to the infradir suite | technical | Ruled by CTO agent, 2026-11-29: yes, plus last-result-only doubles and a mutant restoring the two-line read; FAIL if absent under CI, skip locally, skippable rows not counted in G3_FLOOR - the doubles encoded the false behavior so only the real binary proves the contract |
