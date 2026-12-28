---
title: "feat(credential-broker): allow gh commands that use GraphQL by checking which repositories a query targets"
type: feat
date: 2026-12-28
slug: feat-credential-broker-graphql-repo-check
branch: feat-broker-graphql-repo-check
issue: 14892
closes: 14892
draft_pr: 14894
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
brainstorm: knowledge-base/project/brainstorms/2026-12-28-broker-graphql-repo-check-brainstorm.md
spec: knowledge-base/project/specs/feat-broker-graphql-repo-check/spec.md
---

# Credential broker: gh commands that use GraphQL

## Overview

With the credential broker on, the egress hook refuses every GitHub GraphQL request, so everyday `gh` read commands and `gh pr create`
fail. This plan delivers four pull requests: a pinned and current gh, pull requests over REST through the existing approval card, a
measurement of what a repository-limited token reads over GraphQL, and GraphQL reads that the hook checks and rewrites. The broker stays
off in every environment.

| PR | Content | Branch | Depends on |
|---|---|---|---|
| 1 | gh 2.108.0 from its release `.deb`, checked by sha256 | new, from main | nothing |
| 2 | Agent text and a real-proxy row for opening a pull request over REST | new, from main | nothing |
| 3 | Token-reach measurement, recorded in ADR-325 | new, from main | nothing |
| 4 | Checked and rewritten GraphQL reads, with the ADR, C4 and legal records | this branch, draft PR #14894 | starts after PR 3's result, merges after PRs 1 and 2 |

PRs 1 to 3 say `Ref #14892`. Only PR 4 closes it. The brainstorm, spec and this plan live on PR 4's branch and are archived there.

## Research Insights

### Premise Validation

#14892, #11637, #14778, #11625, #9601, #13946 and #13618 are open, and no merged pull request closed them. Every broker, test and Dockerfile
path below exists on origin/main. ADR-325 does not reject this mechanism: R38 asks for it. No community skill or agent overlaps.

### Measured for this plan (2026-12-28)

Read-only, with the developer's own login on public repositories, or locally.

| Fact | Consequence |
|---|---|
| `repository(owner:, name:)` follows a repository rename by default. `followRenames: false` makes an old name fail | The hook always adds `followRenames: false` |
| `resource(url:)` is case-sensitive: `CLI/CLI` returns null where `cli/cli` works. It does not follow an old repository name | The hook compares with the list in lower case, but forwards the spelling that GitHub returned |
| iron-proxy v0.56.0 and v0.65.0 set the content length from the changed body, and keep the client's own body when the changed one is empty (`applyModifiedRequest` in its `grpc.go`) | A rewritten body of another length can work; a premise row proves it. An empty one is refused |
| graphql-js 16.14.2, `graphql/language` only: 105 KB bundled, 25 inputs. The 17 captured gh queries: at most 350 tokens and 1,695 bytes, 0.4 ms each to parse and print | Limits below can be tight |
| Peak memory: about 20 MB more for gh's queries, 23 MB at 5,000 tokens, 41 MB at 10,000, 47 MB for a 2.9 MB body, 90 MB for repeated 15 KB queries | Limits: 64 KiB body, 4,000 tokens. The chain's last CI peak was 179,900 kB of 262,144 kB |
| Nesting of 2,000 levels parses, 5,000 throws `RangeError` | Any throw of the parser is a refusal, never `internal` |
| gh 2.108.0, published 2026-12-16. `gh_2.108.0_linux_amd64.deb` has sha256 `76a64c047e63e296c7dc193ec56918dd852b6da8f1dbeeab5e60eb1faed01b7f` | PR 1's constant |
| No transferred issue was found among 260 numbers checked in two public repositories | Still open: PR 3 |

`BROKER_TOKEN_PERMISSIONS` has no `statuses` and no organization projects permission. PR 3 checks what `statusCheckRollup` and
`projectItems` answer without them.

### Code anchors (under `apps/web-platform/`)

- `server/credential-broker/egress-policy.ts`: `matchPolicy` returns `{ route: "graphql" }` for every spelling of the path.
- `server/credential-broker/classify.ts`: `classifyRequest` refuses that route with `graphql-refused`. Reuse `isJsonContentType`,
  `contentEncoding`, `onAllowlist`. `isLfsDownloadBatch` is the precedent for a strict JSON body.
- `server/credential-broker/intercept.ts`: `run()` scans `c.decoded` for the stand-in after `classifyRequest`, then injects.
- `server/credential-broker/intercept-contract.ts`: the `inject` verdict has no body. Its header and adapter obligations 2 and 3 say so.
- `server/egress-adapters/iron-proxy/handler.ts`: the `inject` arm already sends `modified_request` with body bytes.
- `server/egress-chain.ts`: `secretsPathRules`. `test/infra/egress-chain/path-rules.json` is its pinned copy.
- `server/egress-chain/protocol.ts`: `CHANNEL_SUBREASONS` is pinned equal to `VEND_SUBREASONS`.
- `server/approval/canonical.ts` (`VEND_REST_ENDPOINTS`) and `server/approval/vend-rest-body.ts` already admit `POST /repos/{repo}/pulls`.
- `test/infra/egress-chain/measure.test.sh` reads `ARG GH_VERSION=` from the Dockerfile and downloads that gh for the session rows.

### Learnings applied

- `knowledge-base/project/learnings/security-issues/2026-12-28-github-ignores-the-repository-id-inside-a-node-id.md`: no check on a node id.
- `knowledge-base/project/learnings/2026-12-26-the-parser-accepted-what-the-card-was-never-checked-to-show.md`: forward what was checked.
- `knowledge-base/project/learnings/2026-10-06-a-permission-table-is-not-the-endpoint-and-the-first-real-run-found-it.md`: a row on real GitHub.
- `knowledge-base/project/learnings/2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`: captured fixtures.
- `knowledge-base/project/learnings/2026-07-20-the-lint-i-wrote-to-catch-a-fail-open-shipped-the-same-fail-open.md`: refuse by default.
- `knowledge-base/project/learnings/2026-04-18-server-bundle-transitive-next-headers-leak.md`: run the bundle, do not only build it.

### Property List

1. The gh in the image is exactly the version and the bytes the repository names.
2. The agent can open one pull request with the Owner's approval.
3. ADR-325 states a repository-limited token's GraphQL reach as measured.
4. The promised `gh` reads work for the session's own repositories.
5. No GraphQL request gets the credential unless the hook resolved every repository it names to the session's list.
6. GitHub receives only query text that the hook wrote.
7. A refused command tells the agent what to run instead.
8. Nothing changes with the broker off.

### Cut List

- Vendored GitHub schema → property 5 → the closed table already refuses unknown fields.
- Allowlist of gh's exact query texts → property 4 → breaks at each gh update, and the table covers it.
- GraphQL writes and a new approval card → property 2 → the REST card exists.
- A repository id check on node ids → property 5 → GitHub ignores that id, so it proves nothing.
- A new workflow for PR 3 → property 3 → `egress-chain-measure.yml` already has a dispatch trigger.
- An audit line for allowed reads → no property → REST reads write none.

### Open Questions

- Does `repository.issue(number:)` or `resource(url:)` follow a transferred issue? PR 3.
- Does a token without `statuses` get check results? PR 3 with the workflow token; the App token before any flag-on (#13946).

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| TR4: an exact own-repository URL is forwarded | `resource(url:)` is case-sensitive, and the session's list is lower case | Match without regard to case, forward the client's spelling after a whole-string match |
| TR2: `repository` with owner and name on the list | GitHub follows renames, so a listed old name can lead to another repository | Always add `followRenames: false` |
| TR1: bounded in tokens and depth, inside the 3 MiB cap | Memory grows with body size | GraphQL has its own 64 KiB cap |
| FR1: install from the `.deb` | The session rows download the `.tar.gz` and trust the release's own checksum file | The rows use the same `.deb` and the committed sha256 |
| FR2: a row for `POST /pulls` | The card, the body rules and the endpoint exist; no row runs it end to end | PR 2 adds the row and the text only |

## Stack Skills

- `soleur:typescript-node` (tsconfig present): all hook, adapter and test code.
- `soleur:nextjs-react` (detected): applies only as the host app; no component changes.

## Proposed Solution

### PR 1: gh from its release package

1. In the `runner` stage, replace the apt repository, its key and the version fallback with a download of
   `gh_${GH_VERSION}_linux_amd64.deb` from the GitHub release, `sha256sum -c` against `ARG GH_DEB_SHA256`, then
   `apt-get install` of the local file. Keep the layer above `ARG BUILD_VERSION`. A mismatch fails the build.
2. End the layer with a check that `gh --version` names `${GH_VERSION}`, and keep the `SOLEUR_GH_INSTALLED` line.
3. Rewrite the comment above it: the old one explains a fallback that no longer exists.
4. `measure.test.sh` takes gh from the same `.deb` and sha256 (`dpkg-deb -x`), so the rows run the image's bytes.
5. A `runner-gh` check in `egress-chain-measure.yml`'s `runner-build` job: version, and no apt source for gh.

An outage of github.com now fails the build, as the OpenCode download already does. The daily image scan reports a stale gh.

### PR 2: open a pull request over REST

1. `OPEN_PR` in `vend-agent-text.ts` names the command and that it needs the Owner's approval:
   `gh api -X POST repos/{owner}/{repo}/pulls -f title="<title>" -f head=<branch> -f base=<base> -f body="<text>"`, with
   `-F draft=true` for a draft. If the approval card is refused, the user can still open it on GitHub.
2. The live prompt gets a bullet with the same command: push first, then run it, tell the user the card is waiting, and repeat the exact
   command after the approval. `chain-dead` keeps its text, because no API is reachable then.
3. Search the other session prompts for statements that a pull request cannot be opened, and correct those that are then wrong.
4. New row `sdk-open-pull-request`: the command as the prompt spells it. First run: refused, one card with repository, head and base, nothing
   upstream. After approval: one credentialed POST and the new address printed. Third run: a new card, no second POST.
5. New rows in the copy deck. CPO approval, and the copywriter sign-off that #13618 asks for.

### PR 3: token reach

A `graphql-token-reach` job in `egress-chain-measure.yml` runs `test/infra/egress-chain/graphql-reach.mjs` with the job's own token.
Permissions: `contents`, `issues`, `pull-requests`, `checks` and `actions`, all read. That is the broker's set, without write.

- **Where it runs:** the public checks on pull requests that touch it. The checks with a private target only on `workflow_dispatch`.
- **Private target:** a dispatch input. The job reads it from `$GITHUB_EVENT_PATH`, masks it before anything else and never puts it in an
  `env:` block, because GitHub prints those. The output is a fixed list of check names with `pass`, `fail` or `inconclusive`.
- **Target exists:** the developer's login confirms it just before the dispatch, and prints only yes or no. Without that, "nothing
  returned" would prove nothing.
- **Checks:** TR5's 1 to 5, plus a repository rename with `followRenames: false`, letter case, `totalCount` of linked items, a requested
  team's name, and `statusCheckRollup` without the `statuses` permission.
- **Transferred issue:** use a public one if one can be found. Otherwise create one labelled test issue in this repository, transfer it to
  another public repository of the organization, and delete it after the run.
- **Result:** a dated "Measured outcome" in ADR-325, replacing "inferred, not measured" for this token type. The App token's reach stays
  "inferred" until #13946's measurement. An `inconclusive` check counts as a failure for the gate.

**Gate for PR 4.** Failure of check 2 or 3: PR 4 stops, and #14892 says why. Check 4: `projectItems` leaves the table. Check 5: the form
that follows a transfer is refused; if no form remains, the CLO rules again.

### PR 4: checked and rewritten reads

**Two new files in `server/credential-broker/`.**

- `graphql-fields.ts`: the table. Each entry is one kind of node with its GitHub type name and its fields. A field is a value or leads to
  another kind, and lists its permitted arguments. An own pull request and a linked one are different kinds, so the same field name can be
  allowed under one and refused under the other.
- `graphql-read.ts`: `rewriteGraphqlRead(bytes, repositories)`, pure. It returns the new body, or one refusal subreason.

**Order of the check.**

1. Request form: POST, raw target exactly `/graphql`, JSON content type, no content encoding, at most 64 KiB. A strict UTF-8 JSON object with
   only `query`, `variables` and `operationName`.
2. `parse` with `maxTokens: 4000` and `noLocation`. Depth at most 24. Exactly one operation, of type `query`. No directives.
3. Walk from the root with the table. Fragments are expanded in place, each time in the kind they are used in. A fragment cycle or more than
   4,000 fields is refused.
4. Every `repository` resolves owner and name from literals or variables. It must be on the session's list. The hook writes the checked values
   as literals and adds `followRenames: false`.
5. Rewrites: `id` under an own pull request or issue becomes `id: url`; `node(id:)` with an own URL becomes `node: resource(url:)`;
   `isRequired(pullRequestId:)` becomes `isRequired(pullRequestNumber:)`. A client alias is kept as the response name.
6. `print` the new document. Variables are rebuilt from the ones still used: text, number, true or false, null, and lists of these.

**Permitted roots:** `repository`, `node` in the rewritten form, `__typename`, and `__type` with a literal name and the names of its fields or
values. **Links** give id, number, title, address, state and the repository's or owner's name, one level deep. People give id, login and name.

**Verdict.** `inject` gains an optional `body`, set only for GraphQL. The stand-in scan covers it. In `handler.ts`: a verdict body replaces the
client's; an empty one, or a request to `/graphql` without one, becomes the internal refusal with the fault `reply-guard`. The Cloudflare
adapter, which only tests import, refuses an `inject` with a body.

**Path rule.** `secretsPathRules` gains `POST /graphql` on the API host. It cannot name a repository, so the hook and the token's scope are the
only two controls there. ADR-325 says so.

**Refusals.** Reason `graphql-refused`, class `graphql`, and a closed set of subreasons. Each has its own text:

| Subreason | When | The text names |
|---|---|---|
| `graphql-write` | a mutation or subscription | the REST command for a pull request, and for a comment |
| `graphql-search` | `search` | the REST list with the same filter; says that a filtered list can be incomplete |
| `graphql-repository` | another repository, or a link followed too far | `gh api repos/<owner>/<repo>/...` and `git clone`, without a credential |
| `graphql-field` | a field, argument, id or root the table does not have | `gh api repos/{owner}/{repo}/...` for the item |
| `graphql-form` | anything that does not parse or exceeds a limit | the same, and not to retry it unchanged |

The live prompt says that the seven read commands work for this conversation's repositories, that some links may be missing, that `--json id`
prints an address, and which list filters need REST.

**Fixtures.** `capture-gh-queries.sh` runs the pinned gh with `GH_DEBUG=api` on a public repository and stores request bodies only, with the
version in the file name. A test fails when that version differs from `ARG GH_VERSION`, so a new gh needs new captures. It covers each command
in its default form and with `--json`, `--comments`, by number, by branch, and past 100 checks and 100 comments.

**Rows.**

- `sdk-graphql-reads`: the seven commands in the real sandbox against the stub, including more than 100 checks. The stub compares each request
  with the expected rewritten query and refuses a real node id.
- `sdk-graphql-refusals`: one command per subreason. The exact text, nothing upstream.
- `pc-graphql-reads`: the same seven through the chain to real GitHub on `jikig-ai/soleur`, with the job's token.
- `graphql-body-length`: in the premise probe, a changed body that is longer and one that is shorter arrive whole.
- `rss-budget` runs after the GraphQL rows, so the peak includes the parser.

## Implementation Phases

Each phase starts with its failing tests.

1. **PR 1.** `dockerfile-gh-install.test.ts` red, Dockerfile, `measure.test.sh`, `runner-gh` check, ship.
2. **PR 2.** Text tests red, row red, texts and prompt, copy deck, CPO and copywriter, ship.
3. **PR 3.** Reach script with a self-test on synthetic answers, job, dispatch, ADR-325, gate decision on #14892, ship.
4. **PR 4a, the check.** Capture fixtures with gh 2.108.0; tests per construct and per refusal; `graphql-fields.ts`, `graphql-read.ts`.
5. **PR 4b, the verdict.** Contract, classifier, interceptor, both adapters, path rule, bundle admission, subreasons on both sides.
6. **PR 4c, texts and rows.** Refusal texts, prompt, copy deck, stub, rows, premise row, memory.
7. **PR 4d, records.** ADR-325 amendment, C4, DPIA section 19, notice `b11-v4`, Article 30 tokens, runbook query, CLO attestation on the final
   head, ship.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Rely on the token's scope alone | Gate B-6 requires a repository check |
| Check the query, forward the client's bytes | Duplicate JSON keys and escapes can be read in two ways |
| Send `gh` through a wrapper that calls REST | A second gh to maintain, and its output would differ |
| Keep the apt repository and pin the newest | It drops old versions, which already broke every deploy once |

## Files to Edit

**PR 1:** `apps/web-platform/Dockerfile`, `apps/web-platform/test/infra/egress-chain/measure.test.sh`,
`.github/workflows/egress-chain-measure.yml`

**PR 2:** `apps/web-platform/server/credential-broker/vend-agent-text.ts`, `apps/web-platform/test/credential-broker/vend-agent-text.test.ts`,
`apps/web-platform/test/infra/egress-chain/session-rows.ts`, `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`

**PR 3:** `.github/workflows/egress-chain-measure.yml`,
`knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`

**PR 4, code** (under `apps/web-platform/`): `package.json` and `package-lock.json` (`graphql` stays a devDependency at 16.14.2, because the
hook inlines it; edit only if the closure test requires it), `server/credential-broker/{egress-policy,classify,intercept,intercept-contract,vend-limits,vend-audit-keys,vend-agent-text,b1-notice-version}.ts`,
`server/egress-chain.ts`, `server/egress-chain/protocol.ts`, `server/egress-adapters/iron-proxy/handler.ts`,
`server/egress-adapters/cloudflare/handler.ts`

**PR 4, tests** (under `apps/web-platform/test/`): `credential-broker/{classify,egress-policy,intercept,intercept-contract,vend-agent-text,vend-audit,b11-notice-version}.test.ts`,
`credential-broker/conformance/cases.ts`, `egress-chain.test.ts`, `egress-adapters/iron-proxy/{handler,hook-closure}.test.ts`,
`infra/egress-chain/{session-rows.ts,sdk-sandbox-driver.mts,premise-probe.mjs,path-rules.json,clients.sh}`

**PR 4, records:** ADR-325, `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`,
`knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`,
`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `knowledge-base/legal/article-30-register.md`,
`knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, the `credential-broker-alerts.md` runbook

## Files to Create

- **PR 1:** `apps/web-platform/test/dockerfile-gh-install.test.ts`
- **PR 3:** `apps/web-platform/test/infra/egress-chain/graphql-reach.mjs`, `apps/web-platform/test/graphql-reach.test.ts`
- **PR 4:** `apps/web-platform/server/credential-broker/graphql-fields.ts`, `apps/web-platform/server/credential-broker/graphql-read.ts`,
  `apps/web-platform/test/credential-broker/graphql-read.test.ts`,
  `apps/web-platform/test/infra/egress-chain/capture-gh-queries.sh`,
  `apps/web-platform/test/credential-broker/fixtures/gh-2.108.0-queries.json`, a CLO attestation in `knowledge-base/legal/audits/`

## Open Code-Review Overlap

- #13887 (one import-graph walker for tests): **acknowledge.** It is a test refactor with its own scope.
- #14828 (iron-proxy runbook gaps): **acknowledge.** It concerns publishing the injector image, not requests.

## User-Brand Impact

- **If this lands broken, the user experiences:** the agent's `gh pr view` or `gh issue view` on the dashboard chat page fails or shows partial
  data as complete, or an approved pull request is not opened.
- **If this leaks, the user's private repository content is exposed via:** a GraphQL query that reaches a repository outside the session and
  whose answer the agent puts into the chat or a pull request.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one private repository shown to the wrong reader is enough to lose a customer.

`soleur:engineering:review:user-impact-reviewer` runs at review. The broker is off everywhere, so no user is exposed at merge.

## Observability

```yaml
liveness_signal:
  what: "egress-chain-measure.yml session rows: each promised gh command through the production chain"
  cadence: "every pull request that touches the broker, the chain or the Dockerfile"
  alert_target: "failed check on the pull request"
  configured_in: ".github/workflows/egress-chain-measure.yml"
error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), through the hook's fault notice on the channel"
  fail_loud: "fault op reply-guard or handler-catch; the agent sees the internal refusal text"
failure_modes:
  - mode: "a new gh sends a query shape the table refuses"
    detection: "hook audit line with class graphql and a subreason; before merge, the fixture version test and the session rows"
    alert_route: "Better Stack query in credential-broker-alerts.md, counts by subreason"
  - mode: "the adapter would send client bytes to /graphql"
    detection: "hook fault op reply-guard, emitted from the hook itself"
    alert_route: "Sentry issue"
  - mode: "GitHub answers 401 on /graphql because the stand-in was not swapped"
    detection: "the injector's audit line, logged at warn once per host and method in 5 minutes"
    alert_route: "Better Stack query, section GitHub answered 401"
logs:
  where: "Better Stack, from the webapp container's audit lines"
  retention: "as for the existing vend audit lines"
discoverability_test:
  command: grep -o graphql-field apps/web-platform/server/credential-broker/vend-audit-keys.ts
  expected_output: "graphql-field"
```

The three subreasons and two fault ops tell the causes apart in one event. No line holds query text, variables, names, ids or addresses.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325; no new ADR. PR 3 adds the measured token reach. PR 4 adds an amendment: the hook reads GraphQL, `inject` can carry a rewritten
body, `/graphql` has two controls and not three, R38 is met for reads, writes stay refused, `--json id` prints an address. Its alternatives
table gets the four rows of the brainstorm. Status stays `adopting`.

### C4 views

All three model files were read. No new person, system, store or edge: GitHub, the sandboxed client, the forwarder, injector, hook, gateway and
dispatcher are modelled, and who may approve does not change. These texts become wrong and change in PR 4:

- `model.c4`: `egressHook` (it now parses and rewrites GraphQL reads) and `egressInjector` ("only on the path rules of the session's
  repositories" plus `/graphql`).
- `views.c4`, `egressChainFlagOn`: the verdict step, the token step ("on the session's own paths") and the notice version.
- `model.likec4.json` is regenerated. Run `c4-code-syntax.test.ts`, `c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The ADR describes the code at merge. Production holds it only from the first flag-on.

## Guard Contract

### Guard 1 — GraphQL gets the credential only when checked

**Property.** No request to `/graphql` leaves with the credential unless every repository, id and field in it was resolved by the table to the
session's own repositories.

**Assembly.** One chokepoint: `rewriteGraphqlRead`, called from `classifyRequest` for the `graphql` route, which `matchPolicy` returns for every
spelling. The walk starts at the root and has one lookup function for all fields. The path rule in `secretsPathRules` is the second place that
must agree.

**Threat model.** Deliberate evasion by a prompt-injected agent. Accepted: linked items show the reference fields above, and `totalCount` of links
as far as PR 3 measured it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The field lookup returns "allowed" for an unknown field | RED |
| 2 | `classifyRequest` skips the call and injects the client's body | RED |
| 3 | Only the first of two aliased `repository` fields is checked | RED |
| 4 | `followRenames: false` is not added | RED |
| 5 | A fragment is checked in its declared type, not where it is used, so a linked item gives its body | RED |
| 6 | `node(id:)` accepts an address with a listed name as a prefix (`o/r-private`), or a real node id | RED |
| 7 | A variable's value is checked, but its default is used when the value is absent | RED |
| 8 | A directive, a second operation or a subscription passes | RED |
| 9 | Harness: the refusal test's case list is empty | RED |
| 10 | Must pass: a query with other aliases, field order and white space than gh sends | GREEN |

### Guard 2 — GitHub receives only the hook's text

**Property.** The body sent to `/graphql` is byte for byte the body that `rewriteGraphqlRead` returned.

**Assembly.** `inject` in `intercept.ts` sets the body and scans it; the `inject` arm of `handler.ts` is the only code that builds the forwarded
request; iron-proxy applies it.

**Threat model.** Accidental drift between the core and the adapter. Accepted: a fault inside the pinned injector, covered by the premise row.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `handler.ts` uses `req.body()` although the verdict has a body | RED |
| 2 | An empty verdict body is forwarded, so iron-proxy keeps the client's | RED |
| 3 | The stand-in scan runs before the rewrite only | RED |
| 4 | A REST write's body goes through the printer | RED |
| 5 | The conformance runner reports 0 GraphQL rows and exits 0 | RED |
| 6 | Must pass: a rewritten body longer than the client's, and one shorter | GREEN |

### Guard 3 — the gh in the image is the named one

**Property.** The gh binary in the image and in the session rows comes from the package whose sha256 is in the Dockerfile.

**Assembly.** The one `RUN` layer that installs gh, `measure.test.sh`, and the fixture file's version. No other line may install gh.

**Threat model.** Accidental drift. Anchor: the sha256 must match bytes on GitHub's release, which the commit cannot change.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `sha256sum -c` is removed, or its failure ignored | RED |
| 2 | A second gh install from apt is added after the first | RED |
| 3 | `GH_VERSION` changes and the fixtures do not | RED |
| 4 | The Dockerfile test finds no gh layer and passes | RED |
| 5 | Must pass: the layer is split over more lines | GREEN |

## Infrastructure, Encryption and Task Design

No new server, secret, vendor, store, connection or workflow. PR 3 adds one job and one input to a workflow that already has a dispatch
trigger, so those three sections do not apply.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Parse the query and its variables in the hook, on the server side, under the existing body cap and decision budget." [issue #14892] | PR 4, `graphql-read.ts` | mapped |
| 2 | "Allow it only when every repository it reaches is on the session's list. Refuse anything the check cannot resolve." [issue #14892] | PR 4, Guard 1 | mapped |
| 3 | "Decide each of these explicitly, each with a test: aliases and several repositories in one query, fragments, variables, lookups by global id" [issue #14892] | PR 4a tests | mapped |
| 4 | "Measure what a repository-limited token can really read over GraphQL, so the ADR states a fact and not an inference." [issue #14892] | PR 3 | mapped |
| 5 | "Update the agent text for `graphql-refused`, the audit class and ADR-325." [issue #14892] | PR 4c, PR 4d | mapped |
| 6 | "A mutation needs an approval card that names its repository, resolved server-side, or it is refused (R38)." [issue #14892] | PR 4 refuses mutations; PR 2 uses the REST card | mapped |
| 7 | "`gh pr view`, `gh pr list`, `gh issue view` and `gh repo clone` work for the session's own repositories, shown by session rows on the real proxy." [issue #14892] | PR 4c rows | mapped |
| 8 | "With the broker off, nothing changes." [issue #14892] | acceptance criterion 8 | mapped |
| 9 | "The CLO has re-screened the change" [issue #14892] | PR 4d | mapped |
| 10 | "feel free to look at more recent gh commands as well if we need to upgrade" [brief] | PR 1 | mapped |
| 11 | "Everything now" [brief] | all four PRs | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| PRs 1 to 4 | asks 1–11 | asked |
| `gh pr checks`, `gh issue list`, `gh repo view` | — | inferred — justification: they use the same queries and node kinds, and the owner accepted them in the brainstorm's scope |
| Fixture capture script and version test | — | inferred — justification: without them a new gh breaks the reads unnoticed |
| Cloudflare adapter refusal | — | inferred — justification: the verdict type changes, and an adapter that ignores the body would send the client's |
| Runbook query | — | inferred — justification: observability rule for refused shapes |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform/server`, `apps/web-platform/test`, `.github/workflows`, `knowledge-base/engineering`, `knowledge-base/legal`
- Planned files: about 45 | Estimated changed lines: about 3,000 (PR 1: 150, PR 2: 250, PR 3: 400, PR 4: 2,200)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the four pull requests above. PR 4 stays whole, because the check may not merge without its legal records.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (carried forward from the brainstorm)

### Engineering

**Status:** reviewed
**Assessment:** feasible in the hook. For `/graphql` the hook and the token's scope are the only controls. The CTO advised doing PR 4 later; the
owner chose now.

### Legal

**Status:** reviewed
**Assessment:** PR 4 can merge dark with memo section 19, notice `b11-v4`, the ADR text and an attestation in the same pull request. Transfers are
measured first. Re-open triggers r3 and r9 do not fire. Allowed reads write no line, so r4 does not fire.

### Product

**Status:** reviewed
**Assessment:** opening a pull request matters most. No UI file changes, so no wireframe is due. The copywriter reviews the agent texts of PRs 2
and 4.

**Brainstorm-recommended specialists:** `soleur:marketing:copywriter`, in PRs 2 and 4.

## Acceptance Criteria

1. The image build fails when the gh package's sha256 differs. The `runner-gh` check prints 2.108.0.
2. `sdk-open-pull-request` passes: one card, one POST after approval, no second pull request.
3. ADR-325 holds PR 3's dated result before PR 4's policy code is written, and #14892 records the gate decision.
4. `sdk-graphql-reads` and `pc-graphql-reads` pass for `gh pr list`, `gh pr view`, `gh pr checks`, `gh issue list`, `gh issue view`,
   `gh repo view` and `gh repo clone`, and for a pull request with more than 100 checks.
5. `sdk-graphql-refusals` passes: one command per subreason, its exact text, nothing upstream.
6. Each row of the three mutation matrices was run and gave its expected result. The list is in the pull request.
7. The hook and injector peak stays at or below 262,144 kB after the GraphQL rows.
8. With the flag off, no broker module is loaded by a session (`dark-boundary.test.ts`), and the flag reads 0 in dev and prd at each merge.
9. The CPO approved the agent texts of PRs 2 and 4. The CLO attested PR 4's final head.
10. No log line, fixture or workflow output holds a private repository's name, a credential or query text from a session.

## Test Scenarios

- A query names an own and another repository under two aliases → `graphql-repository`, nothing sent.
- A fragment used on an own and on a linked issue → the linked one is limited to reference fields.
- `node(id:)` with an own address, an address of another repository, one with a suffix, and a real id → only the first passes.
- A session repository was renamed and its old name reused → GitHub answers "not found", never the other repository.
- An own repository with capital letters in its name → later pages still work.
- A linked issue in a private repository the token cannot see → the own issue is shown, the command succeeds.
- A 64 KiB + 1 body, 4,001 tokens, depth 25, a fragment cycle, invalid UTF-8, a byte order mark → `graphql-form`.
- The flag turns off while a query is checked → refused, no credential.

## Risks

| Risk | Response |
|---|---|
| PR 3 fails the gate | PRs 1 and 2 still stand; #14892 records the reason |
| The App token reads more or less than the workflow token | Measured before any flag-on, dev included (#13946) |
| The parser exceeds the memory budget | Tight limits, and the memory row runs after the GraphQL rows |
| A gh update changes its queries | Fixture version test and rows fail before merge |
| ADR, notice or C4 count conflicts with another pull request | Re-check against main just before merge |

## Non-Goals

- GraphQL writes and `search` lists: tracked by #11625.
- GitHub reads with web access off: #14778.
- Turning the broker on: #13946.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6. This one is filled.
- Do not lower-case the address sent to `resource(url:)`; a repository with capitals would silently lose its later pages.
- Do not log a parser error: graphql-js puts query text in the message.
- `vend-rest-body.ts` refuses a title that ends in a line break. The prompt's command must not read the title from a file.
