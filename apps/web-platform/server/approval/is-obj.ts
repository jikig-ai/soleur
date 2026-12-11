/** A plain object (not null, not an array): the shape check the approval parsers share. A leaf module, so view-model.ts
 *  (server-only) can share it without pulling service.ts into its import graph. */
export const isObj = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
