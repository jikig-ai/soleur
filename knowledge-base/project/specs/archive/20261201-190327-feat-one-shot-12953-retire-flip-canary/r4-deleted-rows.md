# R4: why each deleted row may go (PR 13218, flip-silence suite)

Battery before: 69 presence rows, 87 mutation rows, 1 self-test (157). After: 58 presence rows, 111 mutation rows,
1 self-test (170). Mutation rows: 87 - 14 deleted + 38 added = 111. Presence rows: the first cut left 56; review round 1
added two closed-key-set rows (58).

## Deleted mutation rows (14), each with its only subject gone

| Row | Subject | Why its check is gone, or which surviving row covers it |
|---|---|---|
| M6 | canary local hand-copied instead of `replace()`d | the canary local and its `replace()` pin are gone |
| M7 | `replace()` swaps the tag | same |
| M8 | `replace()` search text drifts (a no-op) | same |
| M8b | `replace()` writes the real host | same |
| M9 | canary alert's `check_period` drifts | the canary block is gone; the production windows red under M9b (windows row) |
| M9c | canary alert gains an extra attribute | the canary block is gone; the structure suite's closed attribute set reds a new TOP-LEVEL attribute of the production alert only; nested blocks (escalation_target, metadata) and the exploration are held by the closed key-set rows (K1-K7, K9, K10) |
| M10a | canary operator `lower_than` | the canary block is gone; production: M1, R4 |
| M10b | canary `on_missing_data` | the canary block is gone; production: A4 |
| M11 | a canary `-target` line removed | not this guard's row any more: G4c requires the targets in 13218's own diff; after merge, the Phase 4-5 procedure plus the #12878 probe |
| M15 | text before the CANARY warning | the canary cause is gone |
| M16 | canary host planted in another infra file | no query reads that host any more; the `INFRA` mutate target went with its only user |
| R12 | a double space inside the canary's team name | the canary block is gone; the production value is exact in the pin row and reds under R9 |
| R15 | heredoc shows the `replace()` line, the real canary local is production's | the canary local is gone; the same lexer trick on the production local is R13 |
| R31 | R19 on the canary local | the canary local is gone; the production local is R19 |

## Deleted presence rows

Canary-only rows: the `replace()` line, the anti-collision host scan, both canary resources exist, the canary's own
exploration id, the canary names, the canary SQL local, the canary triple, the canary `treat_as_zero`, alert parity,
exploration parity, the byte-0 warning, the canary `-target` lines, and both canary pin rows. Parity held two things on the production pair. First, the
exploration's `team_name`, `chart_type` and `variable_type` values, now pinned in the production exploration pin row (N17, N18,
N19). Second, that no other key sits anywhere in the pair (exploration top level, chart, query, variable; alert
escalation_target and metadata); the two closed key-set rows now hold it (K1-K10).

## Retargeted, not deleted (each was the only row of a check or of one half of it)

R1 (a second production SQL local in the alerts file), M8c (the exploration reads another local), M14a (production
alert name), M9b (windows), R8 (the exploration source), M14, R7 and R29 (a third header, production name), M14b (a
decoy pair carries the production name), R10 (consumer count 1), R25 (hides the production local), A9 and A10 (rename
only the bare name and append a record of the retired canary). Re-texted: R19, R20, R21, and the mirrored rows
R3, R4, R16, R17, R18, R23, R26, R28 and R30 now walk the production alert only. Must-PASS rows R11 (padding tolerance)
and R22 (B4_TAIL over-fit) are relabelled, not deleted.

## Added: surviving checks that had no row of their own

| Row | Check |
|---|---|
| N1 | the host appears exactly once in the predicate |
| N2 | the one runbook-URL interpolation |
| N3 | S3's flip-block half |
| N4 | the predicate heredoc is readable |
| N5 | the emitter's throttle default is readable |
| N6 | the whole-predicate comparison |
| N7 | the `SYSLOG_IDENTIFIER` conjunct |
| N8 | no negation |
| N9 | the query/variable wiring |
| N10 | the production alert exists |
| N11 | the alert watches its own exploration |
| N12 | `alert_type = threshold` |
| N13 | the `lower_than` half of the operator row |
| N14 | the channel set |
| N15 | the clickable runbook URL |
| N16 | one alert watches the flip exploration (split out of the name-literal row, so each half has its own message) |
| N17, N18, N19 | the production exploration pins added with the parity deletion |
| N20 | the runbook stays in the `pull_request` paths |
| N21 | the raw header count keeps a wide label regex |
| N22 | the exploration half of the `-target` row (A3 is the alert half) |
| N23, N24 | the `query_type` and variable-name halves of the wiring row (N9 is the `source_variable` half) |
| N25, N26 | the runbook URL is the exact anchor and the whole value: another `flip-token-split-` anchor, a ternary suffix |
| K1-K7, K9 | the closed key set: exploration top level, chart, query, variable, escalation_target, metadata, a line it cannot read (`?`), and K9 for the raw half alone |
| K8 | must-PASS: a whole-line comment inside a block stays green |
| K10 | an empty multi-line block joins the exploration (`block:zz` is a key of its own) |
| N27, N28 | the incident text is one string from its opening quote, for each of the two greps: an expression that starts with a string literal (`"a" == "a" ? "" : "..."`) stands in front of it |

Each of the 58 presence rows has at least one mutation row that expects that row's own `[FAIL]` text. A row with several
conjuncts is not mutated once per conjunct. The `-target` and wiring rows now are; the window, channel and pin rows have one
or more conjuncts whose other keys are held by the pin rows, not by a mutation of their own.
