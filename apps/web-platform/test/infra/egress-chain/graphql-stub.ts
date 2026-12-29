/**
 * GitHub's GraphQL API for the session rows (#14892): answers the hook's rewritten query from a small synthetic graph, and lists
 * what is wrong with the query. It checks properties of the request, not its text. Test path only.
 */
import { parse, type DocumentNode, type FieldNode, type SelectionSetNode, type ValueNode } from "graphql";

/** A list that GitHub pages: `first` or `last`, and `after`. A plain array is a list without pages. */
export class Connection {
  constructor(readonly items: readonly unknown[]) {}
}
type Args = Record<string, unknown>;
/** An object of the graph. `__typename` is required; a field that is not there reads as null; a function gets the arguments. */
export type GraphNode = { __typename: string; [field: string]: unknown };
export interface GraphWorld {
  /** The session's own repositories, by `owner/name`. */
  repositories: Record<string, GraphNode>;
  /** Issues and pull requests, by address. */
  byAddress: Record<string, GraphNode>;
}

/** In every GitHub id the stub gives: the hook must keep it out of what it sends for an own item, and gh must never send one back. */
export const NODE_ID = "NODEID_stub";

export function answerGraphql(text: string, world: GraphWorld): { data: Record<string, unknown> | null; problems: string[] } {
  const problems: string[] = [];
  let document: DocumentNode;
  let variables: Args = {};
  try {
    const body = JSON.parse(text) as { query: string; variables?: Args };
    const extra = Object.keys(body).filter((k) => k !== "query" && k !== "variables");
    if (extra.length > 0) problems.push(`the envelope has ${extra.join(",")}`);
    document = parse(body.query);
    variables = body.variables ?? {};
  } catch {
    return { data: null, problems: ["the body is not a query"] };
  }
  if (text.includes(NODE_ID)) problems.push("a GitHub node id was sent");
  const [operation] = document.definitions;
  if (document.definitions.length !== 1 || operation.kind !== "OperationDefinition" || operation.operation !== "query") return { data: null, problems: [...problems, "not one query"] };

  const defaults = new Map((operation.variableDefinitions ?? []).map((d) => [d.variable.name.value, d.defaultValue]));
  const valueOf = (v: ValueNode | undefined): unknown => {
    if (v === undefined || v.kind === "NullValue") return null;
    if (v.kind === "Variable") return Object.hasOwn(variables, v.name.value) ? variables[v.name.value] : valueOf(defaults.get(v.name.value));
    if (v.kind === "IntValue") return Number(v.value);
    if (v.kind === "ListValue") return v.values.map(valueOf);
    if (v.kind === "ObjectValue") return Object.fromEntries(v.fields.map((f) => [f.name.value, valueOf(f.value)]));
    return v.value;
  };
  const argsOf = (field: FieldNode): Args => Object.fromEntries((field.arguments ?? []).map((a) => [a.name.value, valueOf(a.value)]));

  const page = (all: Connection, args: Args): GraphNode => {
    const from = typeof args.after === "string" ? Number(args.after.slice("cursor-".length)) : 0;
    const items = typeof args.last === "number" ? all.items.slice(-args.last) : all.items.slice(from, from + Number(args.first ?? 0));
    const end = from + items.length;
    return { __typename: "Connection", totalCount: all.items.length, nodes: items, pageInfo: { __typename: "PageInfo", hasNextPage: typeof args.last !== "number" && end < all.items.length, endCursor: `cursor-${end}` } };
  };
  const read = (value: unknown, field: FieldNode): unknown => {
    if (value === null || value === undefined) return null;
    if (Array.isArray(value)) return value.map((v: unknown) => read(v, field));
    if (field.selectionSet === undefined) return value;
    const node = value instanceof Connection ? page(value, argsOf(field)) : (value as GraphNode);
    return select(node, field.selectionSet);
  };
  const select = (node: GraphNode, selections: SelectionSetNode): Record<string, unknown> => {
    const out: Record<string, unknown> = {};
    for (const s of selections.selections) {
      if (s.kind === "FragmentSpread") problems.push("a named fragment");
      else if (s.kind === "InlineFragment") {
        if (s.typeCondition === undefined || s.typeCondition.name.value === node.__typename) Object.assign(out, select(node, s.selectionSet));
      } else {
        const name = s.name.value;
        const value = name === "id" ? NODE_ID : node[name];
        out[s.alias?.value ?? name] = read(typeof value === "function" ? (value as (a: Args) => unknown)(argsOf(s)) : value, s);
      }
    }
    return out;
  };

  const data: Record<string, unknown> = {};
  for (const root of operation.selectionSet.selections) {
    if (root.kind !== "Field") {
      problems.push("a fragment at the root");
      continue;
    }
    const literal = (name: string) => {
      const v = root.arguments?.find((a) => a.name.value === name)?.value;
      return v?.kind === "StringValue" ? v.value : null;
    };
    const key = root.alias?.value ?? root.name.value;
    let node: GraphNode | undefined;
    if (root.name.value === "repository") {
      node = world.repositories[`${literal("owner")}/${literal("name")}`];
      const follow = root.arguments?.find((a) => a.name.value === "followRenames")?.value;
      if (follow?.kind !== "BooleanValue" || follow.value) problems.push("followRenames is not false");
      if (node === undefined) problems.push("a repository that is not the session's, or a name that is not a literal");
    } else if (root.name.value === "resource") {
      node = world.byAddress[literal("url") ?? ""];
      if (node === undefined) problems.push("an address that is not the session's, or not a literal");
    } else if (root.name.value === "__type") {
      // The fields that gh looks for on github.com.
      node = { __typename: "__Type", fields: ["isInMergeQueue", "checkRunCount", "event"].map((name) => ({ __typename: "__Field", name })) };
    } else problems.push("another root field");
    data[key] = read(node, root);
  }
  return { data, problems };
}
