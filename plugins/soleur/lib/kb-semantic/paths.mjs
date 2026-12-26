import { spawnSync } from "node:child_process";
import {
  chmodSync,
  closeSync,
  constants,
  existsSync,
  fchmodSync,
  fdatasyncSync,
  fstatSync,
  lstatSync,
  mkdirSync,
  openSync,
  readdirSync,
  readFileSync,
  readlinkSync,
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

export const DEFAULT_MAX_FILE_BYTES = 2 * 1024 * 1024; // 2 MiB per Markdown document cap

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

export function stripTrailingSlashes(p) {
  if (typeof p !== "string") return p;
  let out = p;
  while (out.length > 1 && (out.endsWith("/") || out.endsWith("\\"))) {
    out = out.slice(0, -1);
  }
  return out;
}

export function assertContained(realRoot, targetPath) {
  const realTarget = realpathSync(targetPath);
  if (realTarget !== realRoot && !realTarget.startsWith(realRoot + path.sep)) {
    throw new KbSemanticError("E_OUTSIDE_WORKSPACE", "resolved path escapes workspace root");
  }
  return realTarget;
}

/** Like assertContained, for the file or directory that `fd` holds open. */
function assertDescriptorContained(fd, openedPath, realRoot) {
  let real;
  try {
    real = readlinkSync(`/proc/self/fd/${fd}`);
  } catch (err) {
    if (!err || err.code !== "ENOENT") throw err;
    real = realpathSync(openedPath); // no /proc on this system
  }
  if (real !== realRoot && !real.startsWith(realRoot + path.sep)) {
    throw new KbSemanticError("E_OUTSIDE_WORKSPACE", "resolved path escapes workspace root");
  }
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
 * Strip all GIT_* environment variables by prefix AND isolate git from
 * $HOME / XDG_CONFIG_HOME / system gitconfig so parent hooks or host configs
 * cannot redirect repo probes or read $HOME.
 */
function buildCleanGitEnv() {
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (k.startsWith("GIT_")) continue;
    if (k === "HOME" || k === "XDG_CONFIG_HOME") continue;
    if (v !== undefined) env[k] = v;
  }
  env.GIT_CONFIG_GLOBAL = "/dev/null";
  env.GIT_CONFIG_NOSYSTEM = "1";
  return env;
}

function looksLikeBareRepoOnDisk(workspaceRoot) {
  try {
    const headSt = lstatSync(path.join(workspaceRoot, "HEAD"));
    const objectsSt = lstatSync(path.join(workspaceRoot, "objects"));
    const refsSt = lstatSync(path.join(workspaceRoot, "refs"));
    if (!headSt.isFile() || !objectsSt.isDirectory() || !refsSt.isDirectory()) {
      return false;
    }
    return !existsSync(path.join(workspaceRoot, ".git"));
  } catch {
    return false;
  }
}

/**
 * Returns true ONLY for bare git repositories or paths inside `.git`.
 * Plain non-git directories return false so standalone fixtures work cleanly.
 * Fails closed to on-disk bare-repo detection when `git` is unavailable.
 */
export function isBareGitRepo(workspaceRoot) {
  try {
    const res = spawnSync(
      "git",
      ["-C", workspaceRoot, "rev-parse", "--is-bare-repository", "--is-inside-git-dir"],
      { encoding: "utf8", env: buildCleanGitEnv(), timeout: 5_000 },
    );
    if (res.error) {
      return looksLikeBareRepoOnDisk(workspaceRoot);
    }
    if (res.status !== 0) return false;
    const lines = (res.stdout || "")
      .trim()
      .split(/\r?\n/)
      .map((s) => s.trim());
    return lines[0] === "true" || lines[1] === "true";
  } catch {
    return looksLikeBareRepoOnDisk(workspaceRoot);
  }
}

function gitignoreCoversCache(content) {
  const lines = String(content ?? "")
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0 && !l.startsWith("#"));
  let covered = false;
  for (const l of lines) {
    if (
      l === "*" ||
      l === "/*" ||
      l === "cache" ||
      l === "cache/" ||
      l === "/cache/" ||
      l === "cache/**" ||
      l === "cache/kb-semantic" ||
      l === "cache/kb-semantic/" ||
      l === "/cache/kb-semantic/"
    ) {
      covered = true;
    } else if (
      l.startsWith("!") &&
      /^(?:!\*|!\/\*|!\/?cache(?:\/|$|\*)|!\/?cache\/kb-semantic(?:\/|$|\*)|!.*index\.sqlite)/.test(l)
    ) {
      covered = false;
    }
  }
  return covered;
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
    const content = readFileNoFollow(gitignorePath, { maxBytes: 64 * 1024 }).toString("utf8");
    if (!gitignoreCoversCache(content)) {
      throw new KbSemanticError(
        "E_GITIGNORE_UNCOVERED",
        ".soleur/.gitignore exists but does not ignore cache/",
      );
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
    let fd;
    try {
      fd = openSync(dbPath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    } catch (openErr) {
      if (openErr && (openErr.code === "ELOOP" || openErr.code === "EMLINK")) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at index.sqlite");
      }
      throw openErr;
    }
    try {
      const st = fstatSync(fd);
      if (!st.isFile()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "index.sqlite is not a regular file");
      }
      fchmodSync(fd, 0o600);
    } finally {
      closeSync(fd);
    }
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
export function resolveModelDir(explicitDir, { systemDir = "/usr/local/share/soleur/models" } = {}) {
  if (typeof explicitDir === "string" && explicitDir.trim() !== "") {
    if (explicitDir.includes("\0")) {
      throw new KbSemanticError("E_INVALID_MODEL_DIR", "modelDir must not contain NUL bytes");
    }
    return stripTrailingSlashes(explicitDir.trim());
  }
  const envDir = process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
  if (typeof envDir === "string" && envDir.trim() !== "") {
    if (envDir.includes("\0")) {
      throw new KbSemanticError("E_INVALID_MODEL_DIR", "SOLEUR_KB_SEMANTIC_MODEL_DIR must not contain NUL bytes");
    }
    return stripTrailingSlashes(envDir.trim());
  }
  try {
    const st = lstatSync(stripTrailingSlashes(systemDir));
    if (st.isSymbolicLink()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at system model directory");
    }
    if (st.isDirectory()) {
      return stripTrailingSlashes(systemDir);
    }
  } catch (err) {
    if (err instanceof KbSemanticError) throw err;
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

/** `realRoot`: refuse a file that is not inside this real directory. */
export function readFileNoFollow(absPath, { maxBytes = null, realRoot = null } = {}) {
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
    if (realRoot !== null) assertDescriptorContained(fd, absPath, realRoot);
    if (maxBytes !== null && st.size > maxBytes) {
      throw new KbSemanticError("E_FILE_TOO_LARGE", "file exceeds maximum allowed byte size");
    }
    return readFileSync(fd);
  } finally {
    closeSync(fd);
  }
}

/** Levels below the scope directory that the index covers. Deeper files are left out. */
const MAX_INDEX_DEPTH = 64;
/** Work of one index walk: each entry costs its level and at least 5, because the kernel walks each path from `/`. That is up to 40,000 entries. */
const MAX_INDEX_WORK = 200_000;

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
  let work = MAX_INDEX_WORK;
  const walk = (dirAbs, relDir, levels) => {
    let entries;
    try {
      const fd = openSync(dirAbs, constants.O_RDONLY | constants.O_DIRECTORY | constants.O_NOFOLLOW);
      try {
        assertDescriptorContained(fd, dirAbs, realRoot);
      } finally {
        closeSync(fd);
      }
      entries = readdirSync(dirAbs, { withFileTypes: true });
    } catch (err) {
      if (err && err.code === "ENOENT") return;
      throw err;
    }
    for (const entry of entries) {
      work -= Math.max(5, MAX_INDEX_DEPTH - levels + 1);
      if (work < 0) throw new KbSemanticError("E_INDEX_SIZE_CAP", "knowledge base exceeds the size cap of the semantic index; search it with grep instead");
      const childAbs = path.join(dirAbs, entry.name);
      const childRel = `${relDir}/${entry.name}`;
      let st;
      try {
        st = lstatSync(childAbs);
      } catch (err) {
        if (err && err.code === "ENOENT") continue;
        throw err;
      }
      if (st.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused inside knowledge-base");
      }
      if (st.isDirectory()) {
        if (entry.name === "archive") continue;
        if (levels > 0) walk(childAbs, childRel, levels - 1);
      } else if (st.isFile() && entry.name.endsWith(".md")) {
        // Parent `dirAbs` is already verified non-symlink & contained, and `st` is non-symlink regular file.
        if (isIndexableKbRelativePath(childRel, scope)) {
          results.push({ relPath: childRel, absPath: childAbs });
        }
      }
    }
  };

  walk(current, prefixParts.join("/"), MAX_INDEX_DEPTH);
  // Match LC_ALL=C codepoint sort order
  results.sort((a, b) => (a.relPath < b.relPath ? -1 : a.relPath > b.relPath ? 1 : 0));
  return results;
}
