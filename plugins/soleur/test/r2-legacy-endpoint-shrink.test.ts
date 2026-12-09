// Shrink-only guard on the legacy Cloudflare account's R2 state endpoint (#13199 P1, CTO ruling
// in issue comment 7279117255, item 6).
//
// PROPERTY. Every tracked file outside the knowledge base that opens an s3 backend (a backend
// block in any spelling HCL accepts, comments in any slot included; a remote-state reader; a
// JSON, YAML, jq or JS backend object or member path; a partial backend file; a -backend-config
// flag) and names the legacy R2 endpoint is in LIVE, every LIVE entry is such a file, and LIVE is
// a subset of the frozen P1_BASELINE, whose distinct counts equal CAPS (nine roots and three
// generators at P1; ten roots since the 2026-12-07 keyward ruling, #13199 issue comment
// 7484920717). Every s3 backend or s3 remote-state block in a Terraform file sets a literal
// https endpoint on its own line inside the block. No Terraform or backend-file path is a symlink,
// no symlink points into the knowledge base or out of the repository, and no path is a submodule.
//
// HOW A PHASE SHRINKS IT. Move the file to the new account's LITERAL host (a variable host counts
// as legacy) and drop every mention of the old id, comments in a generator included. Then delete
// its line from LIVE only. P1_BASELINE and CAPS do not change, so a rollback that restores the
// file and its LIVE line stays green. A rename, or a split that leaves one matching file, replaces
// its path in place in both lists, same count, and the PR says so: that is not growth. A split
// into two matching files is growth. A new member waits for P4 or needs a CTO ruling; a ruled one
// is added to both lists, CAPS is raised and the ruling is cited on the added line. P7 empties
// LIVE and deletes this file. The rows use their own fixture lists, so none of these edits
// touches them.
//
// DECLARED RESIDUALS. Not seen: a file whose opener and endpoint sit in two files (a sourced
// script, a partial backend file named by a workflow that has no host; a partial file is known by
// name only as *.tfbackend, *.tfbackend.json, backend*.conf or a .hcl that is not a test, mock,
// query, Packer or lock file); an endpoint that arrives
// only through the environment or a -backend-config value from a secret; an id or opener built
// from pieces or escapes (printf, templates, a Unicode escape); writers in other shapes (CDKTF
// classes, Python dict(), a {"type": "s3"} object, a shorthand {s3} key); a .tf.json file is
// checked file-wide, not per block; a symlink to a directory inside the repository; direct object access
// to the state bucket (aws s3 cp, an rclone remote), which opens no backend; an untracked file,
// or one outside a sparse checkout. A local `--affected` run does not select this suite for a
// diff that only adds a root elsewhere; CI's unfiltered `test-bun` job runs it on every PR. One
// diff can edit both lists and this file: that is a visible review item, not a security boundary.
// Until P4 the new-root rule in AGENTS.rules.md still says to copy a legacy root's backend; this
// test is what stops the copy.
//
// This file is not exempt from its own census. The legacy id and the R2 host are joined at run time
// so the source never holds either, which keeps it out of the candidate set.

import { afterAll, describe, expect, test } from "bun:test";
import { execFileSync, spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";

import { gitCleanEnv } from "./lib/git-clean-env";
import { gitFixtureEnv } from "./lib/git-fixture-env";

const REPO_ROOT = resolve(import.meta.dir, "../../..");

const LEGACY_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const R2_HOST = ["r2", "cloudflarestorage", "com"].join(".");

type Lists = { roots: readonly string[]; generators: readonly string[] };
type Caps = { roots: number; generators: number };

// Frozen at P1. Edited only by a rename in place or a CTO-ruled addition (see the header).
const P1_BASELINE: Lists = Object.freeze({
  roots: Object.freeze([
    "apps/cla-evidence/infra/main.tf",
    // CTO ruling 2026-12-07 (#13199 issue comment 7484920717): attended keyward root, no KEK in state; moves with #13199 P4
    "apps/keyward/infra/main.tf",
    "apps/web-platform/infra/git-data-root-key/main.tf",
    "apps/web-platform/infra/inngest-provision-rehearsal/main.tf",
    "apps/web-platform/infra/lb-staging/main.tf",
    "apps/web-platform/infra/main.tf",
    "apps/web-platform/infra/rung2-rehearsal/main.tf",
    "apps/web-platform/infra/sentry/main.tf",
    "infra/github/main.tf",
    "infra/rundevoo-run/main.tf",
  ]),
  generators: Object.freeze([
    "plugins/soleur/skills/provision-cloudflare/scripts/provision-cloudflare.sh",
    "plugins/soleur/skills/provision-doppler/scripts/provision-doppler.sh",
    "plugins/soleur/skills/provision-github/scripts/provision-github.sh",
  ]),
});

// The current list. Phases P3 and later delete lines from it, and only from it.
const LIVE: Lists = {
  roots: [
    "apps/cla-evidence/infra/main.tf",
    // CTO ruling 2026-12-07 (#13199 issue comment 7484920717): attended keyward root, no KEK in state; moves with #13199 P4
    "apps/keyward/infra/main.tf",
    "apps/web-platform/infra/git-data-root-key/main.tf",
    "apps/web-platform/infra/inngest-provision-rehearsal/main.tf",
    "apps/web-platform/infra/lb-staging/main.tf",
    "apps/web-platform/infra/main.tf",
    "apps/web-platform/infra/rung2-rehearsal/main.tf",
    "apps/web-platform/infra/sentry/main.tf",
    "infra/github/main.tf",
    "infra/rundevoo-run/main.tf",
  ],
  generators: [
    "plugins/soleur/skills/provision-cloudflare/scripts/provision-cloudflare.sh",
    "plugins/soleur/skills/provision-doppler/scripts/provision-doppler.sh",
    "plugins/soleur/skills/provision-github/scripts/provision-github.sh",
  ],
};

// The distinct size of each baseline list. Raised only with a CTO-ruled addition.
const CAPS: Caps = { roots: 10, generators: 3 }; // roots 9 -> 10: keyward, CTO ruling 2026-12-07 (#13199 issue comment 7484920717)

type Census = { matches: string[]; noEndpoint: string[]; links: string[]; scanned: string[] };
type Reader = (path: string) => string;

const TERRAFORM = /\.(?:tf|tofu|hcl|tfvars|tfbackend)(?:\.json)?$/;
// Files that are backend configuration by name: partial backend files and their JSON form.
const BACKEND_FILE =
  /(?:\.tfbackend(?:\.json)?|(?:^|\/)backend[^/]*\.conf)$|(?<!\.tftest|\.tfmock|\.tfquery|\.pkr|\.lock)\.hcl$/;
// One whitespace character or one block comment, which may span lines. A comment cannot contain
// "*/": the lazy form `\/\*.*?\*\/` lets one comment swallow the next and backtracks
// exponentially on a run of them.
const GAP = String.raw`(?:\s|\/\*[^*]*\*+(?:[^\/*][^*]*\*+)*\/)`;
const OPENERS = [
  new RegExp(String.raw`backend${GAP}+\\*["']s3\\*["']`), // quoted label, also inside escaped shell strings
  new RegExp(String.raw`\bbackend${GAP}*\\*["']?s3\\*["']?${GAP}*\{`), // any label HCL accepts
  // key and value: remote state (comments allowed), YAML (a list too), JSON
  new RegExp(String.raw`backend\\*["']?${GAP}*[:=]${GAP}*(?:-\s+)?\\*["']?s3\\*["']?(?![\w-])`),
  /backend\\*["']?\s*:\s*(?:\[\s*)?\{\s*\\*["']?s3\\*["']?\s*:/, // JSON, JS or jq object, keys quoted or not
  /backend["'\]]*\s*(?:\.|\[\s*["']?)s3\b/, // member path: jq .backend.s3, a ["backend"]["s3"] subscript
  /-backend-config\b/, // partial configuration on the command line
];
// The prefix is bounded: an unbounded run before the host is quadratic. A literal account label is
// at most 97 characters, so a prefix cut at 300 cannot satisfy LITERAL_ACCOUNT and fails closed.
const HOST_RE = new RegExp(`([^\\s"'/\\\\]{0,300})${R2_HOST.replaceAll(".", "\\.")}`, "gi");
// A literal 32-hex account label, with an optional jurisdiction label, and nothing else.
const LITERAL_ACCOUNT = /^[0-9a-f]{32}\.(?:[a-z]{1,63}\.)?$/i;
const BLOCK = new RegExp(
  String.raw`\bbackend${GAP}*"?s3"?${GAP}*\{` +
    String.raw`|\bdata${GAP}*"?terraform_remote_state"?${GAP}*"?[\w-]+"?${GAP}*\{`,
  "g",
);
// The endpoint starts its own line, after at most a `config = {` and an `endpoints = {` opener, so
// an endpoint inside a trailing comment does not count.
const DATA_S3 = new RegExp(String.raw`\bbackend${GAP}*=${GAP}*"s3"`);
const LITERAL_ENDPOINT =
  /^[ \t]*(?:config[ \t]*=[ \t]*\{[ \t]*)?(?:endpoints[ \t]*=[ \t]*\{[ \t]*)?(?:endpoint|s3)[ \t]*=[ \t]*"https:\/\/[^"$\n]+"/m;
const JSON_BACKEND = /"backend"\s*:\s*(?:\[\s*)?\{\s*"s3"\s*:/;
const JSON_REMOTE_S3 = /"backend"\s*:\s*"s3"/;
const JSON_ENDPOINT = /"(?:endpoint|s3)"\s*:\s*"https:\/\/[^"$]+"/;

function stripComments(path: string, text: string): string {
  if (!TERRAFORM.test(path)) return text;
  return text
    .split("\n")
    .filter((l) => !/^\s*(?:#|\/\/)/.test(l))
    .join("\n");
}

function namesLegacy(text: string): boolean {
  if (text.toLowerCase().includes(LEGACY_ID)) return true;
  // Any host that is not a literal foreign account fails closed: the account may be a variable.
  return [...text.matchAll(HOST_RE)].some((m) => !LITERAL_ACCOUNT.test(m[1]));
}

/** True when an s3 backend or s3 remote-state block sets no literal https endpoint, or never closes. */
function hasEndpointlessBlock(text: string): boolean {
  const re = new RegExp(BLOCK.source, "g");
  for (let m = re.exec(text); m; m = re.exec(text)) {
    const start = m.index + m[0].length;
    let depth = 1;
    let end = start;
    while (end < text.length && depth > 0) {
      if (text[end] === "{") depth++;
      else if (text[end] === "}") depth--;
      end++;
    }
    if (depth > 0) return true;
    const body = text.slice(start, end - 1);
    // No real block holds another one. A span that does was opened inside a comment or a string
    // and closed by a later brace, so it may hide a real block: fail closed.
    if (new RegExp(BLOCK.source).test(body)) return true;
    if (m[0].startsWith("data") && !DATA_S3.test(body)) continue;
    // A block comment in the body could hide the endpoint line: fail closed.
    if (body.includes("/*") || !LITERAL_ENDPOINT.test(body)) return true;
  }
  return false;
}

function jsonEndpointless(text: string): boolean {
  const opens = JSON_BACKEND.test(text) || (text.includes('"terraform_remote_state"') && JSON_REMOTE_S3.test(text));
  return opens && !JSON_ENDPOINT.test(text);
}

function git(repo: string, env: NodeJS.ProcessEnv, args: string[]): string {
  const r = spawnSync("git", args, { cwd: repo, env, encoding: "utf8", maxBuffer: 1 << 28 });
  // 0 = hits, 1 = none (git grep). Anything else (128, a signal, a missing binary) measured nothing.
  if (r.status !== 0 && r.status !== 1) {
    throw new Error(`census: git ${args[0]} failed in ${repo}: status=${r.status} ${r.stderr || r.error}`);
  }
  return r.stdout;
}

function grepFiles(repo: string, env: NodeJS.ProcessEnv, args: string[]): string[] {
  return git(repo, env, ["grep", "--no-color", "-laz", ...args]).split("\0").filter(Boolean);
}

/** Paths `git grep` cannot read or reads as something else: submodules, and symlinks that name a
 * Terraform or backend file or point into the knowledge base or out of the repository. */
function unreadable(repo: string, env: NodeJS.ProcessEnv): string[] {
  return git(repo, env, ["ls-files", "-s", "-z"])
    .split("\0")
    .filter(Boolean)
    .flatMap((row) => {
      const tab = row.indexOf("\t"); // a path may itself hold a tab: split at the first one only
      const mode = row.slice(0, row.indexOf(" "));
      const path = row.slice(tab + 1);
      if (mode === "160000") return [path];
      if (mode !== "120000") return [];
      if (TERRAFORM.test(path) || BACKEND_FILE.test(path)) return [path];
      const abs = join(repo, path);
      const target = relative(repo, resolve(dirname(abs), readlinkSync(abs)));
      const escapes = target === ".." || target.startsWith("../") || target.startsWith("/");
      return escapes || target === "knowledge-base" || target.startsWith("knowledge-base/") ? [path] : [];
    });
}

function census(
  repo: string,
  env: NodeJS.ProcessEnv = gitCleanEnv() as NodeJS.ProcessEnv,
  read: Reader = (p) => readFileSync(p, "utf8"),
): Census {
  const skip = ":(exclude)knowledge-base";
  const candidates = grepFiles(repo, env, ["-iF", "-e", LEGACY_ID, "-e", R2_HOST, "--", ".", skip]);
  const matches = candidates.filter((p) => {
    const text = stripComments(p, read(join(repo, p)));
    const opens = BACKEND_FILE.test(p) || OPENERS.some((re) => re.test(text));
    return opens && namesLegacy(text);
  });
  const terraform = ["*.tf", "*.tofu", "*.tf.json", "*.tofu.json"];
  const blocks = grepFiles(repo, env, ["-F", "-e", "backend", "--", ...terraform, skip]);
  const noEndpoint = blocks.filter((p) => {
    const text = stripComments(p, read(join(repo, p)));
    return p.endsWith(".json") ? jsonEndpointless(text) : hasEndpointlessBlock(text);
  });
  return { matches, noEndpoint, links: unreadable(repo, env), scanned: blocks };
}

const WAITS = "#13199: a new root or generator waits for P4 or needs a CTO ruling; see this test's header";

function problems(c: Census, live: Lists, baseline: Lists, caps: Caps = CAPS): string[] {
  const out: string[] = [];
  const all = [...live.roots, ...live.generators];
  const base = new Set([...baseline.roots, ...baseline.generators]);
  const found = new Set(c.matches);
  const listed = new Set(all);
  for (const p of c.matches) {
    if (listed.has(p)) continue;
    if (base.has(p)) {
      out.push(
        `new: ${p} is in P1_BASELINE but not in LIVE and still names the legacy endpoint: finish ` +
          `its move to the new account's literal host, or, for a rollback, restore its LIVE line (#13199)`,
      );
    } else {
      out.push(
        `new: ${p} opens an s3 backend and names the legacy account or an R2 host that is not a ` +
          `literal account id. ${WAITS}. Never invent an account id to clear this; a rename of a ` +
          `listed file replaces its path in both lists`,
      );
    }
  }
  for (const p of listed) {
    if (!found.has(p)) {
      out.push(
        `stale: ${p} no longer names the legacy endpoint: delete its line from LIVE only ` +
          `(P1_BASELINE stays, so a rollback is green; a rename replaces the path in both lists)`,
      );
    }
    if (!base.has(p)) {
      out.push(
        `not in baseline: ${p} is in LIVE but not in P1_BASELINE; a rename replaces the path in ` +
          `P1_BASELINE too, and anything else is growth (${WAITS})`,
      );
    }
  }
  if (listed.size !== all.length) out.push("duplicate line in the live list");
  for (const p of live.roots) if (!TERRAFORM.test(p)) out.push(`wrong list: ${p} is not a root`);
  for (const p of live.generators) if (TERRAFORM.test(p)) out.push(`wrong list: ${p} is a root`);
  for (const kind of ["roots", "generators"] as const) {
    const n = new Set(baseline[kind]).size;
    if (n !== caps[kind]) {
      out.push(
        `baseline ${kind}: ${n} distinct, must be ${caps[kind]}; P1_BASELINE changes only by a rename ` +
          `in place or a CTO-ruled addition (raise CAPS, cite the ruling on the line), and a shrink ` +
          `or a retired file deletes from LIVE only`,
      );
    }
  }
  for (const p of c.noEndpoint) {
    out.push(
      `no endpoint: ${p} has an s3 backend or s3 remote-state block with no literal https ` +
        `endpoint inside it; set one in the block (#13199)`,
    );
  }
  for (const p of c.links) {
    out.push(`link: ${p} is a symlink or submodule this census cannot read; commit the file itself (#13199)`);
  }
  return out.sort();
}

// ---------------------------------------------------------------------------------------------
// Fixtures: synthesized repositories, one per row, through the same functions as the live check.

const FIXTURES: string[] = [];
afterAll(() => {
  for (const d of FIXTURES) rmSync(d, { recursive: true, force: true });
});

const FIX: Lists = {
  roots: Array.from({ length: 9 }, (_, i) => `f/r${i + 1}/main.tf`),
  generators: Array.from({ length: 3 }, (_, i) => `f/g${i + 1}/provision.sh`),
};
const FIX_CAPS: Caps = { roots: 9, generators: 3 };

const OTHER_ID = "0123456789abcdef0123456789abcdef";
const host = (id: string) => `https://${id}.${R2_HOST}`;
const block = (url: string) =>
  `terraform {\n  backend "s3" {\n    bucket    = "b"\n    endpoints = { s3 = "${url}" }\n  }\n}\n`;
const gen = (url: string) => `#!/usr/bin/env bash\ncat > main.tf <<TF\n${block(url)}TF\n`;

type Entry = string | { link: string } | { gitlink: true };
type Tree = Record<string, Entry>;
const canonical = (): Tree => ({
  ...Object.fromEntries(FIX.roots.map((p) => [p, block(host(LEGACY_ID))])),
  ...Object.fromEntries(FIX.generators.map((p) => [p, gen(host(LEGACY_ID))])),
});

function fixtureDir(): string {
  const d = mkdtempSync(join(tmpdir(), "r2-shrink-"));
  FIXTURES.push(d);
  return d;
}

function makeRepo(tree: Tree): { dir: string; env: NodeJS.ProcessEnv } {
  const dir = fixtureDir();
  const env = gitFixtureEnv(dir);
  execFileSync("git", ["init", "-q"], { cwd: dir, env });
  const gitlinks: string[] = [];
  for (const [p, body] of Object.entries(tree)) {
    if (typeof body !== "string" && "gitlink" in body) {
      gitlinks.push(p);
      continue;
    }
    mkdirSync(dirname(join(dir, p)), { recursive: true });
    if (typeof body === "string") writeFileSync(join(dir, p), body);
    else symlinkSync(body.link, join(dir, p));
  }
  execFileSync("git", ["add", "-A"], { cwd: dir, env });
  for (const p of gitlinks) {
    const info = `160000,${"1".repeat(40)},${p}`;
    execFileSync("git", ["update-index", "--add", "--cacheinfo", info], { cwd: dir, env });
  }
  return { dir, env };
}

function run(tree: Tree, live: Lists = FIX, baseline: Lists = FIX, caps: Caps = FIX_CAPS): string[] {
  const { dir, env } = makeRepo(tree);
  return problems(census(dir, env), live, baseline, caps);
}

const ROOT = FIX.roots[0];
const GEN = FIX.generators[0];
const NEW_ROOT = "zzz/infra/main.tf";
const NEW_GEN = "zzz/scripts/provision-new.sh";
const without = (l: readonly string[], p: string) => l.filter((x) => x !== p);
const L = host(LEGACY_ID);

type Row = { id: string; what: string; got: () => string[]; want: RegExp[] };
const esc = (p: string) => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const newFile = (p: string) => [new RegExp(`^new: ${esc(p)} .*#13199.*P4`)];
const news = (...ps: string[]) => ps.sort().flatMap(newFile);
const noEndpoint = (...ps: string[]) => ps.sort().map((p) => new RegExp(`^no endpoint: ${esc(p)} `));
const tfBlock = (head: string, body: string) => `terraform {\n  ${head} {\n${body}  }\n}\n`;
const allStale = () => Array.from({ length: FIX.roots.length + FIX.generators.length }, () => /^stale: /);
const links = (...ps: string[]) => ps.sort().map((p) => new RegExp(`^link: ${esc(p)} `));

const ROWS: Row[] = [
  {
    id: "M1",
    what: "a tenth root after nine compliant ones",
    got: () => run({ ...canonical(), [NEW_ROOT]: block(L) }),
    want: newFile(NEW_ROOT),
  },
  {
    id: "M2",
    what: "a fourth generator",
    got: () => run({ ...canonical(), [NEW_GEN]: gen(L) }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M3a",
    what: "a listed root moved off the endpoint, line kept",
    got: () => run({ ...canonical(), [ROOT]: block(host(OTHER_ID)) }),
    want: [new RegExp(`^stale: ${esc(ROOT)} .*from LIVE only`)],
  },
  {
    id: "M3b",
    what: "a listed generator deleted, line kept",
    got: () => {
      const t = canonical();
      delete t[GEN];
      return run(t);
    },
    want: [new RegExp(`^stale: ${esc(GEN)} `)],
  },
  {
    id: "M3c",
    what: "a partial rollback: the file restored, its LIVE line still deleted",
    got: () => run(canonical(), { ...FIX, roots: without(FIX.roots, ROOT) }),
    want: [new RegExp(`^new: ${esc(ROOT)} is in P1_BASELINE .*restore its LIVE line`)],
  },
  {
    id: "M4",
    what: "a tree with no match at all",
    got: () => run({ "README.md": "nothing here\n" }),
    want: allStale(),
  },
  {
    id: "M5",
    what: "a swap: one root out, another in, LIVE edited to match",
    got: () => {
      const t: Tree = { ...canonical(), [NEW_ROOT]: block(L) };
      delete t[ROOT];
      return run(t, { ...FIX, roots: [...without(FIX.roots, ROOT), NEW_ROOT] });
    },
    want: [new RegExp(`^not in baseline: ${esc(NEW_ROOT)} .*P4`)],
  },
  {
    id: "M6a",
    what: "a new root with its LIVE line and its baseline line",
    got: () => {
      const roots = [...FIX.roots, NEW_ROOT];
      return run({ ...canonical(), [NEW_ROOT]: block(L) }, { ...FIX, roots }, { ...FIX, roots });
    },
    want: [/^baseline roots: 10 distinct, must be 9; /],
  },
  {
    id: "M6b",
    what: "a new generator with its LIVE line and its baseline line",
    got: () => {
      const generators = [...FIX.generators, NEW_GEN];
      return run({ ...canonical(), [NEW_GEN]: gen(L) }, { ...FIX, generators }, { ...FIX, generators });
    },
    want: [/^baseline generators: 4 distinct, must be 3; /],
  },
  {
    id: "M6c",
    what: "a baseline that repeats a line to hold its length",
    got: () =>
      run(canonical(), FIX, { ...FIX, roots: [...without(FIX.roots, ROOT), FIX.roots[1]] }),
    want: [/^baseline roots: 8 distinct, must be 9; /, new RegExp(`^not in baseline: ${esc(ROOT)} `)],
  },
  {
    id: "M7",
    what: "a second matching file inside a listed root",
    got: () => run({ ...canonical(), "f/r9/extra.tf": block(L) }),
    want: newFile("f/r9/extra.tf"),
  },
  {
    id: "M8a",
    what: "an uppercase id",
    got: () => run({ ...canonical(), [NEW_ROOT]: block(host(LEGACY_ID.toUpperCase())) }),
    want: newFile(NEW_ROOT),
  },
  {
    id: "M8b",
    what: "a jurisdiction host",
    got: () => run({ ...canonical(), [NEW_ROOT]: block(host(`${LEGACY_ID}.eu`)) }),
    want: newFile(NEW_ROOT),
  },
  {
    id: "M8c",
    what: "a generator whose account is a variable",
    got: () => run({ ...canonical(), [NEW_GEN]: gen(host("${ACCOUNT}")) }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8d",
    what: "an escaped-quote opener",
    got: () => run({ ...canonical(), [NEW_GEN]: `echo "backend \\"s3\\" { x = \\"${L}\\" }"\n` }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8e",
    what: "a JSON backend",
    got: () =>
      run({
        ...canonical(),
        "zzz/main.tf.json": `{"terraform": {"backend": {"s3": {"endpoints": {"s3": "${L}"}}}}}\n`,
      }),
    want: newFile("zzz/main.tf.json"),
  },
  {
    id: "M8f",
    what: "a backend-config flag",
    got: () => run({ ...canonical(), [NEW_GEN]: `terraform init -backend-config="endpoint=${L}"\n` }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8g",
    what: "a remote state data source",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: `data "terraform_remote_state" "x" {\n  backend = "s3"\n  config  = { endpoint = "${L}" }\n}\n`,
      }),
    want: newFile(NEW_ROOT),
  },
  {
    id: "M8h",
    what: "partial backend files, which have no opener",
    got: () =>
      run({
        ...canonical(),
        "zzz/prod.tfbackend": `endpoint = "${L}"\n`,
        "zzz/prod.tfbackend.json": `{"endpoint": "${L}"}\n`,
        "zzz/backend.hcl": `endpoint = "${L}"\n`,
        "zzz/backend.conf": `endpoint = "${L}"\n`,
      }),
    want: news("zzz/prod.tfbackend", "zzz/prod.tfbackend.json", "zzz/backend.hcl", "zzz/backend.conf"),
  },
  {
    id: "M8i",
    what: "an uppercase id with no R2 host beside it",
    got: () =>
      run({
        ...canonical(),
        [NEW_GEN]: `ACCOUNT=${LEGACY_ID.toUpperCase()}\necho 'backend "s3" { endpoint = '"$EP"' }'\n`,
      }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8j",
    what: "opener spellings that HCL, JSON, YAML, jq and JS accept",
    got: () =>
      run({
        ...canonical(),
        "zzz/a/main.tf": tfBlock("backend s3", `    endpoints = { s3 = "${L}" }\n`),
        "zzz/b/main.tf": tfBlock('backend"s3"', `    endpoints = { s3 = "${L}" }\n`),
        "zzz/c/main.tf": tfBlock('backend /* c */ "s3"', `    endpoints = { s3 = "${L}" }\n`),
        "zzz/d.sh": `jq -n '{terraform:{backend:{s3:{endpoints:{s3:"${L}"}}}}}' > backend.tf.json\n`,
        "zzz/e.yml": `backend: s3\nendpoint: ${L}\n`,
        "zzz/f.sh": `echo "backend 's3' { endpoint = '${L}' }"\n`,
        "zzz/g.json": `{"backend": [{"s3": {"endpoint": "${L}"}}]}\n`,
        "zzz/h.sh": `terraform init -backend-config "endpoint=${L}"\n`,
        "zzz/i.json": `{"backend": "s3", "config": {"endpoint": "${L}"}}\n`,
        "zzz/j.ts": `export const t = { terraform: { backend: { s3: { endpoint: "${L}" } } } };\n`,
        "zzz/k.sh": String.raw`x="backend \\"s3\\" { e = \\"` + L + String.raw`\\" }"` + "\n",
        "zzz/l/main.tf": tfBlock("backend s3 /* c */", `    endpoints = { s3 = "${L}" }\n`),
        "zzz/m/main.tf": tfBlock('backend /*\n  c\n  */ "s3"', `    endpoints = { s3 = "${L}" }\n`),
        "zzz/n.yml": `backend:\n  - s3:\n      endpoint: ${L}\n`,
        "zzz/o.sh": `jq '.terraform.backend.s3.endpoint = "${L}"' in.json\n`,
        "zzz/p.py": `c["terraform"]["backend"]["s3"] = {"endpoint": "${L}"}\n`,
        "zzz/q/main.tf": `data "terraform_remote_state" "x" {\n  backend /* c */ = "s3"\n  config = { endpoints = { s3 = "${L}" } }\n}\n`,
      }),
    want: news(
      "zzz/a/main.tf",
      "zzz/b/main.tf",
      "zzz/c/main.tf",
      "zzz/d.sh",
      "zzz/e.yml",
      "zzz/f.sh",
      "zzz/g.json",
      "zzz/h.sh",
      "zzz/i.json",
      "zzz/j.ts",
      "zzz/k.sh",
      "zzz/l/main.tf",
      "zzz/m/main.tf",
      "zzz/n.yml",
      "zzz/o.sh",
      "zzz/p.py",
      "zzz/q/main.tf",
    ).concat(noEndpoint("zzz/q/main.tf")), // a comment in a block body also fails the endpoint check closed
  },
  {
    id: "M8k",
    what: "a new file of any extension, in any directory, and one that sorts first",
    got: () =>
      run({
        ...canonical(),
        "aaa/main.tf": block(L),
        ".github/workflows/z.yml": `run: terraform init -backend-config="endpoint=${L}"\n`,
        "zzz/test/g.py": `open("main.tf", "w").write('backend "s3" { endpoint = "${L}" }')\n`,
        "zzz/noext": gen(L),
        "knowledge-base-x/a.sh": gen(L),
        "zzz/knowledge-base/a.sh": gen(L),
      }),
    want: news(
      "aaa/main.tf",
      ".github/workflows/z.yml",
      "zzz/test/g.py",
      "zzz/noext",
      "knowledge-base-x/a.sh",
      "zzz/knowledge-base/a.sh",
    ),
  },
  {
    id: "M8l",
    what: "an uppercase R2 host with a variable account",
    got: () =>
      run({
        ...canonical(),
        [NEW_GEN]: `echo 'backend "s3" { endpoint = "https://$ACCOUNT.${R2_HOST.toUpperCase()}" }'\n`,
      }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8m",
    what: "a foreign literal host beside a variable one",
    got: () =>
      run({ ...canonical(), [NEW_GEN]: `${gen(host(OTHER_ID))}echo ${host("${ACCOUNT}")}\n` }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M8n",
    what: "a generator that prints the label and the brace on separate lines",
    got: () => run({ ...canonical(), [NEW_GEN]: `echo "backend 's3'"\necho "{ endpoint = '${L}' }"\n` }),
    want: newFile(NEW_GEN),
  },
  {
    id: "M9a",
    what: "an empty s3 backend block",
    got: () => run({ ...canonical(), [NEW_ROOT]: 'terraform {\n  backend "s3" {}\n}\n' }),
    want: noEndpoint(NEW_ROOT),
  },
  {
    id: "M9b",
    what: "an endpoint setting outside the block only",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    bucket = "b"\n  }\n}\nlocals {\n  endpoint = "https://x"\n}\n',
      }),
    want: noEndpoint(NEW_ROOT),
  },
  {
    id: "M9c",
    what: "a block that never closes",
    got: () => run({ ...canonical(), [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    endpoint = "https://x"\n' }),
    want: noEndpoint(NEW_ROOT),
  },
  {
    id: "M9d",
    what: "a commented endpoint setting inside the block",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    # endpoint = "https://x"\n  }\n}\n',
      }),
    want: noEndpoint(NEW_ROOT),
  },
  {
    id: "M9e",
    what: "an empty s3 backend block in an OpenTofu file",
    got: () => run({ ...canonical(), "zzz/main.tofu": 'terraform {\n  backend "s3" {}\n}\n' }),
    want: noEndpoint("zzz/main.tofu"),
  },
  {
    id: "M9f",
    what: "endpoint settings that select nothing, and blocks that hide one",
    got: () =>
      run({
        ...canonical(),
        "zzz/a/main.tf": tfBlock('backend "s3"', "    endpoints = {}\n"),
        "zzz/b/main.tf": tfBlock('backend "s3"', "    endpoint = null\n"),
        "zzz/c/main.tf": tfBlock('backend "s3"', '    endpoints = { sts = "https://x" }\n'),
        "zzz/d/main.tf": tfBlock('backend "s3"', '    /* endpoint = "https://x" */\n'),
        "zzz/e/main.tf": "terraform {\n  backend s3 {}\n}\n",
        "zzz/f/main.tf":
          'data "terraform_remote_state" "x" {\n  backend = "s3"\n  config = { endpoints = { s3 = var.ep } }\n}\n',
        "zzz/g/main.tf":
          `${tfBlock('backend "s3"', '    endpoint = "https://x"\n')}` +
          'data "terraform_remote_state" "y" {\n  backend = "s3"\n  config = { bucket = "b" }\n}\n',
        "zzz/h/main.tf.json": '{"terraform": {"backend": {"s3": {"bucket": "b"}}}}\n',
        "zzz/i/main.tf": tfBlock('backend "s3"', '    endpoint = "https://$' + '{var.a}.example.com"\n'),
        "zzz/j/main.tf.json": '{"terraform": {"backend": {"s3": {"endpoint": "https://$' + '{var.a}.x"}}}}\n',
        "zzz/k/main.tf": tfBlock('backend "s3"', '    bucket = "b" # endpoint = "https://x"\n'),
        "zzz/l/main.tf": tfBlock('backend "s3"', '    bucket = "b" // endpoints = { s3 = "https://x" }\n'),
        "zzz/m/main.tf": 'terraform {\n  backend "s3" /* c */ {}\n}\n',
        "zzz/n/main.tf": 'terraform {\n  backend"s3"{}\n}\n',
        "zzz/o/main.tf": 'terraform {\n  backend /* c */ "s3" {}\n}\n',
        "zzz/p/main.tf.json": '{"terraform": {"backend": [{"s3": {"bucket": "b"}}]}}\n',
        "zzz/q/main.tofu.json": '{"terraform": {"backend": {"s3": {}}}}\n',
        "zzz/r/main.tf": 'data terraform_remote_state x {\n  backend = "s3"\n  config = { bucket = "b" }\n}\n',
        "zzz/s/main.tf":
          'data "terraform_remote_state" /* c */ "x" {\n  backend = "s3"\n  config = { bucket = "b" }\n}\n',
        "zzz/t/main.tf.json":
          '{"data": {"terraform_remote_state": {"x": {"backend": "s3", "config": {"bucket": "b"}}}}}\n',
        "zzz/u/main.tf": tfBlock('backend "s3"', '    /*\n    endpoint = "https://x"\n    */\n'),
        "zzz/v/main.tf":
          'locals { a = 1 } # data "terraform_remote_state" "x" {\n' +
          tfBlock('backend "s3"', '    bucket = "b"\n') +
          "locals { b = 2 } # }\n",
        "zzz/w/main.tf": `/* data terraform_remote_state x { */\n${tfBlock('backend "s3"', '    bucket = "b"\n')}/* } */\n`,
        "zzz/x/main.tf": 'data "terraform_remote_state" "x" {\n  backend /* c */ = "s3"\n  config = { bucket = "b" }\n}\n',
        "zzz/y/main.tf": 'data "terraform_remote_state" "x" {\n  backend = /* c */ "s3"\n  config = { bucket = "b" }\n}\n',
      }),
    want: noEndpoint(
      "zzz/a/main.tf",
      "zzz/b/main.tf",
      "zzz/c/main.tf",
      "zzz/d/main.tf",
      "zzz/e/main.tf",
      "zzz/f/main.tf",
      "zzz/g/main.tf",
      "zzz/h/main.tf.json",
      "zzz/i/main.tf",
      "zzz/j/main.tf.json",
      "zzz/k/main.tf",
      "zzz/l/main.tf",
      "zzz/m/main.tf",
      "zzz/n/main.tf",
      "zzz/o/main.tf",
      "zzz/p/main.tf.json",
      "zzz/q/main.tofu.json",
      "zzz/r/main.tf",
      "zzz/s/main.tf",
      "zzz/t/main.tf.json",
      "zzz/u/main.tf",
      "zzz/v/main.tf",
      "zzz/w/main.tf",
      "zzz/x/main.tf",
      "zzz/y/main.tf",
    ),
  },
  {
    id: "M12",
    what: "symlinked roots (one with a tab in its path), links that leave the census, a submodule",
    got: () =>
      run({
        ...canonical(),
        "zzz/main.tf": { link: `../${ROOT}` },
        "zzz\tnew/main.tf": { link: `../${ROOT}` },
        "zzz/backend.conf": { link: "../README.md" },
        "zzz/g.sh": { link: "../knowledge-base/g.sh" },
        "zzz/out.sh": { link: "../../outside.sh" },
        "zzz/sub": { gitlink: true },
      }),
    want: links("zzz/main.tf", "zzz\tnew/main.tf", "zzz/backend.conf", "zzz/g.sh", "zzz/out.sh", "zzz/sub"),
  },
  {
    id: "M11b",
    what: "a duplicate LIVE line",
    got: () => run(canonical(), { ...FIX, roots: [...FIX.roots, ROOT] }),
    want: [/^duplicate line/],
  },
  {
    id: "M11c",
    what: "lines filed under the wrong list",
    got: () =>
      run(canonical(), {
        roots: [...without(FIX.roots, ROOT), GEN],
        generators: [...without(FIX.generators, GEN), ROOT],
      }),
    want: [/^wrong list: f\/g1\/provision\.sh is not a root$/, /^wrong list: f\/r1\/main\.tf is a root$/],
  },
  { id: "C1", what: "the canonical twelve", got: () => run(canonical()), want: [] },
  {
    id: "C2",
    what: "other accounts, comments, records, tests, local state, singular endpoint, nested blocks",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: block(host(OTHER_ID)),
        "zzz/eu/main.tf": block(host(`${OTHER_ID}.eu`)),
        "zzz/commented/main.tf": block(L).replace(/^/gm, "# "),
        "zzz/slashed/main.tf": block(L).replace(/^/gm, "// "),
        "zzz/variables.tf": `variable "endpoint" {\n  default = "${L}"\n}\n`,
        "zzz/one/main.tf": tfBlock('backend "s3"', `    endpoint = "${host(OTHER_ID)}"\n`),
        "zzz/nested/main.tf": tfBlock(
          'backend "s3"',
          `    assume_role {\n      role_arn = "a"\n    }\n    endpoints = { s3 = "${host(OTHER_ID)}" }\n`,
        ),
        "zzz/local/main.tf": 'data "terraform_remote_state" "x" {\n  backend = "local"\n  config = {}\n}\n',
        "zzz/rs/main.tf": `data "terraform_remote_state" "x" {\n  backend = "s3"\n  config = { endpoint = "${host(OTHER_ID)}" }\n}\n`,
        "zzz/t.tftest.hcl": `variables {\n  endpoint = "${L}"\n}\n`,
        "zzz/m.tfmock.hcl": `mock_data "x" {\n  endpoint = "${L}"\n}\n`,
        "zzz/rclone.conf": `[state]\ntype = s3\nendpoint = ${L}\n`,
        "zzz/app.ts": `export const store = { backend: "s3-compatible", url: "${L}" };\n`,
        "zzz/x/main.tf.json": `{"terraform": {"backend": {"s3": {"endpoint": "${host(OTHER_ID)}"}}}}\n`,
        "zzz/multi/main.tf": tfBlock(
          'backend "s3"',
          `    endpoints = {\n      s3 = "${host(OTHER_ID)}"\n    }\n`,
        ),
        "zzz/docs/README.md": { link: "../../plugins/x.md" },
        "zzz/README": { link: "zzz/variables.tf" },
        [["knowledge-base", "x.md"].join("/")]: block(L),
        [["knowledge-base", "x", "main.tf"].join("/")]: 'terraform {\n  backend "s3" {}\n}\n',
      }),
    want: [],
  },
  {
    id: "C3a",
    what: "a P4-style shrink: files moved, LIVE lines deleted",
    got: () =>
      run(
        { ...canonical(), [ROOT]: block(host(OTHER_ID)), [GEN]: gen(host(OTHER_ID)) },
        { roots: without(FIX.roots, ROOT), generators: without(FIX.generators, GEN) },
      ),
    want: [],
  },
  {
    id: "C3b",
    what: "a rollback: the file and its LIVE line restored, the line re-added last",
    got: () => run(canonical(), { ...FIX, roots: [...without(FIX.roots, ROOT), ROOT] }),
    want: [],
  },
  {
    id: "C4",
    what: "P7: every file moved and LIVE empty, baseline and caps unchanged",
    got: () =>
      run(
        {
          ...Object.fromEntries(FIX.roots.map((p) => [p, block(host(OTHER_ID))])),
          ...Object.fromEntries(FIX.generators.map((p) => [p, gen(host(OTHER_ID))])),
        },
        { roots: [], generators: [] },
      ),
    want: [],
  },
  {
    id: "C5",
    what: "a rename in place in both lists",
    got: () => {
      const renamed = "f/r1/backend.tf";
      const t: Tree = { ...canonical(), [renamed]: block(L) };
      delete t[ROOT];
      const roots = [...without(FIX.roots, ROOT), renamed];
      return run(t, { ...FIX, roots }, { ...FIX, roots });
    },
    want: [],
  },
];

const ROW_IDS =
  "M1 M2 M3a M3b M3c M4 M5 M6a M6b M6c M7 M8a M8b M8c M8d M8e M8f M8g M8h M8i M8j M8k M8l M8m M8n " +
  "M9a M9b M9c M9d M9e M9f M12 M11b M11c C1 C2 C3a C3b C4 C5";

describe("legacy R2 endpoint shrink list (#13199)", () => {
  test("live tree: the census is exactly LIVE and LIVE is inside the frozen baseline", () => {
    const top = execFileSync("git", ["rev-parse", "--show-toplevel"], {
      cwd: REPO_ROOT,
      env: gitCleanEnv() as NodeJS.ProcessEnv,
      encoding: "utf8",
    }).trim();
    expect(realpathSync(top)).toBe(realpathSync(REPO_ROOT));
    const c = census(REPO_ROOT);
    // Floors that hold through P7: the block scan reads files, and it reads every LIVE root.
    expect(c.scanned.length).toBeGreaterThan(0);
    expect(LIVE.roots.filter((p) => !c.scanned.includes(p))).toEqual([]);
    expect(problems(c, LIVE, P1_BASELINE)).toEqual([]);
  });

  const ran: string[] = [];
  for (const row of ROWS) {
    test(`${row.id}: ${row.what}`, () => {
      expect(row.got()).toEqual(row.want.map((re) => expect.stringMatching(re)));
      ran.push(row.id);
    });
  }

  test("every row in the table ran and passed, in order", () => {
    expect(ran.join(" ")).toBe(ROW_IDS);
  });

  test("the widened patterns stay linear on a run of comments and on nested blocks", () => {
    const comments = `backend${" /**/".repeat(5000)} x`;
    const t0 = performance.now();
    for (const re of [...OPENERS, new RegExp(BLOCK.source)]) re.test(comments);
    const k = 8000; // nested blocks: the scan stops at the first span that holds another block
    hasEndpointlessBlock(`${'data "terraform_remote_state" "x" {'.repeat(k)}${"}".repeat(k)}`);
    expect(performance.now() - t0).toBeLessThan(2000);
  });

  test("M10a: a directory that is not a repository throws, never an empty census", () => {
    const dir = fixtureDir();
    expect(() => census(dir, gitFixtureEnv(dir))).toThrow(/git grep failed/);
  });

  test("M10b: an unreadable candidate throws", () => {
    const { dir, env } = makeRepo(canonical());
    const deny: Reader = (p) => {
      if (p.endsWith(GEN)) throw new Error("EACCES synthesized");
      return readFileSync(p, "utf8");
    };
    expect(() => census(dir, env, deny)).toThrow(/EACCES/);
  });

  test("M10c: an unreadable block-scan file that is not a candidate throws", () => {
    const plain = "zzz/plain/main.tf";
    const { dir, env } = makeRepo({ ...canonical(), [plain]: 'terraform {\n  backend "local" {}\n}\n' });
    const deny: Reader = (p) => {
      if (p.endsWith(plain)) throw new Error("EACCES synthesized");
      return readFileSync(p, "utf8");
    };
    expect(() => census(dir, env, deny)).toThrow(/EACCES/);
  });
});
