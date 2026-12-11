# CTO rulings, PR #13848 review (2026-12-10). All are in scope for PR-3b1 now.

R1 FIX NOW. Widen `BrokerReply` so it can carry a git-protocol reply. The core renders refusals on the two git POST routes:
- **Receive-pack:** `200 application/x-git-receive-pack-result` with the text on side-band 2, then `unpack ok`, then `ng <ref> <reason>` for each parsed update. Use side-band 3 when the updates were not parsed.
- **Upload-pack:** `200 application/x-git-upload-pack-result` with a pkt-line `ERR <text>`.

R2 Add a test-side capability vocabulary (`rawTarget`, `rawMethod`, `rawAuthority`, `rawHeaderNames`), defined in the conformance dir as `keyof CarrierCapabilities | ...`. Do NOT add these to intercept-contract.ts. Tag the 16 rows the architecture seat found. Never tag rows 1–7. The core and iron-proxy harnesses declare all the names, so their executed counts do not change. Reword the ADR-325 amendment sentence, which must also mention the HARNESSES entry. Record in ADR-325 that zlib `{info:true}` / `engine.bytesWritten` (classify.ts) and `zlib.crc32` (fast-forward.ts) are UNVERIFIED for workerd. Today a missing one fails closed, and that must stay true.

R3 Option (b):
- Add row 12g: CONNECT target `example.com:443` with Host and SNI `api.github.com`, expected deny `host-mismatch`. Tag it with a test-side capability (e.g. `connectRoutesBySni`) that iron-proxy does NOT declare.
- Add an ADR-325 sentence: a carrier that routes on the CONNECT target alone cannot enforce F84 on the tunnels it forwards. That tunnel carries no credential, only the agent's own stand-in.
- Add an iron-proxy adapter test pinning the current behaviour: `route("example.com:443") === "forwarder"`. Put the same sentence in route.ts's header comment.

R4 Fix all three:
- `VendCreateOutcome` carries the row status. A `no-approval` followed by a create returning `created:false` with status `approved` denies `approval-unavailable/hash-divergence`. Add the new subreason and a row. A conflict row with status pending stays an ordinary pending reply.
- An all-zero 32-byte key is refused with `key_unavailable` inside `hmacActionTextWithKey`, the same way a key of the wrong length is refused.
- `createVendApprovalRequest` takes the injected key and hashes with `computeActionHashWithKey`. The hash construction, canonical text, HKDF info and hash-key.ts derivation are UNCHANGED. Only the key's source changes.

R5 For mixed-case REST writes, match against the path with only the owner and repo segments lowercased, and hash that same path. Every other segment stays byte-identical, `query` stays `""`, and the `repository` field is unchanged. The forwarded request target stays exactly as sent. Add a row pinning that the mixed-case write's hash equals the lowercase write's hash.

R6 Make step 3's percent decode a single byte-level pass. Move the decoded-gzip body scan to AFTER the gate and BEFORE `decideVend`: no list, consume or create call, and no inject verdict, may come before it. Reuse the bytes `classifyRequest` decoded and inflate only once. Require the stand-in to be ASCII. Any content encoding other than none or identity that classify does not decode is denied before inject (this closes the `GZIP` vs `gzip` gap).
- Keep the `placeholder-position` rows with the flag on, for a gzip push and a gzip upload-pack POST.
- Change the flag-off gzip rows to expect `flag-off`.
- Amend F104 to record the new order.

R7 When the flag was seen on, map decideVend's `flag-off`/`off` to `session-restart-required`/`flag-off` and latch. ONLY the `off` subreason: `read-failed`, `fell-back` and `no-workspace` still deny without latching. Audit exactly once: row 16d pins the verdict `session-restart-required`/`flag-off` and the audits `[decision:flag-off:off]`. If the reason census requires the verdict's reason to equal the audit's, key it on the audit line and document 16d as the exception.

R8 On `rest` and `git-push` injects, always send `modified_request` with the memoized `body()` bytes. Reads are unchanged.

R9 REJECT F-b1 (keep the executed-ids check). KEEP REST_WRITE_RULES (F73).

R1 constraints:
- The verdict's outcome, reason, subreason, approval id, audit lines and hash are unchanged; only the reply changes. Anything that counts outcomes reads the verdict's outcome, never the HTTP status.
- Scope: only POST `/<repo>.git/git-receive-pack` and `/git-upload-pack` on github.com. GET info/refs keeps 403 text/plain. api.github.com keeps JSON.
- Use side-band only when the parsed request asked for `side-band-64k` or `side-band`. Send `ng` lines only when it asked for `report-status` or `report-status-v2`.
  - If the capabilities were parsed and lack these, fall back to today's 403 text/plain.
  - If the updates or capabilities could not be parsed, assume git's defaults and use side-band 3.
- pkt-line lengths count BYTES. Split text longer than one band frame. The `ng` reason is one short ASCII line with no LF. Echo only ref names that passed the parser's validation. Never send a bare `ERR` pkt on receive-pack (git reports "bad band #69").
- The conformance rows decode the reply the way git does and assert the line the agent sees, not the raw body. PR-3b2 must run real git through iron-proxy against a pending row.
- The text is CPO's (see /var/tmp/review-13848-cpo-ruling.md).

Dissent recorded:
- R1: the ruling flips if PR-3b2 measures iron-proxy rewriting or dropping a REJECT with status 200.
- R3: the ruling flips if PR-3b2 shows the router can read SNI before TLS.
- R6: a stand-in inside the gzip body of a flag-off session goes unreported.
- R7: the audit's reason differs from the verdict's reason on row 16d.
- R8: one extra 3 MiB copy per approved push. PR-3b2 measures the round trip at the cap against the gRPC receive limit.
