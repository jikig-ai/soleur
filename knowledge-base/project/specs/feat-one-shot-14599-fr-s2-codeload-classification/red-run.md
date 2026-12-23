# RED run: tests before the fix (#14599)

`bash plugins/soleur/test/fr-s2-probe.test.sh` against the unchanged `scripts/fr-s2-probe.sh`, 2026-12-23, exit 1. Labels and counts only.

```text
FAIL: clean public pair (all reads succeed both ways) exits 0
FAIL: clean -> verdict=no_token_delta, discharged=false
FAIL: clean -> shape codeload no_token_delta, wiring ok
FAIL: codeload token leg nonexistent: the API's 302 is followed and reads 404
FAIL: codeload token leg out_of_network: the API's 302 is followed and reads 404
FAIL: codeload token leg parent_reachable: the API's 302 is followed and reads 200
FAIL: codeload token leg parent: the API's 302 is followed and reads 200
FAIL: codeload gets exactly 6 requests (2 direct, 4 followed), none with a credential
FAIL: clean -> no control failed
FAIL: F13: the 12 anonymous calls (2 per HTTP shape, 4 followed codeload requests) were among the calls checked
FAIL: must-pass: the clean pair under a hostile network environment still measures (exit 0)
FAIL: SF2: the 12 anonymous calls were among the curl calls checked
FAIL: a followed 200 without gzip magic is named
FAIL: a followed 200 without gzip magic is not success
FAIL: follow-bad: codeload's own redirect is reported
FAIL: follow-bad: there is no second hop
FAIL: follow-bad: a codeload 503 is reported on both deny controls
FAIL: follow-bad: a foreign Location is refused, with no grant=
FAIL: follow-bad: neither a second redirect nor a 503 passes a control
FAIL: follow-cut: a transfer cut off after a 200 status line reads 000
FAIL: follow-cut: the cut-off leg alone makes the shape inconclusive (exit 1)
FAIL: follow-grant: a deny then an archive on retry reads success
FAIL: follow-grant: every token leg reports the grant's presence only
FAIL: follow-grant: the retry repeats the API request, so it follows a fresh Location
FAIL: follow-grant: the grant reaches curl on stdin only, never on argv, and with no credential
FAIL: not_readable exits 0
FAIL: all parent-path reads denied -> not_readable
FAIL: unproven upload_pack is EXCLUDED from the run verdict
FAIL: excluded upload_pack does not force exit 1
FAIL: a multi-line (non-escaped) PEM also mints
FAIL: follow URL: the bare archive URL is accepted
FAIL: follow URL: a capitalised header name is accepted
FAIL: follow URL: a grant query is accepted
FAIL: follow URL: no Location
FAIL: follow URL: the valid Location twice
FAIL: follow URL: a valid Location then a foreign one
FAIL: follow URL: an empty value
FAIL: follow URL: plain http
FAIL: follow URL: another host
FAIL: follow URL: userinfo
FAIL: follow URL: another repo
FAIL: follow URL: another SHA
FAIL: follow URL: the SHA plus one character
FAIL: follow URL: text after the URL
FAIL: follow URL: an empty query
FAIL: follow URL: a query with a quote
Passed: 383
Failed: 46
```

## Mutation matrix (plan Phase 3)

Run 2026-12-23 on scratch copies of a cut-down suite: the static pins, the stub, the `clean`, `ctl-iii` and `follow-*` scenarios and the Location table. The unmutated control passed 114 of 114. Row 3 (never follow, old 302 arm) is the RED run above. The full suite passes 429 of 429 on the fixed script.

| Row | Mutation | Failed rows |
|---|---|---|
| 1 | accept any codeload URL | 6 |
| 2 | take the last Location when several | 2 |
| 4 | keep the old token 302 arm beside the follow | 1 |
| 5 | follow with the token | 11 |
| 6 | URL back on argv | 1 |
| 7 | read the rate limit after the follow | 5 |
| 8 | stub answers 404 at the API again | 13 |
| 9 | refuse every Location | 23 |
| 10 | ignore a non-zero curl exit | 2 |
| 11 | the Location local keeps an inherited export | 3 |
| 12 | `REPLY` not emptied before the next child | 2 |
