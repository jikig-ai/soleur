/**
 * SHA-256 hashes of the non-T&C legal documents in `docs/legal/` (T&C itself
 * is pinned in `tc-version.ts`).
 *
 * CI (`apps/web-platform/scripts/check-tc-document-sha.sh`) checks every entry
 * against the corresponding file in `docs/legal/`. Whenever a legal document
 * changes, update its SHA here in the same PR and note the `TC_VERSION` bump
 * assessment (`knowledge-base/legal/tc-version-bump-policy.md`) in the PR body.
 *
 * Mirrors `apps/web-platform/lib/legal/tc-version.ts` (`TC_DOCUMENT_SHA`),
 * addressing #2421 (same drift class that #2306 closed for T&C).
 */
export const LEGAL_DOC_SHAS: Readonly<Record<string, string>> = {
  "acceptable-use-policy":
    "c7991f4fa1af3d0fb0f7a587e4936a92abbd5e48090a2c27c6c38f353453c22e",

  "cookie-policy":
    "1787c6ac199e67372005bdac7c12a7417c19f0765932855bc7804e0f0b43ec08",
  "corporate-cla":
    "03cbf51b1543cdb3699ec71fbfa2946ff28d264ef574ae7252eac17b89ab6bad",
  "data-protection-disclosure":
    "90a9f6a1e54a4b7700e4a74e5acf7ef3864a8b298baa18823d68201f68271aec",
  "disclaimer":
    "a316915e0527cdbf99055a221767fca609b3bc63266687f8a9c95a494b072924",
  "gdpr-policy":
    "7f7346d04cfc50d1f456e53b59e744c550165992264b029c9bf27420e2149fe7",
  "individual-cla":
    "5694ade1ea93d53b1aef2ad5867308750f8725eda016634db9e4312352f7008b",
  "privacy-policy":
    "1c10425db7eeeb4e7c926ceec582ab2e714ce191f1631114625e88c6d16f8710",
  "sub-processors":
    "1c9b6fe23e6a72769dd2ec26d9bb63bb54a600fd7e78a296295c44c4ae741a43",
};
