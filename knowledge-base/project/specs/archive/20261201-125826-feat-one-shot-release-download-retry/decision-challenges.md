# Decision challenges - feat-one-shot-release-download-retry

Plan: `knowledge-base/project/plans/2026-12-01-fix-release-download-retry-plan.md`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 retry any non-zero `terraform init` exit or only a matched download error | technical | Ruled by CTO agent, 2026-12-01: retry any non-zero exit, last exit code propagated, warning per retry - init writes no state, lock or lockfile here, and the wrapped coloured text makes a signature match unreliable |
| T2 which init sites get the retry | technical | Ruled by CTO agent, 2026-12-01: `inngest_host_replace` and `inngest_host` only - the per-merge `apply` ladder has 39 s of slack and 70 s of backoff breaks it; the other 13 sites stay under #12440 |
| T3 attempts, backoff and per-attempt bound | technical | Ruled by CTO agent, 2026-12-01: 4 attempts, sleeps 10 20 40, `timeout -k 10 90`, worst case 470 s - successful init measured 8 to 15 s over 11 runs and both job timeouts keep room |
| T4 curl flags for the Doppler CLI download | technical | Ruled by CTO agent, 2026-12-01: `-sSL --fail --retry 5 --retry-all-errors --connect-timeout 10 --max-time 60 --retry-max-time 180`, sha256 unchanged - matches the repo's scanned spelling and the measurement |
| T5 host-boot Doppler download in cloud-init-inngest.yml | technical | Ruled by CTO agent, 2026-12-01: not in this PR; recommended as a second one-file PR before the replace, else a named residual in the go request - editing it also starts a web release and deploy and changes the boot payload, but the host has no self-heal for that download |
| T6 extend scan_curl_flags to doppler | technical | Ruled by CTO agent, 2026-12-01: leave it to #12440 and pin by executing the install step - a doppler kind drags in about a dozen unfixed sites |
| T7 carry the apply kill-switch line in the merge | technical | Ruled by CTO agent, 2026-12-01: no kill-switch - a skipped apply is not delivery and the run is the first live evidence |
| T8 signal trap in the helper | technical | Ruled by CTO agent, 2026-12-01: `trap 'exit 130' INT` only, default TERM, with one test row - measured, a TERM trap only delays exit (9.0 s vs 0.0 s) while the INT trap is what stops the loop |
| T8 amended at review: three seats measured that the runner signals only the outer step shell, so the trap was never reached | technical | Ruled by CTO agent, 2026-12-01: T8 option A - keep `trap 'exit 130' INT` and default TERM; call `exec bash .github/scripts/tf-init-retry.sh` at both sites. Conditions: the trap comment must not claim the running attempt is killed; keep the exact-content T8 wiring row and the T9 INT row |
| T9 env-overridable delays or PATH stubs in the test | technical | Ruled by CTO agent, 2026-12-01: no env knobs, stub `sleep` and `timeout` on PATH, assert exact values and pass 124 through - same testability, and a runtime knob could be set by job env |
| overlap vehicle | technical | Ruled by CTO agent, 2026-12-01: #13154 is not a duplicate; the shared title is the fixed subject `emit-review-trailer.sh` writes on every fix round, both commits change 0 files, and #13154 has no retry code, so each change carries its own work; vehicle=this |
| O1 one extra PR before the replace for the host-boot download | operator (scope) | Authorize opening and merging one extra one-file PR before the replace (T5); its merge also runs a web-platform release and deploy and the per-merge apply. Default if not answered: not built, residual named in the go request |
| O2 the replace dispatch after this merge | operator (production-mutating) | Give a fresh typed go for `inngest-host-replace` after the parent's read-and-judge pass from main; merging this PR authorizes no dispatch |
