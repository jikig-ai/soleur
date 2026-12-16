# CLI-verification check (user-facing docs only)

Moved verbatim from `review` SKILL.md step 4.5 to keep that skill under its byte ceiling (ADR-229); the skill loads it when the diff changes user-facing docs.

When reviewing a PR that changes `*.njk`, `*.md`, `README`, or content under
`apps/**`, scan every fenced code block tagged `bash`, `sh`, `shell`, or
untagged-but-CLI-shaped. For each `<command> <subcommand>` pair:

1. If the tool is well-known (git, gh, npm, bun, curl, ollama, supabase,
   doppler, etc.), verify the subcommand exists. Cross-reference the tool's
   official docs via `WebFetch` or run `<tool> --help`. If unsure, flag as
   `cli-verification-unverified` and require an explicit annotation or
   citation before approving.
2. If the tool is project-local (`./scripts/*`,
   `plugins/soleur/skills/*/scripts/*`), verify the script exists at the
   path.
3. If the snippet names a model or registry tag (`<model>:<tag>`,
   `@<version>`), fetch the registry or cite the registry URL.

Flag any unverified CLI invocation as **P1 (docs-trust)** — NOT P3 polish. A
fabricated CLI command on a high-intent landing page breaks first-touch
trust (#1810/#2550).

**Workspaces-flag precondition:** When the diff documents an `npm run -w <workspace> <script>` invocation, grep the repo-root `package.json` for `"workspaces"` and refuse the documented form if the field is absent. Without a root `workspaces:` declaration, `npm` aborts with "No workspaces found". The grep is one line; the false-negative cost is an operator runbook that returns the error on first use. **Why:** PR #3751 — see `knowledge-base/project/learnings/2026-05-13-npm-workspaces-flag-fails-without-root-workspaces-declaration.md`.
