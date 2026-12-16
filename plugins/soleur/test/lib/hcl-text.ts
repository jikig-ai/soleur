// The HCL lexer core of terraform-target-parity.test.ts (#13917): one HCL line lexer, the text-level lexer that carries
// its state across lines, the comment strippers built on it, and the per-text memo they share. Slice 1 moved them here
// unchanged (modulo `export`, return types and comments), so a fix to the lexer is made in one place; later slices
// renamed stripComments, added stripYamlViaHclRules and hclBlockEnd, and bounded memoText. The memo Maps stay private.

/** One HCL line, lexed. `code` is the line up to its `#` or `//` comment; `blank` is the whole line with its comment and
 *  every quoted string's contents turned to spaces (same length as the line, quotes kept), for structure that string text must not feed (braces, keywords,
 *  a `/*`). A string's `${…}` / `%{…}` is tracked to its matching `}`, so a quote inside it does not end the string:
 *  in `"${replace(x, "//", "/")}"` the `//` is text, not a comment (#13826 panel 4). `$${` and `%%{` are literals. */
export function hclLine(line: string, st: ("s" | "t")[] = [], hclText = false): { code: string; blank: string; expr: string } {
  // `st` is the lexer state at the line's start; a text-level caller (hclLexText) passes the previous line's end state,
  // since a `${…}` may span lines inside a quoted string (#13826 panel 5). It is updated in place.
  if (st.length === 0 && !/["#/]/.test(line)) return { code: line, blank: line, expr: line };
  const blank = line.split("");
  const expr = line.split("");
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    const top = st[st.length - 1];
    if (top === "s") {
      if (c !== '"') blank[i] = expr[i] = " ";
      if (c === "\\") { if (i + 1 < line.length) blank[i + 1] = expr[i + 1] = " "; i++; continue; }
      if (c === '"') { st.pop(); continue; }
      if ((c === "$" || c === "%") && line[i + 1] === "{" && line[i - 1] !== c) { st.push("t"); blank[i + 1] = expr[i + 1] = " "; i++; }
      continue;
    }
    if (top === "t") {
      // In HCL text a comment inside an interpolation runs to the end of the line, as at the top level (#13826 panel 7):
      // its `}` or `"` is not structure. Not for the per-line callers, which also read shell and YAML, where `${v//x/y}`
      // and `${#arr[@]}` are expressions.
      if (hclText && (c === "#" || (c === "/" && line[i + 1] === "/"))) {
        const pad = " ".repeat(line.length - i);
        return { code: line.slice(0, i), blank: blank.slice(0, i).join("") + pad, expr: expr.slice(0, i).join("") + pad };
      }
      blank[i] = " ";
      if (c === '"') st.push("s");
      else if (c === "{") st.push("t");
      else if (c === "}") st.pop();
      continue;
    }
    if (c === '"') { st.push("s"); continue; }
    // The comment is cut from `code` but SPACED in `blank`/`expr`, which keep the line's length: a text lexed by a
    // reader whose state differs on this line cannot shift every later offset (#13826 panel 6).
    if (c === "#" || (c === "/" && line[i + 1] === "/")) {
      const pad = " ".repeat(line.length - i);
      return { code: line.slice(0, i), blank: blank.slice(0, i).join("") + pad, expr: expr.slice(0, i).join("") + pad };
    }
  }
  return { code: line, blank: blank.join(""), expr: expr.join("") };
}
/** Key characters a memo cache may hold (#13917 Guard 6). Measured on a full parity-suite run: the largest per-cache peak
 *  under the old 400-entry cap was 11,795,040 key characters (STRIP_COMMENTS; HD_KEEP and HD_BLANK about 11.49M), and the
 *  budget is at least 1.25x that. HCL_LEX, HD_KEEP, HD_BLANK and the parity suite's HCL_UNREADABLE never clear in a run; STRIP_COMMENTS (every mutant text) clears about 3
 *  times, which only re-runs `f`. See equivalence-sweep.md, slice 8. */
const MEMO_BUDGET_CHARS = 15_000_000;
/** Key characters each memo cache holds now, beside the cache (no wrapper type, so the Maps stay plain). */
const MEMO_HELD = new WeakMap<Map<string, unknown>, number>();
/** Per-text memo for the HCL passes below: a mutant changes one .tf file, so the other files' passes are reused. Bounded
 *  by the key characters held, not by entry count: an insert that would pass `budget` clears the cache first (and resets
 *  its count), and a single text longer than `budget` is computed and returned without being cached. A memo never
 *  changes a result, only whether `f` runs again. */
export function memoText<T>(cache: Map<string, T>, text: string, f: (t: string) => T, budget: number = MEMO_BUDGET_CHARS): T {
  let r = cache.get(text);
  if (r === undefined) {
    r = f(text);
    if (text.length > budget) return r;
    let held = MEMO_HELD.get(cache) ?? 0;
    if (held + text.length > budget) {
      cache.clear();
      held = 0;
    }
    cache.set(text, r);
    MEMO_HELD.set(cache, held + text.length);
  }
  return r;
}
const HCL_LEX = new Map<string, { blank: string; expr: string; open: boolean }>();
/** A comment-stripped HCL text lexed line by line with the state CARRIED across lines, so a quoted string whose `${…}`
 *  spans lines (`"v1-${sha256(jsonencode({` … `}))}"`) is still one string. The comment stripper (heredocAware) keeps the
 *  same state, so the two never disagree on a line's `#` or `//`. An unterminated string flips the quote phase until the
 *  next `"`; one still open at the end of the text is RED (hclUnreadable). */
export function hclLexText(t: string): { blank: string; expr: string; open: boolean } {
  return memoText(HCL_LEX, t, (x) => {
    const st: ("s" | "t")[] = [];
    const blank: string[] = [];
    const expr: string[] = [];
    for (const [j, l] of x.split("\n").entries()) {
      const r = hclLine(l, st, true);
      // Offsets into `x` index these texts (tfResourceBody, extractTerraformDataResources): they must stay aligned.
      if (r.blank.length !== l.length || r.expr.length !== l.length) throw new Error(`hclLexText: line ${j + 1} changed length`);
      blank.push(r.blank);
      expr.push(r.expr);
    }
    return { blank: blank.join("\n"), expr: expr.join("\n"), open: st.length > 0 };
  });
}
/** A comment-stripped text with quoted string contents blanked (template-aware, same length): structure only. */
export function hclBlankText(t: string): string {
  return hclLexText(t).blank;
}
/** A comment-stripped text with literal string text blanked but `${…}` interiors kept: expressions only. */
export function hclExprText(t: string): string {
  return hclLexText(t).expr;
}
/** One line up to its `#` or `//` comment, lexed on its own (no state carried in from the line above). */
export function stripLineComment(line: string): string {
  return hclLine(line).code;
}

const STRIP_COMMENTS = new Map<string, string>();
/** Every line of an HCL `text` through stripLineComment: `#` and `//` line comments cut, line for line. */
export function stripHclComments(text: string): string {
  return memoText(STRIP_COMMENTS, text, (t) => t.split("\n").map(stripLineComment).join("\n"));
}
/** stripHclComments, byte for byte, for a caller that reads YAML or shell text (or a mix). The name records a known
 *  mismatch rather than fixing it: HCL comment rules are applied to non-HCL text, so a `//` in a URL or a shell
 *  `${v//x/y}` outside a quoted string is cut as a comment, and YAML's own quoting is not read. A YAML-correct reader
 *  is #13940. Same body and memo as stripHclComments, so the two agree on every input. */
export function stripYamlViaHclRules(text: string): string {
  return stripHclComments(text);
}
const HD_KEEP = new Map<string, string>();
const HD_BLANK = new Map<string, string>();
/** stripHclComments, except that a heredoc body (`<<EOT` / `<<-EOT` to its terminator) is kept verbatim: Terraform
 *  interpolates `${…}` there, so a `#` or `//` inside it (a shell comment, a URL) is text, not an HCL comment. Line for
 *  line with stripHclComments, so a body located in one can be read from the other. */
export function stripCommentsKeepHeredoc(text: string): string {
  return memoText(HD_KEEP, text, (t) => heredocAware(t, true));
}
/** A heredoc opener's delimiter (Terraform's identifier grammar, hyphens included: `<<EO-T` is a heredoc), or "". */
export function heredocOpen(code: string): string {
  return /<<-?\s*([A-Za-z_][\w-]*)\s*$/.exec(code)?.[1] ?? "";
}
/** stripHclComments for STRUCTURE: a heredoc body line is blank (its opener and terminator lines kept), so a brace, a
 *  `locals {` or a `resource` word in heredoc text is not HCL structure. Line for line with stripHclComments; references
 *  are read from stripCommentsKeepHeredoc's text. */
export function stripCommentsBlankHeredoc(text: string): string {
  return memoText(HD_BLANK, text, (t) => heredocAware(t, false));
}
/** The comment stripper behind stripCommentsKeepHeredoc (`keepBody`) and stripCommentsBlankHeredoc: one lexer state
 *  across the text, a heredoc body kept verbatim or blanked. */
export function heredocAware(text: string, keepBody: boolean): string {
  // One lexer state across the text, as hclLexText keeps it: a `#` or `//` on the closing line of a quoted string whose
  // `${…}` spans lines is read the same way here and there (#13826 panel 6). A heredoc opens only outside a string.
  const st: ("s" | "t")[] = [];
  let hd = "";
  return text
    .split("\n")
    .map((line) => {
      if (hd) {
        if (line.trim() === hd) { hd = ""; return line; }
        return keepBody ? line : "";
      }
      const code = hclLine(line, st, true).code;
      hd = st.length === 0 ? heredocOpen(code) : "";
      return code;
    })
    .join("\n");
}
/** The index of the `}` that closes the block whose `{` sits at `open` in `blank`, an hclBlankText output (quoted string
 *  and `${…}` template text already spaces, so only structural braces count; nesting is counted). Returns -1 when
 *  `blank[open]` is not `{` (an out-of-range index included) or the block never closes, so each caller maps -1 to its
 *  own fail-closed arm. Never throws. */
export function hclBlockEnd(blank: string, open: number): number {
  if (blank[open] !== "{") return -1;
  let depth = 0;
  for (let i = open; i < blank.length; i++) {
    if (blank[i] === "{") depth++;
    else if (blank[i] === "}" && --depth === 0) return i;
  }
  return -1;
}
