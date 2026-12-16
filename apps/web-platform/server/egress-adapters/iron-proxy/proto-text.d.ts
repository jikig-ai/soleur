// The hook bundle embeds `transform.proto` through a virtual module that scripts/build-egress-bundles.mjs resolves to the
// vendored file with esbuild's `text` loader: the import is the file's text. Only main.ts imports it (a relative `.proto`
// import would be unresolvable to the repo's source scanners, which fail closed on it).
declare module "egress-hook:transform-proto" {
  const text: string;
  export default text;
}
