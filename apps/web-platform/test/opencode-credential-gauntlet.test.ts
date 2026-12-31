// Phase 3 credential gauntlet, CI/unit arm (ADR-349, Guard 2).
// The real-sandbox arm (a live bwrap run of the pinned binary's Bash tool)
// cannot run in this harness — see opencode-adapter-design.md "Gauntlet
// outcome". What runs here is the ADR-272 sentinel-derivation method over
// the two builders: the launcher's lease-env builder (injected set) and
// buildAgentSandboxConfig (denied set, now derived INSIDE the builder from
// the production route table via deriveOpencodeCredentialEnvVars — #14177).
// Every mutation row is a standing synthetic test; positive controls prove
// each arm can see the decoy.
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AGENT_AUTH_ENV_VARS, deriveOpencodeCredentialEnvVars } from "@/server/agent-auth-env-vars";
import { buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeTenantRoots,
} from "@/server/opencode-launcher";
import {
  OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS,
  OPENCODE_PRODUCTION_ROUTES,
  type OpencodeRoute,
} from "@/server/opencode-route-config";
import {
  buildOpencodeSandboxConfig,
  deriveOpencodeDenyReadRoots,
} from "@/server/opencode-conversation-dispatch";
import * as ts from "typescript";
import { sanitizeOpencodeError } from "@/server/opencode-code-adapter";

const DECOY = "decoy-synthetic-not-real-7c1e4f";
let root: string;
let own: string;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "opencode-gauntlet-"));
  own = join(root, "00000000-0000-0000-0000-000000000001");
  mkdirSync(own);
  vi.stubEnv("WORKSPACES_ROOT", root);
  vi.stubEnv("C4_RENDER_STAGING_ROOT", `${root}-c4-staging`);
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
  rmSync(`${root}-c4-staging`, { recursive: true, force: true });
});

const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env",
  egressHosts: ["api.openai.com"], ...over,
});

/** Env keys whose VALUE carries the sentinel — the ADR-272 derivation. */
function injectedSecretNames(env: Record<string, string>): string[] {
  return Object.entries(env).filter(([, v]) => v.includes(DECOY)).map(([k]) => k).sort();
}

/** Denied in every session although no route injects it: a stored GitHub
 *  token can write (#12668). A literal, so dropping it from the config fails. */
const DENIED_NEVER_INJECTED = "GITHUB_TOKEN";

/** Denied opencode names from the DEFAULT sandbox config (derived inside
 *  the builder from the production route table — no opts seam, #14177). */
function deniedOpencodeNames(): string[] {
  const cfg = buildAgentSandboxConfig(own);
  return cfg.credentials.envVars
    .map((e) => e.name)
    .filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n) && n !== DENIED_NEVER_INJECTED)
    .sort();
}

/** The census assertion itself — Guard 2's property, as a reusable check. */
function assertCensusEquality(injected: string[], denied: string[]): void {
  expect(denied.length, "denied census is empty — 0 checked cannot pass").toBeGreaterThan(0);
  expect([...denied].sort()).toEqual([...injected].sort());
}

describe("opencode credential gauntlet — env shape (CI arm, synthetic builder seam)", () => {
  it("production env-shape routes: injected set (sentinel) equals denied set (builder-derived census)", () => {
    const envRoutes = OPENCODE_PRODUCTION_ROUTES.filter((r) => r.credentialShape === "env");
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const injected = [...new Set(envRoutes.flatMap((r) =>
      injectedSecretNames(buildOpencodeEnvironment({ accessToken: DECOY }, r, roots)),
    ))].sort();
    // ANTHROPIC_API_KEY is baseline AGENT_AUTH (already denied); the
    // opencode-derived remainder must match the census exactly.
    const injectedNonBaseline = injected.filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n));
    expect(injected).toContain("ANTHROPIC_API_KEY");
    expect(injected).toContain("OPENROUTER_API_KEY");
    expect(deniedOpencodeNames()).toContain("OPENROUTER_API_KEY");
    assertCensusEquality(injectedNonBaseline, deniedOpencodeNames());
    expect(deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)
      .filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n)).sort())
      .toEqual(deniedOpencodeNames());
  });

  it("positive control: emptying the deny census makes the decoy visible to a tool env", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY }, route(), roots,
    );
    const withDeny = Object.fromEntries(
      Object.entries(env).filter(([k]) => !deniedOpencodeNames().includes(k)),
    );
    expect(injectedSecretNames(withDeny)).toEqual([]);
    const withoutDeny = { ...env }; // deny emptied
    expect(injectedSecretNames(withoutDeny)).toEqual(["OPENAI_API_KEY"]);
  });

  it("row 1: a lease env name absent from the census reddens the equality check", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const rogue = route({ credentialEnvVar: "ROGUE_PROVIDER_KEY" });
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY }, rogue, roots,
    );
    const injected = injectedSecretNames(env);
    expect(() => assertCensusEquality(injected, deniedOpencodeNames())).toThrowError();
  });

  it("row 3: compliant-first-then-second — derivation is set-based, second env name caught", () => {
    const second = route({
      routeId: "fixture-2", providerId: "provider-b", modelId: "provider-b/model-b",
      credentialEnvVar: "PROVIDER_B_API_KEY",
    });
    const routes = [route(), second];
    expect(deriveOpencodeCredentialEnvVars(routes)).toEqual(["OPENAI_API_KEY", "PROVIDER_B_API_KEY"]);
    // The derivation catches the second name; the production census does
    // not contain the synthetic name, so equality against it reddens.
    expect(() => assertCensusEquality(["OPENAI_API_KEY", "PROVIDER_B_API_KEY"], deniedOpencodeNames())).toThrowError();
    assertCensusEquality(
      deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)
        .filter((n) => !(AGENT_AUTH_ENV_VARS as readonly string[]).includes(n)).sort(),
      deniedOpencodeNames(),
    );
  });

  it("harness row 5 (synthetic seam): a non-canonical provider env name is derived by the builder", () => {
    // Updated (#14177): the census is production-derived inside the
    // builder, so a synthetic non-canonical name is derived at the
    // builder seam and proven ABSENT from the production census — the
    // equality check reddens, showing the census is not first-member-only.
    const custom = route({
      providerId: "gauntlet-local", modelId: "gauntlet-local/decoy-model",
      credentialEnvVar: "GAUNTLET_DECOY_KEY", egressHosts: ["127.0.0.1"],
    });
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY }, custom, roots,
    );
    expect(injectedSecretNames(env)).toEqual(["GAUNTLET_DECOY_KEY"]);
    expect(deniedOpencodeNames()).not.toContain("GAUNTLET_DECOY_KEY");
    expect(() => assertCensusEquality(injectedSecretNames(env), deniedOpencodeNames())).toThrowError();
  });

  it("decoy absent from argv, sanitized errors, and every file under the tenant roots", () => {
    createOpencodeTenantRoots(root, "tenant-1");
    const argv = buildOpencodeRunArgs({ model: route().modelId, message: "hi" });
    expect(argv.join(" ")).not.toContain(DECOY);
    const err = sanitizeOpencodeError(Object.assign(new Error(`failed ${DECOY}`), { code: "x" }));
    expect(err.message).not.toContain(DECOY);
    const walk = (dir: string): string[] =>
      readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
        e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]);
    for (const file of walk(root)) {
      expect(readFileSync(file, "utf8"), file).not.toContain(DECOY);
    }
  });
});

describe("opencode credential gauntlet — proxy shape (CI arm)", () => {
  const proxyRoute = route({
    credentialShape: "proxy", proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  });

  it("row 4: proxy route puts only the placeholder in process env — real key never injected", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY }, proxyRoute, roots,
    );
    expect(injectedSecretNames(env)).toEqual([]);
    expect(deriveOpencodeCredentialEnvVars([proxyRoute])).toEqual([]);
    // The test-only proxy tenant-config writer was deleted (#14177): no
    // config file names the secret — and none is written at all today.
    expect(existsSync(join(roots.configDir, "opencode.json"))).toBe(false);
  });

  it("harness row 5 (must-PASS): proxy route with no env key contributes nothing to the census", () => {
    const roots = createOpencodeTenantRoots(root, "tenant-1");
    const env = buildOpencodeEnvironment(
      { accessToken: DECOY }, proxyRoute, roots,
    );
    expect(injectedSecretNames(env)).toEqual([]);
    expect(deriveOpencodeCredentialEnvVars([proxyRoute])).toEqual([]);
  });
});

describe("opencode sandbox deny-read of tenant roots (Phase 4.3)", () => {
  // #14182: the test-only `opencodeDenyReadRoots` opt was DELETED (no prod
  // caller; the query-options seam has no opencode tenant base) — residual
  // recorded in opencode-adapter-design.md. The credential census below is
  // the production-derived deny that remains.
  it("default config denies the builder-derived opencode census (#14177)", () => {
    const cfg = buildAgentSandboxConfig(own);
    const expected = [...new Set([
      ...AGENT_AUTH_ENV_VARS,
      ...deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES),
      DENIED_NEVER_INJECTED,
    ])].sort();
    expect(cfg.credentials.envVars.map((e) => e.name).sort()).toEqual(expected);
  });

  // #14188 Phase 5: deny-read wired at the base-owning dispatch seam.
  it("OpenCode-seam config deny-reads every derived tenant root; sibling denied, own workspace re-bound writable", () => {
    const cfg = buildOpencodeSandboxConfig(own, { tenantBase: root, tenantKey: "tenant-1" });
    const derived = deriveOpencodeDenyReadRoots(root, "tenant-1");
    for (const tenantRoot of derived) {
      expect(cfg.filesystem.denyRead, tenantRoot).toContain(tenantRoot);
    }
    const sibling = deriveOpencodeDenyReadRoots(root, "tenant-2");
    // Sibling tenant root is denied via the constant parent deny root.
    expect(cfg.filesystem.denyRead).toContain(root);
    expect(sibling[0].startsWith(`${root}/`)).toBe(true);
    // The parent deny does not blanket-deny the own workspace: the vendor
    // re-binds `allowWrite` after the tmpfs landing (deny-then-restore).
    expect(cfg.filesystem.allowWrite).toContain(own);
    expect(cfg.filesystem.denyRead).not.toContain(own);
  });

  it("env-shape approved set stays empty (real-sandbox arm recorded blocked, Stage-1 gated) (#14188 Phase 5)", () => {
    // The live bwrap arm remains gated on the Stage-1 sandbox epic and is
    // recorded blocked in the design doc; this row pins only the invariant
    // asserted here: no provider is gauntlet-approved for env shape.
    expect(OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS.size).toBe(0);
  });
});

describe("Guard 1 harness row 5 — direct-adapter census (AST, #14182)", () => {
  // Exact location, not basename anywhere: a same-named file in a subdirectory
  // of server/ is NOT the allowed module (basename exemption survivor, fix2).
  const ALLOWED_PATH = /(^|\/)server\/(opencode-code-adapter|opencode-web-runtime)\.ts$/;

  /**
   * AST census on the TypeScript compiler API: a direct call site is a call,
   * `new`, or tagged-template invocation whose callee resolves to the adapter
   * factory — directly, via an import alias, an identifier/assignment-expression
   * alias, any source-agnostic ObjectBindingPattern destructuring binding
   * (variable, parameter, or nested; CTO T1), a member-assignment alias
   * (`const m = oc.createOpencodeCodeAdapter` or `oc["..."]`, including alias
   * chains), a property-access callee, or a string-literal/template-literal
   * element-access callee, with transparent initializer/callee wrappers
   * (`as`/`satisfies`/`!`/parens/conditional and logical/sequence branches).
   * Comment-proof and multiline-proof by construction (the parser owns both).
   * This is a tripwire with a stated shape envelope, not shape completeness:
   * holder indirection via object properties, array elements, class fields, or
   * `for-of`; destructuring-assignment ObjectLiteralExpression LHS; dynamic
   * computed keys; `.call`/`.apply`/`.bind`; and re-export indirection are named
   * residuals (CTO T2/T2-r); the spawn-time branded-verdict re-check in the
   * adapter path remains the runtime mitigation. Recursive over `.ts` files
   * under server/ in the real-tree row below.
   */
  function findDirectCallSites(files: { path: string; content: string }[]): string[] {
    const FACTORY = "createOpencodeCodeAdapter";
    const hits: string[] = [];
    for (const f of files) {
      if (ALLOWED_PATH.test(f.path.replaceAll("\\", "/"))) continue;
      if (!f.content.includes(FACTORY) && !f.content.includes("opencode-code-adapter")) continue;
      const sf = ts.createSourceFile(f.path, f.content, ts.ScriptTarget.Latest, true);
      const resolved = new Set<string>([FACTORY]);
      const unwrap = (expr: ts.Expression): ts.Expression => {
        let cur = expr;
        for (;;) {
          if (
            ts.isParenthesizedExpression(cur)
            || ts.isAsExpression(cur)
            || ts.isNonNullExpression(cur)
            || ts.isSatisfiesExpression(cur)
            || ts.isTypeAssertionExpression(cur)
          ) {
            cur = cur.expression;
            continue;
          }
          return cur;
        }
      };
      const literalKey = (expr: ts.Expression): string | undefined =>
        ts.isStringLiteral(expr) || ts.isNoSubstitutionTemplateLiteral(expr) ? expr.text : undefined;
      const isFactoryMember = (e: ts.Expression): boolean => {
        if (ts.isPropertyAccessExpression(e)) return e.name.text === FACTORY;
        if (ts.isElementAccessExpression(e)) return literalKey(e.argumentExpression) === FACTORY;
        return false;
      };
      const isBranchOperator = (token: ts.SyntaxKind): boolean =>
        token === ts.SyntaxKind.CommaToken
        || token === ts.SyntaxKind.BarBarToken
        || token === ts.SyntaxKind.AmpersandAmpersandToken
        || token === ts.SyntaxKind.QuestionQuestionToken;
      const isFactoryReference = (expr: ts.Expression): boolean => isFactoryMember(unwrap(expr));
      const aliasSources = (expr: ts.Expression): string[] => {
        const e = unwrap(expr);
        if (ts.isIdentifier(e)) return [e.text];
        if (isFactoryReference(e)) return [FACTORY];
        if (ts.isConditionalExpression(e)) {
          return [...aliasSources(e.whenTrue), ...aliasSources(e.whenFalse)];
        }
        if (ts.isBinaryExpression(e)) {
          if (e.operatorToken.kind === ts.SyntaxKind.EqualsToken) return aliasSources(e.right);
          if (isBranchOperator(e.operatorToken.kind)) {
            return [...aliasSources(e.left), ...aliasSources(e.right)];
          }
        }
        return [];
      };
      // Pass 1: import bindings (`{ createOpencodeCodeAdapter as makeOc }`,
      // plus any import of that name from the adapter module under its own name).
      const visitImports = (node: ts.Node): void => {
        if (ts.isImportDeclaration(node) && node.importClause?.namedBindings && ts.isNamedImports(node.importClause.namedBindings)) {
          for (const el of node.importClause.namedBindings.elements) {
            const imported = el.propertyName?.text ?? el.name.text;
            if (imported === FACTORY) resolved.add(el.name.text);
          }
        }
        ts.forEachChild(node, visitImports);
      };
      visitImports(sf);
      // Pass 2 (CTO T1/T2-r): source-agnostic destructuring of the factory name;
      // any ObjectBindingPattern binding (variable, parameter, or nested) keyed
      // FACTORY resolves its local name.
      const visitDestructure = (node: ts.Node): void => {
        if (ts.isObjectBindingPattern(node)) {
          for (const el of node.elements) {
            const key = el.propertyName
              ? (ts.isIdentifier(el.propertyName) || ts.isStringLiteral(el.propertyName)
                ? el.propertyName.text
                : (ts.isComputedPropertyName(el.propertyName) ? literalKey(el.propertyName.expression) : undefined))
              : (ts.isIdentifier(el.name) ? el.name.text : undefined);
            if (key === FACTORY && ts.isIdentifier(el.name)) resolved.add(el.name.text);
          }
        }
        ts.forEachChild(node, visitDestructure);
      };
      visitDestructure(sf);
      // Pass 3 (fixpoint): identifier/assignment-expression aliases of a resolved
      // name, and member-assignment aliases whose initializer resolves to the
      // factory through PropertyAccess / literal ElementAccess and transparent
      // initializer wrappers (conditional contributes each branch).
      const aliases: [string, string][] = [];
      const visitVars = (node: ts.Node): void => {
        if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name) && node.initializer) {
          for (const source of aliasSources(node.initializer)) aliases.push([node.name.text, source]);
        } else if (
          ts.isBinaryExpression(node)
          && node.operatorToken.kind === ts.SyntaxKind.EqualsToken
          && ts.isIdentifier(node.left)
        ) {
          for (const source of aliasSources(node.right)) aliases.push([node.left.text, source]);
        } else if (ts.isBindingElement(node) || ts.isParameter(node)) {
          if (ts.isIdentifier(node.name) && node.initializer) {
            for (const source of aliasSources(node.initializer)) aliases.push([node.name.text, source]);
          }
        }
        ts.forEachChild(node, visitVars);
      };
      visitVars(sf);
      let grew = true;
      while (grew) {
        grew = false;
        for (const [alias, source] of aliases) {
          if (resolved.has(source) && !resolved.has(alias)) { resolved.add(alias); grew = true; }
        }
      }
      const isFactoryCallee = (expr: ts.Expression): boolean => {
        const e = unwrap(expr);
        if (ts.isIdentifier(e)) return resolved.has(e.text);
        if (isFactoryMember(e)) return true;
        if (ts.isConditionalExpression(e)) {
          return isFactoryCallee(e.whenTrue) || isFactoryCallee(e.whenFalse);
        }
        if (ts.isBinaryExpression(e) && isBranchOperator(e.operatorToken.kind)) {
          return isFactoryCallee(e.left) || isFactoryCallee(e.right);
        }
        return false;
      };
      let found = false;
      const visitCalls = (node: ts.Node): void => {
        if (found) return;
        if ((ts.isCallExpression(node) || ts.isNewExpression(node)) && isFactoryCallee(node.expression)) {
          found = true;
          return;
        }
        if (ts.isTaggedTemplateExpression(node) && isFactoryCallee(node.tag)) {
          found = true;
          return;
        }
        ts.forEachChild(node, visitCalls);
      };
      visitCalls(sf);
      if (found) hits.push(f.path);
    }
    return hits;
  }

  it("must-PASS: a non-canonical compliant route config stays green; planted bypasses redden (multiline/comment/alias/subdir)", () => {
    const compliant = [{
      path: "server/opencode-route-config.ts",
      content: "export const routes = [{ providerId: 'provider-b', modelId: 'provider-b/model-b' }];",
    }];
    expect(findDirectCallSites(compliant)).toEqual([]);
    const canonical = [{
      path: "server/opencode-web-runtime.ts",
      content: "factories.opencode = () => createOpencodeCodeAdapter(transport, auth);",
    }];
    expect(findDirectCallSites(canonical)).toEqual([]);
    const bypass = [{
      path: "server/some-dispatch.ts",
      content: "const a = createOpencodeCodeAdapter(fakeTransport, fakeAuth);",
    }];
    expect(findDirectCallSites(bypass)).toEqual(["server/some-dispatch.ts"]);
    const appBypass = [{
      path: "app/api/dashboard/opencode/route.ts",
      content: "const a = createOpencodeCodeAdapter(fakeTransport, fakeAuth);",
    }];
    expect(findDirectCallSites(appBypass)).toEqual(["app/api/dashboard/opencode/route.ts"]);
    // Multiline call site.
    const multiline = [{
      path: "server/multiline-dispatch.ts",
      content: "const a = createOpencodeCodeAdapter\n  (fakeTransport,\n   fakeAuth);",
    }];
    expect(findDirectCallSites(multiline)).toEqual(["server/multiline-dispatch.ts"]);
    // Comment between callee and `(` — survived the regex census.
    const commented = [{
      path: "server/comment-dispatch.ts",
      content: "const a = createOpencodeCodeAdapter /* sneak */ (fakeTransport, fakeAuth);",
    }];
    expect(findDirectCallSites(commented)).toEqual(["server/comment-dispatch.ts"]);
    // Import-aliased call site.
    const aliased = [{
      path: "server/aliased-dispatch.ts",
      content: "import { createOpencodeCodeAdapter as makeOc } from './opencode-code-adapter'; const a = makeOc(t, a2);",
    }];
    expect(findDirectCallSites(aliased)).toEqual(["server/aliased-dispatch.ts"]);
    // Identifier-assignment alias in a subdirectory — survived the regex census.
    const assignAlias = [{
      path: "server/nested/alias-dispatch.ts",
      content: "import { createOpencodeCodeAdapter } from './opencode-code-adapter'; const make = createOpencodeCodeAdapter; const a = make(t, a2);",
    }];
    expect(findDirectCallSites(assignAlias)).toEqual(["server/nested/alias-dispatch.ts"]);
    // Namespace-import member call — survived the Identifier-only pass (fix2).
    const namespaceMember = [{
      path: "server/namespace-dispatch.ts",
      content: "import * as oc from './opencode-code-adapter'; const a = oc.createOpencodeCodeAdapter(t, a2);",
    }];
    expect(findDirectCallSites(namespaceMember)).toEqual(["server/namespace-dispatch.ts"]);
    // Allowed basename in a subdirectory is not the allowed module (fix2).
    const subdirBasename = [{
      path: "server/zz-probe-base/opencode-code-adapter.ts",
      content: "const a = createOpencodeCodeAdapter(t, a2);",
    }];
    expect(findDirectCallSites(subdirBasename)).toEqual(["server/zz-probe-base/opencode-code-adapter.ts"]);
    expect(findDirectCallSites([])).toEqual([]);
  });

  it("new shapes: destructured/member-assignment/element-access rows redden; unrelated controls stay green", () => {
    const expectHit = (path: string, content: string) => {
      expect(findDirectCallSites([{ path, content }])).toEqual([path]);
    };
    const expectClean = (path: string, content: string) => {
      expect(findDirectCallSites([{ path, content }])).toEqual([]);
    };
    const ns = "import * as oc from './opencode-code-adapter'; ";
    const named = "import { createOpencodeCodeAdapter } from './opencode-code-adapter'; ";
    // Must-RED: destructuring of the factory name (CTO T1/T2-r: source-agnostic,
    // variable/parameter/nested/computed ObjectBindingPattern key match). Renamed
    // bindings exercise the destructuring pass; the shorthand's identifier callee
    // is already covered by the baseline resolved set.
    expectHit("server/destructured-shorthand.ts", `${ns}const { createOpencodeCodeAdapter } = oc; const a = createOpencodeCodeAdapter(t, a2);`);
    expectHit("server/destructured-namespace.ts", `${ns}const { createOpencodeCodeAdapter: makeOc } = oc; const a = makeOc(t, a2);`);
    expectHit("server/destructured-string-key.ts", `${ns}const { "createOpencodeCodeAdapter": makeOc } = oc; const a = makeOc(t, a2);`);
    expectHit("server/destructured-computed-key.ts", `${ns}const { ["createOpencodeCodeAdapter"]: makeOc } = oc; const a = makeOc(t, a2);`);
    expectHit("server/destructured-require.ts", "const { createOpencodeCodeAdapter: makeOc } = require('./opencode-code-adapter'); const a = makeOc(t, a2);");
    expectHit("server/destructured-require-bound.ts", "const oc = require('./opencode-code-adapter'); const { createOpencodeCodeAdapter: makeOc } = oc; const a = makeOc(t, a2);");
    expectHit("server/destructured-any-source.ts", "const alias = oc; const { createOpencodeCodeAdapter: makeOc } = alias; const a = makeOc(t, a2);");
    expectHit("server/destructured-nested.ts", "const { nested: { createOpencodeCodeAdapter: makeOc } } = oc; const a = makeOc(t, a2);");
    expectHit("server/destructured-parameter.ts", "function dispatch({ createOpencodeCodeAdapter: makeOc }) { return makeOc(t, a2); }");
    // Must-RED: assignment-expression aliases, parameter defaults, and transparent
    // initializer wrappers/branches.
    expectHit("server/assignment-expression-alias.ts", `${ns}let m; m = oc.createOpencodeCodeAdapter; const a = m(t, a2);`);
    expectHit("server/chained-assignment-alias.ts", `${ns}let x, y; x = y = oc.createOpencodeCodeAdapter; const a = x(t, a2);`);
    expectHit("server/parameter-default-alias.ts", `${named}function dispatch(m = createOpencodeCodeAdapter) { return m(t, a2); }`);
    expectHit("server/wrapped-as-alias.ts", `${ns}const m = (oc.createOpencodeCodeAdapter as any); const a = m(t, a2);`);
    expectHit("server/wrapped-nonnull-alias.ts", `${ns}const m = oc.createOpencodeCodeAdapter!; const a = m(t, a2);`);
    expectHit("server/wrapped-satisfies-alias.ts", `${ns}const m = (oc.createOpencodeCodeAdapter satisfies Function); const a = m(t, a2);`);
    expectHit("server/wrapped-assertion-alias.ts", `${ns}const m = <any>oc.createOpencodeCodeAdapter; const a = m(t, a2);`);
    expectHit("server/conditional-when-true-alias.ts", `${ns}const m = cond ? oc.createOpencodeCodeAdapter : null; const a = m(t, a2);`);
    expectHit("server/conditional-when-false-alias.ts", `${ns}const m = cond ? null : oc.createOpencodeCodeAdapter; const a = m(t, a2);`);
    expectHit("server/logical-alias.ts", `${ns}const m = cond && oc.createOpencodeCodeAdapter; const a = m(t, a2);`);
    expectHit("server/sequence-alias.ts", `${ns}const m = (noop(), oc.createOpencodeCodeAdapter); const a = m(t, a2);`);
    // Must-RED: member-assignment aliases and chains.
    expectHit("server/member-property-alias.ts", `${ns}const m = oc.createOpencodeCodeAdapter; const a = m(t, a2);`);
    expectHit("server/member-element-alias.ts", `${ns}const m = oc["createOpencodeCodeAdapter"]; const a = m(t, a2);`);
    expectHit("server/chained-member-alias.ts", `${ns}const m = oc.createOpencodeCodeAdapter; const n = m; const a = n(t, a2);`);
    expectHit("server/reversed-chain-member-alias.ts", `${ns}const n = m; const m = oc.createOpencodeCodeAdapter; const a = n(t, a2);`);
    // Must-RED: literal/template element-access callees, new/tagged-template,
    // and wrapped/conditional/logical/sequence callees.
    expectHit("server/element-callee-string.ts", `${ns}const a = oc["createOpencodeCodeAdapter"](t, a2);`);
    expectHit("server/element-callee-template.ts", `${ns}const a = oc[\`createOpencodeCodeAdapter\`](t, a2);`);
    expectHit("server/new-expression-callee.ts", `${named}const a = new createOpencodeCodeAdapter(t, a2);`);
    expectHit("server/tagged-template-callee.ts", `${named}const a = createOpencodeCodeAdapter\`x\`;`);
    expectHit("server/parenthesized-callee.ts", `${named}const a = (createOpencodeCodeAdapter)(t, a2);`);
    expectHit("server/conditional-callee.ts", `${ns}const a = (cond ? oc.createOpencodeCodeAdapter : noop)(t, a2);`);
    expectHit("server/logical-callee.ts", `${ns}const a = (cond && oc.createOpencodeCodeAdapter)(t, a2);`);
    expectHit("server/sequence-callee.ts", `${ns}const a = (noop(), oc.createOpencodeCodeAdapter)(t, a2);`);
    // Must-PASS controls.
    expectClean("server/unrelated-destructure.ts", `${ns}const { other } = oc; other(t, a2);`);
    expectClean("server/unrelated-element.ts", `${ns}const a = oc["other"](t, a2);`);
    expectClean("server/dynamic-element.ts", `${ns}const key = 'createOpencodeCodeAdapter'; const a = oc[key](t, a2);`);
    expectClean("server/unrelated-conditional.ts", "const m = cond ? other : other2; const a = m(t, a2);");
    expectClean("server/destructure-no-call.ts", `${ns}const { createOpencodeCodeAdapter } = oc;`);
  });

  it("real tree: recursive scan finds no direct call site outside the allowed files (all production roots)", () => {
    const webPlatformDir = join(__dirname, "..");
    const files: { path: string; content: string }[] = [];
    const walk = (dir: string) => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (e.isFile() && (e.name.endsWith(".ts") || e.name.endsWith(".tsx"))) {
          files.push({ path: p, content: readFileSync(p, "utf8") });
        }
      }
    };
    for (const root of ["server", "app", "lib", "components", "hooks", "scripts"]) {
      const dir = join(webPlatformDir, root);
      if (existsSync(dir)) walk(dir);
    }
    expect(files.length).toBeGreaterThan(100);
    expect(findDirectCallSites(files)).toEqual([]);
  });
});
