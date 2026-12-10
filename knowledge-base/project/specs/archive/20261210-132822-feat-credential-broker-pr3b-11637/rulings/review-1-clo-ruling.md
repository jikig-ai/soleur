# CLO rulings, PR #13848 review (2026-12-10)

## L1: Guard 3 / A-5 (`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`)

Admit the server files by EXACT path. A directory prefix under `server/` is REJECTED.

- **Constant:** put the 5 server files in their own constant:
  - `apps/web-platform/server/egress-adapters/iron-proxy/handler.ts`
  - `route.ts`
  - `translate.ts`
  - `types.ts`
  - `transform.proto`
- **Sibling assertion:** the sibling PRODUCTION assertion admits those exact paths and nothing else under `server/`.
- **Image-reference assertion:** add an assertion that no file among the 5 matches
  `/(?:docker\.io|ghcr\.io|jikig-ai)\/[^\s"'`]*iron[^a-z0-9]{0,3}proxy|iron[^a-z0-9]{0,3}proxy[^\s"'`]*(?:@sha256:|:v[0-9])|<pin hex>/i`.
  `<pin hex>` is the pin digest the test file already has.
  - Mutation-check it: plant `ghcr.io/jikig-ai/iron-proxy@sha256:<hex>` in `handler.ts`, confirm it goes red, then remove the plant.
- **Test side:**
  - Admit the `apps/web-platform/test/egress-adapters/iron-proxy/` prefix.
  - Admit by name: `harness-iron-proxy.ts`, `run.test.ts`, `dark-boundary.test.ts`, `inject-host-census.test.ts`, `transport-boundary.test.ts`.
  - Admit any other new file the guard reports, by name.

**Memo marker:** add this under section 14 item 3 of `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`:

> **Superseded 2026-12-10 (#11637; takes effect on the merge of PR #13848, PR-3b1):** the list described above also holds the five source files of the in-process iron-proxy transform-hook adapter, by exact path (`apps/web-platform/server/egress-adapters/iron-proxy/handler.ts`, `route.ts`, `translate.ts`, `types.ts` and the vendored `transform.proto`), and that adapter's tests and conformance harness. The source files implement iron-proxy's request-transform protocol. None names an image reference, a registry path or the pin digest, a guard assertion fails if one does, and no production module imports them. "No file on that list configures a production host to pull or run the image" stands. Gate A-5 and its mirror limb are unchanged: the limb is met only by the PR that first references the image in production configuration (PR-3b2 of #11637).

**Frontmatter key:**

```yaml
addendum_2026_12_10: "Section 14 item 3's description of the Guard 3 list superseded on the merge of PR #13848 (PR-3b1 of #11637): five iron-proxy adapter source files admitted by exact path, none naming the image or the pin digest. Gate A-5 and its mirror limb unchanged."
```

## L2: reword AC-L7 in place in the plan

Replace the text from "or a POST to `…/git-receive-pack` whose whole decoded body is the 4 bytes `0000`" through "is a write." with:

> or a POST to `…/git-receive-pack` with no content encoding whose whole body is the 4 bytes `0000`, classified on the exact bytes forwarded. The repository must be on the session allowlist and the token must be the session token. Any other receive-pack POST that parses with at least one ref update is a git-push write and needs a consumed approval. Any other request to an allowlisted repository that matches no read, discovery or write shape is refused before the approval read, as `unclassified` (or `invalid-action` for a malformed push body), with no approval row and no credential; it is never pending.

Record this as a new decision-challenges row that cites L-j. Do not rewrite the L-j cell.

## L3: R1, R4, R5 and R8 are cleared, on these conditions

- **R1:** the audit line stays `refused`. The text is the copy deck's agent text and keeps "the Owner's GitHub access was not used". The HTTP 200 never counts as forwarded.
- **R4:** a divergence deny never consumes and never allows.
- **R5:** only the owner and repo segments are lowercased. The rest of the path and `body_sha256` stay byte-exact, and the forwarded request is not rewritten.
- **R8:** preferred in PR-3b1.

## 8.1 diff re-screen: discharged, with conditions

Before merge:

1. L1 as ruled.
2. L2.
3. ADR-325's sentence "the core and the table do not change for it" is reworded. Example: "A later adapter adds one harness-*.ts file and runs the same table; rows its carrier cannot express are tagged with the capability it lacks, and whether a later carrier passes the rest is unmeasured."
4. The PR body has a "Does not carry to Cloudflare" list worded per AC-L14a.
5. All inline fixes stay within L3. Any other change to classification, the latch or hashing reopens the re-screen.

Carried to PR-3b2: "the token must be the session token" (AC-L7) is enforced by the carrier. It is measured with AC-L15 and B-9.
