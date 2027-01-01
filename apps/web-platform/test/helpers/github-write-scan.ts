// The scanner behind the census of GitHub WRITES (#14893 Phase 3, test/census-git-push-sites.test.ts). It reads one source
// file's syntax tree and returns one entry per write, in six spellings:
//
//   1. a route string `"<POST|PUT|PATCH|DELETE> /path"` (`octokit.request("PUT /repos/...")`, also through a variable);
//   2. a call of `githubApiPost` or `githubApiDelete` (an `as` import is followed), with its method and its path's shape;
//   3. `octokit.rest.<group>.<verb>` where the verb does not read;
//   4. a `method` property with a write verb or a value the scan cannot read, unless the call it belongs to goes to our
//      own server (a first argument that starts with `/`);
//   5. `.request(x)` where `x` is not a string the scan can read;
//   6. a string that starts a GraphQL `mutation`.
//
// A reference to the two functions that is neither an import, a call nor the definition is a row of its own (`stray`).
// Named residuals: a verb or a function name built from parts (`"PO" + "ST"`, `api["github" + "ApiPost"]`), and a write by
// an agent's own shell, which is the credential broker's and the Bash gate's business.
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

/** Every GitHub write of one file, in source order. */
export function githubWrites(src: string, file: string): GithubWrite[] {
  // The tree below decides; a file with none of these words has no write in any of the six spellings.
  if (!/POST|PUT|PATCH|DELETE|githubApi|\.rest\b|\.request\b|mutation|method/i.test(src)) return [];
  const sf = parseSource(src, file);
  const out: GithubWrite[] = [];
  const add = (verb: string, target: string) => out.push({ what: `${verb} ${target.replace(/^(\{\})?\/repos\/\{\w*\}\/\{\w*\}\//, "")}` });
  const names = new Map(WRITERS.map((w) => [w, w]));
  sf.forEachChild((n) => {
    if (!ts.isImportDeclaration(n) || !n.importClause?.namedBindings || !ts.isNamedImports(n.importClause.namedBindings)) return;
    for (const el of n.importClause.namedBindings.elements) {
      const original = (el.propertyName ?? el.name).text;
      if (WRITERS.includes(original)) names.set(el.name.text, original);
    }
  });

  const visit = (n: ts.Node): void => {
    const text = shape(n);
    if (text !== null && !ts.isLiteralTypeNode(n.parent)) {
      if (WRITE_ROUTE.test(text)) {
        const [verb, ...path] = text.split(" ");
        add(verb as string, path.join(" "));
        (out.at(-1) as GithubWrite).owner = ownerOf(n, sf);
      } else if (/^\s*mutation\b/.test(text)) out.push({ what: "graphql mutation" });
    }
    if (ts.isIdentifier(n) && names.has(n.text)) {
      const p = n.parent;
      const callee = ts.isPropertyAccessExpression(p) && p.name === n ? p : n;
      if (ts.isCallExpression(callee.parent) && callee.parent.expression === callee) {
        const [, path, , method] = callee.parent.arguments;
        const verb = names.get(n.text) === "githubApiDelete" ? "DELETE" : method === undefined ? "POST" : (shape(method) ?? "<dynamic>");
        add(verb, shape(path) ?? "<dynamic>");
      } else if (!ts.isImportSpecifier(p) && !(ts.isFunctionDeclaration(p) && p.name === n)) {
        out.push({ what: `stray ${n.text}` });
      }
    }
    if (ts.isPropertyAccessExpression(n) && ts.isPropertyAccessExpression(n.expression) && !READS.test(n.name.text)) {
      const group = n.expression;
      if (ts.isPropertyAccessExpression(group.expression) && group.expression.name.text === "rest") out.push({ what: `rest ${group.name.text}.${n.name.text}` });
    }
    if ((ts.isPropertyAssignment(n) || ts.isShorthandPropertyAssignment(n)) && n.name.getText(sf) === "method") {
      const call = callOf(n.parent);
      const target = shape(call?.arguments?.[0]);
      const verb = ts.isPropertyAssignment(n) ? shape(n.initializer) : null;
      const write = verb === null ? call !== undefined && /fetch/i.test(call.expression.getText(sf)) : WRITE_VERB.test(verb);
      if (write && !target?.startsWith("/")) add(verb ?? "<dynamic>", target ?? "<dynamic>");
    }
    if (ts.isCallExpression(n) && ts.isPropertyAccessExpression(n.expression) && n.expression.name.text === "request") {
      const route = shape(n.arguments[0]);
      if (route === null) out.push({ what: "request <dynamic>" });
      else if (!WRITE_ROUTE.test(route) && !READ_ROUTE.test(route)) out.push({ what: `request ${route}` });
    }
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return out;
}
