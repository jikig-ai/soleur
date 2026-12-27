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

## Amendment of row 6 (fix round 1)

**Ruled by CTO agent, 2026-12-26: change the code, with a simpler predicate than the proposal: `info/refs` never forwards at any depth without the exact fetch query, and the pack and LFS endpoints never forward at repository depth** - it closes every address in SEC-F1. GitHub itself already refuses the page that your rule 2 would have cost. This replaces the tail definition in row 6; its reasons stay.

**Predicate** (github.com only, `path` = whole path decoded, lowercased, one trailing slash removed)

```ts
const GIT_ENDPOINT = /^(?:\/[^/]+){0,2}(?:\/[^/]+\.git)?\/(?:git-(?:receive|upload)-pack|(info\/lfs(?:\/.*)?))$/s;

neverForwards = path.endsWith("/info/refs")
  ? target.query !== "service=git-upload-pack"
  : GIT_ENDPOINT.test(path);
isLfs = GIT_ENDPOINT.exec(path)?.[1] !== undefined;   // the LFS reply format; the raw fallback for an unparseable target stays
```

- Before the endpoint it allows zero to two segments, or up to three when the last one ends in `.git`. That covers your rules 1, 3 and 4 in one expression. Keep the `s` flag: a decoded `%0a` must not hide an LFS path.
- **Not "at any depth" for `.git` (your rule 4).** A committed bare repository gives real pages with a `.git` folder deep in the path: `libgit2/libgit2/blob/main/tests/resources/testrepo.git/HEAD` answers 200. From four segments on, a pack or LFS name is treated as part of a page path.
- **`info/refs` is not limited to queries with `git-receive-pack`.** `GET .../blob/main/tests/resources/duplicate.git/info/refs` is a real file, and GitHub answers 403 "no longer supports git over dumb-http". The only loss is that page with some other query (`?plain=1` answers 200 today). Accepted.
- **`/x.git/info/refs?service=git-upload-pack` still forwards:** it is the exact fetch query, a read without a credential, and GitHub answers 404.

**Measured today, anonymous GETs:** six of the seven SEC-F1 addresses as written, `/a/b/c.git/info/lfs/locks`, and `/a/b/c/d.git/git-receive-pack` all answer 404. So this makes the sentences true; it does not close a live hole. I ran the predicate in a scratch script against the rows below: all came out as listed. I did not run the repository's tests.

**Refused**
- `/x.git/info/refs?service=git-receive-pack`, `/info/refs?service=git-receive-pack`, `/info/refs`
- `/git-receive-pack`, `/git-upload-pack`, `/x/git-receive-pack`
- `/a/b/c.git/info/refs?service=git-receive-pack`, `/a/b/c.git/info/refs`, `/a/b/c/info/refs?service=git-receive-pack`
- `/a/b/c/d.git/info/refs?service=git%2Dreceive-pack`, `/x.git/info/%72efs?service=git-receive-pack`
- `/a/b/c.git/git-receive-pack`, `/a/b/c.g%69t/git-receive-pack`
- `/x.git/info/lfs/locks`, `/info/lfs/locks`, `/a/b/c.git/info/lfs/locks`, `/a/b/c.git/info/lfs/a%0Ab`
- `/o/r/blob/main/info/refs` and the same with `?plain=1` (the accepted cost, pinned)
- every row of the two existing tables, unchanged

**Still forwarded**
- `/x.git/info/refs?service=git-upload-pack`, `/a/b/c.git/info/refs?service=git-upload-pack`
- `/o/r/blob/main/git-receive-pack`, `/o/r/raw/main/git-receive-pack`, `/o/r/tree/git-receive-pack`
- `/o/r/tree/main/info/lfs`, `/o/r/blob/main/info/lfs/x`, `/o/r/info/lfsx`
- `/o/r/blob/main/t/x.git/HEAD`, `/o/r/blob/main/t/x.git/git-receive-pack`

**Move one existing expectation:** `/info/lfs/locks` is in the forwarding list of `classify.test.ts` ("a page that only has `info/lfs` in its path still forwards"). It is now refused.

**Reasons:** the caller's refusal, as before. A path whose first two segments name no repository gets `no-repository`. `/a/b/c.git/...` resolves to `a/b`, so it gets `outside-allowlist`, or `unclassified` when `a/b` is the session's own. LFS addresses get the LFS reply format.

**Sentences:** ADR-325 stays, plus one clause: "deeper in a repository's pages, a file or folder that only has a pack or Git LFS endpoint's name is a page and still forwards". Say the same in the `neverForwards` comment. The CLO needs no new ruling, since this only refuses more; add a line to the attestation notes that condition 4 is read this way.

**Mutations, each must go red:** `{0,2}` to `{2}`; drop the optional `.git` group; `endsWith` replaced by the two-segment tail; drop the `s` flag.

**Dissent:** none.

## Second amendment of row 6 (after the second review panel)

**Ruled by CTO agent, 2026-12-27: read the path in two ways, plain and lenient, and refuse when either one matches** - an escaped blank, `;`, `?`, `#` or control character inside the path still forwarded (SE3-F1, SEC-E2-1), and the suffix rule of SEC-E1 refused real pages such as `/o/r/blob/main/docs/info/refs%20old.md` (UIE2-1, ARCH2-2). `GIT_ENDPOINT` and `info/refs` return to the exact forms above.

- **Plain:** decoded, lowercased, one trailing slash removed. **Lenient:** each segment also cut at an escaped `;`, `?`, `#` or control character, without blanks at its end; empty segments go.
- **Both, not the lenient one alone:** the cut can take away a segment's `.git`. `/a/b/c%3Bx.git/git-receive-pack` would then turn from a refusal into a forward.
- The exact fetch query stays the one exception for `info/refs`. `isGitLfsTarget` uses the same two readings.
- **Accepted loss:** a page named exactly `info/refs` plus such a mark. **Still forwarded, as before:** other characters after the name (`-x`, `%E2%80%8B`).
- No credential went with any of these addresses. The change only refuses more than the code before the second review.

**ADR-325, PR-3e item 1:** Ruled by CTO agent, 2026-12-27: name the closed list of spellings - "however the address is spelled" promised more than the code does.

**Dissent:** none.
