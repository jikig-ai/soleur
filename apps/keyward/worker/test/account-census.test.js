// Guard 1 census (#13799, plan "Guard Contract" mutation 7): every 32-hex literal and every
// Doppler/env account read in the surfaces that deploy, audit or watch keyward must be on a
// reviewed allowlist. A new account id or a new CF_ACCOUNT_ID read anywhere in them is RED.
import { describe, expect, test } from "bun:test";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { CF_ACCOUNT_ID } from "../src/config.js";

const ROOT = join(import.meta.dir, "..", "..", "..", "..");
const MAIN_ACCOUNT = "66d4f93f7397f196544e9fe84c3557c2";
const LEGACY_R2_ACCOUNT = "4d5ba6f096b2686fbdd404167dd4e125";
const SENTRY_KEY = "f473d6708fcc759122278b9e48222dd9";
const WATCHER = "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts";

const list = (dir, re) => readdirSync(join(ROOT, dir)).filter((f) => re.test(f)).map((f) => `${dir}/${f}`);
const SURFACES = [
  ...list("apps/keyward/bin", /\.(ts|js|sh)$/).filter((f) => !f.endsWith(".test.sh")),
  ...list("apps/keyward/worker/src", /\.js$/),
  ...list("apps/keyward/infra", /\.tf$/),
  WATCHER,
];

// file -> exact sorted list of the 32-hex literals it may hold (one entry per occurrence).
const ALLOWED_HEX = {
  "apps/keyward/bin/keyward-admin.ts": [LEGACY_R2_ACCOUNT],
  "apps/keyward/bin/keyward-mint.js": [CF_ACCOUNT_ID, CF_ACCOUNT_ID, CF_ACCOUNT_ID],
  "apps/keyward/bin/keyward-revoke.js": [CF_ACCOUNT_ID, CF_ACCOUNT_ID, CF_ACCOUNT_ID],
  "apps/keyward/infra/main.tf": [LEGACY_R2_ACCOUNT],
  "apps/keyward/infra/variables.tf": [CF_ACCOUNT_ID],
  "apps/keyward/worker/src/config.js": [CF_ACCOUNT_ID, SENTRY_KEY].sort(),
  [WATCHER]: [CF_ACCOUNT_ID],
};

export const hexLiterals = (src) => [...src.matchAll(/(?<![0-9a-fA-F])[0-9a-f]{32}(?![0-9a-fA-F])/g)].map((m) => m[0]).sort();
// Doppler names read through a (project, config, name) getter call.
export const dopplerNames = (src) =>
  [...src.matchAll(/\b(?:dopplerGet|get)\(\s*"[^"]*"\s*,\s*"[^"]*"\s*,\s*"([A-Za-z0-9_]+)"\s*\)/g)].map((m) => m[1]).sort();
// Environment reads whose name mentions an account or a zone.
export const envAccountReads = (src) =>
  [...src.matchAll(/\benv(?:\.|\[\s*["'`])([A-Z0-9_]*(?:ACCOUNT|ZONE)[A-Z0-9_]*)/g)].map((m) => m[1]).sort();

const read = (f) => readFileSync(join(ROOT, f), "utf8");

describe("Guard 1 census: account ids in keyward surfaces", () => {
  test("the scan covers every expected surface (anti-vacuity)", () => {
    for (const f of Object.keys(ALLOWED_HEX)) expect(SURFACES).toContain(f);
    expect(SURFACES.length).toBeGreaterThanOrEqual(10);
  });

  test("the main Soleur account id appears in no surface", () => {
    for (const f of SURFACES) expect(`${f}: ${read(f).includes(MAIN_ACCOUNT)}`).toBe(`${f}: false`);
  });

  test("every 32-hex literal is on the reviewed allowlist, per file and per occurrence", () => {
    for (const f of SURFACES) expect({ f, hex: hexLiterals(read(f)) }).toEqual({ f, hex: ALLOWED_HEX[f] ?? [] });
  });

  test("keyward-admin reads exactly the reviewed Doppler names", () => {
    expect(dopplerNames(read("apps/keyward/bin/keyward-admin.ts"))).toEqual(
      ["DOPPLER_TOKEN_TF", "KEYWARD_CF_ACCOUNT_ID", "TF_STATE_AWS_ACCESS_KEY_ID", "TF_STATE_AWS_SECRET_ACCESS_KEY"],
    );
  });

  test("no surface reads an account or zone id from the environment", () => {
    for (const f of SURFACES.filter((x) => !x.endsWith(".sh"))) expect({ f, reads: envAccountReads(read(f)) }).toEqual({ f, reads: [] });
  });
});

describe("census extractors (harness rows)", () => {
  test("H2: a fixture with another id is reported, not assumed", () => {
    expect(hexLiterals(`const X = "${MAIN_ACCOUNT}"; // ${CF_ACCOUNT_ID}`)).toEqual([CF_ACCOUNT_ID, MAIN_ACCOUNT].sort());
    expect(dopplerNames(`dopplerGet("soleur", "prd_terraform", "CF_ACCOUNT_ID")`)).toEqual(["CF_ACCOUNT_ID"]);
    expect(dopplerNames(`get( "soleur" , "prd_terraform" , "CF_ZONE_ID" )`)).toEqual(["CF_ZONE_ID"]);
    expect(envAccountReads(`process.env.KEYWARD_WATCH_CF_ACCOUNT_ID; env["CF_ZONE_ID"]`)).toEqual(["CF_ZONE_ID", "KEYWARD_WATCH_CF_ACCOUNT_ID"]);
  });
  test("H1: a longer hex run is not mistaken for an id", () => {
    expect(hexLiterals("a".repeat(64))).toEqual([]);
  });
});
