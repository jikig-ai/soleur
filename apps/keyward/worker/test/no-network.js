// No keyward test may reach the network (Sentry included): fetch throws
// unless a test installs captureFetch() from helpers.js.
export function installNetworkGuard() {
  if (globalThis.fetch?.keywardGuard) return;
  const guard = async (url) => {
    throw new Error(`keyward tests: network access refused (${String(url)}); use captureFetch()`);
  };
  guard.keywardGuard = true;
  globalThis.fetch = guard;
}
