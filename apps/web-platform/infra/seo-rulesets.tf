# SEO and indexing-hygiene rulesets at the Cloudflare edge.
#
# Provider alias `cloudflare.rulesets` is defined in main.tf (lines ~50-71),
# bound to var.cf_api_token_rulesets. Existing siblings on the same alias:
# cloudflare_ruleset.cache_shared_binaries (cache.tf), allowlist_ai_crawlers
# (bot-allowlist.tf). Token scope expanded to include Single Redirect
# Rules:Edit + Transform Rules:Edit (see variables.tf). Both run BEFORE origin fetch, so they apply regardless of
# what GitHub Pages emits — the legacy meta-refresh templates at
# plugins/soleur/docs/page-redirects.njk + _data/pageRedirects.js were
# deleted in the PR-B half of #3328 once these 301s were verified live.
#
# Background: Google Search Console (snapshot 2026-05-05) flagged 29 pages on
# soleur.ai across five Critical-Indexing categories. Two systemic root causes:
#   (A) Apex/www canonical direction — the docs site is canonical at the bare
#       apex (soleur.ai); the live edge 301s www → apex (host-preserving
#       GitHub-Pages-owned 301, enforced by docs/CNAME = apex — NOT a CF rule;
#       see dns.tf contract block + www-apex-canonicalizer.test.sh, #4584/#4577).
#       These legacy /pages/*.html redirect rules therefore target the apex host
#       and match BOTH apex and www so legacy www deep-links collapse to the
#       clean apex URL in a SINGLE hop (the SEO rule fires before the www→apex
#       canonicalizer; verified live 2026-05-29). 2026-05-29 reconcile (#4577)
#       flipped the rule expressions + targets apex-ward to stop the IaC
#       contradicting the live edge — the OLD regime (apex 301→www) is gone.
#   (B) Meta-refresh redirect template — Google classifies these soft signals
#       non-deterministically across "Page with redirect", "Crawled - not
#       indexed", and "Alternate page with proper canonical tag" buckets.
#       HTTP 301 at the edge is deterministic.
# Plus subdomain hardening on api.soleur.ai (Supabase REST root) and
# deploy.soleur.ai (Cloudflare Zero Trust Access surface) — discovered by
# Googlebot via Certificate Transparency log enumeration. A 403 is not
# equivalent to noindex; X-Robots-Tag is.
#
# See:
#   - issue #3297 (the GSC fixes feature)
#   - knowledge-base/project/plans/2026-05-05-feat-gsc-indexing-fixes-plan.md
#   - knowledge-base/project/learnings/2026-05-05-gsc-indexing-triage-patterns.md
#   - knowledge-base/project/learnings/bug-fixes/2026-04-29-deploy-pipeline-fix-postapply-verification-cf-access.md
#     (verify Transform Rule fires on the CF Access challenge response)

# ── Vector 2: Single Redirects (HTTP 301 at edge) ────────────────────────────
#
# Replaced meta-refresh template _data/pageRedirects.js (deleted in #3328 PR-B).
#
# This phase (`http_request_dynamic_redirect`) runs before origin fetch, so
# the 301 is served whether GitHub Pages still emits the legacy HTML files or
# not. Source-template deletion landed in follow-up issue #3328.
#
# Cloudflare Free-tier zones cap dynamic-redirect rules at 10 per phase,
# and `regex_replace()` in `target_url.expression` requires Business or WAF
# Advanced (cannot be used to consolidate). Both constraints discovered
# post-merge during PR #3296 apply.
#
# This ruleset declares 10 explicit rules (the Free-tier cap), prioritized:
#   - 8 top-level `/pages/<slug>.html → /<slug>/` redirects (high-traffic pages)
#   - 1 `terms-of-service → terms-and-conditions` slug rename (load-bearing —
#     the only entry with a confirmed GSC 404 bucket entry pre-fix; since
#     2026-06-09 also duplicated in the bulk list, where this rule wins on
#     apex+www because Single Redirects evaluate before Bulk Redirects)
#   - 1 HTTPS catch-all with ACME exclusion (Rule 10; replaced the
#     `/blog/what-is-company-as-a-service/` reslug on 2026-05-18 — that
#     redirect now lives in the bulk list, seo-bulk-redirects.tf)
#
# 2026-06-09: the formerly-deferred 9 `/pages/legal/<slug>.html → /legal/<slug>/`
# redirects (privacy, cookie, gdpr, AUP, data-protection, individual-cla,
# corporate-cla, disclaimer, terms-and-conditions) now land via the Bulk
# Redirects list in seo-bulk-redirects.tf (account-scoped `cloudflare_list`
# kind "redirect" + `cloudflare_ruleset` phase `http_request_redirect` —
# separate Free-tier quota, no contention with this ruleset's 10 slots).
# Those paths used to serve the HTTP-200 meta-refresh fallback
# (plugins/soleur/docs/page-redirects.njk — deleted in #3328 PR-B).
resource "cloudflare_ruleset" "seo_page_redirects" {
  provider = cloudflare.rulesets
  zone_id  = var.cf_zone_id
  # 2026-05-18: name + description reflect the consolidation. Cloudflare allows
  # only ONE user-defined ruleset per (zone, phase) — see PR #3974 apply-fail
  # transcript. ACME-aware HTTPS upgrade (formerly its own ruleset) is inlined
  # as the LAST rule (HTTPS catch-all with ACME exclusion baked into the
  # expression) — `skip` action is not valid on the http_request_dynamic_redirect
  # phase (CF API error 20016), so the ACME bypass is expressed as a NEGATIVE
  # match in Rule 10's expression rather than as a sibling skip rule.
  name        = "Legacy /pages/*.html redirects + ACME-aware HTTPS upgrade"
  description = "Single phase-owner ruleset. Rules 1-9: SEO 301 redirects. Rule 10: HTTPS catch-all with ACME exclusion (apex+www LE HTTP-01). See 2026-05-18 PIR + issue #3297."
  kind        = "zone"
  phase       = "http_request_dynamic_redirect"

  rules {
    action      = "redirect"
    description = "Redirect /pages/agents.html → /agents/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/agents.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/agents/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/skills.html → /skills/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/skills.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/skills/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/vision.html → /vision/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/vision.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/vision/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/community.html → /community/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/community.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/community/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/getting-started.html → /getting-started/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/getting-started.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/getting-started/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/legal.html → /legal/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/legal.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/legal/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/pricing.html → /pricing/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/pricing.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/pricing/"
        }
      }
    }
  }

  rules {
    action      = "redirect"
    description = "Redirect /pages/changelog.html → /changelog/"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/changelog.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/changelog/"
        }
      }
    }
  }

  # NEW: missing entry in legacy _data/pageRedirects.js (since deleted in
  # #3328 PR-B) — caused the 1× 404 in the GSC report (legal slug renamed
  # but redirect not added).
  rules {
    action      = "redirect"
    description = "Redirect /pages/legal/terms-of-service.html → /legal/terms-and-conditions/ (renamed slug)"
    enabled     = true
    expression  = "(http.host in {\"soleur.ai\" \"www.soleur.ai\"} and http.request.uri.path eq \"/pages/legal/terms-of-service.html\")"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = false
        target_url {
          value = "https://soleur.ai/legal/terms-and-conditions/"
        }
      }
    }
  }

  # 2026-05-18: /blog/what-is-company-as-a-service/index.html redirect dropped
  # to make room for the HTTPS catch-all rule (Rule 10 below). Canonical
  # /company-as-a-service/ is already in the sitemap. 2026-06-09: the edge 301
  # is restored via the account-level bulk list (seo-bulk-redirects.tf, all 3
  # URL shapes — dir-slash, /index.html, and bare) — no zone slot needed.

  # Rule 10 (NEW 2026-05-18): HTTPS catch-all with ACME exclusion baked into
  # the expression. Restores the zone-wide HTTPS-upgrade behavior that the
  # disabled `always_use_https` toggle used to provide. Positioned LAST so
  # specific path rules (above) match first and avoid double-redirect chains.
  # Covers every proxied host in the zone (apex, www, app, deploy, etc.) —
  # without this, cross-subdomain credentials (Supabase tokens on
  # app.soleur.ai, CF Access service-token on deploy.soleur.ai) would leak
  # on the wire (caught by user-impact-reviewer in PR #3974 review).
  #
  # ACME exclusion (the inner `and not (...)` clause) carves out plain-HTTP
  # /.well-known/acme-challenge/* requests on apex+www so Let's Encrypt
  # HTTP-01 can renew the GitHub Pages cert. Expressed inline because the
  # `skip` action is not valid on the http_request_dynamic_redirect phase
  # (CF API error 20016, observed during PR #3974 apply attempts).
  # preserve_query_string is load-bearing for UTM campaign links.
  #
  # 2026-05-29 (#4577): NOT touched by the apex reconcile. The target
  # `concat("https://", http.host, …)` is host-PRESERVING (no www/apex literal)
  # — canonical-agnostic by design, so it upgrades each host to HTTPS without
  # asserting a canonical direction. The only `www` literal here is inside the
  # ACME carve-out host set `{"soleur.ai" "www.soleur.ai"}`, which MUST keep
  # covering www so the legacy www LE HTTP-01 cert path is not broken.
  rules {
    action      = "redirect"
    description = "Force HTTPS on the soleur.ai zone (all hosts, all paths except ACME challenge on apex + www)"
    enabled     = true
    expression  = "(not ssl) and not (http.host in {\"soleur.ai\" \"www.soleur.ai\"} and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\"))"
    action_parameters {
      from_value {
        status_code           = 301
        preserve_query_string = true
        target_url {
          expression = "concat(\"https://\", http.host, http.request.uri.path)"
        }
      }
    }
  }
}

# ── Vectors 3 + 4: Response-header X-Robots-Tag injection ─────────────────────
#
# Four rules, all in the http_response_headers_transform phase:
#   1. api.soleur.ai/*  → noindex, nofollow  (Supabase REST root)
#   2. deploy.soleur.ai/* → noindex, nofollow  (CF Access challenge surface)
#   3. app.soleur.ai/* → noindex, nofollow  (login-gated product host; the
#      load-bearing de-index mechanism for the GSC "Indexed, though blocked by
#      robots.txt" report — see per-rule comment + app/robots.ts)
#   4. soleur.ai/blog/feed.xml → noindex  (RSS feed; apex-canonical post-#4577)
#
# Why X-Robots-Tag and not robots.txt: a 403 is not equivalent to a noindex.
# Google still records the URL's existence and may surface it in search
# results without a snippet. X-Robots-Tag is the authoritative indexing
# control; per-subdomain robots.txt would be redundant belt-and-suspenders.
#
# IMPORTANT (deploy.soleur.ai): this hostname sits behind
# `cloudflare_zero_trust_access_application.deploy` (tunnel.tf). The default
# response IS the CF Access challenge HTML/403. Verify the Transform Rule
# fires on that challenge response, not just the origin response. If the
# Access policy intercepts before the response_headers_transform phase, this
# rule is silently a no-op — the post-merge curl verification is the
# load-bearing check (see plan Phase 4 step 6).
#
# NOTE: the api.soleur.ai rule below is currently a no-op (DNS-only CNAME
# bypasses CF edge). See per-rule comment for diagnosis and tracker #3379.
resource "cloudflare_ruleset" "seo_response_headers" {
  provider    = cloudflare.rulesets
  zone_id     = var.cf_zone_id
  name        = "X-Robots-Tag on subdomains + RSS feed"
  description = "Defense-in-depth noindex for non-public subdomains + RSS. See issue #3297."
  kind        = "zone"
  phase       = "http_response_headers_transform"

  # ── Currently a no-op (verified 2026-05-06) ────────────────────────────────
  #
  # `api.soleur.ai` is a DNS-only CNAME → `ifsccnjhymdmidffkzhl.supabase.co`
  # (Supabase Custom Domain). Cloudflare Transform Rules declared on the
  # `soleur.ai` zone only fire on traffic that transits soleur.ai's CF edge
  # (proxied / orange-cloud records). DNS-only CNAMEs bypass the edge entirely,
  # so this Transform Rule never sees the request.
  #
  # Per Cloudflare: "Rules features require that your domain (or subdomain)
  # has its DNS records proxied through Cloudflare"
  # (https://developers.cloudflare.com/rules/).
  #
  # Evidence (2026-05-06):
  #   $ curl -sI -X GET https://api.soleur.ai/
  #   HTTP/2 404 — no x-robots-tag header in response.
  # Compare deploy.soleur.ai (also on this ruleset, but proxied) — its rule
  # fires correctly: x-robots-tag: noindex, nofollow confirmed live.
  #
  # Why retained: if `api.soleur.ai` is ever proxied through soleur.ai's edge
  # (orange-cloud record + Supabase Origin Certificate at the edge), this rule
  # fires automatically without further code changes. Removing it would make
  # that future flip more error-prone (silent re-exposure window).
  #
  # Re-evaluation criteria (tracker: #3379):
  #   1. Supabase Custom Domains adds a response-header-injection feature
  #      (eliminates the need for an edge rule entirely), OR
  #   2. operator chooses to proxy api.soleur.ai through soleur.ai's edge.
  #
  # #4575 (GSC coverage: api/deploy leak into sc-domain) was closed as
  # superseded-by #3379: deploy.soleur.ai is already noindexed live by the rule
  # below (proxied), and the api.soleur.ai half is exactly the dormant-CNAME
  # no-op #3379 already owns — so #3379 remains the single tracker for it.
  # `test/seo-rulesets-noindex.test.ts` is the CI regression guard added with
  # #4575 that locks both rules into source.
  #
  # Practical risk: low. `api.soleur.ai` returns 401/404/403 on every
  # authenticated path under Googlebot's anonymous identity — there is no
  # body content for Google to index. X-Robots-Tag was defense-in-depth
  # against URL-existence-recording (the "Crawled - not indexed" GSC bucket).
  rules {
    action      = "rewrite"
    description = "X-Robots-Tag: noindex, nofollow on api.soleur.ai GET responses (no-op until proxied — see #3379)"
    enabled     = true
    # Scoped to GET only — Soleur app users hit api.soleur.ai for Supabase
    # REST/Auth via POST/PATCH/DELETE/OPTIONS. Only GET responses can be
    # indexed by search engines. Trims one header byte off every write
    # request and removes any chance of header injection on CORS preflight
    # responses (X-Robots-Tag is not CORS-relevant, but defense in depth
    # narrows the surface — see #3297 user-impact-reviewer triage).
    expression = "(http.host eq \"api.soleur.ai\" and http.request.method eq \"GET\")"
    action_parameters {
      headers {
        name      = "X-Robots-Tag"
        operation = "set"
        value     = "noindex, nofollow"
      }
    }
  }

  rules {
    action      = "rewrite"
    description = "X-Robots-Tag: noindex, nofollow on deploy.soleur.ai/* and each deploy-web-N.soleur.ai/* (#12868)"
    enabled     = true
    expression  = "(http.host eq \"deploy.soleur.ai\" or http.host eq \"deploy-web-1.soleur.ai\" or http.host eq \"deploy-web-2.soleur.ai\")"
    action_parameters {
      headers {
        name      = "X-Robots-Tag"
        operation = "set"
        value     = "noindex, nofollow"
      }
    }
  }

  # app.soleur.ai — the login-gated product host (Next.js app). GSC reported
  # "Indexed, though blocked by robots.txt" for https://app.soleur.ai/: the bare
  # URL was indexed despite a robots.txt `Disallow: /`, because robots.txt blocks
  # *crawling* not *indexing*, and the crawl-block then prevented Googlebot from
  # ever fetching the page to see a noindex. This host-wide rule is the
  # load-bearing de-index mechanism; app/robots.ts now allows crawl so Googlebot
  # can fetch the page, read this header, and drop the URL. All-methods scope
  # (like deploy.soleur.ai, NOT the api. GET-only scope) so the bare-URL 307→
  # /login and the token routes (/invite/[token], /shared/[token]) are all
  # covered. app.soleur.ai is proxied (dns.tf cloudflare_record.app
  # proxied = true), so unlike api.soleur.ai this rule fires live.
  rules {
    action      = "rewrite"
    description = "X-Robots-Tag: noindex, nofollow on app.soleur.ai/* (login-gated product surface — GSC 'Indexed, though blocked by robots.txt')"
    enabled     = true
    expression  = "(http.host eq \"app.soleur.ai\")"
    action_parameters {
      headers {
        name      = "X-Robots-Tag"
        operation = "set"
        value     = "noindex, nofollow"
      }
    }
  }

  rules {
    action      = "rewrite"
    description = "X-Robots-Tag: noindex on soleur.ai RSS feed"
    enabled     = true
    # 2026-05-29: flipped www → apex. The feed is canonically served at the bare
    # apex (https://soleur.ai/blog/feed.xml → 200); www/blog/feed.xml 301s to apex
    # (GitHub-Pages-owned canonicalizer, enforced by docs/CNAME = apex — see
    # dns.tf), so the noindex header must land on the apex
    # response where the feed body actually lives. See issue #4577 (apex reconcile).
    expression = "(http.host eq \"soleur.ai\" and http.request.uri.path eq \"/blog/feed.xml\")"
    action_parameters {
      headers {
        name      = "X-Robots-Tag"
        operation = "set"
        value     = "noindex"
      }
    }
  }
}
