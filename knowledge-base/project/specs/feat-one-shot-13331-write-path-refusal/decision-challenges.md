# Decision challenges — feat-one-shot-13331-write-path-refusal

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 review-seat enforcement mechanism | technical | Ruled by CTO agent, 2026-12-02: deny-only PreToolUse guard requiring a fixed credential-strip prefix on every review-seat Bash call; no updatedInput - ADR-162 allows one rewriter per call and grep-rewrite.sh guards against a host freeze, while deny-only without the strip leaves inner gh/doppler calls open |
| F1-parse unparseable command in a matched seat | technical | Ruled by CTO agent, 2026-12-02: deny (scoped ADR-157 exception like ADR-256); an unparseable hook envelope still asks - a report-only seat loses one retry, and ask in a headless seat is unverified |
| F2 guard scope | technical | Ruled by CTO agent, 2026-12-02: ^soleur:engineering:review: only; amend test-design-reviewer and observability-coverage-reviewer so the lead passes data in the brief - exemptions drift and the operator named review seats |
| F3 deny list | technical | Ruled by CTO agent, 2026-12-02: gh, doppler, curl, wget, nc/ncat, ssh, scp, sftp, terraform, git network verbs, shells on non-literal/non-.sh/stdin operands, -c, eval, xargs/find shells, and a lone cd - matches the incident and the git-init seat exactly |
| F4 write-path interface | technical | Ruled by CTO agent, 2026-12-02: uniform --apply; no args or unknown arg exit 64; --help exit 0; alert scripts gate only the direct-exec block - deleting the block would make a no-arg run exit 0 silently |
| F5 census finds (sync-ci-ssh-access-token.sh, rule-audit.sh) | technical | Ruled by CTO agent, 2026-12-02: fold into this PR - same failure class and a known prod-write path |
| F6 xtrace arm and Rule D on sourced alert scripts | technical | Ruled by CTO agent, 2026-12-02: return 78 2>/dev/null \|\| exit 78; mirror ci-deploy.sh's transport confinement and fail-open destination pins on both Sentry curls - exit in a sourced file kills the workflow step |

## Plan review (2026-12-02, DHH + Kieran + code-simplicity) — consolidation

All findings are eng-panel and **mechanical**, and none drops operator-requested scope. They are
applied within the existing F1/F3/F4 rulings and add no new technical fork.

- Applied: git login closure in the prefix (`GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null`).
- Applied: argv0 `x`-flag deny folded into RS-SHELL.
- Applied: shared wrapper table, which covers `rtk`.
- Applied: RS-REASSIGN cut. Its login-shell and sudo/su parts moved to RS-SHELL; both panels fired, so delete was preferred over fix.
- Applied: prefix match is whitespace-tolerant.
- Applied: alert suites get `--apply` and a pin-matching fixture; the repush mutation suite was added.
- Applied: hook-registry parity sites added; hosted sessions are a no-op, as in ADR-277 D8.
- Applied: a real-envelope capture precedes the scope regex.
- Applied: one review SKILL.md seat-brief line, inside the byte budget.
- Applied: the amended agents degrade to "not provided".
- Applied: positive dry-run assertion, and the rule-audit learning is updated.
- Applied: kill-switch detection claim corrected; floor N is defined; the advisory-lint wording is accurate.
- Not applied: DHH 5 (bare refusal in the alert direct-exec block). The suites drive the direct-exec form, and CTO F4 kept `--apply`.
- Not applied: DHH 7 (discoverability via the whole suite). Preflight Check 10 rejects suites as the probe.
- Not applied: Kieran 8 (amend deployment-verification-agent). It emits queries for the operator and does not run them, per CTO F2.

## Deepen-plan (2026-12-02) — consolidation

These are mechanical refinements within F1 and F3. They add no new technical fork.

- Wrapper table move → word-scan plus a parity row. Moving the code would rewrite the destructive guard's mutation suite (M9a); the parity row gives the same no-drift property.
- RS-REASSIGN reinstated, narrow: security named a careless retry case. The narrow form names only the prefix variables, so none of Kieran's defects apply.
- Prefix extended for host-independent git and bash login channels. All measured.
- Not applied: deny every unknown argv0 (closed-world). Seats legitimately run many tools, and the property names only network clients and shells.
