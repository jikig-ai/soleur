// research-brief-lint.mjs — the deterministic check behind
// plugins/soleur/skills/plan/references/research-brief-coverage.md.
//
// lintBrief(text) -> { questions, lengthTargets, asksCoverageList, problems }
//
//   questions         numbered lines after a line starting "COVERAGE QUESTIONS"
//                     (blank lines allowed; an indented non-numbered line continues
//                     the previous question; the list ends at the first other line)
//   lengthTargets     word/page/token/character/paragraph/sentence counts, ranges and
//                     caps, plus "keep it short"-style phrases, found OUTSIDE the
//                     question lines. Question lines describe the subject and may name
//                     sizes ("Does X truncate at 280 characters?"), so on them only a
//                     quantifier directly before a count is flagged ("in about 2,000 words").
//   asksCoverageList  the brief asks for a "## Coverage" list, or names the structured
//                     `openQuestions` field (the deepen-plan workflow's JSON output)
//   problems          one line per finding; empty means the brief satisfies the contract
//
// Pure, dependency-free, importable (precedent: plan-review/lib/named-panel.mjs).

const NUMBER = String.raw`(?:\d[\d,.]*k?|one|two|three|four|five|six|seven|eight|nine|ten)`;
const UNIT = String.raw`(?:words?|pages?|tokens?|characters?|chars|paragraphs?|sentences?)`;
// – en dash, — em dash (escapes per cq-regex-unicode-separators-escape-only).
const DASH = String.raw`(?:–|—|-|to)`;

// Instruction lines: a range first (so it is reported whole), then any count + unit,
// then the phrase forms. `\s` spans a line wrap.
const RANGE = new RegExp(String.raw`\b\d[\d,.]*k?\s*${DASH}\s*\d[\d,.]*k?[\s-]*${UNIT}\b`, "gi");
const COUNT = new RegExp(String.raw`\b${NUMBER}[\s-]*${UNIT}\b`, "gi");
const PHRASES = [
  /\b(?:keep (?:it|this|answers?|each answer)|be) (?:short|brief|concise|terse)\b/gi,
  /\bTL;DR\b/gi,
  /\bone-pager\b/gi,
  /\b(?:word|page|token) (?:count|limit|target|budget|cap)s?\b/gi,
  /\bwordcount\b/gi,
];
// Question lines: only a quantifier directly before count + unit.
const QUESTION_TARGET = new RegExp(
  String.raw`(?:\b(?:in|about|around|roughly|approximately|under|at most|no more than|up to)\s+|~\s*)${NUMBER}[\s-]*${UNIT}\b`,
  "gi",
);

const HEADER = /^\s*COVERAGE QUESTIONS\b/i;
const NUMBERED = /^\s*\d+[.)]\s+(\S.*)$/;

function splitQuestions(text) {
  const lines = text.split(/\r?\n/);
  const start = lines.findIndex((l) => HEADER.test(l));
  if (start < 0) return { found: false, questions: [], questionLines: new Set() };
  const questions = [];
  const questionLines = new Set();
  for (let i = start + 1; i < lines.length; i++) {
    const line = lines[i];
    const m = line.match(NUMBERED);
    if (m) {
      questions.push(m[1].trim());
      questionLines.add(i);
      continue;
    }
    if (line.trim() === "") continue;
    if (questions.length > 0 && /^\s+\S/.test(line)) {
      questions[questions.length - 1] += ` ${line.trim()}`;
      questionLines.add(i);
      continue;
    }
    break;
  }
  return { found: true, questions, questionLines };
}

function collect(re, text, hits) {
  re.lastIndex = 0;
  for (const m of text.matchAll(re)) {
    const s = m.index;
    const e = s + m[0].length;
    if (hits.some((h) => s >= h.s && e <= h.e)) continue; // inside an earlier, wider hit
    hits.push({ s, e, text: m[0].replace(/\s+/g, " ").trim() });
  }
}

export function lintBrief(text) {
  const src = String(text ?? "");
  const { found, questions, questionLines } = splitQuestions(src);
  const lines = src.split(/\r?\n/);

  // Instruction text keeps line positions (question lines blanked) so a range wrapped
  // across two instruction lines still matches.
  const instructions = lines.map((l, i) => (questionLines.has(i) ? "" : l)).join("\n");
  const hits = [];
  collect(RANGE, instructions, hits);
  collect(COUNT, instructions, hits);
  for (const re of PHRASES) collect(re, instructions, hits);
  const questionText = lines.filter((_, i) => questionLines.has(i)).join("\n");
  collect(QUESTION_TARGET, questionText, hits);
  const lengthTargets = hits.map((h) => h.text);

  const asksCoverageList = /##\s*Coverage\b/.test(src) || /\bopenQuestions\b/.test(src);

  const problems = [];
  if (!found) problems.push('no coverage questions: missing a "COVERAGE QUESTIONS" line');
  else if (questions.length === 0) problems.push("no coverage questions: the list under COVERAGE QUESTIONS is empty");
  for (const t of lengthTargets) problems.push(`length target: "${t}"`);
  if (!asksCoverageList) problems.push('no coverage report requested: ask for a "## Coverage" list (or the openQuestions field)');
  return { questions, lengthTargets, asksCoverageList, problems };
}
