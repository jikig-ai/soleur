# Tasks — `feat-one-shot-14087-legal-caas-waitlist-disclosure`

**Plan:** `knowledge-base/project/plans/2026-12-13-feat-realign-legal-docs-segment-b-waitlist-plan.md`
**Branch:** `feat-one-shot-14087-legal-caas-waitlist-disclosure`
**Issues:** Closes #14087; fulfills CLO condition 7 of #14091; Ref #13980 (deferred `legal.njk` tracked at #14130)
**PR:** #14128

## Phase 1: RED Tests — Remove `LEGAL_PREFIX` Exemption in Guard 1

- [x] **1.1** Edit `plugins/soleur/test/segment-b-positioning-guard.test.ts`:
  - Remove `const LEGAL_PREFIX = "legal/";` and its `#14087` exemption comment.
  - In `scanHtmlPage`: change `const claims = !marked && !rel.startsWith(LEGAL_PREFIX);` to `const claims = !marked;`.
  - In `classify`: remove the `if (rel.startsWith(LEGAL_PREFIX))` branch so `/legal/*` returns `{ rel, kind: "scanned", reason: "html" }`.
  - Update `totality` test to assert `classify("legal/terms/index.html")` equals `{ rel: "legal/terms/index.html", kind: "scanned", reason: "html" }`.
  - Replace `"legal pages skip the claim rules but keep the price and JSON-LD rules"` with `"legal pages enforce the CaaS, banned-claim, price, and JSON-LD rules like every other non-vision page"` asserting RED on `caas-as-current-offer` (body & `**Last Updated:**`), `secures`, `compliance-claim`, `retired-tier-price`, and `jsonld-priced-offer`, plus PASS on Segment B legal text carrying the `"Company-as-a-Service (vision)"` footer link.
  - Add a `withTempDir` + `scanSite` two-page second-member test (Guard Contract Mutation #4: clean `legal/privacy-policy/index.html` + violating `legal/disclaimer/index.html` -> RED on second page).
  - Assert in the live-site identity test (`SCAN.scanned`) that `legal/index.html` and all 9 `legal/<slug>/index.html` pages are present.
- [x] **1.2** Run `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` (against a fresh Eleventy build) and confirm RED on the exact pre-edit legal corpus violations (6 CaaS docs + Cookie Policy `secures` + DPD `GDPR-compliant`).

## Phase 2: Canonical Legal Corpus + Eleventy Mirrors (Lockstep)

- [x] **2.1** Update `docs/legal/terms-and-conditions.md` and `plugins/soleur/docs/pages/legal/terms-and-conditions.md` identically (enrolled in `BODY_EQUIVALENCE_DOCS`):
  - Apply CLO Ruling L2 subtitle (`**Soleur -- AI Engineering Department**`) and §1 Segment B prose (preserving `supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI)` and using `AI agents`).
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry (no CaaS/PR numbers) and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.2** Update `docs/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/privacy-policy.md` identically:
  - Apply CLO Ruling L2 §1 Segment B prose (preserving harness-neutral CLI string).
  - Apply CLO Ruling L4 (deepened) `homepage-waitlist` + `pricing-waitlist` (`retired and scheduled to be purged by 15 January 2027`) updates to §4.6 Purpose & Retention, §5.3 Buttondown, and §7 Data Retention (`- **Newsletter subscription data:**`).
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry onto the single existing `**Last Updated:**` line (preserving full `Previous:` chain and all `published-retention.test.ts` / `lint-encryption-posture.py` anchors) and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.3** Update `docs/legal/gdpr-policy.md` and `plugins/soleur/docs/pages/legal/gdpr-policy.md` identically:
  - Apply CLO Ruling L2 subtitle, §1 Segment B prose (preserving harness-neutral CLI string), and §12 professional-audience wording.
  - Apply CLO Ruling L4 (deepened) `homepage-waitlist` + `pricing-waitlist` (`retired and scheduled to be purged by 15 January 2027`, with `(unless they separately opt into an active list)`) updates to §3.6, §8.3 Newsletter Subscriber Data, and §10 item 6.
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry onto the single existing `**Last Updated:**` line and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.4** Update `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` identically:
  - Apply CLO Ruling L4 (deepened) to §2.3(e) Newsletter subscription management and §4.2 Buttondown row (col 2 only; preserve cols 1, 3, 4, 5 verbatim).
  - Apply CLO Ruling L3 to §8.1(a) (`Article 28 GDPR-compliant data processing terms` -> `GDPR Article 28 data processing terms`).
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry onto the single existing `**Last Updated:**` line and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.5** Update `docs/legal/cookie-policy.md` and `plugins/soleur/docs/pages/legal/cookie-policy.md` identically:
  - Apply CLO Ruling L2 subtitle and §1 paragraphs 1–2 (preserving harness-neutral CLI string and `does not use cookies`).
  - Apply CLO Ruling L3 to §3.3 (`secures this exchange` -> `binds the OAuth exchange to your browser session to help protect against authorization-code interception`).
  - Update canonical & mirror body `**Last updated:** December 13, 2026` (keep lowercase `u` per `NO_BODY_LAST_UPDATED`) and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.6** Update `docs/legal/acceptable-use-policy.md` and `plugins/soleur/docs/pages/legal/acceptable-use-policy.md` identically (enrolled in `BODY_EQUIVALENCE_DOCS`):
  - Apply CLO Ruling L2 subtitle and canonical frontmatter `last-updated: 2026-12-13`.
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry and update mirror hero `<p>` to `Last Updated December 13, 2026`.
- [x] **2.7** Update `docs/legal/disclaimer.md` and `plugins/soleur/docs/pages/legal/disclaimer.md` identically (enrolled in `BODY_EQUIVALENCE_DOCS`):
  - Apply CLO Ruling L2 subtitle and opening scope paragraph (preserving harness-neutral CLI string).
  - Prepend CLO Ruling L6 paraphrase-only `**Last Updated:** December 13, 2026` entry and update mirror hero `<p>` to `Last Updated December 13, 2026`.

## Phase 3: `TC_VERSION` Bump (`2.6.1` -> `2.6.2`), SHA Repinning, and Parity Replicas

- [x] **3.1** Compute `sha256sum docs/legal/{terms-and-conditions,acceptable-use-policy,cookie-policy,data-protection-disclosure,disclaimer,gdpr-policy,privacy-policy}.md`.
- [x] **3.2** Update `apps/web-platform/lib/legal/tc-version.ts`:
  - Set `export const TC_VERSION = "2.6.2";` (single-line declaration).
  - Set `TC_DOCUMENT_SHA` to the exact new SHA-256 of `docs/legal/terms-and-conditions.md` (single 64-hex literal in declaration block).
  - Update `TC_BUMP_METADATA` per CLO Ruling L1 (`lastUpdated: "December 13, 2026"`, `substantiveChange` matching `/^[§A-Z][^.]{9,}$/` with zero periods, `fullTermsUrl` preserving `"terms-and-conditions.html"`).
- [x] **3.3** Update `apps/web-platform/lib/legal/legal-doc-shas.ts`: repin SHAs for `acceptable-use-policy`, `cookie-policy`, `data-protection-disclosure`, `disclaimer`, `gdpr-policy`, and `privacy-policy`.
- [x] **3.4** Update `apps/web-platform/scripts/seed-dev-users.sh` and `apps/web-platform/scripts/seed-qa-user.sh` to `TC_VERSION="2.6.2"`. Verify `sed -n 's/^export const TC_VERSION = "\([^"]*\)";$/\1/p' apps/web-platform/lib/legal/tc-version.ts` prints `2.6.2`.

## Phase 4: Internal Legal Registers & CLO Counsel-Review Audit

- [x] **4.1** Update `knowledge-base/legal/article-30-register.md` (append-only, preserving existing text verbatim, conditioned on merge of PR #14128):
  - Append CLO Ruling L4 amendments to PA-6 `(b) Purposes`, `Collection surfaces`, `(f) Retention`, and Vendor / Sub-Processor Mapping `Buttondown` Notes cell.
- [x] **4.2** Update `knowledge-base/legal/compliance-posture.md`:
  - Update frontmatter `last_updated: 2026-12-13` and prepend top-of-file dated HTML comment for PR #14128 (conditioned on merge, void if unmerged).
  - Update `## Legal Documents` table: `Terms & Conditions` row Version `2.6.2` (bare semver) / `2026-12-13`, plus `2026-12-13` for `Privacy Policy`, `Article 30 Register (RoPA)`, `Cookie Policy`, `GDPR Policy`, `Acceptable Use Policy`, `Data Protection Disclosure`, and `Disclaimer`.
  - Append pipe-free CLO Ruling L4 amendment to `## Vendor DPA Status` `Buttondown LLC` Notes cell (keeping columns 1–5 `Buttondown LLC | AUTO | ...` verbatim for `scripts/lint-encryption-posture.py`).
- [x] **4.3** Create `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` per CLO Ruling L5:
  - Use `2026-12-counsel-review-13310.md` / `13311.md` non-breach audit structure, conditioned on merge of PR #14128 (void if unmerged) with draft-not-legal-advice disclaimer.
  - Verify every backticked code/constant symbol via `git grep`; cite zero line numbers.
  - Express the no-breach determination in plain prose with **zero** `lint-legal-registers.sh` `DETERMINATION_PATTERN` tokens (`4(12)`, `33(5)`, `Art. 33`, `Article 33`, `Article 4(12)`).

## Phase 5: Verification & Compliance Gates

- [x] **5.1** Verify zero remaining CaaS tokens across `docs/legal/` and `plugins/soleur/docs/pages/legal/` (AC-1), plus manual `cookie-policy.md` date parity (TS-6).
- [x] **5.2** Run all five `docs/legal/**` CI gates and related legal test suites:
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
  - `npm --prefix apps/web-platform run test:ci -- test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/accept-terms-copy-regression.test.tsx test/tc-version.test.ts test/legal-acceptance/published-retention.test.ts test/seo-config-rules.test.ts`
  - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` (fresh Eleventy build)
- [x] **5.3** Run register, encryption-posture, and corpus-truth gates:
  - `bash scripts/lint-legal-registers.sh`
  - `python3 scripts/lint-encryption-posture.py`
  - `bash scripts/probe-legal-corpus-truth.sh` (must print `CORPUS-OK`)
- [ ] **5.4** Run `soleur:gdpr-gate` work-exit check (0 Critical findings) and ensure CI's required `test` and `tc-document-sha-guard` checks pass on the pushed head, with PR #14128 body stating Tier 2 T&C + Tier 1/2 non-T&C classifications and citing #14130.
