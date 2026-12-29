---
title: "External Customer GitHub Apps Require public: true, Org Manifest URL, and PEM-First ?code Conversion"
date: 2026-12-16
category: integration-issues
tags: [github-app, manifest, security, doppler, segment-b, adr-350]
issues: [13980, 14006]
pr: 14274
---

# External Customer GitHub Apps Require `public: true`, Org Manifest URL, and PEM-First `?code` Conversion

## Context

While implementing Wave 3B PR 1 (`ADR-350`, PR `#14274`) to separate Soleur's privileged internal ops GitHub App (`soleur-ai`) from a dedicated least-privilege Customer GitHub App for Segment B Design Partners, multi-agent review (`user-impact-reviewer` + `security-sentinel`) caught three subtle GitHub App manifest/conversion traps before merge.

## Root Causes & Prevention

1. **`"public": false` forbids ALL external partner organizations from installing the App.**
   - GitHub's manifest `"public": false` setting ("Only on this account") restricts installation strictly to the single GitHub account/org that owns the App. It is **not** a "unlisted / invite-only" toggle — external Design Partner organizations cannot install a private App at all.
   - **Rule:** Customer-installable GitHub Apps must set `"public": true` (which enables external org installation without listing on GitHub Marketplace). Access control is enforced fail-closed at the application's webhook/installation-binding allowlist (dropping uncontracted third-party installations before persistence or LLM egress), not via `"public": false`.
2. **Manifest form `action` URL determines personal vs organization ownership.**
   - Posting a manifest to `https://github.com/settings/apps/new` creates the App under the submitting user's personal account rather than the company GitHub organization, blocking org team administration and displaying a personal handle on customer consent screens.
   - **Rule:** Always target `https://github.com/organizations/<org>/settings/apps/new` (e.g., `jikig-ai`) in manifest-creation HTML forms.
3. **GitHub's manifest `?code` is single-use and post-creation App JWTs can transiently `401`.**
   - Running `POST /app-manifests/<code>/conversions` before verifying Doppler access / Terraform webhook secret, or running `PATCH /app/hook/config` before persisting the returned PEM to Tier-B Doppler (`soleur-github-app/prd`), risks permanently burning `?code` and shredding the only PEM copy on a transient error (leaving an orphan key on the live GitHub App).
   - **Rule:** In staged conversion scripts, (a) preflight all tools and Doppler targets before calling `/conversions`, (b) refuse live conversion without `--apply-doppler`, (c) persist `CUSTOMER_GITHUB_APP_PRIVATE_KEY` to `soleur-github-app/prd` immediately after extraction, (d) align webhook secrets via `-K` curl config + `--data-binary @file` (Rule E: zero secrets on `argv`) with bounded 401 retries, and (e) write `CUSTOMER_GITHUB_APP_ID` to `soleur/prd` last so host overlays only activate once the PEM is stored.
