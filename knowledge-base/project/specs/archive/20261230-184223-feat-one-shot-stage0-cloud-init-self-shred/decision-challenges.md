# Decision Challenges — feat-one-shot-stage0-cloud-init-self-shred

Headless one-shot planning run for Stage-0 `cloud-init.sh` startup self-shred fix (Ref #9844, #9859, #14941). All implementation mechanics were fully specified from deterministic root-cause reproduction; no unresolved technical forks exist.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Brand-survival threshold set to `none` with scope-out override for `infra/stage0-cpx32-conformance/` | taste | assumed: none — disposable internal benchmark host with zero customer data, zero production network access, and zero user-facing serving surface; challengeable per ADR-267. |
| `cloud-init.sh` startup self-shred architecture (`cleanup startup`/`exit` split + `main()` wrapper + pure-bash `BS_TOKEN`-redacted `detail=` vs. deferring all shredding to `EXIT`) | technical | Ruled by CTO agent, 2026-12-30: Approved Option A (`cleanup startup` skipping `[ "$${_f}" -ef "$0" ]` + `main()` in-memory AST wrapper + `trap 'cleanup exit' EXIT` + pre-`poweroff` `cleanup exit` + pure-bash `BS_TOKEN`-redacted `detail=`) - Rejected Option B because leaving `user-data*`/`obj.pkl`/`cloud-config.txt` on disk across the 15-30 min run needlessly widens credential dwell time. |
