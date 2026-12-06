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
