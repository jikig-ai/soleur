---
title: "LikeC4 Graphviz WASM triangulation silently drops views and dev-ledgered PR migrations must freeze into a follow-up migration"
date: 2026-12-16
category: engineering
tags: [likec4, c4-diagrams, supabase-migrations, review-hardening, streaming-caps, vitest]
symptoms:
  - "scripts/regenerate-c4-model.sh exited 0 while emitting 5 of 6 views and silently deleting views.containers from model.likec4.json"
  - "dev Supabase tenant-integration ledger recorded migration 204 before review fixes, preventing in-place edits to 204_factory_orchestrator_state.sql"
  - "Vitest mockResolvedValue(new Response(...)) reused a single Response stream across retries, turning attempt 2 into body_read_error"
module: C4 diagrams (knowledge-base/engineering/architecture/diagrams), Supabase migrations (apps/web-platform/supabase/migrations), Factory Orchestrator Worker & privacy client
synced_to: []
component: process
problem_type: workflow_issue
resolution_type: code-and-process-fix
root_cause: Graphviz WASM layout triangulation fails softly on dense TopBottom container graphs without failing the likec4 CLI exit code, and dev-Supabase CI applies numbered PR migrations immediately on push while review fixes are still in flight
severity: high
---

# LikeC4 Graphviz WASM triangulation silently drops views and dev-ledgered PR migrations must freeze into a follow-up migration

## Problem

During the ADR-344 Gate 3 offline engineering prep PR (`#14260`, Ref `#14038`, Ref `#14053`), two subtle failure modes surfaced during the 16-seat review and 7-seat fix-round review:

1. **Silent C4 `containers` view deletion:** Adding three Factory Orchestrator containers and five edges to `model.c4` and `views.c4` caused `likec4@1.60.0`'s Graphviz WASM engine to hit `shortest.c:333: triangulation failed` on `view containers of platform` (`autoLayout TopBottom`). `likec4 export json` exited `0`, writing `5 of 6 views` and silently deleting the entire L2 `containers` view from `model.likec4.json`. Even switching to `autoLayout LeftRight` dropped `containers` after retargeting an edge to `cloudflare`.
2. **Dev-ledgered migration immutability:** Pushing draft PR `#14260` ran `Tenant integration (dev-Supabase)`, which immediately applied `204_factory_orchestrator_state.sql` to the dev Supabase migration ledger. Editing `204` in place during review fixes would have drifted dev Supabase's applied ledger from the migration SQL and caused checksum/state divergence.

## Solution

1. **Restore 6/6 C4 views with explicit Graphviz spacing and assert view count:** Setting `autoLayout TopBottom 150 150` in `knowledge-base/engineering/architecture/diagrams/views.c4` gives Graphviz WASM sufficient rank/node spacing to triangulate cleanly (`6 of 6 views`, 68 nodes in `views.containers`). Always verify `jq -e '(.views | keys | length) == 6 and (.views.containers.nodes | length) > 0' knowledge-base/engineering/architecture/diagrams/model.likec4.json` after `scripts/regenerate-c4-model.sh`.
2. **Freeze dev-applied migrations and harden forward in `N+1`:** Kept `204_factory_orchestrator_state.sql` byte-for-byte immutable and placed all SQL review fixes (4 partial indexes, `factory_can_erase_tenant(text)`, sargable predicates, `UNION` + `JOIN` retention sweeps, Art. 15(4) ephemeral-salted SHA-256 pseudonymisation) in `205_factory_orchestrator_state_hardening.sql` with exact signature compatibility for `verify/204`.

## Session Errors

1. **LikeC4 Graphviz WASM triangulation crash silently dropped `views.containers` (`5 of 6 views`):** Regenerating `model.likec4.json` after adding Factory Orchestrator nodes/edges exited `0` with `views.containers` absent; switching to `LeftRight` after retargeting to `cloudflare` also produced `5` views until `autoLayout TopBottom 150 150` restored all `6/6` views.
   - **Prevention:** Immediately after `bash scripts/regenerate-c4-model.sh`, assert expected view count and non-empty `views.containers.nodes` with `jq -e` before committing `model.likec4.json`.
2. **Migration `204_factory_orchestrator_state.sql` was already applied to dev Supabase before review fixes landed:** Editing `204` in place would violate applied-migration immutability on dev Supabase.
   - **Prevention:** Check whether `tenant-integration` has already applied a new migration before applying review edits; once applied to dev, freeze `N` byte-for-byte and ship all hardening in migration `N+1`.
3. **First draft of migration `205` mismatched column and parameter names from `204` (`p_actor_id` vs `p_decided_by`, `current_stage` vs `stage`):** Caught immediately by Vitest migration tests before commit.
   - **Prevention:** Read the full base migration (`N`) immediately before drafting `CREATE OR REPLACE FUNCTION` replacements in `N+1` so parameter names, columns, enums, and JSON return keys match verbatim.
4. **Migration `205` initial `lower(coalesce(..., ''))` predicates and `OR EXISTS` retention queries defeated partial B-tree indexes:** Caught by `performance-oracle` and `data-migration-expert` fix-round review seats; fixed with sargable `=` predicates (matching write-time `lower(btrim(...))` normalization), `factory_approvals_active_expires_at_idx`, and `UNION` + inner `JOIN` branches.
   - **Prevention:** Verify every `WHERE` clause in new SQL RPCs against the exact indexed column expressions and avoid `OR EXISTS` inside batch-capped retention deletes.
5. **Vitest `mockResolvedValue(new Response(...))` reused a single `Response` body across `eraseFactoryTenant` retries:** Attempt 2 hit `body_read_error` instead of exercising the 4-attempt `art17_purge_incomplete` retry loop. Caught by `test-design-reviewer`; fixed with `mockImplementation(async () => new Response(...))` plus call-count and Sentry tag assertions.
   - **Prevention:** Always use `mockImplementation(async () => new Response(...))` (never `mockResolvedValue(new Response(...))`) when testing retryable HTTP clients, and assert both attempt count and terminal reason.
6. **Non-streaming `res.text()` byte caps buffered chunked bodies before rejection, and `PRIVATE_OR_METADATA_HOST_RE` false-positived `fc`/`fd` DNS names while missing `[::ffff:...]` IPv6 literals:** Caught by `performance-oracle`, `security-sentinel`, and `typescript-reviewer`; fixed via streaming `res.body.getReader()` helpers (`readBoundedResponseText` / `readBoundedJson`) and rejecting bracketed IPv6 literals (`\[`) cleanly.
   - **Prevention:** Always enforce outbound HTTP response caps via `res.body.getReader()` with incremental UTF-8 byte counting + `reader.cancel()`, and test both public `fc-`/`fd-` hostnames and IPv4-mapped IPv6 literals (`[::ffff:169.254.169.254]`, `[::]`) in SSRF regex unit tests.
7. **`decision-challenges.md` prose triggered `lint-infra-no-human-steps.py` in CI (`lint-bot-statuses`):** Co-occurring `Operator` and `terraform apply` tokens in the `G3-op1` row failed CI until reworded.
   - **Prevention:** Run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` locally before pushing any PR that updates `decision-challenges.md` or plans referencing IaC gates.
8. **CLI script path/flag mismatches during verification (`--dir` vs `--run-dir`, unquoted `--files`, `apps/web-platform/scripts/lint-migration-*.sh`, worker `tsc` binary path):** Resolved inline without impacting branch code.
   - **Prevention:** Check `--help` or exact script paths once before chaining multi-command verification invocations.
