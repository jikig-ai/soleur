---
title: 'LinkedIn Little Text: @-mentions silently render as raw text when URLs share the commentary'
date: 2026-12-31
category: engineering
tags: [linkedin, little-text-format, mentions, posts-api, platform-bug, content-publishing, silent-failure]
symptoms: [@-mentions render as raw @[Name](urn:...) markup instead of clickable tags when URLs share the commentary, POST /rest/posts returns HTTP 201 with no error — the failure is silent, API read-back shows mention markup backslash-escaped (literal text) instead of raw (recognized mention)]
module: Community / Content Publishing
component: linkedin-community.sh
problem_type: integration_issue
resolution_type: workaround
root_cause: platform_bug
severity: high
---

# LinkedIn Little Text: @-mentions silently render as raw text when URLs share the commentary

## Problem

On 2026-12-31, a company-page announcement post created via `POST /rest/posts`
(LinkedIn-Version: 202602) with Little Text inline mention markup
(`@[Mistral AI](urn:li:organization:94273421)`) went live with the mentions rendered as
**raw literal markup** instead of clickable tags. The API returned HTTP 201 with no error —
the failure is completely silent. The post (`urn:li:share:7544424681425084417`) publicly
displayed the raw `@[Name](urn:...)` markup until the operator remediated via a LinkedIn UI
edit.

## Environment

- Module: Community / Content Publishing (`plugins/soleur/skills/community/scripts/linkedin-community.sh`)
- API: `POST https://api.linkedin.com/rest/posts`, LinkedIn-Version 202602, X-Restli-Protocol-Version 2.0.0
- Date: 2026-12-31

## Root cause

LinkedIn's Little Text parser does not convert `@[Name](urn:...)` mention markup into
structured mentions **when a URL appears in the same commentary**. Documented platform bug:
Stack Overflow #79850928 ("LinkedIn API /posts: Little Text mention syntax breaks when URL is
included in commentary") — "If I remove the URL, the exact same mention syntax works
perfectly." Microsoft Learn's Posts API docs state the fallback: "If there's no match, text
appears as normal text." Our post carried three URLs; both mentions failed to convert.

Additional findings from the same session:

- A top-level `annotations` array in the `POST /rest/posts` body is **rejected** in version
  202602 (`422 :: /annotations :: unrecognized field found but not allowed`) — mentions are
  inline-markup-only in this API version.
- Mention anchor text must match the organization's full name case-sensitively (Microsoft
  Learn, "Mentions and Hashtags using Posts commentary"). Example: org
  `urn:li:organization:94273421` has en_US name "Mistral" (fr_FR: "Mistral AI"), so an API
  mention anchored "Mistral AI" would not convert for en_US viewers; UI-added mentions are
  not subject to this anchor-match rule.
- The official Little Text grammar (Microsoft Learn, "little Text Format") defines
  `MentionElement ::= '@' FallbackText? '(' 'Urn' ')'` — the inline markup syntax itself was
  correct; the URL interaction is the breaker.

## Resolution (workaround)

The operator added the two @-mentions via a **LinkedIn UI edit** of the live post — UI
mentions are stored natively as structured entities and are not subject to the Little Text
parser bug. The API read-back then showed the mention markup **raw** (recognized), matching
the signature of older working tagged posts on the page.

## Verification signature (read-back)

After any mention-bearing API post, `GET /rest/posts/{id}` (or `fetch-activity`) and inspect
the returned `commentary` (JSON-decoded):

- **Raw markup** (`@[Name](urn:li:organization:123)` with no backslashes) → mention
  recognized/structured. OK.
- **Backslash-escaped markup** (`\@\[Name\]\(urn:...`) → mention treated as literal text.
  Broken — remediate via UI edit or repost.

## Prevention

- Never trust HTTP 201 as proof a mention converted; always read back and check the signature.
- Prefer UI-added mentions for link-heavy posts until LinkedIn fixes the parser bug.
- If API mention posting is retried: test with `lifecycleState: "DRAFT"` first (drafts are
  not public), read back, then delete the draft — never test on a PUBLISHED post.
- If inline URLs are unavoidable, consider moving the link into the post `content` article
  card so the commentary carries mentions only (unverified at time of writing).
