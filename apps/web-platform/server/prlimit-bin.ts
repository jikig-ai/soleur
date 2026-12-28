/**
 * util-linux `prlimit`, by absolute path: the one spelling the spawners share (the C4 render's process cap and, #11637 PR-3b2
 * CTO R2, the egress hook's `--core=0`). The runtime image builds from `node:24-trixie-slim`, which ships it here.
 */
export const PRLIMIT_BIN = "/usr/bin/prlimit";

/** util-linux `choom`, from the same package. `-n 1000` makes a child the OOM killer's first choice over the server. */
export const CHOOM_BIN = "/usr/bin/choom";
