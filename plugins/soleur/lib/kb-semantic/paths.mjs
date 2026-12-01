import { spawnSync } from "node:child_process";
import {
  chmodSync,
  closeSync,
  constants,
  fdatasyncSync,
  fstatSync,
  lstatSync,
  mkdirSync,
  openSync,
  readdirSync,
  readFileSync,
  realpathSync,
  writeSync,
} from "node:fs";
import path from "node:path";

export const SCOPE_PREFIXES = Object.freeze({
  learnings: "knowledge-base/project/learnings/",
  adrs: "knowledge-base/engineering/architecture/decisions/",
  specs: "knowledge-base/project/specs/",
  all: "knowledge-base/",
});

export class KbSemanticError extends Error {
  constructor(code, message) {
    super(`${code}: ${message}`);
    this.name = "KbSemanticError";
    this.code = code;
  }
}

export function getScopeRange(scope = "all") {
  if (!Object.hasOwn(SCOPE_PREFIXES, scope)) {
    throw new KbSemanticError("E_INVALID_SCOPE", "unsupported retrieval scope");
  }
  const prefix = SCOPE_PREFIXES[scope];
  // Prefix always ends with "/"; next ASCII char is "0" (47 + 1 = 48).
  const upperBound = prefix.slice(0, -1) + String.fromCharCode(prefix.charCodeAt(prefix.length - 1) + 1);
  return { prefix, upperBound };
}

function assertContained(realRoot, targetPath) {
  const realTarget = realpathSync(targetPath);
  if (realTarget !== realRoot && !realTarget.startsWith(realRoot + path.sep)) {
    throw new KbSemanticError("E_OUTSIDE_WORKSPACE", "resolved path escapes workspace root");
  }
  return realTarget;
}

function assertNotSymlinkIfExists(targetPath) {
  try {
    const st = lstatSync(targetPath);
    if (st.isSymbolicLink()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused");
    }
    return st;
  } catch (err) {
    if (err && err.code === "ENOENT") return null;
    if (err instanceof KbSemanticError) throw err;
    throw err;
  }
}

/**
 * Strip all GIT_* environment variables by prefix (never a hardcoded list)
 * so parent git hooks cannot redirect repo probes.
 */
function buildCleanGitEnv() {
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (k.startsWith("GIT_")) continue;
    if (v !== undefined) env[k] = v;
  }
  return env;
}

/**
 * Returns true ONLY for bare git repositories or paths inside `.git`.
 * Plain non-git directories return false so standalone fixtures work cleanly.
 */
export function isBareGitRepo(workspaceRoot) {
  try {
    const res = spawnSync(
      "git",
      ["-C", workspaceRoot, "rev-parse", "--is-bare-repository", "--is-inside-git-dir"],
      { encoding: "utf8", env: buildCleanGitEnv(), timeout: 5_000 },
    );
    if (res.error || res.status !== 0) return false;
    const lines = (res.stdout || "")
      .trim()
      .split(/\r?\n/)
      .map((s) => s.trim());
    return lines[0] === "true" || lines[1] === "true";
  } catch {
    return false;
  }
}

export function resolveCachePaths(workspaceRoot) {
  if (typeof workspaceRoot !== "string" || workspaceRoot.trim() === "" || workspaceRoot.includes("\0")) {
    throw new KbSemanticError("E_INVALID_WORKSPACE_ROOT", "workspaceRoot must be a non-empty path");
  }

  let realRoot;
  try {
    realRoot = realpathSync(workspaceRoot);
  } catch {
    throw new KbSemanticError("E_INVALID_WORKSPACE_ROOT", "workspaceRoot does not exist");
  }

  const rootSegments = realRoot.split(path.sep);
  if (rootSegments.includes("knowledge-base")) {
    throw new KbSemanticError(
      "E_INVALID_WORKSPACE_ROOT",
      "workspaceRoot must not reside inside knowledge-base/",
    );
  }

  if (isBareGitRepo(realRoot)) {
    return { skipped: true, reason: "bare_repo", workspaceRoot: realRoot };
  }

  const soleurDir = path.join(realRoot, ".soleur");
  const gitignorePath = path.join(soleurDir, ".gitignore");
  const cacheParent = path.join(soleurDir, "cache");
  const cacheDir = path.join(cacheParent, "kb-semantic");
  const dbPath = path.join(cacheDir, "index.sqlite");

  // Verify no existing ancestor, gitignore, DB, or SQLite sidecar is a symlink.
  for (const candidate of [
    soleurDir,
    gitignorePath,
    cacheParent,
    cacheDir,
    dbPath,
    `${dbPath}-wal`,
    `${dbPath}-shm`,
    `${dbPath}-journal`,
  ]) {
    assertNotSymlinkIfExists(candidate);
  }

  mkdirSync(soleurDir, { recursive: true, mode: 0o700 });
  assertNotSymlinkIfExists(soleurDir);
  assertContained(realRoot, soleurDir);

  mkdirSync(cacheParent, { recursive: true, mode: 0o700 });
  assertNotSymlinkIfExists(cacheParent);
  assertContained(realRoot, cacheParent);

  mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
  assertNotSymlinkIfExists(cacheDir);
  assertContained(realRoot, cacheDir);
  chmodSync(cacheDir, 0o700);

  // Self-write .soleur/.gitignore (*\n) atomically so external repos without a root
  // .gitignore entry never track derived SQLite indexes (ADR-235).
  try {
    const fd = openSync(
      gitignorePath,
      constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
      0o600,
    );
    try {
      writeSync(fd, "*\n", null, "utf8");
      fdatasyncSync(fd);
    } finally {
      closeSync(fd);
    }
  } catch (err) {
    if (err && (err.code === "ELOOP" || err.code === "EMLINK")) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at .soleur/.gitignore");
    }
    if (!err || err.code !== "EEXIST") throw err;
    const st = assertNotSymlinkIfExists(gitignorePath);
    if (!st || !st.isFile()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", ".soleur/.gitignore is not a regular file");
    }
  }
  assertContained(realRoot, gitignorePath);

  // Pre-create index.sqlite with 0600 permissions via O_NOFOLLOW before SQLite opens it.
  try {
    const fd = openSync(
      dbPath,
      constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
      0o600,
    );
    closeSync(fd);
  } catch (err) {
    if (err && (err.code === "ELOOP" || err.code === "EMLINK")) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at index.sqlite");
    }
    if (!err || err.code !== "EEXIST") throw err;
    const st = assertNotSymlinkIfExists(dbPath);
    if (!st || !st.isFile()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "index.sqlite is not a regular file");
    }
    chmodSync(dbPath, 0o600);
  }
  assertContained(realRoot, dbPath);

  return {
    skipped: false,
    workspaceRoot: realRoot,
    soleurDir,
    gitignorePath,
    cacheDir,
    dbPath,
  };
}

/**
 * Deterministic modelDir resolution order with ZERO $HOME reads:
 * explicitDir -> SOLEUR_KB_SEMANTIC_MODEL_DIR -> /usr/local/share/soleur/models -> null.
 */
export function resolveModelDir(explicitDir) {
  if (typeof explicitDir === "string" && explicitDir.trim() !== "") {
    return explicitDir.trim();
  }
  const envDir = process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
  if (typeof envDir === "string" && envDir.trim() !== "") {
    return envDir.trim();
  }
  const systemDir = "/usr/local/share/soleur/models";
  try {
    const st = lstatSync(systemDir);
    if (!st.isSymbolicLink() && st.isDirectory()) {
      return systemDir;
    }
  } catch {
    // Absent system dir is expected on local workstations
  }
  return null;
}

export function isIndexableKbRelativePath(relPath, scope = "all") {
  const { prefix } = getScopeRange(scope);
  if (typeof relPath !== "string" || relPath.length === 0) return false;
  if (relPath.includes("\0") || relPath.includes("\\") || relPath.startsWith("/")) return false;
  const parts = relPath.split("/");
  if (parts.some((seg) => seg === "" || seg === "." || seg === "..")) return false;
  if (!relPath.startsWith(prefix)) return false;
  if (!relPath.endsWith(".md")) return false;
  if (parts.includes("archive")) return false;
  if (parts[parts.length - 1] === "INDEX.md") return false;

  // ADR-174 flat specs exclusion (mirrors scripts/generate-kb-index.sh):
  // under knowledge-base/project/specs/<feat>/*, keep only spec.md, tasks.md,
  // or files nested inside a subdirectory (specs/<feat>/<subdir>/...).
  const specsPrefix = "knowledge-base/project/specs/";
  if (relPath.startsWith(specsPrefix)) {
    const rest = relPath.slice(specsPrefix.length).split("/");
    const base = rest[rest.length - 1];
    if (rest.length <= 2 && base !== "spec.md" && base !== "tasks.md") {
      return false;
    }
  }
  return true;
}

export function readFileNoFollow(absPath) {
  let fd;
  try {
    fd = openSync(absPath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  } catch (err) {
    if (err && (err.code === "ELOOP" || err.code === "EMLINK")) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused while reading file");
    }
    throw err;
  }
  try {
    const st = fstatSync(fd);
    if (!st.isFile()) {
      throw new KbSemanticError("E_NOT_REGULAR_FILE", "non-regular file refused");
    }
    return readFileSync(fd);
  } finally {
    closeSync(fd);
  }
}

export function collectIndexableMarkdownFiles(workspaceRoot, scope = "all") {
  const { prefix } = getScopeRange(scope);
  const realRoot = realpathSync(workspaceRoot);

  // Verify every ancestor from knowledge-base down to the scope root is non-symlink & contained.
  const prefixParts = prefix.replace(/\/$/, "").split("/");
  let current = realRoot;
  for (const part of prefixParts) {
    current = path.join(current, part);
    const st = assertNotSymlinkIfExists(current);
    if (!st) return [];
    if (!st.isDirectory()) return [];
    assertContained(realRoot, current);
  }

  const results = [];
  const walk = (dirAbs, relDir) => {
    const entries = readdirSync(dirAbs, { withFileTypes: true });
    for (const entry of entries) {
      const childAbs = path.join(dirAbs, entry.name);
      const childRel = `${relDir}/${entry.name}`;
      const st = lstatSync(childAbs);
      if (st.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused inside knowledge-base");
      }
      if (st.isDirectory()) {
        if (entry.name === "archive") continue;
        assertContained(realRoot, childAbs);
        walk(childAbs, childRel);
      } else if (st.isFile() && entry.name.endsWith(".md")) {
        assertContained(realRoot, childAbs);
        if (isIndexableKbRelativePath(childRel, scope)) {
          results.push({ relPath: childRel, absPath: childAbs });
        }
      }
    }
  };

  walk(current, prefixParts.join("/"));
  // Match LC_ALL=C codepoint sort order
  results.sort((a, b) => (a.relPath < b.relPath ? -1 : a.relPath > b.relPath ? 1 : 0));
  return results;
}
