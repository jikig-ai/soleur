---
title: "Connect repository refusal — implementation brief"
date: 2026-12-18
feature: feat-one-shot-wave-3b-pr2-customer-app-runtime
---

# Connect repository refusal — implementation brief

## Source of truth

Use `connect-repo-installation-not-bound.pen`, Frame A, as the visual and copy reference. Frame B remains the unchanged interrupted state. The PNG exports beside the `.pen` were regenerated from those frames on 2026-12-18.

## Refusal state

Render one copy-only variant of the existing failed state for `installation_not_bound`:

- Headline: "Repo connection isn't available for your account yet".
- Body: "Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace."
- Primary action: "Apply as a Beta Tester", linking to [the application section](https://soleur.ai/pricing/#apply).
- Steps, in order:
  1. "Apply as a Beta Tester."
  2. "Already accepted: keep the app installed, and reply to your onboarding email or write to `hello@soleur.ai`."
  3. "Not applying: remove the app.", with "remove the app" as an inline link to [GitHub installations](https://github.com/settings/installations).
- Secondary text action: "Continue to dashboard", calling the existing skip handler.
- Do not render "Resume on GitHub" or "Try Again" in this variant.

Keep the copy in a shared client constant selected by the typed code. Treat any server message as log data, not as the displayed body.

## Typed-code handling

Check the typed code before status-based branches in all five sources:

1. install POST;
2. setup POST;
3. mount auto-detect;
4. Connect existing;
5. Start Fresh/create submit.

Route `github_identity_required` into the existing `github-resolve` flow. Route `installation_not_bound` to the refusal variant. Preserve the interrupted state for every other failure.

When handling the typed refusal, clear `soleur_create_project`, `soleur_create_flow`, and `pendingCreate`, and cancel `stepTimerRef`, so a later mount or retry cannot resurrect the abandoned flow.

If other bound installations with repositories are available, use "Choose a different repository" for the setup-POST refusal instead of the account-level statement. Otherwise use the Frame A copy.

## Existing components

Extend the existing failed-state copy data with optional secondary and link actions; do not redesign the component or duplicate its layout. Hide Start Fresh in `page.tsx` and `choose-state.tsx`. Keep the server-side `repo_create_unavailable` response, but add no UI branch for it.

## Verification

Cover all five typed-code sources and assert:

- the refusal copy, application href, inline removal link, and dashboard action render;
- "Resume on GitHub" and "Try Again" do not render in the refusal variant;
- the pending-create keys are cleared and the timer is cancelled;
- a non-refusal failure still renders the interrupted state;
- Start Fresh is absent;
- the mixed-installation setup refusal offers repository choice when that alternative exists.

## Pre-redirect variant (`connect_not_eligible`)

When `POST /api/repo/eligibility` determines pre-redirect that the caller is ineligible (before any GitHub App installation occurs), reuse Frame A's layout, headline, body, primary `"Apply as a Beta Tester"` CTA, and secondary `"Continue to dashboard"` CTA with two truthful steps:

1. "Apply as a Beta Tester."
2. "Already accepted: reply to your onboarding email or write to `hello@soleur.ai` so we can finish enabling your account."

Omit "keep the app installed", "remove the app", "GitHub Status Page", "Resume on GitHub", and "Try Again". Post-install `installation_not_bound` keeps its three-step copy unchanged.
