# For the CLO attestation of PR-3e (#11637)

## Points to put to the CLO

1. Notice s.1.1 says that after web access is turned off a new State B session "reaches none of these hosts". Not true when the
   flag read fails while the environment mirror is 0: that session gets today's token and hosts (memo s.15 item 14). Row 29.
2. Memo s.18 item 1 forwards every other `codeload` read; the code refuses a repository-less one. Row 3.
3. Memo s.18 item 6 lists changes "against commit `87db69acd1`"; the freeze test adds a second list from main commit
   `ce197d96cf`. Row 8.
4. L1.4 applied over CTO E3: a git endpoint without the exact upload-pack query keeps its refusal (`decision-challenges.md`,
   "E3 against L1.4: git endpoints in another spelling").
5. PR #14747 (issue #13872) changes the same notice and memo first: see `session-state.md`, "Merge of PR #14747".
6. L1 condition 4 is read as the CTO amended row 6 (`rulings/cto-review-ruling.md`): discovery without exactly the query of a
   fetch never forwards at any depth. The pack and Git LFS endpoints never forward behind at most two path segments, or three
   when the last ends in `.git`. Deeper, such a name is a file or folder in a repository's pages and still forwards. This only
   refuses more than before. Second amendment (CTO, 2026-12-27): the rule also holds when the address is escaped or in other
   letter case, when it ends in a slash, or when a part of its path ends in an escaped blank or goes on after an escaped control
   character, `;`, `?` or `#`. ADR-325 names this list and no longer says "however the address is spelled".
6. Conformance row 53h changed after the plan ruling: an own repository's Git LFS lock list is refused, no longer forwarded
   (CTO, 2026-12-26). Rows 53j (another repository's lock list, refused) and 53k (a page, forwarded) are new. It only refuses more.
7. After the review (CTO, 2026-12-26) the code refuses more, with no frozen verdict changed: a read with the token carries no
   body (rows 54a to 54d), an address that never forwards does not depend on a readable name (54e), GraphQL is refused in an
   escaped spelling (54f), and the client's cookie, proxy credential and one-time code are dropped on an `inject` too (23d).
8. The findings of the review's legal seat (L1 to L12) and of its data seat (DI-1): put to the CLO as one batch before the
   attestation.
9. "About one hour" for a Git LFS link is not measured.

All nine are ruled and applied (`rulings/clo-review-ruling.md`, 2026-12-26). The tables below quote the texts as they were before
that ruling: rows 3, 8, 18, 20, 21, 24, 28, 29 and 31 now have other words. Still owed at the attestation: the final head, the
flag and the empty PA-43 tables, and the re-read of section F.

## Compared with the code

Read on 2026-12-26 at `1fe142650b`: rows 4, 11, 13, 14, 18, 19, 21, 22, 32 now match the code. Open until the live rows pass: 34
and 35. Row 20 (the gateway's log format) and row 28 (teardown at the next dispatch, by code only) are not proven by a test here.

## Code claims in the legal texts

Sources: N = `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`;
M = `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`;
P = `knowledge-base/legal/compliance-posture.md` (2026-12-26 comment; repeats M s.18 in short form).
Paths are under `apps/web-platform/`. "Today" is the state while the code was still being written, not the final code;
"not checked" means the author of the list did not look. Sentences are quoted, or shortened with "...".

## A. Verdicts and headers

| # | Sentence | Where | Depends on |
|---|---|---|---|
| 1 | "The hook gives one of three answers" (token / without a credential / refuse); "Any error refuses." | N 1.1 How it works; M 18.1 | outcome union in `server/credential-broker/intercept-contract.ts`, `intercept.ts`; a thrown error or `internal` result never forwards |
| 2 | "recognised reads of the session's own repository" and Owner-approved writes get the token | N 1.1; M 18.1 | `classify.ts`, `egress-policy.ts` |
| 3 | Forward = other `GET`/`HEAD` to `github.com`, `api.github.com`, `codeload.github.com`, "and git fetches from other repositories" (upload-pack) | N 1.1; M 18.1 | same; `uploads.github.com` must never forward; repository-less `codeload` reads: plan AC1 excludes them from forward, the text does not |
| 4 | Removes "`Authorization`, `Proxy-Authorization`, `Cookie`, `X-GitHub-OTP` and `Idempotency-Key`" on a forward | N 1.1; M 18.1 | `STRIPPED_HEADERS` in `classify.ts` plus iron-proxy `handler.ts`. Today `STRIPPED_HEADERS` holds only `idempotency-key` |
| 5 | "GitHub receives the rest of the request, including any search terms in its address" | N 1.1 | query passed unchanged on a forward |
| 6 | Refused: "GraphQL, a write without approval and a request to upgrade the connection to WebSocket" | N 1.1; M 18.1 | M1 commit a1a88a0de9; GraphQL routes |
| 7 | "On `GET` and `HEAD`, a `_method` in a query value no longer refuses. A `_method` in a query key still does, in every reading." Other methods unchanged | M 18.6 | `isMethodOverrideQuery` in `egress-policy.ts` |
| 8 | "The verdict changes against commit `87db69acd1` are listed row by row in the freeze test." | M 18.6 | `test/credential-broker/conformance/verdict-freeze.test.ts`. Plan Guard 3 also adds a second list (17 rows) generated from a main commit, not from `87db69acd1` |

## B. Ids, LFS, stand-in, rules

| # | Sentence | Where | Depends on |
|---|---|---|---|
| 9 | Credential also on `GET`/`HEAD` "that name an allowlisted repository by the numeric id in the mint reply" | M 18.3 | `/repositories/<id>` routes; ids from `minted.repositories` |
| 10 | "... and to the Git LFS batch request for the session's own repository with the operation `download`" | M 18.3 | LFS route and exact-shape check |
| 11 | Handshake also carries "as numbers without names, GitHub's numeric ids of the repositories in the mint reply that passed readback, which refuses any repository outside the allowlist" | M 15.8 marker; N 1.2 item 1 last bullet | `repositoryIds` in `server/egress-chain/protocol.ts`; `mintScopedInstallationToken` in `server/github-app.ts` (`repository-outside-allowlist`: present today) |
| 12 | "An id is not a key and is never logged." | M 15.8 marker | no log or Sentry call carries ids |
| 13 | "The hook writes the stand-in into `Authorization` only when its verdict is to attach the credential." | M 15.8 marker | iron-proxy `handler.ts` |
| 14 | "The injector's configuration file also holds the stand-in"; mode `0600`, "in memory-backed storage outside the sandbox", "removed when the session ends"; "The token is not in that file." | N 1.2 item 1 last bullet; M 15.8 and 15.11 markers | config renderer and file writer in `server/egress-chain.ts` (files 0600 today); chain directory on tmpfs; dispose |
| 15 | Rules "match host, method and path, and the paths are those of the session's own repositories, by name and by numeric id"; they "replace the stand-in in `Authorization` with the token and do nothing to a request that does not carry it" | M 15.10 second marker | rendered `secrets` rules (`replace` mode). If the E7 fallback to `inject` mode is taken, this and #13 to #16 are false |
| 16 | "If a path rule failed to match, GitHub would receive the stand-in" | M 15.10 second marker | same; the stand-in is not stripped elsewhere |
| 17 | Fork network: refused and "a revoke of the token is attempted once" when a repository is not explicitly public and is a fork, has forks or allows forking, "or when a field needed for that check is missing" | M 15.10 first marker; N 1.1 and 1.4 (shorter: "private and is a fork, has forks or allows forking") | `mintScopedInstallationToken` (`repository-fork-network`, `repository-fork-fields-missing`): matches today |

## C. Hosts

| # | Sentence | Where | Depends on |
|---|---|---|---|
| 18 | With a running injector, commands also reach `registry.npmjs.org`, the Actions log storage hosts, `github-cloud.githubusercontent.com`, `release-assets.githubusercontent.com` | N 1.1 File and package hosts; M 18.4 | `allowedDomains` in `server/agent-runner-sandbox-config.ts`. Today the live list is the inject hosts only |
| 19 | This traffic "stays end-to-end encrypted" / "passes the forwarder and the gateway and is never decrypted" | N 1.1; M 18.4 | not in `inject-hosts.ts`; not on `NO_PROXY` |
| 20 | "The egress gateway records the host and the workspace" (these hosts, and the injector's own connection) | N 1.1, 1.2 item 3 vend bullet; M 18.2 | gateway log format; injector dials through the gateway. Not checked |

## D. Refused sessions

| # | Sentence | Where | Depends on |
|---|---|---|---|
| 21 | Open stages: `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network`, `flag-unreadable`, `scope-empty`, only with web access read as on and an installation known | M 18.5; N 1.1 Sessions without the injector | stage rule in `cc-dispatcher.ts` / sandbox config. Today `resolveBrokerPosture` returns `flag-unreadable` before it looks at web access, so the caller must check web access itself |
| 22 | Those sessions reach `github.com` and `api.github.com` directly, and npm and the log hosts through the gateway; not the two githubusercontent hosts | N 1.1; M 18.5 | `allowedDomains` = `ENTITLED_EGRESS_DOMAINS`; `NO_PROXY` keeps GitHub |
| 23 | "puts no GitHub token in its sandbox" | N 1.1; M 18.5 | no unscoped mint unless the posture is `off` (holds today) |
| 24 | Closed: "`web-off`, any refusal with no known installation, and any refusal with web access off or unread" | M 18.5; N 1.1 ("Three kinds of session") | same rule |
| 25 | A chain "disposed before the agent starts, or that ends after the agent has started, does not open this access" | M 18.5; N 1.1 ("stopped before the session began") | `disposed` stage stays closed |
| 26 | It "adds nothing to what the same session reaches today with the broker flag off" | M 18.5 | flag-off egress follows from `ghToken`, minted when an installation is known |
| 27 | At `web-off` npm and log hosts close too, "which a flag-off session given a GitHub token reaches today whether or not web access is on" | M 18.5 | `allowGithubEgress: Boolean(args.ghToken)` (holds today) |
| 28 | Web access is read at session start; on switch-off "the forwarder and its gateway token end, at the latest at the session's next dispatch" | M 18.9; N 1.1 Turning web access off | forwarder teardown in `cc-dispatcher.ts`. Not checked; CLO K3 says code and comments only, no test |
| 29 | "In a workspace enrolled in State B, a session started after that reaches none of these hosts." | N 1.1 Turning web access off | holds for `web-off`. While the env mirror reads 0 and the flag read fails or falls back, `resolveBrokerPosture` returns `off` and the session gets today's token and hosts (M 15.14), so the notice sentence has an exception that it does not state. M 18.9 says "While the flag is on" |

## E. Records and logs

| # | Sentence | Where | Depends on |
|---|---|---|---|
| 30 | A forward "writes no vend line and no approval row"; "The B-4 list gains no field" | M 18.2; N 1.2 item 3 vend bullet | `intercept.ts` audit calls; `vend-audit-keys.ts` unchanged |
| 31 | "a line with status 401 for one of the four inject hosts is logged at `warn` with the same fields", own `child_level` kept, never for `other` | N 1.2 item 3 scrubbed bullet; M 15.4 marker, 18.2; P | `child-line` emitter in `server/egress-chain.ts`, `line-scrub.ts` |
| 32 | "the scrubber also reads `host`, `status` and `method` from the `audit` object" | M 15.4 marker; P | `scrubChildLine` in `line-scrub.ts`. Today it reads top-level keys only |
| 33 | "Before it, the scrubbed line of a real request carried none of the three" | M 15.4 marker | iron-proxy's real line shape (CTO N10) |
| 34 | The line carries host, status and method "on refusals too" | M 18.2 | iron-proxy's refusal lines. CLO round 3: if wrong, delete ", on refusals too" |
| 35 | The injector and the hook "do not store or log" a signed link | N 1.1 Signed download links; M 18.7 | planted-link test, body and `Location` header |
| 36 | "no response body is read or stored" | N 1.1 How it works | the hook requests no response body |

## F. Not code, but re-read before the attestation

- A dated, read-only count of 0 rows in the three PA-43 tables, dev and prd (N `b11-v3`, M 18.11; wording: `rulings/clo-merge-14747-ruling.md`), and the dark posture (P): flag 0 in dev and prd, no Flagsmith override, PA-43 tables empty.
- "about one hour" for a Git LFS link (N 1.1; M 18.7): not measured.
- "no public document, toggle text, DPA item 18 or register row changes" (M 18.11; P): final `git diff --name-only`.
