package main

// The one census (Guards 1, 4, 5). It type-checks every non-test package of the
// module with go/types, so an aliased import still resolves to its real package,
// and holds the module to: one TLS dial site, no HTTP client or transport, no
// trust or verification override, exec only inside internal/luks with the four
// reviewed cryptsetup argv forms, and seams set only from test files.

import (
	"go/ast"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"testing"
)

const modulePath = "soleur/keyward-host"

// allowed lists every symbol production code may use from the network packages.
var allowed = map[string]map[string]bool{
	"crypto/tls": set("Config", "CurveID", "X25519MLKEM768", "VersionTLS13", "Conn", "DialWithDialer",
		"CertificateVerificationError", "AlertError", "ConnectionState", "Close", "SetDeadline",
		"ServerName", "RootCAs", "MinVersion", "MaxVersion", "CurvePreferences", "Time", "Version"),
	"net":      set("Dialer", "Timeout", "Deadline", "JoinHostPort", "Error", "OpError", "Op"),
	"net/http": set("NewRequest", "MethodPost", "StatusOK", "ReadResponse", "Request", "Response", "Header", "Set", "Write", "Body", "StatusCode", "Close"),
	"os/exec":  set("CommandContext", "Cmd", "Stdin", "Stdout", "ExtraFiles", "Start", "Wait", "ExitError", "ExitCode"),
}

// forbidden anywhere in production code, whatever the package rules say.
var forbidden = map[string]map[string]bool{
	"crypto/x509": set("SystemCertPool"),
	"os":          set("Setenv"),
	"os/exec":     set("Env", "Command", "LookPath"),
	"crypto/tls":  set("InsecureSkipVerify", "VerifyPeerCertificate", "VerifyConnection", "KeyLogWriter", "Dial", "Client", "Dialer"),
	"net/http":    set("Client", "Transport", "DefaultClient", "Get", "Post", "Head", "PostForm", "ProxyFromEnvironment"),
	"net":         set("Dial", "DialTCP", "DialTimeout"),
}

// testOnly functions of the module that production code must never call.
var testOnly = set("SetTestTarget", "SetTestCurves")

// seamVars may be assigned only in the named file (and in _test.go files).
var seamVars = map[string]map[string]string{
	modulePath: {"recipientSlot": "", "harden": "", "newClient": "", "stateDir": "", "runDir": "", "mapperDir": "", "cryptsetupPath": "", "bootID": "", "swapsPath": ""},
	modulePath + "/internal/wire": {"curves": "testhook.go", "roots": "testhook.go", "dialAddr": "testhook.go", "clock": "testhook.go", "attemptTimeout": "testhook.go", "dialTimeout": "testhook.go"},
}

// argvForms are the only cryptsetup argv shapes (identifiers in angle brackets).
var argvForms = []string{
	"open --test-passphrase --key-file=- <dev>",
	"luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4",
	"open --key-file=- <dev> <name>",
	"--version",
}

func set(xs ...string) map[string]bool {
	m := map[string]bool{}
	for _, x := range xs {
		m[x] = true
	}
	return m
}

type result struct {
	violations []string
	tlsDials   []string // "pkg:func"
	execSites  []string
	argv       []string
}

type checker struct {
	fset *token.FileSet
	imp  types.ImporterFrom
}

func newChecker() *checker {
	fset := token.NewFileSet()
	return &checker{fset: fset, imp: importer.ForCompiler(fset, "source", nil).(types.ImporterFrom)}
}

// check type-checks one package directory (non-test files) and audits it.
func (c *checker) check(t *testing.T, dir, path string, res *result) {
	t.Helper()
	ents, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var files []*ast.File
	for _, e := range ents {
		n := e.Name()
		if e.IsDir() || !strings.HasSuffix(n, ".go") || strings.HasSuffix(n, "_test.go") {
			continue
		}
		f, err := parser.ParseFile(c.fset, filepath.Join(dir, n), nil, parser.ParseComments)
		if err != nil {
			t.Fatal(err)
		}
		files = append(files, f)
	}
	if len(files) == 0 {
		return
	}
	info := &types.Info{Uses: map[*ast.Ident]types.Object{}, Defs: map[*ast.Ident]types.Object{}}
	conf := types.Config{Importer: c.imp}
	if _, err := conf.Check(path, c.fset, files, info); err != nil {
		t.Fatalf("type-check %s: %v", path, err)
	}
	c.audit(path, files, info, res)
}

func (c *checker) pos(n ast.Node) string {
	p := c.fset.Position(n.Pos())
	return filepath.Base(p.Filename) + ":" + strconv.Itoa(p.Line)
}

func enclosingFunc(f *ast.File, n ast.Node) string {
	name := ""
	for _, d := range f.Decls {
		if fd, ok := d.(*ast.FuncDecl); ok && fd.Pos() <= n.Pos() && n.End() <= fd.End() {
			name = fd.Name.Name
		}
	}
	return name
}

func (c *checker) audit(path string, files []*ast.File, info *types.Info, res *result) {
	bad := func(n ast.Node, msg string) {
		res.violations = append(res.violations, path+" "+c.pos(n)+": "+msg)
	}
	for _, f := range files {
		file := filepath.Base(c.fset.Position(f.Pos()).Filename)
		for _, im := range f.Imports {
			p, _ := strconv.Unquote(im.Path.Value)
			if im.Name != nil && im.Name.Name == "." {
				bad(im, "dot import of "+p)
			}
			if p == modulePath+"/internal/testkw" {
				bad(im, "production code imports internal/testkw")
			}
		}
		ast.Inspect(f, func(n ast.Node) bool {
			switch x := n.(type) {
			case *ast.Ident:
				obj := info.Uses[x]
				if obj == nil || obj.Pkg() == nil {
					return true
				}
				p, name := obj.Pkg().Path(), obj.Name()
				if forbidden[p][name] {
					bad(x, "forbidden "+p+"."+name)
				} else if al, ok := allowed[p]; ok && !al[name] {
					bad(x, "not allowlisted "+p+"."+name)
				}
				if p == "crypto/tls" && name == "DialWithDialer" {
					res.tlsDials = append(res.tlsDials, path+":"+enclosingFunc(f, x))
				}
				if p == "os/exec" && (name == "CommandContext" || name == "Command") {
					res.execSites = append(res.execSites, path+":"+enclosingFunc(f, x))
				}
				if strings.HasPrefix(p, modulePath) && testOnly[name] {
					bad(x, "test-only "+name+" called from production code")
				}
			case *ast.AssignStmt:
				for _, l := range x.Lhs {
					id, ok := l.(*ast.Ident)
					if !ok {
						continue
					}
					obj := info.Uses[id]
					if obj == nil || obj.Pkg() == nil || obj.Parent() != obj.Pkg().Scope() {
						continue
					}
					if allowedFile, ok := seamVars[obj.Pkg().Path()][obj.Name()]; ok && allowedFile != file {
						bad(x, "seam "+obj.Name()+" assigned outside tests")
					}
				}
			}
			return true
		})
		if path == modulePath+"/internal/luks" {
			res.argv = append(res.argv, argvOf(f, func(n ast.Node, m string) { bad(n, m) })...)
		}
	}
}

// argvOf returns the argv shape of every r.run([]string{...}, ...) call; any
// element other than a string literal or a bare identifier is a violation, so a
// verb cannot be assembled by concatenation.
func argvOf(f *ast.File, bad func(ast.Node, string)) []string {
	var out []string
	ast.Inspect(f, func(n ast.Node) bool {
		call, ok := n.(*ast.CallExpr)
		if !ok {
			return true
		}
		sel, ok := call.Fun.(*ast.SelectorExpr)
		if !ok || sel.Sel.Name != "run" {
			return true
		}
		if len(call.Args) == 0 {
			bad(call, "run without argv")
			return true
		}
		lit, ok := call.Args[0].(*ast.CompositeLit)
		if !ok {
			bad(call, "cryptsetup argv is not a literal slice")
			return true
		}
		var parts []string
		for _, el := range lit.Elts {
			switch e := el.(type) {
			case *ast.BasicLit:
				s, _ := strconv.Unquote(e.Value)
				parts = append(parts, s)
			case *ast.Ident:
				parts = append(parts, "<"+e.Name+">")
			default:
				bad(el, "cryptsetup argv element is not a literal or identifier")
				parts = append(parts, "<expr>")
			}
		}
		shape := strings.Join(parts, " ")
		known := false
		for _, f := range argvForms {
			known = known || f == shape
		}
		if !known {
			bad(call, "unreviewed cryptsetup argv: "+shape)
		}
		out = append(out, shape)
		return true
	})
	return out
}

func modulePackages(t *testing.T) map[string]string {
	pkgs := map[string]string{}
	filepath.WalkDir(".", func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() && (d.Name() == "testdata" || strings.HasPrefix(d.Name(), ".")) && p != "." {
			return filepath.SkipDir
		}
		if d.IsDir() {
			ip := modulePath
			if p != "." {
				ip += "/" + filepath.ToSlash(p)
			}
			pkgs[p] = ip
		}
		return nil
	})
	return pkgs
}

func TestCensus(t *testing.T) {
	c := newChecker()
	res := &result{}
	n := 0
	for dir, ip := range modulePackages(t) {
		if ip == modulePath+"/internal/testkw" {
			continue
		}
		c.check(t, dir, ip, res)
		n++
	}
	if n < 6 {
		t.Fatalf("census checked %d packages, want >= 6", n)
	}
	for _, v := range res.violations {
		t.Error(v)
	}
	// M6: exactly one TLS dial, inside wire.dial.
	if len(res.tlsDials) != 1 || res.tlsDials[0] != modulePath+"/internal/wire:dial" {
		t.Errorf("tls dial sites %v, want exactly [internal/wire:dial]", res.tlsDials)
	}
	// Guard 5 M3: exactly one exec site, inside luks.run.
	if len(res.execSites) != 1 || res.execSites[0] != modulePath+"/internal/luks:run" {
		t.Errorf("exec sites %v, want exactly [internal/luks:run]", res.execSites)
	}
	// Guard 5 M4: every reviewed argv form is present.
	got := append([]string(nil), res.argv...)
	sort.Strings(got)
	want := append([]string(nil), argvForms...)
	sort.Strings(want)
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Errorf("argv forms %v, want %v", got, want)
	}
}

// M7 control row: a fixture package holding each bypass shape must be RED, row by row.
func TestCensusCatchesBypassShapes(t *testing.T) {
	c := newChecker()
	res := &result{}
	c.check(t, filepath.Join("testdata", "census-bypass"), "bypass", res)
	all := strings.Join(res.violations, "\n")
	for _, want := range []string{
		"forbidden net/http.Get", "forbidden net/http.Client", "forbidden crypto/tls.Dial",
		"forbidden crypto/tls.InsecureSkipVerify", "forbidden crypto/x509.SystemCertPool",
		"forbidden os.Setenv", "forbidden os/exec.Command", "forbidden net.DialTCP",
		"forbidden crypto/tls.VerifyPeerCertificate", "forbidden net/http.Transport",
	} {
		if !strings.Contains(all, want) {
			t.Errorf("census missed %q in the bypass fixture; got:\n%s", want, all)
		}
	}
	if len(res.execSites) == 0 {
		t.Error("exec site in the fixture not recorded")
	}
}

// Guard 4 M3: a removal verb, even assembled by concatenation, is RED.
func TestCensusRefusesUnreviewedArgv(t *testing.T) {
	src := `package luks
type R struct{}
func (R) run(a []string, b, c, d []byte) {}
func f(r R, dev string) {
	r.run([]string{"luksKillSlot", dev, "1"}, nil, nil, nil)
	r.run([]string{"luks" + "KillSlot", dev}, nil, nil, nil)
	args := []string{"open"}
	r.run(args, nil, nil, nil)
}`
	f, err := parser.ParseFile(token.NewFileSet(), "x.go", src, 0)
	if err != nil {
		t.Fatal(err)
	}
	var msgs []string
	argvOf(f, func(_ ast.Node, m string) { msgs = append(msgs, m) })
	joined := strings.Join(msgs, "\n")
	for _, want := range []string{"unreviewed cryptsetup argv: luksKillSlot <dev> 1", "not a literal or identifier", "not a literal slice"} {
		if !strings.Contains(joined, want) {
			t.Errorf("missing %q in %v", want, msgs)
		}
	}
}
