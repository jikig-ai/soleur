# CTO rulings on the review of PR #14745 (2026-12-26)

The numbers are the questions put to the CTO agent: 1 body on a read, 2 identity headers on an inject, 3 the download limit, 4 the 401 warn line, 5 a signal for `lfs-get`, 6 where a request never forwards, 7 the copied path rules, 8 the log lines, 9 host spelling.

Each line starts "Ruled by CTO agent, 2026-12-26:". I edited nothing in the worktree.

**1. Yes, refuse a body on every injected GET and HEAD** - `receive-pack-advert`, `forwardOr` and the Cloudflare adapter already do.
- One helper for `rest-read`, `archive-read`, `upload-pack-advert`, `repository-id` and `receive-pack-advert`: encoding not identity -> as today; then `body.length > 0` -> `deny(cls, "unclassified")`, no subreason; else inject.
- Not a listed change: I found no frozen row with such a body (by grep; the freeze test decides). Add rows 54a-54d to `NEW_ROWS`, nothing to `PR3E_CHANGES`.
- No CLO ruling needed (it only refuses more); add a line to the attestation notes.

**2. Yes, `inject` also drops the three** - no second identity may travel beside the token.
- `STRIPPED_HEADERS = ["proxy-authorization", "cookie", "x-github-otp", "idempotency-key"]`; `FORWARD_STRIPPED_HEADERS = ["authorization", ...STRIPPED_HEADERS]`. On `inject` the adapter still replaces `Authorization` itself.
- Tests: all three absent upstream on an inject, in any case, `_` spelling or duplicated.

**3. Scale the limit, and reuse a verified file** - a fixed 120 s cannot finish what the user approved.
- `limit=$((120 + size / 500000)); [ "$limit" -le 540 ] || limit=540`. 100 MB gets 320 s; the ceiling is reached at 210 MB. 540 + 5 s kill grace leaves room for the hash below 600.
- First refuse as `bad size` a leading zero (`0[0-9]*`; dash errors on `08`) and more than 15 digits (overflow).
- `LFS_LIMIT` is unchanged: 1 to 99, applied last, only shortens.
- Reuse check after the stand-in check, before `mktemp`: exact name `$dir/$oid.$ext`, regular file, sha256 equal -> print, exit 0.
- **Needed with it:** the prompt must tell the agent to set the Bash timeout to 600000 ms, or the tool stops at 120 s first. The CPO words it.
- Tests: limits for 0, 100000000, 210000000 and 10^12; a second call makes no client call; a corrupt existing file is downloaded again.

**4. Confirmed** - it keeps the signal and adds no field.
- Map on `ChainRuntime`, key `host + method`, same window logic as `reportHookFault`. It limits only lines that are warn because of the 401; a child line already at warn or above is never limited.
- Tests: 100 equal 401s -> 1 warn, 99 debug; another method or host -> its own warn; after the window -> one more; a new chain starts fresh.

**5. "None, stated on purpose", plus a blocking item on #13946 before any flag-on** - the script refuses without a stand-in, so nobody can reach it now.
- A marker needs a `PostToolUseFailure` hook and a CLO record. The item must name: limit reached, 403/429 on the batch, storage error, checksum mismatch, broken binary.

**6. Confirmed, with corrections.** `forwardOr(refusal, input, target)` returns `refusal` when `neverForwards` is true, before the encoding check. Drop the per-arm calls and the `receive-pack-advert` special case. Keep the archive-host exception for `unresolved` and the `GITHUB_HOST` condition in the own `unmatched` arm (codeload would forward otherwise).
- On github.com, `tail` = segments after the first two, decoded, lowercased, one trailing slash removed. Never forward when:
  - `isGitLfsTail(tail)`: `/^info\/lfs(\/|$)/`
  - `tail` is `git-receive-pack` **or `git-upload-pack`**, whatever the query
  - `tail` is `info/refs` and the raw query is not exactly `service=git-upload-pack`
- `graphql`: compare `decodePercent(segments[0]).toLowerCase()` in `matchPolicy`.
- Reasons: unresolvable name -> `not-allowlisted`/`no-repository`; another repository -> `not-allowlisted`/`outside-allowlist`; own -> `unclassified`; GraphQL in any spelling or method -> `graphql-refused`.
- LFS reply format: the same `isGitLfsTail` on the parsed target; raw `includes("/info/lfs/")` only when the target does not parse.
- Tests: add an escaped owner, an escaped repository and a `_` owner to both tables; `/%67raphql` for GET and POST; `/blob/main/info/lfs/x` still forwards and replies as text.

**7. Shared data plus a parity test, no import** - the runner image has no tsx, and the hook bundle does not hold the function.
- `test/infra/egress-chain/path-rules.json`, read by both scripts with `readFileSync`. One assertion in `egress-chain.test.ts`: it equals `secretsPathRules(["o/r"], [1])`.
- Mount the directory instead of the single file in the memory step of `egress-chain-measure.yml`.

**8. Not enough as one test** - it misses the failure paths, and ids.
- Put the check in the file's `afterEach`, over `logged`, `serialized` and the calls of `reportSilentFallback` and `mirrorWithDebounce`. Absent: repository names, stand-in, token, directory, and the repository id (use a distinctive one, such as 987654321).
- Plus one full-life test pinning the exact key set of `chain-live`, `child-line` and `chain-ended`.
- Mutation: `repositories` or `repositoryIds` on `chain-live` goes red.

**9. Add one probe row; no adapter change** - the premise is wrong: `bindHost` accepts upper case, one trailing dot and `:443` (rows 38a-38c).
- I measured the pinned v0.56.0 (sha256 matches the pin) and 0.65.0, with the same results:

| Request | Result |
|---|---|
| `Host` with `:443` | token |
| SNI and `Host` both upper case | token |
| only `Host` upper case or with a trailing dot | 400, nothing upstream |
| trailing dot in SNI | TLS error, nothing upstream |

- So the injector folds case and port as the model does. Row `replace-host-spelling` pins the first three (in `ORDER` and `PINNED_ROWS`), so a new binary version cannot change it silently.

**Dissent:** none. **Unverified:** whether GitHub acts on a GET body, or on a cookie or one-time code beside a token; 1 and 2 take the stricter side.
