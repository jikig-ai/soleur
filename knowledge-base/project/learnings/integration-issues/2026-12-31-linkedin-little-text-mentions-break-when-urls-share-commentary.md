---
title: 'LinkedIn Little Text: API-posted @-mentions render as raw text (root cause contested)'
date: 2026-12-31
category: engineering
tags: [linkedin, little-text-format, mentions, posts-api, content-publishing, silent-failure, escaping]
symptoms:
  - "API-posted @-mentions render as raw @[Name](urn:...) markup instead of clickable tags"
  - "POST /rest/posts returns HTTP 201 with no error — the failure is silent"
  - "API read-back shows mention markup backslash-escaped (literal text) instead of raw (recognized mention)"
module: Community / Content Publishing
component: content-publishing
problem_type: integration_issue
resolution_type: workaround
root_cause: 'contested — client-side escaping (linkedin-community.sh escape_little_text) vs LinkedIn platform URL-interaction bug (SO #79850928, unverified); send path unrecorded'
severity: high
---

# LinkedIn Little Text: API-posted @-mentions render as raw text (root cause contested)

## Problem

On 2026-12-31, a company-page announcement post created via `POST /rest/posts`
(LinkedIn-Version: 202602) with Little Text inline mention markup went live with both
mentions rendered as **raw literal markup** instead of clickable tags:
`@[Mistral AI](urn:li:organization:94273421)` and
`@[DeepSeek AI](urn:li:organization:106112505)`. The API returned HTTP 201 with no error —
the failure is completely silent. The post (`urn:li:share:7544424681425084417`) publicly
displayed the raw `@[Name](urn:...)` markup until the operator remediated via a LinkedIn UI
edit; the duration of the public exposure window is not recorded.

Sequence: API-first attempt → post live with raw markup visible → operator UI edit adding
the mentions natively → read-back showed recognized mentions.

## Environment

- Module: Community / Content Publishing (`plugins/soleur/skills/community/scripts/linkedin-community.sh`)
- API: `POST https://api.linkedin.com/rest/posts`, LinkedIn-Version 202602, X-Restli-Protocol-Version 2.0.0
- Date: 2026-12-31
- Send path: **not recorded** — whether the 2026-12-31 POST transited
  `linkedin-community.sh › cmd_post_content()` (which applies `escape_little_text()`) or a
  raw API call is unknown; this is the discriminating fact for the root cause below.

## Root cause (contested — two candidate mechanisms)

**Candidate A — client-side escaping (verified in-repo).** `linkedin-community.sh ›
escape_little_text()` unconditionally escapes `[` `]` `(` `)` (and other reserved
characters), and `cmd_post_content()` applies it to all commentary before the POST. Any
`@[Name](urn:...)` markup sent through the script is therefore mangled into
`\@\[Name\]\(urn:...\)` before transmission — which alone produces exactly the broken
read-back signature defined below, with no URL interaction required. The script's own
header comment ("'#' and '@' stay unescaped so hashtags and mentions keep their linking
behavior") is contradicted by its escaper. Whether the 2026-12-31 send transited this
escaper is unrecorded. Tracked in #15094.

**Candidate B — LinkedIn platform URL-interaction bug (real citation, unverified against
this incident).** Stack Overflow #79850928 ("LinkedIn API /posts: Little Text mention
syntax breaks when URL is included in commentary",
https://stackoverflow.com/questions/79850928/linkedin-api-posts-little-text-mention-syntax-breaks-when-url-is-included-in-c)
documents that mention markup fails to convert when a URL shares the commentary — "If I
remove the URL, the exact same mention syntax works perfectly." Our post carried three
URLs. Unverified against the live send path: no captured request/response artifact records
which mechanism fired. Note the SO answer itself prescribes escaping reserved characters
EXCEPT valid markup like mentions — i.e., the platform expects mention markup to survive
correct escaping, which candidate A's blanket escaping destroys.

Additional findings from the same session (each operator-observed; no captured artifact in
repo, unverified in-repo):

- A top-level `annotations` array in the `POST /rest/posts` body was rejected in version
  202602 (`422 :: /annotations :: unrecognized field found but not allowed`).
- Mention anchor text must match the organization's localized name case-sensitively
  (Microsoft Learn, "Mentions and Hashtags using Posts commentary" — cited without URL,
  unverifiable offline). Operator-observed example: org
  `urn:li:organization:94273421` has en_US name "Mistral" (fr_FR: "Mistral AI"), so an API
  mention anchored "Mistral AI" may not convert for en_US viewers; whether UI-added
  mentions are subject to this anchor-match rule is unverified.
- The Little Text grammar (Microsoft Learn, "Little Text Format" — cited without URL)
  defines `MentionElement ::= '@' FallbackText? '(' 'Urn' ')'`.

## Resolution (workaround)

The operator added the two @-mentions via a **LinkedIn UI edit** of the live post — UI
mentions are stored natively as structured entities (operator-observed). The API read-back
then showed the mention markup **raw** (recognized); the comparison to "older working
tagged posts on the page" is operator-observed and not verifiable against any repo
artifact.

## Verification signature (read-back)

After any mention-bearing API post, `GET /rest/posts/{id}` and inspect the returned
`commentary` (JSON-decoded):

- **Raw markup** (`@[Name](urn:li:organization:123)` with no backslashes) → mention
  recognized/structured. OK.
- **Backslash-escaped markup** (`\@\[Name\]\(urn:...`) → mention treated as literal text.
  Broken — remediate via UI edit or repost.

Tooling gap: the cited component implements none of this — `cmd_post_content()` performs
no read-back and prints "Post created successfully." unconditionally on 2xx, and
`fetch-activity` cannot fetch by ID. Tracked in #15095.

## Prevention

- Never trust HTTP 201 as proof a mention converted; read back manually and check the
  signature (the component does not do this for you — #15095).
- Know that `escape_little_text()` destroys mention markup: mentions cannot be posted
  through `linkedin-community.sh` as it stands (#15094).
- Prefer UI-added mentions for link-heavy posts until the root cause is resolved.
