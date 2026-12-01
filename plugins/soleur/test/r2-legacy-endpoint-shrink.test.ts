// Shrink-only guard on the legacy Cloudflare account's R2 state endpoint (#13199 P1, CTO ruling
// in issue comment 7279117255, item 6).
//
// PROPERTY. Every tracked file outside the knowledge base that opens an s3 backend and names the
// legacy R2 endpoint is in LIVE, every LIVE entry is such a file, and LIVE is a subset of the
// frozen P1_BASELINE (nine roots, three generators). A new root waits for #13199 P4 or needs a CTO
// ruling.
//
// HOW A PHASE SHRINKS IT. Move the file to the new account's LITERAL host (a variable host counts
// as legacy), then delete its line from LIVE in the same PR. Leave P1_BASELINE alone: a rollback
// that restores the file and its LIVE line must stay green. P7 empties both lists.
//
// DECLARED RESIDUALS. Not seen: a generator that keeps the opener and the endpoint in two files; an
// id built from string pieces; a generator whose endpoint arrives only through the environment; a
// file that is not tracked yet. A local `--affected` run does not select this suite for a diff that
// only adds a root elsewhere; CI's unfiltered `test-bun` job runs it on every PR. One diff can edit
// both lists and this file: that is a visible review item, not a security boundary.
//
// This file is not exempt from its own census. The legacy id and the R2 host are joined at run time
// so the source never holds either, which keeps it out of the candidate set.

import { afterAll, describe, expect, test } from "bun:test";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

import { gitCleanEnv } from "./lib/git-clean-env";
import { gitFixtureEnv } from "./lib/git-fixture-env";

const REPO_ROOT = resolve(import.meta.dir, "../../..");

const LEGACY_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const R2_HOST = ["r2", "cloudflarestorage", "com"].join(".");

type Lists = { roots: readonly string[]; generators: readonly string[] };

// Frozen at P1. It may only lose members. Growing it needs a CTO ruling cited on the added line.
const P1_BASELINE: Lists = Object.freeze({
  roots: Object.freeze([
    "apps/cla-evidence/infra/main.tf",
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

// The current list. Phases P3 and later delete lines from it.
const LIVE: Lists = {
  roots: [
    "apps/cla-evidence/infra/main.tf",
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

// The caps. A phase lowers one only together with P1_BASELINE.
const CAPS = { roots: 9, generators: 3 };

type Census = { matches: string[]; noEndpoint: string[] };
type Reader = (path: string) => string;

const TERRAFORM = /\.(?:tf|tofu|hcl|tfvars|tfbackend)(?:\.json)?$/;
const OPENERS = [
  /backend\s+\\?["']s3\\?["']/, // HCL block, also inside an escaped shell string
  /backend\\?["']?\s*[:=]\s*\\?["']s3\\?["']/, // terraform_remote_state, HCL or JSON
  /backend\\?["']\s*:\s*\[?\s*\{\s*\\?["']s3\\?["']\s*:/, // JSON backend block
  /-backend-config\b/, // partial configuration on the command line
];
const HOST_RE = new RegExp(`([^\\s"'/\\\\]*)${R2_HOST.replaceAll(".", "\\.")}`, "gi");
// A literal 32-hex account label, with an optional jurisdiction label, and nothing else.
const LITERAL_ACCOUNT = /^[0-9a-f]{32}\.(?:[a-z]+\.)?$/i;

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

/** True when an s3 backend block has no endpoint setting in its own body, or never closes. */
function hasEndpointlessBlock(text: string): boolean {
  for (const m of text.matchAll(/backend\s+"s3"\s*\{/g)) {
    const start = m.index + m[0].length;
    let depth = 1;
    let end = start;
    while (end < text.length && depth > 0) {
      if (text[end] === "{") depth++;
      else if (text[end] === "}") depth--;
      end++;
    }
    if (depth > 0) return true;
    if (!/^\s*endpoints?\s*=/m.test(text.slice(start, end - 1))) return true;
  }
  return false;
}

function grepFiles(repo: string, env: NodeJS.ProcessEnv, args: string[]): string[] {
  const r = spawnSync("git", ["grep", "-laz", ...args], { cwd: repo, env, encoding: "utf8" });
  // 0 = hits, 1 = none. Anything else (128, a signal, a missing binary) measured nothing.
  if (r.status !== 0 && r.status !== 1) {
    throw new Error(`census: git grep failed in ${repo}: status=${r.status} ${r.stderr ?? r.error}`);
  }
  return r.stdout.split("\0").filter(Boolean);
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
    const opens = p.endsWith(".tfbackend") || OPENERS.some((re) => re.test(text));
    return opens && namesLegacy(text);
  });
  const blocks = grepFiles(repo, env, ["-F", "-e", '"s3"', "--", "*.tf", "*.tofu", skip]);
  const noEndpoint = blocks.filter((p) =>
    hasEndpointlessBlock(stripComments(p, read(join(repo, p)))),
  );
  return { matches: matches.sort(), noEndpoint: noEndpoint.sort() };
}

const WAITS = "#13199: a new root or generator waits for P4 or needs a CTO ruling";

function problems(c: Census, live: Lists, baseline: Lists): string[] {
  const out: string[] = [];
  const all = [...live.roots, ...live.generators];
  const base = new Set([...baseline.roots, ...baseline.generators]);
  const found = new Set(c.matches);
  const listed = new Set(all);
  for (const p of c.matches) {
    if (!listed.has(p)) out.push(`new: ${p} names the legacy R2 endpoint (${WAITS})`);
  }
  for (const p of listed) {
    if (!found.has(p)) out.push(`stale: ${p} no longer names the legacy endpoint; delete its line`);
    if (!base.has(p)) out.push(`not in baseline: ${p} (${WAITS})`);
  }
  if (listed.size !== all.length) out.push("duplicate line in the live list");
  for (const p of live.roots) if (!TERRAFORM.test(p)) out.push(`wrong list: ${p} is not a root`);
  for (const p of live.generators) if (TERRAFORM.test(p)) out.push(`wrong list: ${p} is a root`);
  for (const kind of ["roots", "generators"] as const) {
    const n = new Set(baseline[kind]).size;
    if (n !== CAPS[kind]) out.push(`baseline ${kind}: ${n} distinct, must be ${CAPS[kind]}`);
  }
  for (const p of c.noEndpoint)
    out.push(`no endpoint: ${p} has an s3 backend block that sets no endpoint of its own (#13199)`);
  return out.sort();
}

// ---------------------------------------------------------------------------------------------
// Fixtures: synthesized repositories, one per row, through the same two functions as the live check.

const FIXTURES: string[] = [];
afterAll(() => {
  for (const d of FIXTURES) rmSync(d, { recursive: true, force: true });
});

const OTHER_ID = "0123456789abcdef0123456789abcdef";
const host = (id: string) => `https://${id}.${R2_HOST}`;
const block = (url: string) =>
  `terraform {\n  backend "s3" {\n    bucket    = "b"\n    endpoints = { s3 = "${url}" }\n  }\n}\n`;
const gen = (url: string) => `#!/usr/bin/env bash\ncat > main.tf <<TF\n${block(url)}TF\n`;

type Tree = Record<string, string>;
const canonical = (): Tree => ({
  ...Object.fromEntries(P1_BASELINE.roots.map((p) => [p, block(host(LEGACY_ID))])),
  ...Object.fromEntries(P1_BASELINE.generators.map((p) => [p, gen(host(LEGACY_ID))])),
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
  for (const [p, body] of Object.entries(tree)) {
    mkdirSync(dirname(join(dir, p)), { recursive: true });
    writeFileSync(join(dir, p), body);
  }
  execFileSync("git", ["add", "-A"], { cwd: dir, env });
  return { dir, env };
}

function run(tree: Tree, live: Lists = LIVE_P1, baseline: Lists = P1_BASELINE): string[] {
  const { dir, env } = makeRepo(tree);
  return problems(census(dir, env), live, baseline);
}

// The rows describe P1, so they use a copy of the baseline and do not move when LIVE shrinks.
const LIVE_P1: Lists = { roots: [...P1_BASELINE.roots], generators: [...P1_BASELINE.generators] };
const ROOT = P1_BASELINE.roots[0];
const GEN = P1_BASELINE.generators[0];
const NEW_ROOT = "zzz/infra/main.tf";
const NEW_GEN = "zzz/scripts/provision-new.sh";
const without = (l: readonly string[], p: string) => l.filter((x) => x !== p);
const L = host(LEGACY_ID);

type Row = { id: string; what: string; got: () => string[]; want: RegExp[] };
const newFile = (p: string) => [new RegExp(`^new: ${p.replaceAll(".", "\\.")} .*#13199.*P4`)];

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
    want: [new RegExp(`^stale: ${ROOT} `)],
  },
  {
    id: "M3b",
    what: "a listed generator deleted, line kept",
    got: () => {
      const t = canonical();
      delete t[GEN];
      return run(t);
    },
    want: [new RegExp(`^stale: ${GEN} `)],
  },
  {
    id: "M4",
    what: "a tree with no match at all",
    got: () => run({ "README.md": "nothing here\n" }),
    want: Array.from({ length: 12 }, () => /^stale: /),
  },
  {
    id: "M5",
    what: "a swap: one root out, another in, LIVE edited to match",
    got: () => {
      const t: Tree = { ...canonical(), [NEW_ROOT]: block(L) };
      delete t[ROOT];
      return run(t, { ...LIVE_P1, roots: [...without(LIVE_P1.roots, ROOT), NEW_ROOT] });
    },
    want: [new RegExp(`^not in baseline: ${NEW_ROOT} .*P4`)],
  },
  {
    id: "M6a",
    what: "a new root with its LIVE line and its baseline line",
    got: () => {
      const roots = [...LIVE_P1.roots, NEW_ROOT];
      return run(
        { ...canonical(), [NEW_ROOT]: block(L) },
        { ...LIVE_P1, roots },
        { ...P1_BASELINE, roots },
      );
    },
    want: [/^baseline roots: 10 distinct, must be 9$/],
  },
  {
    id: "M6b",
    what: "a new generator with its LIVE line and its baseline line",
    got: () => {
      const generators = [...LIVE_P1.generators, NEW_GEN];
      return run(
        { ...canonical(), [NEW_GEN]: gen(L) },
        { ...LIVE_P1, generators },
        { ...P1_BASELINE, generators },
      );
    },
    want: [/^baseline generators: 4 distinct, must be 3$/],
  },
  {
    id: "M6c",
    what: "a baseline that repeats a line to hold its length",
    got: () =>
      run(canonical(), LIVE_P1, {
        ...P1_BASELINE,
        roots: [...without(P1_BASELINE.roots, ROOT), P1_BASELINE.roots[1]],
      }),
    want: [/^baseline roots: 8 distinct, must be 9$/, new RegExp(`^not in baseline: ${ROOT} `)],
  },
  {
    id: "M7",
    what: "a second matching file inside a listed root",
    got: () => run({ ...canonical(), "infra/github/extra.tf": block(L) }),
    want: newFile("infra/github/extra.tf"),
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
    what: "a .tfbackend file, which has no opener",
    got: () => run({ ...canonical(), "zzz/prod.tfbackend": `endpoint = "${L}"\n` }),
    want: newFile("zzz/prod.tfbackend"),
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
    id: "M9a",
    what: "an empty s3 backend block",
    got: () => run({ ...canonical(), [NEW_ROOT]: 'terraform {\n  backend "s3" {}\n}\n' }),
    want: [new RegExp(`^no endpoint: ${NEW_ROOT} `)],
  },
  {
    id: "M9b",
    what: "an endpoint setting outside the block only",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    bucket = "b"\n  }\n}\nlocals {\n  endpoint = "x"\n}\n',
      }),
    want: [new RegExp(`^no endpoint: ${NEW_ROOT} `)],
  },
  {
    id: "M9c",
    what: "a block that never closes",
    got: () => run({ ...canonical(), [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    endpoint = "x"\n' }),
    want: [new RegExp(`^no endpoint: ${NEW_ROOT} `)],
  },
  {
    id: "M9d",
    what: "a commented endpoint setting inside the block",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: 'terraform {\n  backend "s3" {\n    # endpoint = "x"\n  }\n}\n',
      }),
    want: [new RegExp(`^no endpoint: ${NEW_ROOT} `)],
  },
  {
    id: "M9e",
    what: "an empty s3 backend block in an OpenTofu file",
    got: () => run({ ...canonical(), "zzz/main.tofu": 'terraform {\n  backend "s3" {}\n}\n' }),
    want: [/^no endpoint: zzz\/main\.tofu /],
  },
  {
    id: "M11a",
    what: "an empty census against the real lists",
    got: () => problems({ matches: [], noEndpoint: [] }, LIVE_P1, P1_BASELINE),
    want: Array.from({ length: 12 }, () => /^stale: /),
  },
  {
    id: "M11b",
    what: "a duplicate LIVE line",
    got: () => run(canonical(), { ...LIVE_P1, roots: [...LIVE_P1.roots, ROOT] }),
    want: [/^duplicate line/],
  },
  {
    id: "M11c",
    what: "lines filed under the wrong list",
    got: () =>
      run(canonical(), {
        roots: [...without(LIVE_P1.roots, ROOT), GEN],
        generators: [...without(LIVE_P1.generators, GEN), ROOT],
      }),
    want: [/^wrong list: .* is a root$/, /^wrong list: .* is not a root$/],
  },
  { id: "C1", what: "the canonical twelve", got: () => run(canonical()), want: [] },
  {
    id: "C2",
    what: "another account's host, a commented backend, a default with no opener, a record",
    got: () =>
      run({
        ...canonical(),
        [NEW_ROOT]: block(host(OTHER_ID)),
        "zzz/eu/main.tf": block(host(`${OTHER_ID}.eu`)),
        "zzz/commented/main.tf": block(L).replace(/^/gm, "# "),
        "zzz/slashed/main.tf": block(L).replace(/^/gm, "// "),
        "zzz/variables.tf": `variable "endpoint" {\n  default = "${L}"\n}\n`,
        [["knowledge-base", "x.md"].join("/")]: block(L),
      }),
    want: [],
  },
  {
    id: "C3a",
    what: "a P4-style shrink: files moved, LIVE lines deleted",
    got: () =>
      run(
        { ...canonical(), [ROOT]: block(host(OTHER_ID)), [GEN]: gen(host(OTHER_ID)) },
        { roots: without(LIVE_P1.roots, ROOT), generators: without(LIVE_P1.generators, GEN) },
      ),
    want: [],
  },
];

const ROW_IDS =
  "M1 M2 M3a M3b M4 M5 M6a M6b M6c M7 M8a M8b M8c M8d M8e M8f M8g M8h M8i M9a M9b M9c M9d M9e " +
  "M11a M11b M11c C1 C2 C3a";

describe("legacy R2 endpoint shrink list (#13199)", () => {
  test("live tree: the census is exactly LIVE and LIVE is inside the frozen baseline", () => {
    expect(problems(census(REPO_ROOT), LIVE, P1_BASELINE)).toEqual([]);
  });

  test("the row table is complete, so an emptied table is red", () => {
    expect(ROWS.map((r) => r.id).join(" ")).toBe(ROW_IDS);
  });

  for (const row of ROWS) {
    test(`${row.id}: ${row.what}`, () => {
      const got = row.got();
      expect(got).toHaveLength(row.want.length);
      row.want.forEach((re, i) => expect(got[i]).toMatch(re));
    });
  }

  test("C3b: a rollback that restores the files and their LIVE lines is green", () => {
    const shrunk = { ...LIVE_P1, roots: without(LIVE_P1.roots, ROOT) };
    expect(run({ ...canonical(), [ROOT]: block(host(OTHER_ID)) }, shrunk)).toEqual([]);
    expect(run(canonical(), { ...shrunk, roots: [...shrunk.roots, ROOT] })).toEqual([]);
  });

  test("M10a: a directory that is not a repository throws, never an empty census", () => {
    const dir = fixtureDir();
    expect(() => census(dir, gitFixtureEnv(dir))).toThrow(/git grep failed/);
  });

  test("M10b: a candidate that cannot be read throws", () => {
    const { dir, env } = makeRepo(canonical());
    const deny: Reader = () => {
      throw new Error("EACCES synthesized");
    };
    expect(() => census(dir, env, deny)).toThrow(/EACCES/);
  });
});
