/**
 * SHA-256 hashes of each legal document's canonical source file. These
 * are compared at build/CI time by `apps/web-platform/scripts/check-tc-document-sha.sh` to
 * detect content changes that require a TC_VERSION bump assessment.
 *
 * When you edit a legal document (docs/legal/*.md), regenerate the hash:
 *   sha256sum docs/legal/<doc>.md
 * and update the corresponding entry here in the same commit.
 *
 * The hash is computed on the file's raw bytes (UTF-8) including
 * frontmatter, whitespace, and trailing newlines.
 */
export const LEGAL_DOC_SHAS: Readonly<Record<string, string>> = {
  "acceptable-use-policy":
    "b38d30f8b6c4be3e57ebc7396ee5a07f2abb4d953afc2cdb506f2e879f6dd4d8",

  "cookie-policy":
    "ff889cbc7937d207374781dca15894292d1f6eaf63c66e6b6f1575f653c4e3c5",
  "corporate-cla":
    "03cbf51b1543cdb3699ec71fbfa2946ff28d264ef574ae7252eac17b89ab6bad",
  "data-protection-disclosure":
    "519557644356e8a7e9cd7a5d05120856ae7116222767953b184eeef1e1230c88",
  "disclaimer":
    "19c9069f166d17c179e91e9747d816d25de81156e74752cf1d67ee210f3935d6",
  "gdpr-policy":
    "af6e674788cca70a1570f587a71bcbacb184481260dacb58676bb063b3030736",
  "individual-cla":
    "5694ade1ea93d53b1aef2ad5867308750f8725eda016634db9e4312352f7008b",
  "privacy-policy":
    "2b8795bb15d3a9f603b2b7b3cd0351729c76a0a90a201107f48f8dd25c2fb16b",
};
