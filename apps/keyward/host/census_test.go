package main

// The one census (Guards 1, 4, 5). It type-checks every non-test package of the
// module with go/types, so an aliased import still resolves to its real package,
// and holds the module to: one TLS dial site, no HTTP client or transport, no
// trust or verification override, exec only inside internal/luks with the three
// reviewed cryptsetup argv forms, the Runner's own path and run's args passed
// whole, a raw net.Dialer only in wire.dial, imports only from allowedImports,
// no escape hatch (reflect, unsafe, cgo, assembly, go:linkname, go:debug, a
// go.mod replace or godebug line, any raw syscall but harden's prctl, a symlink
// in the module tree), no file whose membership differs between the linux/amd64
// and linux/arm64 builds (each with its own tool tags), and seams that start at
// their reviewed values and are written only by tests.

import (
	"fmt"
	"go/ast"
	"go/build"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"unicode"
)

const modulePath = "soleur/keyward-host"

// allowed lists every symbol production code may use from these packages, and
// nothing more: TestCensus fails on an entry production no longer uses.
var allowed = map[string]map[string]bool{
	"crypto/tls": set("Config", "CurveID", "X25519MLKEM768", "VersionTLS13", "Conn", "DialWithDialer",
		"CertificateVerificationError", "ConnectionState", "Close", "SetDeadline",
		"ServerName", "RootCAs", "MinVersion", "CurvePreferences"),
	"net":      set("Dialer", "Timeout", "Deadline", "JoinHostPort", "Error", "OpError", "Op"),
	"net/http": set("NewRequest", "MethodPost", "StatusOK", "ReadResponse", "Header", "Set", "Write", "Body", "StatusCode", "Close"),
	"os/exec":  set("CommandContext", "Stdin", "ExtraFiles", "Start", "Wait", "ExitError"),
	// Exactly what harden_linux.go (rlimit, prctl, mlockall) and internal/state
	// (flock, the owner of a directory) use.
	"syscall": set("Setrlimit", "RLIMIT_CORE", "Rlimit", "Cur", "Max", "RawSyscall", "SYS_PRCTL",
		"PR_SET_DUMPABLE", "Mlockall", "MCL_CURRENT", "MCL_FUTURE",
		"Flock", "LOCK_EX", "LOCK_NB", "LOCK_UN", "EINTR", "EWOULDBLOCK", "Stat_t", "Uid"),
}

// perPackage narrows a package's use of a standard package further (U19: the
// only file plumbing internal/luks has is the pipes it hands cryptsetup).
var perPackage = map[string]map[string]map[string]bool{
	// ExitCode is (*os.ProcessState).ExitCode, promoted through exec.ExitError.
	modulePath + "/internal/luks": {"os": set("Pipe", "File", "Close", "Write", "ExitCode")},
}

// forbidden anywhere in production code, whatever the package rules say.
var forbidden = map[string]map[string]bool{
	"crypto/x509": set("SystemCertPool"),
	"os":          set("Setenv", "StartProcess"),
	"os/exec":     set("Env", "Command", "LookPath"),
	"crypto/tls":  set("InsecureSkipVerify", "VerifyPeerCertificate", "VerifyConnection", "KeyLogWriter", "Dial", "Client", "Dialer"),
	"net/http":    set("Client", "Transport", "DefaultClient", "Get", "Post", "Head", "PostForm", "ProxyFromEnvironment"),
	"net":         set("Dial", "DialTCP", "DialTimeout"),
	"syscall":     set("Exec", "ForkExec", "StartProcess", "Socket", "Connect", "Setenv", "Syscall", "Syscall6", "RawSyscall6"),
}

// trustWriters may change a certificate pool only in internal/wire/roots.go (W11).
var trustWriters = set("AppendCertsFromPEM", "AddCert", "AddCertWithConstraint")

// deniedImports are escape hatches from the type system or the census, and
// network protocols the module never speaks. Only a direct import counts.
var deniedImports = set("C", "reflect", "unsafe", "plugin", "log/syslog", "net/smtp", "net/rpc", "net/textproto")

// allowedImports is every package production code may import, and nothing more:
// a package that runs a process or opens a socket itself (net/http/cgi, go/build,
// golang.org/x/sys/unix, filippo.io/age/plugin) or a testdata package is outside
// it, so the symbol rules above cannot be routed around by a new import path.
// TestCensus fails on an entry production no longer imports.
var allowedImports = set("bufio", "bytes", "context", "crypto/ed25519", "crypto/rand", "crypto/sha256",
	"crypto/tls", "crypto/x509", "embed", "encoding/base64", "encoding/hex", "encoding/json", "encoding/pem",
	"errors", "filippo.io/age", "filippo.io/age/armor", "flag", "fmt", "io", "io/fs", "net", "net/http", "os",
	"os/exec", "path/filepath", "regexp", "runtime", "strconv", "strings", "syscall", "time",
	modulePath+"/internal/enroll", modulePath+"/internal/luks", modulePath+"/internal/state",
	modulePath+"/internal/unlock", modulePath+"/internal/wire")

// nonGoSource is any file the go tool would compile or link besides Go source.
var nonGoSource = set(".s", ".S", ".sx", ".syso", ".c", ".cc", ".cpp", ".cxx", ".h", ".hh", ".hpp", ".m", ".f", ".F", ".for", ".f90", ".swig", ".swigcxx")

// testOnly functions of the module that production code must never call.
var testOnly = set("SetTestTarget")

// seamVars may be written only by the named "file:func" (and by _test.go
// files); "" means by no production code at all.
var seamVars = map[string]map[string]string{
	modulePath: {"recipientSlot": "", "harden": "", "newClient": "", "stateDir": "", "runDir": "", "mapperDir": "",
		"cryptsetupPath": "", "bootID": "", "swapsPath": ""},
	modulePath + "/internal/state": {"syncFile": "", "syncDir": ""},
	modulePath + "/internal/wire": {"curves": "", "roots": "testhook.go:SetTestTarget", "dialAddr": "testhook.go:SetTestTarget",
		"attemptTimeout": "testhook.go:SetTestTarget", "dialTimeout": "testhook.go:SetTestTarget"},
}

// argvForms are the only cryptsetup argv shapes (identifiers in angle brackets).
var argvForms = []string{
	"open --test-passphrase --key-file=- <dev>",
	"luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4",
	"open --key-file=- <dev> <name>",
}

// target is a build context for goos/goarch with that target's own tool tags
// (build.sh pins GOAMD64=v1 and GOARM64=v8.0), not the host's: a file tagged
// arm64.v8.0 must be in the arm64 set even when the census runs on amd64.
func target(goos, goarch string) build.Context {
	c := build.Default
	c.GOOS, c.GOARCH, c.CgoEnabled = goos, goarch, false
	c.ToolTags = nil
	for _, tag := range build.Default.ToolTags {
		if strings.HasPrefix(tag, "goexperiment.") {
			c.ToolTags = append(c.ToolTags, tag)
		}
	}
	switch goarch {
	case "amd64":
		c.ToolTags = append(c.ToolTags, "amd64.v1")
	case "arm64":
		c.ToolTags = append(c.ToolTags, "arm64.v8.0")
	}
	return c
}

// linuxAmd64 and linuxArm64 are the shipped targets. The census audits the
// linux/amd64 file set, so a file whose linux/arm64 membership differs (an
// _arm64.go file, a GOARCH or arm64.v8.0 build tag) would ship code the census
// never read: it is refused.
var linuxAmd64, linuxArm64 = target("linux", "amd64"), target("linux", "arm64")

// builds are the file sets the census type-checks: the linux target, and any
// other OS so a file excluded from linux (harden_other.go) is audited too.
var builds = []build.Context{linuxAmd64, target("darwin", "arm64")}

// seamInit is the reviewed starting value of every seam in seamVars, as its
// whitespace-normalised source text: a seam that starts elsewhere ("/tmp/cs",
// a no-op harden or fsync) passes every use check. TestCensus requires the same
// keys as seamVars and every entry declared exactly once.
var seamInit = map[string]map[string]string{
	modulePath: {"recipientSlot": "embeddedRecipient", "harden": "hardenProcess", "newClient": "wire.NewClient",
		"cryptsetupPath": "luks.DefaultPath", "swapsPath": `"/proc/swaps"`, "stateDir": "state.DefaultDir",
		"runDir": "enroll.DefaultRunDir", "mapperDir": "unlock.MapperDir", "bootID": "unlock.ReadBootID"},
	modulePath + "/internal/state": {"syncFile": "func(f *os.File) error { return f.Sync() }",
		"syncDir": "func(d *os.File) error { return d.Sync() }"},
	modulePath + "/internal/wire": {"curves": "[]tls.CurveID{tls.X25519MLKEM768}", "roots": "embeddedRoots()",
		"dialAddr": `""`, "dialTimeout": "10 * time.Second", "attemptTimeout": "30 * time.Second"},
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
	used       map[string]bool // "pkg.Name" of allowlisted symbols in use
	imports    map[string]bool // allowlisted import paths in use
	seams      map[string]int  // "pkg.name" of seams declared
	seen       map[string]bool
}

func (r *result) bad(v string) {
	if r.seen == nil {
		r.seen = map[string]bool{}
	}
	if !r.seen[v] {
		r.seen[v] = true
		r.violations = append(r.violations, v)
	}
}

type checker struct {
	fset *token.FileSet
	imp  types.ImporterFrom
	mu   sync.Mutex
}

// sharedChecker is built once: its source importer caches every standard
// package it type-checks, so the census tests parse the standard library once (C6).
var sharedChecker = sync.OnceValue(func() *checker {
	fset := token.NewFileSet()
	return &checker{fset: fset, imp: importer.ForCompiler(fset, "source", nil).(types.ImporterFrom)}
})

// check type-checks one package directory (non-test files) under every build
// and audits it. Sites (dials, exec, argv) are recorded from the linux build only.
func (c *checker) check(t *testing.T, dir, path string, res *result) {
	t.Helper()
	c.mu.Lock()
	defer c.mu.Unlock()
	if res.seen == nil {
		res.seen = map[string]bool{} // shared with the other builds' results below
	}
	ents, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	matched := map[string]bool{}
	var goFiles []string
	defer func() {
		for _, n := range goFiles {
			a, err1 := linuxAmd64.MatchFile(dir, n)
			b, err2 := linuxArm64.MatchFile(dir, n)
			if err1 != nil || err2 != nil {
				t.Errorf("%s %s: build constraints: %v %v", path, n, err1, err2)
			} else if a != b {
				res.bad(path + " " + n + ": linux/amd64 and linux/arm64 builds differ on this file")
			}
		}
	}()
	for _, e := range ents {
		n := e.Name()
		if e.IsDir() {
			continue
		}
		if nonGoSource[filepath.Ext(n)] {
			res.bad(path + " " + n + ": non-Go source file")
		}
		if strings.HasSuffix(n, ".go") && !strings.HasSuffix(n, "_test.go") {
			goFiles = append(goFiles, n)
		}
	}
	for i, ctx := range builds {
		var files []*ast.File
		for _, n := range goFiles {
			if ok, err := ctx.MatchFile(dir, n); err != nil {
				t.Fatal(err)
			} else if !ok {
				continue
			}
			matched[n] = true
			f, err := parser.ParseFile(c.fset, filepath.Join(dir, n), nil, parser.ParseComments)
			if err != nil {
				t.Fatal(err)
			}
			files = append(files, f)
		}
		if len(files) == 0 {
			continue
		}
		info := &types.Info{Uses: map[*ast.Ident]types.Object{}, Defs: map[*ast.Ident]types.Object{},
			Selections: map[*ast.SelectorExpr]*types.Selection{}, Types: map[ast.Expr]types.TypeAndValue{}}
		conf := types.Config{Importer: c.imp, FakeImportC: true}
		if _, err := conf.Check(path, c.fset, files, info); err != nil {
			t.Fatalf("type-check %s (%s): %v", path, ctx.GOOS, err)
		}
		sites := res
		if i > 0 {
			sites = &result{seen: res.seen}
		}
		c.audit(path, files, info, sites)
		if i > 0 {
			for _, v := range sites.violations {
				res.violations = append(res.violations, v)
			}
		}
	}
	for _, n := range goFiles {
		if !matched[n] {
			res.bad(path + " " + n + ": excluded from every audited build")
		}
	}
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

// writeOf reports whether the expression at stack[len-1] is written: assigned
// (directly, through an index, field, slice or dereference), incremented, its
// address taken, a method called on it, or passed first to copy/clear/append.
func writeOf(stack []ast.Node, info *types.Info) (bool, string) {
	i := len(stack) - 1
	cur := stack[i]
	for i > 0 {
		p := stack[i-1]
		switch x := p.(type) {
		case *ast.ParenExpr, *ast.StarExpr:
		case *ast.IndexExpr:
			if x.X != cur {
				return false, ""
			}
		case *ast.SliceExpr:
			if x.X != cur {
				return false, ""
			}
		case *ast.SelectorExpr:
			if x.X != cur {
				return false, ""
			}
			if s := info.Selections[x]; s != nil && s.Kind() != types.FieldVal {
				if i > 1 {
					if call, ok := stack[i-2].(*ast.CallExpr); ok && call.Fun == x {
						return true, "method call " + x.Sel.Name
					}
				}
				return true, "method value " + x.Sel.Name
			}
		default:
			goto top
		}
		cur = p
		i--
	}
top:
	if i == 0 {
		return false, ""
	}
	switch x := stack[i-1].(type) {
	case *ast.AssignStmt:
		for _, l := range x.Lhs {
			if l == cur {
				return true, "assigned"
			}
		}
	case *ast.IncDecStmt:
		return true, "incremented"
	case *ast.UnaryExpr:
		if x.Op == token.AND {
			return true, "address taken"
		}
	case *ast.RangeStmt:
		if x.Tok == token.ASSIGN && (x.Key == cur || x.Value == cur) {
			return true, "range-assigned"
		}
	case *ast.CallExpr:
		if id, ok := x.Fun.(*ast.Ident); ok && len(x.Args) > 0 && x.Args[0] == cur {
			if b, ok := info.Uses[id].(*types.Builtin); ok && (b.Name() == "copy" || b.Name() == "clear" || b.Name() == "append") {
				return true, "passed to " + b.Name()
			}
		}
	}
	return false, ""
}

func (c *checker) audit(path string, files []*ast.File, info *types.Info, res *result) {
	for _, f := range files {
		file := filepath.Base(c.fset.Position(f.Pos()).Filename)
		bad := func(n ast.Node, msg string) { res.bad(path + " " + c.pos(n) + ": " + msg) }
		for _, cg := range f.Comments {
			for _, cm := range cg.List {
				if strings.HasPrefix(cm.Text, "//go:linkname") {
					bad(cm, "go:linkname directive")
				}
				if strings.HasPrefix(cm.Text, "//go:debug") && !(path == modulePath && file == "main.go" && cm.Text == "//go:debug tlsmlkem=1") {
					bad(cm, "go:debug directive")
				}
			}
		}
		for _, im := range f.Imports {
			p, _ := strconv.Unquote(im.Path.Value)
			if im.Name != nil && im.Name.Name == "." {
				bad(im, "dot import of "+p)
			}
			if p == modulePath+"/internal/testkw" {
				bad(im, "production code imports internal/testkw")
			}
			if deniedImports[p] {
				bad(im, "denied import "+p)
			} else if !allowedImports[p] {
				bad(im, "unreviewed import "+p)
			} else {
				if res.imports == nil {
					res.imports = map[string]bool{}
				}
				res.imports[p] = true
			}
		}
		// Every identifier used as the function of a call.
		callFun := map[*ast.Ident]bool{}
		ast.Inspect(f, func(n ast.Node) bool {
			if call, ok := n.(*ast.CallExpr); ok {
				fun := ast.Unparen(call.Fun)
				switch x := fun.(type) {
				case *ast.Ident:
					callFun[x] = true
				case *ast.SelectorExpr:
					callFun[x.Sel] = true
				}
			}
			return true
		})
		var stack []ast.Node
		ast.Inspect(f, func(n ast.Node) bool {
			if n == nil {
				stack = stack[:len(stack)-1]
				return true
			}
			stack = append(stack, n)
			switch x := n.(type) {
			case *ast.Ident:
				c.auditIdent(path, file, f, x, stack, info, callFun, res, bad)
			case *ast.SelectorExpr:
				if path == modulePath+"/internal/luks" && x.Sel.Name == "run" && !callFun[x.Sel] {
					bad(x, "method value of run (only a direct call is reviewed)")
				}
			case *ast.CompositeLit:
				if path == modulePath+"/internal/luks" && isRunner(info.TypeOf(x)) && len(x.Elts) > 0 && enclosingFunc(f, x) != "New" {
					bad(x, "Runner literal sets fields outside New")
				}
			case *ast.CallExpr:
				c.auditExecPath(path, f, x, info, bad)
			}
			return true
		})
		if path == modulePath+"/internal/luks" {
			res.argv = append(res.argv, argvOf(f, func(n ast.Node, m string) { bad(n, m) })...)
		}
		if _, ok := seamInit[path]; ok {
			c.auditSeamInit(path, f, res, bad)
		}
	}
}

// auditSeamInit holds each seam of path to its reviewed starting value.
func (c *checker) auditSeamInit(path string, f *ast.File, res *result, bad func(ast.Node, string)) {
	src, err := os.ReadFile(c.fset.Position(f.Pos()).Filename)
	if err != nil {
		bad(f, "unreadable source: "+err.Error())
		return
	}
	text := func(n ast.Node) string {
		return strings.Join(strings.Fields(string(src[c.fset.Position(n.Pos()).Offset:c.fset.Position(n.End()).Offset])), " ")
	}
	for _, d := range f.Decls {
		g, ok := d.(*ast.GenDecl)
		if !ok || g.Tok != token.VAR {
			continue
		}
		for _, sp := range g.Specs {
			vs := sp.(*ast.ValueSpec)
			for i, n := range vs.Names {
				want, ok := seamInit[path][n.Name]
				if !ok {
					continue
				}
				if res.seams == nil {
					res.seams = map[string]int{}
				}
				res.seams[path+"."+n.Name]++
				got := "(none)"
				if len(vs.Values) == len(vs.Names) {
					got = text(vs.Values[i])
				}
				if got != want {
					bad(n, "seam "+n.Name+" starts as "+got+", want "+want)
				}
			}
		}
	}
}

// enclosingFuncDecl is the top-level function declaration holding n.
func enclosingFuncDecl(f *ast.File, n ast.Node) *ast.FuncDecl {
	for _, d := range f.Decls {
		if fd, ok := d.(*ast.FuncDecl); ok && fd.Pos() <= n.Pos() && n.End() <= fd.End() {
			return fd
		}
	}
	return nil
}

func isRunner(t types.Type) bool {
	n, ok := t.(*types.Named)
	return ok && n.Obj().Name() == "Runner" && n.Obj().Pkg() != nil && n.Obj().Pkg().Path() == modulePath+"/internal/luks"
}

// auditExecPath requires the program cryptsetup runs to be the Runner's own
// path field (C5): set only by luks.New, whose callers pass a constant or a seam.
func (c *checker) auditExecPath(path string, f *ast.File, call *ast.CallExpr, info *types.Info, bad func(ast.Node, string)) {
	fn := typeutilCallee(info, call)
	if fn == nil || fn.Pkg() == nil {
		return
	}
	switch {
	case fn.Pkg().Path() == "os/exec" && fn.Name() == "CommandContext":
		ok := false
		if len(call.Args) >= 2 {
			if sel, isSel := call.Args[1].(*ast.SelectorExpr); isSel && sel.Sel.Name == "path" {
				if s := info.Selections[sel]; s != nil && s.Kind() == types.FieldVal && isRunner(derefType(s.Recv())) {
					ok = true
				}
			}
		}
		if !ok {
			bad(call, "cryptsetup path is not Runner.path")
		}
		// The argv is run's first parameter, passed whole and used nowhere else
		// in run, so the forms argvOf checks at run's callers are what executes.
		argOK := false
		if id, isID := ast.Unparen(call.Args[len(call.Args)-1]).(*ast.Ident); len(call.Args) == 3 && call.Ellipsis.IsValid() && isID {
			obj := info.Uses[id]
			fd := enclosingFuncDecl(f, call)
			if obj != nil && fd != nil && fd.Name.Name == "run" && fd.Recv != nil && len(fd.Type.Params.List) > 0 &&
				len(fd.Type.Params.List[0].Names) > 0 && info.Defs[fd.Type.Params.List[0].Names[0]] == obj {
				uses := 0
				for _, o := range info.Uses {
					if o == obj {
						uses++
					}
				}
				argOK = uses == 1
			}
		}
		if !argOK {
			bad(call, "cryptsetup argv is not Runner.run's args parameter, passed whole")
		}
	case fn.Pkg().Path() == modulePath+"/internal/luks" && fn.Name() == "New" && path == modulePath+"/internal/luks":
		bad(call, "luks.New called inside internal/luks (a wrapper would take any path)")
	case fn.Pkg().Path() == modulePath+"/internal/luks" && fn.Name() == "New":
		ok := false
		if len(call.Args) == 1 {
			switch a := call.Args[0].(type) {
			case *ast.Ident:
				obj := info.Uses[a]
				_, seam := seamVars[path][a.Name]
				ok = a.Name == "cryptsetupPath" && seam && obj != nil && obj.Parent() == obj.Pkg().Scope()
			case *ast.SelectorExpr:
				ok = a.Sel.Name == "DefaultPath" && info.Uses[a.Sel] != nil && info.Uses[a.Sel].Pkg().Path() == modulePath+"/internal/luks"
			}
		}
		if !ok {
			bad(call, "luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam")
		}
	}
}

// isDumpablePrctl reports whether the RawSyscall identifier at stack's top is
// the function of syscall.RawSyscall(syscall.SYS_PRCTL, syscall.PR_SET_DUMPABLE, 0, 0)
// in the root package's harden_linux.go.
func isDumpablePrctl(path, file string, x *ast.Ident, stack []ast.Node, info *types.Info) bool {
	if path != modulePath || file != "harden_linux.go" || len(stack) < 3 {
		return false
	}
	sel, ok := stack[len(stack)-2].(*ast.SelectorExpr)
	if !ok || sel.Sel != x {
		return false
	}
	call, ok := stack[len(stack)-3].(*ast.CallExpr)
	if !ok || call.Fun != sel || len(call.Args) != 4 {
		return false
	}
	isSyscall := func(e ast.Expr, name string) bool {
		s, ok := e.(*ast.SelectorExpr)
		return ok && s.Sel.Name == name && info.Uses[s.Sel] != nil && info.Uses[s.Sel].Pkg() != nil &&
			info.Uses[s.Sel].Pkg().Path() == "syscall"
	}
	isZero := func(e ast.Expr) bool {
		l, ok := e.(*ast.BasicLit)
		return ok && l.Kind == token.INT && l.Value == "0"
	}
	return isSyscall(call.Args[0], "SYS_PRCTL") && isSyscall(call.Args[1], "PR_SET_DUMPABLE") &&
		isZero(call.Args[2]) && isZero(call.Args[3])
}

func derefType(t types.Type) types.Type {
	if p, ok := t.(*types.Pointer); ok {
		return p.Elem()
	}
	return t
}

// typeutilCallee returns the function or method a call statically invokes.
func typeutilCallee(info *types.Info, call *ast.CallExpr) *types.Func {
	switch x := ast.Unparen(call.Fun).(type) {
	case *ast.Ident:
		fn, _ := info.Uses[x].(*types.Func)
		return fn
	case *ast.SelectorExpr:
		fn, _ := info.Uses[x.Sel].(*types.Func)
		return fn
	}
	return nil
}

func (c *checker) auditIdent(path, file string, f *ast.File, x *ast.Ident, stack []ast.Node, info *types.Info, callFun map[*ast.Ident]bool, res *result, bad func(ast.Node, string)) {
	obj := info.Uses[x]
	if obj == nil || obj.Pkg() == nil {
		return
	}
	p, name := obj.Pkg().Path(), obj.Name()
	if forbidden[p][name] {
		bad(x, "forbidden "+p+"."+name)
	} else if al, ok := allowed[p]; ok && !al[name] {
		bad(x, "not allowlisted "+p+"."+name)
	} else if ok {
		if res.used == nil {
			res.used = map[string]bool{}
		}
		res.used[p+"."+name] = true
	}
	if pa, ok := perPackage[path][p]; ok && !pa[name] {
		bad(x, "not allowlisted in "+path+": "+p+"."+name)
	}
	if p == "net" && name == "Dialer" && !(path == modulePath+"/internal/wire" && enclosingFunc(f, x) == "dial") {
		bad(x, "net.Dialer outside internal/wire dial")
	}
	if p == "crypto/x509" && trustWriters[name] && !(path == modulePath+"/internal/wire" && file == "roots.go") {
		bad(x, "trust pool changed outside internal/wire/roots.go: "+name)
	}
	if (p == "crypto/tls" && name == "DialWithDialer") || (p == "os/exec" && (name == "CommandContext" || name == "Command")) ||
		(p == modulePath+"/internal/luks" && name == "New") {
		if !callFun[x] {
			bad(x, "function value of "+p+"."+name)
		}
	}
	// RawSyscall is allowlisted for one call: prctl(PR_SET_DUMPABLE, 0) in harden_linux.go.
	if p == "syscall" && name == "RawSyscall" && !isDumpablePrctl(path, file, x, stack, info) {
		bad(x, "syscall.RawSyscall other than prctl(PR_SET_DUMPABLE, 0) in harden_linux.go")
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
	if v, ok := obj.(*types.Var); ok && !v.IsField() && obj.Parent() == obj.Pkg().Scope() {
		if writer, ok := seamVars[p][name]; ok {
			if w, how := writeOf(stack, info); w && (writer == "" || writer != file+":"+enclosingFunc(f, x) || p != path) {
				bad(x, "seam "+name+" written outside tests ("+how+")")
			}
		}
	}
	if v, ok := obj.(*types.Var); ok && v.IsField() && name == "path" && p == modulePath+"/internal/luks" {
		// A field is written through its selector: start the walk there.
		st := stack
		if n := len(st); n > 1 {
			if sel, ok := st[n-2].(*ast.SelectorExpr); ok && sel.Sel == x {
				st = st[:n-1]
			}
		}
		if w, how := writeOf(st, info); w {
			bad(x, "Runner.path written ("+how+"); only luks.New sets it")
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
	err := filepath.WalkDir(".", func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.Type()&fs.ModeSymlink != 0 {
			// A symlinked directory is built but WalkDir does not enter it.
			t.Errorf("symlink in the module tree: %s", p)
			return nil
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
	if err != nil {
		t.Fatal(err)
	}
	return pkgs
}

func TestCensus(t *testing.T) {
	c := sharedChecker()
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
	// go.mod may not redirect a module or change a runtime default.
	mod, err := os.ReadFile("go.mod")
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range goModDirectives(mod) {
		t.Error(v)
	}
	// Every seam starts at a reviewed value, declared once, and seamInit covers seamVars.
	for p, names := range seamVars {
		for name := range names {
			if _, ok := seamInit[p][name]; !ok {
				t.Errorf("seam %s.%s has no reviewed starting value in seamInit", p, name)
			}
		}
	}
	for p, names := range seamInit {
		for name := range names {
			if _, ok := seamVars[p][name]; !ok {
				t.Errorf("seamInit %s.%s is not a seam in seamVars", p, name)
			}
			if n := res.seams[p+"."+name]; n != 1 {
				t.Errorf("seam %s.%s declared %d times, want 1", p, name, n)
			}
		}
	}
	for _, v := range res.violations {
		t.Error(v)
	}
	// The allowlists are exact: no entry outlives its last use.
	for p := range allowedImports {
		if !res.imports[p] {
			t.Errorf("allowedImports entry %s is unused by production code: remove it", p)
		}
	}
	for p, names := range allowed {
		for name := range names {
			if !res.used[p+"."+name] {
				t.Errorf("allowlist entry %s.%s is unused by production code: remove it", p, name)
			}
		}
	}
	// M6: exactly one TLS dial, inside wire.dial.
	if len(res.tlsDials) != 1 || res.tlsDials[0] != modulePath+"/internal/wire:dial" {
		t.Errorf("tls dial sites %v, want exactly [internal/wire:dial]", res.tlsDials)
	}
	// Guard 5 M3: exactly one exec site, inside luks.run.
	if len(res.execSites) != 1 || res.execSites[0] != modulePath+"/internal/luks:run" {
		t.Errorf("exec sites %v, want exactly [internal/luks:run]", res.execSites)
	}
	// Guard 5 M4: every reviewed argv form is present, and no other.
	got := append([]string(nil), res.argv...)
	sort.Strings(got)
	want := append([]string(nil), argvForms...)
	sort.Strings(want)
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Errorf("argv forms %v, want %v", got, want)
	}
}

// goModDirectives reports every go.mod directive that redirects a module or
// changes a runtime default, in its single-line and block forms ("replace(").
func goModDirectives(mod []byte) []string {
	var out []string
	for i, l := range strings.Split(string(mod), "\n") {
		f := strings.FieldsFunc(l, func(r rune) bool { return unicode.IsSpace(r) || r == '(' })
		if len(f) > 0 && (f[0] == "replace" || f[0] == "godebug" || f[0] == "toolchain") {
			out = append(out, fmt.Sprintf("go.mod:%d: %s directive", i+1, f[0]))
		}
	}
	return out
}

func TestGoModDirectives(t *testing.T) {
	mod := "module m\n\ngo 1.27.5\nreplace a => b v1\nreplace(\n\ta => b v1\n)\ngodebug(\n\ttlsmlkem=0\n)\ngodebug tlsmlkem=0\ntoolchain go1.27.5\nrequire x v1\n"
	want := []string{"go.mod:4: replace directive", "go.mod:5: replace directive", "go.mod:8: godebug directive",
		"go.mod:11: godebug directive", "go.mod:12: toolchain directive"}
	if got := goModDirectives([]byte(mod)); !reflect.DeepEqual(got, want) {
		t.Fatalf("got %q, want %q", got, want)
	}
}

// M7 control rows: fixture packages holding each bypass shape must be RED, row
// by row, each on the exact violation message.
func TestCensusCatchesBypassShapes(t *testing.T) {
	c := sharedChecker()
	for _, tc := range []struct {
		dir, path string
		want      []string
	}{
		{"census-bypass", "bypass", []string{
			"bypass.go:15: forbidden net/http.Get",
			"bypass.go:16: forbidden net/http.Client",
			"bypass.go:16: forbidden net/http.Transport",
			"bypass.go:17: forbidden crypto/tls.Dial",
			"bypass.go:17: forbidden crypto/tls.InsecureSkipVerify",
			"bypass.go:17: forbidden crypto/tls.VerifyPeerCertificate",
			"bypass.go:18: forbidden crypto/x509.SystemCertPool",
			"bypass.go:19: forbidden os.Setenv",
			"bypass.go:20: forbidden os/exec.Command",
			"bypass.go:21: forbidden net.DialTCP",
		}},
		{"census-bypass/escape", "escape", []string{
			"escape.go:5: denied import C",
			"escape.go:8: denied import net/textproto",
			"escape.go:10: denied import plugin",
			"escape.go:11: denied import reflect",
			"escape.go:13: denied import unsafe",
			"escape.go:16: go:linkname directive",
			"escape.go:22: forbidden os.StartProcess",
			"escape.go:23: forbidden syscall.Exec",
			"escape.go:24: forbidden syscall.ForkExec",
			"escape.go:25: forbidden syscall.Socket",
			"escape.go:26: forbidden syscall.Connect",
			"escape.go:27: forbidden syscall.Setenv",
			"escape.go:28: not allowlisted syscall.Kill",
			"escape stub.s: non-Go source file",
			"escape stub.syso: non-Go source file",
			"escape ignored.go: excluded from every audited build",
			"hatch.go:4: unreviewed import go/build",
			"hatch.go:5: unreviewed import net/http/cgi",
			"hatch.go:12: syscall.RawSyscall other than prctl(PR_SET_DUMPABLE, 0) in harden_linux.go",
			"hatch.go:13: syscall.RawSyscall other than prctl(PR_SET_DUMPABLE, 0) in harden_linux.go",
			"dialvia.go:1: go:debug directive",
			"dialvia.go:19: net.Dialer outside internal/wire dial",
		}},
		{"census-bypass/values", "values", []string{
			"values.go:12: function value of crypto/tls.DialWithDialer",
			"values.go:13: function value of os/exec.CommandContext",
			"values.go:19: trust pool changed outside internal/wire/roots.go: AppendCertsFromPEM",
			"values.go:20: trust pool changed outside internal/wire/roots.go: AddCert",
		}},
		{"census-bypass/wire", modulePath + "/internal/wire", []string{
			"testhook.go:12: seam roots written outside tests (assigned)",
			"seams.go:19: seam dialAddr written outside tests (assigned)",
			"seams.go:20: seam curves written outside tests (address taken)",
			"seams.go:22: seam curves written outside tests (assigned)",
			"seams.go:23: seam attemptTimeout written outside tests (incremented)",
			"seams.go:24: seam roots written outside tests (method call AddCert)",
			"seams.go:25: seam curves written outside tests (passed to copy)",
			"seams.go:26: seam dialTimeout written outside tests (address taken)",
			"seams.go:28: seam roots written outside tests (method value AppendCertsFromPEM)",
			"seams.go:24: trust pool changed outside internal/wire/roots.go: AddCert",
			"seams.go:28: trust pool changed outside internal/wire/roots.go: AppendCertsFromPEM",
			"seams.go:11: seam roots starts as x509.NewCertPool(), want embeddedRoots()",
			"seams.go:13: seam attemptTimeout starts as time.Second, want 30 * time.Second",
			"seams.go:14: seam dialTimeout starts as time.Second, want 10 * time.Second",
		}},
		{"census-bypass/luks", modulePath + "/internal/luks", []string{
			"luks.go:20: not allowlisted in " + modulePath + "/internal/luks: os.WriteFile",
			"luks.go:24: Runner literal sets fields outside New",
			"luks.go:26: Runner.path written (assigned); only luks.New sets it",
			"luks.go:32: method value of run (only a direct call is reviewed)",
			"luks.go:37: cryptsetup path is not Runner.path",
			"luks.go:37: cryptsetup argv is not Runner.run's args parameter, passed whole",
			"wrap.go:3: luks.New called inside internal/luks (a wrapper would take any path)",
			"wipe_arm64.go: linux/amd64 and linux/arm64 builds differ on this file",
			"tagged.go: linux/amd64 and linux/arm64 builds differ on this file",
		}},
		{"census-bypass/luksargv", modulePath + "/internal/luks", []string{
			"luks.go:15: cryptsetup argv is not Runner.run's args parameter, passed whole",
			"luks.go:19: cryptsetup argv is not Runner.run's args parameter, passed whole",
		}},
		{"census-bypass/seaminit", modulePath, []string{
			`main.go:5: seam cryptsetupPath starts as "/tmp/cs", want luks.DefaultPath`,
			`main.go:6: seam swapsPath starts as "/dev/null", want "/proc/swaps"`,
			"main.go:7: seam stateDir starts as (none), want state.DefaultDir",
			"main.go:8: seam harden starts as func() error { return nil }, want hardenProcess",
		}},
		{"census-bypass/mainpkg", modulePath, []string{
			"main.go:11: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
			"main.go:12: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
			"main.go:14: seam cryptsetupPath written outside tests (assigned)",
			"more.go:7: function value of soleur/keyward-host/internal/luks.New",
			"more.go:8: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
		}},
	} {
		t.Run(tc.path, func(t *testing.T) {
			res := &result{}
			c.check(t, filepath.Join("testdata", tc.dir), tc.path, res)
			// Exact: every fixture line is listed, so a rule that stops firing reds
			// its row and an unlisted violation reds too.
			got := map[string]bool{}
			for _, v := range res.violations {
				got[strings.TrimPrefix(v, tc.path+" ")] = true
			}
			want := map[string]bool{}
			for _, w := range tc.want {
				want[strings.TrimPrefix(w, tc.path+" ")] = true
			}
			for w := range want {
				if !got[w] {
					t.Errorf("census missed %q", w)
				}
			}
			for g := range got {
				if !want[g] {
					t.Errorf("unlisted violation %q", g)
				}
			}
		})
	}
}

// The allowed shapes stay GREEN: seam writes inside SetTestTarget (closure
// included), and luks.New with a seam or luks.DefaultPath.
func TestCensusAllowsReviewedShapes(t *testing.T) {
	for _, tc := range []struct{ dir, path, clean string }{
		{"wire", modulePath + "/internal/wire", " testhook.go:8: | testhook.go:9: "},
		{"mainpkg", modulePath, " main.go:8: | main.go:9: "},
	} {
		res := &result{}
		sharedChecker().check(t, filepath.Join("testdata", "census-bypass", tc.dir), tc.path, res)
		if len(res.violations) == 0 {
			t.Fatalf("%s: fixture produced no violations at all", tc.dir)
		}
		for _, v := range res.violations {
			for _, pos := range strings.Split(tc.clean, "|") {
				if strings.Contains(v, strings.TrimRight(pos, " ")) {
					t.Errorf("reviewed shape flagged: %s", v)
				}
			}
		}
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
	r.run([]string{"--version"}, nil, nil, nil)
}`
	f, err := parser.ParseFile(token.NewFileSet(), "x.go", src, 0)
	if err != nil {
		t.Fatal(err)
	}
	var msgs []string
	argvOf(f, func(_ ast.Node, m string) { msgs = append(msgs, m) })
	joined := strings.Join(msgs, "\n")
	for _, want := range []string{"unreviewed cryptsetup argv: luksKillSlot <dev> 1", "not a literal or identifier",
		"not a literal slice", "unreviewed cryptsetup argv: --version"} {
		if !strings.Contains(joined, want) {
			t.Errorf("missing %q in %v", want, msgs)
		}
	}
}
