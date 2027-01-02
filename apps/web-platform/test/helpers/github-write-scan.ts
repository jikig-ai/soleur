// The scanner behind the census of GitHub WRITES (#14893 Phase 3, test/census-github-writes.test.ts). Threat model:
// accidental regression (an ordinary write added without listing it in the census). It reads one source file's syntax
// tree and returns one entry per write, in these spellings:
//
//   1. a route string `"<POST|PUT|PATCH|DELETE> /path"` (`octokit.request("PUT /repos/...")`, also through a variable);
//   2. a call of `githubApiPost` or `githubApiDelete` (an `as` import or `api["githubApiPost"]` is followed), with its method and path shape;
//   3. `octokit.rest.<group>.<verb>` where the verb does not read; any other use of `rest` of a client is a row of its own (`stray`);
//   4. a `method` property, also assigned later, with a write verb — or, on a `/fetch/i` call or `new Request(...)`, an unreadable value —
//      unless the call it belongs to goes to our own server (browser code only, excluding `server/` and `app/api/`: a first argument that starts with `/`);
//   5. `.request(x)` and `.graphql(x)` where `x` is not a string the scan can read, plus destructured or bare `graphql(...)`;
//   6. a string with a GraphQL `mutation`;
//   7. the `gh` program (bare `gh`, a `/.../gh` path, flags before the subcommand, or in an argv array), started by a call whose name has `exec` or `spawn` in it.
//
// `a["b"]` reads like `a.b`. A reference to the two functions that is neither an import, a call nor the definition is a row too (`stray`).
// Named residuals: a verb or a name built from parts (`"PO" + "ST"`, `api["github" + "ApiPost"]`); destructured `.request` (`const { request } = o; request(r)`,
// because server routes destructure NextRequest as `request`); a non-`fetch` wrapper with an unreadable `method` (`send(u, { method: V })`);
// a client that is handed on under another name (`const g = octokit.rest.pulls` is seen, `f(octokit)` is seen where `f` writes); a path in a `<dynamic>` row that changes;
// a `method` from a variable in an object that is made before the call (`const i = { method }; fetch(u, i)`);
// what a script or another program does once it is started; and a write by an agent's own shell, which is the credential broker's and
// the Bash gate's business.
import ts from "typescript";
import { parseSource } from "../approval/source-scan";

const WRITE_VERB = /^(POST|PUT|PATCH|DELETE)$/i;
const WRITE_ROUTE = /^(POST|PUT|PATCH|DELETE) \//i;
const READ_ROUTE = /^(GET|HEAD) /i;
const READS = /^(get|list|check|compare|download)/;
const WRITERS = ["githubApiPost", "githubApiDelete"];

/** A string's shape: every `${...}` is `{}`; null when it is not a string literal or a template. */
function shape(n: ts.Node | undefined): string | null {
  if (n === undefined) return null;
  if (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) return n.text;
  if (ts.isTemplateExpression(n)) return n.head.text + n.templateSpans.map((s) => `{}${s.literal.text}`).join("");
  return null;
}

/** The call an object literal is an argument of (or the constructor call), else undefined. */
function callOf(object: ts.Node): ts.CallExpression | ts.NewExpression | undefined {
  let p = object.parent;
  while (p !== undefined && (ts.isParenthesizedExpression(p) || ts.isAsExpression(p) || ts.isSatisfiesExpression(p))) p = p.parent;
  return p !== undefined && (ts.isCallExpression(p) || ts.isNewExpression(p)) ? p : undefined;
}

/** The name of `a.b` or `a["b"]`, or of a property in an object, else null. */
const memberName = (n: ts.Node | undefined): string | null =>
  n === undefined ? null : ts.isPropertyAccessExpression(n) ? n.name.text : ts.isElementAccessExpression(n) ? shape(n.argumentExpression) : null;
const isMember = (n: ts.Node): n is ts.PropertyAccessExpression | ts.ElementAccessExpression => ts.isPropertyAccessExpression(n) || ts.isElementAccessExpression(n);
const propertyName = (n: ts.Node | undefined): string | null =>
  n === undefined ? null : ts.isIdentifier(n) || ts.isStringLiteral(n) ? n.text : ts.isComputedPropertyName(n) ? shape(n.expression) : null;

/** A GraphQL document that changes something: the word begins an operation, after a comment or a fragment too. */
const MUTATION = /(^|[\n}])\s*mutation\b\s*\w*\s*[({@]/;
const GH_BIN = /(^|\/)gh$/;
const GH_SUBCMD = new Set(["api", "pr", "issue", "workflow", "release", "repo", "label", "run", "secret", "variable", "ruleset", "cache"]);

/** Linear-time check for `gh` (bare, full path, or shell command with optional flags before a subcommand). */
function isGhToken(s: string | null): boolean {
  if (s === null) return false;
  if (GH_BIN.test(s)) return true;
  const tokens = s.split(/[\s;&|(]+/);
  for (let i = 0; i < tokens.length; i++) {
    if (!GH_BIN.test(tokens[i] ?? "")) continue;
    for (let j = i + 1; j < tokens.length; j++) {
      const t = tokens[j] ?? "";
      if (t.startsWith("-")) {
        if (!t.includes("=") && j + 1 < tokens.length && !tokens[j + 1]!.startsWith("-") && !GH_SUBCMD.has(tokens[j + 1]!)) j++;
        continue;
      }
      if (GH_SUBCMD.has(t)) return true;
      break;
    }
  }
  return false;
}

export interface GithubWrite {
  /** `<verb> <target>`; a route of the usual form is shortened to what follows `/repos/<owner>/<repo>/`. */
  what: string;
  /** For a route string: the source text of the `owner` it is called with, or null when the call does not show it. */
  owner?: string | null;
}

/** The `owner` of `request("<route>", { owner, ... })`, as source text. */
function ownerOf(route: ts.Node, sf: ts.SourceFile): string | null {
  const call = route.parent;
  if (!ts.isCallExpression(call) || call.arguments[0] !== route) return null;
  const options = call.arguments[1];
  if (options === undefined || !ts.isObjectLiteralExpression(options)) return null;
  const owner = options.properties.find((p) => p.name?.getText(sf) === "owner");
  if (owner === undefined) return null;
  return ts.isPropertyAssignment(owner) ? owner.initializer.getText(sf) : boundOwners(sf);
}

/** Where a file's variables called `owner` get their value, for a call that passes `owner` by its name alone: every source, once. */
function boundOwners(sf: ts.SourceFile): string {
  const sources = new Set<string>();
  const visit = (n: ts.Node): void => {
    if (ts.isVariableDeclaration(n) && n.name.getText(sf) === "owner") sources.add(n.initializer?.getText(sf) ?? "<unset>");
    if (ts.isBindingElement(n) && n.name.getText(sf) === "owner") {
      const holder = n.parent.parent;
      sources.add(ts.isVariableDeclaration(holder) ? (holder.initializer?.getText(sf) ?? "<unset>") : "<parameter>");
    }
    if (ts.isParameter(n) && n.name.getText(sf) === "owner") sources.add("<parameter>");
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return [...sources].sort().join(" | ");
}

/** Which of `names` a file uses in code: as an identifier, `a["name"]`, destructuring, or string-named import. */
export function identifiersIn(src: string, file: string, names: readonly string[]): string[] {
  const left = names.filter((n) => src.includes(n));
  if (left.length === 0) return [];
  const seen = new Set<string>();
  const visit = (n: ts.Node): void => {
    const text = ts.isIdentifier(n)
      ? n.text
      : ts.isElementAccessExpression(n)
        ? shape(n.argumentExpression)
        : ts.isBindingElement(n)
          ? propertyName(n.propertyName ?? n.name)
          : ts.isImportSpecifier(n)
            ? propertyName(n.propertyName ?? n.name)
            : null;
    if (text !== null && left.includes(text)) seen.add(text);
    ts.forEachChild(n, visit);
  };
  visit(parseSource(src, file));
  return left.filter((n) => seen.has(n));
}

/** Every GitHub write of one file, in source order. */
export function githubWrites(src: string, file: string): GithubWrite[] {
  // The tree below decides; a file with none of these words has no write in any of these spellings.
  if (!/POST|PUT|PATCH|DELETE|githubApi|\brest\b|\brequest\b|graphql|mutation|method|\bgh\b/i.test(src)) return [];
  const sf = parseSource(src, file);
  const out: GithubWrite[] = [];
  const add = (verb: string, target: string) => out.push({ what: `${verb} ${target.replace(/^(\{\})?\/repos\/\{\w*\}\/\{\w*\}\//, "")}` });
  const browser = !/(^|\/)(server|app\/api)\//.test(file.replaceAll("\\", "/"));
  const names = new Map(WRITERS.map((w) => [w, w]));
  sf.forEachChild((n) => {
    if (!ts.isImportDeclaration(n) || !n.importClause?.namedBindings || !ts.isNamedImports(n.importClause.namedBindings)) return;
    for (const el of n.importClause.namedBindings.elements) {
      const original = (el.propertyName ?? el.name).text;
      if (WRITERS.includes(original)) names.set(el.name.text, original);
    }
  });

  const recordWriter = (callee: ts.Node, key: string): void => {
    if (ts.isCallExpression(callee.parent) && callee.parent.expression === callee) {
      const [, path, , method] = callee.parent.arguments;
      const verb = names.get(key) === "githubApiDelete" ? "DELETE" : method === undefined ? "POST" : (shape(method) ?? "<dynamic>");
      add(verb, shape(path) ?? "<dynamic>");
    } else {
      out.push({ what: `stray ${key}` });
    }
  };

  const visit = (n: ts.Node): void => {
    const text = shape(n);
    if (text !== null && !ts.isLiteralTypeNode(n.parent)) {
      if (WRITE_ROUTE.test(text)) {
        const [verb, ...path] = text.split(" ");
        add(verb as string, path.join(" "));
        (out.at(-1) as GithubWrite).owner = ownerOf(n, sf);
      } else if (MUTATION.test(text)) out.push({ what: "graphql mutation" });
    }
    if (ts.isIdentifier(n) && names.has(n.text)) {
      const p = n.parent;
      const callee = ts.isPropertyAccessExpression(p) && p.name === n ? p : n;
      if (ts.isCallExpression(callee.parent) && callee.parent.expression === callee) {
        recordWriter(callee, n.text);
      } else if (!ts.isImportSpecifier(p) && !(ts.isFunctionDeclaration(p) && p.name === n)) {
        out.push({ what: `stray ${n.text}` });
      }
    }
    if (ts.isElementAccessExpression(n)) {
      const key = shape(n.argumentExpression);
      if (key !== null && names.has(key)) recordWriter(n, key);
    }
    if (isMember(n) && memberName(n) === "rest") {
      const group = n.parent;
      const verb = group.parent;
      if (isMember(group) && group.expression === n && isMember(verb) && verb.expression === group) {
        if (!READS.test(memberName(verb) ?? "")) out.push({ what: `rest ${memberName(group) ?? "<dynamic>"}.${memberName(verb) ?? "<dynamic>"}` });
      } else out.push({ what: "stray rest" });
    }
    // `const { rest } = client`, `({ rest }) => ...`; `...rest` is the other meaning of the word.
    if (ts.isBindingElement(n) && n.dotDotDotToken === undefined) {
      const prop = propertyName(n.propertyName ?? n.name);
      if (prop === "rest") out.push({ what: "stray rest" });
      else if (prop === "graphql") out.push({ what: "stray graphql" });
    }
    if (ts.isBinaryExpression(n) && n.operatorToken.kind === ts.SyntaxKind.EqualsToken && memberName(n.left) === "method") {
      const verb = shape(n.right);
      if (verb === null || WRITE_VERB.test(verb)) add(verb ?? "<dynamic>", "<assigned>");
    }
    if ((ts.isPropertyAssignment(n) || ts.isShorthandPropertyAssignment(n)) && propertyName(n.name) === "method") {
      const call = callOf(n.parent);
      const target = shape(call?.arguments?.[0]);
      const verb = ts.isPropertyAssignment(n) ? shape(n.initializer) : null;
      const write = verb === null ? call !== undefined && (/fetch/i.test(call.expression.getText(sf)) || ts.isNewExpression(call)) : WRITE_VERB.test(verb);
      if (write && !(browser && target?.startsWith("/"))) add(verb ?? "<dynamic>", target ?? "<dynamic>");
    }
    if (ts.isCallExpression(n) && memberName(n.expression) === "request") {
      const route = shape(n.arguments[0]);
      if (route === null) out.push({ what: "request <dynamic>" });
      else if (!WRITE_ROUTE.test(route) && !READ_ROUTE.test(route)) out.push({ what: `request ${route}` });
    }
    if (
      ts.isCallExpression(n) &&
      (memberName(n.expression) === "graphql" || (ts.isIdentifier(n.expression) && n.expression.text === "graphql")) &&
      shape(n.arguments[0]) === null
    ) {
      out.push({ what: "graphql <dynamic>" });
    }
    if (ts.isCallExpression(n) && /exec|spawn/i.test(memberName(n.expression) ?? n.expression.getText(sf))) {
      const argv = n.arguments[1];
      const inArgv = argv !== undefined && ts.isArrayLiteralExpression(argv) && argv.elements.some((el) => isGhToken(shape(el)));
      if (isGhToken(shape(n.arguments[0])) || inArgv) out.push({ what: "program gh" });
    }
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return out;
}
