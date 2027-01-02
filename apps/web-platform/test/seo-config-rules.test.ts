import { describe, test, expect } from "vitest";
import { readFileSync, existsSync, readdirSync, mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import path from "node:path";
import {
  escapeRegExp,
  extractResourceBody,
  extractRuleBlocks,
  quotedAttr,
  stripHclComments,
} from "./lib/terraform-hcl-blocks";

// Source-text regression guard for the host-scoped Email Obfuscation
// Configuration Rule.
//
// The full rationale — the GSC "Not found (404)" report, the 30-href census,
// why not robots.txt, why not zone-wide, and what the change trades away —
// lives in the header of the artifact this guards:
//   apps/web-platform/infra/seo-config-rules.tf
// It is deliberately NOT restated here; a duplicated rationale drifts the
// moment one copy is edited.
//
// What this file guards: the rule exists, is live, disables the feature, is
// registered for auto-apply, and — the load-bearing part — is scoped to
// EXACTLY the two marketing hosts.
//
// The scope assertion is exact-equality against a canonical expression rather
// than a deny-list of forbidden hostnames. That is deliberate: a deny-list
// constrains SPELLING, not SCOPE, and review demonstrated three separate
// mutants that name no forbidden host yet widen the rule to every subdomain
// in the zone (`or ends_with(http.host, ".soleur.ai")`,
// `or (http.zone_name eq "soleur.ai")`, a tautological disjunct). Each of
// those reintroduces the rejected zone-wide option through a guard whose
// stated purpose is to prevent it. Exact equality is appropriate here because
// the value is committed source text with zero measurement variance — there is
// no flake surface, and an expression edit SHOULD require a deliberate test
// update.
//
// Mirrors the sibling source-text-assertion precedent
// `apps/web-platform/test/seo-rulesets-noindex.test.ts` (vitest + readFileSync
// of a committed infra/*.tf, asserting load-bearing literals rather than
// parsing the format — there is no HCL parser in the toolchain).

const REPO_ROOT = path.resolve(__dirname, "../../..");
const TF_PATH = path.join(
  REPO_ROOT,
  "apps/web-platform/infra/seo-config-rules.tf",
);
const WORKFLOW_PATH = path.join(
  REPO_ROOT,
  ".github/workflows/apply-web-platform-infra.yml",
);
// `adopt_seo_config_entrypoint` lives here, not in seo-config-rules.tf: 50 of
// the root's 51 variables are declared in variables.tf and the one outlier was
// drift.
const VARIABLES_PATH = path.join(
  REPO_ROOT,
  "apps/web-platform/infra/variables.tf",
);

// The pull_request plan's inert -var-file fixture (#13461); the tfvars walk exempts it by identity only.
const PR_PLAN_INERT_FIXTURE = "apps/web-platform/infra/tests/pr-plan-inert.tfvars";
// The tfvars walk's ONLY exemption: exact path identity, and only while the file names no origin-TLS variable.
function isInertFixtureExempt(rel: string, content: string): boolean {
  return rel === PR_PLAN_INERT_FIXTURE && !/enable_origin_tls_/i.test(content);
}

const RESOURCE_NAME = "seo_config_settings";
const RESOURCE_ADDRESS = `cloudflare_ruleset.${RESOURCE_NAME}`;

/**
 * The one expression the rule is permitted to carry, in DECODED form (HCL
 * backslash escapes resolved). Changing the rule's scope is a deliberate,
 * reviewed act — updating this constant alongside it is the feature, not
 * friction.
 */
const CANONICAL_EXPRESSION = '(http.host in {"soleur.ai" "www.soleur.ai"})';

/**
 * The pre-existing dashboard-created rule this resource had to ADOPT, and the
 * ID of the ruleset it lives in. A `kind = "zone"` ruleset owns its phase
 * entrypoint as a whole-list replacement, so leaving this rule out of the
 * config would DELETE it from production rather than leave it alone (#6767).
 *
 * Adopted `flexible` on `app.soleur.ai` + `lb-staging.soleur.ai` on 2026-07-20;
 * made `strict` on `app.soleur.ai` only by the origin-TLS cleanup (ADR-321
 * item 13, #10479), which also removed the canary and strict-flip rules. The
 * rule is selected by its pinned `ref`, never by its `ssl` value: the value is
 * what a rollback changes, so it cannot also be the selector. A rollback to
 * `flexible` is a reviewed forward PR that edits these constants in the same
 * diff (runbooks/origin-tls-strict-flip.md "Rollback").
 */
const ADOPTED_SSL_EXPRESSION = '(http.host eq "app.soleur.ai")';
const ADOPTED_SSL_DESCRIPTION = "Strict SSL for app.soleur.ai (ADR-321, #10479)";
const ADOPTED_SSL_MODE = "strict";
const ADOPTED_RULESET_ID = "a21ac79d368f425a95c895c43a090d57";
const ADOPTED_SSL_REF = "dcb85b75bc3c4f4aa2a8c13a080bf854";

/** Hosts the rule MUST cover. */
const IN_SCOPE_HOSTS = ["soleur.ai", "www.soleur.ai"];

/**
 * Hosts that MUST NOT be caught. `app.` is the login-gated product host,
 * `deploy.` the Cloudflare Access surface, `api.` the Supabase REST root —
 * none serve marketing copy.
 */
const OUT_OF_SCOPE_HOSTS = [
  "app.soleur.ai",
  "deploy.soleur.ai",
  "deploy-web-1.soleur.ai",
  "deploy-web-2.soleur.ai",
  "api.soleur.ai",
];

// Comment-stripping (`stripHclComments`), decoded attribute reads
// (`quotedAttr`), and literal escaping (`escapeRegExp`) now live in
// ./lib/terraform-hcl-blocks — the lifted copies (#8364 review). The
// block-comment arm is load-bearing for the extraction helpers: brace
// counting cannot see comments, and a `/* rules { … } */`-wrapped rule
// otherwise still counts toward the pin.
/** Every rules block in the ruleset, comment-stripped. */
function allRuleBlocks(): string[] {
  const tf = stripHclComments(readFileSync(TF_PATH, "utf-8"));
  return extractRuleBlocks(extractResourceBody(tf, RESOURCE_NAME));
}

/**
 * The ruleset carries two rules with opposite host scopes, so every scope
 * assertion has to name which one it means. Selecting on the action parameter
 * rather than on position means reordering the blocks cannot silently point an
 * assertion at the wrong rule.
 */
function ruleWithParam(param: RegExp): string {
  const matches = allRuleBlocks().filter((r) => param.test(r));
  expect(
    matches,
    `expected exactly one rule matching ${param}`,
  ).toHaveLength(1);
  return matches[0];
}

/** This PR's rule: disables Email Obfuscation on the marketing hosts. */
function obfuscationRule(): string {
  return ruleWithParam(/email_obfuscation\s*=/);
}

/** The adopted pre-existing rule (strict SSL on app.soleur.ai), selected by its pinned ref. */
function adoptedSslRule(): string {
  return ruleWithParam(new RegExp(`ref\\s*=\\s*"${ADOPTED_SSL_REF}"`));
}

/**
 * The 2026-08-16 outage mitigation: `ssl = "full"` on the marketing hosts so the
 * edge accepts the expired GitHub Pages origin cert.
 *
 * Selected on `"full"` specifically, never on a bare /ssl\s*=/ — that would also
 * match the adopted `"strict"` rule and make `ruleWithParam`'s
 * exactly-one assertion fail confusingly. It also means a mutant that widens
 * this to `"off"` (plaintext to origin) does not silently satisfy this helper:
 * it fails the exactly-one assertion instead of passing under a laxer regex.
 */
function apexFullSslRule(): string {
  return ruleWithParam(/ssl\s*=\s*"full"/);
}

/**
 * The `import` block's body, brace-matched.
 *
 * A `[^}]*` scan cannot be used here: the block contains `${var.cf_zone_id}`,
 * whose `}` terminates the class early. That made an earlier version of these
 * assertions depend on `to` happening to precede `id` — reordering two
 * order-independent HCL arguments broke a green build for no semantic reason.
 */
function importBlockBody(): string | null {
  const tf = stripHclComments(readFileSync(TF_PATH, "utf-8"));
  const open = tf.indexOf("import {");
  if (open === -1) return null;
  let depth = 0;
  for (let i = tf.indexOf("{", open); i < tf.length; i++) {
    if (tf[i] === "{") depth++;
    else if (tf[i] === "}") {
      depth--;
      if (depth === 0) return tf.slice(tf.indexOf("{", open) + 1, i);
    }
  }
  return null;
}

/** The resource body, comment-stripped. */
function body(): string {
  return extractResourceBody(stripHclComments(readFileSync(TF_PATH, "utf-8")), RESOURCE_NAME);
}
/** The `ssl` value a rule sets, or null when it sets none. */
function sslValue(rule: string): string | null {
  return rule.match(/^\s*ssl\s*=\s*"([^"]*)"\s*$/m)?.[1] ?? null;
}
/** Every .tf / .tftest.hcl file under apps/web-platform/infra (recursive; .terraform and node_modules skipped). */
function infraTerraformFiles(): string[] {
  const out: string[] = [];
  const walk = (d: string) => {
    for (const e of readdirSync(d, { withFileTypes: true })) {
      const full = path.join(d, e.name);
      if (e.isDirectory()) {
        if (e.name !== ".terraform" && e.name !== "node_modules") walk(full);
      } else if (/\.tf$|\.tftest\.hcl$/.test(e.name)) {
        out.push(full);
      }
    }
  };
  walk(path.join(REPO_ROOT, "apps/web-platform/infra"));
  return out;
}

describe("seo-config-rules.tf Email Obfuscation Configuration Rule guard", () => {
  test("seo-config-rules.tf exists and declares the seo_config_settings ruleset", () => {
    expect(existsSync(TF_PATH), `missing ${TF_PATH}`).toBe(true);
    const tf = stripHclComments(readFileSync(TF_PATH, "utf-8"));
    expect(tf).toContain(`resource "cloudflare_ruleset" "${RESOURCE_NAME}"`);
  });

  // The phase is what makes this a Configuration Rule rather than a redirect or
  // header transform. `http_config_settings` is the only phase on the pinned
  // provider (4.52.7) that accepts `set_config`.
  test("ruleset declares the http_config_settings phase at zone kind", () => {
    const tf = stripHclComments(readFileSync(TF_PATH, "utf-8"));
    const body = extractResourceBody(tf, RESOURCE_NAME);
    expect(body).toMatch(/phase\s*=\s*"http_config_settings"/);
    expect(body).toMatch(/kind\s*=\s*"zone"/);
  });

  // Cardinality is load-bearing. Cloudflare evaluates EVERY rule in a ruleset,
  // so a second rule has full production effect; a guard that inspects only the
  // first `set_config` block would never see it. Pinning the count forces any
  // future rule to arrive with a deliberate test update.
  //
  // The count is TWO, not one, and the second is not this PR's: a `kind="zone"`
  // ruleset owns its phase entrypoint as a whole-list replacement, so the
  // pre-existing dashboard-created Flexible SSL rule had to be adopted into
  // this resource or applying would have deleted it (#6767).
  // THIRD rule added 2026-08-16 (apex outage): `ssl = "full"` on the marketing
  // hosts, so Cloudflare accepts the expired GitHub Pages origin cert instead of
  // serving 526. This count is the guard that forced this update to be
  // deliberate rather than incidental — working as designed. When the Pages cert
  // is valid again and that rule is removed, this goes back to 2.
  // The two ORIGIN-TLS rules (ADR-321 canary and strict flip) made it FIVE from #10479's flip PRs until the
  // cleanup (ADR-321 item 13, 2026-11-13) removed both and made the adopted rule itself strict: back to THREE.
  // An exact count is also the dispatch guard: a renamed resource yields 0 rules and must fail here, never
  // pass "0 checked" through the per-rule property rows below.
  test("ruleset declares exactly three rules (adopted strict SSL, email obfuscation, apex full)", () => {
    expect(allRuleBlocks()).toHaveLength(3);
  });

  test("the rule disables email obfuscation via set_config and is enabled", () => {
    const rule = obfuscationRule();
    expect(rule).toMatch(/action\s*=\s*"set_config"/);
    expect(rule).toMatch(/email_obfuscation\s*=\s*false/);
    expect(rule).toMatch(/enabled\s*=\s*true/);
  });

  // Blast radius is measured in EFFECTS, not just hosts.
  //
  // The scope assertions above bound which requests the rule matches; they say
  // nothing about what it does to them. `set_config` can set any of ~24 edge
  // settings, so a rule that keeps the exact canonical host expression can still
  // widen production impact — adding `ssl = "off"` alongside `email_obfuscation`
  // would drop the marketing hosts to a plaintext origin, and it survived every
  // other assertion in this file. Pin the parameter SET, not just membership.
  test("each rule's action_parameters set exactly one expected setting", () => {
    const cases: ReadonlyArray<readonly [string, string, string]> = [
      ["obfuscation", obfuscationRule(), "email_obfuscation"],
      ["adopted strict SSL", adoptedSslRule(), "ssl"],
      ["apex Full SSL mitigation", apexFullSslRule(), "ssl"],
    ];
    for (const [label, rule, expected] of cases) {
      const params = rule.match(/action_parameters\s*\{([^}]*)\}/)?.[1];
      expect(params, `${label} rule has no action_parameters block`).toBeTruthy();
      const keys = (params as string)
        .split("\n")
        .map((l) => l.trim().match(/^([a-z_]+)\s*=/)?.[1])
        .filter((k): k is string => Boolean(k));
      expect(
        keys,
        `${label} rule must set exactly ["${expected}"] — a second setting widens its effect`,
      ).toEqual([expected]);
    }
  });

  // The load-bearing scope assertion. Exact equality, not a forbidden-host
  // deny-list — see the header comment for the mutants that motivated it.
  test("rule expression is exactly the canonical two-host scope", () => {
    expect(quotedAttr(obfuscationRule(), "expression")).toBe(
      CANONICAL_EXPRESSION,
    );
  });

  // The outage mitigation relaxes CERTIFICATE VALIDATION on the hosts it
  // matches, so its scope carries the same weight as the obfuscation rule's and
  // is pinned the same way — exact equality against the canonical two-host set.
  // A mutant that widens this one to the zone would silently drop strict
  // validation from `deploy.`/`ssh.`/`registry.` too, which is precisely the
  // zone-wide option that was considered and rejected.
  test("apex Full SSL mitigation is scoped to exactly the canonical two hosts", () => {
    expect(quotedAttr(apexFullSslRule(), "expression")).toBe(
      CANONICAL_EXPRESSION,
    );
  });

  // `full` and `off` are one word apart and worlds apart: `full` still encrypts
  // CF→origin (it only skips cert VALIDATION), while `off` sends plaintext to
  // the origin. Pin the exact value so a "simplification" cannot downgrade the
  // transport while keeping every other assertion in this file green.
  test("apex Full SSL mitigation sets full, never off or flexible", () => {
    const rule = apexFullSslRule();
    expect(rule).toMatch(/ssl\s*=\s*"full"/);
    expect(rule).not.toMatch(/ssl\s*=\s*"off"/);
    expect(rule).toMatch(/action\s*=\s*"set_config"/);
    expect(rule).toMatch(/enabled\s*=\s*true/);
  });

  // This rule is TEMPORARY and its removal condition lives in a comment that a
  // future reader must actually find. Pinning the marker keeps the rule
  // self-identifying as removable, so it is not mistaken for permanent posture
  // once the incident is out of living memory.
  test("apex Full SSL mitigation declares itself temporary", () => {
    expect(quotedAttr(apexFullSslRule(), "description")).toMatch(/TEMPORARY/);
  });

  // Guard 1 (ADR-321 item 13, #10479): the adopted rule is strict, enabled,
  // ref-pinned, and its expression and description are exact. Deleting it
  // drops app.soleur.ai to the zone-level SSL mode; changing its `ssl` value
  // changes the origin transport for every user. Both are reviewed acts that
  // must edit the constants above in the same diff.
  test("the adopted rule is strict, enabled, ref-pinned, expression and description exact", () => {
    const rule = adoptedSslRule();
    expect(quotedAttr(rule, "expression")).toBe(ADOPTED_SSL_EXPRESSION);
    expect(quotedAttr(rule, "description")).toBe(ADOPTED_SSL_DESCRIPTION);
    expect(rule).toMatch(/action\s*=\s*"set_config"/);
    expect(sslValue(rule)).toBe(ADOPTED_SSL_MODE);
    expect(rule).toMatch(/^\s*enabled\s*=\s*true\s*$/m);
    // `ref` is the live rule's existing ref. The v4 provider preserves rule IDs
    // across a whole-list PUT by matching on it, so dropping it re-randomises
    // every rule's ID on every future edit.
    expect(quotedAttr(rule, "ref")).toBe(ADOPTED_SSL_REF);
  });

  // Guard 1 property, position-agnostic. `set_config` is non-terminating and the
  // LAST match wins, so a later ssl rule that matches app.soleur.ai would
  // override the adopted one whatever the adopted rule says. Hence: exactly one
  // rule sets `ssl = "strict"` and it is the adopted rule; every other
  // ssl-setting rule is the apex `full` rule on the canonical marketing
  // expression. Order between the obfuscation and apex rules is not pinned.
  // Keyed on ADOPTED_SSL_MODE ("strict") rather than a second literal, so the
  // reviewed rollback to `flexible` edits the constants only (simulated
  // 2026-11-13, runbooks/origin-tls-strict-flip.md "Rollback").
  test(`exactly one rule sets ssl = "${ADOPTED_SSL_MODE}", and it is the adopted rule`, () => {
    const same = allRuleBlocks().filter((r) => sslValue(r) === ADOPTED_SSL_MODE);
    expect(same).toHaveLength(1);
    expect(quotedAttr(same[0], "ref")).toBe(ADOPTED_SSL_REF);
  });

  test("every other ssl-setting rule is the apex full rule on the canonical marketing expression", () => {
    const others = allRuleBlocks().filter(
      (r) => sslValue(r) !== null && quotedAttr(r, "ref") !== ADOPTED_SSL_REF,
    );
    expect(others).toHaveLength(1);
    for (const r of others) {
      expect(sslValue(r)).toBe("full");
      expect(quotedAttr(r, "expression")).toBe(CANONICAL_EXPRESSION);
    }
  });

  // #12931 (ADR-329): the entrypoint this resource used to ADOPT (a21ac79d…) lives in the OLD
  // zone, which moved to the Soleur account on 2026-11-18. An import of it now reads an id that
  // the new zone does not have, so the block is gone: Terraform created the entrypoint in the new
  // zone in the #12931 migration's `redirects-dns` phase. These are tombstones — each fails if
  // the old-zone adoption comes back in any form.
  test("no import block remains in seo-config-rules.tf (the adopted entrypoint was old-zone)", () => {
    expect(importBlockBody(), "an import block reappeared in seo-config-rules.tf").toBeNull();
  });

  test("the old-zone entrypoint id appears in no live HCL under apps/web-platform/infra/", () => {
    const hits = infraTerraformFiles().filter((f) =>
      stripHclComments(readFileSync(f, "utf-8")).includes(ADOPTED_RULESET_ID),
    );
    expect(hits, "the old-zone ruleset id is referenced outside comments").toEqual([]);
  });

  test("the adopt_seo_config_entrypoint gate is not declared", () => {
    const vars = stripHclComments(readFileSync(VARIABLES_PATH, "utf-8"));
    expect(vars).not.toMatch(/variable\s+"adopt_seo_config_entrypoint"/);
  });

  // Secondary assertions: strictly weaker than the exact-equality test above,
  // kept because they produce a far more legible failure message naming the
  // specific host that was gained or lost.
  //
  // Scoped to the obfuscation rule ONLY. It cannot iterate every rule any more:
  // the adopted strict SSL rule legitimately targets app.soleur.ai, which is
  // in OUT_OF_SCOPE_HOSTS. Running this over both rules would fail on the rule
  // it is not about — a false positive that would push someone toward
  // "fixing" it by deleting the adopted rule, which is the production
  // regression this whole file now guards against.
  test("rule expression covers both marketing hosts and no others", () => {
    const expression = quotedAttr(obfuscationRule(), "expression");
    expect(expression, "rule has no expression").not.toBeNull();
    for (const host of IN_SCOPE_HOSTS) {
      expect(expression, `expression must cover in-scope host ${host}`).toContain(
        `"${host}"`,
      );
    }
    for (const host of OUT_OF_SCOPE_HOSTS) {
      expect(
        expression,
        `expression must NOT reach out-of-scope host ${host}`,
      ).not.toContain(host);
    }
  });

  // A resource absent from the auto-apply allow-list is committed but never
  // applied — the silent-no-op class that tracker #3379 documents for a sibling
  // rule on this same zone.
  test("resource is present in the apply workflow -target allow-list", () => {
    expect(existsSync(WORKFLOW_PATH), `missing ${WORKFLOW_PATH}`).toBe(true);
    const workflow = readFileSync(WORKFLOW_PATH, "utf-8");
    // Drop YAML-commented lines before scanning: a `#`-commented -target entry
    // is inert, and the workflow carries a long header comment block that is
    // in scope for a naive whole-file substring scan.
    const liveLines = workflow
      .split("\n")
      .filter((line) => !/^\s*#/.test(line))
      .join("\n");
    // Trailing boundary forbids a longer resource name (e.g.
    // `..._settings_v2`) from satisfying the assertion.
    const targetRe = new RegExp(
      `-target=${escapeRegExp(RESOURCE_ADDRESS)}(?![\\w.])`,
    );
    expect(
      liveLines,
      `${RESOURCE_ADDRESS} must appear in the -target allow-list`,
    ).toMatch(targetRe);
  });
});

// ORIGIN-TLS CLEANUP TOMBSTONES (ADR-321 item 13, #10479). The canary and strict-flip rules, and the two Doppler-backed
// switches that set their `enabled` flags, were deleted by the cleanup that made the adopted rule strict. The rows below keep
// them deleted: a re-introduced switch or ORIGIN-TLS rule is a second app-host SSL path that Guard 1 above would have to
// reason about, and a rollback is a reviewed forward PR on the adopted rule, never a switch.
describe("seo-config-rules.tf origin-TLS cleanup tombstones (ADR-321 item 13)", () => {
  test("the resource declares NO dynamic rules block", () => {
    expect(body()).not.toMatch(/\bdynamic\s+"rules"/);
  });

  test("the resource carries no count/for_each of its own", () => {
    expect(body()).not.toMatch(/^\s*(count|for_each)\s*=/m);
  });

  test("no var.enable_origin_tls_ reference anywhere under apps/web-platform/infra/", () => {
    const offenders = infraTerraformFiles().filter((f) =>
      /var\.enable_origin_tls_/.test(stripHclComments(readFileSync(f, "utf-8"))),
    );
    expect(offenders.map((f) => path.relative(REPO_ROOT, f))).toEqual([]);
  });

  // The infraTerraformFiles walk includes variables.tf, so no separate VARIABLES_PATH read is needed.
  test("neither origin-TLS switch variable is declared (variables.tf or any other .tf)", () => {
    expect(infraTerraformFiles()).toContain(VARIABLES_PATH);
    const offenders = infraTerraformFiles().filter((f) =>
      /variable\s+"enable_origin_tls_/.test(stripHclComments(readFileSync(f, "utf-8"))),
    );
    expect(offenders.map((f) => path.relative(REPO_ROOT, f))).toEqual([]);
  });

  test("no rule description starts with ORIGIN-TLS", () => {
    const offenders = allRuleBlocks().filter((r) => /^ORIGIN-TLS/.test(quotedAttr(r, "description") ?? ""));
    expect(offenders).toEqual([]);
  });

  // PLUMBING. Kept after the cleanup: they still guard a RE-INTRODUCED switch. A tfvars file or a workflow line that sets an
  // origin-TLS variable would let an SSL-mode change reach production without the reviewed rule edit Guard 1 pins.
  test("no tfvars file under apps/web-platform/infra can set a switch", () => {
    const dir = path.join(REPO_ROOT, "apps/web-platform/infra");
    const offenders: string[] = [];
    const walk = (d: string) => {
      for (const e of readdirSync(d, { withFileTypes: true })) {
        const full = path.join(d, e.name);
        if (e.isDirectory()) {
          if (e.name !== ".terraform" && e.name !== "node_modules") walk(full);
        } else if (/(^|\.)(auto\.)?tfvars(\.json)?$/.test(e.name) || /\.auto\.tfvars(\.json)?$/.test(e.name)) {
          const rel = path.relative(REPO_ROOT, full);
          // The one exemption is by file identity: the pull_request plan's inert fixture (#13461), and only while it
          // names no origin-TLS variable. That suite (apps/web-platform/infra/pr-plan-inert-tfvars.test.sh) pins its read
          // sites and its exact variable names (row 2), which is what catches a switch re-added under another name.
          if (isInertFixtureExempt(rel, readFileSync(full, "utf-8"))) continue;
          offenders.push(rel);
        }
      }
    };
    walk(dir);
    expect(
      offenders,
      "a tfvars file could set enable_origin_tls_* without a Doppler change; exemptions are by identity only " +
        "(isInertFixtureExempt), and each one must also join row 6a's set in apps/web-platform/infra/pr-plan-inert-tfvars.test.sh",
    ).toEqual([]);
  });

  // Pins the exemption in both directions: the clean fixture is exempt (control), and no near-miss path or a fixture
  // that names an origin-TLS variable is.
  test.each([
    [PR_PLAN_INERT_FIXTURE, 'app_url = "placeholder"', true],
    [PR_PLAN_INERT_FIXTURE, "enable_origin_tls_strict = true", false],
    [PR_PLAN_INERT_FIXTURE, "ENABLE_ORIGIN_TLS_STRICT = true", false],
    ["apps/web-platform/infra/tests/other.tfvars", 'app_url = "placeholder"', false],
    ["apps/web-platform/infra/tests/x.pr-plan-inert.tfvars", 'app_url = "placeholder"', false],
    ["apps/web-platform/infra/pr-plan-inert.tfvars", 'app_url = "placeholder"', false],
    ["apps/web-platform/infra/tests/pr-plan-inert.auto.tfvars", 'app_url = "placeholder"', false],
  ])("tfvars exemption: isInertFixtureExempt(%s, %s) === %s", (rel, content, want) => {
    expect(isInertFixtureExempt(rel, content)).toBe(want);
  });

  test("no workflow sets either switch (TF_VAR_enable_origin_tls_* or -var enable_origin_tls_*)", () => {
    const dir = path.join(REPO_ROOT, ".github/workflows");
    const offenders: string[] = [];
    for (const f of readdirSync(dir).filter((n) => /\.ya?ml$/.test(n))) {
      const live = readFileSync(path.join(dir, f), "utf-8")
        .split("\n")
        .filter((l) => !/^\s*#/.test(l));
      live.forEach((l, i) => {
        if (/TF_VAR_enable_origin_tls_|-var[ =]["']?enable_origin_tls_|ENABLE_ORIGIN_TLS_/.test(l)) {
          offenders.push(`${f}:${i + 1}`);
        }
      });
    }
    expect(offenders, "a workflow must not set the origin-TLS switches; they are Doppler-only").toEqual([]);
  });

  // The archived plan's "Guard 1 - strict-flip precondition test" (knowledge-base/project/plans/archive/20261105-200240-...-plan.md)
  // asked for a tree-level property: a tree with an app-host strict rule also contains the preconditions that make strict safe.
  // The adopted rule is strict in every tree since the cleanup, so the property is asserted unconditionally. The 443 publish at the
  // prod and first-boot docker-run sites is already mutation-pinned by infra/docker-run-tuple.test.sh (K24e, K27i); what was
  // unpinned was the LB monitor: an http/:80 monitor stays green on a broken :443 and the B1 fallback hides it.
  test("strict-flip precondition: the LB monitor probes https/443 with certificate validation", () => {
    const lb = stripHclComments(
      readFileSync(path.join(REPO_ROOT, "apps/web-platform/infra/cloudflare-lb.tf"), "utf-8"),
    );
    const m = lb.match(/resource\s+"cloudflare_load_balancer_monitor"\s+"web"\s*\{([\s\S]*?)\n\}/);
    expect(m, "cloudflare_load_balancer_monitor.web must exist").not.toBeNull();
    expect(m![1]).toMatch(/^\s*type\s*=\s*"https"\s*$/m);
    expect(m![1]).toMatch(/^\s*port\s*=\s*443\s*$/m);
    expect(m![1]).toMatch(/^\s*allow_insecure\s*=\s*false\s*$/m);
  });

  // The canary header is retired with the canary rule (`origin-tls-probe.sh --canary` now exits 64 and sends nothing).
  test("origin-tls-probe.sh no longer sends x-origin-tls-probe, and no rule expression matches it", () => {
    const probe = readFileSync(path.join(REPO_ROOT, "apps/web-platform/infra/origin-tls-probe.sh"), "utf-8");
    expect(probe).not.toContain("x-origin-tls-probe");
    const offenders = allRuleBlocks().filter((r) => (quotedAttr(r, "expression") ?? "").includes("x-origin-tls-probe"));
    expect(offenders).toEqual([]);
  });
});

// The committed cleanup plan fixture (tests/scripts/fixtures/tfplan-origin-tls-cleanup.json) is what the plan-shape gate
// reads; if it drifts from the .tf it certifies a tree that no longer exists. The two rule lists are compared IN ORDER
// (set_config is last-match-wins, so order is part of the certified state) on ref, description, expression, enabled,
// action, ssl and email_obfuscation. A duplicated or missing rule breaks the ordered key list.
describe("tfplan-origin-tls-cleanup.json fixture matches the .tf rule blocks", () => {
  test("after.rules agrees with seo-config-rules.tf rule for rule", () => {
    const plan = JSON.parse(
      readFileSync(path.join(REPO_ROOT, "tests/scripts/fixtures/tfplan-origin-tls-cleanup.json"), "utf-8"),
    ) as { resource_changes: Array<{ address: string; change: { after: { rules: FixtureRule[] } | null } }> };
    const rc = plan.resource_changes.filter((r) => r.address === RESOURCE_ADDRESS);
    expect(rc).toHaveLength(1);
    const fixtureRules = rc[0].change.after?.rules ?? [];
    const tfRules = allRuleBlocks();
    const boolAttr = (r: string, k: string) => {
      const v = r.match(new RegExp(`^\\s*${k}\\s*=\\s*(true|false)\\s*$`, "m"))?.[1];
      return v === undefined ? null : v === "true";
    };
    const fromTf = tfRules.map((r) => ({
      ref: quotedAttr(r, "ref"),
      description: quotedAttr(r, "description"),
      expression: quotedAttr(r, "expression"),
      enabled: boolAttr(r, "enabled"),
      action: quotedAttr(r, "action"),
      ssl: sslValue(r),
      email_obfuscation: boolAttr(r, "email_obfuscation"),
    }));
    const fromFixture = fixtureRules.map((fr, i) => ({
      // A rule the .tf leaves ref-less shows a stand-in ref in a plan; compare ref only where the .tf pins one.
      ref: fromTf[i]?.ref === null ? null : fr.ref,
      description: fr.description,
      expression: fr.expression,
      enabled: fr.enabled,
      action: fr.action,
      ssl: fr.action_parameters?.[0]?.ssl ?? null,
      email_obfuscation: fr.action_parameters?.[0]?.email_obfuscation ?? null,
    }));
    expect(fromFixture.map((r) => r.ref ?? r.description)).toEqual(fromTf.map((r) => r.ref ?? r.description));
    expect(fromFixture).toEqual(fromTf);
  });
});

interface FixtureRule {
  ref: string | null;
  description: string;
  expression: string;
  enabled: boolean;
  action: string;
  action_parameters?: Array<{ ssl: string | null; email_obfuscation?: boolean | null }>;
}

// ROLLBACK COUPLING (C5 + Security seat, #10479; widened in fix round 1). The published wording, the DPA template, the
// Article 30 register, the ledger and the public sdk_url all assume the adopted rule is strict. A rollback to any other
// mode is a reviewed forward PR that must, in the same diff, correct every document below (canonical and mirror), set
// ledger row 7 cert_verification off, and re-point sdk_url off every soleur.ai host. Two claim classes: a CERT claim
// is false under every non-strict mode (`full` encrypts but does not verify); a TLS claim is false only when the origin
// hop is plaintext (`flexible`, `off`, or the ssl attribute dropped). A PAST-TENSE correction note `*(Corrected …)*`
// (also Added / Updated / Changed / Removed) describes what a document USED to say, so it is stripped (paren-depth
// aware) before matching. A present-tense note such as the Last Updated line's "*(Section 11 now says …)*" is a live
// claim and is matched like body text (verifier round).
// Since #12742 the same rollback must ALSO set the ledger's sdk_url poll row (leg 2) back to cert_verification off,
// which the lint then requires to carry an exception block. No such acceptance can be granted again on that leg: the
// 2026-11-17 A7 record says a fallback to plaintext cannot be re-accepted, so a rollback needs a CLO ruling first. The
// SDK POLL ROW guard below (sdkPollRowViolations) couples the row and sdk_url in both directions.
const CERT_CLAIM =
  /verif(?:ies|ying) (?:our|the) (?:servers'|web hosts' origin ca) certificate|fulfilled as to the cloudflare-to-origin connection/g;
const TLS_CLAIM =
  /forwards requests to [a-z']+ web servers over tls|tls (?:is used )?from cloudflare to our web servers|tls covers the cloudflare-to-origin connection/g;
const COUPLED_DOCS = [
  "docs/legal/privacy-policy.md",
  "plugins/soleur/docs/pages/legal/privacy-policy.md",
  "docs/legal/data-protection-disclosure.md",
  "plugins/soleur/docs/pages/legal/data-protection-disclosure.md",
  "knowledge-base/legal/data-processing-agreement-template.md",
  "knowledge-base/legal/article-30-register.md",
];
const LEDGER_DISCLOSED_AS = "docs/legal/privacy-policy.md:Encryption in transit";

/**
 * True unless sdk_url is provably private: a literal URL whose host is loopback or on the Inngest private network
 * 10.0.1.0/24. Allowlist, not denylist (verifier round): a public IP or any other name is as exposed as soleur.ai.
 * An interpolated or unparseable value fails closed.
 */
function sdkUrlIsPublic(sdkUrl: string): boolean {
  if (sdkUrl.includes("${")) return true;
  let host: string;
  try {
    host = new URL(sdkUrl).hostname.toLowerCase().replace(/\.$/, "");
  } catch {
    return true;
  }
  const isPrivate = host === "localhost" || /^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host) || /^10\.0\.1\.\d{1,3}$/.test(host);
  return !isPrivate;
}

/**
 * Remove every past-tense `*(Corrected|Added|Updated|Changed|Removed … )*` span, tracking paren depth so a nested
 * `(UTC)` does not end the note early. Unbalanced: kept. Any other `*( … )*` (a present-tense note) is kept.
 */
const PAST_NOTE = /^\*\((?:Corrected|Added|Updated|Changed|Removed)\b/;
function stripCorrectionNotes(text: string): string {
  let out = "";
  let i = 0;
  while (i < text.length) {
    if (text.startsWith("*(", i) && PAST_NOTE.test(text.slice(i, i + 16))) {
      let depth = 0;
      let end = -1;
      for (let j = i + 1; j < text.length; j++) {
        if (text[j] === "(") depth++;
        else if (text[j] === ")") {
          depth--;
          if (depth === 0) {
            if (text[j + 1] === "*") end = j + 2;
            break;
          }
        }
      }
      if (end !== -1) {
        i = end;
        continue;
      }
    }
    out += text[i];
    i++;
  }
  return out;
}

function rollbackCouplingViolations(input: {
  mode: string | null;
  docs: Record<string, string>;
  row7Cert: string | null;
  sdkUrl: string | null;
}): string[] {
  if (input.mode === "strict") return [];
  const plaintextOrigin = input.mode !== "full";
  const v: string[] = [];
  const norm = (t: string) => stripCorrectionNotes(t).replace(/\s+/g, " ").toLowerCase();
  for (const [name, text] of Object.entries(input.docs)) {
    const t = norm(text);
    for (const m of t.matchAll(CERT_CLAIM)) v.push(`${name}: cert claim "${m[0]}" while mode=${input.mode}`);
    if (plaintextOrigin) for (const m of t.matchAll(TLS_CLAIM)) v.push(`${name}: TLS claim "${m[0]}" while mode=${input.mode}`);
  }
  if (input.row7Cert === "on") v.push(`ledger row (${LEDGER_DISCLOSED_AS}): cert_verification=on while mode=${input.mode}`);
  if (input.sdkUrl !== null && sdkUrlIsPublic(input.sdkUrl)) v.push(`inngest-host.tf sdk_url=${input.sdkUrl} while mode=${input.mode}`);
  return v;
}

// SDK POLL ROW guard (#12742 items 5 and 6). The ledger row for the dedicated host's sdk_url poll is selected by this
// label prefix, never by index (other open PRs add ledger rows). Rewording the prefix reds this guard by design: the
// ACs' jq selectors use the same string.
const SDK_POLL_ROW_PREFIX = "dedicated inngest host -> web-platform app sdk_url poll";
// The one URL whose hop 1 was measured (#12742 comment 7317031018). Identity, not "looks public": the rollback helper
// sdkUrlIsPublic treats an unknown host as public, which is the safe direction there and the unsafe one here.
const SDK_URL_MEASURED = "https://app.soleur.ai/api/inngest";
type LedgerConnection = {
  connection: string;
  in_transit?: { cert_verification?: string; disclosed_as?: string; does_not_defend?: string; exception?: unknown };
};

function selectSdkPollRow(connections: LedgerConnection[]): LedgerConnection {
  const hits = connections.filter((c) => c.connection.startsWith(SDK_POLL_ROW_PREFIX));
  if (hits.length !== 1) {
    throw new Error(`expected exactly one ledger row starting "${SDK_POLL_ROW_PREFIX}", found ${hits.length} (the prefix is shared with the plan's jq selectors)`);
  }
  return hits[0];
}

/**
 * The row and the declared sdk_url agree in both directions. The label's "(<url>; ...)" slot must equal the declared
 * sdk_url and the label must name no other target. A row claiming cert_verification on needs sdk_url to be exactly the
 * measured URL; that URL needs the row on with no exception (the 2026-11-17 A7 record allows no new acceptance).
 */
function sdkPollRowViolations(input: { rowCert: string | null; rowHasException: boolean; rowLabel: string; sdkUrl: string }): string[] {
  const v: string[] = [];
  const slot = new RegExp(`^${escapeRegExp(SDK_POLL_ROW_PREFIX)} \\(([^;\\s)]+)[;)]`).exec(input.rowLabel)?.[1] ?? null;
  if (slot !== input.sdkUrl) {
    v.push(`sdk_url poll row label names ${slot ?? "no target"}, not the declared sdk_url "${input.sdkUrl}" -> put the declared sdk_url in the label's (...) slot`);
  } else if (/https?:\/\/|10\.0\.1\.|127\.0\.0\.|localhost/.test(input.rowLabel.replace(slot, ""))) {
    v.push(`sdk_url poll row label names a second target besides ${slot} -> drop it from the label (history belongs in tls)`);
  }
  if (input.rowCert === "on" && input.sdkUrl !== SDK_URL_MEASURED) {
    v.push(`sdk_url poll row: cert_verification=on while inngest-host.tf sdk_url="${input.sdkUrl}" is not the measured ${SDK_URL_MEASURED} -> restore sdk_url, or set the row off (a CLO ruling first: no A7 acceptance is available)`);
  }
  if (input.sdkUrl === SDK_URL_MEASURED && (input.rowCert !== "on" || input.rowHasException)) {
    v.push(`sdk_url poll row: sdk_url is the measured public URL but the row is cert_verification=${input.rowCert} with exception=${input.rowHasException} -> the leg is verified TLS; set it on with no exception`);
  }
  return v;
}

/**
 * Hop 1 is measured for one CLI build and arch. When the pinned build moves (inngest.tf), the row must say so in
 * does_not_defend with a tracker until hop 1 is re-taken; an arch the row was never measured on is always a violation.
 */
// The scope sentence is anchored positively ("Hop 1 is verified for Inngest ..."): a negated or hedged form has no such
// stem. Mirrors SCOPE_STEM in tests/scripts/lib/inngest-replace-preflight.sh; the drift rows below run both readers.
const HOP1_STEM = "Hop 1 is ";
function hop1ScopeViolations(input: { doesNotDefend: string; pinnedVersion: string; pinnedArch: string }): string[] {
  const all = [...input.doesNotDefend.matchAll(/verified for Inngest (v\d+\.\d+\.\d+) linux (amd64|arm64) only/g)];
  if (all.length === 0) return ['sdk_url poll row does_not_defend lost its "verified for Inngest vX.Y.Z linux <arch> only" hop-1 scope sentence'];
  if (all.length > 1) return [`sdk_url poll row does_not_defend carries ${all.length} hop-1 scope sentences; exactly one names the verified build`];
  if (!input.doesNotDefend.includes(HOP1_STEM + all[0][0])) return [`sdk_url poll row's hop-1 scope sentence must read "${HOP1_STEM}${all[0][0]}"; a negated or hedged form verifies nothing`];
  const m = all[0];
  const v: string[] = [];
  if (m[2] !== input.pinnedArch) v.push(`hop 1 measured on linux ${m[2]} but inngest_server_type derives ${input.pinnedArch} -> re-take hop 1 on ${input.pinnedArch} and update the row`);
  if (m[1] !== input.pinnedVersion && !new RegExp(`#\\d+[^.]*${escapeRegExp(input.pinnedVersion)}|${escapeRegExp(input.pinnedVersion)}[^.]*#\\d+`).test(input.doesNotDefend)) {
    v.push(`hop 1 measured for Inngest ${m[1]} but inngest.tf pins ${input.pinnedVersion} -> name ${input.pinnedVersion} and its tracker in does_not_defend, or re-take hop 1 and move the scope`);
  }
  return v;
}

/** Full-line shell/YAML comments removed; the wiring pins below must not be satisfiable by a comment. */
const stripHashCommentLines = (src: string) => src.split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");

/**
 * The declared sdk_url reaches the CLI through cloud-init and the bootstrap. Each hop is pinned so a hardcoded or
 * extra URL cannot ride past the inngest-host.tf check: exactly one `"SDK_URL=${sdk_url}"` pass-through, exactly one
 * `--sdk-url` (the unit's `@@SDK_URL@@`), no `-u` short flag on the launch line, and every bootstrap SDK_URL
 * assignment is a loopback default (the web-host default and the diagnostic arm's closed port).
 */
/** A bootstrap SDK_URL value (quoted, optionally a ${SDK_URL:-default}) that parses to plain http on 127.0.0.1 with no userinfo; unparseable is not loopback. */
function isLoopbackSdkUrl(raw: string): boolean {
  const s = raw.replace(/^(["'])(.*)\1$/, "$2").replace(/^\$\{SDK_URL:-(.*)\}$/, "$1");
  let u: URL;
  try {
    u = new URL(s);
  } catch {
    return false;
  }
  return u.protocol === "http:" && u.hostname === "127.0.0.1" && u.username === "" && u.password === "";
}

function sdkUrlWiringViolations(input: { hostTf: string; cloudInit: string; bootstrap: string }): string[] {
  const v: string[] = [];
  const tf = stripHclComments(input.hostTf);
  const n = tf.match(/\bsdk_url\b/g)?.length ?? 0;
  if (n !== 1) v.push(`inngest-host.tf: expected exactly one sdk_url token, found ${n}`);
  const ci = stripHashCommentLines(input.cloudInit);
  if ((ci.match(/SDK_URL=/g)?.length ?? 0) !== 1 || !ci.includes('"SDK_URL=${sdk_url}"')) {
    v.push('cloud-init-inngest.yml: expected exactly one SDK_URL= and it must be "SDK_URL=${sdk_url}"');
  }
  if (/--sdk-url/.test(ci)) v.push("cloud-init-inngest.yml: a --sdk-url flag outside the bootstrap unit");
  const bs = stripHashCommentLines(input.bootstrap).split("\n").filter((l) => !/^\s*log\s/.test(l));
  const flags = bs.flatMap((l) => [...l.matchAll(/--sdk-url(?:=|\s+)(\S+)/g)].map((x) => x[1]));
  if (flags.length !== 1 || flags[0] !== "@@SDK_URL@@") v.push(`inngest-bootstrap.sh: expected exactly one --sdk-url @@SDK_URL@@, found [${flags.join(", ")}]`);
  if (bs.some((l) => /inngest start|@@BACKEND_FLAGS@@|BACKEND_FLAGS=/.test(l) && /(?:^|[\s'"])-u(?:[\s=]|$)/.test(l))) v.push("inngest-bootstrap.sh: a -u (sdk-url short flag) on the launch path");
  for (const l of bs) {
    // \b, not ^: an export/local/declare form reaches @@SDK_URL@@ too (INNGEST_SDK_URL= has no \b before SDK_).
    // Every assignment on the line (a `; SDK_URL=...` tail is a second one), each parsed, not prefix-matched: a URL that
    // starts with the loopback address can still name another host through its userinfo.
    for (const a of l.matchAll(/\bSDK_URL=("[^"]*"|'[^']*'|\S+)/g)) {
      if (!isLoopbackSdkUrl(a[1])) v.push(`inngest-bootstrap.sh: SDK_URL assignment ${a[1]} is not a loopback default`);
    }
  }
  return v;
}

describe("rollback coupling: published wording, ledger and sdk_url follow the adopted SSL mode", () => {
  const read = (rel: string) => readFileSync(path.join(REPO_ROOT, rel), "utf-8");
  const declaredSdkUrl = () => {
    const sdk = [...stripHclComments(read("apps/web-platform/infra/inngest-host.tf")).matchAll(/^\s*sdk_url\s*=\s*"([^"]*)"/gm)];
    expect(sdk, "exactly one sdk_url in inngest-host.tf").toHaveLength(1);
    return sdk[0][1];
  };

  test("the REAL tree has no violations (mode read from seo-config-rules.tf)", () => {
    const ledger = JSON.parse(read("scripts/encryption-posture-ledger.json")) as { connections: LedgerConnection[] };
    const rows = ledger.connections.filter((c) => c.in_transit?.disclosed_as === LEDGER_DISCLOSED_AS);
    expect(rows, `exactly one ledger row disclosed_as ${LEDGER_DISCLOSED_AS}`).toHaveLength(1);
    const input = {
      mode: sslValue(adoptedSslRule()),
      docs: Object.fromEntries(COUPLED_DOCS.map((rel) => [rel, read(rel)])),
      row7Cert: rows[0].in_transit?.cert_verification ?? null,
      sdkUrl: declaredSdkUrl(),
    };
    if (input.mode !== "strict") {
      // A rollback PR: it is correct exactly when it corrected every coupled surface in the same diff.
      expect(rollbackCouplingViolations(input)).toEqual([]);
      return;
    }
    // Positive controls (strict): the guard is only meaningful while the inputs it would fire on are present.
    expect(input.row7Cert).toBe("on");
    expect(sdkUrlIsPublic(input.sdkUrl)).toBe(true);
    // flexible, per doc x2 (canonical+mirror) unless noted: PP body (cert+TLS) + Last Updated note (cert+TLS) = 8;
    // DPD body (2 cert+TLS) + Last Updated note (2 cert+TLS) = 12; DPA x2 lines (cert+TLS) = 4; Art 30 x5 lines
    // (cert+TLS) = 10; row 7; sdk_url. Total 36.
    expect(rollbackCouplingViolations({ ...input, mode: "flexible" }).length).toBe(36);
    // full: the cert claims only (PP 4 + DPD 8 + DPA 2 + Art 30 5 = 19), row 7, sdk_url.
    expect(rollbackCouplingViolations({ ...input, mode: "full" }).length).toBe(21);
    for (const rel of COUPLED_DOCS) {
      expect(rollbackCouplingViolations({ ...input, mode: "flexible", docs: { [rel]: input.docs[rel] }, row7Cert: null, sdkUrl: null }).length, rel).toBeGreaterThan(0);
    }
    expect(rollbackCouplingViolations(input)).toEqual([]);
  });

  const none = { docs: {}, row7Cert: null, sdkUrl: null };
  const NON_STRICT = ["flexible", "off", "full", null] as const;
  test.each([
    ["PP cert phrase", { docs: { pp: "TLS and verifies our servers' certificate." } }],
    ["DPD verifying phrase", { docs: { dpd: "TLS, with Cloudflare verifying the servers' certificate, and" } }],
    ["DPD FULFILLED phrase", { docs: { dpd: "**FULFILLED as to the Cloudflare-to-origin connection**" } }],
    ["DPA cert phrase", { docs: { dpa: "and verifies the servers' certificate" } }],
    ["Art 30 cert phrase", { docs: { a30: "with Cloudflare verifying the web hosts' Origin CA certificate" } }],
    ["row 7 cert on", { row7Cert: "on" }],
    ["public sdk_url (https)", { sdkUrl: "https://app.soleur.ai/api/inngest" }],
    ["public sdk_url (http)", { sdkUrl: "http://app.soleur.ai/api/inngest" }],
    ["public sdk_url (uppercase, trailing dot)", { sdkUrl: "https://APP.soleur.ai./api/inngest" }],
    ["public sdk_url (apex)", { sdkUrl: "https://soleur.ai/api/inngest" }],
    ["interpolated sdk_url", { sdkUrl: "https://${local.app_host}/api/inngest" }],
  ])("every non-strict mode + %s -> exactly one violation", (_label, over) => {
    for (const mode of NON_STRICT) expect(rollbackCouplingViolations({ ...none, ...over, mode }), String(mode)).toHaveLength(1);
  });

  test.each([
    ["PP TLS phrase", "Cloudflare forwards requests to our web servers over TLS."],
    ["DPA TLS phrase", "Cloudflare forwards requests to Jikigai's web servers over TLS."],
    ["DPD TLS phrase", "and TLS from Cloudflare to our web servers"],
    ["Art 30 TLS phrase", "TLS covers the Cloudflare-to-origin connection"],
  ])("%s -> violation under a plaintext origin hop, none under full", (_label, text) => {
    for (const mode of ["flexible", "off", null]) expect(rollbackCouplingViolations({ ...none, docs: { d: text }, mode }), String(mode)).toHaveLength(1);
    expect(rollbackCouplingViolations({ ...none, docs: { d: text }, mode: "full" })).toEqual([]);
  });

  test("a private sdk_url is not a violation in any mode; a public IP or other name is", () => {
    for (const mode of NON_STRICT) {
      for (const ok of ["http://10.0.1.10:3000/api/inngest", "http://127.0.0.1:3000/api/inngest", "http://localhost:3000/api/inngest"]) {
        expect(rollbackCouplingViolations({ ...none, sdkUrl: ok, mode }), ok).toEqual([]);
      }
      for (const bad of ["http://203.0.113.7:3000/api/inngest", "http://10.0.2.10:3000/api/inngest", "https://example.com/api/inngest", "not a url"]) {
        expect(rollbackCouplingViolations({ ...none, sdkUrl: bad, mode }), bad).toHaveLength(1);
      }
    }
  });

  test("mode flexible + phrase only inside a PAST-TENSE *(Corrected ...)* note (with nested parens) -> no violation", () => {
    const phrase = "verifies our servers' certificate";
    const pp = `Body: plain HTTP to origin. *(Corrected 2026-11-20 (UTC), ref #1: this bullet previously read "Cloudflare ${phrase} (see 5.8)".)*`;
    expect(rollbackCouplingViolations({ ...none, mode: "flexible", docs: { pp } })).toEqual([]);
    // Control: the same phrase after the note closes still fires.
    expect(rollbackCouplingViolations({ ...none, mode: "flexible", docs: { pp: `${pp} ${phrase}` } })).toHaveLength(1);
  });

  test("mode flexible + phrase inside a PRESENT-TENSE note (the Last Updated line) -> violation", () => {
    const pp = `**Last Updated:** November 15, 2026 *(Section 11 now says that, since November 8, 2026 (UTC), Cloudflare verifies our servers' certificate.)*`;
    expect(rollbackCouplingViolations({ ...none, mode: "flexible", docs: { pp } })).toHaveLength(1);
  });

  test("mode strict + everything present -> no violation", () => {
    expect(
      rollbackCouplingViolations({
        mode: "strict",
        docs: { pp: "forwards requests to our web servers over TLS and verifies our servers' certificate" },
        row7Cert: "on",
        sdkUrl: "https://app.soleur.ai/api/inngest",
      }),
    ).toEqual([]);
  });

  // The real wiring files; the must-FAIL rows below mutate these so the fixtures cannot drift from the shapes they model.
  const wiring = () => ({
    hostTf: read("apps/web-platform/infra/inngest-host.tf"),
    cloudInit: read("apps/web-platform/infra/cloud-init-inngest.yml"),
    bootstrap: read("apps/web-platform/infra/inngest-bootstrap.sh"),
  });
  test("SDK POLL ROW guard: the REAL ledger row, inngest-host.tf, cloud-init, bootstrap and the CLI pin agree", () => {
    const ledger = JSON.parse(read("scripts/encryption-posture-ledger.json")) as { connections: LedgerConnection[] };
    const row = selectSdkPollRow(ledger.connections);
    const w = wiring();
    const sdkUrl = declaredSdkUrl();
    // Tripwire: a rollback of this leg (row off, private sdk_url) passes sdkPollRowViolations but needs a CLO ruling
    // first (A7 record 2026-11-17, Addendum 2026-12-03 (d)), so it must also edit this line.
    expect(sdkUrl).toBe(SDK_URL_MEASURED);
    expect(
      sdkPollRowViolations({
        rowCert: row.in_transit?.cert_verification ?? null,
        rowHasException: row.in_transit?.exception !== undefined,
        rowLabel: row.connection,
        sdkUrl,
      }),
    ).toEqual([]);
    expect(sdkUrlWiringViolations(w)).toEqual([]);
    const pinnedVersion = /inngest_cli_version\s*=\s*"(v[^"]+)"/.exec(stripHclComments(read("apps/web-platform/infra/inngest.tf")))?.[1];
    const vars = stripHclComments(read("apps/web-platform/infra/variables.tf"));
    const serverType = /variable\s+"inngest_server_type"\s*\{[^}]*?default\s*=\s*"([^"]+)"/s.exec(vars)?.[1];
    expect(pinnedVersion, "inngest.tf inngest_cli_version").toMatch(/^v\d+\.\d+\.\d+$/);
    expect(serverType, "variables.tf inngest_server_type default").toBeTruthy();
    // Mirrors inngest-host.tf local.inngest_arch: cax* -> arm64, else amd64.
    const pinnedArch = serverType!.startsWith("cax") ? "arm64" : "amd64";
    expect(w.hostTf).toContain('inngest_arch = startswith(var.inngest_server_type, "cax") ? "arm64" : "amd64"');
    expect(hop1ScopeViolations({ doesNotDefend: row.in_transit?.does_not_defend ?? "", pinnedVersion: pinnedVersion!, pinnedArch })).toEqual([]);
  });

  const onRow = (sdkUrl: string) => ({ rowCert: "on", rowHasException: false, rowLabel: `${SDK_POLL_ROW_PREFIX} (${sdkUrl}; leg 2)`, sdkUrl });
  const offRow = (sdkUrl: string) => ({ rowCert: "off", rowHasException: true, rowLabel: `${SDK_POLL_ROW_PREFIX} (${sdkUrl})`, sdkUrl });
  const NOT_MEASURED = /is not the measured/;
  const LABEL = /label names/;
  // One row type for the table, so a mapped row missing a field fails to compile (an `as` cast would let it through).
  type SdkPollRowCase = [string, Parameters<typeof sdkPollRowViolations>[0], RegExp];
  test.each<SdkPollRowCase>([
    ["private http sdk_url, row on", onRow("http://10.0.1.12:3000/api/inngest"), NOT_MEASURED],
    ["private https sdk_url, row on", onRow("https://10.0.1.12:3000/api/inngest"), NOT_MEASURED],
    ["public host over http, row on", onRow("http://app.soleur.ai/api/inngest"), NOT_MEASURED],
    ["interpolated sdk_url, row on", onRow("https://${local.app_host}/api/inngest"), NOT_MEASURED],
    ["unparseable sdk_url, row on", onRow("not-a-url"), NOT_MEASURED],
    ["IPv6 loopback, row on", onRow("https://[::1]:3000/api/inngest"), NOT_MEASURED],
    ["metadata IP, row on", onRow("https://169.254.169.254/api/inngest"), NOT_MEASURED],
    ["bare intranet name, row on", onRow("https://app"), NOT_MEASURED],
    ["userinfo in front of the public host, row on", onRow("https://10.0.1.12@app.soleur.ai/api/inngest"), NOT_MEASURED],
    ["a prefix of the measured URL, row on", onRow("https://app.soleur.ai/api"), NOT_MEASURED],
    ["row off with an exception while sdk_url is the measured URL", offRow(SDK_URL_MEASURED), /set it on with no exception/],
    ["row on but still carrying an exception", { ...onRow(SDK_URL_MEASURED), rowHasException: true }, /set it on with no exception/],
    ["label names a private target while sdk_url is public", { ...onRow(SDK_URL_MEASURED), rowLabel: `${SDK_POLL_ROW_PREFIX} (10.0.1.12:3000/api/inngest; leg 2)` }, LABEL],
    ["label names a longer URL", { ...onRow(SDK_URL_MEASURED), rowLabel: `${SDK_POLL_ROW_PREFIX} (${SDK_URL_MEASURED}-old; leg 2)` }, LABEL],
    ["label names the public URL and a former private target", { ...onRow(SDK_URL_MEASURED), rowLabel: `${SDK_POLL_ROW_PREFIX} (${SDK_URL_MEASURED}; formerly http://10.0.1.12:3000/api/inngest)` }, /second target/],
    ...[
      ["a bare private address", "10.0.1.12:3000/api/inngest"],
      ["a scheme on a public host", "https://example.com/api/inngest"],
      ["a bare loopback address", "127.0.0.1:3000/api/inngest"],
      ["a bare localhost", "localhost:3000/api/inngest"],
    ].map(([what, extra]): SdkPollRowCase => [`label adds ${what} as a second target`, { ...onRow(SDK_URL_MEASURED), rowLabel: `${SDK_POLL_ROW_PREFIX} (${SDK_URL_MEASURED}; formerly ${extra})` }, /second target/]),
    ["label drift with the row off", { ...offRow("http://10.0.1.12:3000/api/inngest"), rowLabel: `${SDK_POLL_ROW_PREFIX} (http://10.0.1.11:3000/api/inngest)` }, LABEL],
    ["empty sdk_url with the row off", { ...offRow(""), rowLabel: `${SDK_POLL_ROW_PREFIX} (http://10.0.1.12:3000/api/inngest)` }, LABEL],
  ])("SDK POLL ROW guard must-FAIL: %s", (_label, input, expected) => {
    expect(sdkPollRowViolations(input)).toEqual([expect.stringMatching(expected)]);
  });

  test.each([
    ["row on, the measured URL named in the label", onRow(SDK_URL_MEASURED)],
    ["row off with an exception, private sdk_url named in the label", offRow("http://10.0.1.12:3000/api/inngest")],
  ])("SDK POLL ROW guard must-PASS: %s", (_label, input) => {
    expect(sdkPollRowViolations(input)).toEqual([]);
  });

  const SCOPE = "Hop 1 is verified for Inngest v1.45.1 linux amd64 only: a CLI version change (#13203, v1.53.0) re-opens it.";
  test.each([
    ["pinned build equals the measured build", { doesNotDefend: SCOPE, pinnedVersion: "v1.45.1", pinnedArch: "amd64" }],
    ["pinned build moved, named with its tracker", { doesNotDefend: SCOPE, pinnedVersion: "v1.53.0", pinnedArch: "amd64" }],
  ])("hop-1 scope must-PASS: %s", (_label, input) => {
    expect(hop1ScopeViolations(input)).toEqual([]);
  });
  test.each([
    ["pinned build moved and not named", { doesNotDefend: SCOPE, pinnedVersion: "v1.54.0", pinnedArch: "amd64" }, /inngest\.tf pins v1\.54\.0/],
    ["arch the row was never measured on", { doesNotDefend: SCOPE, pinnedVersion: "v1.45.1", pinnedArch: "arm64" }, /derives arm64/],
    ["scope sentence lost", { doesNotDefend: "Hop 1 is verified.", pinnedVersion: "v1.45.1", pinnedArch: "amd64" }, /lost its/],
  ])("hop-1 scope must-FAIL: %s", (_label, input, expected) => {
    expect(hop1ScopeViolations(input)).toEqual([expect.stringMatching(expected)]);
  });

  // #13535 drift row: the dispatch-time refusal (tests/scripts/lib/inngest-replace-preflight.sh scope) reads the same
  // sentence with its own shell regexes and its own cax->arm64 derivation. Each fixture runs through both; they must
  // agree, except that a pin moved under a named tracker passes the ledger lint and is still refused at dispatch.
  const PF_LABEL = SDK_POLL_ROW_PREFIX;
  const runScope = (sentence: string, pin: string, serverType: string) => {
    const dir = mkdtempSync(path.join(tmpdir(), "pf-drift-"));
    try {
      writeFileSync(path.join(dir, "inngest.tf"), `locals {\n  inngest_cli_version = "${pin}"\n}\n`);
      writeFileSync(path.join(dir, "variables.tf"), `variable "inngest_server_type" {\n  type    = string\n  default = "${serverType}"\n}\n`);
      writeFileSync(path.join(dir, "ledger.json"), JSON.stringify({ connections: [{ connection: `${PF_LABEL} (fixture)`, in_transit: { does_not_defend: sentence } }] }));
      const r = spawnSync("bash", [path.join(REPO_ROOT, "tests/scripts/lib/inngest-replace-preflight.sh"), "scope"], {
        cwd: REPO_ROOT,
        encoding: "utf8",
        env: { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: dir, NODE_ENV: "test", INNGEST_PF_TF: path.join(dir, "inngest.tf"), INNGEST_PF_VARS: path.join(dir, "variables.tf"), INNGEST_PF_LEDGER: path.join(dir, "ledger.json") },
      });
      return { rc: r.status, out: `${r.stdout}${r.stderr}` };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  test.each([
    ["same build, amd64", "Hop 1 is verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", true],
    ["same build, arm64", "Hop 1 is verified for Inngest v10.20.30 linux arm64 only.", "v10.20.30", "cax21", true],
    ["arch never measured", "Hop 1 is verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cax11", false],
    ["arm64 row on an amd64 type", "Hop 1 is verified for Inngest v1.45.1 linux arm64 only.", "v1.45.1", "ccx13", false],
    ["pin moved, not named", "Hop 1 is verified for Inngest v1.45.1 linux amd64 only.", "v1.54.0", "cpx31", false],
    ["sentence lost", "Hop 1 is verified.", "v1.45.1", "cpx31", false],
    ["sentence negated", "Hop 1 is NOT verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (un-)", "Hop 1 is unverified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (not yet)", "Hop 1 is not yet verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (not currently)", "Hop 1 is not currently verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (cannot be)", "Hop 1 cannot be verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (curly isn’t)", "Hop 1 isn’t verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (non-)", "Hop 1 is non-verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (could not have been)", "Hop 1 could not have been verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence hedged (yet to be)", "Hop 1 is yet to be verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (hyphen)", "Hop 1 is not-verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated (could not be)", "Hop 1 could not be verified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["sentence negated across a line break", "Hop 1 is NOT\nverified for Inngest v1.45.1 linux amd64 only.", "v1.45.1", "cpx31", false],
    ["two sentences", "Hop 1 is verified for Inngest v1.45.1 linux amd64 only. Also verified for Inngest v1.53.0 linux amd64 only.", "v1.45.1", "cpx31", false],
  ] as const)("hop-1 scope drift: the dispatch refusal and hop1ScopeViolations agree on %s", (_label, sentence, pin, stype, ok) => {
    const ts = hop1ScopeViolations({ doesNotDefend: sentence, pinnedVersion: pin, pinnedArch: stype.startsWith("cax") ? "arm64" : "amd64" });
    const sh = runScope(sentence, pin, stype);
    expect(ts.length === 0, "hop1ScopeViolations verdict").toBe(ok);
    expect(sh.rc === 0, `script verdict: ${sh.out}`).toBe(ok);
    if (!ok) expect(sh.out).toMatch(/::error::\[scope-(out-of-ledger|ledger-unreadable)\]/);
  });
  test("hop-1 scope drift: a pin moved under a named tracker passes the lint and is still refused at dispatch", () => {
    const sentence = "Hop 1 is verified for Inngest v1.45.1 linux amd64 only; v1.53.0 is tracked in #12742.";
    expect(hop1ScopeViolations({ doesNotDefend: sentence, pinnedVersion: "v1.53.0", pinnedArch: "amd64" })).toEqual([]);
    const sh = runScope(sentence, "v1.53.0", "cpx31");
    expect(sh.rc).toBe(1);
    expect(sh.out).toContain("::error::[scope-out-of-ledger]");
  });

  const UNIT = "--poll-interval 60 --sdk-url @@SDK_URL@@";
  test.each([
    ["a merge() override adds a second sdk_url", (w: ReturnType<typeof wiring>) => ({ ...w, hostTf: w.hostTf.replace('sdk_url = "https://app.soleur.ai/api/inngest"', 'sdk_url = "https://app.soleur.ai/api/inngest"\n  }, { sdk_url = "http://10.0.1.12:3000/api/inngest"') }), /exactly one sdk_url token/],
    ["cloud-init hardcodes a private SDK_URL", (w: ReturnType<typeof wiring>) => ({ ...w, cloudInit: w.cloudInit.replace('"SDK_URL=${sdk_url}"', '"SDK_URL=http://10.0.1.12:3000/api/inngest"') }), /SDK_URL=\$\{sdk_url\}/],
    ["cloud-init drops the pass-through", (w: ReturnType<typeof wiring>) => ({ ...w, cloudInit: w.cloudInit.replace('"SDK_URL=${sdk_url}" ', "") }), /SDK_URL=\$\{sdk_url\}/],
    ["the unit gains a second --sdk-url", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace(UNIT, `${UNIT} --sdk-url http://10.0.1.11:3000/api/inngest`) }), /exactly one --sdk-url/],
    ["the launch line gains --sdk-url", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('--sqlite-dir /var/lib/inngest "$@"', '--sqlite-dir /var/lib/inngest --sdk-url http://10.0.1.12:3000/api/inngest "$@"') }), /exactly one --sdk-url/],
    ["the launch line gains -u", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('--sqlite-dir /var/lib/inngest "$@"', '--sqlite-dir /var/lib/inngest -u http://10.0.1.12:3000/api/inngest "$@"') }), /-u \(sdk-url short flag\)/],
    ["an export form sets a private SDK_URL", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"', 'SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"\nexport SDK_URL=http://10.0.1.12:3000/api/inngest') }), /not a loopback default/],
    ["a decoy loopback in the query string", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"', 'SDK_URL="${SDK_URL:-http://10.0.1.12:3000/?127.0.0.1}"') }), /not a loopback default/],
    ["a loopback userinfo in front of a private host", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"', 'SDK_URL="${SDK_URL:-http://127.0.0.1:3000@10.0.1.12:3000/api/inngest}"') }), /not a loopback default/],
    ["a second assignment on the default's line", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"', 'SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"; SDK_URL=http://10.0.1.12:3000/api/inngest') }), /not a loopback default/],
    ["the bootstrap default leaves loopback", (w: ReturnType<typeof wiring>) => ({ ...w, bootstrap: w.bootstrap.replace('SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"', 'SDK_URL="${SDK_URL:-http://10.0.1.12:3000/api/inngest}"') }), /not a loopback default/],
  ])("sdk_url wiring must-FAIL: %s", (_label, mutate, expected) => {
    const w = wiring();
    const mutated = mutate(w);
    expect(mutated, "the mutation applied").not.toEqual(w);
    expect(sdkUrlWiringViolations(mutated)).toEqual([expect.stringMatching(expected)]);
  });

  test("SDK POLL ROW selector throws unless exactly one row carries the prefix", () => {
    const row = (t: string) => ({ connection: `${SDK_POLL_ROW_PREFIX} (${t})` });
    expect(() => selectSdkPollRow([{ connection: "Cloudflare edge -> web hosts origin" }])).toThrow(/found 0/);
    expect(() => selectSdkPollRow([row(SDK_URL_MEASURED), row("10.0.1.12:3000/api/inngest")])).toThrow(/found 2/);
  });
});
