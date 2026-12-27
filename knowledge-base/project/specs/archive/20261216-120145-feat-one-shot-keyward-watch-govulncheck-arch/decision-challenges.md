# Decision Challenges — `feat-one-shot-keyward-watch-govulncheck-arch`

All engineering choices in this bug fix (`env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install` inside `scan`, `LC_ALL=C sed 's/^/  | /'` stderr neutralization, `STUB_GO_RUN_EXEC_HOST=1` for `M12`) are reversible within the diff, set no durable external contract, and had unanimous reviewer agreement (Mechanical per `technical-ruling-delegation.md` §2). The two non-mechanical taste preferences resolved during planning are recorded below; there are zero unresolved technical forks and zero operator-only decisions.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 Keep `shape.py` `S4-govulncheck-install` and `S4-govulncheck-exec-binary` line-start-anchored and semantic rather than pinning literal shell flag order (exact env isolation enforced behaviourally by `C1`/`C10`/`M13`) | taste |  |
| D2 Classify `brand_survival_threshold` as `aggregate pattern` (daily CVE/dependency watcher outage degrades fleet hygiene and blocks O3 rather than causing an immediate single-user incident or data leak) | taste |  |
