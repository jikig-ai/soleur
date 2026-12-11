#!/usr/bin/env bun
// Old-vs-new equivalence sweep for the parity suite's readers (#13917, CTO ruling G7).
//
// Usage (from the repo root):
//   bun knowledge-base/project/specs/feat-one-shot-13922-13917-fix-round-cap-hcl-lexer/equivalence-sweep.ts \
//     --base <sha> [--head <sha>|worktree] --reader <old>[=<new>[|<new>...]] [--reader ...] [--no-capture] [--keep]
//
// What it does, per run:
//   1. Materialises the suite (plugins/soleur/test/terraform-target-parity.test.ts, its census sibling and test/lib/)
//      at --base and at --head (default: the working tree) under <repo>/.sweep-tmp/, with REPO_ROOT pinned to the real
//      repo root so every read the suite makes still sees the live tree.
//   2. Call capture: an instrumented copy of the BASE suite, where each named reader records every distinct argument
//      tuple it is called with, runs under `bun test` (the full suite; it must pass). That is the call-capture half of G7.
//   3. Real inputs: every `git ls-files apps/web-platform/infra/ | grep -E '\.tf$'` file and every
//      `.github/workflows/*.yml`, fed to each reader in the shape it takes. The run FAILS if either population is below
//      its floor (91 / 114), so a broken enumeration cannot report a vacuous zero.
//   4. Replay: each input goes to the old reader (base module) and to each new reader (head module); return value,
//      thrown message and in-place argument mutation are compared. Every difference is printed.
//
// Exit 0 = no difference; 1 = differences (each printed); 2 = usage or harness error. Nothing is committed from a run:
// the capture and both copies live in .sweep-tmp/ and are deleted unless --keep.
import { spawnSync } from "child_process";
import { closeSync, cpSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, readSync, rmSync, writeFileSync } from "fs";
import { join, resolve } from "path";
import { parse as parseYaml } from "yaml";

const TF_FLOOR = 91;
const YML_FLOOR = 114;
const SUITE_REL = "plugins/soleur/test/terraform-target-parity.test.ts";
const COPY_RELS = [SUITE_REL, "plugins/soleur/test/web-host-escrow-preflight-census.test.ts", "plugins/soleur/test/lib"];
const REPO = resolve(spawnSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).stdout.trim());
const TMP = join(REPO, ".sweep-tmp");

function die(msg: string): never {
  console.error(`equivalence-sweep: ${msg}`);
  process.exit(2);
}

// ---- argv ----
const argv = process.argv.slice(2);
let base = "";
let head = "worktree";
let capture = true;
let captureOnly = false;
let useCaptures = false;
/** --ws: also count the differences that remain after blank runs collapse and line-end blanks go (a reader whose output
 *  text changed only in spacing, such as a continuation join, is told apart from one whose lines changed). */
let ws = false;
let keep = false;
const readers: { old: string; news: string[] }[] = [];
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === "--base") base = argv[++i] ?? "";
  else if (a === "--head") head = argv[++i] ?? "";
  else if (a === "--no-capture") capture = false;
  else if (a === "--capture-only") captureOnly = true;
  else if (a === "--use-captures") { capture = false; useCaptures = true; }
  else if (a === "--keep") keep = true;
  else if (a === "--ws") ws = true;
  else if (a === "--reader") {
    const spec = argv[++i] ?? "";
    const [old, rhs] = spec.split("=");
    if (!/^\w+$/.test(old)) die(`bad --reader ${spec}`);
    readers.push({ old, news: rhs ? rhs.split("|") : [old] });
  } else die(`unknown argument ${a}`);
}
if (!base || readers.length === 0) die("need --base <sha> and at least one --reader");
const baseSha = spawnSync("git", ["rev-parse", "--verify", `${base}^{commit}`], { cwd: REPO, encoding: "utf8" });
if (baseSha.status !== 0) die(`--base ${base} is not a commit`);

// ---- materialise ----
function materialise(ref: string, dir: string): string {
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  if (ref === "worktree") {
    for (const rel of COPY_RELS) cpSync(join(REPO, rel), join(dir, rel), { recursive: true });
  } else {
    const ar = spawnSync("bash", ["-c", `git archive "$1" "\${@:2}" | tar -x -C "$0"`, dir, ref, ...COPY_RELS], { cwd: REPO, encoding: "utf8" });
    if (ar.status !== 0) die(`git archive ${ref} failed: ${ar.stderr}`);
  }
  const suite = join(dir, SUITE_REL);
  let src = readFileSync(suite, "utf8");
  const rootDecl = 'const REPO_ROOT = resolve(import.meta.dir, "../../..");';
  if (src.split(rootDecl).length !== 2) die(`${ref}: REPO_ROOT declaration not found exactly once`);
  src = src.replace(rootDecl, `const REPO_ROOT = ${JSON.stringify(REPO)};`);
  writeFileSync(suite, src);
  return suite;
}

/** Rename a top-level reader to NAME__swOrig and return the rewritten source (fails loud when it is not found once). */
function renameReader(src: string, name: string): string {
  const fn = new RegExp(`^function ${name}(?=[<(])`, "m");
  const cn = new RegExp(`^const ${name}(?= =)`, "m");
  const hits = [fn, cn].filter((re) => re.test(src));
  if (hits.length === 1) return src.replace(hits[0], (m) => `${m}__swOrig`);
  // Imported from ./lib/hcl-text: alias the import.
  const imp = /^import \{([^}]*)\} from "\.\/lib\/hcl-text";$/m.exec(src);
  if (hits.length === 0 && imp && new RegExp(`\\b${name}\\b`).test(imp[1])) {
    const list = imp[1].replace(new RegExp(`\\b${name}\\b`), `${name} as ${name}__swOrig`);
    return src.replace(imp[0], `import {${list}} from "./lib/hcl-text";`);
  }
  die(`reader ${name}: found ${hits.length} top-level declarations and no ./lib/hcl-text import`);
}

const stubHeader = `const __swAny: any = new Proxy(function () {}, { get: () => __swAny, apply: () => __swAny });
const describe = __swAny, test = __swAny, expect = __swAny, beforeAll = __swAny, afterAll = __swAny, beforeEach = __swAny, afterEach = __swAny;
`;

/** A module copy: bun:test stubbed (no describe body runs), every top-level function/const and import re-exported. */
function moduleCopy(suite: string): string {
  let src = readFileSync(suite, "utf8");
  const imp = /^import \{[^}]*\} from "bun:test";$/m;
  if (!imp.test(src)) die(`${suite}: bun:test import not found`);
  src = src.replace(imp, stubHeader);
  const names = new Set<string>();
  for (const m of src.matchAll(/^(?:function|const|let|class)\s+([A-Za-z_$][\w$]*)/gm)) names.add(m[1]);
  for (const m of src.matchAll(/^import \{([^}]*)\} from "\.\/lib\/[^"]+";$/gm))
    for (const n of m[1].split(",")) { const t = n.trim().split(/\s+as\s+/).pop(); if (t) names.add(t); }
  names.delete("__swAny");
  for (const n of ["describe", "test", "expect", "beforeAll", "afterAll", "beforeEach", "afterEach"]) names.delete(n);
  src += `\nexport { ${[...names].join(", ")} };\n`;
  // The lexer module's exports too (a reader the suite does not import, such as hclLine, is still compared).
  if (existsSync(join(suite, "..", "lib", "hcl-text.ts"))) src += `export * from "./lib/hcl-text";\n`;
  const out = suite.replace(/\.test\.ts$/, ".module.ts");
  writeFileSync(out, src);
  return out;
}

// ---- real inputs ----
const tfRels = spawnSync("git", ["ls-files", "apps/web-platform/infra/"], { cwd: REPO, encoding: "utf8" }).stdout.split("\n").filter((p) => /\.tf$/.test(p));
const ymlRels = readdirSync(join(REPO, ".github/workflows")).filter((f) => f.endsWith(".yml")).sort().map((f) => `.github/workflows/${f}`);
console.log(`inputs: tf=${tfRels.length} (floor ${TF_FLOOR}) yml=${ymlRels.length} (floor ${YML_FLOOR})`);
if (tfRels.length < TF_FLOOR || ymlRels.length < YML_FLOOR) die("a real-input population is below its floor");
const tfTexts = tfRels.map((p) => readFileSync(join(REPO, p), "utf8"));
const ymlTexts = ymlRels.map((p) => readFileSync(join(REPO, p), "utf8"));
const allTexts = [...tfTexts, ...ymlTexts];

type Args = unknown[];
/** Real-input argument tuples for a reader, built with the OLD module's helpers (the base is the reference). */
function realInputs(name: string, old: Record<string, any>): Args[] {
  const strip = (t: string): string => (old.stripCommentsBlankHeredoc as (x: string) => string)(t);
  const keepHd = (t: string): string => (old.stripCommentsKeepHeredoc as (x: string) => string)(t);
  const lines = () => allTexts.flatMap((t) => t.split("\n"));
  const topTf = tfRels.map((p, i) => [p, tfTexts[i]] as const).filter(([p]) => /^apps\/web-platform\/infra\/[^/]+\.tf$/.test(p));
  switch (name) {
    case "hclLexText": case "hclBlankText": case "hclExprText": case "stripComments": case "stripHclComments":
    case "stripYamlViaHclRules": case "stripCommentsKeepHeredoc": case "stripCommentsBlankHeredoc": case "hclUnreadable":
    case "g2Code": case "shellLogicalLines":
      return allTexts.map((t) => [t]);
    case "heredocAware":
      return allTexts.flatMap((t) => [[t, true], [t, false]]);
    case "hclLine":
      return lines().flatMap((l) => [[l], [l, [], true]]);
    case "stripLineComment": case "heredocOpen":
      return lines().map((l) => [l]);
    case "extractTerraformDataResources":
      return tfTexts.flatMap((t) => [[strip(t)], [(old.stripComments ?? old.stripHclComments)(t)]]);
    case "isSshProvisioned":
      return tfTexts.flatMap((t) => (old.extractTerraformDataResources(strip(t)) as { body: string }[]).map((r) => [r.body]));
    case "tfResourceBody": {
      const out: Args[] = [];
      for (const t of tfTexts) {
        const s = strip(t);
        for (const addr of [...(old.declaredAddrs(s) as string[]), "terraform_data.no_such_resource"]) out.push([[s], addr], [[s], addr, [keepHd(t)]]);
      }
      const ss = topTf.map(([, t]) => strip(t));
      const rr = topTf.map(([, t]) => keepHd(t));
      for (const addr of ss.flatMap((s) => old.declaredAddrs(s) as string[])) out.push([ss, addr], [ss, addr, rr]);
      return out;
    }
    case "bridgeApplyViolations": {
      const doc = parseYaml(readFileSync(join(REPO, ".github/workflows/apply-web-platform-infra.yml"), "utf8"));
      const tf = Object.fromEntries(topTf.map(([p, t]) => [join(REPO, p), t]));
      return [[doc, tf, readFileSync(join(REPO, "tests/scripts/lib/apply-refusals.sh"), "utf8")]];
    }
    case "g2Census": case "g2Verdict":
      return [[Object.fromEntries(ymlRels.map((p, i) => [p.split("/").pop(), ymlTexts[i]]))]];
    case "g2ScriptHits": {
      const pop = old.g2TrackedScripts() as string[];
      return pop.map((rel) => [rel, readFileSync(join(REPO, rel), "utf8")]);
    }
    default:
      return [];
  }
}

// ---- capture ----
const capDir = join(TMP, "captures");
function runCapture(): void {
  const dir = join(TMP, "cap");
  const suite = materialise(base, dir);
  let src = readFileSync(suite, "utf8");
  for (const r of readers) src = renameReader(src, r.old);
  const rec = `
import { appendFileSync as __swA, mkdirSync as __swMk } from "fs";
// Dedup key per call, cheap on the hot path: a string arg (or an all-string array) is keyed by an interned id (the
// engine caches a string's hash, so a memo-hit text costs one lookup), anything else by its JSON. Only a new key is
// serialised and written.
const __swSeen = new Set<string>();
const __swIds = new Map<string, number>();
const __swId = (s: string): number => { let n = __swIds.get(s); if (n === undefined) { n = __swIds.size; __swIds.set(s, n); } return n; };
function __swKey(v: unknown): string {
  if (typeof v === "string") return "s" + __swId(v);
  if (Array.isArray(v) && v.every((x) => typeof x === "string")) return "a[" + v.map((x) => __swId(x)).join(",") + "]";
  try { return "j" + JSON.stringify(v); } catch { return "x"; }
}
function __swRec(name: string, a: unknown[]): void {
  const key = name + "|" + a.map(__swKey).join("|");
  if (__swSeen.has(key)) return;
  __swSeen.add(key);
  let s: string | undefined;
  try { s = JSON.stringify(a, (_k, v) => (v === undefined ? { __swU: 1 } : v)); } catch { return; }
  if (s === undefined) return;
  __swMk(${JSON.stringify(capDir)}, { recursive: true });
  __swA(${JSON.stringify(capDir)} + "/" + name + ".jsonl", s + "\\n");
}
// Only the DECLARED parameters are recorded: \`lines.map(stripLineComment)\` also passes (index, array), which the reader
// ignores and which would make every call distinct and huge.
const __swArities = new Map<unknown, number>();
function __swArity(fn: (...a: any[]) => unknown): number {
  let n = __swArities.get(fn);
  if (n !== undefined) return n;
  const src = Function.prototype.toString.call(fn);
  const open = src.indexOf("(");
  let depth = 0, q = "", count = 0, any = false;
  for (let i = open; i < src.length; i++) {
    const c = src[i];
    if (q) { if (c.charCodeAt(0) === 92) i++; else if (c === q) q = ""; continue; }
    if (c === '"' || c === "'" || c.charCodeAt(0) === 96) { q = c; any = true; continue; }
    if ("([{".includes(c)) { depth++; if (depth > 1) any = true; continue; }
    if (")]}".includes(c)) { depth--; if (depth === 0) break; continue; }
    if (depth === 1 && c === ",") { count++; continue; }
    if (depth === 1 && c.trim() !== "") any = true;
  }
  n = any ? count + 1 : 0;
  __swArities.set(fn, n);
  return n;
}
${readers.map((r) => `function ${r.old}(...a: any[]): any { __swRec(${JSON.stringify(r.old)}, a.slice(0, __swArity(${r.old}__swOrig))); return (${r.old}__swOrig as any)(...a); }`).join("\n")}
`;
  writeFileSync(suite, src + rec);
  rmSync(capDir, { recursive: true, force: true });
  const t0 = Date.now();
  // A wider per-test timeout only: recording costs time per call, and a row that times out is not a verdict.
  const run = spawnSync("bun", ["test", "--timeout", "120000", suite], { cwd: REPO, encoding: "utf8", maxBuffer: 1 << 28, timeout: 540_000 });
  const tail = `${run.stdout}\n${run.stderr}`.split("\n").filter((l) => /^\s*\d+ (pass|fail)$|^Ran /.test(l)).join(" | ");
  console.log(`capture: base suite run rc=${run.status} in ${Math.round((Date.now() - t0) / 1000)}s: ${tail}`);
  writeFileSync(join(TMP, "capture-run.log"), `${run.stdout}\n${run.stderr}`);
  for (const l of `${run.stdout}\n${run.stderr}`.split("\n").filter((x) => /^\(fail\)/.test(x))) console.log(`  ${l}`);
  if (run.status !== 0) die(`the instrumented base suite did not pass; its captures are not a complete record (log: ${join(TMP, "capture-run.log")})`);
}

/** Captured tuples, one JSON line each, read lazily (a capture can be gigabytes). */
function* captureLines(name: string): Generator<Args> {
  const f = join(capDir, `${name}.jsonl`);
  if (!existsSync(f)) return;
  const revive = (_k: string, v: any) => (v && typeof v === "object" && !Array.isArray(v) && v.__swU === 1 && Object.keys(v).length === 1 ? undefined : v);
  const fd = openSync(f, "r");
  const buf = Buffer.alloc(1 << 24);
  let rest = "";
  try {
    for (;;) {
      const n = readSync(fd, buf, 0, buf.length, null);
      if (n === 0) break;
      const chunk = rest + buf.toString("utf8", 0, n);
      const lines = chunk.split("\n");
      rest = lines.pop() ?? "";
      for (const l of lines) if (l) yield JSON.parse(l, revive) as Args;
    }
    if (rest) yield JSON.parse(rest, revive) as Args;
  } finally {
    closeSync(fd);
  }
}
function countLines(name: string): number {
  let n = 0;
  for (const _ of captureLines(name)) n++;
  return n;
}

// ---- replay ----
const replacer = (_k: string, v: unknown) => (v instanceof Map ? { __map: [...v] } : v instanceof Set ? { __set: [...v] } : v);
/** Characters of string data in `v`, stopping once past `cap` (a cheap size probe, no serialisation). */
function sizeOver(v: unknown, cap: number): boolean {
  let n = 0;
  const walk = (x: unknown): boolean => {
    if (typeof x === "string") n += x.length;
    else if (Array.isArray(x)) { for (const y of x) if (walk(y)) return true; }
    else if (x && typeof x === "object") { for (const y of Object.values(x)) if (walk(y)) return true; }
    return n > cap;
  };
  return walk(v);
}
/** One reader call's observable outcome: its return value and its arguments afterwards (an in-place mutation, as
 *  hclLine's `st`), or the thrown message. Arguments over 256K characters are not cloned or re-serialised: none of the
 *  readers mutates a text or a text array, and copying megabyte tuples twice per call made a replay take minutes. */
function outcome(fn: (...a: any[]) => unknown, args: Args, large: boolean): string {
  const a = large ? args : structuredClone(args);
  try {
    const r = fn(...a);
    return JSON.stringify(large ? { r } : { r, a }, replacer);
  } catch (e) {
    return JSON.stringify({ err: String((e as Error)?.message ?? e) });
  }
}
const preview = (s: string) => (s.length > 300 ? `${s.slice(0, 300)}… (${s.length} chars)` : s);

async function main(): Promise<void> {
  mkdirSync(TMP, { recursive: true });
  try {
    if (capture) runCapture();
    if (captureOnly) { keep = true; console.log(`capture kept in ${capDir}; replay with --use-captures`); return; }
    const oldMod = await import(moduleCopy(materialise(base, join(TMP, "old"))));
    const newMod = await import(moduleCopy(materialise(head, join(TMP, "new"))));
    let diffs = 0;
    for (const { old, news } of readers) {
      const oldFn = oldMod[old];
      if (typeof oldFn !== "function") die(`base has no top-level reader ${old}`);
      const capN = capture || useCaptures ? countLines(old) : 0;
      if (useCaptures && capN === 0) console.log(`  note: no captured calls for ${old}`);
      const real = realInputs(old, oldMod);
      for (const nn of news) {
        const newFn = newMod[nn];
        if (typeof newFn !== "function") die(`head has no top-level reader ${nn}`);
        let n = 0;
        let d = 0;
        let dws = 0;
        const t0 = Date.now();
        const sets: [string, Iterable<Args>][] = [["captured", capN ? captureLines(old) : []], ["real", real]];
        for (const [kind, set] of sets) {
          for (const args of set) {
            n++;
            const large = sizeOver(args, 256 * 1024);
            const o = outcome(oldFn, args, large);
            const w = outcome(newFn, args, large);
            if (o !== w) {
              d++;
              const norm = (x: string) => x.replace(/(?: |\\t)+/g, " ").replace(/ ?\\n ?/g, "\\n");
              const real_ = !ws || norm(o) !== norm(w);
              if (real_) dws++;
              if (real_ && dws <= 10) {
                console.log(`  DIFF ${old} -> ${nn} (${kind}): args=${preview(JSON.stringify(args))}\n    old=${preview(o)}\n    new=${preview(w)}`);
                // A text result: the lines only one side has, blank runs collapsed (what actually moved).
                const ro = JSON.parse(o).r;
                const rw = JSON.parse(w).r;
                if (typeof ro === "string" && typeof rw === "string") {
                  const ln = (x: string) => x.split("\n").map((l) => l.replace(/[ \t]+/g, " ").trim());
                  const [a, b] = [ln(ro), ln(rw)];
                  const [A, B] = [new Set(a), new Set(b)];
                  for (const l of a.filter((x) => !B.has(x)).slice(0, 6)) console.log(`    old-only line: ${preview(l)}`);
                  for (const l of b.filter((x) => !A.has(x)).slice(0, 6)) console.log(`    new-only line: ${preview(l)}`);
                }
              }
            }
          }
        }
        console.log(`reader ${old} -> ${nn}: captured=${capN} real=${real.length} compared=${n} differing=${d}${ws ? ` differing-after-ws-normalisation=${dws}` : ""} (${Math.round((Date.now() - t0) / 1000)}s)`);
        diffs += d;
      }
    }
    console.log(`equivalence-sweep: base=${baseSha.stdout.trim().slice(0, 10)} head=${head} differing=${diffs}`);
    process.exitCode = diffs === 0 ? 0 : 1;
  } finally {
    if (!keep) rmSync(TMP, { recursive: true, force: true });
  }
}
await main();
