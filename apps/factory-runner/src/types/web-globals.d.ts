/**
 * Type-only shim for the borrowed `@types/node` 22 toolchain (CTO F13): Node 24 exposes
 * `CryptoKey` as a global, but `@types/node` 22 declares it only under `node:crypto`'s
 * `webcrypto` namespace. The shared contract names the global type, so it is aliased here.
 * No runtime code; the Node 24 runtime leg is the authority for API correctness.
 */
declare global {
  type CryptoKey = import("node:crypto").webcrypto.CryptoKey;
}

export {};
