package wire

import (
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// The Worker functions a host release or enroll passes through. index.js is
// scanned whole: every route there can answer a host POST.
var reasonScope = map[string][]string{
	"label-do.js": {"handleLabel", "handleRelease", "handleEnroll"},
	"policy.js":   {"decideRelease", "decideEnroll", "controlRefusal"},
	"index.js":    nil,
}

var (
	jsBlockComment = regexp.MustCompile(`(?s)/\*.*?\*/`)
	jsLineComment  = regexp.MustCompile(`(?m)(^|[^:])//.*$`)

	// The call forms that answer a refusal or an error.
	callAt      = regexp.MustCompile(`\b(refused?|json)\(`)
	refusedLit  = regexp.MustCompile(`^refused?\(\s*(\d+)\s*,\s*"([a-z_]+)"\s*[,)]`)
	jsonErrLit  = regexp.MustCompile(`^json\(\s*(\d+)\s*,\s*\{\s*error:\s*"([a-z_]+)"\s*\}\s*\)`)
	jsonSuccess = regexp.MustCompile(`^json\(\s*2\d\d\s*,`)
	delegated   = regexp.MustCompile(`^(?:refuse\(d\)|refused\(d\.status, d\.reason\))`)
	viaVariable = regexp.MustCompile(`^refused\([^,()]+(?:\([^)]*\))?[^,()]*,\s*reason\)`)
	reasonConst = regexp.MustCompile(`const reason = ([^;\n]+);`)
	strLit      = regexp.MustCompile(`"([a-z_]+)"`)
)

func stripJSComments(s string) string {
	s = jsBlockComment.ReplaceAllString(s, "")
	return jsLineComment.ReplaceAllString(s, "$1")
}

// funcBody returns the text of `function name(` up to its closing brace at column 0.
func funcBody(t *testing.T, src, file, name string) string {
	t.Helper()
	m := regexp.MustCompile(`(?m)^(?:export )?(?:async )?function ` + name + `\(`).FindStringIndex(src)
	if m == nil {
		t.Fatalf("%s: function %s not found", file, name)
	}
	end := strings.Index(src[m[0]:], "\n}\n")
	if end < 0 {
		t.Fatalf("%s: function %s has no closing brace", file, name)
	}
	return src[m[0] : m[0]+end+2]
}

type workerAnswer struct {
	where  string
	status int
	body   string
	want   string // the reason classify must keep
}

// workerAnswers extracts every refusal and error the Worker can answer a host
// request with. A call whose reason is not a literal fails the test unless it
// is a delegation to the scanned policy functions or a `const reason` of literals.
func workerAnswers(t *testing.T) []workerAnswer {
	t.Helper()
	var out []workerAnswer
	for file, fns := range reasonScope {
		raw, err := os.ReadFile(filepath.Join(workerDir(t), "src", file))
		if err != nil {
			t.Fatal(err)
		}
		src := stripJSComments(string(raw))
		bodies := []string{src}
		if fns != nil {
			bodies = nil
			for _, fn := range fns {
				bodies = append(bodies, funcBody(t, src, file, fn))
			}
		}
		for _, body := range bodies {
			out = append(out, extractAnswers(file, body, func(m string) { t.Error(m) })...)
		}
	}
	return out
}

// extractAnswers reads one scanned body. It reports, through bad, every call
// whose reason is neither a literal, a delegation to the scanned policy
// functions, nor a `const reason` of literals.
func extractAnswers(file, body string, bad func(string)) []workerAnswer {
	var out []workerAnswer
	for _, at := range callAt.FindAllStringIndex(body, -1) {
		if at[0] > 0 && body[at[0]-1] == '.' {
			continue // res.json(): a method, not the Worker's json() helper
		}
		call := body[at[0]:]
		where := file + ": " + strings.SplitN(call, "\n", 2)[0]
		if m := refusedLit.FindStringSubmatch(call); m != nil {
			st, _ := strconv.Atoi(m[1])
			out = append(out, workerAnswer{where, st, `{"error":"refused","reason":"` + m[2] + `"}`, m[2]})
			continue
		}
		if m := jsonErrLit.FindStringSubmatch(call); m != nil {
			st, _ := strconv.Atoi(m[1])
			out = append(out, workerAnswer{where, st, `{"error":"` + m[2] + `"}`, m[2]})
			continue
		}
		if delegated.MatchString(call) {
			continue
		}
		if viaVariable.MatchString(call) {
			c := reasonConst.FindStringSubmatch(body)
			if c == nil {
				bad(where + ": refused(..., reason) without a const reason of literals")
				continue
			}
			for _, l := range strLit.FindAllStringSubmatch(c[1], -1) {
				out = append(out, workerAnswer{where, 500, `{"error":"refused","reason":"` + l[1] + `"}`, l[1]})
			}
			continue
		}
		if jsonSuccess.MatchString(call) {
			continue // a 2xx answer, not an error
		}
		bad("unresolved reason expression: " + where)
	}
	return out
}

// W3: every reason the Worker can answer a host request with is classified by
// name, so a reason added to the Worker without a client update fails here
// instead of printing as "unknown" in production.
func TestWorkerReasonsAreClassified(t *testing.T) {
	answers := workerAnswers(t)
	seen := map[string]bool{}
	for _, a := range answers {
		seen[a.want] = true
		for _, op := range []string{OpRelease, OpEnroll} {
			_, e := classify(op, a.status, []byte(a.body))
			if e == nil || e.Reason != a.want {
				t.Errorf("%s (%s %d %s): classified as %+v, want reason=%s", a.where, op, a.status, a.body, e, a.want)
			}
		}
	}
	// The extraction itself must not go vacuous: these come from each scanned
	// call form (label-do literal, policy refuse, const reason, index json error).
	for _, r := range []string{"label", "body", "age_r_too_large", "kek_missing", "audit_write", "conflict",
		"not_enrolled", "signature", "ip", "counter", "locked", "control_unreachable", "no_window",
		"expect_kek", "kek_exists", "recovery_unacked", "enroll_write",
		"internal", "not_found", "unavailable", "method", "too_large"} {
		if !seen[r] {
			t.Errorf("extraction missed %q (scanned %d answers)", r, len(answers))
		}
	}
}

// The extraction is RED on a reason expression it cannot resolve.
func TestWorkerReasonExtractionRefusesUnresolvedCalls(t *testing.T) {
	src := stripJSComments(`function handleRelease() {
  // refused(400, "commented_out")
  if (x) return refused(400, "body");
  return refused(409, pick());
}
`)
	body := funcBody(t, src, "x.js", "handleRelease")
	var bad []string
	got := extractAnswers("x.js", body, func(m string) { bad = append(bad, m) })
	if len(got) != 1 || got[0].want != "body" || len(bad) != 1 || !strings.Contains(bad[0], "unresolved reason expression") {
		t.Fatalf("answers %+v, refusals %q: want the literal body and one unresolved call (comment stripped)", got, bad)
	}
}
