#!/usr/bin/env node
function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith("--")) throw new Error(`unexpected positional argument ${argv[i]}`);
    const key = argv[i].slice(2).replaceAll("-", "_");
    if (i + 1 >= argv.length || argv[i + 1].startsWith("--")) throw new Error(`missing value for --${argv[i].slice(2)}`);
    args[key] = argv[i + 1];
    i += 1;
  }
  return args;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  for (const key of ["expected_run", "expected_node", "expected_graph", "approved_sibling_set_json"]) {
    if (!args[key]) throw new Error(`requires --${key.replaceAll("_", "-")}`);
  }
  const approved = JSON.parse(args.approved_sibling_set_json);
  if (!Array.isArray(approved) || approved.some((item) => typeof item !== "string" || !item)) throw new Error("approved sibling set must be a JSON array of non-empty strings");
  const artifact = { run: args.artifact_run ?? null, node: args.artifact_node ?? null, graph: args.artifact_graph ?? null };
  let classification = "foreign-collision";
  if (!artifact.run || !artifact.node || !artifact.graph) classification = "ambiguous-collision";
  else if (artifact.run === args.expected_run && artifact.graph === args.expected_graph && artifact.node === args.expected_node) classification = "exact-self-artifact";
  else if (artifact.run === args.expected_run && artifact.graph === args.expected_graph && approved.includes(artifact.node)) classification = "intentional-sibling";
  process.stdout.write(`${JSON.stringify({ ok: classification === "intentional-sibling" || classification === "exact-self-artifact", schema_version: 1, kind: "orchestrated-artifact-classification", classification, artifact })}\n`);
  if (classification === "foreign-collision" || classification === "ambiguous-collision") process.exit(1);
}

try { main(); } catch (error) {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(2);
}
