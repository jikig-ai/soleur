/**
 * The version token of the B-11 internal prior-information notice (#11637 PR-3c, AC-L10, CTO T2, CLO L-3c-3).
 * Import-free leaf pinned by `test/credential-broker/b11-notice-version.test.ts` to the YAML frontmatter
 * `notice_version` of `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` and to migration 202's
 * SQL `CHECK` regex (`^b11-v[0-9]+(\.[0-9]+)?$`). Postgres stores only this version token, never notice prose.
 */
export const B11_NOTICE_VERSION = "b11-v1" as const;
