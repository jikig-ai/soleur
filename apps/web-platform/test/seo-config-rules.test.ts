import { describe, test, expect } from "vitest";
import { readFileSync, existsSync, readdirSync } from "node:fs";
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
          offenders.push(path.relative(REPO_ROOT, full));
        }
      }
    };
    walk(dir);
    expect(offenders, "a tfvars file could set enable_origin_tls_* without a Doppler change").toEqual([]);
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
// 2026-11-17 A7 record says a fallback to plaintext cannot be re-accepted. Guard 1 below (sdkPollRowViolations) fails
// a row that claims verification while sdk_url is not a literal public https URL, and a label that does not name the
// declared sdk_url.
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

// Guard 1 (#12742 items 5 and 6). The ledger row for the dedicated host's sdk_url poll is selected by this label
// prefix, never by index (other open PRs add ledger rows). Rewording the prefix reds this guard by design: the ACs'
// jq selectors use the same string.
const SDK_POLL_ROW_PREFIX = "dedicated inngest host -> web-platform app sdk_url poll";
type LedgerConnection = { connection: string; in_transit?: { cert_verification?: string; disclosed_as?: string } };

function selectSdkPollRow(connections: LedgerConnection[]): LedgerConnection {
  const hits = connections.filter((c) => c.connection.startsWith(SDK_POLL_ROW_PREFIX));
  if (hits.length !== 1) throw new Error(`expected exactly one ledger row starting "${SDK_POLL_ROW_PREFIX}", found ${hits.length}`);
  return hits[0];
}

/**
 * A row claiming cert_verification on needs a literal, parseable, public https sdk_url (sdkUrlIsPublic alone fails
 * open on interpolated and unparseable values and accepts http). The label must name the declared sdk_url whatever
 * the row's cert value, so it can never name a stale private target. A plaintext row is the lint's business.
 */
function sdkPollRowViolations(input: { rowCert: string | null; rowLabel: string; sdkUrl: string }): string[] {
  const v: string[] = [];
  if (input.rowCert === "on") {
    let scheme: string | null = null;
    try {
      scheme = new URL(input.sdkUrl).protocol;
    } catch {
      scheme = null;
    }
    if (input.sdkUrl.includes("${") || scheme !== "https:" || !sdkUrlIsPublic(input.sdkUrl)) {
      v.push(`sdk_url poll row: cert_verification=on while inngest-host.tf sdk_url=${input.sdkUrl} is not a literal public https URL`);
    }
  }
  if (!input.rowLabel.includes(input.sdkUrl)) v.push(`sdk_url poll row label does not name the declared sdk_url ${input.sdkUrl}`);
  return v;
}

describe("rollback coupling: published wording, ledger and sdk_url follow the adopted SSL mode", () => {
  const read = (rel: string) => readFileSync(path.join(REPO_ROOT, rel), "utf-8");

  test("the REAL tree has no violations (mode read from seo-config-rules.tf)", () => {
    const ledger = JSON.parse(read("scripts/encryption-posture-ledger.json")) as {
      connections: Array<{ in_transit?: { disclosed_as?: string; cert_verification?: string } }>;
    };
    const rows = ledger.connections.filter((c) => c.in_transit?.disclosed_as === LEDGER_DISCLOSED_AS);
    expect(rows, `exactly one ledger row disclosed_as ${LEDGER_DISCLOSED_AS}`).toHaveLength(1);
    const sdk = [...stripHclComments(read("apps/web-platform/infra/inngest-host.tf")).matchAll(/^\s*sdk_url\s*=\s*"([^"]*)"/gm)];
    expect(sdk, "exactly one sdk_url in inngest-host.tf").toHaveLength(1);
    const input = {
      mode: sslValue(adoptedSslRule()),
      docs: Object.fromEntries(COUPLED_DOCS.map((rel) => [rel, read(rel)])),
      row7Cert: rows[0].in_transit?.cert_verification ?? null,
      sdkUrl: sdk[0][1],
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

  test("Guard 1: the REAL ledger's sdk_url poll row matches inngest-host.tf", () => {
    const ledger = JSON.parse(read("scripts/encryption-posture-ledger.json")) as { connections: LedgerConnection[] };
    const row = selectSdkPollRow(ledger.connections);
    const sdk = [...stripHclComments(read("apps/web-platform/infra/inngest-host.tf")).matchAll(/^\s*sdk_url\s*=\s*"([^"]*)"/gm)];
    expect(sdk, "exactly one sdk_url in inngest-host.tf").toHaveLength(1);
    expect(sdkPollRowViolations({ rowCert: row.in_transit?.cert_verification ?? null, rowLabel: row.connection, sdkUrl: sdk[0][1] })).toEqual([]);
  });

  const PUBLIC = "https://app.soleur.ai/api/inngest";
  const onRow = (sdkUrl: string) => ({ rowCert: "on", rowLabel: `${SDK_POLL_ROW_PREFIX} (${sdkUrl}; leg 2)`, sdkUrl });
  test.each([
    ["1: private http sdk_url, row on", onRow("http://10.0.1.10:3000/api/inngest")],
    ["1b: public host over http, row on", onRow("http://app.soleur.ai/api/inngest")],
    ["1c: interpolated sdk_url, row on", onRow("https://${local.app_host}/api/inngest")],
    ["1d: unparseable sdk_url, row on", onRow("not a url")],
    ["2: label names the private target while sdk_url is public", { rowCert: "on", rowLabel: `${SDK_POLL_ROW_PREFIX} (10.0.1.10:3000/api/inngest; leg 2)`, sdkUrl: PUBLIC }],
    ["2: label drift with the row off", { rowCert: "off", rowLabel: `${SDK_POLL_ROW_PREFIX} (http://10.0.1.11:3000/api/inngest)`, sdkUrl: "http://10.0.1.10:3000/api/inngest" }],
  ])("Guard 1 matrix %s -> exactly one violation", (_label, input) => {
    expect(sdkPollRowViolations(input)).toHaveLength(1);
  });

  test.each([
    ["row on, public https sdk_url named in the label", onRow(PUBLIC)],
    ["row on, uppercase host with trailing dot", onRow("https://APP.soleur.ai./api/inngest")],
    ["row off, private sdk_url named in the label", { rowCert: "off", rowLabel: `${SDK_POLL_ROW_PREFIX} (http://10.0.1.10:3000/api/inngest)`, sdkUrl: "http://10.0.1.10:3000/api/inngest" }],
  ])("Guard 1 must-PASS: %s", (_label, input) => {
    expect(sdkPollRowViolations(input)).toEqual([]);
  });

  test("Guard 1 selector: two rows carrying the prefix throw (matrix 3)", () => {
    const rows = [
      { connection: `${SDK_POLL_ROW_PREFIX} (${PUBLIC})`, in_transit: { cert_verification: "on" } },
      { connection: `${SDK_POLL_ROW_PREFIX} (10.0.1.10:3000/api/inngest)`, in_transit: { cert_verification: "on" } },
    ];
    expect(() => selectSdkPollRow(rows)).toThrow(/found 2/);
  });

  test("Guard 1 selector: zero rows carrying the prefix throw (matrix 4)", () => {
    expect(() => selectSdkPollRow([{ connection: "Cloudflare edge -> web hosts origin", in_transit: { cert_verification: "on" } }])).toThrow(/found 0/);
  });
});
