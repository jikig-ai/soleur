---
lane: procedural
plan: knowledge-base/project/plans/2026-12-02-docs-cloudflare-vendor-row-lb-gate-header-plan.md
issue: 12931
---

# Tasks: Cloudflare vendor rows (ADR-329, Load Balancing) and lb-weight-gate.sh header (Ref #12931)

## 1. Setup

- 1.1 Re-read the three anchors on the current tree: `DPF + SCCs + CBPR | Global CDN;` (compliance-posture.md),
  `TLS termination + DDoS protection. **For activity 12` (article-30-register.md), and gate lines 1-41 and 168-172.
  Each legal anchor must occur exactly once.

## 2. Core Implementation

- 2.1 compliance-posture.md: insert marker A (plan `## Approved Marker Text`) after `Global CDN`, with one leading
  space and before `;`.
- 2.2 article-30-register.md: insert marker B after `TLS termination + DDoS protection.`, with one leading space.
  Single-line diff. Do not touch the frontmatter.
- 2.3 lb-weight-gate.sh: replace the comment lines listed in plan Phase 3 (lines 2, 11-14, 23-25, 32, 36-41 and
  170-171). Every line stays `#`, and the `web2_standby=true` echo is unchanged.
- 2.4 Plan Phase 4: try the read-only Soleur-account holder and DPA check. If it does not settle the question,
  file a follow-up issue labelled `domain/legal` and record its number for the PR body.

## 3. Testing / Verification

- 3.1 `bash apps/web-platform/infra/lb-weight-gate.test.sh` exits 0.
- 3.2 `bash apps/web-platform/infra/lb-weight-gate-with-marker.test.sh` exits 0.
- 3.3 Comment-only count = 0. Register numstat = `1 1`. The marker-strip `diff` against HEAD prints nothing for
  both legal files. The R2 insertion count = 0.
- 3.4 AC5 greps: `out.of.band` count = 0, `anti-pooling` count = 1 (the line-2 alias).
- 3.5 PR body: the first line is the Merge Effect answer. Merging fires the routine infra apply, which plans
  main's configuration unchanged, and a web-platform release of unchanged code. Then `Ref #12931` (never Closes). No
  `[skip-web-platform-apply]` line in any commit.
