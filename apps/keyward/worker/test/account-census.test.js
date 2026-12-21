// Guard 1 census (#13799, plan "Guard Contract" mutation 7). What it measures, over a closed list of the
// surfaces that deploy, audit or watch keyward:
//   - every 32-hex literal in code (comments stripped; any case, lowered before the compare) is on a
//     reviewed per-file allowlist, and a comment may name only an id that file is allowed;
//   - the main Soleur account id appears in no surface, in any case, code or comment, except once in the code
//     of keyward-revoke.js's pinned LEGACY mode (deletes the two keyward tokens left on it; CTO ruling D3);
//     2026-12-14, #13199 P4 (CTO P4-19, D3): the Terraform state backend URL on that account is exempt
//     exactly once, exact case, in keyward-admin.ts and infra/main.tf only, and stripped before every
//     check here runs. The state backend host is a storage location, not a deploy target;
//   - every Doppler read whose secret name is a string literal (a three-literal getter call, a literal
//     `["secrets", "get", NAME]` argv, or a shell `doppler secrets get NAME`) is on a reviewed list, and
//     every literal `(project, config, name)` tuple (from three-literal getter calls, literal `["secrets",
//     "get", ...]` argv arrays, and shell `doppler secrets get` invocations) is pinned to a reviewed list
//     (#13822, CTO T2);
//   - every environment read whose name contains ACCOUNT or ZONE (`env.X`, `env["X"]`, a destructuring
//     of `process.env` / `Bun.env`, a shell `$X` / `${X}`) is on a reviewed per-file list.
// The Doppler and env extractors run on BOTH the comment-stripped code (exact per-read list) and the raw
// file (its distinct names must be a subset of the same list), so a stripper desync (a regex literal holding
// a lone quote turns the rest of a line into a "comment") cannot hide a read. Name patterns are
// case-insensitive (`env.cfAccountId`, `$cf_zone_id`).
// Guard 3 (apps/keyward/infra/main.test.sh) pins every Terraform account_id to the local, and the
// account-owned deploy token is the runtime backstop.
// RESIDUALS - forms this census does NOT see (stated, not chased):
//   - a computed id (join/concat/fromCharCode), a computed Doppler name, project, or config, or an env
//     name without ACCOUNT or ZONE in it;
//   - an aliased environment (`const e = process.env; e.CF_ACCOUNT_ID`, `Deno.env.get("X")`, a helper that
//     takes the name as an argument);
//   - a multi-name doppler argv (`doppler secrets get A B` captures only A) or a flag-first literal argv
//     (`["secrets", "get", "--plain", NAME]`);
//   - a shell `\` line continuation splitting `doppler secrets get` from its name;
//   - regex-literal tokenization: stripComments does not know JS regex literals or nested `${}` templates;
//     the raw-file pass is the backstop for the Doppler/env extractors and the raw `other` check for ids.
import { describe, expect, test } from "bun:test";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { CF_ACCOUNT_ID } from "../src/config.js";

const ROOT = join(import.meta.dir, "..", "..", "..", "..");
const MAIN_ACCOUNT = "66d4f93f7397f196544e9fe84c3557c2";
const SENTRY_KEY = "f473d6708fcc759122278b9e48222dd9";
const WATCHER = "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts";
const ADMIN = "apps/keyward/bin/keyward-admin.ts";
const AUDIT = "apps/keyward/bin/keyward-custody-audit.sh";
const REVOKE = "apps/keyward/bin/keyward-revoke.js";
// #13199 P4: the state backend URL, exempt once per file in STATE_URL_FILES (stripped before the scan).
const STATE_URL = `https://${MAIN_ACCOUNT}.r2.cloudflarestorage.com`;
const STATE_URL_FILES = new Set([ADMIN, "apps/keyward/infra/main.tf"]);
export function stripStateUrlOnce(f, raw) {
  const exempt = STATE_URL_FILES.has(f);
  if (!exempt) return { exempt, count: null, rest: raw };
  const count = raw.split(STATE_URL).length - 1;
  return { exempt, count, rest: count === 1 ? raw.replace(STATE_URL, "") : raw };
}

const list = (dir, re) => readdirSync(join(ROOT, dir)).filter((f) => re.test(f)).map((f) => `${dir}/${f}`);
const SURFACES = [
  ...list("apps/keyward/bin", /\.(ts|js|sh)$/).filter((f) => !f.endsWith(".test.sh")),
  ...list("apps/keyward/worker/src", /\.js$/),
  ...list("apps/keyward/infra", /\.tf$/),
  WATCHER,
];

// file -> exact sorted list of the 32-hex literals its CODE may hold (one entry per occurrence).
const ALLOWED_HEX = {
  "apps/keyward/bin/keyward-mint.js": [CF_ACCOUNT_ID],
  // LEGACY_ACCT: the pinned legacy delete mode (plan Step 0.5, CTO ruling D3); its exactly-once count is the pin.
  [REVOKE]: [CF_ACCOUNT_ID, MAIN_ACCOUNT].sort(),
  "apps/keyward/infra/variables.tf": [CF_ACCOUNT_ID],
  "apps/keyward/worker/src/config.js": [CF_ACCOUNT_ID, SENTRY_KEY].sort(),
  [WATCHER]: [CF_ACCOUNT_ID],
};
// file -> exact sorted list of the literal Doppler names it reads (one entry per read).
const ALLOWED_DOPPLER = {
  [ADMIN]: [
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "DOPPLER_TOKEN_TF",
    "KEYWARD_CF_ACCOUNT_ID",
    "TF_STATE_AWS_ACCESS_KEY_ID",
    "TF_STATE_AWS_SECRET_ACCESS_KEY",
  ],
};
// file -> exact sorted list of literal (project, config, name) Doppler tuples it reads (#13822, CTO T2).
const ALLOWED_DOPPLER_TUPLES = {
  [ADMIN]: [
    "soleur-infra-privileged/prd/DOPPLER_TOKEN_TF",
    "soleur-infra-privileged/prd/TF_STATE_AWS_ACCESS_KEY_ID",
    "soleur-infra-privileged/prd/TF_STATE_AWS_SECRET_ACCESS_KEY",
    "soleur/prd_terraform/AWS_ACCESS_KEY_ID",
    "soleur/prd_terraform/AWS_SECRET_ACCESS_KEY",
    "soleur/prd_terraform/KEYWARD_CF_ACCOUNT_ID",
  ].sort(),
};
// file -> the distinct ACCOUNT/ZONE env names it may read. The custody audit reads the id deploy passes in
// (the pinned CF_ACCOUNT_ID), never one of its own choosing.
const ALLOWED_ENV = {
  [AUDIT]: ["CF_ACCOUNT_ID"],
};

// `//`, `/* */` (and `#` when hash) comments removed outside "…", '…' and `…` strings.
export function stripComments(src, { hash = false } = {}) {
  let out = "", i = 0, q = null;
  while (i < src.length) {
    const c = src[i];
    if (q) {
      out += c;
      if (c === "\\") out += src[++i] ?? "";
      else if (c === q) q = null;
      i++;
    } else if (c === '"' || c === "'" || c === "`") {
      q = c; out += c; i++;
    } else if (src.startsWith("//", i) || (hash && c === "#")) {
      const j = src.indexOf("\n", i);
      i = j < 0 ? src.length : j;
    } else if (src.startsWith("/*", i)) {
      const j = src.indexOf("*/", i + 2);
      i = j < 0 ? src.length : j + 2;
      out += " ";
    } else {
      out += c; i++;
    }
  }
  return out;
}
const code = (f, src) => (/\.(js|ts)$/.test(f) ? stripComments(src) : f.endsWith(".tf") ? stripComments(src, { hash: true }) : src);

export const hexLiterals = (src) =>
  [...src.matchAll(/(?<![0-9a-fA-F])[0-9a-fA-F]{32}(?![0-9a-fA-F])/g)].map((m) => m[0].toLowerCase()).sort();
// Doppler names read with a literal name: a (project, config, NAME) getter call with any quote style, a
// literal ["secrets", "get", NAME] argv, or a shell `doppler secrets get NAME`.
const Q = `["'\`]`;
const DOPPLER_GET_RE = new RegExp(
  `\\b(?:dopplerGet|get)\\s*\\(\\s*${Q}([^"'\`]*)${Q}\\s*,\\s*${Q}([^"'\`]*)${Q}\\s*,\\s*${Q}([A-Za-z0-9_]+)${Q}\\s*,?\\s*\\)`,
  "g",
);
const DOPPLER_ARGV_RE = new RegExp(`${Q}secrets${Q}\\s*,\\s*${Q}get${Q}\\s*,\\s*${Q}([A-Za-z0-9_]+)${Q}([^\\]]*)\\]`, "g");
const DOPPLER_SHELL_RE = /\bdoppler\s+secrets\s+get\s+([^\n;|&`)]+)/g;
export const dopplerNames = (src) =>
  [
    ...[...src.matchAll(DOPPLER_GET_RE)].map((m) => m[3]),
    ...[...src.matchAll(new RegExp(`${Q}secrets${Q}\\s*,\\s*${Q}get${Q}\\s*,\\s*${Q}([A-Za-z0-9_]+)${Q}`, "g"))].map((m) => m[1]),
    ...[...src.matchAll(/\bdoppler\s+secrets\s+get\s+(?:(?:-[pc]|--project|--config)[ =]\S+\s+|-(?!(?:[pc]|-project|-config)[ =])[a-z-]+\s+)*["']?([A-Za-z0-9_]+)/g)].map((m) => m[1]),
  ].sort();
const argvFlag = (rest, shortF, longF) => {
  const matches = [...rest.matchAll(new RegExp(`${Q}(?:${shortF}|${longF})${Q}\\s*,\\s*${Q}([^"'\`]*)${Q}`, "g"))];
  if (matches.length === 0) return "<unspecified>";
  if (matches.length > 1) return "<duplicate>";
  return matches[0][1];
};
const shellFlag = (rest, shortF, longF) => {
  const matches = [...rest.matchAll(new RegExp(`(?:^|\\s)(?:${shortF}|${longF})(?:=|\\s+)["']?([^\\s"']+)["']?`, "g"))];
  if (matches.length === 0) return "<unspecified>";
  if (matches.length > 1) return "<duplicate>";
  return matches[0][1];
};
export const dopplerTuples = (src) =>
  [
    ...[...src.matchAll(DOPPLER_GET_RE)].map((m) => `${m[1]}/${m[2]}/${m[3]}`),
    ...[...src.matchAll(DOPPLER_ARGV_RE)].map((m) => `${argvFlag(m[2], "-p", "--project")}/${argvFlag(m[2], "-c", "--config")}/${m[1]}`),
    ...[...src.matchAll(DOPPLER_SHELL_RE)]
      .map((m) => {
        const nameMatch = m[1].match(/^(?:(?:-[pc]|--project|--config)[ =]\S+\s+|-(?!(?:[pc]|-project|-config)[ =])[a-z-]+\s+)*["']?([A-Za-z0-9_]+)/);
        return nameMatch ? `${shellFlag(m[1], "-p", "--project")}/${shellFlag(m[1], "-c", "--config")}/${nameMatch[1]}` : null;
      })
      .filter(Boolean),
  ].sort();
const ACCT_NAME = /^[A-Za-z0-9_]*(?:ACCOUNT|ZONE)[A-Za-z0-9_]*$/i;
// Environment reads whose name mentions an account or a zone (any case; `?.` included).
export const envAccountReads = (src) =>
  [
    ...[...src.matchAll(/\benv\s*(?:\?\.|\.|(?:\?\.)?\[\s*["'`])\s*([A-Za-z0-9_]*(?:ACCOUNT|ZONE)[A-Za-z0-9_]*)/gi)].map((m) => m[1]),
    // const { CF_ACCOUNT_ID: acct, ... } = process.env / Bun.env / env
    ...[...src.matchAll(/\{([^{}]*)\}\s*=\s*(?:process\.|Bun\.)?env\b/g)].flatMap((m) =>
      m[1].split(",").map((p) => p.split(":")[0].replace(/["'`\s]/g, "")).filter((n) => ACCT_NAME.test(n))),
  ].sort();
export const shellAccountReads = (src) =>
  [...src.matchAll(/\$\{?([A-Za-z0-9_]*(?:ACCOUNT|ZONE)[A-Za-z0-9_]*)/gi)].map((m) => m[1]).sort();

const read = (f) => readFileSync(join(ROOT, f), "utf8");
const uniq = (a) => [...new Set(a)].sort();

describe("Guard 1 census: account ids in keyward surfaces", () => {
  test("the scan covers every expected surface (anti-vacuity)", () => {
    for (const f of [...Object.keys(ALLOWED_HEX), ...Object.keys(ALLOWED_DOPPLER), ...Object.keys(ALLOWED_DOPPLER_TUPLES), ...Object.keys(ALLOWED_ENV), ...STATE_URL_FILES]) expect(SURFACES).toContain(f);
    expect(Object.keys(ALLOWED_DOPPLER_TUPLES).sort()).toEqual(Object.keys(ALLOWED_DOPPLER).sort());
    for (const f of new Set([...Object.keys(ALLOWED_DOPPLER), ...Object.keys(ALLOWED_DOPPLER_TUPLES)])) {
      expect((ALLOWED_DOPPLER_TUPLES[f] ?? []).map((t) => t.split("/")[2]).sort()).toEqual([...(ALLOWED_DOPPLER[f] ?? [])].sort());
    }
    expect(SURFACES.length).toBeGreaterThanOrEqual(10);
  });

  test("every 32-hex literal in code is on the reviewed allowlist; comments name only allowed ids; no main id anywhere", () => {
    for (const f of SURFACES) {
      const { exempt, count, rest: raw } = stripStateUrlOnce(f, read(f));
      if (exempt) expect({ f, stateUrlCount: count }).toEqual({ f, stateUrlCount: 1 });
      const allowed = ALLOWED_HEX[f] ?? [];
      expect({ f, hex: hexLiterals(code(f, raw)) }).toEqual({ f, hex: allowed });
      const okIds = new Set([CF_ACCOUNT_ID, ...allowed]);
      expect({ f, other: uniq(hexLiterals(raw).filter((h) => !okIds.has(h))) }).toEqual({ f, other: [] });
      if (f !== REVOKE) expect({ f, main: raw.toLowerCase().includes(MAIN_ACCOUNT) }).toEqual({ f, main: false });
    }
  });

  test("every literal-name Doppler read is on the reviewed list, per file (code exact; raw file a subset)", () => {
    for (const f of SURFACES) {
      const allowed = ALLOWED_DOPPLER[f] ?? [];
      expect({ f, names: dopplerNames(code(f, read(f))) }).toEqual({ f, names: allowed });
      const okNames = new Set(allowed);
      expect({ f, rawExtra: uniq(dopplerNames(read(f))).filter((n) => !okNames.has(n)) }).toEqual({ f, rawExtra: [] });
    }
  });

  test("every literal (project, config, name) Doppler tuple is on the reviewed list, per file (code exact; raw file a subset)", () => {
    for (const f of SURFACES) {
      const allowed = ALLOWED_DOPPLER_TUPLES[f] ?? [];
      expect({ f, tuples: dopplerTuples(code(f, read(f))) }).toEqual({ f, tuples: allowed });
      const okTuples = new Set(allowed);
      expect({ f, rawExtra: uniq(dopplerTuples(read(f))).filter((t) => !okTuples.has(t)) }).toEqual({ f, rawExtra: [] });
    }
  });

  test("no surface reads an account or zone id from the environment beyond its reviewed list (code and raw)", () => {
    for (const f of SURFACES) {
      const src = read(f);
      const reads = f.endsWith(".sh") ? shellAccountReads(src) : [...envAccountReads(code(f, src)), ...envAccountReads(src)];
      expect({ f, reads: uniq(reads) }).toEqual({ f, reads: ALLOWED_ENV[f] ?? [] });
    }
  });
});

describe("census extractors (harness rows)", () => {
  test("H2: a fixture with another id is reported, not assumed", () => {
    expect(hexLiterals(`const X = "${MAIN_ACCOUNT}"; // ${CF_ACCOUNT_ID}`)).toEqual([CF_ACCOUNT_ID, MAIN_ACCOUNT].sort());
    expect(hexLiterals(`x = "${MAIN_ACCOUNT.toUpperCase()}"`)).toEqual([MAIN_ACCOUNT]);
    expect(dopplerNames(`dopplerGet("soleur", "prd_terraform", "CF_ACCOUNT_ID")`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(dopplerNames(`get( "soleur" , "prd_terraform" , "CF_ZONE_ID" )`)).toEqual(["CF_ZONE_ID"]);
    expect(dopplerNames(`dopplerGet('soleur', \`prd\`, 'CF_ACCOUNT_ID')`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(dopplerNames(`run("doppler", ["secrets", "get", "CF_ACCOUNT_ID", "--plain"])`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(dopplerNames(`A="$(doppler secrets get CF_ACCOUNT_ID -p soleur -c prd --plain)"`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(dopplerNames(`doppler secrets get --plain -p soleur "CF_ZONE_ID"`)).toEqual(["CF_ZONE_ID"]);
    expect(envAccountReads(`process.env.KEYWARD_WATCH_CF_ACCOUNT_ID; env["CF_ZONE_ID"]`)).toEqual(["CF_ZONE_ID", "KEYWARD_WATCH_CF_ACCOUNT_ID"]);
    expect(envAccountReads(`const { CF_ACCOUNT_ID: acct, PATH } = process.env;`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(envAccountReads(`const {\n  KW_ZONE,\n} = Bun.env;`)).toEqual(["KW_ZONE"]);
    expect(shellAccountReads(`acct="\${KEYWARD_ACCOUNT_ID:?}"; z=$CF_ZONE_ID`)).toEqual(["CF_ZONE_ID", "KEYWARD_ACCOUNT_ID"]);
  });
  test("H4: names in any case and optional-chained env reads are reported", () => {
    expect(envAccountReads(`env.cfAccountId; process.env?.CF_ZONE_ID; env?.["kw_zone"]`)).toEqual(["CF_ZONE_ID", "cfAccountId", "kw_zone"]);
    expect(shellAccountReads(`a=$cf_account_id`)).toEqual(["cf_account_id"]);
  });
  test("H5: a stripper desync hides a read from code() but not from the raw pass", () => {
    const f = "apps/keyward/bin/x.ts";
    const src = `const r = /"/, s = "// "; const a = process.env.CF_ACCOUNT_ID; dopplerGet("p", "c", "CF_ZONE_ID");\n`;
    expect([envAccountReads(code(f, src)), dopplerNames(code(f, src)), dopplerTuples(code(f, src))]).toEqual([[], [], []]);
    expect([envAccountReads(src), dopplerNames(src), dopplerTuples(src)]).toEqual([["CF_ACCOUNT_ID"], ["CF_ZONE_ID"], ["p/c/CF_ZONE_ID"]]);
  });
  test("H6: dopplerTuples catches mutated project/config, trailing commas, empty strings, argv arrays, and shell calls (#13822)", () => {
    expect(dopplerTuples(`get("soleur-infra-privileged", "prd", "AWS_ACCESS_KEY_ID")`)).toEqual([
      "soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID",
    ]);
    expect(dopplerTuples(`dopplerGet('soleur', \`prd\`, 'KEYWARD_CF_ACCOUNT_ID')`)).toEqual([
      "soleur/prd/KEYWARD_CF_ACCOUNT_ID",
    ]);
    expect(
      dopplerTuples(`d.dopplerGet(\n  "soleur-infra-privileged",\n  "prd",\n  "AWS_ACCESS_KEY_ID",\n)`),
    ).toEqual(["soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID"]);
    expect(dopplerNames(`d.dopplerGet(\n  "soleur-infra-privileged",\n  "prd",\n  "AWS_ACCESS_KEY_ID",\n)`)).toEqual([
      "AWS_ACCESS_KEY_ID",
    ]);
    expect(dopplerTuples(`get("", "prd", "AWS_ACCESS_KEY_ID")`)).toEqual(["/prd/AWS_ACCESS_KEY_ID"]);
    expect(
      dopplerTuples(`run("doppler", ["secrets", "get", "AWS_ACCESS_KEY_ID", "-p", "soleur-infra-privileged", "-c", "prd"])`),
    ).toEqual(["soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID"]);
    expect(
      dopplerTuples(`Bun.spawnSync(["doppler", "secrets", "get", "AWS_ACCESS_KEY_ID", "-p", "soleur-infra-privileged", "-c", "prd"])`),
    ).toEqual(["soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID"]);
    expect(dopplerTuples(`run("doppler", ["secrets", "get", "AWS_ACCESS_KEY_ID", "--plain"])`)).toEqual([
      "<unspecified>/<unspecified>/AWS_ACCESS_KEY_ID",
    ]);
    expect(dopplerTuples(`doppler secrets get -p soleur-infra-privileged -c prd AWS_ACCESS_KEY_ID --plain`)).toEqual([
      "soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID",
    ]);
    expect(
      dopplerTuples(`doppler secrets get -p soleur -c prd_terraform -p soleur-infra-privileged -c prd AWS_ACCESS_KEY_ID`),
    ).toEqual(["<duplicate>/<duplicate>/AWS_ACCESS_KEY_ID"]);
    expect(
      dopplerTuples(
        `get("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID"); get("soleur", "prd", "KEYWARD_CF_ACCOUNT_ID")`,
      ),
    ).toEqual(["soleur/prd/KEYWARD_CF_ACCOUNT_ID", "soleur/prd_terraform/AWS_ACCESS_KEY_ID"]);
  });
  // #13199 P4 (CTO P4-19, D3): the state backend host is a storage location, not a deploy target.
  test("S1: a second copy of the state URL is refused", () => {
    expect(stripStateUrlOnce(ADMIN, `a = "${STATE_URL}"; b = "${STATE_URL}"`).count).toBe(2);
  });
  test("S2: the main id outside the URL survives the strip", () => {
    const r = stripStateUrlOnce(ADMIN, `a = "${STATE_URL}"; // ${MAIN_ACCOUNT}`);
    expect([r.count, r.rest.toLowerCase().includes(MAIN_ACCOUNT)]).toEqual([1, true]);
  });
  test("S3: an uppercased URL is not the exempt literal", () => {
    expect(stripStateUrlOnce(ADMIN, `a = "${STATE_URL.toUpperCase()}"`).count).toBe(0);
  });
  test("S4: the URL in a third surface is not stripped", () => {
    const r = stripStateUrlOnce(REVOKE, `a = "${STATE_URL}"`);
    expect([r.exempt, r.rest.includes(MAIN_ACCOUNT)]).toEqual([false, true]);
  });
  test("S5: the URL missing from an exempt file is reported", () => {
    expect(stripStateUrlOnce("apps/keyward/infra/main.tf", `bucket = "soleur-terraform-state"`).count).toBe(0);
  });
  test("H1: a longer hex run is not mistaken for an id", () => {
    expect(hexLiterals("a".repeat(64))).toEqual([]);
  });
  test("H3: comments are stripped, strings are not", () => {
    expect(stripComments(`const u = "https://x//y"; // ${CF_ACCOUNT_ID}\n/* ${MAIN_ACCOUNT} */ 'a#b'`)).toBe(`const u = "https://x//y"; \n  'a#b'`);
    expect(stripComments(`a = "x#y" # ${CF_ACCOUNT_ID}\n`, { hash: true })).toBe(`a = "x#y" \n`);
  });
});
