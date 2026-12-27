# `@soleur/dsh` (Developer Preview)

Local DSH plugin bundle for Soleur, compatible with DeepSeek Harness (`@deepseek-ai/dsh`, tested on `0.3.0-rc.5`).

> **Developer Preview & Safety Notice:** Upstream `deepseek-ai/deepseek-harness` (`SAFETY.md`) is an experimental, unaudited developer preview where breaking API changes are expected. Soleur's adapter is local-only (CLI/web) and licensed under BSL 1.1 (`LICENSE`), distinct from upstream's MIT license.
>
> **Privacy & Session-Log Egress Notice:** DeepSeek Harness enables `"Upload session log when using the official model API"` by default (`@deepseek-ai/dsh-session-log-deepseek`), ships OpenTelemetry telemetry (`@deepseek-ai/dsh-session-telemetry-otel`), and runs auxiliary background tasks (titles, Timeline, Auto review) that may transmit session/repository context to DeepSeek endpoints even on third-party or local models. Review and disable those settings before running on proprietary, EU, or confidential repositories.
>
> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Local Usage

### Without `pnpm` (`--patch`)

```bash
dsh --profile web --patch /path/to/soleur/plugins/soleur/dsh/cordis.patch.yml
```

### With `pnpm` (`dsh plugin add` / `remove`)

```bash
dsh plugin --profile web add /path/to/soleur/packages/dsh-plugin
dsh plugin --profile web remove @soleur/dsh
```

### Offline Verification

```bash
bun plugins/soleur/scripts/dsh-check.ts
```

Prints `dsh-adapter: ok` on exit 0 with zero outbound network requests.
