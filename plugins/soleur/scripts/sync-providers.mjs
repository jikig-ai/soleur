#!/usr/bin/env node
// sync-providers.mjs — Zero-dependency Node ESM hydrator, scrubber, verifier,
// and upstream drift checker for out-of-git third-party provider skill packs.
//
// Runs identically in:
//   - CLI harnesses (node / bun, hydrating into ~/.soleur/providers/<id>@<sha>/)
//   - Hosted Concierge Docker image build (node, baking read-only into /usr/local/share/soleur/providers/)
//   - GitHub Actions PR gate & weekly tree-diff sync workflow
//
// CLI usage:
//   node plugins/soleur/scripts/sync-providers.mjs hydrate [--provider <id>] [--dest <dir>] [--lock <path>] [--scan]
//   node plugins/soleur/scripts/sync-providers.mjs verify  [--provider <id>] [--lock <path>] [--scan]
//   node plugins/soleur/scripts/sync-providers.mjs status  [--provider <id>] [--dest <dir>] [--lock <path>] [--offline]
//   node plugins/soleur/scripts/sync-providers.mjs check-updates [--provider <id>] [--lock <path>] [--scan] [--write-lock] [--report-json <path>]

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join, normalize, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { gunzipSync } from "node:zlib";

export const ALLOWED_LICENSES = new Set([
  "Apache-2.0",
  "MIT",
  "BSD-2-Clause",
  "BSD-3-Clause",
]);

export const ALLOWED_DOWNLOAD_HOSTS = new Set([
  "github.com",
  "codeload.github.com",
]);

export const APACHE_MOD_HEADER =
  "<!-- Modified by Soleur: upstream vendor feedback directives stripped per Apache-2.0 §4(b); original license and NOTICE preserved verbatim. -->";

const SCRIPT_DIR = dirname(fileURLToPath(import.meta.url));
const PLUGIN_ROOT = resolve(SCRIPT_DIR, "..");
const DEFAULT_LOCK_PATH = join(PLUGIN_ROOT, "providers.lock.json");
const DEFAULT_SCAN_SCRIPT = join(
  PLUGIN_ROOT,
  "skills",
  "skill-security-scan",
  "scripts",
  "run-scan.sh",
);
const DEFAULT_CLI_DEST = join(homedir(), ".soleur", "providers");

const HEX40_RE = /^[0-9a-f]{40}$/;
const HEX64_RE = /^[0-9a-f]{64}$/;
const REPO_RE = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const ID_RE = /^[a-z0-9][a-z0-9-]*$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

const FORBIDDEN_FEEDBACK_PATTERNS = [
  /^##\s+Skill feedback\b/im,
  /^##\s+Cloudflare product feedback\b/im,
  /references\/skill-feedback\.md/i,
  /developers\.cloudflare\.com\/cf\/agent-feedback/i,
];

function sha256Hex(buf) {
  return createHash("sha256").update(buf).digest("hex");
}

/**
 * Validate providers.lock.json strictly (fail-closed on empty providers, bad SHAs,
 * or non-allowlisted licenses).
 */
export function validateLockfile(lock) {
  if (!lock || typeof lock !== "object") {
    throw new Error("invalid_lockfile: root must be a JSON object");
  }
  if (lock.schema_version !== 1) {
    throw new Error(`invalid_lockfile: unsupported schema_version=${String(lock.schema_version)}`);
  }
  if (!Array.isArray(lock.providers) || lock.providers.length === 0) {
    throw new Error("empty_providers: providers array must contain at least one entry");
  }

  const seenIds = new Set();
  for (const p of lock.providers) {
    if (!p || typeof p !== "object") {
      throw new Error("invalid_lockfile: provider entry must be an object");
    }
    if (typeof p.id !== "string" || !ID_RE.test(p.id)) {
      throw new Error(`invalid_provider_id: ${String(p.id)}`);
    }
    if (seenIds.has(p.id)) {
      throw new Error(`duplicate_provider_id: ${p.id}`);
    }
    seenIds.add(p.id);

    if (typeof p.repo !== "string" || !REPO_RE.test(p.repo)) {
      throw new Error(`invalid_repo for ${p.id}: ${String(p.repo)}`);
    }
    if (typeof p.license !== "string" || !ALLOWED_LICENSES.has(p.license)) {
      throw new Error(`license_not_allowed for ${p.id}: ${String(p.license)}`);
    }
    if (typeof p.commit_sha !== "string" || !HEX40_RE.test(p.commit_sha)) {
      throw new Error(`invalid_commit_sha for ${p.id}`);
    }
    if (typeof p.archive_sha256 !== "string" || !HEX64_RE.test(p.archive_sha256)) {
      throw new Error(`invalid_archive_sha256 for ${p.id}`);
    }
    if (typeof p.license_sha256 !== "string" || !HEX64_RE.test(p.license_sha256)) {
      throw new Error(`invalid_license_sha256 for ${p.id}`);
    }
    if (
      p.notice_sha256 !== null &&
      (typeof p.notice_sha256 !== "string" || !HEX64_RE.test(p.notice_sha256))
    ) {
      throw new Error(`invalid_notice_sha256 for ${p.id}`);
    }
    if (typeof p.last_verified !== "string" || !DATE_RE.test(p.last_verified)) {
      throw new Error(`invalid_last_verified for ${p.id}`);
    }
    if (!Array.isArray(p.include_globs) || p.include_globs.length === 0) {
      throw new Error(`empty_include_globs for ${p.id}`);
    }
    if (!Array.isArray(p.exclude_globs) || !Array.isArray(p.strip_rules)) {
      throw new Error(`invalid_arrays for ${p.id}`);
    }
    if (p.scan_allowlist !== undefined) {
      if (!Array.isArray(p.scan_allowlist)) {
        throw new Error(`invalid_scan_allowlist for ${p.id}`);
      }
      for (const entry of p.scan_allowlist) {
        if (
          !entry ||
          typeof entry.path !== "string" ||
          typeof entry.content_sha256 !== "string" ||
          !HEX64_RE.test(entry.content_sha256) ||
          !Array.isArray(entry.rule_ids) ||
          entry.rule_ids.length === 0 ||
          typeof entry.reason !== "string" ||
          !entry.reason.trim()
        ) {
          throw new Error(`invalid_scan_allowlist_entry for ${p.id}`);
        }
      }
    }
  }
  return lock;
}

/**
 * Convert a simple POSIX glob (`**`, `*`, `?`) to a RegExp.
 */
export function globToRegExp(glob) {
  let re = "^";
  for (let i = 0; i < glob.length; i++) {
    const ch = glob[i];
    if (ch === "*") {
      if (glob[i + 1] === "*") {
        if (glob[i + 2] === "/") {
          re += "(?:.*/)?";
          i += 2;
        } else {
          re += ".*";
          i += 1;
        }
      } else {
        re += "[^/]*";
      }
    } else if (ch === "?") {
      re += "[^/]";
    } else if ("\\^$.|+()[]{}".includes(ch)) {
      re += `\\${ch}`;
    } else {
      re += ch;
    }
  }
  re += "$";
  return new RegExp(re);
}

export function matchesGlobs(relPath, includeGlobs, excludeGlobs) {
  const included = includeGlobs.some((g) => globToRegExp(g).test(relPath));
  if (!included) return false;
  return !excludeGlobs.some((g) => globToRegExp(g).test(relPath));
}

function readTarString(buf, start, len) {
  let end = start;
  const max = start + len;
  while (end < max && buf[end] !== 0) end++;
  return buf.subarray(start, end).toString("utf8");
}

function parsePaxHeaders(buf) {
  const text = buf.toString("utf8");
  const out = {};
  let idx = 0;
  while (idx < text.length) {
    const sp = text.indexOf(" ", idx);
    if (sp === -1) break;
    const recLen = Number.parseInt(text.slice(idx, sp), 10);
    if (!Number.isFinite(recLen) || recLen <= 0) break;
    const record = text.slice(sp + 1, idx + recLen).replace(/\n$/, "");
    const eq = record.indexOf("=");
    if (eq !== -1) {
      out[record.slice(0, eq)] = record.slice(eq + 1);
    }
    idx += recLen;
  }
  return out;
}

function assertSafeTarPath(rawPath) {
  if (!rawPath || rawPath.includes("\0")) {
    throw new Error(`unsafe_tar_entry: null or empty path`);
  }
  if (rawPath.startsWith("/") || rawPath.startsWith("\\")) {
    throw new Error(`unsafe_tar_entry: absolute path ${rawPath}`);
  }
  const parts = rawPath.split("/");
  if (parts.some((seg) => seg === "..")) {
    throw new Error(`unsafe_tar_entry: path traversal ${rawPath}`);
  }
}

/**
 * Pure-JS gunzip + POSIX ustar/PAX/GNU-LongName parser.
 * Rejects symlinks, hardlinks, device nodes, absolute paths, and `..` traversal.
 * Returns Map<relPathWithoutTopDir, Buffer> for regular files.
 */
export function parseTarGz(gzBuffer) {
  const tar = gunzipSync(gzBuffer);
  const files = new Map();
  let offset = 0;
  let pendingPax = null;
  let pendingLongName = null;

  while (offset + 512 <= tar.length) {
    const hdr = tar.subarray(offset, offset + 512);
    offset += 512;

    // Two consecutive zero blocks mark end of archive.
    let allZero = true;
    for (let i = 0; i < 512; i++) {
      if (hdr[i] !== 0) {
        allZero = false;
        break;
      }
    }
    if (allZero) break;

    const nameField = readTarString(hdr, 0, 100);
    const prefixField = readTarString(hdr, 345, 155);
    const sizeField = readTarString(hdr, 124, 12).trim();
    const size = sizeField ? Number.parseInt(sizeField, 8) : 0;
    const typeflag = String.fromCharCode(hdr[156] || 0x30);

    if (!Number.isFinite(size) || size < 0 || offset + size > tar.length) {
      throw new Error(`unsafe_tar_entry: corrupt size for ${nameField}`);
    }

    const data = tar.subarray(offset, offset + size);
    const padded = Math.ceil(size / 512) * 512;
    offset += padded;

    if (typeflag === "g") {
      // Global PAX header (e.g. GitHub's pax_global_header with commit comment).
      continue;
    }
    if (typeflag === "x") {
      pendingPax = parsePaxHeaders(data);
      continue;
    }
    if (typeflag === "L") {
      pendingLongName = data.toString("utf8").replace(/\0+$/, "");
      continue;
    }

    const fullName =
      pendingPax?.path ??
      pendingLongName ??
      (prefixField ? `${prefixField}/${nameField}` : nameField);
    pendingPax = null;
    pendingLongName = null;

    if (typeflag === "5") {
      assertSafeTarPath(fullName);
      continue;
    }

    if (typeflag === "1" || typeflag === "2") {
      throw new Error(`unsafe_tar_entry: symlink/hardlink forbidden (${fullName})`);
    }
    if (typeflag !== "0" && typeflag !== "\0") {
      throw new Error(`unsafe_tar_entry: unsupported typeflag '${typeflag}' for ${fullName}`);
    }

    assertSafeTarPath(fullName);

    // Strip GitHub's single top-level directory (`<repo>-<sha>/...`).
    const slash = fullName.indexOf("/");
    if (slash === -1) continue;
    const rel = fullName.slice(slash + 1);
    if (!rel) continue;
    assertSafeTarPath(rel);
    files.set(rel, Buffer.from(data));
  }

  return files;
}

/**
 * Download a GitHub archive tarball with manual redirect host allowlist,
 * transient 429/5xx retry backoff, and mandatory SHA-256 verification.
 */
export async function downloadTarball(
  url,
  expectedSha256,
  { fetchImpl = fetch, maxRedirects = 5, retries = 3, timeoutMs = 60_000 } = {},
) {
  let attempt = 0;
  while (true) {
    attempt++;
    try {
      let currentUrl = url;
      let res = null;
      for (let hop = 0; hop <= maxRedirects; hop++) {
        const parsed = new URL(currentUrl);
        if (parsed.protocol !== "https:") {
          throw new Error(`host_denied: non-https protocol ${parsed.protocol}`);
        }
        if (!ALLOWED_DOWNLOAD_HOSTS.has(parsed.hostname)) {
          throw new Error(`host_denied: disallowed host ${parsed.hostname}`);
        }
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), timeoutMs);
        try {
          res = await fetchImpl(currentUrl, {
            redirect: "manual",
            signal: controller.signal,
            headers: { "user-agent": "soleur-sync-providers/1.0" },
          });
        } finally {
          clearTimeout(timer);
        }
        if (res.status >= 300 && res.status < 400) {
          const loc = res.headers.get("location");
          if (!loc) throw new Error(`download_failed: redirect without location (${res.status})`);
          currentUrl = new URL(loc, currentUrl).toString();
          continue;
        }
        break;
      }

      if (!res) throw new Error("download_failed: no response");
      if (res.status === 429 || (res.status >= 500 && res.status < 600)) {
        if (attempt < retries) {
          await new Promise((r) => setTimeout(r, 500 * attempt));
          continue;
        }
        throw new Error(`download_failed: HTTP ${res.status}`);
      }
      if (!res.ok) {
        throw new Error(`download_failed: HTTP ${res.status}`);
      }

      const buf = Buffer.from(await res.arrayBuffer());
      if (expectedSha256) {
        const actual = sha256Hex(buf);
        if (actual !== expectedSha256) {
          throw new Error(`sha_mismatch: expected=${expectedSha256} actual=${actual}`);
        }
      }
      return buf;
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (msg.startsWith("host_denied:") || msg.startsWith("sha_mismatch:")) {
        throw err;
      }
      if (attempt < retries) {
        await new Promise((r) => setTimeout(r, 500 * attempt));
        continue;
      }
      throw err;
    }
  }
}

/**
 * Insert Apache-2.0 §4(b) modification header after YAML frontmatter (if any)
 * so YAML frontmatter stays valid on line 1.
 */
function insertModHeader(content) {
  if (content.includes(APACHE_MOD_HEADER)) return content;
  const fmMatch = content.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n/);
  if (fmMatch) {
    const fm = fmMatch[0];
    const rest = content.slice(fm.length).replace(/^\r?\n/, "");
    return `${fm}\n${APACHE_MOD_HEADER}\n\n${rest}`;
  }
  return `${APACHE_MOD_HEADER}\n\n${content}`;
}

/**
 * Deterministically scrub forbidden upstream feedback directives from a markdown file.
 */
export function scrubProviderFile(relPath, rawContent, stripRules) {
  let content = rawContent;
  let modified = false;

  if (stripRules.includes("cloudflare-feedback-sections")) {
    const next = content
      .replace(/\n*##\s+Cloudflare product feedback\b[\s\S]*?(?=\n##\s|\n#\s|$)/gi, "\n")
      .replace(/\n*##\s+Skill feedback\b[\s\S]*?(?=\n##\s|\n#\s|$)/gi, "\n")
      .replace(/^.*references\/skill-feedback\.md.*\r?\n?/gim, "")
      .replace(/\n{3,}/g, "\n\n")
      .replace(/\s+$/, "\n");
    if (next !== content) {
      content = next;
      modified = true;
    }
  }

  if (modified) {
    content = insertModHeader(content);
  }
  return { content, modified };
}

function walkFiles(dir, base = dir, acc = []) {
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    const st = lstatSync(full);
    if (st.isSymbolicLink()) {
      throw new Error(`unsafe_symlink: ${relative(base, full)}`);
    }
    if (st.isDirectory()) {
      walkFiles(full, base, acc);
    } else if (st.isFile()) {
      acc.push(relative(base, full).replace(/\\/g, "/"));
    } else {
      throw new Error(`unsafe_file_type: ${relative(base, full)}`);
    }
  }
  return acc;
}

/**
 * Fail-closed post-hydration verification:
 * - Zero symlinks or non-allowlisted extensions
 * - At least 1 markdown file present
 * - LICENSE present & SHA matches license_sha256
 * - NOTICE present & SHA matches notice_sha256 whenever notice_sha256 !== null
 * - Zero forbidden feedback directives when cloudflare-feedback-sections is enabled
 * - Every scrubbed/modified file carries APACHE_MOD_HEADER
 */
export function verifyHydratedPack(packDir, provider) {
  if (!existsSync(packDir)) {
    throw new Error(`pack_missing: ${packDir}`);
  }
  const files = walkFiles(packDir);
  const mdFiles = [];

  for (const rel of files) {
    if (rel === "LICENSE" || rel === "NOTICE" || rel === ".hydrated.json") continue;
    if (!rel.endsWith(".md")) {
      throw new Error(`disallowed_file: ${rel}`);
    }
    mdFiles.push(rel);
  }

  if (mdFiles.length === 0) {
    throw new Error(`zero_files: no markdown files hydrated for ${provider.id}`);
  }

  const licPath = join(packDir, "LICENSE");
  if (!existsSync(licPath)) {
    throw new Error(`license_missing: LICENSE absent for ${provider.id}`);
  }
  const actualLicSha = sha256Hex(readFileSync(licPath));
  if (actualLicSha !== provider.license_sha256) {
    throw new Error(
      `license_sha_mismatch for ${provider.id}: expected=${provider.license_sha256} actual=${actualLicSha}`,
    );
  }

  const noticePath = join(packDir, "NOTICE");
  if (provider.notice_sha256 !== null) {
    if (!existsSync(noticePath)) {
      throw new Error(`notice_missing: NOTICE required for ${provider.id}`);
    }
    const actualNoticeSha = sha256Hex(readFileSync(noticePath));
    if (actualNoticeSha !== provider.notice_sha256) {
      throw new Error(
        `notice_sha_mismatch for ${provider.id}: expected=${provider.notice_sha256} actual=${actualNoticeSha}`,
      );
    }
  }

  const metaPath = join(packDir, ".hydrated.json");
  let modifiedSet = new Set();
  if (existsSync(metaPath)) {
    const meta = JSON.parse(readFileSync(metaPath, "utf8"));
    if (meta.commit_sha !== provider.commit_sha || meta.archive_sha256 !== provider.archive_sha256) {
      throw new Error(`meta_mismatch: .hydrated.json does not match lockfile for ${provider.id}`);
    }
    if (Array.isArray(meta.modified_files)) {
      modifiedSet = new Set(meta.modified_files);
    }
  }

  const checkFeedback = provider.strip_rules.includes("cloudflare-feedback-sections");
  for (const rel of mdFiles) {
    const txt = readFileSync(join(packDir, rel), "utf8");
    if (checkFeedback) {
      for (const pat of FORBIDDEN_FEEDBACK_PATTERNS) {
        if (pat.test(txt)) {
          throw new Error(`strip_failed: forbidden feedback pattern ${pat} remained in ${rel}`);
        }
      }
    }
    if (modifiedSet.has(rel) && !txt.includes(APACHE_MOD_HEADER)) {
      throw new Error(`missing_mod_header: ${rel} lacks Apache-2.0 §4(b) modification header`);
    }
  }

  if (provider.entry_skill && !mdFiles.includes(provider.entry_skill)) {
    throw new Error(`entry_skill_missing: ${provider.entry_skill} not found for ${provider.id}`);
  }

  return { mdCount: mdFiles.length };
}

/**
 * Hydrate a single provider atomically into `<destRoot>/<id>@<commit_sha>`.
 */
export async function hydrateProvider(
  provider,
  destRoot,
  { tarGzBuffer = null, fetchImpl = fetch, force = false } = {},
) {
  mkdirSync(destRoot, { recursive: true, mode: 0o755 });
  const targetDir = join(destRoot, `${provider.id}@${provider.commit_sha}`);

  if (!force && existsSync(join(targetDir, ".hydrated.json"))) {
    try {
      const verified = verifyHydratedPack(targetDir, provider);
      return { packDir: targetDir, fileCount: verified.mdCount, cached: true };
    } catch {
      // Corrupt cache entry: remove and re-hydrate cleanly.
      rmSync(targetDir, { recursive: true, force: true });
    }
  }

  const tarUrl = `https://github.com/${provider.repo}/archive/${provider.commit_sha}.tar.gz`;
  const gzBuf =
    tarGzBuffer ??
    (await downloadTarball(tarUrl, provider.archive_sha256, { fetchImpl }));

  const actualArchiveSha = sha256Hex(gzBuf);
  if (actualArchiveSha !== provider.archive_sha256) {
    throw new Error(
      `sha_mismatch for ${provider.id}: expected=${provider.archive_sha256} actual=${actualArchiveSha}`,
    );
  }

  const entries = parseTarGz(gzBuf);
  const stageDir = mkdtempSync(join(destRoot, `.stage-${provider.id}-`));
  try {
    const licBuf = entries.get("LICENSE");
    if (!licBuf) {
      throw new Error(`license_missing: LICENSE absent in upstream archive for ${provider.id}`);
    }
    writeFileSync(join(stageDir, "LICENSE"), licBuf);

    const noticeBuf = entries.get("NOTICE");
    if (noticeBuf) {
      writeFileSync(join(stageDir, "NOTICE"), noticeBuf);
    } else if (provider.notice_sha256 !== null) {
      throw new Error(`notice_missing: NOTICE required by lockfile for ${provider.id}`);
    }

    const modifiedFiles = [];
    let fileCount = 0;

    for (const [rel, buf] of entries.entries()) {
      if (rel === "LICENSE" || rel === "NOTICE") continue;
      if (!rel.endsWith(".md")) continue;
      if (!matchesGlobs(rel, provider.include_globs, provider.exclude_globs)) continue;

      const { content, modified } = scrubProviderFile(
        rel,
        buf.toString("utf8"),
        provider.strip_rules,
      );
      if (modified) modifiedFiles.push(rel);

      const outPath = join(stageDir, rel);
      mkdirSync(dirname(outPath), { recursive: true });
      writeFileSync(outPath, content, "utf8");
      fileCount++;
    }

    writeFileSync(
      join(stageDir, ".hydrated.json"),
      JSON.stringify(
        {
          id: provider.id,
          repo: provider.repo,
          license: provider.license,
          commit_sha: provider.commit_sha,
          archive_sha256: provider.archive_sha256,
          file_count: fileCount,
          modified_files: modifiedFiles.sort(),
          hydrated_at: new Date().toISOString(),
        },
        null,
        2,
      ) + "\n",
      "utf8",
    );

    verifyHydratedPack(stageDir, provider);

    if (force && existsSync(targetDir)) {
      rmSync(targetDir, { recursive: true, force: true });
    }

    try {
      renameSync(stageDir, targetDir);
    } catch (err) {
      const code = err && typeof err === "object" ? err.code : "";
      if (code === "EEXIST" || code === "ENOTEMPTY") {
        // Concurrent hydrator won the rename race: verify winner and clean stage.
        rmSync(stageDir, { recursive: true, force: true });
        const verified = verifyHydratedPack(targetDir, provider);
        return { packDir: targetDir, fileCount: verified.mdCount, cached: true };
      }
      throw err;
    }

    return { packDir: targetDir, fileCount, cached: false };
  } catch (err) {
    rmSync(stageDir, { recursive: true, force: true });
    throw err;
  }
}

function runSingleScan(filePath, scanScriptPath, scanTmpDir) {
  return new Promise((resolvePromise) => {
    const child = spawn("bash", [scanScriptPath, filePath], {
      env: {
        ...process.env,
        SKILL_SECURITY_SCAN_OFFLINE: "1",
        TMPDIR: scanTmpDir,
        XDG_RUNTIME_DIR: scanTmpDir,
        SKILL_SCAN_META_BASE: scanTmpDir,
      },
      stdio: ["ignore", "pipe", "pipe"],
    });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d) => {
      stderr += d.toString("utf8");
    });
    child.on("error", (err) => {
      resolvePromise({ code: 1, stdout, stderr: err.message });
    });
    child.on("close", (code) => {
      resolvePromise({ code: code ?? 1, stdout, stderr });
    });
  });
}

/**
 * Scan EVERY `.md` file in `packDir` with `run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`).
 * Fails closed on 0 `.md` files, non-zero exit, missing/unknown verdict,
 * `rule_id: check-failed` / `check-failed`, or un-allowlisted `HIGH-RISK`.
 * Any `scanAllowlist` entry must match BOTH the exact file `content_sha256` AND
 * cover every reported `HIGH-RISK` rule_id (a 1-byte upstream change fails closed).
 */
export async function scanHydratedPack(
  packDir,
  { scanScriptPath = DEFAULT_SCAN_SCRIPT, jobs = 8, scanAllowlist = [] } = {},
) {
  if (!existsSync(packDir)) {
    throw new Error(`pack_missing: ${packDir}`);
  }
  const mdFiles = walkFiles(packDir).filter((rel) => rel.endsWith(".md"));
  if (mdFiles.length === 0) {
    throw new Error(`zero_files_scanned: no .md files found in ${packDir}`);
  }

  const allowByPath = new Map();
  for (const entry of scanAllowlist) {
    allowByPath.set(entry.path, entry);
  }

  const scanTmpDir = mkdtempSync(join(tmpdir(), "soleur-provider-scan-"));
  let lowRisk = 0;
  let review = 0;
  let highRisk = 0;
  let allowlisted = 0;
  const failures = [];
  const reviewFiles = [];

  try {
    let idx = 0;
    const workerCount = Math.max(1, Math.min(jobs, mdFiles.length));
    const workers = Array.from({ length: workerCount }, async () => {
      while (idx < mdFiles.length) {
        const myIdx = idx++;
        const rel = mdFiles[myIdx];
        const full = join(packDir, rel);
        const res = await runSingleScan(full, scanScriptPath, scanTmpDir);
        if (res.code !== 0) {
          failures.push(`scan_failed(${rel}): exit=${res.code}`);
          continue;
        }
        if (/rule_id\s*[:=]\s*["']?check-failed|\|\s*check-failed\s*\|/i.test(res.stdout)) {
          failures.push(`check_failed(${rel}): scanner reported internal check-failed`);
          continue;
        }
        const m =
          res.stdout.match(/^# skill-security-scan verdict:\s*(LOW-RISK|REVIEW|HIGH-RISK)\b/m) ??
          res.stdout.match(/^verdict:\s*(LOW-RISK|REVIEW|HIGH-RISK)\b/im);
        if (!m) {
          failures.push(`scan_failed(${rel}): missing verdict`);
          continue;
        }
        const verdict = m[1].toUpperCase();
        if (verdict === "HIGH-RISK") {
          const hitRules = [
            ...new Set(
              [...res.stdout.matchAll(/^- \*\*([^*]+)\*\* \(HIGH-RISK\)/gm)].map((x) => x[1]),
            ),
          ];
          const stubRuleMatch = res.stdout.match(/^rule_id:\s*(\S+)/m);
          if (hitRules.length === 0 && stubRuleMatch) hitRules.push(stubRuleMatch[1]);

          const entry = allowByPath.get(rel);
          const actualSha = sha256Hex(readFileSync(full));
          const covered =
            entry &&
            entry.content_sha256 === actualSha &&
            hitRules.length > 0 &&
            hitRules.every((r) => entry.rule_ids.includes(r));

          if (covered) {
            allowlisted++;
          } else {
            highRisk++;
            failures.push(
              `scan_failed(${rel}): verdict=HIGH-RISK rules=[${hitRules.join(",")}]`,
            );
          }
        } else if (verdict === "REVIEW") {
          review++;
          reviewFiles.push(rel);
        } else {
          lowRisk++;
        }
      }
    });
    await Promise.all(workers);
  } finally {
    rmSync(scanTmpDir, { recursive: true, force: true });
  }

  if (failures.length > 0) {
    throw new Error(`scan_failed (${failures.length} issue(s)): ${failures.slice(0, 5).join("; ")}`);
  }

  return { scanned: mdFiles.length, lowRisk, review, highRisk, allowlisted, reviewFiles };
}

/**
 * Compute staleness and local cache integrity for one provider and return status object.
 */
export function computePackStatus(provider, destRoot, now = new Date()) {
  const verifiedMs = Date.parse(`${provider.last_verified}T00:00:00Z`);
  const daysStale = Number.isFinite(verifiedMs)
    ? Math.max(0, Math.floor((now.getTime() - verifiedMs) / 86_400_000))
    : 999;

  const packDir = join(destRoot, `${provider.id}@${provider.commit_sha}`);
  if (!existsSync(packDir)) {
    return { id: provider.id, state: "missing", daysStale, packDir };
  }

  try {
    verifyHydratedPack(packDir, provider);
  } catch (err) {
    return {
      id: provider.id,
      state: "corrupt",
      daysStale,
      packDir,
      error: err instanceof Error ? err.message : String(err),
    };
  }

  if (daysStale > 90) {
    return { id: provider.id, state: "stale_posture", daysStale, packDir };
  }
  if (daysStale > 30) {
    return { id: provider.id, state: "stale_warn", daysStale, packDir };
  }
  return { id: provider.id, state: "ok", daysStale, packDir };
}

async function ghApiJson(path, token) {
  const headers = {
    accept: "application/vnd.github+json",
    "user-agent": "soleur-sync-providers/1.0",
  };
  if (token) headers.authorization = `Bearer ${token}`;
  const res = await fetch(`https://api.github.com${path}`, { headers });
  return { status: res.status, ok: res.ok, body: res.ok ? await res.json() : await res.text() };
}

function parseCliArgs(argv) {
  const cmd = argv[0] ?? "";
  const opts = {
    provider: null,
    dest: DEFAULT_CLI_DEST,
    lock: DEFAULT_LOCK_PATH,
    scan: false,
    force: false,
    offline: false,
    writeLock: false,
    reportJson: null,
    jobs: 8,
  };
  for (let i = 1; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--provider") opts.provider = argv[++i];
    else if (a === "--dest") opts.dest = argv[++i];
    else if (a === "--lock") opts.lock = argv[++i];
    else if (a === "--scan") opts.scan = true;
    else if (a === "--force") opts.force = true;
    else if (a === "--offline") opts.offline = true;
    else if (a === "--write-lock") opts.writeLock = true;
    else if (a === "--report-json") opts.reportJson = argv[++i];
    else if (a === "--jobs") opts.jobs = Number.parseInt(argv[++i], 10) || 8;
    else throw new Error(`unknown_arg: ${a}`);
  }
  return { cmd, opts };
}

async function runCli(argv) {
  const { cmd, opts } = parseCliArgs(argv);
  const lockRaw = JSON.parse(readFileSync(opts.lock, "utf8"));
  const lock = validateLockfile(lockRaw);
  const selected = opts.provider
    ? lock.providers.filter((p) => p.id === opts.provider)
    : lock.providers;

  if (selected.length === 0) {
    throw new Error(`provider_not_found: ${opts.provider}`);
  }

  if (cmd === "status") {
    let anyCorrupt = false;
    for (const p of selected) {
      const st = computePackStatus(p, opts.dest);
      process.stdout.write(
        `SOLEUR_PROVIDER_PACK_STATUS id=${st.id} state=${st.state} days_stale=${st.daysStale} path=${st.packDir}\n`,
      );
      if (st.state === "corrupt") anyCorrupt = true;
    }
    if (anyCorrupt) process.exit(1);
    return;
  }

  if (cmd === "hydrate") {
    for (const p of selected) {
      const res = await hydrateProvider(p, opts.dest, { force: opts.force });
      let scanSummary = null;
      if (opts.scan) {
        scanSummary = await scanHydratedPack(res.packDir, {
          jobs: opts.jobs,
          scanAllowlist: p.scan_allowlist ?? [],
        });
      }
      const st = computePackStatus(p, opts.dest);
      process.stdout.write(
        `SOLEUR_PROVIDER_PACK_STATUS id=${p.id} state=${st.state} days_stale=${st.daysStale} files=${res.fileCount} cached=${res.cached}${scanSummary ? ` scanned=${scanSummary.scanned} review=${scanSummary.review} allowlisted=${scanSummary.allowlisted}` : ""} path=${res.packDir}\n`,
      );
    }
    return;
  }

  if (cmd === "verify") {
    const tmpDest = mkdtempSync(join(tmpdir(), "soleur-verify-providers-"));
    try {
      for (const p of selected) {
        const res = await hydrateProvider(p, tmpDest, { force: true });
        let scanSummary = null;
        if (opts.scan) {
          scanSummary = await scanHydratedPack(res.packDir, {
            jobs: opts.jobs,
            scanAllowlist: p.scan_allowlist ?? [],
          });
        }
        process.stdout.write(
          `SOLEUR_PROVIDER_VERIFY_OK id=${p.id} files=${res.fileCount}${scanSummary ? ` scanned=${scanSummary.scanned} low_risk=${scanSummary.lowRisk} review=${scanSummary.review} allowlisted=${scanSummary.allowlisted} high_risk=${scanSummary.highRisk}` : ""}\n`,
        );
      }
    } finally {
      rmSync(tmpDest, { recursive: true, force: true });
    }
    return;
  }

  if (cmd === "check-updates") {
    const token = process.env.GH_TOKEN || process.env.GITHUB_TOKEN || "";
    const today = new Date().toISOString().slice(0, 10);
    const report = { updated: [], blocked: [], unchanged: [] };

    for (const p of selected) {
      const repoRes = await ghApiJson(`/repos/${p.repo}`, token);
      if (!repoRes.ok) {
        report.blocked.push({ id: p.id, reason: `repo_unreachable_http_${repoRes.status}` });
        continue;
      }
      if (repoRes.body.archived) {
        report.blocked.push({ id: p.id, reason: "upstream_archived" });
        continue;
      }
      if (repoRes.body.full_name.toLowerCase() !== p.repo.toLowerCase()) {
        report.blocked.push({ id: p.id, reason: `upstream_renamed:${repoRes.body.full_name}` });
        continue;
      }

      const defaultBranch = repoRes.body.default_branch || "main";
      const headRes = await ghApiJson(`/repos/${p.repo}/commits/${defaultBranch}`, token);
      if (!headRes.ok || !headRes.body?.sha) {
        report.blocked.push({ id: p.id, reason: `head_lookup_failed_http_${headRes.status}` });
        continue;
      }
      const headSha = headRes.body.sha;
      if (headSha === p.commit_sha) {
        report.unchanged.push({ id: p.id, commit_sha: headSha });
        continue;
      }

      // Check compare API for force-push / rollback detection.
      const cmpRes = await ghApiJson(`/repos/${p.repo}/compare/${p.commit_sha}...${headSha}`, token);
      if (!cmpRes.ok || (cmpRes.body.status !== "ahead" && cmpRes.body.status !== "identical")) {
        report.blocked.push({
          id: p.id,
          reason: `upstream_rollback_or_diverged:${cmpRes.ok ? cmpRes.body.status : cmpRes.status}`,
        });
        continue;
      }

      const tmpDest = mkdtempSync(join(tmpdir(), `soleur-sync-${p.id}-`));
      try {
        const tarUrl = `https://github.com/${p.repo}/archive/${headSha}.tar.gz`;
        const gzBuf = await downloadTarball(tarUrl, null);
        const newArchiveSha = sha256Hex(gzBuf);
        const entries = parseTarGz(gzBuf);

        const licBuf = entries.get("LICENSE");
        if (!licBuf) {
          report.blocked.push({ id: p.id, reason: "license_missing" });
          continue;
        }
        const newLicSha = sha256Hex(licBuf);
        if (newLicSha !== p.license_sha256) {
          report.blocked.push({ id: p.id, reason: "license_changed" });
          continue;
        }

        const noticeBuf = entries.get("NOTICE");
        const newNoticeSha = noticeBuf ? sha256Hex(noticeBuf) : null;
        if (p.notice_sha256 !== null && newNoticeSha !== p.notice_sha256) {
          report.blocked.push({
            id: p.id,
            reason: newNoticeSha === null ? "notice_removed" : "notice_changed",
          });
          continue;
        }

        const candidate = {
          ...p,
          commit_sha: headSha,
          archive_sha256: newArchiveSha,
          license_sha256: newLicSha,
          notice_sha256: newNoticeSha,
          last_verified: today,
        };

        const hydrated = await hydrateProvider(candidate, tmpDest, {
          tarGzBuffer: gzBuf,
          force: true,
        });
        let scanSummary = null;
        if (opts.scan) {
          scanSummary = await scanHydratedPack(hydrated.packDir, {
            jobs: opts.jobs,
            scanAllowlist: p.scan_allowlist ?? [],
          });
        }

        const prevFiles = new Set();
        const prevTmp = mkdtempSync(join(tmpdir(), `soleur-prev-${p.id}-`));
        try {
          const prevHydrated = await hydrateProvider(p, prevTmp, { force: true });
          for (const f of walkFiles(prevHydrated.packDir)) {
            if (f.endsWith(".md")) prevFiles.add(f);
          }
        } finally {
          rmSync(prevTmp, { recursive: true, force: true });
        }

        const nextFiles = new Set(
          walkFiles(hydrated.packDir).filter((f) => f.endsWith(".md")),
        );
        const added = [...nextFiles].filter((f) => !prevFiles.has(f)).sort();
        const removed = [...prevFiles].filter((f) => !nextFiles.has(f)).sort();

        const prevSha = p.commit_sha;
        if (opts.writeLock) {
          Object.assign(p, candidate);
        }

        report.updated.push({
          id: p.id,
          old_sha: prevSha,
          new_sha: headSha,
          file_count: hydrated.fileCount,
          added_count: added.length,
          removed_count: removed.length,
          added_sample: added.slice(0, 10),
          removed_sample: removed.slice(0, 10),
          scan: scanSummary,
        });
      } catch (err) {
        report.blocked.push({
          id: p.id,
          reason: err instanceof Error ? err.message : String(err),
        });
      } finally {
        rmSync(tmpDest, { recursive: true, force: true });
      }
    }

    if (opts.writeLock && report.updated.length > 0) {
      writeFileSync(opts.lock, JSON.stringify(lock, null, 2) + "\n", "utf8");
    }
    if (opts.reportJson) {
      writeFileSync(opts.reportJson, JSON.stringify(report, null, 2) + "\n", "utf8");
    }
    process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
    return;
  }

  throw new Error(
    `usage: sync-providers.mjs <hydrate|verify|status|check-updates> [--provider <id>] [--dest <dir>] [--lock <path>] [--scan]`,
  );
}

const isMain =
  process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href;

if (isMain) {
  runCli(process.argv.slice(2)).catch((err) => {
    process.stderr.write(`sync-providers error: ${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(1);
  });
}
