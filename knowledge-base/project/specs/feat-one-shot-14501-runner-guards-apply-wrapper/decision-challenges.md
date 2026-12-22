# Decision challenges: feat-one-shot-14501-runner-guards-apply-wrapper

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1. How `runner-apply.sh` runs the static window | technical | Ruled by CTO agent, 2026-12-22: call the existing `main.test.sh --guard-only` plus `terraform fmt -check -recursive`, once per invocation (plan and `--apply` both), after the tree check and before any mint, plan or apply, under `env -i` with PATH, HOME, LC_ALL, TF_PLUGIN_CACHE_DIR - existing entry point, no test-file change, more guards. The minted re-plan repeats the tree check, not the window. Dissent: if that repeat is dropped, the window must run again before the re-plan. |
| D2. Tree-check semantics | technical | Ruled by CTO agent, 2026-12-22: compare with `origin/main` resolved once to a SHA; refuse any diff, any index tag other than `H`, any untracked path (ignored ones included) except `infra/.terraform/`, and any failed git command; record the app tree id beside the saved plan and refuse `--apply` when it is missing or differs; export `TF_WORKSPACE=default` - a saved plan and the Worker bundles must come from the same reviewed tree. No dissent. |
| D3. Credential matrix and verb scoping | technical | Ruled by CTO agent, 2026-12-22: matrix accepted as written; `output` and `show` get the AWS state keys only and skip the inner doppler run; `--only-secrets` accepted; unparsed stage or enabled flag refuses; scrub with `unset`, never `env -i NAME=value` - one branch, fails closed before any write. Dissent: if `show` or `output` fails against the s3 backend with AWS keys only, give that verb the full plan credentials. |
| D4. `revert-worker` set | technical | Ruled by CTO agent, 2026-12-22: commit the set now, no committed-stage requirement; `runner-plan-shape.sh` changes only in its header set list - `OBLIGATIONS`, `NONRUNNER_TYPES` and `DEEP_ALLOW` are read only under `steady`. Do not widen the set to the pre-A1 full revert. |
