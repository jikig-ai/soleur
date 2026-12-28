# `@soleur/dsh` (Developer Preview)

Local DSH plugin bundle for Soleur, compatible with DeepSeek Harness (`@deepseek-ai/dsh`, tested on `0.3.0-rc.5`).

> **Developer Preview & Safety Notice:** Upstream `deepseek-ai/deepseek-harness` (`SAFETY.md`) is an experimental, unaudited developer preview where breaking API changes are expected. Soleur's adapter is local-only (CLI/web) and licensed under BSL 1.1 (`LICENSE`), distinct from upstream's MIT license.
>
> **Privacy & Session-Log Egress Notice:** DeepSeek Harness enables `"Upload session log when using the official model API"` by default (`@deepseek-ai/dsh-session-log-deepseek`), ships OpenTelemetry telemetry (`@deepseek-ai/dsh-session-telemetry-otel`), and runs auxiliary background tasks (titles, Timeline, Auto review) that may transmit session/repository context to DeepSeek endpoints even on third-party or local models. DeepSeek is an independent third-party local tool you choose and operate, not a Soleur/Jikigai processor or sub-processor. Review and disable those settings before running on proprietary, EU, or confidential repositories.
>
> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Local Usage

### Local Checkout (`--patch`, zero `pnpm` dependency)

```bash
dsh --profile web --patch /path/to/soleur/plugins/soleur/dsh/cordis.patch.yml
# or via this package-local patch:
dsh --profile web --patch /path/to/soleur/packages/dsh-plugin/cordis.patch.yml
```

### Registry & Plugin-Market Install (Gated on `@deepseek-ai/dsh >= 1.0.0`)

Automated npm publication of `@soleur/dsh` (`npm-publish.yml`) and the DSH Format 1 plugin-market index (`https://soleur.ai/dsh/index.json`, served at HTTP 200 with zero redirects) are gated fail-closed until upstream `@deepseek-ai/dsh` reaches a stable `>= 1.0.0` release and completes the `ADR-357` Developer Preview graduation checklist. Once published (requires `pnpm` on `PATH` for `dsh plugin add`):

```bash
dsh plugin --profile web add @soleur/dsh
```

Or add `https://soleur.ai/dsh/index.json` as a DSH plugin-market source once `@soleur/dsh` is published on npm.

### Offline Verification (Installed Package or Local Checkout)

In an installed `@soleur/dsh` package (`DSH_SOLEUR_PLUGIN_ROOT` is set automatically inside a DSH session's bash tool; from a host shell, export it to your installed `@soleur/dsh` package directory first — use `bun` when installed under `node_modules/`, where Node disables native `.ts` type stripping):

```bash
bun "${DSH_SOLEUR_PLUGIN_ROOT:?set to installed @soleur/dsh package root}/scripts/dsh-check.ts" # prints dsh-adapter: ok (offline)
```

From a Soleur monorepo checkout (tarball staging and pre-1.0 release-gate inspection — all commands run offline with zero outbound network requests):

```bash
bun plugins/soleur/scripts/dsh-check.ts                                    # prints dsh-adapter: ok
node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1 # prints DSH_NPM_PUBLISH_GATE=hold-pre-1.0
node plugins/soleur/scripts/sync-dsh-package.ts                            # stages packages/dsh-plugin/dist/
node plugins/soleur/scripts/sync-dsh-package.ts --check                    # verifies zero drift
node plugins/soleur/scripts/sync-dsh-package.ts --clean                    # removes staged dist/
```
