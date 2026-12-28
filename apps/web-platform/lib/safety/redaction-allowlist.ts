// PR-H (#3244) — Text-redaction allowlist for third-party-ingested
// content rendered in Today cards. Distinct threat model from the
// pino/Sentry log-payload redaction in `server/sensitive-keys.ts` +
// `server/sentry-scrub.ts` (which scrubs LLM-output and log paths).
//
// This module's `redactGithubSourcedText` is applied:
//   - INSERT-time inside the github-on-event Inngest dispatcher
//     (Phase 4 — `server/inngest/functions/github-on-event.ts`).
//   - Render-time inside `<TodayCard>` (Phase 6) — load-bearing
//     Art. 14 minimization gate per plan TR6 amendment.
//
// Belt-and-suspenders: INSERT-time keeps the audit row body
// redacted-equivalent; render-time is the final Art. 14 gate.
// If you must drop one, drop INSERT-time. NEVER drop render-time.
//
// PII shapes follow the three invariants from learning
// `2026-04-17-pii-regex-scrubber-three-invariants`:
//   1. Max-input bound (DoS-resistant).
//   2. Alphabet-aware UUID match (no /g+.test() gate that gets
//      stateful across calls).
//   3. No /g+.test() — every regex used here is single-shot or
//      paired with explicit lastIndex reset semantics via .replace().

export type RedactionSource = "pr_title" | "issue_body" | "cve_description";

export interface RedactionOptions {
  source?: RedactionSource;
}

// Hard cap: any input above this is truncated, then redacted.
// PR/issue titles top out around 256 chars per GitHub API; bodies
// at 65k chars. CVE descriptions are bounded by GHSA's 8k cap. The
// 64k bound keeps regex back-tracking bounded while admitting every
// realistic third-party body shape.
const MAX_INPUT_LEN = 64_000;
const TRUNCATION_MARKER = "[…]";

// Email — anchored on a word boundary; rejects empty local-part and
// missing TLD. Conservative; the goal is "is there an @ that looks
// like an address?" not full RFC 5322.
const EMAIL_RE = /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,24}\b/g;

// E.164-ish phone number: + optional, 7–15 digits with separators.
// Anchored to non-digit boundaries to avoid eating versioned strings
// like "1.2.3-rc.4".
const PHONE_RE = /(?<![\d])\+?\d{1,3}[-.\s]?\(?\d{3}\)?[-.\s]?\d{3}[-.\s]?\d{4}(?![\d])/g;

// UUID v1-v5 — alphabet-aware (hex only), version-nibble in [1-8].
// 8-4-4-4-12 hex with version + variant bits. Per learning, no /g+.test()
// gate is used; .replace() with /g is reset per call via String.prototype.replace.
const UUID_RE = /\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}\b/g;

// API-key-shaped: long base64-url-safe runs prefixed by a known sentinel.
// Covered:
//   GitHub classic PAT  ghp_/gho_/ghu_/ghs_/ghr_<20+ b64token>
//   GitHub fine-grained github_pat_<22 b64token>_<59+ b64token>
//                       (GitHub arms use the canonical b64token alphabet
//                       [A-Za-z0-9._~+/=-] — the `bc_ok` class from
//                       `scripts/lib/bearer-curl.sh`, ADR-280 — a strict
//                       superset of the vendor-documented ghs_ shape. It
//                       covers the rotated ~390-520-char ghs_<APPID>_<JWT>
//                       installation-token format: the former alnum-only
//                       class truncated this mask at the first
//                       `.`/`~`/`+`/`/`/`=` byte and leaked the live tail
//                       into the approval-card/run-log/destroy-ask/
//                       debug-event sinks. Non-GitHub arms stay
//                       documented-narrower — unmeasured vendor shapes.)
//   Stripe live/test    sk_live_/pk_live_/rk_live_/sk_test_/pk_test_/rk_test_
//   Anthropic           sk-ant-<20+>
//   OpenAI              sk-<32+>
//   AWS access key id   AKIA<16 upper-alnum>
//   AWS secret access   40-char base64url (matched only after AWS sentinel
//                       words to avoid mass false-positives on long b64 blobs)
//   Slack tokens        xoxb-/xoxa-/xoxp-/xoxr-/xoxs- followed by digits + dash
//   Supabase secrets    sbp_<40 alnum> (personal/management access token) and
//                       sb_secret_<…> (new secret-key format) as STANDALONE
//                       tokens — caught even when echoed bare in a crash stack,
//                       not only as SUPABASE_*_KEY= assignments / JWTs. The
//                       public sb_publishable_/anon forms are deliberately NOT
//                       matched (project refs + anon keys are public-grade).
const API_KEY_RE =
  /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9._~+/=-]{20,}|\bgithub_pat_[A-Za-z0-9._~+/=-]{22}_[A-Za-z0-9._~+/=-]{59,}|\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b|\bsk-ant-[A-Za-z0-9_-]{20,}\b|\bsk-[A-Za-z0-9]{32,}\b|\bAKIA[0-9A-Z]{16}\b|\bxox[abprs]-[0-9]+-[0-9]+-[A-Za-z0-9-]+\b|\bsbp_[A-Za-z0-9]{40}\b|\bsb_secret_[A-Za-z0-9_-]{20,}\b/g;

// AWS_SECRET_ACCESS_KEY shape — the 40-char base64url is too generic to
// match standalone (collides with arbitrary hashes). We anchor on the
// canonical "AWS_SECRET_ACCESS_KEY=..." or "aws_secret_access_key = ..."
// assignment shapes that show up in pasted env / config snippets. The
// replacement preserves the assignment key so downstream tooling can
// still parse the line.
const AWS_SECRET_ASSIGN_RE =
  /\b(aws[_-]?secret[_-]?access[_-]?key)\s*[:=]\s*['"]?[A-Za-z0-9/+=]{40}['"]?/gi;

// AWS / IPv4 — keep CVE descriptions usable when they reference public
// service IPs (rendered as "[ip]"); avoids accidental MAC-address strip.
const IPV4_RE = /\b(?:25[0-5]|2[0-4]\d|[01]?\d{1,2})(?:\.(?:25[0-5]|2[0-4]\d|[01]?\d{1,2})){3}\b/g;

// IPv6 — strict 8-group hex form OR the "::" compressed form with at
// least one hex group on either side. Conservative: rejects single "::"
// alone (would match too many MAC-address chunks) and rejects ambiguous
// fragments like ":::". Matches global unicast and ULA shapes; link-local
// fe80::/10 also matches under the same regex.
const IPV6_RE =
  /\b(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}\b|\b(?:[0-9a-fA-F]{1,4}:){1,7}:(?:[0-9a-fA-F]{1,4}:){0,6}[0-9a-fA-F]{1,4}\b/g;

// JWT — three base64url segments. Coarse; matches any "header.payload.sig"
// shape with realistic minimum lengths.
const JWT_RE = /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g;

// Generic credential ENV-ASSIGNMENT shape — `GH_TOKEN=<value>`,
// `MY_API_SECRET='<value>'`, `SOME_PASSWORD=<value>`, `..._PAT=<value>`.
// Anchored on an UPPER_SNAKE key whose final segment is a credential noun
// so it does NOT eat benign flags (`--verbose=true`) or arbitrary shell
// vars. Mirrors AWS_SECRET_ASSIGN_RE: the replacement PRESERVES the key
// name so the line stays parseable, and runs BEFORE the generic key
// redactor so the value can't be double-processed. The value run is a
// single non-space/non-quote token, optionally single/double quoted. `i`
// is intentionally OMITTED so the UPPER_SNAKE anchor is exact (a lowercase
// `password=x` is deliberately left to other gates — see AC4 test).
const ENV_CRED_ASSIGN_RE =
  /\b([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)*_(?:TOKEN|KEY|SECRET|PASSWORD|PAT)|PGPASSWORD|MYSQL_PWD)\s*=\s*['"]?[^\s'"]+['"]?/g;

// Credential-bearing CLI FLAGS on the approval card (#10054: the Bash card, its push and its email now carry
// the command of every non-safe Bash call). `terraform destroy -var 'db_password=<v>'` and `tool --token <v>`
// are the shapes ENV_CRED_ASSIGN_RE cannot see (lowercase key, or a space-separated flag value). The flag/var
// NAME is kept so the line stays readable; only the value is dropped. A lowercase bare `password=x` outside
// these two shapes stays deliberately unredacted (AC4).
const TF_VAR_CRED_RE =
  /(-var\s+['"]?[A-Za-z0-9_]*(?:password|passwd|secret|token|api_?key|credential)[A-Za-z0-9_]*=)['"]?[^\s'"]+['"]?/gi;
const CLI_CRED_FLAG_RE =
  /(--(?:token|password|passwd|secret|api-key|auth-token|access-token)(?:\s+|=))['"]?[^\s'"]+['"]?/gi;

// HTTP Authorization HEADER literal — `Authorization: Bearer <value>`,
// `Authorization: Basic <b64>`, `Authorization: token <value>`. These show
// up verbatim in pasted `curl -H "Authorization: …"` commands. The scheme
// set is the three common HTTP auth schemes; `\S+` captures the opaque
// credential run. Case-insensitive on header name + scheme so
// `authorization: bearer …` is also caught. The replacement keeps the
// header name (the only stable part) and drops the scheme+value.
const AUTHORIZATION_HEADER_RE =
  /\b(Authorization)\s*:\s*(?:Bearer|Basic|token)\s+\S+/gi;

// Connection-string userinfo (Finding 3) — `scheme://user:password@host`.
// ENV_CRED_ASSIGN only matches credential-noun-suffixed UPPER_SNAKE keys, so
// `DATABASE_URL=`, `MONGODB_URI=`, or a bare `redis://u:secret@h` slip through
// (`URL`/`URI` are not credential nouns). This redacts the PASSWORD run in any
// `scheme://user:password@host` regardless of key name, preserving the scheme,
// user, and host so the line stays diagnosable. The userinfo runs reject
// `@`/`:`/`/`/whitespace so a bare `user@host` (no password) is NOT matched and
// the match cannot cross a path segment. The password run ALSO rejects `]` so
// it cannot re-wrap an already-substituted `[redacted-…]` marker when a
// sentinel API key sat in the password position (API_KEY_RE runs first and
// turns `:ghs_…@` into `:[redacted-key]@`, which this then leaves alone). `i`
// admits upper-case schemes.
const CONNECTION_STRING_USERINFO_RE =
  /\b([a-z][a-z0-9+.\-]*):\/\/([^:@\s/]+):([^@\s/\]]+)@/gi;

/**
 * Redact third-party-ingested text (GitHub PR titles, issue bodies,
 * CVE advisory descriptions) before persisting to `messages` and
 * before rendering in `<TodayCard>`.
 *
 * The redaction set is conservative — it strips obvious credentials
 * and PII (emails, phones, UUIDs, API keys, JWTs, IPv4 addresses).
 * Card body context is preserved; only the shapes that map to known
 * leak vectors are replaced with `[redacted-<kind>]` markers.
 *
 * INVARIANT: existing exports in this module (if any) MUST be
 * preserved. This is a new export co-located with future siblings.
 * Stripe/CFO render paths use no redaction primitive from this module
 * today — only the github-* and kb-drift sources route through here.
 */
export function redactGithubSourcedText(
  s: string,
  _opts: RedactionOptions = {},
): string {
  if (typeof s !== "string" || s.length === 0) return "";

  // Max-input bound: truncate before regex to keep back-tracking bounded.
  // The truncation marker is appended AFTER redaction so the marker
  // itself cannot be falsely matched by any redaction pattern.
  const truncated = s.length > MAX_INPUT_LEN;
  const head = truncated ? s.slice(0, MAX_INPUT_LEN) : s;

  // Order matters: structured tokens (keys, JWT, UUID) BEFORE numeric
  // shapes (phone, IPv4). UUID precedes PHONE because the UUID's
  // 12-digit tail (e.g. 446655440000) otherwise matches the phone
  // 3+3+4 grouping when un-separated. EMAIL early — the local-part
  // can contain dots and digits that overlap nothing else here.
  const out = head
    // AWS secret assignment first — its replacement keeps the key= prefix
    // so the subsequent generic redactors don't double-process the value.
    .replace(AWS_SECRET_ASSIGN_RE, "$1=[redacted-key]")
    // Authorization headers before API_KEY_RE: a `Authorization: token ghs_…`
    // would otherwise leave `Authorization: token [redacted-key]`; collapsing
    // the whole header to `[redacted-token]` is cleaner and scheme-agnostic.
    .replace(AUTHORIZATION_HEADER_RE, "$1: [redacted-token]")
    // Generic credential env-assignment (GH_TOKEN=, *_SECRET=, *_PAT=, …)
    // before API_KEY_RE so the value run is consumed with its key preserved.
    .replace(ENV_CRED_ASSIGN_RE, "$1=[redacted-key]")
    .replace(TF_VAR_CRED_RE, "$1[redacted-key]")
    .replace(CLI_CRED_FLAG_RE, "$1[redacted-key]")
    .replace(API_KEY_RE, "[redacted-key]")
    .replace(JWT_RE, "[redacted-jwt]")
    // Connection-string userinfo AFTER API_KEY_RE so a sentinel token in the
    // password position (`x-access-token:ghs_…@`) is already `[redacted-key]`
    // (preserving that contract); this then catches NON-sentinel passwords
    // in a connection-string `userinfo` the key redactor cannot see. The
    // `]`-rejecting password run leaves the prior `[redacted-key]` marker
    // intact. BEFORE EMAIL_RE so a `u:p@host.tld` userinfo can't be partially
    // eaten as an address. Still in the structured-before-numeric band.
    .replace(CONNECTION_STRING_USERINFO_RE, "$1://$2:[redacted-password]@")
    .replace(EMAIL_RE, "[redacted-email]")
    .replace(UUID_RE, "[redacted-uuid]")
    .replace(PHONE_RE, "[redacted-phone]")
    // IPv6 BEFORE IPv4 so "::ffff:192.0.2.1" maps to a single [redacted-ip]
    // instead of leaving "::ffff:[redacted-ip]" behind.
    .replace(IPV6_RE, "[redacted-ip]")
    .replace(IPV4_RE, "[redacted-ip]");

  return truncated ? `${out}${TRUNCATION_MARKER}` : out;
}

/**
 * Command-shaped redaction wrapper used for the command at the
 * `command_stream` emit boundary (`server/cc-dispatcher.ts`); what the
 * command printed goes through `redactOutputForDisplay` below. Thin over `redactGithubSourcedText`
 * — the same allowlist that now covers GitHub PATs/OAuth tokens, Stripe/
 * Anthropic/OpenAI/AWS/Slack keys, JWTs, the `GH_TOKEN=`/`*_SECRET=`
 * env-assignment shape, and the `Authorization: <scheme> <value>` header
 * literal (feat-concierge-stream-commands TR4).
 *
 * Separate named export (rather than calling `redactGithubSourcedText`
 * directly at the emit site) so the command redaction surface has a
 * single, greppable name — and so a future
 * command-specific shape (e.g. process-substitution `@<(printf …)`) has one
 * place to land without touching the third-party-ingest signature.
 *
 * Returns "" for non-string / empty input (defensive — emit sites may pass
 * an `unknown` SDK field).
 */
export function redactCommandForDisplay(command: string): string {
  if (typeof command !== "string" || command.length === 0) return "";
  return redactGithubSourcedText(command);
}

const ESC = "\u001b";
/** The terminal codes that ordinary tools print: colour, cursor and erase, modes, character set, save and restore. */
const CODE_RE = new RegExp(`${ESC}(?:\\[[0-9;:]*[A-DGHJKm]|\\[\\?[0-9;]+[hl]|\\(B|[78])`, "g");
/** Enough of the text behind a code or a line to recognise a secret that starts there. */
const SECRET_START = 256;

const redactionMarks = (text: string): string[] => redactCommandForDisplay(text).match(/\[redacted-[a-z]+\]/g) ?? [];

/** Whether a secret appears once the end of a code counts as the start of the text behind it. */
function codeTookAStart(code: string, behind: string): boolean {
  const without = redactionMarks(behind);
  // A to D can also be a hex digit of an id or address, with the digits before it (39 characters at most, the longest address).
  const digits = /[0-9:]{0,39}(?=[A-D]$)/.exec(code)?.[0].length ?? 0;
  for (let taken = 1; taken <= digits + 1; taken++) {
    const kinds = redactionMarks(code.slice(-taken) + behind);
    if (kinds.some((kind) => kinds.filter((k) => k === kind).length > without.filter((k) => k === kind).length)) return true;
  }
  return false;
}

/** Whether a line with codes, before the text `behind` it, can hold a secret that its text without codes does not show. */
function cannotJudge(line: string, behind: string): boolean {
  const plain = line.replace(CODE_RE, "");
  if (plain.includes(ESC)) return true;
  const bounded = redactCommandForDisplay(`${line.replace(CODE_RE, ESC)}\n${behind}`).replaceAll(ESC, "");
  if (redactCommandForDisplay(`${plain}\n${behind}`) !== bounded) return true;
  return [...line.matchAll(CODE_RE)].some((code) => {
    const end = code.index + code[0].length;
    const rest = line.slice(end, end + 2 * SECRET_START).replace(CODE_RE, "");
    return codeTookAStart(code[0], `${rest}\n${behind}`.slice(0, SECRET_START));
  });
}

/** Whether a secret that starts in a line without codes goes on in the text `behind` it. */
const runsOn = (line: string, behind: string): boolean =>
  !redactCommandForDisplay(`${line}\n${behind}`).endsWith(`\n${redactCommandForDisplay(behind)}`);

/**
 * `redactCommandForDisplay` for what a command PRINTED, without its terminal codes (#14892). A code hides a secret from the
 * patterns: its last letter takes the word boundary before a token, or it splits the token; and a code that was cut off takes the
 * first letter of a name such as `Authorization:` as its own last one. So a line with codes is shown only if it has no unknown
 * code, it reads the same with the codes gone and with each code as a boundary, and no code took the start of a secret. A hidden
 * line can hold the name of a value on the next line, so the next line with text is hidden too.
 * (`[line hidden]` is not a `[redacted-*]` mark: those name a kind of secret.) Cost: a coloured name with its value in another
 * colour can be hidden, with the line after it.
 * Left open, all rare: a secret that a code splits, or takes the start of, and that a letter, digit or `_` touches; a secret
 * behind the rest of a code whose start was cut away, or behind a name that a cut code broke; a value two lines, or further than
 * SECRET_START, below its name; and whatever the same text without codes shows.
 * Not for a command an approver reads: there a dropped code could hide a part of what runs.
 */
export function redactOutputForDisplay(output: string): string {
  if (typeof output !== "string") return "";
  const text = output.replaceAll("\u009b", `${ESC}[`);
  let next = 0;
  let hideNext = false;
  const shown = text.split("\n").map((line) => {
    next += line.length + 1;
    if (!hideNext && !line.includes(ESC)) return line;
    const plain = line.replace(CODE_RE, "");
    if (plain.trim() === "") return plain;
    // The cut can fall inside a code: no ESC may stay, or the readings of the line would differ by it.
    const behind = text.slice(next, next + 2 * SECRET_START).replace(CODE_RE, "").replaceAll(ESC, "").slice(0, SECRET_START);
    const hidden = line.includes(ESC) && cannotJudge(line, behind);
    if (!hidden && !hideNext) return plain;
    hideNext = hidden || runsOn(plain, behind);
    return "[line hidden]";
  });
  // Once, over all of it: some patterns run over a line end.
  return redactCommandForDisplay(shown.join("\n"));
}
