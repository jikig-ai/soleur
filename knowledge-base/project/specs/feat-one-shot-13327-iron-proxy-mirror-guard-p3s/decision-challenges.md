# Decision challenges — feat-one-shot-13327-iron-proxy-mirror-guard-p3s

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 refusal diagnostics after routing the engine through bearer-curl.sh | technical | Ruled by CTO agent, 2026-12-04: pre-guard `bc_ok_var GITHUB_TOKEN \|\| { bc_refuse iron-proxy-image-mirror GITHUB_TOKEN \|\| true; fail visibility "...unexpected shape; not sent. <gh auth token remedy>"; }`; drop the kind-of-character text, rows assert the marker's `reason=` (control_char for \n \r, token_shape otherwise); add a row pinning that a trailing newline is now trimmed and sent - a value `case` would reintroduce a census-invisible second alphabet; `\|\| true` is required because bc_refuse returns 2 under set -e |
| F2 where the library is sourced; how the Guard 2c harness gets it | technical | Ruled by CTO agent, 2026-12-04: top level right after `ROOT=`, `fail setup` if it does not load; the harness lifts that exact line from the engine text - deleting the engine's source line reds the harness; ADR-280 decision 4 makes a missing library a hard failure |
| F3 add bearer-curl.sh to the workflow's pull_request.paths and to the pin test's selection edges | technical | Ruled by CTO agent, 2026-12-04: yes to both - a library-only change can break rehearse's live read; edge cost is small (library already in ~8 edge lists) |
| F4 Guard 2b crane-write allowlist shape | technical | Ruled by CTO agent, 2026-12-04: issue's allowlist plus: word-start-only `#` comments; command position after `$(`, `\|`, `;`, `&&`, `\|\|`, `timeout ... <secs>`, `retry`, and path-invoked `*/crane`; an unclassifiable `crane` fails; negative list adds gcrane, regctl, buildah push |
| F5 copy() call counter | technical | Ruled by CTO agent, 2026-12-04: occurrence allowlist - the four exact call texts as an exact set, count 4 - stricter than a positional regex |
| F6 gh_glob semantics | technical | Ruled by CTO agent, 2026-12-04: fail closed on `?`, `+`, `[` (no consumer; a home-made emulation is a bug surface); implement leading `**/` as zero-or-more directories (correct GitHub behaviour) |
| F7 four arm-F/E census edges from #13340 | technical | Ruled by CTO agent, 2026-12-04: fix item 1 (comment-strip, then case/esac depth, window closes at depth 0, plus a nested-case fixture row); record items 2-4 as fail-closed residuals in the Guard 3 header |
| F8 two pin-test nits | technical | Ruled by CTO agent, 2026-12-04: keep the é row, reword to "é pins that bc_ok's class is matched in the C locale"; move the xtrace describe beside the visibility rows |
| F9 ADR-280 amendment | technical | Ruled by CTO agent, 2026-12-04: none - the inline-wrapper clause already says the library is the form everywhere else and never listed this engine; name the clause in the PR body and the census comment |
| Production mirror/verify dispatch | operator (production-mutating) | Not part of this change: the PR touches no production surface; rehearse (throwaway zot, packages: read) runs on the PR. Any later mirror/verify dispatch still needs the operator's explicit go-ahead |

## Addendum — 2026-12-04 (work phase)

F3, selection-edge half, reversed by the implementer on measurement: adding `scripts/lib/bearer-curl.sh` to `AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS` is an INDEX-SHAPE edit outside the runner's registration grammar, which forces `runner-changed` (a full ~254 min local battery) on every affected run of this branch. CI runs fixed group shards, not `--affected`, so the edge only changes local selection, and CI's bundle run already covers the pin test (the block's own comment says so). The workflow `pull_request.paths` half of F3 stands.

## Addendum — 2026-12-04 (review)

| Decision | Kind | Ruling |
|---|---|---|
| R1 Guard 2b property and scope | technical | Ruled by CTO agent, 2026-12-04: (a) accidental-drift guard - substring crane scan, dequoted view, exact retry()/copy() bodies and retry call shape, exact bc_curl and zot curl lines, widened writer/dispatch denylist, library scan, per-mutant reasons; Property reworded with residuals - (b) is unattainable by text and an editable harness; bc_curl method-flag refusal filed separately |
| R2 AC3 selection edge for bearer-curl.sh | technical | Ruled by CTO agent, 2026-12-04: keep dropped (supersedes F3's edge half) - CI test-webplat runs on every library diff (oracle surface excludes the library; draft-light owes the battery at ready), the workflow's paths cover rehearse, and a bundle-level edge would select the whole web-platform bundle on every future library edit |

The work-phase addendum's "~254 min" figure has no recorded source in this branch; ADR-280 S9 records
~126 min for the full local battery. R2 rests on CI coverage, not on either figure.
