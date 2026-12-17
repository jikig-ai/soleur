/** Run a synchronous callback with VITEST unset and NODE_ENV=production,
 *  restoring both variables afterward (#14225 review). */
export function withProductionEnv<T>(run: () => T): T {
  const env = process.env as Record<string, string | undefined>;
  const savedVitest = env.VITEST;
  const savedNodeEnv = env.NODE_ENV;
  delete env.VITEST;
  env.NODE_ENV = "production";
  try {
    return run();
  } finally {
    if (savedVitest === undefined) delete env.VITEST; else env.VITEST = savedVitest;
    if (savedNodeEnv === undefined) delete env.NODE_ENV; else env.NODE_ENV = savedNodeEnv;
  }
}
