# Decision Challenges — feat-one-shot-12885-wallclock-parity

Headless one-shot planning run for issue #12885. This harness exposes no
Agent/Task spawning tool, so the plan-review panel, domain-leader fan-out, and
`soleur:engineering:cto` rulings could not be spawned in-process. Per the
technical-ruling-delegation contract, technical rows are recorded as
`pending - assumed: <default>` for the parent pipeline's batched CTO consult;
they are not operator questions. The cautious defaults below are the ones the
plan is written against.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Extend `plugins/soleur/test/required-checks-canonical-parity.test.sh` vs create a new parity suite | technical | pending - assumed: extend the existing canonical-parity suite. It already owns file-vs-file drift around `scripts/required-checks.txt`, is auto-globbed into the required `test-scripts` lane, and avoids a new suite registration plus edits to generated shard tables. The new parity block must remain independently fixture-tested so the host suite's breadth does not hide a vacuous block. |
| Include vs descope the wallclock-watch log-injection hardening | technical | pending - assumed: include it. The issue explicitly asks that it be considered, the exploit is committer-only but the patch surface is small, and the script already requires Python. The hardening must sweep every check-name-bearing emit site (`bn` diagnostics, the raw empty-key `line` diagnostic, breach diagnostics, report body/comment, and `--print-report` output), plus the raw `f3` adjacent to `bn` in one malformed-row line, not only the malformed-row lines named in the issue. |
| Sanitization policy for check names at emit boundaries | technical | pending - assumed: neutralize Unicode general categories `Cc`, `Cf`, `Zl`, and `Zp` to spaces at the emit boundary while keeping raw names as internal comparison keys. This covers ASCII control bytes, C1 controls, U+0085, bidi/format characters, U+2028, and U+2029. Use Python's `unicodedata` because the watch already requires Python and byte-wise `tr`/`sed` copies in the repo do not cover Unicode format characters. Read and write explicit UTF-8 byte streams with replacement decoding rather than relying on locale-sensitive text streams or argv, so invalid non-UTF-8 bytes cannot round-trip through surrogateescape. Preserve structural ASCII LF and TAB only in composed multi-line output; single diagnostic values neutralize them too. Do not mutate the names used for matching or sentinel identity. |
| Required-population parser semantics for the parity guard | technical | pending - assumed: derive the population exactly as the watch does — trim leading/trailing POSIX `[[:space:]]` whitespace, drop empty rows and rows whose first trimmed character is `#`, preserve inline `#` and interior spaces, include CLA rows, and do not reuse the canonical-parity helper output that strips quotes or excludes CLA. Measured bash/awk behavior does not strip U+00A0, so Python must use an explicit six-byte ASCII whitespace set rather than broad Unicode `.strip()`. TSV records must split only on ASCII LF, never Python `splitlines()`, because the latter treats U+2028 and U+2029 as row structure. The committed population currently has 14 unique rows. |
| Treatment of malformed or duplicate wallclock-bounds rows in the parity guard | technical | pending - assumed: fail closed. A row counts as a bound row only when it has exactly four tab-separated fields with numeric positive bounds and `margin_frac < 2`; duplicate `check_name` rows are invalid. This duplicates a small amount of parser policy, deliberately, because silently skipping unmodeled input would make the parity guard vacuous; fixture mutations pin the behavior. |
| Pre-merge insertion point | technical | pending - assumed: no workflow edit and no new required context. The existing suite is registered through the `plugins/soleur/test/*.test.sh` glob, the CI `test-scripts` job runs `bash scripts/test-all.sh scripts`, and the aggregate required `test` context depends on that job. The real committed-file assertion must invoke `python3` with the bounds TSV as a visible argv operand because the affected-test derivation is not interprocedural. Measured extraction misses the nested `$REPO_ROOT/...` form because the suite's command-substitution `SCRIPT_DIR` expands into an unresolved `${BASH_SOURCE[0]}` before a later `$BOUNDS_FILE`, while the simple repo-relative `$BOUNDS_FILE` form passes when `cd "$REPO_ROOT"` is kept off the `python3` line; fixture wrappers must not be allowed to hide the real edge. |
| Workflow-command `%` escape policy | technical | pending - assumed: percent-encode `%`, CR, and LF in the workflow-command diagnostic form after Unicode-category sanitization. `%` is the workflow-command escape introducer, so literal `%0A`/`%0D` text can otherwise decode into a forged line break even when the input carries no raw control byte. Ordinary report/comment output leaves `%` visible as text. |
| Tab-bearing required-check names | technical | pending - assumed: reject at ingestion as cannot-establish. The watch carries samples/findings through tab-separated files/fields, so a raw tab in a check name corrupts internal structure before any emit boundary can distinguish it from intentional TSV tabs. Rejecting tabs preserves exact matching for all representable names and lets output sanitization keep structural tabs safely. |
| Brand-survival threshold `none` | taste | assumed: none — repository CI machinery and weekly operational diagnostics only; no user-facing artifact, production data path, regulated data, or tenant-visible behavior. The worst broken outcome is a false-red or false-green engineering check. |

## Residual Risk Accepted In The Cautious Default

The hardening is display/log hardening, not a trust boundary. A committer who
can modify workflow or script contents can already produce misleading output
by other means. The patch removes injection through check-name data values at
the watch's existing emit sites; it does not attempt to make all committer-controlled
CI output trustworthy.
