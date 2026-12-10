# Decision challenges — feat-one-shot-13623-census-r2-repoint

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Repoint vs retire the old-login census R2 (`bb4a334a`) read | technical | Ruled by CTO agent, 2026-12-10: repoint to `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2` - the census is still the pre/post check for any old-login revoke sitting, `bb4a334a` is the last live user token there (ADR-329 keeps R2 until #13199), and retiring the check as its holder moves removes the only survival check; the R2-O4 precondition accepts "repointed". |
| Add a `case "$seen"` listing assertion for `soleur-r2-account-tokens/prd` | technical | Ruled by CTO agent, 2026-12-10: yes - an unlisted isolated project then stops with a precise "config not listed" reason instead of "is absent"; the archived bootstrap.sh project floor is not edited. |
| Assert anything about the broad copy while it exists | technical | Ruled by CTO agent, 2026-12-10: no - it would make the census depend on a transient state, a literal arm re-trips the precondition grep, and the catch-all `*34acd675*` arm already scans it. |
| Assert `CF_API_TOKEN_R2_SOLEUR` in the isolated project | technical | Ruled by CTO agent, 2026-12-10: no - a new-account token outside the old-login census's job; its expiry is watched by `r2-soleur-token-expiry-13505.sh`. |
| Rename the R2 stop message to the full isolated path | technical | Ruled by CTO agent, 2026-12-10: yes - `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2`, distinguishing pre- and post-repoint stops and naming the holder to check. |
| Amend the 8209 R2-O4 row ("the census script ... stays open") | technical | Ruled by planner under the CTO's repoint ruling, 2026-12-10: append a dated amendment naming #13873; `r2_o4_precondition` itself unchanged. |
| Plan-review challenge: cut the `case "$seen"` line (simplicity) | technical | Re-ruled by CTO agent, 2026-12-10: keep - it does not change safety (`r2=absent` already stops) but is the only signal separating "identity cannot list the project" (access) from "isolated copy deleted" (outage after R2-O4); dissent: cut it if the census ever prints the `seen` list. |
| Plan-review suggestion: live census run before R2-O4's delete | technical | Ruled by planner, 2026-12-10: not added - R2-O3 digest match plus R2-O4's per-name sha256 re-check already prove identity; a live run reads real values, outside this pipeline's names-only limit. |
| R2-O4 itself (irreversible broad-copy delete) | operator (irreversible authorization) | Not in this PR. Owner's typed go per the 8209 runbook R2-O4 row; this PR only clears its census precondition. |
