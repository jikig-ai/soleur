#!/usr/bin/env node
// detect-ai-chat.mjs — does this change or project involve an AI chat / agent screen?
//
// Used by soleur:ai-elements (on entry), plan (stack-skill routing) and review (AI Chat Screen
// Progress Check). Read-only: reads package manifests and the files named in a change list.
//
// Usage:
//   node detect-ai-chat.mjs --dir <root>
//   node detect-ai-chat.mjs --files-from <list> [--dir <root>]
//
// Output: exactly one stdout line, exit 0:
//   AI_CHAT_SCREEN=yes reason=<text>
//   AI_CHAT_SCREEN=no reason=<text>
// Usage errors print usage on stderr and exit 2 with no token line.
//
// Fail-closed by construction: an unreadable or malformed input answers yes (over-route), and a
// caller that gets no token line at all applies the check anyway. Callers branch on the token,
// never on the exit code.
import {
  closeSync,
  constants,
  existsSync,
  fstatSync,
  openSync,
  readdirSync,
  readFileSync,
  readSync,
  statSync,
} from "node:fs";
import { isAbsolute, join, normalize, resolve, sep } from "node:path";

const USAGE =
  "usage: detect-ai-chat.mjs --dir <root> | --files-from <list> [--dir <root>]";

function usage(msg) {
  if (msg) process.stderr.write(`detect-ai-chat: ${msg}\n`);
  process.stderr.write(`${USAGE}\n`);
  process.exit(2);
}

// Reasons can carry a path from the change list, which a PR controls. Percent-encode anything
// outside a plain path alphabet so a file name cannot plant a second token or instruction text
// in the one line the caller reads.
function safeReason(reason) {
  return reason.replace(/[^A-Za-z0-9._/:@+-]/g, (c) =>
    [...Buffer.from(c, "utf8")].map((b) => `%${b.toString(16).toUpperCase().padStart(2, "0")}`).join(""),
  );
}

function answer(yes, reason) {
  process.stdout.write(`AI_CHAT_SCREEN=${yes ? "yes" : "no"} reason=${safeReason(reason)}\n`);
  process.exit(0);
}

// ---- argv ---------------------------------------------------------------------------------
let dir = null;
let filesFrom = null;
const argv = process.argv.slice(2);
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === "--dir" || a === "--files-from") {
    const v = argv[i + 1];
    if (v === undefined || v === "" || v.startsWith("--")) usage(`${a} needs a value`);
    if (a === "--dir") dir = v;
    else filesFrom = v;
    i++;
  } else if (a === "-h" || a === "--help") {
    process.stdout.write(`${USAGE}\n`);
    process.exit(0);
  } else {
    usage(`unknown argument: ${a}`);
  }
}
if (dir === null && filesFrom === null) usage("no mode given");
const root = resolve(dir ?? ".");

// A repo-relative path that stays inside root: not absolute, no `..` segment after normalizing.
function insideRoot(rel) {
  if (isAbsolute(rel)) return false;
  const n = normalize(rel);
  if (n === ".." || n.startsWith(`..${sep}`) || n.startsWith("../")) return false;
  return resolve(root, n).startsWith(root + sep);
}

// ---- manifests (--dir) ----------------------------------------------------------------------
const DEP_KEYS = ["dependencies", "devDependencies", "peerDependencies"];

function depNames(pkg) {
  const names = new Set();
  for (const key of DEP_KEYS) {
    const block = pkg?.[key];
    if (block && typeof block === "object") for (const n of Object.keys(block)) names.add(n);
  }
  return names;
}

function readManifest(rel) {
  try {
    return { ok: true, pkg: JSON.parse(readFileSync(join(root, rel), "utf8")) };
  } catch {
    return { ok: false };
  }
}

function isDir(p) {
  try {
    return statSync(p).isDirectory();
  } catch {
    return false;
  }
}

// pnpm declares workspaces in pnpm-workspace.yaml, not package.json. Read only the list items
// under a top-level `packages:` key; anything else in the file is ignored. Returns null when the
// file is absent or declares no packages.
function pnpmPatterns() {
  let text;
  try {
    text = readFileSync(join(root, "pnpm-workspace.yaml"), "utf8");
  } catch {
    return null;
  }
  const out = [];
  let inPackages = false;
  for (const line of text.split(/\r?\n/)) {
    if (/^packages\s*:/.test(line)) {
      inPackages = true;
      continue;
    }
    if (!inPackages) continue;
    const item = line.match(/^\s+-\s*["']?([^"'#\s]+)["']?\s*(#.*)?$/);
    if (item) out.push(item[1]);
    else if (/^\S/.test(line)) inPackages = false;
  }
  return out.length > 0 ? out : null;
}

// Workspace patterns: package.json `workspaces` (array, or {packages: [...]}), else the
// `packages:` list of pnpm-workspace.yaml, else apps/* and packages/*. Each pattern is expanded
// ONE directory level ("**" is read as "*"); negations and node_modules are skipped.
function workspaceDirs(rootPkg) {
  const ws = rootPkg?.workspaces;
  let patterns = pnpmPatterns() ?? ["apps/*", "packages/*"];
  if (Array.isArray(ws)) patterns = ws;
  else if (ws && Array.isArray(ws.packages)) patterns = ws.packages;
  const out = [];
  for (const raw of patterns) {
    if (typeof raw !== "string" || raw.startsWith("!")) continue;
    // A workspace pattern that leaves the repository is ignored, never followed.
    if (!insideRoot(raw.replace(/\*/g, "x"))) continue;
    const pattern = raw.replace(/\*\*/g, "*").replace(/\/+$/, "");
    const star = pattern.indexOf("*");
    if (star === -1) {
      out.push(pattern);
      continue;
    }
    const base = pattern.slice(0, star).replace(/\/+$/, "");
    const abs = join(root, base);
    if (!isDir(abs)) continue;
    for (const name of readdirSync(abs).sort()) {
      if (name === "node_modules" || name.startsWith(".")) continue;
      if (isDir(join(abs, name))) out.push(base ? `${base}/${name}` : name);
    }
  }
  return out;
}

// Returns { verdict: "yes"|"no", reason }.
function projectVerdict() {
  if (!existsSync(join(root, "package.json"))) return { verdict: "no", reason: "no-manifest" };
  const rootRead = readManifest("package.json");
  if (!rootRead.ok) return { verdict: "yes", reason: "unreadable:package.json" };
  const rootDeps = depNames(rootRead.pkg);
  const manifests = ["package.json"];
  for (const d of workspaceDirs(rootRead.pkg)) {
    const rel = `${d}/package.json`;
    if (!manifests.includes(rel) && existsSync(join(root, rel))) manifests.push(rel);
  }
  let sawReact = false;
  for (const rel of manifests) {
    const read = rel === "package.json" ? rootRead : readManifest(rel);
    if (!read.ok) return { verdict: "yes", reason: `unreadable:${rel}` };
    const deps = new Set([...rootDeps, ...depNames(read.pkg)]);
    const react = deps.has("react") || deps.has("next");
    if (react) sawReact = true;
    if (deps.has("@ai-sdk/react") || (react && deps.has("ai"))) {
      return { verdict: "yes", reason: `dep:${rel}` };
    }
  }
  return { verdict: "no", reason: sawReact ? "no-ai-sdk" : "no-react-context" };
}

// ---- changed files (--files-from) ---------------------------------------------------------
const CODE_EXT = /\.(ts|tsx|js|jsx|mjs|mts|cts)$/;
const UI_EXT = /\.(tsx|jsx)$/;
const AI_SDK_UI = [
  /from\s+["']@ai-sdk\/react["']/,
  /from\s+["']ai\/react["']/,
  /require\(\s*["']@ai-sdk\/react["']\s*\)/,
  /\buseChat\s*\(/,
  /from\s+["'][^"']*ai-elements\/[^"']*["']/,
];
const STREAM_UI = [
  /\bnew\s+EventSource\s*\(/,
  /text\/event-stream/,
  /\.getReader\s*\(\s*\)/,
  /\bnew\s+WebSocket\s*\(/,
];

// Read a changed file without following a symlink and without reading more than MAX_BYTES:
// open with O_NOFOLLOW|O_NONBLOCK, then fstat the open descriptor (no stat-then-read window).
// Returns { body } for a regular file, { skip: true } for a path that is gone or a directory
// (nothing to review there), and { unreadable: true } for anything else (a symlink, a device or
// FIFO, an oversized file, a permission error), which the caller answers yes for.
const MAX_BYTES = 1024 * 1024;
const OPEN_FLAGS = constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0);

function readChanged(abs) {
  let fd;
  try {
    fd = openSync(abs, OPEN_FLAGS);
  } catch (e) {
    return e?.code === "ENOENT" || e?.code === "ENOTDIR" ? { skip: true } : { unreadable: true };
  }
  try {
    const st = fstatSync(fd);
    if (st.isDirectory()) return { skip: true };
    if (!st.isFile() || st.size > MAX_BYTES) return { unreadable: true };
    const buf = Buffer.alloc(st.size);
    let off = 0;
    while (off < st.size) {
      const n = readSync(fd, buf, off, st.size - off, off);
      if (n === 0) break;
      off += n;
    }
    return { body: buf.subarray(0, off).toString("utf8") };
  } catch {
    return { unreadable: true };
  } finally {
    closeSync(fd);
  }
}

function fileVerdict(listPath, project) {
  let text;
  try {
    text = readFileSync(isAbsolute(listPath) ? listPath : resolve(listPath), "utf8");
  } catch {
    return { verdict: "yes", reason: `unreadable:${listPath}` };
  }
  const paths = text.split("\n").map((l) => l.replace(/\r$/, "")).filter((l) => l !== "");
  let projectUi = null;
  for (const rel of paths) {
    if (!CODE_EXT.test(rel)) continue;
    if (!insideRoot(rel)) return { verdict: "yes", reason: `unreadable:${rel}` };
    const got = readChanged(join(root, normalize(rel)));
    if (got.skip) continue;
    if (got.unreadable) return { verdict: "yes", reason: `unreadable:${rel}` };
    const body = got.body;
    // A path under any `ai-elements/` directory counts, which includes this skill's own folder
    // in the Soleur repo: such a review answers yes and the reference's N/A exit handles it.
    if (/(^|\/)ai-elements\//.test(rel) || AI_SDK_UI.some((re) => re.test(body))) {
      return { verdict: "yes", reason: `ai-sdk-ui:${rel}` };
    }
    // Any code file, not only .tsx/.jsx: hand-rolled chat stream logic usually lives in a
    // plain hook (use-*-chat.ts) or a client module, and the screen that renders it inherits
    // the frozen-reply risk.
    if (STREAM_UI.some((re) => re.test(body))) {
      return { verdict: "yes", reason: `stream-ui:${rel}` };
    }
    if (projectUi === null && UI_EXT.test(rel)) projectUi = rel;
  }
  if (project?.verdict === "yes" && projectUi !== null) {
    return { verdict: "yes", reason: `ai-sdk-project-ui:${projectUi}` };
  }
  return { verdict: "no", reason: paths.length === 0 ? "no-files" : "no-match" };
}

// ---- main ---------------------------------------------------------------------------------
if (filesFrom === null) {
  const v = projectVerdict();
  answer(v.verdict === "yes", v.reason);
}
const project = dir === null ? null : projectVerdict();
if (project && project.verdict === "yes" && project.reason.startsWith("unreadable:")) {
  answer(true, project.reason);
}
const v = fileVerdict(filesFrom, project);
answer(v.verdict === "yes", v.reason);
