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
    "8f6b1d8fe6b73717f9a5df0e8f800cb9acf3153dce40f84b089f00633bc16af3",
  "disclaimer":
    "a316915e0527cdbf99055a221767fca609b3bc63266687f8a9c95a494b072924",
  "gdpr-policy":
    "d86d2c100cbe28dfed0a7e0d2219e45d59edc7fca67b3bac781dc7caf22f0c8a",
  "individual-cla":
    "5694ade1ea93d53b1aef2ad5867308750f8725eda016634db9e4312352f7008b",
  "privacy-policy":
    "cd0fa8efa49d150e6d4654b1c64f519dc790fec3799ce1d7190ace946708b3b8",
  "sub-processors":
    "b5005df64e4a0deec8171112a0f93bba1a602f42a6f37ca502937641b138c04e",
};
