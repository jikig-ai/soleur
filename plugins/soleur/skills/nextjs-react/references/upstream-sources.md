# Upstream sources for soleur:nextjs-react

Soleur's Next.js and React guidance is written in Soleur's own words, and the sources below are
linked at the commit that was read. Checked on 2026-11-26. One exception: the `eslint.config.mjs`
snippet in the skill's `## Formatter and linter defaults` section is adapted from the Next.js docs
([`03-eslint.mdx`](https://github.com/vercel/next.js/blob/cf73f8ca1b6b27a29acf064d401b177f7aa875bb/docs/01-app/03-api-reference/05-config/03-eslint.mdx)),
under the MIT License, Copyright (c) 2025 Vercel, Inc.; the notice sits next to the snippet, the
full licence text is in [nextjs-license.txt](./nextjs-license.txt), and the plugin's `NOTICE` lists it. No
other text, rule list or code example is copied. A word-overlap check (runs of 8 or more words)
against every file listed here at the pinned commits finds only that snippet.

Not affiliated with or endorsed by Vercel or Meta. Next.js and Vercel are trademarks of Vercel,
Inc.; React is a trademark of Meta Platforms, Inc.

## Decisions

| Source | Licence as published | Decision | Reason |
|---|---|---|---|
| [vercel-labs/agent-skills `react-best-practices`](https://github.com/vercel-labs/agent-skills/tree/5a37a6329fbad3666c3207392a6a7c0110e92efb/skills/react-best-practices) | Licence declared, not filed: the README says "MIT" and the skill's frontmatter says `license: MIT`, but the repository has no LICENSE file and no copyright line | Reference; own text | The terms are not clearly stated in a licence file, so nothing is copied. The high-impact ideas (parallel requests, `<Suspense>` streaming, barrel imports, authenticating Server Functions, derived state) appear in Soleur's own wording and order in the skill and the review checklist. |
| [vercel-labs/agent-skills `composition-patterns`](https://github.com/vercel-labs/agent-skills/tree/5a37a6329fbad3666c3207392a6a7c0110e92efb/skills/composition-patterns) | Same as above | Reference; own text | Same reason. Three sentences in the skill cover the idea (variants instead of boolean props, `children` over render props, `ref` as a prop on React 19). |
| [vercel-labs/agent-skills `web-design-guidelines`](https://github.com/vercel-labs/agent-skills/tree/5a37a6329fbad3666c3207392a6a7c0110e92efb/skills/web-design-guidelines), which bundles [vercel-labs/web-interface-guidelines `command.md`](https://github.com/vercel-labs/web-interface-guidelines/blob/434b7f91364665f2f733b310ec54809bf8f37937/command.md) | Skill: no licence field. Guidelines repository: MIT, "Copyright (c) 2025 Vercel Labs" | Reference; own text | Copying the guidelines would be allowed with the notice, but Soleur already covers interface quality with `soleur:frontend-design`, `soleur:frontend-anti-slop` and `soleur:ux-audit`. Only the accessibility basics that belong in a code review are restated; the full list stays one link away instead of a second copy to keep in sync. |
| [vercel/next.js `skills/`](https://github.com/vercel/next.js/tree/cf73f8ca1b6b27a29acf064d401b177f7aa875bb/skills) (canary) | MIT, "Copyright (c) 2025 Vercel, Inc." | Reference; install per project | These are multi-step workflow skills tied to specific Next.js releases (16.3 and later). Next.js's own guide says framework knowledge comes from the version-matched bundled docs and skills are for workflows. A vendored copy would go stale with each release. |
| Next.js managed `AGENTS.md` block written by `next dev` ([AI agents guide](https://github.com/vercel/next.js/blob/cf73f8ca1b6b27a29acf064d401b177f7aa875bb/docs/01-app/02-guides/ai-agents.mdx), [`agentRules`](https://github.com/vercel/next.js/blob/cf73f8ca1b6b27a29acf064d401b177f7aa875bb/docs/01-app/03-api-reference/05-config/01-next-config-js/agentRules.mdx)) | Generated in the user's project | Defer to it | It points agents at the docs for the installed version. The skill reads those docs first, never edits the managed block, and adds only planning, review, lint and verification guidance. |

Wrapping an upstream skill (calling it from Soleur) was rejected for all of them: Soleur cannot
assume it is installed in a user's project, and a wrapper that fails when it is missing adds a
failure mode for no gain.

## Next.js workflow skills: when to install one

Install in the project with `npx skills add vercel/next.js --skill <name>`; each needs the Next.js
release its own page names. These are third-party agent instructions fetched from the repository's
default branch: install them only with the operator's explicit approval (in an unattended run,
skip and say so), and show the operator the installed `SKILL.md` before relying on it.

| Skill | Use when |
|---|---|
| `next-dev-loop` | Verifying each edit against a running `next dev` and a browser |
| `next-bundle-optimizer` | Auditing or reducing what a route ships to the browser on first load |
| `next-cache-components-adoption` | Turning on Cache Components and fixing the routes it flags |
| `next-cache-components-optimizer` | Growing a route's static shell after Cache Components is on |
| `next-partial-prefetching-adoption` | Turning on Partial Prefetching across an app |
| `next-partial-prefetching-optimizer` | Tuning what selected links prefetch after adoption |

## Facts checked at the pinned commits

- `next.config` file names Next.js loads: `next.config.js`, `next.config.mjs`, `next.config.ts`,
  `next.config.mts` (`CONFIG_FILES` in `packages/next/src/shared/lib/constants.ts`).
- Managed block markers: `<!-- BEGIN:nextjs-agent-rules -->` / `<!-- END:nextjs-agent-rules -->`;
  legacy codemod markers `<!-- NEXT-AGENTS-MD-START -->` / `<!-- NEXT-AGENTS-MD-END -->`
  (`packages/next/src/server/lib/generate-agent-files.ts`).
- `next lint` was removed in Next.js 16 and `next build` no longer lints
  (`docs/01-app/02-guides/upgrading/version-16.mdx`); the ESLint setup is in
  `docs/01-app/03-api-reference/05-config/03-eslint.mdx`.
- Biome rule domains `next` and `react`: [biomejs.dev/linter/domains](https://biomejs.dev/linter/domains/).

To refresh: read the same paths at a newer commit, update the commit in each link, and re-check
the licence of each repository.
