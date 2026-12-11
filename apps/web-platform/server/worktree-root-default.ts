// The default host-local WORKTREE_ROOT (ADR-068 §1), used when the env var is unset. One definition, imported by
// workspace-resolver.ts (the sandbox deny roots, the worktree paths) and git-data-markers.ts (the marker root): a copy
// that drifted would put the markers outside the root the sandbox denies (#13891 review B5). A leaf with no imports,
// so a test that mocks workspace-resolver still resolves the marker root.
export const WORKTREE_ROOT_DEFAULT = "/var/lib/soleur/worktrees";
