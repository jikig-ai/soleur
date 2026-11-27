// ---------------------------------------------------------------------------
// Stack-gated engineering panel for plan-review.
//
// PURE functions, kept importable so they are testable without live agents.
// The Workflow runtime cannot import, so `plan-review.workflow.js` carries a
// LOGIC-IDENTICAL copy of ENG_PANEL_KEYS, parseStackProbe and computeEngPanel;
// `plugins/soleur/test/plan-review-eng-panel.test.ts` normalizes away comments,
// `export` and whitespace and asserts the copies match.
//
// The stack signals come from `plugins/soleur/scripts/detect-stack.sh`, which
// prints `rails=yes|no`, `typescript=yes|no` and `source=plan|repo-root`.
// ---------------------------------------------------------------------------

// The engineering panel keys, in stable output order.
export const ENG_PANEL_KEYS = ['dhh-rails', 'kieran-rails', 'typescript', 'architecture', 'code-simplicity']

/**
 * Read detect-stack.sh output as a model relayed it. Lenient about wrapping
 * (code fences, blank lines, prose around it); strict about the two values.
 *
 * @param {string} text - the script's stdout, possibly wrapped
 * @returns {{rails: boolean, typescript: boolean, source: string} | null}
 *   null when either `rails=` or `typescript=` is missing or malformed
 */
export function parseStackProbe(text) {
  const found = {}
  for (const raw of String(text || '').split('\n')) {
    const m = raw.trim().match(/^(rails|typescript|source)=(\S+)$/)
    if (m && !(m[1] in found)) found[m[1]] = m[2]
  }
  const yesNo = (v) => (v === 'yes' ? true : v === 'no' ? false : null)
  const rails = yesNo(found.rails)
  const typescript = yesNo(found.typescript)
  if (rails === null || typescript === null) return null
  return { rails, typescript, source: found.source || 'unknown' }
}

/**
 * Map stack signals to the engineering panel (before the single-user-incident
 * additions). Rails → DHH + Kieran; TypeScript → typescript-reviewer; neither →
 * architecture-strategist as the correctness seat (CTO ruling); always
 * code-simplicity.
 *
 * @param {{rails?: boolean, typescript?: boolean}} signals
 * @returns {string[]} keys from ENG_PANEL_KEYS, stable order
 */
export function computeEngPanel(signals) {
  const s = signals || {}
  const panel = []
  if (s.rails) panel.push('dhh-rails', 'kieran-rails')
  if (s.typescript) panel.push('typescript')
  if (!s.rails && !s.typescript) panel.push('architecture')
  panel.push('code-simplicity')
  return panel
}
