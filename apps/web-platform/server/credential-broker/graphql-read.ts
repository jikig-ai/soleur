/**
 * The GraphQL read check of the credential broker (#14892 PR 4; ADR-325; CLO part 3). `rewriteGraphqlRead` reads a client's
 * request with the field table (`graphql-fields.ts`) and writes a new one, or refuses it. The client's bytes never go on.
 *
 * What differs from the client's query is a closed list, which the CLO confirmed on 2026-12-29. Anything more goes back to them.
 * - `repository` gets `followRenames: false`, and its checked owner and name as literals.
 * - `id` of an own issue or pull request becomes its `url`, under the same response name.
 * - `node(id:)` becomes `resource(url:)`. gh got the address in place of the id, so it sends that back.
 * - `isRequired(pullRequestId:)` becomes `isRequired(pullRequestNumber:)`, with the number of the `node` it is under.
 * - Three fields are left out: `autoMergeRequest.authorEmail`, `subIssues.totalCount` and the whole of `subIssuesSummary`. GitHub
 *   counts private items in the last two.
 * - Fragments are written where they are used. Unused variables and `operationName` are dropped.
 *
 * Pure and synchronous. A refusal is one subreason: no text of the query, a name, an address or a parser error leaves this module.
 */
import { Kind, OperationTypeNode, parse, print } from "graphql/language";
import type { ArgumentNode, ConstValueNode, FieldNode, FragmentDefinitionNode, NameNode, OperationDefinitionNode, SelectionNode, SelectionSetNode, TypeNode, ValueNode } from "graphql/language";

import { GITHUB_HOST, OWNER_NAME, REPO_NAME } from "./egress-policy";
import { GRAPHQL_KINDS, PLAIN_ARGUMENTS, ROOT_KIND, SCHEMA_TYPES, SEARCH_TYPE, type GraphqlKind } from "./graphql-fields";
import { isPlainObject, onAllowlist } from "./request-checks";
import type { GraphqlSubreason } from "./vend-audit-keys";

export type GraphqlRead = { ok: true; body: Uint8Array } | { ok: false; subreason: GraphqlSubreason };

export const GRAPHQL_MAX_BODY_BYTES = 16 * 1024;
export const GRAPHQL_MAX_TOKENS = 1000;
/** Selection sets inside each other, those of fragments included; and lists and objects inside each other in a variable. */
export const GRAPHQL_MAX_DEPTH = 24;
/** Fields and fragments, each counted every time a fragment writes it. Today the output limit is reached first. */
export const GRAPHQL_MAX_SELECTIONS = 2000;
/** The new body. Its selections are counted before they are written, and the whole of it is measured at the end. */
export const GRAPHQL_MAX_OUTPUT_BYTES = 64 * 1024;
export const GRAPHQL_MAX_PAGE = 100;

class Refused extends Error {
  constructor(readonly subreason: GraphqlSubreason) {
    super(subreason);
  }
}
const refuse = (subreason: GraphqlSubreason): never => {
  throw new Refused(subreason);
};

/** Runs a step that fails only on the client's text: no UTF-8, no JSON, no GraphQL, or nested too deep to read. */
function clientText<T>(step: () => T): T {
  try {
    return step();
  } catch {
    return refuse("graphql-form");
  }
}
/** Whether lists and objects are more than `levels` deep in a value. */
const deeperThan = (levels: number, value: unknown): boolean => typeof value === "object" && value !== null && (levels === 0 || Object.values(value).some((inner) => deeperThan(levels - 1, inner)));

/** Checked before any change of case: U+212A lower-cases to "k" (CTO ruling 2). */
const REPOSITORY = new RegExp(`^${OWNER_NAME}/${REPO_NAME}$`);
const ITEM_PATH = new RegExp(`^(${OWNER_NAME}/${REPO_NAME})/(issues|pull)/([1-9][0-9]{0,9})$`);
const SITE = `https://${GITHUB_HOST}/`;

const nameNode = (value: string): NameNode => ({ kind: Kind.NAME, value });
const stringNode = (value: string): ConstValueNode => ({ kind: Kind.STRING, value });
const argumentNode = (name: string, value: ValueNode): ArgumentNode => ({ kind: Kind.ARGUMENT, name: nameNode(name), value });

/** The checked address of an own issue or pull request. */
interface Item {
  url: string;
  pull: string | null;
}

/** One request on its way through the table. */
class Walk {
  readonly used = new Set<string>();
  /** The query asks for project cards. Decided last, so that any other refusal is the one the agent sees. */
  projects = false;
  private selections = 0;
  private size = 0;

  constructor(
    private readonly repositories: readonly string[],
    private readonly fragments: ReadonlyMap<string, FragmentDefinitionNode>,
    private readonly variables: Record<string, unknown>,
    private readonly defaults: ReadonlyMap<string, ConstValueNode | undefined>,
  ) {}

  /**
   * Counts text before it is written. The fixed numbers stand for the indents, brackets and quotes that `print` and JSON put around
   * a name. A character of a string takes at most 7 bytes, as `\u0001` does inside JSON.
   */
  charge(bytes: number): void {
    this.size += bytes;
    if (this.size > GRAPHQL_MAX_OUTPUT_BYTES) refuse("graphql-form");
  }

  selectionSet(set: SelectionSetNode, kind: GraphqlKind, depth: number, item: Item | null): SelectionSetNode {
    if (depth > GRAPHQL_MAX_DEPTH) refuse("graphql-form");
    const selections: SelectionNode[] = [];
    for (const selection of set.selections) {
      if (++this.selections > GRAPHQL_MAX_SELECTIONS || (selection.directives?.length ?? 0) > 0) refuse("graphql-form");
      const written = selection.kind === Kind.FIELD ? this.field(selection, kind, depth, item) : this.fragment(selection, kind, depth, item);
      if (written !== null) selections.push(written);
    }
    // Only a field of the closed list was left out here, and nothing may take its place.
    if (selections.length === 0) refuse("graphql-field");
    return { kind: Kind.SELECTION_SET, selections };
  }

  private fragment(node: Exclude<SelectionNode, FieldNode>, kind: GraphqlKind, depth: number, item: Item | null): SelectionNode {
    const fragment = node.kind === Kind.INLINE_FRAGMENT ? node : (this.fragments.get(node.name.value) ?? refuse("graphql-form"));
    if ((fragment.directives?.length ?? 0) > 0) refuse("graphql-form");
    const condition = fragment.typeCondition?.name.value;
    // Read in the kind the condition leads to from here, never in the fragment's own type: a linked item stays a linked item.
    const inner = condition === undefined ? kind : GRAPHQL_KINDS.get(kind.conditions.get(condition) ?? "");
    if (inner === undefined) return refuse(kind.linked ? "graphql-repository" : "graphql-field");
    this.charge(4 * depth + (condition?.length ?? 0) + 24);
    return {
      kind: Kind.INLINE_FRAGMENT,
      ...(condition === undefined ? {} : { typeCondition: { kind: Kind.NAMED_TYPE, name: nameNode(condition) } }),
      selectionSet: this.selectionSet(fragment.selectionSet, inner, depth + 1, item),
    };
  }

  /** The field as it is sent, or null when it is left out. */
  private field(node: FieldNode, kind: GraphqlKind, depth: number, item: Item | null): FieldNode | null {
    const name = node.name.value;
    const entry = kind.fields.get(name);
    if (entry === undefined) return refuse(kind.linked ? "graphql-repository" : "graphql-field");
    const sent = new Map<string, ValueNode>();
    for (const argument of node.arguments ?? []) {
      // Here, so that those of a field that is left out count as well.
      this.charge(4 * depth + argument.name.value.length + 8);
      if (sent.has(argument.name.value)) refuse("graphql-form");
      sent.set(argument.name.value, argument.value);
    }
    const alias = node.alias?.value;
    this.charge(4 * depth + (alias?.length ?? 0) + name.length + 32);
    const write = (as: string, args: ArgumentNode[], below: Item | null = item): FieldNode => {
      // A field needs a selection exactly when the table lets it lead on.
      if ((entry.to === undefined) !== (node.selectionSet === undefined)) refuse("graphql-field");
      const responseName = alias ?? (as === name ? undefined : name);
      const to = entry.to === undefined ? undefined : GRAPHQL_KINDS.get(entry.to);
      return {
        kind: Kind.FIELD,
        name: nameNode(as),
        ...(responseName === undefined ? {} : { alias: nameNode(responseName) }),
        arguments: args,
        ...(to && node.selectionSet ? { selectionSet: this.selectionSet(node.selectionSet, to, depth + 1, below) } : {}),
      };
    };
    /** The value of the only argument the field may have. */
    const only = (argument: string): unknown => (sent.size === 1 ? this.resolve(sent.get(argument)) : refuse("graphql-field"));

    switch (entry.rule) {
      case undefined:
        return write(name, this.plainArguments(sent));
      case "repository": {
        const owner = this.resolve(sent.get("owner"));
        const repo = this.resolve(sent.get("name"));
        if (sent.size !== 2 || typeof owner !== "string" || typeof repo !== "string") return refuse("graphql-field");
        this.ownRepository(`${owner}/${repo}`);
        this.charge(8 * depth + owner.length + repo.length + 64);
        return write(name, [argumentNode("owner", stringNode(owner)), argumentNode("name", stringNode(repo)), argumentNode("followRenames", { kind: Kind.BOOLEAN, value: false })]);
      }
      case "node": {
        const own = this.item(only("id"));
        this.charge(4 * depth + own.url.length + 32);
        return write("resource", [argumentNode("url", stringNode(own.url))], own);
      }
      case "type": {
        const type = only("name");
        if (type === SEARCH_TYPE) return refuse("graphql-search");
        if (typeof type !== "string" || !SCHEMA_TYPES.has(type)) return refuse("graphql-field");
        this.charge(4 * depth + type.length + 16);
        return write(name, [argumentNode("name", stringNode(type))]);
      }
      case "address":
        return sent.size === 0 ? write("url", []) : refuse("graphql-field");
      case "required": {
        const own = this.item(only("pullRequestId"));
        if (item === null || item.pull === null || own.url !== item.url) return refuse("graphql-field");
        this.charge(4 * depth + 40);
        return write(name, [argumentNode("pullRequestNumber", { kind: Kind.INT, value: item.pull })]);
      }
      case "drop":
        return null;
      case "projects":
        this.projects = true;
        // Never sent: the whole request is refused. It keeps the selection set from looking empty.
        return { kind: Kind.FIELD, name: nameNode(name) };
      case "search":
        return refuse("graphql-search");
      default:
        entry.rule satisfies never;
        return refuse("graphql-field");
    }
  }

  private plainArguments(sent: ReadonlyMap<string, ValueNode>): ArgumentNode[] {
    return [...sent].map(([name, value]) => {
      if (!PLAIN_ARGUMENTS.has(name)) return refuse("graphql-field");
      if (name === "first" || name === "last") {
        const count = this.resolve(value);
        if (typeof count !== "number" || !Number.isInteger(count) || count < 1 || count > GRAPHQL_MAX_PAGE) refuse("graphql-form");
      }
      return argumentNode(name, this.copy(value));
    });
  }

  /** What GitHub would read: a literal, or a variable's value, or its default when it was sent without one. */
  private resolve(node: ValueNode | undefined): unknown {
    let value = node;
    if (value?.kind === Kind.VARIABLE) {
      const name = value.name.value;
      if (!this.defaults.has(name)) return refuse("graphql-form");
      if (Object.hasOwn(this.variables, name)) return this.variables[name];
      value = this.defaults.get(name);
    }
    if (value?.kind === Kind.STRING) return value.value;
    // Not every whole number: the text of one with an exponent is a float to GraphQL.
    return value?.kind === Kind.INT ? Number(value.value) : undefined;
  }

  /** A new node with the same value. Only here does a variable count as used. */
  copy(node: ValueNode): ValueNode {
    this.charge(8);
    switch (node.kind) {
      case Kind.VARIABLE:
        if (!this.defaults.has(node.name.value)) refuse("graphql-form");
        this.used.add(node.name.value);
        this.charge(node.name.value.length);
        return { kind: Kind.VARIABLE, name: nameNode(node.name.value) };
      case Kind.STRING:
        this.charge(7 * node.value.length);
        return stringNode(node.value);
      case Kind.INT:
      case Kind.FLOAT:
      case Kind.ENUM:
        this.charge(node.value.length);
        return { kind: node.kind, value: node.value };
      case Kind.BOOLEAN:
        return { kind: Kind.BOOLEAN, value: node.value };
      case Kind.NULL:
        return { kind: Kind.NULL };
      case Kind.LIST:
        return { kind: Kind.LIST, values: node.values.map((inner) => this.copy(inner)) };
      case Kind.OBJECT:
        return {
          kind: Kind.OBJECT,
          fields: node.fields.map((field) => {
            this.charge(field.name.value.length + 4);
            return { kind: Kind.OBJECT_FIELD, name: nameNode(field.name.value), value: this.copy(field.value) };
          }),
        };
    }
  }

  private ownRepository(fullName: string): void {
    if (!REPOSITORY.test(fullName) || !onAllowlist(fullName.toLowerCase(), this.repositories)) refuse("graphql-repository");
  }

  /** An own issue or pull request by its address, in the client's spelling. A node id is refused: it does not name a repository. */
  private item(id: unknown): Item {
    const match = typeof id === "string" && id.startsWith(SITE) ? ITEM_PATH.exec(id.slice(SITE.length)) : null;
    if (match === null) return refuse("graphql-field");
    const [, repository = "", page = "", number = ""] = match;
    this.ownRepository(repository);
    return { url: `${SITE}${repository}/${page}/${number}`, pull: page === "pull" ? number : null };
  }
}

function copyType(node: TypeNode): TypeNode {
  switch (node.kind) {
    case Kind.NAMED_TYPE:
      return { kind: Kind.NAMED_TYPE, name: nameNode(node.name.value) };
    case Kind.LIST_TYPE:
      return { kind: Kind.LIST_TYPE, type: copyType(node.type) };
    case Kind.NON_NULL_TYPE: {
      const type = copyType(node.type);
      return type.kind === Kind.NON_NULL_TYPE ? type : { kind: Kind.NON_NULL_TYPE, type };
    }
  }
}

/** The JSON around the query: these three keys, and nothing else. A key sent twice has the value JSON gives it, which is sent on. */
function readEnvelope(bytes: Uint8Array): { query: string; variables: Record<string, unknown>; operationName: string | null } {
  if (bytes.length > GRAPHQL_MAX_BODY_BYTES) return refuse("graphql-form");
  // A byte-order mark is kept, and is then no JSON.
  const envelope: unknown = clientText(() => JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)));
  if (!isPlainObject(envelope) || !Object.keys(envelope).every((key) => ["query", "variables", "operationName"].includes(key))) return refuse("graphql-form");
  const { query, variables = null, operationName = null } = envelope;
  if (typeof query !== "string" || (variables !== null && !isPlainObject(variables)) || (operationName !== null && typeof operationName !== "string")) return refuse("graphql-form");
  return { query, variables: variables ?? {}, operationName };
}

function rewrite(bytes: Uint8Array, repositories: readonly string[]): Uint8Array {
  const { query, variables, operationName } = readEnvelope(bytes);
  const document = clientText(() => parse(query, { noLocation: true, maxTokens: GRAPHQL_MAX_TOKENS }));
  const fragments = new Map<string, FragmentDefinitionNode>();
  const operations: OperationDefinitionNode[] = [];
  for (const definition of document.definitions) {
    if (definition.kind === Kind.OPERATION_DEFINITION) operations.push(definition);
    else if (definition.kind === Kind.FRAGMENT_DEFINITION && !fragments.has(definition.name.value)) fragments.set(definition.name.value, definition);
    else refuse("graphql-form");
  }
  const [operation] = operations;
  if (operation === undefined || operations.length !== 1) return refuse("graphql-form");
  if (operation.operation !== OperationTypeNode.QUERY) return refuse("graphql-write");
  if ((operation.directives?.length ?? 0) > 0 || (operationName !== null && operationName !== operation.name?.value)) return refuse("graphql-form");

  const definitions = operation.variableDefinitions ?? [];
  const defaults = new Map(definitions.map((d) => [d.variable.name.value, d.defaultValue]));
  if (defaults.size !== definitions.length || definitions.some((d) => (d.directives?.length ?? 0) > 0)) return refuse("graphql-form");

  const walk = new Walk(repositories, fragments, variables, defaults);
  const root = GRAPHQL_KINDS.get(ROOT_KIND) ?? refuse("graphql-field");
  const selectionSet = walk.selectionSet(operation.selectionSet, root, 1, null);
  if (walk.projects) return refuse("graphql-projects");

  const newQuery = print({
    kind: Kind.OPERATION_DEFINITION,
    operation: OperationTypeNode.QUERY,
    ...(operation.name ? { name: nameNode(operation.name.value) } : {}),
    variableDefinitions: definitions
      .filter((d) => walk.used.has(d.variable.name.value))
      .map((d) => ({
        kind: Kind.VARIABLE_DEFINITION,
        variable: { kind: Kind.VARIABLE, name: nameNode(d.variable.name.value) },
        type: copyType(d.type),
        // safe: the parser refuses a variable inside a default.
        ...(d.defaultValue ? { defaultValue: walk.copy(d.defaultValue) as ConstValueNode } : {}),
      })),
    selectionSet,
  });
  const values = Object.fromEntries(Object.entries(variables).filter(([name]) => walk.used.has(name)));
  if (Object.values(values).some((value) => deeperThan(GRAPHQL_MAX_DEPTH, value))) return refuse("graphql-form");
  const body = new TextEncoder().encode(JSON.stringify({ query: newQuery, ...(Object.keys(values).length > 0 ? { variables: values } : {}) }));
  return body.length > GRAPHQL_MAX_OUTPUT_BYTES ? refuse("graphql-form") : body;
}

/**
 * Checks one GraphQL request and writes the one that may leave with the credential.
 *
 * @param bytes - the whole body as the client sent it
 * @param repositories - the session's repositories, as `owner/repo`
 * @throws a fault of this module: the interceptor refuses it as `internal`, which alerts. It never means a bad query.
 */
export function rewriteGraphqlRead(bytes: Uint8Array, repositories: readonly string[]): GraphqlRead {
  try {
    return { ok: true, body: rewrite(bytes, repositories) };
  } catch (error) {
    if (error instanceof Refused) return { ok: false, subreason: error.subreason };
    throw error;
  }
}
