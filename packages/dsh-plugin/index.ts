/**
 * Thin `./`-rooted ESM entry point for `@soleur/dsh` local workspace bundle.
 * Keeps `packages/dsh-plugin/package.json` `"exports"` strictly inside the package root.
 */
export { apply, inject, name, type CordisHostContext } from "../../plugins/soleur/dsh/cordis-host.ts";
