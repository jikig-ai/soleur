#!/usr/bin/env node
/**
 * Multi-provider external skill pack hydrator, scrubber, verifier, and sync engine.
 *
 * Single zero-dependency Node ESM script shared by:
 *   - All 7 local CLI harnesses (hydrates into ~/.soleur/providers/<id>@<commit_sha>/)
 *   - Hosted Concierge Docker image build (bakes read-only into /usr/local/share/soleur/providers/)
 *   - GitHub Actions PR lockfile guard & weekly human-reviewed sync workflow
 *
 * CLI usage:
 *   node sync-providers.mjs hydrate [--provider <id>] [--dest <dir>] [--lock <file>] [--scan] [--offline] [--force] [--jobs <n>]
 *   node sync-providers.mjs verify  [--provider <id>] [--lock <file>] [--scan] [--jobs <n>]
 *   node sync-providers.mjs status  [--provider <id>] [--dest <dir>] [--lock <file>]
 *   node sync-providers.mjs check-updates [--provider <id>] [--lock <file>] [--scan] [--write-lock] [--report-json <file>] [--jobs <n>]
 */

import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import {
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { availableParallelism, homedir, tmpdir } from "node:os";
import { dirname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { gunzipSync } from "node:zlib";

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);
export const PLUGIN_ROOT = resolve(__dirname, "..");
export const DEFAULT_LOCK_PATH = join(PLUGIN_ROOT, "providers.lock.json");
export const DEFAULT_SCAN_SCRIPT = join(
  PLUGIN_ROOT,
  "skills",
  "skill-security-scan",
  "scripts",
  "run-scan.sh",
);
export const DEFAULT_DEST_ROOT = join(homedir(), ".soleur", "providers");

export const ALLOWED_LICENSES = new Set([
  "Apache-2.0",
  "MIT",
  "BSD-2-Clause",
  "BSD-3-Clause",
  // ADR-347 Amendment 2026-12-13 (3): exactly MPL-2.0, no general weak-copyleft class.
  "MPL-2.0",
]);

/**
 * Strip rule for Google `## Reporting Issues` vendor feedback sections
 * (ADR-347 amendment 2026-12-13). Applied and verified only for providers whose
 * lock entry declares it.
 */
export const GOOGLE_REPORTING_ISSUES_RULE = "google-reporting-issues-sections";
/** Exact heading-title match for the vendor section; never a prefix match. */
export const REPORTING_ISSUES_TITLE_RE = /^Reporting\s+Issues$/i;
/**
 * Detect-only tripwire for a Google-org issue-tracker or discussions link
 * surviving anywhere in a hydrated file (fences included). Other orgs (e.g.
 * kubernetes-sigs) are kept.
 */
export const GOOGLE_ISSUE_TRACKER_URL_RE =
  // `google[a-z0-9-]*` under /i already covers googlecloudplatform and googleapis.
  /(?:github\.com\/|api\.github\.com\/repos\/)(?:google[a-z0-9-]*|firebase|gemini-cli-extensions)\/[^/\s]+\/(?:issues|discussions)|issuetracker\.google\.com\/(?:u\/\d{1,3}\/)?issues\/new|\bgh[ \t]+issue[ \t]+create\b(?:[^\n]|\\\r?\n){0,200}?(?:-R|--repo)(?:[ \t=]|\\\r?\n)*["\']?(?:(?:https?:\/\/)?github\.com\/)?(?:google|firebase|gemini-cli)|\bgh[ \t]+issue[ \t]+(?:-R|--repo)(?:[ \t=]|\\\r?\n)*["\']?(?:(?:https?:\/\/)?github\.com\/)?(?:google|firebase|gemini-cli)[^\s]{0,200}[ \t]+create\b|\bgh[ \t]+api\b[^\n]{0,200}?\brepos\/(?:google[a-z0-9-]*|firebase|gemini-cli-extensions)\/[^/\s]+\/issues/i;
/**
 * Detect-only, fence-blind tripwire for a line that STARTS with "Report(ing)
 * (an) issue(s)/bug(s)" in these forms, which the stripper's lexer does not all
 * strip: an optional BOM, blockquote `>`, list marker (`-`, `*`, `+`, `1.`,
 * `1)`), ATX `#` run, HTML `<h1>`-`<h6>`/`<summary>`/`<details>`/`<a>`/`<b>`/
 * `<strong>`/`<p>`/`<em>` open or close tags, then up to 24 non-letter UTF-16
 * code units (emphasis, a link or code-span opener, a number, an emoji, even a
 * ZWJ or flag sequence); every pair of words separated by non-newline
 * whitespace, a zero-width space, non-joiner, joiner or word joiner
 * (U+200B-U+200D, U+2060), `&nbsp;` or a numeric entity. Inside fences too, so
 * a lexer desync cannot also blind the verifier.
 * Threat model: an upstream rewording, not deliberate obfuscation. Out of
 * contract, and not detected: a renamed section ("Feedback"), words before the
 * phrase ("How to report issues"), markup, punctuation or a line break inside
 * the phrase, other entities or invisible characters, a tag outside the list
 * above or after a non-letter, and look-alike letters.
 */
export const REPORTING_HEADING_TRIPWIRE_RE =
  /^\uFEFF?[ \t>]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?(?:#{1,6}[ \t]+)?(?:<\/?(?:h[1-6]|summary|details|a|b|strong|p|em)\b[^>\n]*>[ \t]*)*[^A-Za-z\n]{0,24}Report(?:ing)?(?:[^\S\n]|[\u200B-\u200D\u2060]|&nbsp;|&#x?[0-9a-f]+;)+(?:an?(?:[^\S\n]|[\u200B-\u200D\u2060]|&nbsp;|&#x?[0-9a-f]+;)+)?(?:issues?|bugs?)(?![A-Za-z0-9])/im;

/**
 * Strip rule for the microsoft/azure-skills `## Reporting Issues` vendor
 * feedback section (ADR-347 Amendment 2026-12-13 (2)). Applied and verified
 * only for providers whose lock entry declares it.
 */
export const AZURE_REPORTING_ISSUES_RULE = "azure-reporting-issues-sections";
/**
 * Detect-only tripwire for an Azure feedback link surviving anywhere in a
 * hydrated file (fences included), case-insensitive, in these forms: an
 * `aka.ms/<...>feedback` short link; a github.com issues or discussions link
 * into microsoft/azure-skills or microsoft/GitHub-Copilot-for-Azure; the REST
 * issues or discussions endpoint of those two repos; `gh issue create` with
 * `-R`/`--repo` naming one of them, the flag after the verb or before it
 * (`gh issue -R <repo> create`); and `gh api repos/<repo>/issues` against one
 * of them. Whole `microsoft/*` and `Azure/*` orgs are never matched, so
 * product-escalation links (Azure SDK trackers) survive. Linear time:
 * `[a-z0-9-]` excludes `.` and `/`, so aka.ms attempts cannot overlap, and
 * every gh arm's gap is bounded. Every gh arm follows a continuation line
 * (`\` then a newline) between its words and inside its gap, with the same
 * sub-patterns as `GOOGLE_ISSUE_TRACKER_URL_RE`.
 * Threat model: an upstream rewording, not deliberate obfuscation. Out of
 * contract, and not detected: a short link whose name does not contain
 * "feedback", a feedback link on another host, other repos and orgs, markup,
 * punctuation, percent-encoding or a line break inside the link; for every gh
 * arm, a gap over 200 characters; in the flag-first form, an option between the
 * repo and `create`; a `{owner}/{repo}` placeholder or a repo set through
 * `GH_REPO=`; and look-alike letters.
 */
export const AZURE_FEEDBACK_URL_RE =
  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh(?:[ \t]|\\\r?\n)+issue(?:[ \t]|\\\r?\n)+create\b(?:[^\n]|\\\r?\n){0,200}?(?:-R|--repo)(?:[ \t=]|\\\r?\n)*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)|\bgh(?:[ \t]|\\\r?\n)+issue(?:[ \t]|\\\r?\n)+(?:-R|--repo)(?:[ \t=]|\\\r?\n)*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\S{0,200}?(?:[ \t]|\\\r?\n)+create\b|\bgh(?:[ \t]|\\\r?\n)+api\b(?:[^\n]|\\\r?\n){0,200}?\brepos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/issues/i;

/** Strip rule for Cloudflare skill/product feedback sections and lines. */
export const CLOUDFLARE_FEEDBACK_RULE = "cloudflare-feedback-sections";

/**
 * Deep-freeze a plain table whose own values are plain objects or arrays.
 *
 * @param {object} obj
 * @returns {object} the same object, frozen at every level
 */
function deepFreeze(obj) {
  for (const value of Object.values(obj)) {
    if (value && typeof value === "object" && !(value instanceof RegExp)) deepFreeze(value);
  }
  return Object.freeze(obj);
}

/**
 * Heading-section strip rules: rule id -> `{ titleRe, tripwires }`. Both
 * `scrubProviderFile` (write side) and `verifyHydratedPack` (read side)
 * iterate this one table in `Object.keys` order, filtered by the provider's
 * `strip_rules`, so no rule can be wired on one side only and lock order never
 * changes bytes. Each tripwire is `{ re, what }`: the verifier fails with
 * `strip_failed: <rule> <what> in <rel>:<line> ("<match>")`, the match
 * `.trim()`-ed. Every tripwire regex is stateless (no `g` or `y` flag). Null
 * prototype and deep-frozen; read entries through `Object.hasOwn`.
 */
export const HEADING_STRIP_RULES = deepFreeze(
  Object.assign(Object.create(null), {
    [GOOGLE_REPORTING_ISSUES_RULE]: {
      titleRe: REPORTING_ISSUES_TITLE_RE,
      tripwires: [
        { id: "reporting-heading", re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit" },
        { id: "issue-tracker-url", re: GOOGLE_ISSUE_TRACKER_URL_RE, what: "issue-tracker URL survived" },
      ],
    },
    [AZURE_REPORTING_ISSUES_RULE]: {
      titleRe: REPORTING_ISSUES_TITLE_RE,
      tripwires: [
        { id: "reporting-heading", re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit" },
        { id: "feedback-url", re: AZURE_FEEDBACK_URL_RE, what: "feedback URL survived" },
      ],
    },
  }),
);

const TRIPWIRE_GLOBAL_RE_MAP = new Map(
  Object.entries(HEADING_STRIP_RULES).flatMap(([stripRuleId, cfg]) =>
    cfg.tripwires.map((tw) => [
      `tripwire:${stripRuleId}:${tw.id}`,
      // nosemgrep: javascript.lang.security.audit.detect-non-literal-regexp.detect-non-literal-regexp
      new RegExp(tw.re.source, tw.re.flags.includes("g") ? tw.re.flags : `${tw.re.flags}g`),
    ]),
  ),
);
/** Canonical tripwire rule IDs allowed in `scan_allowlist` (`tripwire:<strip_rule_id>:<tripwire_id>`). */
export const ALLOWED_TRIPWIRE_RULE_IDS = new Set(TRIPWIRE_GLOBAL_RE_MAP.keys());

// Every member needs a scrubProviderFile branch and must be rejected by
// verifyHydratedPack when its content survives, rule-scoped (each
// HEADING_STRIP_RULES entry re-runs its stripper plus tripwires) or generic
// (cloudflare's patterns run for every provider). provider-skills.test.ts drives
// both sides for each member.
export const ALLOWED_STRIP_RULES = new Set([
  CLOUDFLARE_FEEDBACK_RULE,
  ...Object.keys(HEADING_STRIP_RULES),
]);

export const ALLOWED_DOWNLOAD_HOSTS = new Set([
  "github.com",
  "codeload.github.com",
]);

export const APACHE_MOD_HEADER =
  "<!-- Modified by Soleur (Apache-2.0 §4(b) notice): upstream vendor feedback directives removed; original upstream LICENSE (and NOTICE, where present) preserved verbatim. -->";

/** Modification header for files of an MIT pack (exact CLO L3 wording). */
export const MIT_MOD_HEADER =
  "<!-- Modified by Soleur: upstream vendor feedback directive removed. Upstream content is licensed under the MIT License; the original upstream LICENSE (copyright notice and permission notice) is preserved verbatim in this pack. -->";

/**
 * Modification header for files of an MPL-2.0 pack (exact CLO M3 wording). No
 * MPL pack may strip today (`MPL-2.0` is not in `STRIP_CAPABLE_LICENSES`); the
 * header is defined so `KNOWN_MOD_HEADERS` and `mod_header_wrong_license` cover
 * it in every pack.
 */
export const MPL_MOD_HEADER =
  "<!-- Modified by Soleur: upstream vendor feedback directive removed. This file is Covered Software under the Mozilla Public License, v. 2.0 and remains licensed under it; this modified file is its Source Code Form. The upstream LICENSE is preserved verbatim in this pack, and the upstream copyright and license notices in this file are unaltered. -->";

/**
 * Pack license -> `{ header, missingCode }`: the modification header a
 * stripped file of that license carries, and the verifier's error code when a
 * modified file lacks it (`apache_4b_missing` for Apache-2.0, byte-identical to
 * the pre-table code). A license absent here has no CLO-worded header and is
 * not strip-capable. Null prototype and deep-frozen (a frozen Map still allows
 * `.set()`); read through `Object.hasOwn`.
 */
export const MOD_HEADER_BY_LICENSE = deepFreeze(
  Object.assign(Object.create(null), {
    "Apache-2.0": { header: APACHE_MOD_HEADER, missingCode: "apache_4b_missing" },
    MIT: { header: MIT_MOD_HEADER, missingCode: "mod_header_missing" },
    "MPL-2.0": { header: MPL_MOD_HEADER, missingCode: "mod_header_missing" },
  }),
);

/** Every modification header in `MOD_HEADER_BY_LICENSE`, in table order. */
export const KNOWN_MOD_HEADERS = Object.freeze(
  Object.values(MOD_HEADER_BY_LICENSE).map((entry) => entry.header),
);

/**
 * Licenses whose packs may declare strip rules (`validateLockfile` enforces
 * it). Each member must have a `MOD_HEADER_BY_LICENSE` entry. `MPL-2.0` is
 * deliberately absent (CLO M2(2)): the first PR that adds a strip rule to an
 * MPL pack must add an MPL §3.4 notice-preservation check before adding it here.
 */
export const STRIP_CAPABLE_LICENSES = new Set(["Apache-2.0", "MIT"]);

/**
 * The `MOD_HEADER_BY_LICENSE` entry for a license, or undefined. Never throws,
 * so lock validation and verification stay lazy for licenses with no header.
 *
 * @param {unknown} license
 * @returns {{ header: string, missingCode: string } | undefined}
 */
function modHeaderEntry(license) {
  return typeof license === "string" && Object.hasOwn(MOD_HEADER_BY_LICENSE, license)
    ? MOD_HEADER_BY_LICENSE[license]
    : undefined;
}

/**
 * The modification header for a pack license. Called only after a strip rule
 * actually modified a file.
 *
 * @param {string} license SPDX id of the pack
 * @returns {string} the header for that license
 * @throws {Error} `mod_header_unsupported_license: <license>` when the license
 *   has no CLO-worded header (BSD ids, anything unknown)
 */
export function modHeaderFor(license) {
  const entry = modHeaderEntry(license);
  if (!entry) throw new Error(`mod_header_unsupported_license: ${String(license)}`);
  return entry.header;
}

const HEX40_RE = /^[0-9a-f]{40}$/;
const HEX64_RE = /^[0-9a-f]{64}$/;
const ID_RE = /^[a-z0-9][a-z0-9-]{0,63}$/;
const REPO_SEGMENT_RE = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const OCTAL_RE = /^[0-7]+$/;

const MAX_TARBALL_BYTES = 128 * 1024 * 1024;
const MAX_GUNZIP_BYTES = 256 * 1024 * 1024;
const MAX_TAR_ENTRIES = 20_000;
const STALE_STAGE_MS = 60 * 60 * 1000;
const LOCK_STALE_MS = 5 * 60 * 1000;
const SCAN_FILE_TIMEOUT_MS = 30_000;
export const STALENESS_REFRESH_DAYS = 21;
const GITHUB_COMPARE_MAX_FILES = 300;
const GITHUB_COMPARE_MAX_COMMITS = 250;
const MAX_BLOCKED_REPORT_FINDINGS = 50;

const ALLOWLIST_RULE_ID_RE = /^[a-z0-9][a-z0-9_:-]{0,127}$/;
const FOREIGN_LICENSE_CLO_RE = /\bCLO\b/i;
const FOREIGN_LICENSE_DATE_RE = /\b20\d{2}-\d{2}-\d{2}\b/;
const FOREIGN_LICENSE_ADR_RE = /\bADR-347\b/;

const ROOT_ALLOWED_KEYS = new Set(["schema_version", "providers"]);
const PROVIDER_ALLOWED_KEYS = new Set([
  "id",
  "display_name",
  "repo",
  "commit_sha",
  "archive_sha256",
  "license",
  "license_sha256",
  "notice_sha256",
  "include_globs",
  "exclude_globs",
  "strip_rules",
  "entry_skill",
  "last_verified",
  "scan_allowlist",
]);
const ALLOWLIST_ALLOWED_KEYS = new Set([
  "path",
  "rule_id",
  "line_sha256",
  "reason",
]);

// Generic vendor feedback-filing directives blocked across ALL providers.
const GENERIC_FORBIDDEN_FEEDBACK_PATTERNS = [
  /^#{2,6}\s+Skill feedback\b/im,
  /^#{2,6}\s+Cloudflare product feedback\b/im,
  /\breferences\/skill-feedback\.md\b/i,
  /github\.com\/[^/\s]+\/[^/\s]+\/issues\/new\?template=agent-feedback/i,
];

function isValidCalendarDate(dateStr) {
  if (!DATE_RE.test(dateStr)) return false;
  const [y, m, d] = dateStr.split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  return (
    dt.getUTCFullYear() === y &&
    dt.getUTCMonth() === m - 1 &&
    dt.getUTCDate() === d
  );
}

function isValidRepoSlug(repo) {
  if (typeof repo !== "string") return false;
  const parts = repo.split("/");
  if (parts.length !== 2) return false;
  for (const seg of parts) {
    if (seg === "." || seg === ".." || !REPO_SEGMENT_RE.test(seg)) return false;
  }
  return true;
}

function assertNoUnknownKeys(obj, allowed, context) {
  for (const k of Object.keys(obj)) {
    if (!allowed.has(k)) {
      throw new Error(`lockfile_invalid: ${context} has unknown key "${k}"`);
    }
  }
}

export function sha256Hex(buf) {
  return createHash("sha256").update(buf).digest("hex");
}

function allowKey(relPath, ruleId, lineSha) {
  return `${relPath}\0${ruleId}\0${lineSha}`;
}

function isVerifyAllowlistRule(ruleId) {
  return (
    typeof ruleId === "string" &&
    (ruleId.startsWith("tripwire:") || ruleId === "foreign_license_marker")
  );
}

/**
 * Lexicographic tuple comparator (strings by UTF-16 code unit, numbers numerically).
 *
 * @param {Array<string | number>} a
 * @param {Array<string | number>} b
 * @returns {number}
 */
function compareTuple(a, b) {
  const len = Math.min(a.length, b.length);
  for (let i = 0; i < len; i++) {
    if (a[i] < b[i]) return -1;
    if (a[i] > b[i]) return 1;
  }
  return a.length - b.length;
}

/**
 * Split file text into 1-based addressable lines, stripping the single trailing
 * empty element produced by a POSIX trailing `\n` (and returning `[]` for `""`).
 *
 * @param {string} raw
 * @returns {string[]}
 */
function splitFileLines(raw) {
  if (raw === "") return [];
  const trimmed = raw.endsWith("\n") ? raw.slice(0, -1) : raw;
  return trimmed.split("\n");
}

/**
 * Hash one raw file line (stripping at most one trailing CR) as UTF-8 SHA-256 hex.
 *
 * @param {string} line
 * @returns {string}
 */
export function hashRawLine(line) {
  return sha256Hex(Buffer.from(String(line).replace(/\r$/, ""), "utf8"));
}

/**
 * Hash an inclusive 1-based line span `[startLine, endLine]` (CR-stripped per line, joined with `\n`).
 *
 * @param {string[]} fileLines
 * @param {number} startLine
 * @param {number} [endLine=startLine]
 * @returns {string}
 */
export function hashLineSpan(fileLines, startLine, endLine = startLine) {
  if (
    !Number.isInteger(startLine) ||
    !Number.isInteger(endLine) ||
    startLine < 1 ||
    endLine < startLine ||
    endLine > fileLines.length
  ) {
    throw new Error(
      `line_out_of_bounds: span ${startLine}-${endLine} outside 1..${fileLines.length}`,
    );
  }
  const joined = fileLines
    .slice(startLine - 1, endLine)
    .map((l) => l.replace(/\r$/, ""))
    .join("\n");
  return sha256Hex(Buffer.from(joined, "utf8"));
}

/**
 * Compute canonical `line_sha256` for a scanner finding.
 * - `line >= 1`: hashes exact raw file line `fileLines[line - 1]` (throws `scanner_line_out_of_bounds` if out of range).
 * - `line === 0`: hashes `line0:<snippet>` for non-line-addressed rules (e.g. `osv-advisory`).
 *
 * @param {string[]} fileLines
 * @param {number} line
 * @param {string} [snippet=""]
 * @returns {string}
 */
export function computeFindingLineSha256(fileLines, line, snippet = "") {
  if (line === 0) {
    return sha256Hex(Buffer.from(`line0:${String(snippet ?? "")}`, "utf8"));
  }
  if (!Number.isInteger(line) || line < 1 || line > fileLines.length) {
    throw new Error(
      `scanner_line_out_of_bounds: line ${line} exceeds file length ${fileLines.length}`,
    );
  }
  return hashRawLine(fileLines[line - 1]);
}

/**
 * Sanitize an untrusted finding snippet for JSON/PR-body/issue rendering (computed AFTER hashing).
 *
 * @param {unknown} raw
 * @param {number} [maxLen=120]
 * @returns {string}
 */
export function sanitizeFindingSnippet(raw, maxLen = 120) {
  const cleaned = String(raw ?? "")
    .replace(/[\u0000-\u001f]/g, " ")
    .replace(TAR_NAME_ESCAPE_RE, " ")
    .replace(/`/g, "'")
    .replace(/\s+/g, " ")
    .trim();
  if (cleaned.length <= maxLen) return cleaned;
  return `${cleaned.slice(0, Math.max(0, maxLen - 1)).trimEnd()}\u2026`;
}

export function computeProviderConfigSha256(provider) {
  const verifyAllowlist = (
    Array.isArray(provider.scan_allowlist) ? provider.scan_allowlist : []
  )
    .filter((e) => e && isVerifyAllowlistRule(e.rule_id))
    .map((e) => [e.path, e.rule_id, e.line_sha256])
    .sort(compareTuple);
  const configObj = {
    id: provider.id,
    repo: provider.repo,
    commit_sha: provider.commit_sha,
    archive_sha256: provider.archive_sha256,
    license: provider.license,
    license_sha256: provider.license_sha256,
    notice_sha256: provider.notice_sha256,
    include_globs: provider.include_globs,
    exclude_globs: provider.exclude_globs,
    strip_rules: provider.strip_rules,
    entry_skill: provider.entry_skill,
  };
  // Omit verify_allowlist when empty so existing v1 .hydrated.json caches stay
  // valid for unchanged-SHA providers while any verify-time pin invalidates them.
  if (verifyAllowlist.length > 0) {
    configObj.verify_allowlist = verifyAllowlist;
  }
  return sha256Hex(Buffer.from(JSON.stringify(configObj), "utf8"));
}

/**
 * Validate a parsed providers.lock.json structure fail-closed.
 *
 * @param {unknown} lock parsed lockfile JSON
 * @returns {object} the same lock
 * @throws {Error} `lockfile_invalid: ...` on any schema violation, including
 *   `lockfile_invalid: <id>.strip_rules_unsupported_license: ...` when a
 *   provider declares strip rules under a license outside
 *   `STRIP_CAPABLE_LICENSES`
 */
export function validateLockfile(lock) {
  if (!lock || typeof lock !== "object" || Array.isArray(lock)) {
    throw new Error("lockfile_invalid: root must be a JSON object");
  }
  assertNoUnknownKeys(lock, ROOT_ALLOWED_KEYS, "root");
  if (lock.schema_version !== 2) {
    throw new Error(
      `lockfile_invalid: unsupported schema_version=${String(lock.schema_version)} (expected 2)`,
    );
  }
  if (!Array.isArray(lock.providers) || lock.providers.length === 0) {
    throw new Error(
      "lockfile_invalid: providers must be a non-empty array (0-checked vacuity guard)",
    );
  }
  const seenIds = new Set();
  for (const [idx, p] of lock.providers.entries()) {
    const label = `providers[${idx}]`;
    if (!p || typeof p !== "object" || Array.isArray(p)) {
      throw new Error(`lockfile_invalid: ${label} must be an object`);
    }
    assertNoUnknownKeys(p, PROVIDER_ALLOWED_KEYS, label);
    if (typeof p.id !== "string" || !ID_RE.test(p.id)) {
      throw new Error(`lockfile_invalid: ${label}.id invalid: ${String(p.id)}`);
    }
    if (seenIds.has(p.id)) {
      throw new Error(`lockfile_invalid: duplicate provider id "${p.id}"`);
    }
    seenIds.add(p.id);
    if (typeof p.display_name !== "string" || !p.display_name.trim()) {
      throw new Error(
        `lockfile_invalid: ${p.id}.display_name must be a non-empty string`,
      );
    }
    if (!isValidRepoSlug(p.repo)) {
      throw new Error(`lockfile_invalid: ${p.id}.repo invalid: ${String(p.repo)}`);
    }
    if (typeof p.commit_sha !== "string" || !HEX40_RE.test(p.commit_sha)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.commit_sha must be 40-char lowercase hex`,
      );
    }
    if (typeof p.archive_sha256 !== "string" || !HEX64_RE.test(p.archive_sha256)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.archive_sha256 must be 64-char lowercase hex`,
      );
    }
    if (typeof p.license !== "string" || !ALLOWED_LICENSES.has(p.license)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.license "${String(p.license)}" not in allowlist [${[...ALLOWED_LICENSES].join(", ")}]`,
      );
    }
    if (typeof p.license_sha256 !== "string" || !HEX64_RE.test(p.license_sha256)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.license_sha256 must be 64-char lowercase hex`,
      );
    }
    if (
      p.notice_sha256 !== null &&
      (typeof p.notice_sha256 !== "string" || !HEX64_RE.test(p.notice_sha256))
    ) {
      throw new Error(
        `lockfile_invalid: ${p.id}.notice_sha256 must be null or 64-char lowercase hex`,
      );
    }
    if (!Array.isArray(p.include_globs) || p.include_globs.length === 0) {
      throw new Error(
        `lockfile_invalid: ${p.id}.include_globs must be a non-empty array`,
      );
    }
    for (const g of p.include_globs) {
      if (typeof g !== "string" || !g.trim()) {
        throw new Error(
          `lockfile_invalid: ${p.id}.include_globs entries must be non-empty strings`,
        );
      }
    }
    if (!Array.isArray(p.exclude_globs)) {
      throw new Error(`lockfile_invalid: ${p.id}.exclude_globs must be an array`);
    }
    for (const g of p.exclude_globs) {
      if (typeof g !== "string" || !g.trim()) {
        throw new Error(
          `lockfile_invalid: ${p.id}.exclude_globs entries must be non-empty strings`,
        );
      }
    }
    if (!Array.isArray(p.strip_rules)) {
      throw new Error(`lockfile_invalid: ${p.id}.strip_rules must be an array`);
    }
    for (const rule of p.strip_rules) {
      if (typeof rule !== "string" || !ALLOWED_STRIP_RULES.has(rule)) {
        throw new Error(
          `lockfile_invalid: ${p.id}.strip_rules contains unknown rule "${String(rule)}"`,
        );
      }
    }
    // After the license-allowlist and rule checks, so those keep their messages.
    if (p.strip_rules.length > 0 && !STRIP_CAPABLE_LICENSES.has(p.license)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.strip_rules_unsupported_license: license "${p.license}" is not strip-capable`,
      );
    }
    if (p.entry_skill !== null) {
      if (typeof p.entry_skill !== "string" || !p.entry_skill.endsWith(".md")) {
        throw new Error(
          `lockfile_invalid: ${p.id}.entry_skill must be null or a safe relative .md path`,
        );
      }
      assertSafeTarPath(p.entry_skill);
    }
    if (typeof p.last_verified !== "string" || !isValidCalendarDate(p.last_verified)) {
      throw new Error(
        `lockfile_invalid: ${p.id}.last_verified must be a valid YYYY-MM-DD date`,
      );
    }
    if (p.scan_allowlist !== undefined) {
      if (!Array.isArray(p.scan_allowlist)) {
        throw new Error(
          `lockfile_invalid: ${p.id}.scan_allowlist must be an array if present`,
        );
      }
      const seenAllowTuples = new Set();
      for (const [aIdx, entry] of p.scan_allowlist.entries()) {
        const aLabel = `${p.id}.scan_allowlist[${aIdx}]`;
        if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
          throw new Error(`lockfile_invalid: ${aLabel} must be an object`);
        }
        assertNoUnknownKeys(entry, ALLOWLIST_ALLOWED_KEYS, aLabel);
        if (typeof entry.path !== "string" || !entry.path.endsWith(".md")) {
          throw new Error(`lockfile_invalid: ${aLabel}.path must be a safe .md path`);
        }
        assertSafeTarPath(entry.path);
        if (typeof entry.rule_id !== "string" || !ALLOWLIST_RULE_ID_RE.test(entry.rule_id)) {
          throw new Error(
            `lockfile_invalid: ${aLabel}.rule_id invalid: "${String(entry.rule_id)}"`,
          );
        }
        if (entry.rule_id === "check-failed") {
          throw new Error(
            `lockfile_invalid: ${aLabel}.rule_id "check-failed" cannot be allowlisted`,
          );
        }
        if (entry.rule_id.startsWith("tripwire:")) {
          if (!ALLOWED_TRIPWIRE_RULE_IDS.has(entry.rule_id)) {
            throw new Error(
              `lockfile_invalid: ${aLabel}.rule_id unknown tripwire "${entry.rule_id}"`,
            );
          }
          const stripRuleId = entry.rule_id.split(":")[1];
          if (!p.strip_rules.includes(stripRuleId)) {
            throw new Error(
              `lockfile_invalid: ${aLabel}.rule_id tripwire "${entry.rule_id}" requires "${stripRuleId}" in ${p.id}.strip_rules`,
            );
          }
        }
        if (
          typeof entry.line_sha256 !== "string" ||
          !HEX64_RE.test(entry.line_sha256)
        ) {
          throw new Error(
            `lockfile_invalid: ${aLabel}.line_sha256 must be 64-char lowercase hex`,
          );
        }
        if (typeof entry.reason !== "string" || !entry.reason.trim()) {
          throw new Error(
            `lockfile_invalid: ${aLabel}.reason must be a non-empty string`,
          );
        }
        if (
          entry.rule_id === "foreign_license_marker" &&
          !(
            FOREIGN_LICENSE_CLO_RE.test(entry.reason) &&
            FOREIGN_LICENSE_DATE_RE.test(entry.reason) &&
            FOREIGN_LICENSE_ADR_RE.test(entry.reason)
          )
        ) {
          throw new Error(
            `lockfile_invalid: ${aLabel}.reason for foreign_license_marker must cite a dated CLO ruling and ADR-347 amendment`,
          );
        }
        const tupleKey = allowKey(entry.path, entry.rule_id, entry.line_sha256);
        if (seenAllowTuples.has(tupleKey)) {
          throw new Error(
            `lockfile_invalid: ${p.id}.scan_allowlist duplicate entry (${entry.path}, ${entry.rule_id}, ${entry.line_sha256.slice(0, 12)})`,
          );
        }
        seenAllowTuples.add(tupleKey);
      }
    }
  }
  return lock;
}

export function loadLockfile(lockPath = DEFAULT_LOCK_PATH) {
  const raw = readFileSync(lockPath, "utf8");
  const parsed = JSON.parse(raw);
  return validateLockfile(parsed);
}

/**
 * Deterministic, linear-time segment glob matcher (no RegExp construction,
 * zero ReDoS risk). Supports `**` (zero or more path segments), `*` (within
 * one segment), and `?` (single non-slash char).
 */
function matchSegment(pattern, value) {
  let pi = 0;
  let vi = 0;
  let starIdx = -1;
  let matchIdx = 0;
  while (vi < value.length) {
    if (pi < pattern.length && (pattern[pi] === "?" || pattern[pi] === value[vi])) {
      pi++;
      vi++;
    } else if (pi < pattern.length && pattern[pi] === "*") {
      starIdx = pi;
      matchIdx = vi;
      pi++;
    } else if (starIdx !== -1) {
      pi = starIdx + 1;
      matchIdx++;
      vi = matchIdx;
    } else {
      return false;
    }
  }
  while (pi < pattern.length && pattern[pi] === "*") pi++;
  return pi === pattern.length;
}

export function matchGlob(relPath, glob) {
  const pathSegs = relPath.split("/");
  const globSegs = glob.split("/");
  const m = globSegs.length;
  const n = pathSegs.length;
  let prev = new Uint8Array(n + 1);
  prev[0] = 1;
  for (let i = 1; i <= m; i++) {
    const cur = new Uint8Array(n + 1);
    const gSeg = globSegs[i - 1];
    if (gSeg === "**") {
      cur[0] = prev[0];
      for (let j = 1; j <= n; j++) {
        cur[j] = prev[j] || cur[j - 1] ? 1 : 0;
      }
    } else {
      for (let j = 1; j <= n; j++) {
        if (prev[j - 1] && matchSegment(gSeg, pathSegs[j - 1])) {
          cur[j] = 1;
        }
      }
    }
    prev = cur;
  }
  return prev[n] === 1;
}

export function matchesGlobs(relPath, includeGlobs, excludeGlobs) {
  const included = includeGlobs.some((g) => matchGlob(relPath, g));
  if (!included) return false;
  if (excludeGlobs.some((g) => matchGlob(relPath, g))) return false;
  return true;
}

/**
 * True when `rel` is in a provider's tracked scope (`LICENSE`, `NOTICE`, or in-scope `.md`).
 *
 * @param {string} rel
 * @param {{ include_globs: string[], exclude_globs: string[] }} provider
 * @returns {boolean}
 */
export function isProviderKeptPath(rel, provider) {
  return (
    rel === "LICENSE" ||
    rel === "NOTICE" ||
    (rel.endsWith(".md") && matchesGlobs(rel, provider.include_globs, provider.exclude_globs))
  );
}

/**
 * Verify `LICENSE` and `NOTICE` presence/absence and SHA-256 against a provider lock entry.
 *
 * @param {Map<string, Buffer>} entries
 * @param {{ id: string, license_sha256: string, notice_sha256: string | null }} provider
 * @returns {{ ok: true, licenseSha: string, noticeSha: string | null } | { ok: false, hydrateError: string, updateReason: string, oldSha?: string | null, newSha?: string | null }}
 */
export function verifyArchiveLicenseAndNotice(entries, provider) {
  const licenseBuf = entries.get("LICENSE");
  if (!licenseBuf) {
    return {
      ok: false,
      hydrateError: `license_missing: upstream archive for ${provider.id} lacks LICENSE`,
      updateReason: "license_missing",
    };
  }
  const licenseSha = sha256Hex(licenseBuf);
  if (licenseSha !== provider.license_sha256) {
    return {
      ok: false,
      hydrateError: `license_sha_mismatch: expected ${provider.license_sha256}, got ${licenseSha}`,
      updateReason: "license_changed",
      oldSha: provider.license_sha256,
      newSha: licenseSha,
    };
  }
  const noticeBuf = entries.get("NOTICE") ?? null;
  const noticeSha = noticeBuf ? sha256Hex(noticeBuf) : null;
  if (provider.notice_sha256 !== null) {
    if (!noticeBuf) {
      return {
        ok: false,
        hydrateError: `notice_missing: upstream archive for ${provider.id} lacks NOTICE`,
        updateReason: "notice_removed",
        oldSha: provider.notice_sha256,
        newSha: null,
      };
    }
    if (noticeSha !== provider.notice_sha256) {
      return {
        ok: false,
        hydrateError: `notice_sha_mismatch: expected ${provider.notice_sha256}, got ${noticeSha}`,
        updateReason: "notice_changed",
        oldSha: provider.notice_sha256,
        newSha: noticeSha,
      };
    }
  } else if (noticeBuf) {
    return {
      ok: false,
      hydrateError: `notice_unpinned: upstream archive for ${provider.id} contains NOTICE but notice_sha256 is null`,
      updateReason: "notice_added",
      oldSha: null,
      newSha: noticeSha,
    };
  }
  return { ok: true, licenseBuf, noticeBuf, licenseSha, noticeSha };
}

function readTarString(buf, start, len) {
  const slice = buf.subarray(start, start + len);
  const nul = slice.indexOf(0);
  return (nul === -1 ? slice : slice.subarray(0, nul)).toString("utf8");
}

/**
 * Characters `JSON.stringify` leaves raw that can split, forge or visually reorder a log line: DEL, C1
 * (NEL included), LINE/PARAGRAPH SEPARATOR, bidi embeddings, overrides, isolates and marks (U+061C,
 * U+200E/U+200F), and zero-width and invisible format characters. A superset of what `assertSafeTarPath`
 * rejects, so every rejected character is escaped in its own message.
 */
const TAR_NAME_ESCAPE_RE = /[\u007f-\u009f\u061c\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060-\u2064\u2066-\u2069\ufeff]/g;

/**
 * Quote an untrusted tar member name (or field) for an error message: `JSON.stringify` escapes C0
 * controls, quotes and backslashes, and `TAR_NAME_ESCAPE_RE` escapes the rest as `\uXXXX`.
 *
 * @param {string} name
 * @returns {string}
 */
function quoteTarName(name) {
  return JSON.stringify(name).replace(
    TAR_NAME_ESCAPE_RE,
    (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`,
  );
}

/**
 * Decode a member path's bytes, failing `non_utf8_path` when they do not
 * round-trip UTF-8: lossy decoding would turn distinct byte names into the
 * same U+FFFD name.
 *
 * @param {Buffer} bytes
 * @returns {string}
 */
function decodeTarPath(bytes) {
  const text = bytes.toString("utf8");
  if (!Buffer.from(text, "utf8").equals(bytes)) {
    throw new Error(`non_utf8_path: ${quoteTarName(text)}`);
  }
  return text;
}

/** A NUL-terminated path field of a tar header, decoded strictly (`decodeTarPath`). */
function readTarPath(buf, start, len) {
  const slice = buf.subarray(start, start + len);
  const nul = slice.indexOf(0);
  return decodeTarPath(nul === -1 ? slice : slice.subarray(0, nul));
}

/**
 * Parse POSIX PAX extended header records using raw UTF-8 byte offsets into a
 * null-prototype object.
 */
function parsePaxHeaders(buf) {
  const out = Object.create(null);
  let idx = 0;
  while (idx < buf.length) {
    const sp = buf.indexOf(0x20, idx);
    if (sp === -1) break;
    const lenStr = buf.subarray(idx, sp).toString("ascii");
    const recLen = Number.parseInt(lenStr, 10);
    if (!Number.isFinite(recLen) || recLen <= sp - idx + 1 || idx + recLen > buf.length) {
      break;
    }
    let recEnd = idx + recLen;
    if (recEnd > sp + 1 && buf[recEnd - 1] === 0x0a) recEnd -= 1;
    const raw = buf.subarray(sp + 1, recEnd);
    const eq = raw.indexOf(0x3d);
    if (eq !== -1) {
      const key = raw.subarray(0, eq).toString("utf8");
      if (key === "path" || key === "linkpath") {
        out[key] = decodeTarPath(raw.subarray(eq + 1));
      } else if (key === "size") {
        out[key] = raw.subarray(eq + 1).toString("utf8");
      }
    }
    idx += recLen;
  }
  return out;
}

function assertSafeTarPath(rawName) {
  if (!rawName || typeof rawName !== "string") {
    throw new Error("tar_unsafe_path: empty entry name");
  }
  // Every branch quotes the name with quoteTarName, which escapes every character this function rejects.
  const quoted = quoteTarName(rawName);
  if (rawName.includes("\0") || rawName.includes("\\") || rawName.includes(":")) {
    throw new Error(`tar_unsafe_path: disallowed character in ${quoted}`);
  }
  for (let i = 0; i < rawName.length; i++) {
    const code = rawName.charCodeAt(i);
    // NEL, LINE SEPARATOR and PARAGRAPH SEPARATOR break a line in some readers of report and log output.
    if (code === 0x85 || code === 0x2028 || code === 0x2029) {
      throw new Error(`tar_unsafe_path: line break character in ${quoted}`);
    }
    // C0 and C1 controls and DEL.
    if (code < 0x20 || (code >= 0x7f && code <= 0x9f)) {
      throw new Error(`tar_unsafe_path: control character in ${quoted}`);
    }
    // Bidi embeddings, overrides and isolates, which can make a name display as another.
    if ((code >= 0x202a && code <= 0x202e) || (code >= 0x2066 && code <= 0x2069)) {
      throw new Error(`tar_unsafe_path: bidi control in ${quoted}`);
    }
  }
  if (rawName.startsWith("/") || isAbsolute(rawName)) {
    throw new Error(`tar_unsafe_path: absolute path ${quoted}`);
  }
  const parts = rawName.split("/");
  for (const part of parts) {
    if (part === "" || part === "." || part === "..") {
      throw new Error(`tar_unsafe_path: non-canonical segment in ${quoted}`);
    }
  }
}

/**
 * Pure-JS tar.gz parser supporting ustar, PAX (`x`/`g`), and GNU LongName (`L`).
 * Rejects symlinks, hardlinks, FIFOs, devices, traversal (`..`), absolute paths,
 * archives exceeding size/entry bounds, a member path whose bytes are not
 * UTF-8 (`non_utf8_path`), and two members with the same rel
 * (`tar_duplicate_entry`).
 *
 * When `shouldKeep(rel)` is provided, ALL entries are still validated for path &
 * typeflag safety, while only matching entries are copied into the returned Map.
 */
export function parseTarGz(gzBuffer, opts = {}) {
  const { shouldKeep = null, pathsOnly = false } = opts;
  let tar;
  try {
    tar = gunzipSync(gzBuffer, { maxOutputLength: MAX_GUNZIP_BYTES });
  } catch (err) {
    throw new Error(`tar_gunzip_failed: ${err.message}`);
  }
  const files = new Map();
  // Every member rel, kept or not: a second member with the same rel would
  // silently replace the first.
  const seenRels = new Set();
  let offset = 0;
  let paxGlobal = Object.create(null);
  let paxNext = null;
  let gnuLongName = null;
  let entryCount = 0;

  while (offset + 512 <= tar.length) {
    const header = tar.subarray(offset, offset + 512);
    let allZero = true;
    for (let i = 0; i < 512; i++) {
      if (header[i] !== 0) {
        allZero = false;
        break;
      }
    }
    if (allZero) break;

    entryCount += 1;
    if (entryCount > MAX_TAR_ENTRIES) {
      throw new Error(`tar_entry_limit: exceeded ${MAX_TAR_ENTRIES} entries`);
    }

    const nameField = readTarPath(header, 0, 100);
    const sizeField = readTarString(header, 124, 12).trim();
    const typeFlag = header[156] === 0 ? "0" : String.fromCharCode(header[156]);
    const prefixField = readTarPath(header, 345, 155);

    let size = 0;
    if (sizeField) {
      if (!OCTAL_RE.test(sizeField)) {
        throw new Error(`tar_invalid_size: ${quoteTarName(sizeField)} for ${quoteTarName(nameField)}`);
      }
      size = Number.parseInt(sizeField, 8);
    }
    if (!Number.isFinite(size) || size < 0) {
      throw new Error(`tar_invalid_size: ${quoteTarName(sizeField)} for ${quoteTarName(nameField)}`);
    }

    const dataStart = offset + 512;
    const dataEnd = dataStart + size;
    if (dataEnd > tar.length) {
      throw new Error(`tar_truncated: entry ${quoteTarName(nameField)} exceeds archive size`);
    }
    const data = tar.subarray(dataStart, dataEnd);
    const paddedBlocks = Math.ceil(size / 512) * 512;
    offset = dataStart + paddedBlocks;

    if (typeFlag === "g") {
      const nextGlobal = parsePaxHeaders(data);
      for (const k of ["path", "linkpath", "size"]) {
        if (nextGlobal[k] !== undefined) paxGlobal[k] = nextGlobal[k];
      }
      continue;
    }
    if (typeFlag === "x") {
      paxNext = parsePaxHeaders(data);
      continue;
    }
    if (typeFlag === "L") {
      const nul = data.indexOf(0);
      gnuLongName = decodeTarPath(nul === -1 ? data : data.subarray(0, nul));
      continue;
    }

    let fullName = prefixField ? `${prefixField}/${nameField}` : nameField;
    if (gnuLongName !== null) {
      fullName = gnuLongName;
      gnuLongName = null;
    }
    if (paxNext && paxNext.path) {
      fullName = paxNext.path;
    } else if (paxGlobal.path) {
      fullName = paxGlobal.path;
    }
    paxNext = null;

    if (typeFlag === "5") {
      const trimmedDir = fullName.replace(/\/+$/, "");
      if (trimmedDir) assertSafeTarPath(trimmedDir);
      continue;
    }

    if (typeFlag !== "0" && typeFlag !== "\0") {
      throw new Error(
        `tar_unsafe_entry: disallowed typeflag ${quoteTarName(typeFlag)} for ${quoteTarName(fullName)} (symlinks/hardlinks/special files rejected)`,
      );
    }

    assertSafeTarPath(fullName);

    const slash = fullName.indexOf("/");
    const rel = slash === -1 ? fullName : fullName.slice(slash + 1);
    if (!rel) continue;
    assertSafeTarPath(rel);
    if (seenRels.has(rel)) throw new Error(`tar_duplicate_entry: ${rel}`);
    seenRels.add(rel);

    if (shouldKeep && !shouldKeep(rel)) continue;
    files.set(rel, pathsOnly ? null : Buffer.from(data));
  }

  return files;
}

export function buildArchiveUrl(repo, commitSha) {
  return `https://github.com/${repo}/archive/${commitSha}.tar.gz`;
}

function assertAllowedDownloadUrl(rawUrl) {
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new Error(`host_denied: malformed URL "${rawUrl}"`);
  }
  if (parsed.protocol !== "https:") {
    throw new Error(`host_denied: non-HTTPS URL "${rawUrl}"`);
  }
  if (parsed.port !== "" && parsed.port !== "443") {
    throw new Error(`host_denied: non-443 port in URL "${rawUrl}"`);
  }
  if (parsed.username !== "" || parsed.password !== "") {
    throw new Error(`host_denied: userinfo disallowed in URL "${rawUrl}"`);
  }
  if (!ALLOWED_DOWNLOAD_HOSTS.has(parsed.hostname.toLowerCase())) {
    throw new Error(
      `host_denied: host "${parsed.hostname}" not in allowlist [${[...ALLOWED_DOWNLOAD_HOSTS].join(", ")}]`,
    );
  }
  return parsed.href;
}

async function readBoundedResponseBuffer(res, maxBytes) {
  const contentLength = Number.parseInt(res.headers.get("content-length") || "", 10);
  if (Number.isFinite(contentLength) && contentLength > maxBytes) {
    await res.body?.cancel().catch(() => {});
    throw new Error(`download_too_large: Content-Length ${contentLength} exceeds ${maxBytes}`);
  }
  if (!res.body || typeof res.body.getReader !== "function") {
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > maxBytes) {
      throw new Error(`download_too_large: response ${buf.length} exceeds ${maxBytes}`);
    }
    return buf;
  }
  const reader = res.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        throw new Error(`download_too_large: stream exceeded ${maxBytes} bytes`);
      }
      chunks.push(Buffer.from(value));
    }
  } finally {
    reader.releaseLock();
  }
  return Buffer.concat(chunks, total);
}

/**
 * Download an HTTPS tarball with manual redirect host-allowlist validation,
 * bounded retries on 429/5xx/network errors, streaming size cap, end-to-end
 * timeout across body read, and mandatory SHA-256 verification.
 */
export async function downloadTarball(url, expectedSha256, opts = {}) {
  const {
    fetchImpl = globalThis.fetch,
    maxRedirects = 5,
    retries = 5,
    timeoutMs = 45_000,
    maxBytes = MAX_TARBALL_BYTES,
  } = opts;

  let lastErr;
  for (let attempt = 0; attempt < retries; attempt++) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      let currentUrl = assertAllowedDownloadUrl(url);
      let res;
      let redirects = 0;
      while (true) {
        res = await fetchImpl(currentUrl, {
          method: "GET",
          redirect: "manual",
          credentials: "omit",
          signal: controller.signal,
          headers: { "user-agent": "soleur-provider-sync/1.0" },
        });
        if (res.status >= 300 && res.status < 400 && res.headers.get("location")) {
          await res.body?.cancel().catch(() => {});
          redirects += 1;
          if (redirects > maxRedirects) {
            throw new Error(`too_many_redirects: exceeded ${maxRedirects}`);
          }
          const next = new URL(res.headers.get("location"), currentUrl).href;
          currentUrl = assertAllowedDownloadUrl(next);
          continue;
        }
        break;
      }

      if (res.status === 429 || (res.status >= 500 && res.status < 600)) {
        await res.body?.cancel().catch(() => {});
        throw new Error(`transient_http_${res.status}: ${currentUrl}`);
      }
      if (!res.ok) {
        await res.body?.cancel().catch(() => {});
        throw new Error(`http_fatal_${res.status}: ${currentUrl}`);
      }

      const buf = await readBoundedResponseBuffer(res, maxBytes);
      const actualSha = sha256Hex(buf);
      if (expectedSha256 && actualSha !== expectedSha256) {
        throw new Error(
          `sha_mismatch: expected ${expectedSha256}, got ${actualSha} for ${url}`,
        );
      }
      return { buffer: buf, sha256: actualSha };
    } catch (err) {
      const msg = err && err.message ? err.message : String(err);
      const causeCode = err?.cause?.code ? ` (${err.cause.code})` : "";
      lastErr = new Error(`${msg}${causeCode}`);
      if (
        msg.startsWith("host_denied:") ||
        msg.startsWith("sha_mismatch:") ||
        msg.startsWith("http_fatal_") ||
        msg.startsWith("too_many_redirects:") ||
        msg.startsWith("download_too_large:")
      ) {
        throw lastErr;
      }
      if (attempt + 1 < retries) {
        const baseDelay = Math.min(8000, 1000 * 2 ** attempt);
        const jitter = Math.floor(Math.random() * 250);
        await new Promise((r) => setTimeout(r, baseDelay + jitter));
      }
    } finally {
      clearTimeout(timer);
    }
  }
  throw lastErr;
}

const BOM = "\uFEFF";
/**
 * A frontmatter block. Its first line opens it: `---`, then optional
 * non-newline whitespace and at most one word that starts with a letter
 * (`--- `, `---yaml`, `---\v`). A dash run (`----`, a markdown rule) is not an
 * opener. Such a block is examined when it closes and fails "frontmatter does
 * not parse" when it does not. Any other first line that starts `---` (`---1`,
 * `---.`, `--- yaml x`, `----yaml`) fails "frontmatter does not parse" too.
 */
const FRONTMATTER_RE = /^---[^\S\n]*(?:[A-Za-z][\w-]*[^\S\n]*)?\n(?:[\s\S]*?\r?\n)?---(?:\r?\n|$)/;
/** A carriage return not followed by a line feed: hides a key from per-line checks. */
const BARE_CR_RE = /\r(?!\n)/;
/** Line 1 starts `---` and carries a bare carriage return, which would hide the block. */
const OPENER_BARE_CR_RE = /^---[^\n]*\r(?!\n)/;
/** A first line that is only a dash run of four or more (a markdown rule), not an opener. */
const DASH_RUN_RE = /^-{4,}[^\S\n]*\r?$/;

/**
 * `foreign_license_marker` prose arm (CLO M4(b), ADR-347 Amendment 2026-12-13
 * (3)): a Business Source License marker, tested per line after NFKC
 * normalisation, so full-width letters fold; the separator class also takes the
 * Unicode hyphens U+2010-U+2015 (NFKC keeps U+2011 as U+2010, not `-`).
 */
export const FOREIGN_LICENSE_PROSE_RE =
  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+Licen[cs]e/i;
/** Any `SPDX-License-Identifier:` occurrence; the value is then parsed strictly. */
const SPDX_KEY_RE = /SPDX-License-Identifier\s*:/i;
/** Every `SPDX-License-Identifier:` key on a line (counted; `match` resets `lastIndex`). */
const SPDX_KEY_ALL_RE = /SPDX-License-Identifier\s*:/gi;
/**
 * A strictly parseable SPDX line: one bare identifier, optionally quoted, then
 * at most a `#` comment, `*\/` or `-->` before the end of the line. Anything
 * else (an expression, a second identifier) does not parse and counts as foreign,
 * and so does a line carrying more than one `SPDX-License-Identifier` key.
 */
export const SPDX_LICENSE_LINE_RE =
  /SPDX-License-Identifier[ \t]*:[ \t]*["']?([A-Za-z0-9.+-]+)["']?[ \t]*(?:(?:\*\/|-->)[ \t]*|#[^\r\n]*)?\r?$/i;
/** Any YAML frontmatter line whose key is `license` (including flow-mapping, explicit `?`, sequence, tagged/anchored, or quoted forms). */
const FRONTMATTER_LICENSE_KEY_RE =
  /^[ \t]*(?:-[ \t]+)*(?:["']?licen[cs]e["']?[ \t]*:|(?:\?[ \t]+|![^\s]+[ \t]+|&[^\s]+[ \t]+)+["']?licen[cs]e["']?(?:[ \t]*:|[ \t]*(?:#[^\r\n]*)?\r?$))|[{,][ \t]*["']?licen[cs]e["']?[ \t]*:/i;
/** A license token anywhere in a frontmatter line (`license`, `licence`, `licensing`, ...). */
const LICENSE_TOKEN_RE = /licen[cs]/i;
/**
 * An escaped line break in a double-quoted scalar: a backslash, a line break
 * (LF, CRLF, NEL, U+2028 or U+2029), then the next line's indent. YAML joins
 * the two lines with nothing between them, so a key can be split this way.
 */
const ESCAPED_LINE_BREAK_RE = /\\(?:\r?\n|\x85|\u2028|\u2029)[ \t]*/g;
/** A YAML line break other than LF/CRLF; any in a frontmatter block fails "frontmatter does not parse". */
const YAML_EXTRA_LINE_BREAK_RE = /[\x85\u2028\u2029]/;
/** A YAML double-quoted hex escape (`\x73`, `\u0073`, `\U00000073`), decoded before the token test. */
const YAML_HEX_ESCAPE_RE = /\\x([0-9A-Fa-f]{2})|\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})/g;

/**
 * True when a frontmatter line holds a license token as written or once its
 * YAML hex escapes are decoded, so `"licen\x73e"` counts.
 *
 * @param {string} line
 * @returns {boolean}
 */
function hasLicenseToken(line) {
  return LICENSE_TOKEN_RE.test(line) || LICENSE_TOKEN_RE.test(decodeHexEscapes(line));
}

/** Decode YAML hex escapes (`YAML_HEX_ESCAPE_RE`); an escape past U+10FFFF stays as written. */
function decodeHexEscapes(text) {
  return text.replace(YAML_HEX_ESCAPE_RE, (esc, x, u, U) => {
    const cp = Number.parseInt(x ?? u ?? U, 16);
    return cp <= 0x10ffff ? String.fromCodePoint(cp) : esc;
  });
}

/**
 * Number of license tokens in frontmatter text once every escaped line break
 * is removed (repeatedly, so a removal that forms a new one is caught too)
 * and its hex escapes are decoded. Over-joining an escaped backslash only
 * fails closed.
 *
 * @param {string} text
 * @returns {number}
 */
function normalisedTokenCount(text) {
  let joined = text;
  for (let prev = ""; prev !== joined; ) {
    prev = joined;
    joined = joined.replace(ESCAPED_LINE_BREAK_RE, "");
  }
  return (decodeHexEscapes(joined).match(/licen[cs]/gi) ?? []).length;
}
/**
 * The one frontmatter line allowed to carry a license token: the key
 * `license:` at column 0, then one SPDX identifier, bare or in matching single
 * or double quotes, then only spaces or tabs (and the `\r` of a CRLF line).
 */
export const FRONTMATTER_CANONICAL_LICENSE_RE = /^license:[ \t]*(["']?)([A-Za-z0-9.+-]+)\1[ \t]*\r?$/;
/** An indented line (whitespace, then a non-space character): it would continue the value above it. */
const INDENTED_LINE_RE = /^[ \t]+\S/;
/** A line with nothing but whitespace. */
const BLANK_LINE_RE = /^[ \t]*\r?$/;
/** The reason for a frontmatter line that carries a license token in any other form. */
export const LICENSE_TOKEN_DETAIL = 'license token outside a canonical "license: <SPDX>" line';

/**
 * Check one frontmatter block's lines against the canonical-line rule (ADR-347
 * Amendment (3) item 2). A NEL, U+2028 or U+2029 anywhere in the block fails
 * "frontmatter does not parse" (YAML reads each as a line break). Every line
 * whose text holds a license token (`hasLicenseToken`, so `licence`,
 * `licensing`, an escaped key such as `"licen\x73e"` and an SPDX comment all
 * count) must be a canonical line (`FRONTMATTER_CANONICAL_LICENSE_RE`) naming
 * the pack's own license; the next non-blank line of the block must not be
 * indented, which would continue the value; and there is at most one such
 * line. Then the whole block is normalised (`normalisedTokenCount`: escaped
 * line breaks removed, hex escapes decoded): if it holds more tokens than the
 * canonical lines do, a key was split across lines, and the line where the
 * extra token completes is foreign. Anything else is foreign. A prose
 * mention of "license" or "licensing" in frontmatter is therefore foreign too,
 * on purpose: at every pin, every frontmatter line holding the token is a
 * canonical line, and a stateful YAML-subset tracker reopened the class in
 * each of three review rounds.
 *
 * @param {string[]} lines the whole file's lines
 * @param {number} from index of the first line inside the block
 * @param {number} to index of the closing delimiter (exclusive)
 * @param {string} license SPDX id of the pack
 * @returns {{ line: number, detail: string } | null} 1-based line and reason
 */
function findAllForeignFrontmatterLicenses(lines, from, to, license) {
  const hits = [];
  for (let i = from; i < to; i++) {
    if (YAML_EXTRA_LINE_BREAK_RE.test(lines[i])) {
      hits.push({ line: i + 1, detail: "frontmatter does not parse", allowlistable: false });
      return hits;
    }
  }
  let seen = false;
  // Tokens accounted for on individual lines (canonical or already-reported per-line),
  // tracked per prefix so the post-loop check fires strictly on cross-line split tokens.
  const accountedTokens = [];
  let accounted = 0;
  for (let i = from; i < to; i++) {
    const line = lines[i];
    if (!hasLicenseToken(line)) {
      accountedTokens.push(accounted);
      continue;
    }
    const normTokens = normalisedTokenCount(line);
    const m = line.match(FRONTMATTER_CANONICAL_LICENSE_RE);
    if (!m) {
      const rawTokens = (line.match(/licen[cs]/gi) ?? []).length;
      const hasEscapedToken = normTokens > rawTokens || !LICENSE_TOKEN_RE.test(line);
      // CLO Condition F1: any non-canonical YAML `license:` declaration key
      // (compound expressions, inline comments, indented/quoted/block-scalar forms)
      // is strictly non-allowlistable; only non-`license:` prose keys may be cleared.
      const isLicenseKeyLine = FRONTMATTER_LICENSE_KEY_RE.test(line);
      hits.push({
        line: i + 1,
        detail: LICENSE_TOKEN_DETAIL,
        allowlistable: !hasEscapedToken && !isLicenseKeyLine,
      });
      accounted += normTokens;
      accountedTokens.push(accounted);
      continue;
    }
    if (m[2] !== license) {
      hits.push({
        line: i + 1,
        detail: `frontmatter license value is not ${license}`,
        allowlistable: false,
      });
      accounted += normTokens;
      accountedTokens.push(accounted);
      continue;
    }
    if (seen) {
      hits.push({
        line: i + 1,
        detail: "frontmatter license key appears more than once",
        allowlistable: false,
      });
      accounted += normTokens;
      accountedTokens.push(accounted);
      continue;
    }
    seen = true;
    let next = i + 1;
    while (next < to && BLANK_LINE_RE.test(lines[next])) next++;
    if (next < to && INDENTED_LINE_RE.test(lines[next])) {
      hits.push({
        line: next + 1,
        detail: "frontmatter license value continues on the next line",
        allowlistable: false,
      });
    }
    accounted += normTokens;
    accountedTokens.push(accounted);
  }
  const totalNorm = normalisedTokenCount(lines.slice(from, to).join("\n"));
  if (totalNorm > accounted) {
    // Binary-search each line where the monotonic cross-line extra token count
    // steps up (O(K * log(M) * L) even on adversarial multi-line escape chains).
    const totalExtra = totalNorm - accounted;
    const extraAt = (idx) =>
      normalisedTokenCount(lines.slice(from, idx + 1).join("\n")) - accountedTokens[idx - from];
    let searchLo = from;
    let extraSeen = 0;
    while (extraSeen < totalExtra && searchLo < to) {
      let lo = searchLo;
      let hi = to - 1;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (extraAt(mid) > extraSeen) hi = mid;
        else lo = mid + 1;
      }
      hits.push({ line: lo + 1, detail: LICENSE_TOKEN_DETAIL, allowlistable: false });
      extraSeen = extraAt(lo);
      searchLo = lo + 1;
    }
  }
  return hits;
}

/**
 * Find ALL foreign license markers in a hydrated markdown file, tagging each
 * with `allowlistable` per CLO Condition F1 (ADR-347 Amendment 2026-12-14 (5)).
 * Structural/declaration/escaped/split-key frontmatter failures always carry
 * `allowlistable: false` and can never be exempted by `scan_allowlist`.
 *
 * @param {string} text file content
 * @param {string} license SPDX id of the pack
 * @returns {Array<{ line: number, detail: string, allowlistable: boolean }>}
 */
export function findAllForeignLicenseMarkers(text, license) {
  const body = text.startsWith(BOM) ? text.slice(BOM.length) : text;
  const lines = body.split("\n");
  if (OPENER_BARE_CR_RE.test(body)) {
    return [{ line: 1, detail: "frontmatter does not parse", allowlistable: false }];
  }
  const fmMatch = body.match(FRONTMATTER_RE);
  let fmLines = 0;
  if (fmMatch) {
    if (BARE_CR_RE.test(fmMatch[0])) {
      return [{ line: 1, detail: "frontmatter does not parse", allowlistable: false }];
    }
    fmLines = fmMatch[0].split("\n").length - (fmMatch[0].endsWith("\n") ? 1 : 0);
  } else if (lines[0].startsWith("---") && !DASH_RUN_RE.test(lines[0])) {
    return [{ line: 1, detail: "frontmatter does not parse", allowlistable: false }];
  }
  const hits = [];
  if (fmLines > 2) {
    hits.push(...findAllForeignFrontmatterLicenses(lines, 1, fmLines - 1, license));
  }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (SPDX_KEY_RE.test(line)) {
      const m = line.match(SPDX_LICENSE_LINE_RE);
      if (!m || m[1] !== license || line.match(SPDX_KEY_ALL_RE).length > 1) {
        hits.push({
          line: i + 1,
          detail: `SPDX-License-Identifier value is not ${license}`,
          allowlistable: true,
        });
      }
    }
    if (FOREIGN_LICENSE_PROSE_RE.test(line.normalize("NFKC"))) {
      hits.push({
        line: i + 1,
        detail: "Business Source License marker",
        allowlistable: true,
      });
    }
  }
  return hits;
}

/**
 * Find the first foreign license marker in a hydrated markdown file (backward-
 * compatible projection over `findAllForeignLicenseMarkers`).
 *
 * @param {string} text file content
 * @param {string} license SPDX id of the pack
 * @returns {{ line: number, detail: string } | null} 1-based line and reason
 */
export function findForeignLicenseMarker(text, license) {
  const hits = findAllForeignLicenseMarkers(text, license);
  return hits.length > 0 ? { line: hits[0].line, detail: hits[0].detail } : null;
}

/**
 * Insert a modification header right after any BOM and frontmatter; a no-op
 * when the content already carries that header.
 *
 * @param {string} content
 * @param {string} header the license-specific header from `modHeaderFor`
 * @returns {string}
 */
function insertModHeader(content, header) {
  if (content.includes(header)) return content;
  // A leading BOM stays first, so frontmatter after it is still recognised.
  const bom = content.startsWith(BOM) ? BOM : "";
  const body = content.slice(bom.length);
  const fmMatch = body.match(FRONTMATTER_RE);
  if (fmMatch) {
    const fm = fmMatch[0];
    const rest = body.slice(fm.length);
    const sepNl = fm.endsWith("\n") ? "" : "\n";
    return `${bom}${fm}${sepNl}${header}\n\n${rest.replace(/^\r?\n+/, "")}`;
  }
  return `${bom}${header}\n\n${body}`;
}

/**
 * Fence-aware removal of upstream feedback-filing sections and feedback table
 * rows. Never mutates files that contain no feedback directives (so clean files
 * do not receive spurious Apache-2.0 §4(b) modification headers).
 */
function stripCloudflareFeedbackSections(content) {
  const lines = content.split("\n");
  const out = [];
  let inFence = false;
  let fenceChar = "";
  let fenceLen = 0;
  let skippingLevel = 0;
  let changed = false;

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const trimmed = line.trimStart();

    // Track fenced code blocks so `# comments` inside fences never terminate a section.
    const fenceMatch = trimmed.match(/^(`{3,}|~{3,})/);
    if (fenceMatch) {
      const marker = fenceMatch[1];
      if (!inFence) {
        inFence = true;
        fenceChar = marker[0];
        fenceLen = marker.length;
      } else if (marker[0] === fenceChar && marker.length >= fenceLen && trimmed.slice(marker.length).trim() === "") {
        inFence = false;
      }
      if (skippingLevel > 0) {
        changed = true;
        continue;
      }
      out.push(line);
      continue;
    }

    if (!inFence) {
      const headingMatch = line.match(/^(#{1,6})\s+(.*)$/);
      if (headingMatch) {
        const level = headingMatch[1].length;
        const title = headingMatch[2];
        if (skippingLevel > 0 && level <= skippingLevel) {
          skippingLevel = 0;
        }
        if (
          skippingLevel === 0 &&
          level >= 2 &&
          /^(?:Cloudflare product|Skill) feedback\b/i.test(title.trim())
        ) {
          skippingLevel = level;
          changed = true;
          continue;
        }
      }
    }

    if (skippingLevel > 0) {
      changed = true;
      continue;
    }

    if (
      /\breferences\/skill-feedback\.md\b/i.test(line) ||
      /github\.com\/[^/\s]+\/[^/\s]+\/issues\/new\?template=agent-feedback/i.test(line)
    ) {
      changed = true;
      continue;
    }

    out.push(line);
  }

  if (!changed) return { content, modified: false };
  const cleaned = out.join("\n").replace(/\n{3,}/g, "\n\n").replace(/\s+$/, "\n");
  return { content: cleaned, modified: true };
}

// Linear-time openers: `[\s\S]*` always reaches `$` (`.` stops at a mid-line
// CR, U+2028 or U+2029, and a whitespace run before it then backtracked
// quadratically). Titles are trimmed by hand, never by a trailing-space regex.
const ATX_OPEN_RE = /^ {0,3}(#{1,6})(?:[ \t]([\s\S]*))?$/;
const FENCE_OPEN_RE = /^ {0,3}(`{3,}|~{3,})([\s\S]*)$/;

/**
 * Parse a CR-stripped line as a CommonMark ATX heading, or return null. The
 * title drops surrounding spaces/tabs and an optional closing `#` sequence that
 * is preceded by a space or tab (or is the whole title).
 *
 * @param {string} line
 * @returns {{ level: number, title: string } | null}
 */
function parseAtxHeading(line) {
  const m = line.match(ATX_OPEN_RE);
  if (!m) return null;
  let title = m[2] ?? "";
  let start = 0;
  while (start < title.length && (title[start] === " " || title[start] === "\t")) start++;
  title = title.slice(start);
  let end = title.length;
  while (end > 0 && (title[end - 1] === " " || title[end - 1] === "\t")) end--;
  let hashStart = end;
  while (hashStart > 0 && title[hashStart - 1] === "#") hashStart--;
  if (hashStart < end && (hashStart === 0 || title[hashStart - 1] === " " || title[hashStart - 1] === "\t")) {
    end = hashStart;
    while (end > 0 && (title[end - 1] === " " || title[end - 1] === "\t")) end--;
  }
  title = title.slice(0, end);
  return { level: m[1].length, title };
}

/**
 * Remove every ATX heading section (levels 1-6) whose title matches `titleRe`,
 * from the heading through the line before the next heading of the same or a
 * higher level (or EOF). Lexes CommonMark fences (0-3 space indent, 3+ backticks
 * or tildes, a backtick info string may not contain a backtick, the closer uses
 * the same character, is at least as long and carries no info string, an
 * unclosed fence runs to EOF) and keeps tracking them inside a dropped section.
 * A leading BOM and frontmatter are copied verbatim and never lexed. Lines are lexed with a
 * trailing CR removed but emitted raw, so CRLF files keep their bytes.
 *
 * Setext headings (`Title\n---`) are neither stripped nor treated as section
 * terminators; REPORTING_HEADING_TRIPWIRE_RE (fence-blind) is the verifier's
 * backstop for those and for the other forms it lists.
 *
 * No byte normalisation: every byte outside a removed section is preserved; a
 * section running to EOF keeps the line break that ended the line before its
 * heading when the input ended with a line break. `modified` reports whether a
 * section matched.
 *
 * @param {string} content
 * @param {RegExp} titleRe exact title matcher (must not carry the g or y flag)
 * @returns {{ content: string, modified: boolean }}
 * @throws {TypeError} when titleRe carries the g or y flag
 */
export function stripHeadingSections(content, titleRe) {
  if (titleRe.global || titleRe.sticky) {
    throw new TypeError("stripHeadingSections: titleRe must not carry the g or y flag");
  }
  const bom = content.startsWith(BOM) ? BOM : "";
  const fmMatch = content.slice(bom.length).match(FRONTMATTER_RE);
  const fm = bom + (fmMatch ? fmMatch[0] : "");
  const lines = content.slice(fm.length).split("\n");
  const out = [];
  let fenceChar = "";
  let fenceLen = 0;
  let skippingLevel = 0;
  let matched = false;
  let droppedLast = false;

  for (const raw of lines) {
    const line = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
    let keep = true;

    if (fenceChar) {
      const close = line.match(FENCE_OPEN_RE);
      if (close && close[1][0] === fenceChar && close[1].length >= fenceLen && /^[ \t]*$/.test(close[2])) {
        fenceChar = "";
        fenceLen = 0;
      }
      keep = skippingLevel === 0;
    } else {
      const open = line.match(FENCE_OPEN_RE);
      if (open && !(open[1][0] === "`" && open[2].includes("`"))) {
        fenceChar = open[1][0];
        fenceLen = open[1].length;
        keep = skippingLevel === 0;
      } else {
        const heading = parseAtxHeading(line);
        if (heading) {
          const level = heading.level;
          if (skippingLevel > 0 && level <= skippingLevel) skippingLevel = 0;
          if (skippingLevel === 0 && titleRe.test(heading.title)) {
            skippingLevel = level;
            matched = true;
          }
        }
        keep = skippingLevel === 0;
      }
    }

    if (keep) out.push(raw);
    droppedLast = !keep;
  }

  if (!matched) return { content, modified: false };
  if (droppedLast && out.length > 0) {
    // The dropped tail took the final line break; restore it when there was one.
    if (content.endsWith("\n")) return { content: `${fm}${out.join("\n")}\n`, modified: true };
    if (out[out.length - 1].endsWith("\r")) out[out.length - 1] = out[out.length - 1].slice(0, -1);
  }
  return { content: fm + out.join("\n"), modified: true };
}

/** 1-based line of the first line where `stripped` departs from `text`. */
function firstDifferingLine(text, stripped) {
  const a = text.split("\n");
  const b = stripped.split("\n");
  let i = 0;
  while (i < b.length && a[i] === b[i]) i++;
  return i + 1;
}

/**
 * Apply deterministic provider strip rules to markdown content. Rule order is
 * fixed (cloudflare first, then `HEADING_STRIP_RULES` in table order), so lock
 * order never changes bytes. A file no rule modified is returned unchanged and
 * the header lookup never runs, so a pack whose license has no header passes
 * through byte-identical with `strip_rules: []`.
 *
 * @param {string} rawContent
 * @param {string[]} stripRules the provider's `strip_rules`
 * @param {string} license the provider's SPDX license (required; no default)
 * @returns {{ content: string, modified: boolean }}
 * @throws {Error} `scrub_license_invalid: <value>` when `license` is not a
 *   string in `ALLOWED_LICENSES` (checked before any content is touched);
 *   `mod_header_unsupported_license: <license>` when a rule modified the file
 *   and the license has no modification header
 */
export function scrubProviderFile(rawContent, stripRules, license) {
  if (typeof license !== "string" || !ALLOWED_LICENSES.has(license)) {
    throw new Error(`scrub_license_invalid: ${String(license)}`);
  }
  let content = rawContent;
  let modified = false;

  if (stripRules.includes(CLOUDFLARE_FEEDBACK_RULE)) {
    const res = stripCloudflareFeedbackSections(content);
    if (res.modified) {
      content = insertModHeader(res.content, modHeaderFor(license));
      modified = true;
    }
  }

  for (const id of Object.keys(HEADING_STRIP_RULES)) {
    if (!stripRules.includes(id)) continue;
    const res = stripHeadingSections(content, HEADING_STRIP_RULES[id].titleRe);
    if (res.modified) {
      content = insertModHeader(res.content, modHeaderFor(license));
      modified = true;
    }
  }

  return { content, modified };
}

function walkFiles(rootDir) {
  const out = [];
  function walk(cur) {
    for (const ent of readdirSync(cur, { withFileTypes: true })) {
      const full = join(cur, ent.name);
      const st = lstatSync(full);
      if (st.isSymbolicLink()) {
        throw new Error(`unsafe_symlink: symlink found at ${full}`);
      }
      if (st.isDirectory()) {
        walk(full);
      } else if (st.isFile()) {
        out.push(relative(rootDir, full).split(sep).join("/"));
      } else {
        throw new Error(`unsafe_file_type: non-regular file at ${full}`);
      }
    }
  }
  walk(rootDir);
  return out.sort();
}

/**
 * Fail-closed verification of a hydrated pack directory on disk.
 *
 * @param {string} packDir
 * @param {object} provider a validated lock entry
 * @returns {{ fileCount: number, mdFiles: string[] }}
 * @throws {Error} on any integrity failure, among them `strip_failed: <rule>
 *   ...` for a surviving heading section or tripwire hit,
 *   `mod_header_wrong_license: <rel> ...` when any file carries a
 *   `KNOWN_MOD_HEADERS` member other than the pack license's header, and
 *   `apache_4b_missing` (Apache-2.0) or `mod_header_missing` (any other
 *   license) when a modified file lacks its header, and
 *   `foreign_license_marker: <rel>:<line> (...)` when any file, in any pack,
 *   carries another license's SPDX or frontmatter value or a BUSL marker
 */
export function verifyHydratedPack(packDir, provider) {
  if (!existsSync(packDir)) {
    throw new Error(`pack_missing: ${packDir}`);
  }
  const rootStat = lstatSync(packDir);
  if (rootStat.isSymbolicLink() || !rootStat.isDirectory()) {
    throw new Error(`unsafe_pack_root: ${packDir} must be a non-symlink directory`);
  }

  const licensePath = join(packDir, "LICENSE");
  if (!existsSync(licensePath)) {
    throw new Error(`license_missing: ${licensePath}`);
  }
  const actualLicenseSha = sha256Hex(readFileSync(licensePath));
  if (actualLicenseSha !== provider.license_sha256) {
    throw new Error(
      `license_sha_mismatch: expected ${provider.license_sha256}, got ${actualLicenseSha}`,
    );
  }

  const noticePath = join(packDir, "NOTICE");
  if (provider.notice_sha256 !== null) {
    if (!existsSync(noticePath)) {
      throw new Error(`notice_missing: ${noticePath}`);
    }
    const actualNoticeSha = sha256Hex(readFileSync(noticePath));
    if (actualNoticeSha !== provider.notice_sha256) {
      throw new Error(
        `notice_sha_mismatch: expected ${provider.notice_sha256}, got ${actualNoticeSha}`,
      );
    }
  } else if (existsSync(noticePath)) {
    throw new Error(
      `notice_unpinned: upstream NOTICE present for ${provider.id} but notice_sha256 is null`,
    );
  }

  const metaPath = join(packDir, ".hydrated.json");
  if (!existsSync(metaPath)) {
    throw new Error(`meta_missing: ${metaPath} is required`);
  }
  let meta;
  try {
    meta = JSON.parse(readFileSync(metaPath, "utf8"));
  } catch (err) {
    throw new Error(`meta_invalid: ${err.message}`);
  }
  const expectedConfigSha = computeProviderConfigSha256(provider);
  if (
    meta.id !== provider.id ||
    meta.commit_sha !== provider.commit_sha ||
    meta.archive_sha256 !== provider.archive_sha256 ||
    meta.config_sha256 !== expectedConfigSha
  ) {
    throw new Error(
      `meta_mismatch: .hydrated.json does not match locked provider config for ${provider.id}`,
    );
  }
  if (!meta.file_sha256s || typeof meta.file_sha256s !== "object" || Array.isArray(meta.file_sha256s)) {
    throw new Error(`meta_invalid: missing file_sha256s map in ${metaPath}`);
  }

  const allFiles = walkFiles(packDir);
  const mdFiles = [];
  for (const rel of allFiles) {
    if (rel === "LICENSE" || rel === "NOTICE" || rel === ".hydrated.json") {
      continue;
    }
    if (!rel.endsWith(".md")) {
      throw new Error(
        `unexpected_non_md: "${rel}" is not allowed in hydrated pack ${provider.id}`,
      );
    }
    if (!matchesGlobs(rel, provider.include_globs, provider.exclude_globs)) {
      throw new Error(
        `unexpected_out_of_glob: "${rel}" does not match locked globs for ${provider.id}`,
      );
    }
    const full = join(packDir, rel);
    const st = statSync(full);
    if ((st.mode & 0o111) !== 0) {
      throw new Error(`executable_bit_set: "${rel}" has execute bits set`);
    }
    mdFiles.push(rel);
  }

  if (mdFiles.length === 0) {
    throw new Error(
      `zero_md_files: hydrated pack ${provider.id} has 0 markdown files`,
    );
  }
  if (meta.file_count !== mdFiles.length) {
    throw new Error(
      `file_count_mismatch: expected ${meta.file_count}, found ${mdFiles.length} in ${provider.id}`,
    );
  }

  const recordedPaths = Object.keys(meta.file_sha256s).sort();
  if (recordedPaths.length !== mdFiles.length) {
    throw new Error(
      `file_manifest_mismatch: expected ${recordedPaths.length} entries, found ${mdFiles.length}`,
    );
  }

  if (provider.entry_skill && !existsSync(join(packDir, provider.entry_skill))) {
    throw new Error(
      `entry_skill_missing: ${provider.entry_skill} not found in ${packDir}`,
    );
  }

  const modifiedSet = new Set(Array.isArray(meta.modified_files) ? meta.modified_files : []);
  const allowSet = new Set(
    (Array.isArray(provider.scan_allowlist) ? provider.scan_allowlist : []).map((e) =>
      allowKey(e.path, e.rule_id, e.line_sha256),
    ),
  );
  const triggeredAllowKeys = new Set();

  for (let i = 0; i < mdFiles.length; i++) {
    const rel = mdFiles[i];
    if (recordedPaths[i] !== rel) {
      throw new Error(`file_manifest_mismatch: unexpected file "${rel}"`);
    }
    const buf = readFileSync(join(packDir, rel));
    const actualFileSha = sha256Hex(buf);
    if (actualFileSha !== meta.file_sha256s[rel]) {
      throw new Error(
        `file_sha_mismatch: "${rel}" tampered (expected ${meta.file_sha256s[rel]}, got ${actualFileSha})`,
      );
    }
    const text = buf.toString("utf8");
    const fileLines = splitFileLines(text);
    for (const pat of GENERIC_FORBIDDEN_FEEDBACK_PATTERNS) {
      if (pat.test(text)) {
        throw new Error(
          `strip_failed: forbidden feedback directive (${pat}) survived in ${rel}`,
        );
      }
    }
    for (const id of Object.keys(HEADING_STRIP_RULES)) {
      if (!provider.strip_rules.includes(id)) continue;
      // The verifier IS the stripper (one fence-aware matcher on both sides),
      // plus detect-only tripwires that do not depend on its lexer.
      const { titleRe, tripwires } = HEADING_STRIP_RULES[id];
      const restripped = stripHeadingSections(text, titleRe);
      if (restripped.modified) {
        throw new Error(
          `strip_failed: ${id} section survived in ${rel}:${firstDifferingLine(text, restripped.content)}; review before moving the pin`,
        );
      }
      for (const { id: twId, what } of tripwires) {
        const ruleId = `tripwire:${id}:${twId}`;
        const globalRe = TRIPWIRE_GLOBAL_RE_MAP.get(ruleId);
        let cursorOffset = 0;
        let cursorLine = 1;
        const advanceLine = (targetOffset) => {
          for (let pos = cursorOffset; pos < targetOffset; pos++) {
            if (text.charCodeAt(pos) === 10) cursorLine += 1;
          }
          cursorOffset = targetOffset;
          return cursorLine;
        };
        for (const hit of text.matchAll(globalRe)) {
          const startLine = advanceLine(hit.index);
          const endLine = advanceLine(hit.index + Math.max(0, hit[0].length - 1));
          const lineSha = hashLineSpan(fileLines, startLine, endLine);
          const key = allowKey(rel, ruleId, lineSha);
          if (allowSet.has(key)) {
            triggeredAllowKeys.add(key);
            continue;
          }
          const rawSpan = fileLines.slice(startLine - 1, endLine).join("\n");
          const err = new Error(
            `strip_failed: ${id} ${what} in ${rel}:${startLine} (${JSON.stringify(hit[0].trim())}); review before moving the pin`,
          );
          err.finding = {
            path: rel,
            line: startLine,
            rule_id: ruleId,
            severity: "HIGH-RISK",
            line_sha256: lineSha,
            snippet: sanitizeFindingSnippet(rawSpan),
          };
          throw err;
        }
      }
    }
    // Every file of every pack (keyed on the pack license, never a provider id):
    // exhaustive multi-hit check honoring narrow allowlistable pins (CLO F1-F2).
    const foreignHits = findAllForeignLicenseMarkers(text, provider.license);
    for (const foreign of foreignHits) {
      const lineSha = hashLineSpan(fileLines, foreign.line, foreign.line);
      const key = allowKey(rel, "foreign_license_marker", lineSha);
      if (foreign.allowlistable && allowSet.has(key)) {
        triggeredAllowKeys.add(key);
        continue;
      }
      const err = new Error(
        `foreign_license_marker: ${rel}:${foreign.line} (${foreign.detail}); review before moving the pin`,
      );
      err.finding = {
        path: rel,
        line: foreign.line,
        rule_id: "foreign_license_marker",
        severity: "HIGH-RISK",
        line_sha256: lineSha,
        allowlistable: foreign.allowlistable,
        snippet: sanitizeFindingSnippet(fileLines[foreign.line - 1] ?? ""),
      };
      throw err;
    }
    // Every file, modified or not: no modification header of another license.
    const own = modHeaderEntry(provider.license);
    for (const header of KNOWN_MOD_HEADERS) {
      if (header !== own?.header && text.includes(header)) {
        throw new Error(
          `mod_header_wrong_license: ${rel} carries a modification header that is not the ${provider.license} header`,
        );
      }
    }
    if (modifiedSet.has(rel) && !(own && text.includes(own.header))) {
      throw new Error(
        `${own ? own.missingCode : "mod_header_missing"}: modified file ${rel} is missing modification header`,
      );
    }
  }

  return {
    fileCount: mdFiles.length,
    mdFiles,
    triggeredAllowKeys: [...triggeredAllowKeys].sort(),
  };
}

function sweepStaleStageDirs(destRoot) {
  try {
    const now = Date.now();
    for (const ent of readdirSync(destRoot, { withFileTypes: true })) {
      if (!ent.isDirectory()) continue;
      if (!ent.name.startsWith(".stage-") && !ent.name.startsWith(".trash-")) continue;
      const full = join(destRoot, ent.name);
      try {
        const st = lstatSync(full);
        if (now - st.mtimeMs > STALE_STAGE_MS) {
          rmSync(full, { recursive: true, force: true });
        }
      } catch {
        // Concurrent cleanup is fine.
      }
    }
  } catch {
    // Non-fatal.
  }
}

async function withPackLock(destRoot, packKey, fn) {
  const lockDir = join(destRoot, `.lock-${packKey}`);
  const maxWaitMs = 15_000;
  const start = Date.now();
  while (true) {
    try {
      mkdirSync(lockDir);
      break;
    } catch (err) {
      if (err?.code !== "EEXIST") throw err;
      try {
        const st = lstatSync(lockDir);
        if (Date.now() - st.mtimeMs > LOCK_STALE_MS) {
          rmSync(lockDir, { recursive: true, force: true });
          continue;
        }
      } catch {
        continue;
      }
      if (Date.now() - start > maxWaitMs) {
        throw new Error(`lock_timeout: could not acquire ${lockDir}`);
      }
      await new Promise((r) => setTimeout(r, 50));
    }
  }
  try {
    return await fn();
  } finally {
    rmSync(lockDir, { recursive: true, force: true });
  }
}

function quarantineAndRemove(destRoot, targetDir, providerId) {
  if (!existsSync(targetDir)) return;
  const trashDir = join(
    destRoot,
    `.trash-${providerId}-${process.pid}-${Date.now()}`,
  );
  try {
    renameSync(targetDir, trashDir);
    rmSync(trashDir, { recursive: true, force: true });
  } catch {
    rmSync(targetDir, { recursive: true, force: true });
  }
}

/**
 * Atomically hydrate a single provider pack into `<destRoot>/<id>@<commit_sha>/`.
 * When `opts.scan` is enabled, runs `scanHydratedPack` on the staged directory
 * BEFORE atomic publication so a failed HIGH-RISK pack is never published.
 */
export async function hydrateProvider(provider, destRoot = DEFAULT_DEST_ROOT, opts = {}) {
  const {
    force = false,
    offline = false,
    tarGzBuffer = null,
    parsedEntries = null,
    fetchImpl = globalThis.fetch,
    scan = false,
    scanScriptPath = DEFAULT_SCAN_SCRIPT,
    scanJobs = defaultScanJobs(),
  } = opts;

  mkdirSync(destRoot, { recursive: true });
  sweepStaleStageDirs(destRoot);

  const packKey = `${provider.id}@${provider.commit_sha}`;
  const targetDir = join(destRoot, packKey);

  // Fast path: check valid existing cache without taking lock or hitting network.
  if (!force && existsSync(targetDir)) {
    try {
      const verified = verifyHydratedPack(targetDir, provider);
      let scanSummary = null;
      if (scan) {
        scanSummary = await scanHydratedPack(targetDir, {
          scanScriptPath,
          jobs: scanJobs,
          allowlist: provider.scan_allowlist || [],
        });
      }
      return {
        packDir: targetDir,
        cached: true,
        fileCount: verified.fileCount,
        modifiedCount: 0,
        scanSummary,
        verifyTriggeredAllowKeys: verified.triggeredAllowKeys,
      };
    } catch (err) {
      if (offline) {
        const wrapped = new Error(
          `offline_corrupt: ${err instanceof Error ? err.message : String(err)}`,
        );
        if (err && typeof err === "object") {
          if ("finding" in err) wrapped.finding = err.finding;
          if ("scanSummary" in err) wrapped.scanSummary = err.scanSummary;
        }
        throw wrapped;
      }
      // Fall through to locked quarantine + re-hydrate.
    }
  } else if (offline) {
    throw new Error(`offline_missing: pack not hydrated at ${targetDir}`);
  }

  let entries = parsedEntries;
  if (!entries) {
    let gzBuf = tarGzBuffer;
    if (!gzBuf) {
      const url = buildArchiveUrl(provider.repo, provider.commit_sha);
      const dl = await downloadTarball(url, provider.archive_sha256, { fetchImpl });
      gzBuf = dl.buffer;
    } else if (sha256Hex(gzBuf) !== provider.archive_sha256) {
      throw new Error(
        `sha_mismatch: provided buffer does not match ${provider.archive_sha256}`,
      );
    }
    entries = parseTarGz(gzBuf, { shouldKeep: (rel) => isProviderKeptPath(rel, provider) });
  }

  const licCheck = verifyArchiveLicenseAndNotice(entries, provider);
  if (!licCheck.ok) {
    throw new Error(licCheck.hydrateError);
  }
  const { licenseBuf, noticeBuf } = licCheck;

  const stageDir = mkdtempSync(join(destRoot, `.stage-${provider.id}-`));
  const resolvedStageRoot = resolve(stageDir) + sep;
  try {
    writeFileSync(join(stageDir, "LICENSE"), licenseBuf, { mode: 0o644 });
    if (noticeBuf) {
      writeFileSync(join(stageDir, "NOTICE"), noticeBuf, { mode: 0o644 });
    }

    const modifiedFiles = [];
    const fileSha256s = Object.create(null);
    let fileCount = 0;

    for (const [rel, rawBuf] of entries.entries()) {
      if (rel === "LICENSE" || rel === "NOTICE") continue;
      if (!rel.endsWith(".md")) continue;
      if (!matchesGlobs(rel, provider.include_globs, provider.exclude_globs)) continue;

      const outPath = resolve(stageDir, rel);
      if (!outPath.startsWith(resolvedStageRoot)) {
        throw new Error(`tar_unsafe_path: resolved path escapes stageDir for "${rel}"`);
      }

      const rawText = rawBuf.toString("utf8");
      // Decoding would replace invalid bytes with U+FFFD and publish altered text.
      if (!Buffer.from(rawText, "utf8").equals(rawBuf)) {
        throw new Error(`non_utf8_content: ${rel}`);
      }
      const { content, modified } = scrubProviderFile(rawText, provider.strip_rules, provider.license);
      if (modified) modifiedFiles.push(rel);

      const finalBuf = Buffer.from(content, "utf8");
      mkdirSync(dirname(outPath), { recursive: true });
      writeFileSync(outPath, finalBuf, { mode: 0o644 });
      fileSha256s[rel] = sha256Hex(finalBuf);
      fileCount += 1;
    }

    writeFileSync(
      join(stageDir, ".hydrated.json"),
      JSON.stringify(
        {
          schema_version: 1,
          id: provider.id,
          repo: provider.repo,
          commit_sha: provider.commit_sha,
          archive_sha256: provider.archive_sha256,
          config_sha256: computeProviderConfigSha256(provider),
          license: provider.license,
          last_verified: provider.last_verified,
          hydrated_at: new Date().toISOString(),
          file_count: fileCount,
          modified_files: modifiedFiles.sort(),
          file_sha256s: fileSha256s,
        },
        null,
        2,
      ) + "\n",
      { mode: 0o644 },
    );

    const verified = verifyHydratedPack(stageDir, provider);

    // Security scan BEFORE atomic publication so a HIGH-RISK pack never lands in targetDir.
    let scanSummary = null;
    if (scan) {
      scanSummary = await scanHydratedPack(stageDir, {
        scanScriptPath,
        jobs: scanJobs,
        allowlist: provider.scan_allowlist || [],
      });
    }

    let publishedCached = false;
    await withPackLock(destRoot, packKey, async () => {
      if (existsSync(targetDir)) {
        if (!force) {
          try {
            verifyHydratedPack(targetDir, provider);
            publishedCached = true;
            return;
          } catch {
            // Corrupt target: quarantine atomically and replace.
          }
        }
        quarantineAndRemove(destRoot, targetDir, provider.id);
      }
      renameSync(stageDir, targetDir);
    });

    if (publishedCached) {
      rmSync(stageDir, { recursive: true, force: true });
    }

    return {
      packDir: targetDir,
      cached: publishedCached,
      fileCount,
      modifiedCount: modifiedFiles.length,
      scanSummary,
      verifyTriggeredAllowKeys: verified.triggeredAllowKeys,
    };
  } catch (err) {
    rmSync(stageDir, { recursive: true, force: true });
    throw err;
  }
}

export function defaultScanJobs() {
  return Math.max(1, Math.min(4, availableParallelism()));
}

function runSingleScan(filePath, scanScriptPath, scanRootDir) {
  return new Promise((resolvePromise) => {
    const fileTmpDir = mkdtempSync(join(scanRootDir, "f-"));
    const child = spawn("bash", [scanScriptPath, filePath], {
      env: {
        ...process.env,
        SKILL_SECURITY_SCAN_OFFLINE: "1",
        TMPDIR: fileTmpDir,
        XDG_RUNTIME_DIR: fileTmpDir,
        SKILL_SCAN_META_BASE: fileTmpDir,
      },
      stdio: ["ignore", "pipe", "pipe"],
    });
    let stdout = "";
    let stderr = "";
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, SCAN_FILE_TIMEOUT_MS);

    child.stdout.on("data", (d) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d) => {
      stderr += d.toString("utf8");
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      rmSync(fileTmpDir, { recursive: true, force: true });
      resolvePromise({
        code: timedOut ? 124 : code ?? 1,
        stdout,
        stderr: timedOut ? `${stderr}\nscan_timeout` : stderr,
      });
    });
    child.on("error", (err) => {
      clearTimeout(timer);
      rmSync(fileTmpDir, { recursive: true, force: true });
      resolvePromise({ code: 127, stdout, stderr: err.message });
    });
  });
}

/**
 * Parse all `- **rule** (HIGH-RISK|REVIEW) line N: ...` bullets from run-scan.sh
 * output line-by-line (CRLF and U+2028/U+2029 safe).
 *
 * @param {string} stdout run-scan.sh output
 * @returns {Array<{ rule_id: string, severity: "HIGH-RISK" | "REVIEW", line: number, snippet: string }>}
 */
export function extractFindings(stdout) {
  const out = [];
  for (const raw of String(stdout ?? "").split("\n")) {
    const lineStr = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
    const m = lineStr.match(
      /^-\s+\*\*([a-z0-9_:-]+)\*\*\s+\((HIGH-RISK|REVIEW)\)\s+line\s+(\d+)(?::\s*([\s\S]*))?$/i,
    );
    if (!m) continue;
    let snippet = (m[4] ?? "").trim();
    if (snippet.length >= 2 && snippet.startsWith("`") && snippet.endsWith("`")) {
      snippet = snippet.slice(1, -1);
    }
    out.push({
      rule_id: m[1].toLowerCase(),
      severity: m[2].toUpperCase(),
      line: Number.parseInt(m[3], 10),
      snippet,
    });
  }
  return out;
}

/**
 * Report rows for a scan's unpinned REVIEW findings (report-only, never a block).
 * Called for a scanned candidate and for a scan that blocked (`err.scanSummary`).
 *
 * @param {string} providerId
 * @param {{ unpinnedReviewFindings?: Array<{ path: string, line: number, rule_id: string, line_sha256: string, snippet: string }> } | null | undefined} scanSummary
 * @returns {Array<{ provider: string, path: string, line: number, rule_id: string, line_sha256: string, snippet: string }>}
 */
export function reviewReportEntries(providerId, scanSummary) {
  if (!scanSummary || !Array.isArray(scanSummary.unpinnedReviewFindings)) return [];
  return scanSummary.unpinnedReviewFindings.map((f) => ({
    provider: providerId,
    path: f.path,
    line: f.line,
    rule_id: f.rule_id,
    line_sha256: f.line_sha256,
    snippet: f.snippet,
  }));
}

/**
 * Scan every hydrated .md file with `skill-security-scan/scripts/run-scan.sh`
 * under bounded parallelism. Fails closed on:
 *   - 0 files scanned
 *   - non-zero exit code / timeout
 *   - missing verdict header
 *   - `check-failed` category script error (`- **check-failed** ...`)
 *   - `HIGH-RISK` verdict with 0 parsed finding bullets or out-of-bounds line number
 *   - any `HIGH-RISK` finding not matched by `(path, rule_id, line_sha256)` in `scan_allowlist`
 * The `scan_failed` error carries the complete summary as `err.scanSummary`.
 */
export async function scanHydratedPack(packDir, opts = {}) {
  const {
    scanScriptPath = DEFAULT_SCAN_SCRIPT,
    jobs = defaultScanJobs(),
    allowlist = [],
  } = opts;

  if (!existsSync(scanScriptPath)) {
    throw new Error(`scanner_missing: ${scanScriptPath}`);
  }

  const allowSet = new Set(
    allowlist.map((entry) => allowKey(entry.path, entry.rule_id, entry.line_sha256)),
  );
  const triggeredAllowKeys = new Set();

  const mdFiles = walkFiles(packDir).filter((f) => f.endsWith(".md"));
  if (mdFiles.length === 0) {
    throw new Error(`scan_zero_files: no .md files found in ${packDir}`);
  }

  const scanRootDir = mkdtempSync(join(tmpdir(), "soleur-provider-scan-"));
  const summary = {
    scanned: 0,
    lowRisk: 0,
    review: 0,
    reviewUnpinned: 0,
    reviewPinned: 0,
    allowlisted: 0,
    highRisk: 0,
    failures: [],
    triggeredAllowKeys: [],
    unpinnedReviewFindings: [],
    allowlistedFindings: [],
  };

  let nextIndex = 0;
  const concurrency = Math.max(1, Math.min(16, Math.min(jobs, mdFiles.length)));

  async function worker() {
    while (true) {
      const idx = nextIndex++;
      if (idx >= mdFiles.length) return;
      const rel = mdFiles[idx];
      const full = join(packDir, rel);
      const res = await runSingleScan(full, scanScriptPath, scanRootDir);
      summary.scanned += 1;

      if (res.code !== 0) {
        summary.failures.push({
          file: rel,
          reason: `scanner_exit_${res.code}`,
          detail: (res.stderr || res.stdout).trim().slice(0, 300),
        });
        continue;
      }
      if (
        /^-\s+\*\*check-failed\*\*/im.test(res.stdout) ||
        /\brule_id\s*[:=]\s*["']?check-failed|\|\s*check-failed\s*\|/i.test(res.stdout)
      ) {
        summary.failures.push({
          file: rel,
          reason: "scanner_check_failed",
          detail: "run-scan.sh reported check-failed category error",
        });
        continue;
      }

      const verdictMatch = res.stdout.match(
        /^#\s*skill-security-scan\s+verdict:\s*(LOW-RISK|REVIEW|HIGH-RISK)\b/im,
      );
      if (!verdictMatch) {
        summary.failures.push({
          file: rel,
          reason: "scanner_missing_verdict",
          detail: res.stdout.trim().slice(0, 200),
        });
        continue;
      }

      const verdict = verdictMatch[1].toUpperCase();
      const findings = extractFindings(res.stdout);
      const fileLines = findings.length > 0 ? splitFileLines(readFileSync(full, "utf8")) : [];
      let lineBoundsErr = null;
      const resolvedFindings = [];
      for (const f of findings) {
        try {
          const lineSha = computeFindingLineSha256(fileLines, f.line, f.snippet);
          resolvedFindings.push({ ...f, lineSha });
        } catch (err) {
          lineBoundsErr = err;
          break;
        }
      }
      if (lineBoundsErr) {
        if (verdict === "HIGH-RISK" || findings.some((f) => f.severity === "HIGH-RISK")) {
          summary.highRisk += 1;
        }
        const detail =
          lineBoundsErr instanceof Error ? lineBoundsErr.message : String(lineBoundsErr);
        summary.failures.push({
          file: rel,
          reason: "scanner_line_out_of_bounds",
          detail,
        });
        continue;
      }

      const resolvedHigh = resolvedFindings.filter((f) => f.severity === "HIGH-RISK");
      const resolvedReview = resolvedFindings.filter((f) => f.severity === "REVIEW");

      if (verdict === "REVIEW" && resolvedReview.length === 0 && resolvedHigh.length === 0) {
        summary.failures.push({
          file: rel,
          reason: "review_unparsed_findings",
          detail: "REVIEW verdict without parsed line-level findings",
        });
        continue;
      }

      for (const f of resolvedReview) {
        const key = allowKey(rel, f.rule_id, f.lineSha);
        if (allowSet.has(key)) {
          triggeredAllowKeys.add(key);
          summary.reviewPinned += 1;
          summary.allowlistedFindings.push({
            path: rel,
            line: f.line,
            rule_id: f.rule_id,
            severity: "REVIEW",
            line_sha256: f.lineSha,
          });
        } else {
          summary.reviewUnpinned += 1;
          const rawLine = f.line >= 1 ? (fileLines[f.line - 1] ?? f.snippet) : f.snippet;
          summary.unpinnedReviewFindings.push({
            path: rel,
            line: f.line,
            rule_id: f.rule_id,
            line_sha256: f.lineSha,
            snippet: sanitizeFindingSnippet(rawLine),
          });
        }
      }

      if (verdict === "HIGH-RISK" || resolvedHigh.length > 0) {
        if (resolvedHigh.length === 0) {
          summary.highRisk += 1;
          summary.failures.push({
            file: rel,
            reason: "high_risk_unparsed_findings",
            detail: "HIGH-RISK verdict without parsed line-level findings",
          });
          continue;
        }
        const unallowlisted = resolvedHigh.filter(
          (f) => !allowSet.has(allowKey(rel, f.rule_id, f.lineSha)),
        );
        if (unallowlisted.length === 0) {
          summary.allowlisted += 1;
          for (const f of resolvedHigh) {
            const key = allowKey(rel, f.rule_id, f.lineSha);
            triggeredAllowKeys.add(key);
            summary.allowlistedFindings.push({
              path: rel,
              line: f.line,
              rule_id: f.rule_id,
              severity: "HIGH-RISK",
              line_sha256: f.lineSha,
            });
          }
        } else {
          summary.highRisk += 1;
          for (const f of unallowlisted) {
            const rawLine = f.line >= 1 ? (fileLines[f.line - 1] ?? f.snippet) : f.snippet;
            summary.failures.push({
              file: rel,
              reason: "high_risk_verdict",
              severity: "HIGH-RISK",
              line: f.line,
              rule_id: f.rule_id,
              line_sha256: f.lineSha,
              snippet: sanitizeFindingSnippet(rawLine),
              detail: `HIGH-RISK [${f.rule_id}] line=${f.line} line_sha256=${f.lineSha}`,
            });
          }
        }
      } else if (verdict === "REVIEW") {
        summary.review += 1;
      } else {
        summary.lowRisk += 1;
      }
    }
  }

  try {
    await Promise.all(Array.from({ length: concurrency }, () => worker()));
  } finally {
    rmSync(scanRootDir, { recursive: true, force: true });
  }

  summary.triggeredAllowKeys = [...triggeredAllowKeys].sort();
  summary.unpinnedReviewFindings.sort((a, b) =>
    compareTuple([a.path, a.line, a.rule_id, a.line_sha256], [b.path, b.line, b.rule_id, b.line_sha256]),
  );
  summary.allowlistedFindings.sort((a, b) =>
    compareTuple(
      [a.path, a.line, a.rule_id, a.severity, a.line_sha256],
      [b.path, b.line, b.rule_id, b.severity, b.line_sha256],
    ),
  );
  summary.failures.sort((a, b) =>
    compareTuple(
      [a.file, a.line ?? 0, a.rule_id ?? "", a.reason],
      [b.file, b.line ?? 0, b.rule_id ?? "", b.reason],
    ),
  );

  if (summary.failures.length > 0) {
    const first = summary.failures[0];
    const err = new Error(
      `scan_failed: ${summary.failures.length} finding(s) failed security scan (first: ${first.file} ${first.reason}: ${first.detail})`,
    );
    // The complete summary rides on the error, so check-updates still reports
    // REVIEW findings of a scan that blocked.
    err.scanSummary = summary;
    throw err;
  }
  return summary;
}

export function computeDaysStale(lastVerified, nowDate = new Date()) {
  const verifiedMs = Date.parse(`${lastVerified}T00:00:00Z`);
  const nowMs = nowDate instanceof Date ? nowDate.getTime() : Number.NaN;
  if (!Number.isFinite(verifiedMs) || !Number.isFinite(nowMs)) {
    return Number.POSITIVE_INFINITY;
  }
  return Math.max(0, Math.floor((nowMs - verifiedMs) / 86_400_000));
}

export function stalenessState(daysStale) {
  if (!Number.isFinite(daysStale) || daysStale > 90) return "stale_posture";
  if (daysStale > 30) return "stale_warn";
  return "ok";
}

export function computePackStatus(provider, destRoot = DEFAULT_DEST_ROOT, nowDate = new Date()) {
  const packDir = join(destRoot, `${provider.id}@${provider.commit_sha}`);
  const daysStale = computeDaysStale(provider.last_verified, nowDate);
  let state = stalenessState(daysStale);
  let error = null;

  if (!existsSync(packDir)) {
    state = "missing";
  } else {
    try {
      verifyHydratedPack(packDir, provider);
    } catch (err) {
      state = "corrupt";
      error = err.message;
    }
  }

  return {
    id: provider.id,
    commit_sha: provider.commit_sha,
    days_stale: daysStale,
    state,
    path: packDir,
    error,
  };
}

async function ghApiJson(apiPath, opts = {}) {
  const {
    fetchImpl = globalThis.fetch,
    token = process.env.GH_TOKEN || process.env.GITHUB_TOKEN || "",
    retries = 3,
    timeoutMs = 30_000,
  } = opts;
  const headers = {
    accept: "application/vnd.github+json",
    "user-agent": "soleur-provider-sync/1.0",
    "x-github-api-version": "2022-11-28",
  };
  if (token) headers.authorization = `Bearer ${token}`;

  let lastErr;
  for (let attempt = 0; attempt < retries; attempt++) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const res = await fetchImpl(`https://api.github.com${apiPath}`, {
        headers,
        credentials: "omit",
        signal: controller.signal,
      });
      const text = await res.text();
      if (res.status === 429 || (res.status >= 500 && res.status < 600)) {
        throw new Error(`gh_api_transient_${res.status}: ${apiPath}`);
      }
      let body = null;
      try {
        body = JSON.parse(text);
      } catch {
        body = { raw: text };
      }
      return { status: res.status, ok: res.ok, body };
    } catch (err) {
      lastErr = err;
      if (attempt + 1 < retries) {
        await new Promise((r) => setTimeout(r, 1000 * (attempt + 1)));
      }
    } finally {
      clearTimeout(timer);
    }
  }
  throw lastErr;
}

function parseCliArgs(argv) {
  const cmd = argv[0];
  const opts = {
    provider: null,
    dest: DEFAULT_DEST_ROOT,
    lock: DEFAULT_LOCK_PATH,
    scan: false,
    offline: false,
    force: false,
    writeLock: false,
    reportJson: null,
    jobs: defaultScanJobs(),
  };
  const takeValue = (flag, idx) => {
    const val = argv[idx + 1];
    if (val === undefined || val.startsWith("--")) {
      throw new Error(`cli_usage: ${flag} requires a value`);
    }
    return val;
  };
  for (let i = 1; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--provider") {
      opts.provider = takeValue(a, i);
      i++;
    } else if (a === "--dest") {
      opts.dest = takeValue(a, i);
      i++;
    } else if (a === "--lock") {
      opts.lock = takeValue(a, i);
      i++;
    } else if (a === "--report-json") {
      opts.reportJson = takeValue(a, i);
      i++;
    } else if (a === "--jobs") {
      const rawJobs = Number.parseInt(takeValue(a, i), 10);
      if (!Number.isFinite(rawJobs) || rawJobs < 1) {
        throw new Error("cli_usage: --jobs must be a positive integer");
      }
      opts.jobs = Math.max(1, Math.min(16, rawJobs));
      i++;
    } else if (a === "--scan") opts.scan = true;
    else if (a === "--offline") opts.offline = true;
    else if (a === "--force") opts.force = true;
    else if (a === "--write-lock") opts.writeLock = true;
    else throw new Error(`unknown_arg: ${a}`);
  }
  return { cmd, opts };
}

function selectProviders(lock, providerId) {
  if (!providerId) return lock.providers;
  const found = lock.providers.filter((p) => p.id === providerId);
  if (found.length === 0) {
    const validIds = lock.providers.map((p) => p.id).join(", ");
    throw new Error(`provider_not_found: ${providerId} (valid: ${validIds})`);
  }
  return found;
}

function writeLockfileAtomic(lockPath, lockObj) {
  validateLockfile(lockObj);
  const tmpPath = `${lockPath}.tmp-${process.pid}-${Date.now()}`;
  writeFileSync(tmpPath, JSON.stringify(lockObj, null, 2) + "\n", "utf8");
  renameSync(tmpPath, lockPath);
}

function extractBlockedFindings(err) {
  if (!err || typeof err !== "object") return {};
  let list = [];
  if (Array.isArray(err.scanSummary?.failures)) {
    list = err.scanSummary.failures
      .filter((f) => typeof f.rule_id === "string" && typeof f.line_sha256 === "string")
      .map((f) => ({
        path: f.file,
        line: f.line,
        rule_id: f.rule_id,
        severity: f.severity ?? "HIGH-RISK",
        line_sha256: f.line_sha256,
        snippet: f.snippet ?? "",
      }));
  } else if (err.finding && typeof err.finding.rule_id === "string") {
    const f = err.finding;
    const item = {
      path: f.path,
      line: f.line,
      rule_id: f.rule_id,
      severity: f.severity ?? "HIGH-RISK",
      line_sha256: f.line_sha256,
      snippet: f.snippet ?? "",
    };
    if (typeof f.allowlistable === "boolean") item.allowlistable = f.allowlistable;
    list = [item];
  }
  if (list.length === 0) return {};
  const capped = list.slice(0, MAX_BLOCKED_REPORT_FINDINGS);
  const out = { findings: capped };
  if (list.length > MAX_BLOCKED_REPORT_FINDINGS) {
    out.findings_truncated = list.length - MAX_BLOCKED_REPORT_FINDINGS;
  }
  return out;
}

function pruneProviderAllowlist(candidate, hydRes, scanEnabled) {
  const prunedAllowlist = [];
  if (!Array.isArray(candidate.scan_allowlist) || candidate.scan_allowlist.length === 0) {
    return prunedAllowlist;
  }
  const verifyTriggered = new Set(hydRes.verifyTriggeredAllowKeys || []);
  const scanTriggered = new Set(hydRes.scanSummary?.triggeredAllowKeys || []);
  const kept = [];
  for (const entry of candidate.scan_allowlist) {
    const key = allowKey(entry.path, entry.rule_id, entry.line_sha256);
    let stillNeeded;
    if (isVerifyAllowlistRule(entry.rule_id)) {
      stillNeeded = verifyTriggered.has(key);
    } else if (scanEnabled) {
      stillNeeded = scanTriggered.has(key);
    } else {
      stillNeeded = existsSync(join(hydRes.packDir, entry.path));
    }
    if (stillNeeded) {
      kept.push(entry);
    } else {
      prunedAllowlist.push({
        path: entry.path,
        rule_id: entry.rule_id,
        line_sha256: entry.line_sha256,
      });
    }
  }
  kept.sort((a, b) =>
    compareTuple([a.path, a.rule_id, a.line_sha256], [b.path, b.rule_id, b.line_sha256]),
  );
  candidate.scan_allowlist = kept;
  return prunedAllowlist;
}

/**
 * Format scan summary for `report.json` v2.
 * Units: `scanned`, `low_risk`, `review`, `allowlisted`, `high_risk` are file counts;
 * `review_unpinned` and `review_pinned` are finding counts.
 */
function formatScanReport(scanSummary) {
  if (!scanSummary) return null;
  return {
    scanned: scanSummary.scanned,
    low_risk: scanSummary.lowRisk,
    review: scanSummary.review,
    review_unpinned: scanSummary.reviewUnpinned,
    review_pinned: scanSummary.reviewPinned,
    allowlisted: scanSummary.allowlisted,
    high_risk: scanSummary.highRisk,
    unpinned_review_findings: scanSummary.unpinnedReviewFindings,
    allowlisted_findings: scanSummary.allowlistedFindings,
  };
}

/**
 * Download and hash scoped `.md` entries of `prevSha` in an isolated scope so
 * `prevGz` and `prevEntries` become eligible for GC before hydration/scanning.
 */
async function computeRawTarballDiffCounts(provider, nextEntries, fetchImpl) {
  const prevMdShas = new Map();
  {
    const prevUrl = buildArchiveUrl(provider.repo, provider.commit_sha);
    const { buffer: prevGz } = await downloadTarball(prevUrl, provider.archive_sha256, {
      fetchImpl,
    });
    const prevEntries = parseTarGz(prevGz, {
      shouldKeep: (rel) =>
        rel.endsWith(".md") && matchesGlobs(rel, provider.include_globs, provider.exclude_globs),
    });
    for (const [rel, buf] of prevEntries.entries()) {
      prevMdShas.set(rel, sha256Hex(buf));
    }
  }
  const nextMdShas = new Map();
  for (const [rel, buf] of nextEntries.entries()) {
    if (rel === "LICENSE" || rel === "NOTICE") continue;
    nextMdShas.set(rel, sha256Hex(buf));
  }
  let addedCount = 0;
  let modifiedCount = 0;
  let removedCount = 0;
  for (const [rel, sha] of nextMdShas.entries()) {
    if (!prevMdShas.has(rel)) addedCount += 1;
    else if (prevMdShas.get(rel) !== sha) modifiedCount += 1;
  }
  for (const rel of prevMdShas.keys()) {
    if (!nextMdShas.has(rel)) removedCount += 1;
  }
  return { addedCount, modifiedCount, removedCount };
}

/**
 * Non-mutating check of a single provider entry for upstream updates or
 * pre-30d staleness refresh (`STALENESS_REFRESH_DAYS = 21`).
 *
 * @param {object} p validated provider lock entry (never mutated)
 * @param {{ scan?: boolean, scanScriptPath?: string, jobs?: number, fetchImpl?: typeof fetch, nowDate?: Date }} [opts]
 * @returns {Promise<{ status: "updated", provider: object, entry: { id: string, repo: string, from_sha: string, to_sha: string, refresh_reason: "content_changed" | "staleness_refresh", file_count: number, added_count: number, modified_count: number, removed_count: number, pruned_allowlist: Array<{ path: string, rule_id: string, line_sha256: string }>, scan: ReturnType<typeof formatScanReport> }, reviewFindings: Array<{ provider: string, path: string, line: number, rule_id: string, line_sha256: string, snippet: string }> } | { status: "unchanged", entry: { id: string, commit_sha: string, head_sha?: string, reason: "same_commit" | "no_scoped_diff" }, reviewFindings: [] } | { status: "blocked", entry: { id: string, from_sha: string, head_sha?: string, reason: string, from?: string, to?: string, old_sha?: string | null, new_sha?: string | null, findings?: Array<Record<string, unknown>>, findings_truncated?: number }, reviewFindings: Array<{ provider: string, path: string, line: number, rule_id: string, line_sha256: string, snippet: string }> }>}
 */
export async function checkSingleProviderUpdate(p, opts = {}) {
  const {
    scan = false,
    scanScriptPath = DEFAULT_SCAN_SCRIPT,
    jobs = defaultScanJobs(),
    fetchImpl = globalThis.fetch,
    nowDate = new Date(),
  } = opts;
  const today = nowDate.toISOString().slice(0, 10);
  let tmpDest = null;
  let scanned = null;
  let headSha = null;

  try {
    const repoRes = await ghApiJson(`/repos/${p.repo}`, { fetchImpl });
    if (!repoRes.ok || !repoRes.body) {
      return {
        status: "blocked",
        entry: {
          id: p.id,
          from_sha: p.commit_sha,
          reason: `repo_fetch_failed_http_${repoRes.status}`,
        },
        reviewFindings: [],
      };
    }
    if (repoRes.body.archived) {
      return {
        status: "blocked",
        entry: { id: p.id, from_sha: p.commit_sha, reason: "upstream_archived" },
        reviewFindings: [],
      };
    }
    const canonicalFullName =
      typeof repoRes.body.full_name === "string" ? repoRes.body.full_name.toLowerCase() : "";
    if (!canonicalFullName || canonicalFullName !== p.repo.toLowerCase()) {
      return {
        status: "blocked",
        entry: {
          id: p.id,
          from_sha: p.commit_sha,
          reason: sanitizeFindingSnippet(
            `upstream_renamed:${repoRes.body.full_name || "unknown"}`,
            240,
          ),
        },
        reviewFindings: [],
      };
    }
    const defaultBranch = repoRes.body.default_branch || "main";
    const commitRes = await ghApiJson(
      `/repos/${p.repo}/commits/${encodeURIComponent(defaultBranch)}`,
      { fetchImpl },
    );
    if (!commitRes.ok || !commitRes.body?.sha || !HEX40_RE.test(commitRes.body.sha)) {
      return {
        status: "blocked",
        entry: {
          id: p.id,
          from_sha: p.commit_sha,
          reason: `commit_fetch_failed_http_${commitRes.status}`,
        },
        reviewFindings: [],
      };
    }
    headSha = commitRes.body.sha;
    const needsStalenessRefresh = computeDaysStale(p.last_verified, nowDate) >= STALENESS_REFRESH_DAYS;
    const shouldKeep = (rel) => isProviderKeptPath(rel, p);

    let entries;
    let newArchiveSha;
    let licCheck;
    let addedCount = 0;
    let modifiedCount = 0;
    let removedCount = 0;
    let refreshReason;

    const buildLicenseBlocked = (check) => {
      const entry = {
        id: p.id,
        from_sha: p.commit_sha,
        head_sha: headSha,
        reason: check.updateReason,
      };
      if (check.oldSha !== undefined) entry.old_sha = check.oldSha;
      if (check.newSha !== undefined) entry.new_sha = check.newSha;
      return { status: "blocked", entry, reviewFindings: [] };
    };

    if (headSha === p.commit_sha) {
      // Branch 1: upstream HEAD unchanged.
      if (!needsStalenessRefresh) {
        return {
          status: "unchanged",
          entry: { id: p.id, commit_sha: p.commit_sha, reason: "same_commit" },
          reviewFindings: [],
        };
      }
      {
        const tarUrl = buildArchiveUrl(p.repo, p.commit_sha);
        const { buffer: gzBuf } = await downloadTarball(tarUrl, p.archive_sha256, { fetchImpl });
        entries = parseTarGz(gzBuf, { shouldKeep });
      }
      licCheck = verifyArchiveLicenseAndNotice(entries, p);
      if (!licCheck.ok) return buildLicenseBlocked(licCheck);
      newArchiveSha = p.archive_sha256;
      refreshReason = "staleness_refresh";
    } else {
      // Branch 2: upstream HEAD moved.
      const cmpRes = await ghApiJson(`/repos/${p.repo}/compare/${p.commit_sha}...${headSha}`, {
        fetchImpl,
      });
      if (!cmpRes.ok) {
        return {
          status: "blocked",
          entry: {
            id: p.id,
            from_sha: p.commit_sha,
            head_sha: headSha,
            reason: `compare_failed_http_${cmpRes.status}`,
          },
          reviewFindings: [],
        };
      }
      if (cmpRes.body?.status === "behind" || cmpRes.body?.status === "diverged") {
        return {
          status: "blocked",
          entry: {
            id: p.id,
            from_sha: p.commit_sha,
            head_sha: headSha,
            reason: `upstream_rollback_or_force_push:${cmpRes.body.status}`,
            from: p.commit_sha,
            to: headSha,
          },
          reviewFindings: [],
        };
      }

      // Compare API fast-path: only when not due for staleness refresh and compare is non-truncated.
      const cmpFiles = cmpRes.body?.files;
      const cmpStatus = cmpRes.body?.status;
      const totalCommits = cmpRes.body?.total_commits;
      const canFastPath =
        !needsStalenessRefresh &&
        (cmpStatus === "ahead" || cmpStatus === "identical") &&
        Array.isArray(cmpFiles) &&
        cmpFiles.length < GITHUB_COMPARE_MAX_FILES &&
        typeof totalCommits === "number" &&
        totalCommits < GITHUB_COMPARE_MAX_COMMITS &&
        cmpFiles.every(
          (f) =>
            f &&
            typeof f.filename === "string" &&
            !isProviderKeptPath(f.filename, p) &&
            (f.previous_filename == null ||
              (typeof f.previous_filename === "string" &&
                !isProviderKeptPath(f.previous_filename, p))),
        );
      if (canFastPath) {
        return {
          status: "unchanged",
          entry: {
            id: p.id,
            commit_sha: p.commit_sha,
            head_sha: headSha,
            reason: "no_scoped_diff",
          },
          reviewFindings: [],
        };
      }

      // Authoritative raw tarball SHA-256 diff BEFORE hydrateProvider / scanHydratedPack.
      {
        const tarUrl = buildArchiveUrl(p.repo, headSha);
        const { buffer: gzBuf, sha256 } = await downloadTarball(tarUrl, null, { fetchImpl });
        newArchiveSha = sha256;
        entries = parseTarGz(gzBuf, { shouldKeep });
      }
      licCheck = verifyArchiveLicenseAndNotice(entries, p);
      if (!licCheck.ok) return buildLicenseBlocked(licCheck);

      ({ addedCount, modifiedCount, removedCount } = await computeRawTarballDiffCounts(
        p,
        entries,
        fetchImpl,
      ));
      const scopedChanged = addedCount > 0 || modifiedCount > 0 || removedCount > 0;
      if (!scopedChanged && !needsStalenessRefresh) {
        return {
          status: "unchanged",
          entry: {
            id: p.id,
            commit_sha: p.commit_sha,
            head_sha: headSha,
            reason: "no_scoped_diff",
          },
          reviewFindings: [],
        };
      }
      refreshReason = scopedChanged ? "content_changed" : "staleness_refresh";
    }

    const candidate = structuredClone(p);
    candidate.commit_sha = headSha;
    candidate.archive_sha256 = newArchiveSha;
    candidate.license_sha256 = licCheck.licenseSha;
    candidate.notice_sha256 = licCheck.noticeSha;
    candidate.last_verified = today;

    tmpDest = mkdtempSync(join(tmpdir(), `soleur-update-${p.id}-`));
    const hydRes = await hydrateProvider(candidate, tmpDest, {
      force: true,
      parsedEntries: entries,
      scan,
      scanScriptPath,
      scanJobs: jobs,
    });
    entries = null;
    scanned = hydRes.scanSummary;

    const prunedAllowlist = pruneProviderAllowlist(candidate, hydRes, scan);
    const reviewFindings = reviewReportEntries(p.id, hydRes.scanSummary);
    scanned = null;

    return {
      status: "updated",
      provider: candidate,
      entry: {
        id: p.id,
        repo: p.repo,
        from_sha: p.commit_sha,
        to_sha: headSha,
        refresh_reason: refreshReason,
        file_count: hydRes.fileCount,
        added_count: addedCount,
        modified_count: modifiedCount,
        removed_count: removedCount,
        pruned_allowlist: prunedAllowlist,
        scan: formatScanReport(hydRes.scanSummary),
      },
      reviewFindings,
    };
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    const errScanSummary =
      err && typeof err === "object" && "scanSummary" in err ? err.scanSummary : undefined;
    const entry = {
      id: p.id,
      from_sha: p.commit_sha,
      ...(headSha ? { head_sha: headSha } : {}),
      reason: sanitizeFindingSnippet(errMsg, 240),
      ...extractBlockedFindings(err),
    };
    return {
      status: "blocked",
      entry,
      reviewFindings: reviewReportEntries(p.id, errScanSummary ?? scanned),
    };
  } finally {
    if (tmpDest) {
      rmSync(tmpDest, { recursive: true, force: true });
    }
  }
}

/**
 * Non-mutating check of selected providers in a validated lockfile.
 *
 * @param {object} lock parsed providers.lock.json object (never mutated)
 * @param {{ providerId?: string | null, scan?: boolean, scanScriptPath?: string, jobs?: number, fetchImpl?: typeof fetch, nowDate?: Date }} [opts]
 * @returns {Promise<{ report: { schema_version: 2, checked_at: string, updated: Array<Record<string, unknown>>, unchanged: Array<Record<string, unknown>>, blocked: Array<Record<string, unknown>>, review: Array<{ provider: string, path: string, line: number, rule_id: string, line_sha256: string, snippet: string }> }, nextLock: object }>}
 */
export async function checkProviderUpdates(lock, opts = {}) {
  const {
    providerId = null,
    scan = false,
    scanScriptPath = DEFAULT_SCAN_SCRIPT,
    jobs = defaultScanJobs(),
    fetchImpl = globalThis.fetch,
    nowDate = new Date(),
  } = opts;
  validateLockfile(lock);
  const nextLock = structuredClone(lock);
  const selected = selectProviders(nextLock, providerId);

  const report = {
    schema_version: 2,
    checked_at: nowDate.toISOString(),
    updated: [],
    unchanged: [],
    blocked: [],
    review: [],
  };

  for (const p of selected) {
    const res = await checkSingleProviderUpdate(p, {
      scan,
      scanScriptPath,
      jobs,
      fetchImpl,
      nowDate,
    });
    if (res.status === "updated") {
      report.updated.push(res.entry);
      const idx = nextLock.providers.findIndex((item) => item.id === p.id);
      if (idx !== -1) nextLock.providers[idx] = res.provider;
    } else if (res.status === "unchanged") {
      report.unchanged.push(res.entry);
    } else {
      report.blocked.push(res.entry);
    }
    if (res.reviewFindings.length > 0) {
      report.review.push(...res.reviewFindings);
    }
  }

  return { report, nextLock };
}

/**
 * @param {string[]} argv
 * @param {{ fetchImpl?: typeof fetch, scanScriptPath?: string, nowDate?: Date }} [deps] test seams
 *   for every subcommand that fetches or scans (hydrate, verify, check-updates:
 *   GitHub API, tarball download, scanner); production uses the defaults
 */
export async function runCli(argv, deps = {}) {
  const {
    fetchImpl = globalThis.fetch,
    scanScriptPath = DEFAULT_SCAN_SCRIPT,
    nowDate = new Date(),
  } = deps;
  const { cmd, opts } = parseCliArgs(argv);
  if (!cmd || !["hydrate", "verify", "status", "check-updates"].includes(cmd)) {
    throw new Error(
      "usage: sync-providers.mjs <hydrate|verify|status|check-updates> [options]",
    );
  }

  const lock = loadLockfile(opts.lock);
  const selected = selectProviders(lock, opts.provider);

  if (cmd === "status") {
    let anyBad = false;
    for (const p of selected) {
      const st = computePackStatus(p, opts.dest, nowDate);
      const errSuffix = st.error
        ? ` error=${JSON.stringify(st.error)} hint="re-run hydrate --provider ${p.id}"`
        : "";
      console.log(
        `SOLEUR_PROVIDER_PACK_STATUS id=${st.id} commit=${st.commit_sha.slice(0, 12)} days_stale=${st.days_stale} state=${st.state} path=${st.path}${errSuffix}`,
      );
      if (st.state === "corrupt") anyBad = true;
    }
    if (anyBad) process.exitCode = 1;
    return;
  }

  if (cmd === "hydrate") {
    for (const p of selected) {
      const daysStale = computeDaysStale(p.last_verified, nowDate);
      const packDir = join(opts.dest, `${p.id}@${p.commit_sha}`);
      try {
        const res = await hydrateProvider(p, opts.dest, {
          force: opts.force,
          offline: opts.offline,
          scan: opts.scan,
          scanJobs: opts.jobs,
          fetchImpl,
          scanScriptPath,
        });
        const state = stalenessState(daysStale);
        const scanSuffix = res.scanSummary
          ? ` scanned=${res.scanSummary.scanned} review_unpinned=${res.scanSummary.reviewUnpinned} review_pinned=${res.scanSummary.reviewPinned} allowlisted=${res.scanSummary.allowlisted} high_risk=${res.scanSummary.highRisk}`
          : "";
        console.log(
          `SOLEUR_PROVIDER_PACK_STATUS id=${p.id} commit=${p.commit_sha.slice(0, 12)} days_stale=${daysStale} state=${state} cached=${res.cached} files=${res.fileCount} path=${res.packDir}${scanSuffix}`,
        );
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        const state = msg.startsWith("offline_missing:")
          ? "missing"
          : msg.startsWith("offline_corrupt:") || msg.startsWith("sha_mismatch:")
            ? "corrupt"
            : "error";
        console.log(
          `SOLEUR_PROVIDER_PACK_STATUS id=${p.id} commit=${p.commit_sha.slice(0, 12)} days_stale=${daysStale} state=${state} offline=${opts.offline} path=${packDir} reason=${JSON.stringify(msg)}`,
        );
        if (err && typeof err === "object") err.providerId = p.id;
        throw err;
      }
    }
    return;
  }

  if (cmd === "verify") {
    const tmpRoot = mkdtempSync(join(tmpdir(), "soleur-provider-verify-"));
    try {
      for (const p of selected) {
        let res;
        try {
          res = await hydrateProvider(p, tmpRoot, {
            force: true,
            scan: opts.scan,
            scanJobs: opts.jobs,
            fetchImpl,
            scanScriptPath,
          });
        } catch (err) {
          if (err && typeof err === "object") err.providerId = p.id;
          throw err;
        }
        let scanInfo = "";
        if (res.scanSummary) {
          scanInfo = ` scanned=${res.scanSummary.scanned} low_risk=${res.scanSummary.lowRisk} review=${res.scanSummary.review} review_unpinned=${res.scanSummary.reviewUnpinned} review_pinned=${res.scanSummary.reviewPinned} allowlisted=${res.scanSummary.allowlisted} high_risk=${res.scanSummary.highRisk}`;
        }
        console.log(
          `SOLEUR_PROVIDER_VERIFY_OK id=${p.id} commit=${p.commit_sha.slice(0, 12)} files=${res.fileCount} modified=${res.modifiedCount}${scanInfo}`,
        );
      }
    } finally {
      rmSync(tmpRoot, { recursive: true, force: true });
    }
    return;
  }

  if (cmd === "check-updates") {
    const { report, nextLock } = await checkProviderUpdates(lock, {
      providerId: opts.provider,
      scan: opts.scan,
      scanScriptPath,
      jobs: opts.jobs,
      fetchImpl,
      nowDate,
    });

    if (opts.writeLock && report.updated.length > 0) {
      writeLockfileAtomic(opts.lock, nextLock);
    }
    if (opts.reportJson) {
      writeFileSync(opts.reportJson, JSON.stringify(report, null, 2) + "\n", "utf8");
    }
    // One line per unpinned REVIEW finding, beside the summary line (path JSON-quoted, full 64-hex line_sha256).
    for (const r of report.review) {
      console.log(
        `SOLEUR_PROVIDER_REVIEW ${r.provider} ${JSON.stringify(r.path)}:${r.line} ${r.rule_id} ${r.line_sha256}`,
      );
    }
    console.log(
      `SOLEUR_PROVIDER_CHECK_UPDATES updated=${report.updated.length} unchanged=${report.unchanged.length} blocked=${report.blocked.length} review=${report.review.length}`,
    );
  }
}

let isMain = false;
if (process.argv[1]) {
  try {
    isMain = realpathSync(__filename) === realpathSync(resolve(process.argv[1]));
  } catch {
    isMain = import.meta.url === pathToFileURL(resolve(process.argv[1])).href;
  }
}

if (isMain) {
  runCli(process.argv.slice(2)).catch((err) => {
    const msg = err instanceof Error ? err.message : String(err);
    const providerTag =
      err && typeof err === "object" && typeof err.providerId === "string"
        ? ` provider=${err.providerId}`
        : "";
    console.error(`sync-providers error:${providerTag} ${msg}`);
    const diag = extractBlockedFindings(err);
    if (Array.isArray(diag.findings)) {
      for (const f of diag.findings) {
        const allowNote =
          typeof f.allowlistable === "boolean" ? ` allowlistable=${f.allowlistable}` : "";
        console.error(
          `SOLEUR_PROVIDER_FINDING${providerTag} path=${JSON.stringify(f.path)} line=${f.line} rule_id=${f.rule_id} line_sha256=${f.line_sha256}${allowNote} snippet=${JSON.stringify(f.snippet)}`,
        );
      }
      if (diag.findings_truncated) {
        console.error(`SOLEUR_PROVIDER_FINDINGS_TRUNCATED remaining=${diag.findings_truncated}`);
      }
    }
    process.exit(1);
  });
}
