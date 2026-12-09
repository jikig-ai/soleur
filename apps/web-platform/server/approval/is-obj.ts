/** A plain object (not null, not an array): the shape check the approval parsers share. A leaf module, so a client-side
 *  importer such as view-model.ts does not pull service.ts into its import graph. */
export const isObj = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
