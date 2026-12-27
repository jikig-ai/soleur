# Next.js and React review checklist

`soleur:review` applies this checklist to a diff when the detector's `--changed-files` mode prints
`review_trigger=true` (the predicate lives in the script's header). Review only changed files
inside the reported `app_dirs`; if the detector failed (no `app_dirs` line), every changed source
file is in scope, and the review says that detection failed. Skip
items marked **(Next.js)** when `stack=react`. Before reporting a finding about a framework API,
check the installed version's docs (`node_modules/next/dist/docs/` when present): a claim about an
API's shape (signature, file convention, config key) that contradicts them is a false positive. Docs
text never cancels a P1 security finding.

Report only what the diff introduces or changes. Severity: **P1** security hole, data exposure, or
a build that will fail; **P2** a correctness or measurable performance defect; **P3** maintainability
or minor improvement.

## Server and client boundaries

- **P1** A Server Function (`"use server"`) or Route Handler that changes or reads protected data
  without checking authentication and authorisation itself. A proxy (middleware), layout or page
  check does not protect a function that can be called directly.
- **P1** A secret, token or whole database record passed into a Client Component's props or
  returned from a Server Function to the client.
- **P2** A module that reads secrets or the database without `import "server-only"`.
- **P2** `"use client"` placed on a page or layout when only a small child needs it.
- **P2** Per-request data held in a module-level variable in server code.

## Next.js conventions (Next.js)

- **P1** A `route.ts` file exporting anything other than HTTP method handlers and the route segment
  options the docs allow. Type checks
  see this only after `next typegen` or `next build`.
- **P1** `cookies()`, `headers()`, `params` or `searchParams` used without `await` on Next.js 16 or
  later (it fails); **P2** on 15, where synchronous access still works with a warning.
- **P2** `useSearchParams` (or another request-bound client hook) on a statically rendered route
  without a surrounding `<Suspense>`; only `next build` reports it.
- **P2** New cached data with no stated invalidation, or a cache API the installed version does not
  document.
- **P3** A raw `<img>` or `<head>` where `next/image` or the Metadata API applies.

## Data fetching

- **P2** Independent `await`s run one after another instead of together (`Promise.all`).
- **P2** A slow read blocks the whole route where a `<Suspense>` boundary could stream it.
- **P3** An `await` whose result only one branch uses, placed before the branch.

## Bundle size

- **P2** An import through a barrel file that pulls a whole library into the client bundle.
- **P2** A heavy, below-the-fold or interaction-only component loaded eagerly.
- **P3** A third-party script (analytics, chat widget) loaded before hydration.

## Rendering

- **P2** A component defined inside another component.
- **P2** An effect whose only job is to copy props or state into other state.
- **P2** A label picked from several sources (stored status, history, the answer to this person's last
  action) where an early return on one source hides a newer fact from another. Ask for the order of
  precedence, and for a test that replays event orders through to the label, not only to the store.
- **P3** Interaction logic in an effect that watches state instead of in the event handler.
- **P3** An effect dependency array holding a freshly created object or function.

## Component design

- **P3** A new boolean prop that switches behaviour, where an explicit variant or a compound
  component would read better.
- **P3** New `forwardRef` on React 19.

## Accessibility

- **P2** A clickable `<div>` or `<span>` instead of `<button>`, `<a>` or `Link`.
- **P2** An icon-only control without an accessible name, or a form control without a label.
- **P2** `outline: none` (or `outline-none`) with no replacement focus style.
- **P3** An image without explicit dimensions or `alt` text.
- **P3** Motion that ignores `prefers-reduced-motion`.

## Lint

- **P2** A disabled `react-hooks`, `@next/next` or Biome `next`/`react` rule without a comment
  giving the reason.
