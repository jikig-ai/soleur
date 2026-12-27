# Session state — feat-credential-broker-pr3a0-11637

PR #13625 (PR-3a0 of #11637). Panel SHA b5e8fe2e0b (12 seats, 2026-12-06). Fix range b5e8fe2e0b..HEAD.
`<proxy>` stands for the registry proxy image.

## Dedup ledger (review round 1)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| "zot never holds an unsigned copy" comment false; image copied before signature | ordering: unsigned window at zot | pattern, code-quality, architecture, data-integrity, user-impact, security, history | 9f35e5312d (F42: sig-tag pre-check, signature before image) |
| signature tag may be absent at GHCR; generic copy failure | ordering: unsigned window at zot (same root) | code-quality, architecture, agent-native, performance | 9f35e5312d (`assert_sig_tag_at_ghcr`, reason=sig_tag_absent) |
| identity pinned to one org during ADR-340 transfer | identity: single-org pin | security, pattern, code-quality, architecture, user-impact | 9f35e5312d (F43: two exact pairs) |
| id-token job runs the bridge's unpinned Doppler install | token scope: id-token beside remote script | security, structural | 9f35e5312d (F44: mirror-ghcr / mirror-zot split, pinned step list); reusable-release residual added to #10431 |
| guard pins call text, not target values / pin reassignment / env / tool shadowing | guard assembly narrower than property | structural, test-design | 9f35e5312d (writersOf over target and identity pins; COSIGN_* and type -t refusals; no export) |
| completion-step checks matched as substrings; marker targets unchecked | guard assembly narrower than property (same root) | test-design, structural | 9f35e5312d (whole completion body pinned; per-target marker counts) |
| DONE echo template untested; setup refusal lines deletable | guard assembly narrower than property (same root) | test-design | 9f35e5312d (Guard 2d tail test; placement test) |
| Guard 2d fixture direction: one repo only | guard assembly narrower than property (same root) | test-design | 9f35e5312d (zot-shaped row) |
| one stage for all refusal causes | diagnosability: undifferentiated refusals | agent-native, pattern | 9f35e5312d (reason tokens) |
| sign() no retry, no stderr; non-idempotent re-runs | signing idempotence | performance, history, pattern | 9f35e5312d (F45: sign only while unsigned; rc and last line reported) |
| "wrongly signed" evidence was a key signature | evidence overclaim | security, code-quality, pattern | 9f35e5312d + f42bf06833 (F46: real keyless wrong-identity measured and pinned) |
| trusted root static vs live signing config | trusted-root drift | security, performance | 9f35e5312d (F48: refusal message names the shared root) |
| provenance file / obligations 1 and 8 / ADR-325 describe pre-signing state | record drift | code-quality, agent-native, architecture, history | f42bf06833 (audit addenda, ADR-325 amendment); provenance section carried to PR-3a (d1873bfa5e on its branch, F50 placement) |
| #13549 verify will fail until the first signing mirror | operator expectation | agent-native | issue comment on #13549 |
| PR-3b: signature is evidence only, no build-time verify | PR-3b constraint | user-impact, architecture | F49 row + #11637 comment |
| stale header/comments (engine, workflow, test, Guard 2b), --offline debt marker, F41 exception count, C4 edge | doc drift | code-quality, pattern | 9f35e5312d, f42bf06833, C4 commit |
| stale zot retention comment in cloud-init-registry.yml (pre-existing) | doc drift (pre-existing) | data-integrity, architecture | carried to PR-3a (d1873bfa5e); F50 amended + placement |
| Guard 3 / byte sweep near 16 s under load (pre-existing) | test timeout | test-design, performance, pattern | 9f35e5312d (60 s per-test timeouts) |
| copied signature cannot verify at zot (history P1) | refuted | history | none: measured rc 0 twice |

Structural-cause roll-up: two roots. (1) The guard pinned call text, not the values, environment and workflow checks it depends on (structural + test-design). (2) The copy order left an unsigned window at zot (seven seats).

## Mutation battery (fix range, sandbox, Guard 2 filter)

Control 190/190; 21/21 landed mutants killed (printf -v / read reassignment, GHCR repoint, early timeout shadow, count check deleted, DONE hardcoded, verify ignoring its argument, copy order swapped, completion `exit 1` dropped, `true ||`, bridge in the id-token job, verify push login, tools loop deleted, cosign presence deleted, unsigned predicate without rc, probe accepting rc 1, sign always, sig-tag check dropped, reason classification narrowed, paths drop trusted root, pairs swapped, second pair dropped). Three rows re-run with unique anchors (late timeout shadow, engine export, id-token on mirror-zot): all three killed, control green. Total 24/24.

## Dedup ledger (fix round 1 → round-2 fixes)

Fix round on b5e8fe2e0b..e3e9a2aa0c, 11 seats (security, structural, test-design, architecture, code-quality, pattern, user-impact, agent-native, data-integrity, performance, SAST). Round-1 findings: all closed or deferred by ruling (F36 restore half and F49 build-time verify to PR-3b). No P1. Two P2, both test-design.

| raw finding | canonical defect key | reporting seat(s) | fix |
|---|---|---|---|
| pin inputs (DIGEST, UPSTREAM_REPO, MIRROR_REPO, MIRROR_TAG) rewritable after print-pin | guard narrower than property: unpinned inputs (P2) | test-design, structural | single-writer pins on the four `pin_field` lines; `local`/`read` judged with expansions removed |
| `shell: true {0}` default/job/step turns run steps into no-ops | guard narrower than property: execution shell (P2) | test-design | workflow `defaults`, `env`, `concurrency` pinned; every job's key set pinned; every step's shell is bash |
| quoted `printf -v`, `unset`, a name passed to a writer helper | guard narrower than property: write forms | structural, test-design | dequoted `printf -v`; closed set (`unset`, `declare`, `typeset`, namerefs, `printf -v`, `read -a`, `mapfile`, `eval`) refused anywhere |
| `function timeout {` / `timeout () {` after the integrity loop | guard narrower than property: tool shadows | structural, test-design | last-definition grammar = definitionCount's; no engine function may carry a tool's name |
| `${COSIGN_X:=}`, SIGSTORE_*/TUF_* env | guard narrower than property: cosign env | test-design, security, structural | runtime refusal `^(COSIGN|SIGSTORE|TUF)_`; static writersOf over the same family |
| crane step body, mirror-zot step list, a pre-step writing $GITHUB_PATH | guard narrower than property: workflow steps | security, structural, test-design | crane body pinned in all jobs and the only $GITHUB_PATH writer; mirror-zot step list pinned; engine step bodies pinned |
| completion body compared but never run | guard narrower than property: completion check | test-design | each job's body run under bash against synthesized logs |
| zot copies read GHCR by tag after the digest check | check/use gap | architecture, structural | both zot copies by digest; `assert_sig_tag_at_ghcr` keeps and logs the signature digest |
| first pair's reason wins; "no matching attestations" read as identity mismatch | diagnosability: reason tokens | pattern, security | `not_verified` reason; transient answers outrank a mismatch |
| remedies wrong per mode (unsigned after sign, GHCR unsigned in mirror-zot, 404 in mirror-zot, sig tag read failure) | diagnosability: remedies | performance, architecture, pattern, agent-native | per-mode, per-target remedies; `sig_tag_absent` only on MANIFEST_UNKNOWN/NAME_UNKNOWN/404, else `infra` |
| successful sign output discarded; sig digest not printed | audit evidence | pattern, agent-native | cosign output kept on stderr; `IRON_PROXY_MIRROR_SIG tag= digest=` line |
| overclaims: "zot never holds…", "re-run adds no log entry", "three" cosign lines, Doppler unpinned, F44 issue, ADR log-entry fields, C4 "once per digest" | doc drift | code-quality, data-integrity, architecture, pattern | engine/test/workflow comments, F41/F42/F44/F45/F48/F49 amendments, ADR-325 wording; the C4 edge keeps "once per digest" because its JSON render needs the renderer, deferred off the contended machine (the ADR states the exact rule) |
| "merge writes nothing to production" | record drift | architecture | F22 corrected: no infra apply and no mirror, but the routine web-platform release fires (test under apps/web-platform/) |
| signature-with-no-image verifies | measurement | data-integrity | engine comment, F49 row, measurements |
| #13477 lacks the engine's signer pairs | follow-through | user-impact | comment on #13477 (retire order) |
| post-merge order not on #11637; failed-run reading | discoverability | agent-native | workflow header; comment on #11637 |
| ci-deploy.sh name drift | naming | pattern | recorded in F49 for PR-3b's shared constant |
| three fake-tool harnesses | duplication | pattern | declined: they drive three different surfaces (curl visibility, cosign/crane signing, whole engine) with different recorders; a shared helper couples them for ~10 lines |
| 15 SAST rows, SC1091 | — | semgrep-sast | all false positives (fixed inputs in test code; sourced file not followed without -x) |

Local battery on the round-2 tree was stopped at the operator's request (contended machine): 4 valid kills (unset second pair, spaced `timeout ()` late, workflow default shell `true {0}`, verify completion step `shell: true {0}`), 4 rows lost to load (exit 137/124, no verdict), 17 not run. CI on adc53ac35e green (rehearse re-run after a GHCR pull EOF; the draft `test` aggregate fails by design).

## Verification pass (round 2)

One read-only seat on e3e9a2aa0c..adc53ac35e: no P1; two P2, both fixed in the next commit.

| finding | fix |
|---|---|
| P2 writersOf's expansion-free `bare` view dropped quoted names (`read -r "DIGEST"`, `local "X"`), a hole round 1 had closed | `bare` also judged on the dequoted, expansion-free line; two rows added to the write table |
| P2 step-level `env` / `working-directory` unpinned | every step's keys limited; only the engine step carries `env`, pinned per job |
| P3 `local -rn`, `read -r "$1"` | combined nameref flags refused; a `read` with a runtime name refused on the raw line |
| P3 sig-tag reason classified across all three attempts | classified on the last attempt only |
| P3 SIG_DIGEST without a single-writer pin | pinned to its shape-checked read |
| P3 completion runner had no wrong-target case | row added |
| P3 "only step that writes $GITHUB_PATH" | "only inline step" |
| P3 unmeasured prose (log entry named in sign output; stale-root cause; log entry contents) | stated as expected/inferred, to be confirmed on the first mirror-ghcr run |
| C4 edge "once per digest" | carried: regenerate with PR-3a, whose merge is already the next production-touching change |
