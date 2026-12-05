// Deploy-pipeline-fix drift gate — verifies plugins/soleur/skills/ship/SKILL.md
// Phase 5.5 contains the canonical gate definition (#2881) and the file+systemd
// post-apply verification contract (#3034). The gate is documentation that an
// LLM agent reads at /ship time; the only safety net against drift between the
// gate's bash array, its regex, and apps/web-platform/infra/server.tf's
// triggers_replace block is this test file.
//
// Test harness: bun:test (matches sibling tests in plugins/soleur/test/*.ts).

import { describe, test, expect, beforeAll } from "bun:test";
import { resolve } from "path";
import { readFileSync, existsSync } from "fs";

// plugins/soleur/test/ → ../../.. is the worktree (repo) root
const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SHIP_SKILL = resolve(REPO_ROOT, "plugins/soleur/skills/ship/SKILL.md");
const POSTMERGE_RUNBOOK = resolve(
  REPO_ROOT,
  "plugins/soleur/skills/postmerge/references/deploy-status-debugging.md",
);
const SERVER_TF = resolve(REPO_ROOT, "apps/web-platform/infra/server.tf");
const APPLY_DPF_WORKFLOW = resolve(
  REPO_ROOT,
  ".github/workflows/apply-deploy-pipeline-fix.yml",
);
const APPLY_WEBPLAT_WORKFLOW = resolve(
  REPO_ROOT,
  ".github/workflows/apply-web-platform-infra.yml",
);

const GATE_HEADING = "### Deploy Pipeline Fix Drift Gate";
const NEXT_HEADING = "### Retroactive Gate Application";

// The trigger files MUST match apps/web-platform/infra/server.tf
// `terraform_data.deploy_pipeline_fix.triggers_replace.sha256(join(",",...))`.
// (The count is deliberately NOT stated here: a literal cardinality in the
// comment above the list it describes is drift bait — the list itself and the
// "every basename hashed by triggers_replace appears in TRIGGER_FILES" test
// below are the authority.)
// If a future infra refactor changes the basenames, this fixture, the gate's
// bash array, and the gate's regex must update together. The
// "server.tf is in sync with TRIGGER_FILES" describe block below auto-detects
// drift between server.tf and this fixture (#3068).
const TRIGGER_FILES = [
  "apps/web-platform/infra/ci-deploy.sh",
  "apps/web-platform/infra/ci-deploy-wrapper.sh",
  "apps/web-platform/infra/webhook.service",
  "apps/web-platform/infra/cat-deploy-state.sh",
  "apps/web-platform/infra/canary-bundle-claim-check.sh",
  "apps/web-platform/infra/hooks.json.tmpl",
  "apps/web-platform/infra/deploy-inngest-bootstrap.sudoers",
  "apps/web-platform/infra/infra-config-apply.sh",
  "apps/web-platform/infra/infra-config-install.sh",
  "apps/web-platform/infra/push-infra-config.sh",
  "apps/web-platform/infra/cat-infra-config-state.sh",
  "apps/web-platform/infra/inngest-enumerate-reminders.sh",
  "apps/web-platform/infra/inngest-rearm-reminders.sh",
  "apps/web-platform/infra/inngest-wiped-volume-verify.sh",
  "apps/web-platform/infra/cat-inngest-verify-state.sh",
  "apps/web-platform/infra/inngest-inventory.sh",
  "apps/web-platform/infra/git-lock-chardevice-sweep.sh",
  "apps/web-platform/infra/inngest-registry-probe.sh",
  "apps/web-platform/infra/inngest-doublefire-probe.sh",
  "apps/web-platform/infra/inngest-archive-stale-apps.sh",
  // #6780 — the four dedicated-host carriers (the ADR-135 refresh set). They keep
  // FILE_MAP ⊆ TRIGGER_FILES true after the FILE_MAP widening; their real delivery
  // channel is the signed bundle pull on the dedicated host.
  "apps/web-platform/infra/inngest-redis-bootstrap.sh",
  "apps/web-platform/infra/inngest-cutover-flip.sh",
  "apps/web-platform/infra/inngest-server-flip-guard.sh",
  "apps/web-platform/infra/cat-inngest-cutover-state.sh",
  // #7095 — the re-deliverable web-host Doppler credential and the two systemd
  // drop-ins that re-point the GENERATED units (vector, inngest-heartbeat) at it.
  // The .tmpl is folded in as local.webhook_doppler_token_env (the RENDERED
  // content, so a secret rotation alone changes the hash); the two .conf files are
  // plain file() hashes.
  "apps/web-platform/infra/soleur-doppler-token.tmpl",
  "apps/web-platform/infra/10-vector-doppler-token.conf",
  "apps/web-platform/infra/10-inngest-heartbeat-doppler-token.conf",
  "apps/web-platform/infra/10-inngest-server-doppler-token.conf",
  // #7286 — inngest-redis.service's drop-in. The unconditional-`doppler run` consumer the
  // #7095 sweep missed; its absence from the credential re-delivery path is what crash-looped
  // Redis for 16h and took the whole Inngest backbone down with it.
  "apps/web-platform/infra/10-inngest-redis-doppler-token.conf",
];

function buildTriggerRegex(files: string[]): RegExp {
  const basenames = files.map((p) => {
    const base = p.replace(/^apps\/web-platform\/infra\//, "");
    return base.replace(/[.+*?^$(){}|[\]\\]/g, "\\$&");
  });
  return new RegExp(`^apps/web-platform/infra/(${basenames.join("|")})$`);
}

let SHIP_TEXT: string;
let GATE_SECTION: string;

function getGateSection(text: string): string {
  const start = text.indexOf(GATE_HEADING);
  const end = text.indexOf(NEXT_HEADING, start);
  if (start === -1 || end === -1 || end <= start) {
    throw new Error(
      `Gate section boundary not found: start=${start} end=${end}. ` +
        `The "${GATE_HEADING}" or "${NEXT_HEADING}" heading was renamed/removed.`,
    );
  }
  return text.slice(start, end);
}

beforeAll(() => {
  if (!existsSync(SHIP_SKILL)) {
    throw new Error(`ship SKILL.md not found at ${SHIP_SKILL}`);
  }
  SHIP_TEXT = readFileSync(SHIP_SKILL, "utf8");
  GATE_SECTION = getGateSection(SHIP_TEXT);
});

describe("ship/SKILL.md Deploy Pipeline Fix Drift Gate — structure", () => {
  test("Phase 5.5 contains the gate subsection heading", () => {
    expect(SHIP_TEXT).toMatch(/^### Deploy Pipeline Fix Drift Gate/m);
  });

  test("gate cites the per-command authorization rule", () => {
    expect(GATE_SECTION).toContain("hr-menu-option-ack-not-prod-write-auth");
  });

  test("gate references both issues (#2881 and #3034)", () => {
    expect(GATE_SECTION).toContain("#2881");
    expect(GATE_SECTION).toContain("#3034");
  });
});

describe("ship/SKILL.md gate — verbatim canonical command + verification", () => {
  test("emits the canonical terraform apply command verbatim", () => {
    // The canonical form is the R2-anchored invocation — a plain `bash scripts/lib/...`
    // relative anchor is what the anchoring ratchet reds, so the verbatim pin names the
    // anchored shape (#13006).
    expect(GATE_SECTION).toContain(
      'bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply apply -target=terraform_data.deploy_pipeline_fix -input=true',
    );
    expect(GATE_SECTION).toContain("knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md");
  });

  test("emits the file+systemd verification contract", () => {
    expect(GATE_SECTION).toMatch(/sha256sum\s+\/usr\/local\/bin\/ci-deploy\.sh/);
    expect(GATE_SECTION).toMatch(/systemctl is-active webhook/);
    expect(GATE_SECTION).toContain("terraform output -raw server_ip");
  });

  test("has a headless-mode fallback chain (gh pr comment → stderr → step summary)", () => {
    expect(GATE_SECTION).toMatch(/gh pr comment/);
    expect(GATE_SECTION).toMatch(/GITHUB_STEP_SUMMARY/);
    expect(GATE_SECTION).toMatch(/>&2/);
  });
});

describe("ship/SKILL.md gate — bash-array + regex match canonical fixture", () => {
  // P2-1 from code-quality review: a typo in the gate's array or regex must
  // fail the suite, not pass silently. Parse the gate's actual bash literal
  // from SKILL.md and compare to TRIGGER_FILES + buildTriggerRegex.

  test("gate's DEPLOY_PIPELINE_FIX_TRIGGERS bash array matches TRIGGER_FILES token-for-token", () => {
    const arrayMatch = GATE_SECTION.match(
      /DEPLOY_PIPELINE_FIX_TRIGGERS=\(\s*\n([\s\S]*?)\n\s*\)/,
    );
    expect(arrayMatch).not.toBeNull();
    const lines = arrayMatch![1]
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l.length > 0);
    const parsed = lines.map((l) => {
      const m = l.match(/^"([^"]+)"$/);
      if (!m) {
        throw new Error(`bash array entry not double-quoted: ${l}`);
      }
      return m[1];
    });
    expect(parsed).toEqual(TRIGGER_FILES);
  });

  test("gate's DPF_REGEX literal equals buildTriggerRegex(TRIGGER_FILES).source", () => {
    const regexMatch = GATE_SECTION.match(/DPF_REGEX='([^']+)'/);
    expect(regexMatch).not.toBeNull();
    // Bash regex literals don't escape forward slashes; JS's RegExp.source does.
    // Normalize the JS source for the comparison.
    const expected = buildTriggerRegex(TRIGGER_FILES).source.replace(/\\\//g, "/");
    expect(regexMatch![1]).toBe(expected);
  });
});

describe("Trigger regex behavior (derived from canonical array)", () => {
  const regex = buildTriggerRegex(TRIGGER_FILES);

  test.each(TRIGGER_FILES)("matches trigger file: %s", (path) => {
    expect(regex.test(path)).toBe(true);
  });

  test.each([
    "apps/web-platform/app/page.tsx",
    "plugins/soleur/skills/ship/SKILL.md",
    "apps/web-platform/infra/cloud-init.yml",
    "apps/web-platform/infra/main.tf",
    "knowledge-base/project/plans/something.md",
  ])("does NOT match unrelated path: %s", (path) => {
    expect(regex.test(path)).toBe(false);
  });

  test.each([
    "apps/web-platform/infra/ci-deploy.sh.bak",
    "apps/web-platform/infra/ci-deploy.sh.j2",
    "apps/web-platform/infra/webhook.service.disabled",
    "apps/web-platform/infra/cat-deploy-state.sh~",
    "apps/web-platform/infra/hooks.json.tmpl.old",
  ])("does NOT match suffixed variant: %s", (path) => {
    expect(regex.test(path)).toBe(false);
  });

  test("rejects paths with leading/trailing whitespace (anchored end-of-line)", () => {
    expect(regex.test(" apps/web-platform/infra/ci-deploy.sh")).toBe(false);
    expect(regex.test("apps/web-platform/infra/ci-deploy.sh ")).toBe(false);
  });

  test("rejects paths with carriage-return (defensive against \\r\\n diff output)", () => {
    expect(regex.test("apps/web-platform/infra/ci-deploy.sh\r")).toBe(false);
  });
});

describe("Trigger array and server.tf are in sync (path-glob verification)", () => {
  let serverTf: string;

  beforeAll(() => {
    expect(existsSync(SERVER_TF)).toBe(true);
    serverTf = readFileSync(SERVER_TF, "utf8");
  });

  test.each(TRIGGER_FILES)("trigger file exists at documented path: %s", (path) => {
    expect(existsSync(resolve(REPO_ROOT, path))).toBe(true);
  });

  test.each(TRIGGER_FILES)(
    "server.tf references basename via file()/templatefile(): %s",
    (path) => {
      const basename = path.split("/").pop()!;
      // Direct triggers are referenced via file("${path.module}/<basename>")
      // inside the triggers_replace block. hooks.json.tmpl is rendered by
      // templatefile("${path.module}/hooks.json.tmpl", ...) in a locals block
      // and folded into triggers_replace via local.hooks_json. Either form proves
      // terraform tracks the file's contents.
      const escaped = basename.replace(/[.+*?^$(){}|[\]\\]/g, "\\$&");
      const referenced = new RegExp(
        `(file|templatefile)\\(\\s*"\\$\\{path\\.module\\}/${escaped}"`,
      ).test(serverTf);
      expect(referenced).toBe(true);
    },
  );

  // Self-healing direction (#3068): if server.tf grows a new file in
  // triggers_replace, this test fails until TRIGGER_FILES (and therefore the
  // gate's array + regex via the "matches token-for-token" tests above) is
  // updated. Closes the gap that caused PR #3042 to slip past the gate and
  // file drift issue #3061.
  test("every basename hashed by triggers_replace appears in TRIGGER_FILES", () => {
    // Locate the deploy_pipeline_fix resource block (server.tf has several
    // `triggers_replace = sha256(join(",", [ ... ]))` blocks; we want only the
    // one under `terraform_data "deploy_pipeline_fix"`).
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "deploy_pipeline_fix"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    // Bound by the next top-level HCL block — `resource`, `data`, `module`,
    // `output`, `locals`, `variable`, `provider`, `terraform`. Bare `\nresource `
    // would absorb downstream non-resource blocks if `deploy_pipeline_fix`
    // ever became the last `resource` in the file (P2 review finding).
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);

    const blockMatch = resourceBlock.match(
      /triggers_replace\s*=\s*sha256\(join\(\s*",\s*"\s*,\s*\[([\s\S]*?)\]\s*\)\s*\)/,
    );
    expect(blockMatch).not.toBeNull();
    const inner = blockMatch![1];

    // Direct file() references.
    const fileBasenames = Array.from(
      inner.matchAll(/file\(\s*"\$\{path\.module\}\/([^"]+)"\s*\)/g),
    ).map((m) => m[1]);

    // local.<name> references → resolved against the file-level `locals { ... }`
    // block. Scoping the lookup (rather than searching the whole file) keeps the
    // resolver from accidentally matching same-named identifiers in unrelated
    // contexts (P2 review finding).
    // `^locals` (file start) or `\nlocals` (subsequent line). Closing brace on
    // its own line at column 0 (`\n}`) bounds the body — the templatefile()'s
    // nested `})` is column-2 indented and won't match.
    const localsBlockMatch = serverTf.match(/(?:^|\n)locals\s*\{([\s\S]*?)\n\}/);
    if (!localsBlockMatch) {
      throw new Error(
        "server.tf has no top-level `locals { ... }` block but " +
          "triggers_replace references `local.*` — refactor required.",
      );
    }
    const localsBody = localsBlockMatch[1];

    // The credential-bearing render itself must never be a trigger input: it
    // would place live HMAC material in Terraform state. Only the keyless
    // sentinel renders and the scalar generation may key re-delivery.
    expect(inner).not.toMatch(/\blocal\.hooks_json\b/);

    const localNames = Array.from(inner.matchAll(/\blocal\.([A-Za-z0-9_]+)\b/g)).map(
      (m) => m[1],
    );
    // webhook_secret_generation is a deliberate scalar trigger local, not a file
    // input: one committed rotation number shared by web-1, web-2 and the SSH
    // remediation bridge. File/template locals still resolve below.
    const scalarTriggerLocals = new Set(["webhook_secret_generation"]);
    const templatefileBasenames = localNames.filter((name) => !scalarTriggerLocals.has(name)).map((name) => {
      const escaped = name.replace(/[.+*?^$(){}|[\]\\]/g, "\\$&");
      const localMatch = localsBody.match(
        new RegExp(
          `\\b${escaped}\\s*=\\s*templatefile\\(\\s*"\\$\\{path\\.module\\}/([^"]+)"`,
        ),
      );
      if (!localMatch) {
        throw new Error(
          `triggers_replace references local.${name} but no matching ` +
            `\`${name} = templatefile("\${path.module}/...")\` was found in the ` +
            `top-level locals { ... } block. Either add the local definition, or ` +
            `replace the local with a direct file()/templatefile() reference.`,
        );
      }
      return localMatch[1];
    });

    // Order-insensitive comparison: regex alternation is commutative, so the
    // physical order in server.tf vs. TRIGGER_FILES is irrelevant for gate
    // semantics. The token-for-token bash-array test above (line ~125) is
    // where editorial ordering between SKILL.md and TRIGGER_FILES is enforced.
    // hooks_json_keyless and hooks_json_keyless_empty are two credential-free
    // renders of the SAME template (dual-arm and empty-next). They are distinct
    // trigger inputs but one fixture basename, so dedupe template basenames here;
    // direct file() duplicates would still fail the exact comparison.
    const triggerBasenames = [...fileBasenames, ...new Set(templatefileBasenames)].sort();
    const fixtureBasenames = TRIGGER_FILES.map((p) => p.split("/").pop()!).sort();

    expect(triggerBasenames).toEqual(fixtureBasenames);
  });

  // #9151 — the web-2 sibling's trigger list is a CLOSED subset: every file() it
  // hashes must be a FILE_MAP member it genuinely delivers (a stray file would be
  // a trigger with no delivery channel) or its own host-key pin, which changes
  // the connection it re-dials. Explicitly: push-infra-config.sh (web-1 channel
  // only) and soleur-doppler-token.tmpl (the credential boundary) are forbidden.
  test("deploy_pipeline_fix_web2 triggers ⊆ TRIGGER_FILES ∪ {web-2 pin}, minus web-1-only/credential entries", () => {
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "deploy_pipeline_fix_web2"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);

    const blockMatch = resourceBlock.match(
      /triggers_replace\s*=\s*sha256\(join\(\s*",\s*"\s*,\s*\[([\s\S]*?)\]\s*\)\s*\)/,
    );
    expect(blockMatch).not.toBeNull();
    const inner = blockMatch![1];
    const fileBasenames = Array.from(
      inner.matchAll(/file\(\s*"\$\{path\.module\}\/([^"]+)"\s*\)/g),
    ).map((m) => m[1]);
    // Vacuity: the sibling hashes 20+ files; a broken extraction must not pass on [].
    expect(fileBasenames.length).toBeGreaterThanOrEqual(20);

    const allowed = new Set([
      ...TRIGGER_FILES.map((p) => p.split("/").pop()!),
      "web-2-ssh-host-key.pub",
      // #9393 — the cron-egress artifacts a RUNNING web-2 gets only through
      // this resource: the carved CIDR allow list, the resolver, and the
      // post-apply probe (delivered then executed). #9534 adds the loader:
      // the resolver's scope-marker heal check is unsatisfiable against a
      // birth-frozen (pre-#9529) loader that cannot install the gw legs.
      // They are hashed by cron_egress_firewall's triggers_replace on the
      // web-1 side, not by deploy_pipeline_fix, so they are sanctioned here
      // the same way the host-key pin is — as named exceptions, not
      // TRIGGER_FILES members. The gw deny-CIDR file is the loader's hard
      // precondition (it dies without it), co-delivered so the pair is
      // self-sufficient on this channel.
      "cron-egress-allowlist-cidr.txt",
      "cron-egress-resolve.sh",
      "cron-egress-postapply-assert.sh",
      "cron-egress-nftables.sh",
      "egress-deny-cidrs.txt",
    ]);
    const forbidden = new Set([
      "push-infra-config.sh",
      "soleur-doppler-token.tmpl",
      "hooks.json.tmpl", // delivered via local.hooks_json render, not file()
    ]);
    for (const b of fileBasenames) {
      expect(allowed.has(b)).toBe(true);
      expect(forbidden.has(b)).toBe(false);
    }
    // The non-file triggers are the rendered hooks.json (never the .tmpl bytes),
    // the host id (cattle re-delivery), the pin file, and a sentinel — and NO
    // credential local.
    expect(inner).toContain("local.hooks_json_keyless");
    expect(inner).toContain('hcloud_server.web["web-2"].id');
    expect(inner).not.toContain("webhook_doppler_token_env");
    expect(inner).not.toContain("soleur-doppler-token");
  });
});

// #7104 PR-A — FILE_MAP ⊆ TRIGGER_FILES.
//
// The infra-config gate's `DPF_REPLACED == false` arm rests on this containment. When
// terraform_data.deploy_pipeline_fix is NOT replaced, no push fires and no frame is published,
// so the gate adjudicates a frame of unbounded age. That is only safe because DPF was not
// replaced PRECISELY BECAUSE none of its hashed triggers changed — which means no FILE_MAP file
// changed either, so the per-file content match is guaranteed by construction.
//
// If a FILE_MAP dest ever ships from a repo file that is NOT a DPF trigger, that reasoning
// breaks: the repo file could change while DPF stays un-replaced, the host would keep serving
// stale content, and the gate would adjudicate it against a repo that has moved on. Measured at
// implementation time as holding 20/20 (18 direct `file()` triggers + 2 rendered locals), so
// this test pins a property that is true today rather than asserting an aspiration.
//
// Containment is by BASENAME, with the template indirection made explicit: a dest is either
// delivered verbatim from a repo file of the same basename, or rendered from `<basename>.tmpl`
// (hooks.json ← hooks.json.tmpl, /etc/default/soleur-doppler-token ← soleur-doppler-token.tmpl).
describe("infra-config FILE_MAP is contained in TRIGGER_FILES (#7104)", () => {
  const INFRA_CONFIG_APPLY = resolve(
    REPO_ROOT,
    "apps/web-platform/infra/infra-config-apply.sh",
  );

  // Parsed once so an empty/unparseable FILE_MAP is a loud failure rather than a
  // vacuously-passing `test.each([])` — a zero-row table reports as a clean run.
  let fileMapDests: string[];

  beforeAll(() => {
    expect(existsSync(INFRA_CONFIG_APPLY)).toBe(true);
    const src = readFileSync(INFRA_CONFIG_APPLY, "utf8");
    const block = src.match(/^FILE_MAP=\(\s*$([\s\S]*?)^\)\s*$/m);
    if (!block) {
      throw new Error(
        `Could not locate a FILE_MAP=( ... ) block in ${INFRA_CONFIG_APPLY}. ` +
          "The containment this suite pins cannot be evaluated, so it fails closed " +
          "rather than reporting a clean run over zero rows.",
      );
    }
    // Entries are "ENV_KEY_B64|/abs/dest/path|mode|owner:group"; comment lines are skipped.
    fileMapDests = Array.from(
      block[1].matchAll(/^\s*"[A-Z0-9_]+\|([^|]+)\|/gm),
    ).map((m) => m[1]);
  });

  // Extracted so the negative control drives the SAME code path as the real assertion. A
  // containment check whose fixture never places a dest on the uncovered side cannot report,
  // and three mutations proved that concretely: a partial parse (`.slice(0, 1)`), a predicate
  // hardwired to `false &&`, and a trigger set that `has()`-es everything all left this file at
  // 112 pass / 0 fail.
  function uncoveredIn(dests: string[]): string[] {
    const triggerBasenames = new Set(
      TRIGGER_FILES.map((p) => p.split("/").pop()!),
    );
    return dests.filter((dest) => {
      const base = dest.split("/").pop()!;
      return !triggerBasenames.has(base) && !triggerBasenames.has(`${base}.tmpl`);
    });
  }

  test("FILE_MAP parses EVERY dest, not merely a non-empty prefix", () => {
    // Cardinality, not `> 0`: a partial parse satisfies a non-empty check while making the
    // containment hold over a subset. Counted against the block's own rows so it tracks
    // FILE_MAP growth instead of pinning a literal that would rot.
    const src = readFileSync(INFRA_CONFIG_APPLY, "utf8");
    const block = src.match(/^FILE_MAP=\(\s*$([\s\S]*?)^\)\s*$/m)!;
    const rows = (block[1].match(/^\s*"[A-Z0-9_]+\|/gm) ?? []).length;
    expect(rows).toBeGreaterThan(0);
    expect(fileMapDests.length).toBe(rows);
  });

  test("the containment predicate can actually REPORT an uncovered dest", () => {
    // Known-negative control. Without it every assertion below is true of a predicate that
    // structurally cannot report, which is indistinguishable from one that found nothing.
    expect(uncoveredIn(["/usr/local/bin/definitely-not-a-dpf-trigger.sh"])).toEqual([
      "/usr/local/bin/definitely-not-a-dpf-trigger.sh",
    ]);
    // ...and a known-positive, so the control is not merely "it returns its input".
    expect(uncoveredIn(["/usr/local/bin/ci-deploy.sh"])).toEqual([]);
  });

  test("every FILE_MAP dest is covered by a DPF trigger (verbatim or via .tmpl)", () => {
    const uncovered = uncoveredIn(fileMapDests);
    // Named rather than counted: a bare length check tells the next reader that
    // something drifted but not what, and this failure is load-bearing enough to
    // deserve the dest paths in the message.
    expect(uncovered).toEqual([]);
  });
});

describe("postmerge runbook updates (#3034)", () => {
  let runbook: string;

  beforeAll(() => {
    if (!existsSync(POSTMERGE_RUNBOOK)) {
      throw new Error(`postmerge runbook not found at ${POSTMERGE_RUNBOOK}`);
    }
    runbook = readFileSync(POSTMERGE_RUNBOOK, "utf8");
  });

  test("contains a 'When NOT to use this probe' subsection", () => {
    expect(runbook).toMatch(/^## When NOT to use this probe/m);
  });

  test("references the post-apply file+systemd contract", () => {
    expect(runbook).toMatch(/sha256sum/);
    expect(runbook).toMatch(/systemctl is-active webhook/);
  });

  test("links to the 2026-04-29 verification-contract learning", () => {
    expect(runbook).toContain(
      "2026-04-29-deploy-pipeline-fix-postapply-verification-cf-access",
    );
  });
});

// #5505: the FIFTH coupled surface. The on.push.paths filter in
// apply-deploy-pipeline-fix.yml is what actually decides whether the dedicated
// auto-apply fires on merge. It must equal the hashed trigger set (TRIGGER_FILES)
// PLUS server.tf itself (a change to the hash *definition* must also re-apply).
// This surface was previously unguarded: #5492 added the 4 inngest scripts to
// server.tf + the ship array/regex + TRIGGER_FILES, the gate went green, but the
// workflow paths filter was never updated — so the inngest-only #5504 merge did
// NOT auto-apply and the fix had to be deployed by a manual workflow_dispatch.
describe("apply-deploy-pipeline-fix.yml on.push.paths in sync with TRIGGER_FILES (#5505)", () => {
  let paths: string[];

  beforeAll(() => {
    expect(existsSync(APPLY_DPF_WORKFLOW)).toBe(true);
    const yml = readFileSync(APPLY_DPF_WORKFLOW, "utf8");
    // Bound to the `on:` section (everything before the top-level `jobs:` key),
    // then collect the quoted list items under the single `paths:` key there.
    const jobsIdx = yml.indexOf("\njobs:");
    const onSection = jobsIdx >= 0 ? yml.slice(0, jobsIdx) : yml;
    const pathsIdx = onSection.indexOf("paths:");
    expect(pathsIdx).toBeGreaterThanOrEqual(0);
    const pathsBlock = onSection.slice(pathsIdx);
    // Anchor to the apps/web-platform/infra/ prefix so a future workflow_dispatch
    // `type: choice` input with quoted `options:` list items (which would also fall
    // inside this slice of the `on:` section) cannot leak in as a phantom path
    // (P3, #5505 review). Comment lines `# - "x"` are already excluded by `^\s+-`.
    paths = [...pathsBlock.matchAll(/^\s+-\s+"(apps\/web-platform\/infra\/[^"]+)"/gm)].map(
      (m) => m[1],
    );
    expect(paths.length).toBeGreaterThan(0);
  });

  test("paths filter equals TRIGGER_FILES ∪ {server.tf, seccomp-bwrap.json, apparmor-soleur-bwrap.profile} (set equality)", () => {
    const expected = new Set([
      ...TRIGGER_FILES,
      "apps/web-platform/infra/server.tf",
      // #5873 — seccomp-bwrap.json is hashed by docker_seccomp_config's OWN
      // triggers_replace (server.tf), NOT by deploy_pipeline_fix, so it is
      // deliberately absent from TRIGGER_FILES. The workflow still applies
      // docker_seccomp_config (see the seccomp coupling describe below), so a
      // profile-only edit must fire this workflow — hence it IS in paths:.
      "apps/web-platform/infra/seccomp-bwrap.json",
      // #5875 apply-parity — apparmor-soleur-bwrap.profile is hashed by
      // apparmor_bwrap_profile's OWN triggers_replace (server.tf), the twin of
      // docker_seccomp_config. Before #5875 it was absent from BOTH the
      // workflow's -target= set AND this paths filter, so an apparmor-only edit
      // did not auto-apply at all (identical bug to the #5873 seccomp gap). The
      // apparmor apply-parity describe below pins the co-target; this line pins
      // the paths reachability.
      "apps/web-platform/infra/apparmor-soleur-bwrap.profile",
      // #9151 — web-2's host-key pin feeds local.web_2_ssh_host_key + the web-2
      // sibling's triggers_replace; a re-capture must re-fire the apply.
      "apps/web-platform/infra/web-2-ssh-host-key.pub",
      // #9393 — the cron-egress artifacts are hashed by
      // deploy_pipeline_fix_web2's OWN triggers_replace (the sibling resource),
      // not by deploy_pipeline_fix, so like the seccomp/apparmor precedents they
      // are absent from TRIGGER_FILES. A body-only edit — e.g. the daily
      // CIDR-refresh regeneration — must still fire this workflow or web-2 never
      // receives it (the same silent-skip shape #5505 fixed for the web-1 set).
      "apps/web-platform/infra/cron-egress-allowlist-cidr.txt",
      "apps/web-platform/infra/cron-egress-resolve.sh",
      "apps/web-platform/infra/cron-egress-postapply-assert.sh",
      // #9534 — the loader + its deny-file precondition now hash into the
      // sibling's triggers_replace too; a loader-only edit must re-fire this
      // workflow or web-2's resolver↔loader pair silently skews (the very
      // heal-loop this PR closes).
      "apps/web-platform/infra/cron-egress-nftables.sh",
      "apps/web-platform/infra/egress-deny-cidrs.txt",
    ]);
    expect(new Set(paths)).toEqual(expected);
  });

  test("every TRIGGER_FILES entry is in the workflow paths filter (auto-apply reachability)", () => {
    const inPaths = new Set(paths);
    const missing = TRIGGER_FILES.filter((f) => !inPaths.has(f));
    expect(missing).toEqual([]);
  });
});

// #5515: deploy_pipeline_fix (the HTTPS webhook push of the managed deploy-config
// files) must ORDER AFTER infra_config_handler_bootstrap (the root-SSH bridge that
// delivers the webhook handler `infra-config-apply.sh` + the rendered hooks.json to
// the host). Without the depends_on edge, a merge that BOTH replaces the handler
// (new FILE_MAP entry + new hooks.json env key) AND fires the push runs the push
// against the host's STALE handler/hooks.json: the new file's env var is unset, so
// the handler's per-file `missing_env` arm (infra-config-apply.sh, the `reason=missing_env`
// branch — cited by content because line numbers there rot; the #4804
// self-heal) drops it and the file lands ONE APPLY LATE (op=inventory 500s until the
// next unrelated apply). `-target` does NOT impose ordering — only the graph edge
// does — even though apply-deploy-pipeline-fix.yml lists BOTH as explicit -target=s.
// Do NOT "simplify" the edge away: the co-targeting (Test 2) is what makes it
// load-bearing, and the edge is what makes the ordering deterministic.
describe("deploy_pipeline_fix orders after the handler bridge (#5515)", () => {
  let serverTf: string;

  beforeAll(() => {
    expect(existsSync(SERVER_TF)).toBe(true);
    serverTf = readFileSync(SERVER_TF, "utf8");
  });

  // Test 1 — the depends_on edge. Bound the deploy_pipeline_fix resource block
  // with the same top-level-block regex the triggers_replace test uses, then run a
  // FRESH depends_on-list match against the bounded slice (NOT the triggers_replace
  // join extractor, which matches sha256(join(...))).
  test("Test 1 — deploy_pipeline_fix depends_on lists BOTH apparmor_bwrap_profile AND infra_config_handler_bootstrap", () => {
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "deploy_pipeline_fix"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);

    const dependsMatch = resourceBlock.match(/depends_on\s*=\s*\[([\s\S]*?)\]/);
    expect(dependsMatch).not.toBeNull();
    const dependsList = dependsMatch![1];
    expect(dependsList).toContain("terraform_data.apparmor_bwrap_profile");
    expect(dependsList).toContain(
      "terraform_data.infra_config_handler_bootstrap",
    );
  });

  // Test 2 — the co-targeting invariant (the load-bearing one, SpecFlow P0-A). The
  // depends_on edge only orders the apply if BOTH resources are co-`-target`ed in
  // apply-deploy-pipeline-fix.yml's single `terraform apply` — if either target were
  // dropped the edge would be inert and Test 1 would still pass green.
  test("Test 2 — apply-deploy-pipeline-fix.yml terraform apply co-targets BOTH resources", () => {
    expect(existsSync(APPLY_DPF_WORKFLOW)).toBe(true);
    const yml = readFileSync(APPLY_DPF_WORKFLOW, "utf8");
    // Bound to the `terraform apply` invocation (the durable apply, not the plan
    // step) so a future plan-only -target= change cannot satisfy this vacuously.
    assertPlannedAndAppliedTogether(yml, [
      "terraform_data.deploy_pipeline_fix",
      "terraform_data.infra_config_handler_bootstrap",
    ]);
  });

  // Test 3 — cross-workflow blast-radius guard (deepen P2-2). The OTHER infra
  // workflow shares the concurrency group but must target NEITHER fix resource, so
  // the new edge is never traversed by it (it SSH-targets only apparmor_bwrap_profile
  // among shared resources). Pins that a future edit cannot silently widen its blast.
  test("Test 3 — apply-web-platform-infra.yml targets NEITHER fix resource", () => {
    expect(existsSync(APPLY_WEBPLAT_WORKFLOW)).toBe(true);
    const yml = readFileSync(APPLY_WEBPLAT_WORKFLOW, "utf8");
    expect(yml).not.toContain("-target=terraform_data.deploy_pipeline_fix");
    expect(yml).not.toContain(
      "-target=terraform_data.infra_config_handler_bootstrap",
    );
  });

  // Test 4 — the bridge's half of the contract (review gap, both test agents).
  // The depends_on edge only delivers a CURRENT handler+hooks.json before the push
  // if infra_config_handler_bootstrap actually RECREATES when the handler or
  // hooks.json changes — i.e. its own triggers_replace must hash both. If a future
  // edit dropped infra-config-apply.sh or local.hooks_json from the bridge's hash,
  // the bridge would not recreate on a hooks.json-only change, the stale hooks.json
  // would persist, and a new FILE_MAP file would AGAIN land one apply late — with
  // Tests 1-3 still green. This guards the symmetric failure to #5515.
  test("Test 4 — infra_config_handler_bootstrap triggers_replace hashes the handler AND hooks.json", () => {
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "infra_config_handler_bootstrap"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);

    const blockMatch = resourceBlock.match(
      /triggers_replace\s*=\s*sha256\(join\(\s*",\s*"\s*,\s*\[([\s\S]*?)\]\s*\)\s*\)/,
    );
    expect(blockMatch).not.toBeNull();
    const inner = blockMatch![1];
    expect(inner).toContain('file("${path.module}/infra-config-apply.sh")');
    expect(inner).toContain("local.hooks_json_keyless");
  });
});

// #7104 — the apply no longer carries its own `-target=` list: it applies the SAVED PLAN
// (`terraform apply ... tfplan`) that the plan step produced. The co-targeting invariant these
// three tests exist to protect is therefore now guaranteed BY CONSTRUCTION — the applied target
// set cannot differ from the planned one, because they are the same artifact — but the old
// assertion (string-match a `terraform apply -target=` command line) no longer has anything to
// match and would pass vacuously if left as `indexOf(...) >= 0` on a missing needle.
//
// This helper re-expresses it so BOTH mutation paths still red:
//   * dropping a resource from the PLAN's -target= list  -> the target assertion fails
//   * making the apply re-plan with its own targets      -> the saved-plan assertion fails
// which is strictly stronger than comparing two command lines that could always drift apart.
function assertPlannedAndAppliedTogether(yml: string, targets: string[]): void {
  const planIdx = yml.indexOf('doppler-read.sh" tf plan -target=');
  const applyIdx = yml.indexOf('doppler-read.sh" tf apply ');
  expect(planIdx).toBeGreaterThanOrEqual(0);
  expect(applyIdx).toBeGreaterThan(planIdx);
  // Bound PRECISELY at the step boundary, not by a fixed char window (#5875's finding:
  // a fixed window spills across the plan -> apply boundary, and the last -target= in a
  // list could then satisfy the wrong assertion). The plan block ends where the apply
  // invocation begins; the apply block ends at the next step.
  const planBlock = yml.slice(planIdx, applyIdx);
  for (const t of targets) {
    expect(planBlock).toContain(`-target=${t}`);
  }
  // The plan must be SAVED, and the apply must consume that saved plan rather than re-planning.
  expect(planBlock).toContain("-out=tfplan");
  const applyRest = yml.slice(applyIdx);
  const applyStepEnd = applyRest.indexOf("\n      - name:");
  const applyBlock = applyStepEnd >= 0 ? applyRest.slice(0, applyStepEnd) : applyRest;
  expect(applyBlock).toContain("tfplan");
  // A re-planning apply would carry its own -target=/-var, which is exactly the divergence
  // (and the TOCTOU) the saved-plan design removes.
  expect(applyBlock).not.toContain("-target=");
  expect(applyBlock).not.toContain("-var=");
}

// #5873 — the seccomp coupling triangle. The container seccomp profile
// (seccomp-bwrap.json) is delivered by terraform_data.docker_seccomp_config,
// a DIFFERENT resource from deploy_pipeline_fix. For a profile-only edit to
// reach prod, three facts must hold together — and terraform-target-parity.test.ts
// does NOT guard them for THIS workflow (docker_seccomp_config is also covered by
// apply-web-platform-infra.yml's union, so dropping it here fails no existing test).
// This closes that gap the same way #5505/#5515 did for deploy_pipeline_fix.
describe("seccomp profile auto-apply coupling (#5873)", () => {
  test("apply-deploy-pipeline-fix.yml co-targets docker_seccomp_config in BOTH plan and apply", () => {
    expect(existsSync(APPLY_DPF_WORKFLOW)).toBe(true);
    const yml = readFileSync(APPLY_DPF_WORKFLOW, "utf8");
    assertPlannedAndAppliedTogether(yml, ["terraform_data.docker_seccomp_config"]);
  });

  test("docker_seccomp_config triggers_replace hashes seccomp-bwrap.json (edit re-fires the apply)", () => {
    expect(existsSync(SERVER_TF)).toBe(true);
    const serverTf = readFileSync(SERVER_TF, "utf8");
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "docker_seccomp_config"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);
    expect(resourceBlock).toContain(
      'sha256(file("${path.module}/seccomp-bwrap.json"))',
    );
  });
});

// #5875 apply-parity — the apparmor twin of the #5873 seccomp coupling. The
// container apparmor profile (apparmor-soleur-bwrap.profile) is delivered by
// terraform_data.apparmor_bwrap_profile, a DIFFERENT resource from
// docker_seccomp_config. Before #5875 it was in deploy_pipeline_fix's depends_on
// (the #5515 describe above) but NOT co-`-target`ed by apply-deploy-pipeline-fix.yml
// nor in its paths filter — so the depends_on edge was inert for THIS workflow and
// an apparmor-only edit did not auto-apply at all. The faithful canary drives real
// bwrap, which exercises BOTH --security-opt seccomp AND --security-opt apparmor, so
// an apparmor regression must reach prod on the same auto-apply path as seccomp.
describe("apparmor profile auto-apply parity (#5875)", () => {
  test("apply-deploy-pipeline-fix.yml co-targets apparmor_bwrap_profile in BOTH plan and apply", () => {
    expect(existsSync(APPLY_DPF_WORKFLOW)).toBe(true);
    const yml = readFileSync(APPLY_DPF_WORKFLOW, "utf8");
    // The precise bounding this test introduced now lives in the shared helper, which
    // every co-target assertion uses.
    assertPlannedAndAppliedTogether(yml, ["terraform_data.apparmor_bwrap_profile"]);
  });

  test("apparmor_bwrap_profile triggers_replace hashes apparmor-soleur-bwrap.profile (edit re-fires the apply)", () => {
    expect(existsSync(SERVER_TF)).toBe(true);
    const serverTf = readFileSync(SERVER_TF, "utf8");
    const resourceStart = serverTf.indexOf(
      'resource "terraform_data" "apparmor_bwrap_profile"',
    );
    expect(resourceStart).toBeGreaterThanOrEqual(0);
    const TOP_LEVEL_BLOCK_RE =
      /\n(resource|data|module|output|locals|variable|provider|terraform)\b/;
    const tail = serverTf.slice(resourceStart + 1);
    const tailMatch = tail.match(TOP_LEVEL_BLOCK_RE);
    const resourceBlock =
      tailMatch && tailMatch.index !== undefined
        ? serverTf.slice(resourceStart, resourceStart + 1 + tailMatch.index)
        : serverTf.slice(resourceStart);
    expect(resourceBlock).toContain(
      'sha256(file("${path.module}/apparmor-soleur-bwrap.profile"))',
    );
  });
});

// #5875 item 4 — "applied ≠ loaded" loaded-verification guard. A seccomp/apparmor
// profile edit auto-applies to the HOST (docker_seccomp_config / apparmor_bwrap_profile
// SSH provisioners write /etc/docker/seccomp-profiles/…), but the RUNNING container
// only loads a new --security-opt at `docker run`. The concurrent web-platform-release
// deploy is unordered on the same merge (different concurrency groups), so the fix
// deploy can run the STALE profile and go green while every tenant stays broken. This
// guard pins that apply-deploy-pipeline-fix.yml itself performs a SEQUENCED redeploy
// AFTER the terraform apply and asserts the running container's loaded profile hash
// equals the committed one, fail-loud. Without the ordering + assert, a #5874-style
// RECOVERY fix could "apply" without ever loading.
describe("profile→redeploy loaded-verification guard (#5875 item 4)", () => {
  let yml: string;

  beforeAll(() => {
    expect(existsSync(APPLY_DPF_WORKFLOW)).toBe(true);
    yml = readFileSync(APPLY_DPF_WORKFLOW, "utf8");
  });

  test("a redeploy step is ordered AFTER the terraform apply step", () => {
    // The durable apply step (`- name: Terraform apply`) must precede the
    // redeploy step. Index comparison on the step-name markers proves ordering;
    // GitHub Actions runs steps top-to-bottom within a job.
    const applyStepIdx = yml.indexOf("- name: Terraform apply");
    const redeployStepIdx = yml.indexOf(
      "- name: Redeploy to load applied profile",
    );
    expect(applyStepIdx).toBeGreaterThanOrEqual(0);
    expect(redeployStepIdx).toBeGreaterThanOrEqual(0);
    expect(redeployStepIdx).toBeGreaterThan(applyStepIdx);
  });

  test("redeploy step POSTs /hooks/deploy to trigger the profile-loading swap", () => {
    const redeployStepIdx = yml.indexOf(
      "- name: Redeploy to load applied profile",
    );
    expect(redeployStepIdx).toBeGreaterThanOrEqual(0);
    // Bound to this step (up to the next `- name:` step or end of job).
    const rest = yml.slice(redeployStepIdx + 1);
    const nextStep = rest.indexOf("\n      - name:");
    const stepBlock =
      nextStep >= 0 ? yml.slice(redeployStepIdx, redeployStepIdx + 1 + nextStep) : yml.slice(redeployStepIdx);
    expect(stepBlock).toContain("/hooks/deploy");
  });

  test("redeploy step asserts loaded==committed seccomp profile hash, fail-loud (::error:: + exit 1)", () => {
    const redeployStepIdx = yml.indexOf(
      "- name: Redeploy to load applied profile",
    );
    expect(redeployStepIdx).toBeGreaterThanOrEqual(0);
    const rest = yml.slice(redeployStepIdx + 1);
    const nextStep = rest.indexOf("\n      - name:");
    const stepBlock =
      nextStep >= 0 ? yml.slice(redeployStepIdx, redeployStepIdx + 1 + nextStep) : yml.slice(redeployStepIdx);
    // Committed hash: raw sha256 of the in-repo profile. #5960 reads the LOADED
    // profile live from the running container via cat-deploy-state.sh's
    // seccomp_profile_loaded_matches_host (reload leg) + seccomp_profile_host_sha256
    // (raw delivery leg) — NOT the ephemeral recorded seccomp_profile_sha256, which
    // is now an inert diagnostic (reboot-cleared, latch-blind). Assert the two
    // load-bearing discriminators so this gate tracks the real contract, not a
    // coincidental comment match.
    expect(stepBlock).toMatch(/sha256sum\s+.*seccomp-bwrap\.json/);
    expect(stepBlock).toContain("seccomp_profile_loaded_matches_host");
    expect(stepBlock).toContain("seccomp_profile_host_sha256");
    // Fail-loud on a loaded≠committed mismatch (the whole point of item 4).
    expect(stepBlock).toContain("::error::");
    expect(stepBlock).toMatch(/\bexit 1\b/);
  });

  test("redeploy step is gated on the apply succeeding (if: success())", () => {
    const redeployStepIdx = yml.indexOf(
      "- name: Redeploy to load applied profile",
    );
    expect(redeployStepIdx).toBeGreaterThanOrEqual(0);
    const rest = yml.slice(redeployStepIdx + 1);
    const nextStep = rest.indexOf("\n      - name:");
    const stepBlock =
      nextStep >= 0 ? yml.slice(redeployStepIdx, redeployStepIdx + 1 + nextStep) : yml.slice(redeployStepIdx);
    // SHAPE-TOLERANT, because the condition is no longer a bare inline `if: success()`.
    // #7104 PR-B added a verdict gate alongside it, which makes the condition a folded
    // block scalar (`if: >-`) — so a regex anchored on `if:` immediately followed by
    // `success()` fails on a change that STRENGTHENED the very property it guards.
    //
    // Both halves are asserted rather than one loose match: `success()` must still be
    // there (this test's original subject), and the verdict gate must be too. The reason
    // the second clause matters is that `success()` alone is NOT sufficient — the gate's
    // 404 first-bootstrap escape hatch exits 0 having adjudicated nothing, which re-armed
    // this step (a container swap) behind a verification that never happened.
    expect(stepBlock).toMatch(/if:[\s>|-]*success\(\)/);
    expect(stepBlock).toMatch(
      /steps\.infra_config_gate\.outputs\.verdict\s*==\s*'verified'/,
    );
    expect(stepBlock).toMatch(
      /steps\.infra_config_gate_pass2\.outputs\.verdict\s*==\s*'verified'/,
    );
  });
});
