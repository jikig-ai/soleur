// research-brief-lint.mjs — the deterministic check behind
// plugins/soleur/skills/plan/references/research-brief-coverage.md.
//
// lintBrief(text) -> { questions, lengthTargets, asksCoverageList, problems }
//
//   questions         numbered lines after the line starting "COVERAGE QUESTIONS". A line
//                     indented deeper than its question's number continues that question;
//                     an unindented note between questions is skipped; the list ends at an
//                     upper-case label line (OUTPUT:, BEFORE YOU FINISH:) or at the first
//                     non-numbered line after a blank line.
//   lengthTargets     word/page/token/character/paragraph/sentence counts and ranges, and
//                     "keep it short"-style phrases. Question lines describe the subject and
//                     may name sizes ("Does X truncate at 280 characters?"), so on them a count
//                     is flagged only after a quantifier or a writing verb ("in about 2,000
//                     words", "Write 1,500-3,500 words"), and so are the style phrases
//                     ("keep it short", "TL;DR"); noun phrases ("token budget") are not.
//   asksCoverageList  a line tells the agent to END with a "## Coverage" list, or names the
//                     structured `openQuestions` field for questions it could not answer
//   problems          one line per finding; empty means the brief satisfies the contract
//
// Pure, dependency-free, importable (precedent: plan-review/lib/named-panel.mjs).

const NUMBER = String.raw`(?:\d[\d,.]*k?|one|two|three|four|five|six|seven|eight|nine|ten)`;
const UNIT = String.raw`(?:words?|pages?|tokens?|characters?|chars|paragraphs?|sentences?)`;
// – en dash, — em dash (escapes per cq-regex-unicode-separators-escape-only).
// A range is matched whole so the report quotes "1,500–3,500 words", not its tail.
const COUNT_EXPR = String.raw`${NUMBER}(?:\s*(?:–|—|-|to)\s*${NUMBER})?[\s-]*${UNIT}\b`;

const COUNT = new RegExp(String.raw`\b${COUNT_EXPR}`, "gi");
const QUESTION_COUNT = new RegExp(
  String.raw`(?:\b(?:in|about|around|roughly|approximately|under|at most|no more than|up to|within|write|produce|return|give|use)\s+(?:a\s+|an\s+)?|~\s*)${COUNT_EXPR}`,
  "gi",
);
// Imperative style forms: a length target wherever they appear, question lines included.
const STYLE_PHRASES = [
  /\b(?:keep (?:it|this|answers?|each answer)|be) (?:short|brief|concise|terse|succinct)\b/gi,
  /\bshort answers?\b/gi,
  /\bhalf a page\b/gi,
  /\bTL;DR\b/gi,
  /\bone-pager\b/gi,
  /\b(?:words?|pages?|tokens?) per (?:document|doc|report|file|section|answer|question)\b/gi,
];
// Noun forms: a target in an instruction, but a question may name them as its subject
// ("What token budget does merge reserve?"), so they are not scanned on question lines.
const NOUN_PHRASES = [/\b(?:word|page|token) (?:count|limit|target|budget|cap)s?\b/gi, /\bwordcount\b/gi];

const HEADER = /^\s*COVERAGE QUESTIONS\b/i;
const NUMBERED = /^(\s*)\d+[.)]\s+(\S.*)$/;
const LABEL = /^\s*[A-Z][A-Z ]{2,}:/;

function splitQuestions(lines) {
  const headers = lines.reduce((acc, l, i) => (HEADER.test(l) ? [...acc, i] : acc), []);
  if (headers.length === 0) return { headers, questions: [], questionLines: new Set() };
  const questions = [];
  const questionLines = new Set();
  let numberIndent = -1;
  let sawBlank = false;
  for (let i = headers[0] + 1; i < lines.length; i++) {
    const line = lines[i];
    const m = line.match(NUMBERED);
    if (m) {
      questions.push(m[2].trim());
      questionLines.add(i);
      numberIndent = m[1].length;
      sawBlank = false;
      continue;
    }
    if (line.trim() === "") {
      sawBlank = true;
      continue;
    }
    if (LABEL.test(line)) break;
    const indent = line.length - line.trimStart().length;
    if (questions.length > 0 && !sawBlank && indent > numberIndent + 1) {
      questions[questions.length - 1] += ` ${line.trim()}`;
      questionLines.add(i);
      continue;
    }
    if (sawBlank) break;
    // an unindented note between questions: neither a question nor the end of the list
  }
  return { headers, questions, questionLines };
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

function asksForCoverage(lines) {
  const negated = /\b(?:do not|don't|never|without)\b/i;
  return lines.some(
    (l) =>
      !negated.test(l) &&
      ((/(?:^|[^#])##\s*Coverage\b/.test(l) && /\b(?:end|finish)\b/i.test(l)) ||
        (/\bopenQuestions\b/.test(l) && /\bcould not answer\b/i.test(l))),
  );
}

export function lintBrief(text) {
  const src = String(text ?? "");
  const lines = src.split(/\r?\n/);
  const { headers, questions, questionLines } = splitQuestions(lines);

  // Instruction text keeps line positions (question lines blanked) so a range wrapped across
  // two instruction lines still matches; question lines are scanned on their own.
  const instructions = lines.map((l, i) => (questionLines.has(i) ? "" : l)).join("\n");
  const questionText = lines.map((l, i) => (questionLines.has(i) ? l : "")).join("\n");
  const hits = [];
  collect(COUNT, instructions, hits);
  for (const re of [...STYLE_PHRASES, ...NOUN_PHRASES]) collect(re, instructions, hits);
  const qHits = [];
  collect(QUESTION_COUNT, questionText, qHits);
  for (const re of STYLE_PHRASES) collect(re, questionText, qHits);
  const lengthTargets = [...hits, ...qHits].map((h) => h.text);

  const asksCoverageList = asksForCoverage(lines);

  const problems = [];
  if (headers.length === 0) problems.push('no coverage questions: missing a "COVERAGE QUESTIONS" line');
  else if (questions.length === 0) problems.push("no coverage questions: the list under COVERAGE QUESTIONS is empty");
  if (headers.length > 1) problems.push("more than one COVERAGE QUESTIONS line: questions after the first list are not counted");
  for (const t of lengthTargets) problems.push(`length target: "${t}"`);
  if (!asksCoverageList) {
    problems.push('no coverage report requested: tell the agent to end with a "## Coverage" list (or to put unanswered questions in openQuestions)');
  }
  return { questions, lengthTargets, asksCoverageList, problems };
}
