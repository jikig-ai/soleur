package main

// The one census (Guards 1, 4, 5). It type-checks every non-test package of the
// module with go/types, so an aliased import still resolves to its real package,
// and holds the module to: one TLS dial site, whose network and address are
// target()'s results unmodified and whose ServerName is wire's host constant; no
// HTTP client or transport, no trust or verification override, exec only inside
// internal/luks with the three reviewed cryptsetup argv forms, the Runner's own
// path and run's args passed whole, a raw net.Dialer only in wire.dial, file
// system writes (os create, write, rename, chmod, link, remove) only where
// fsWriteAllowed names, imports only from allowedImports, no escape hatch
// (reflect, unsafe, cgo, assembly, go:linkname, go:debug, a go.mod replace or
// godebug line, any raw syscall but harden's prctl, a symlink in the module
// tree), no file whose membership differs between the linux/amd64 and
// linux/arm64 builds (each with its own tool tags), and seams that start at their
// reviewed values (a constant's value included) and are written only by tests.
// Every //go:embed directive (as go/build reads it) sits on the doc comment of a
// string seam, and the module embeds exactly embedPatterns. inspectRecipient is
// only ever called with the recipientSlot seam. A slice, map or pointer seam is
// read only where seamReaders allows, never into a local or a field. No func
// init, and package-level initializers call only initCalls. Beside the census:
// go.mod's go line is pinned, each third-party package of both shipped builds
// imports exactly the packages depsImports lists, and build.sh exports exactly
// buildShExport and links with exactly -s -w -buildid=.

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
	"os/exec"
	"path/filepath"
	"reflect"
	"regexp"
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

// fsWriters are the os functions and methods (of *os.File and *os.Root) that
// create, change or remove a file system entry (S4). Production code uses them
// only where fsWriteAllowed names: the state store and enroll's run-dir file.
var fsWriters = set("WriteFile", "Create", "CreateTemp", "Mkdir", "MkdirAll", "MkdirTemp", "Rename", "Remove",
	"RemoveAll", "Chmod", "Chown", "Lchown", "Chtimes", "Symlink", "Link", "Truncate", "OpenFile", "CopyFS",
	"OpenRoot", "NewFile")

// fsWriteAllowed is every fsWriters use production code may make, per package.
// TestCensus fails on an entry production no longer uses.
var fsWriteAllowed = map[string]map[string]bool{
	modulePath + "/internal/state":  set("Chmod", "Link", "MkdirAll", "OpenFile", "Remove", "Rename"),
	modulePath + "/internal/enroll": set("OpenFile", "Remove", "Rename"),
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
// files); "" means by no production code at all. Every //go:embed variable
// must be a seam here with writer "".
var seamVars = map[string]map[string]string{
	modulePath: {"recipientSlot": "", "embeddedRecipient": "", "harden": "", "newClient": "", "stateDir": "", "runDir": "",
		"mapperDir": "", "cryptsetupPath": "", "bootID": "", "swapsPath": ""},
	modulePath + "/internal/state": {"syncFile": "", "syncDir": ""},
	modulePath + "/internal/wire": {"curves": "", "rootsPEM": "", "roots": "testhook.go:SetTestTarget",
		"dialAddr": "testhook.go:SetTestTarget", "attemptTimeout": "testhook.go:SetTestTarget", "dialTimeout": "testhook.go:SetTestTarget"},
}

// seamReaders are the only reads production code may make of a seam whose
// type is a slice, map, pointer or channel (so a read cannot hand out an alias
// that is then written): a direct call argument of the named function ("append"
// only as its last, spread argument), or the value of the named struct field in
// a composite literal. The seam's own writer function and its use as the whole
// reviewed initializer of another seam (seamInit) may read it too; nothing else.
// The //go:embed seams are strings, so no read of them can be written through.
var seamReaders = map[string]map[string]map[string]bool{
	modulePath + "/internal/wire": {"curves": set("append"), "roots": set("crypto/tls.Config.RootCAs")},
}

// embedPatterns is every //go:embed pattern of each package, as go/build reads
// them (a directive a blank line away from its var included).
var embedPatterns = map[string][]string{
	modulePath:                    {"recipient.txt"},
	modulePath + "/internal/wire": {"roots.pem"},
}

// pinnedConsts are reviewed constants no seamConst entry reaches: the boot id
// path bootID's reviewed reader (unlock.ReadBootID) opens, and the host name the
// TLS dial names as ServerName. TestCensus requires each declared exactly once.
var pinnedConsts = map[string]map[string]string{
	modulePath + "/internal/unlock": {"BootIDPath": `"/proc/sys/kernel/random/boot_id"`},
	modulePath + "/internal/wire":   {"host": `"keyward.soleur-keyward.workers.dev"`},
}

// initCalls are the only functions a package-level variable initializer may
// call outside seamInit (initializers run before main, in file order, so an
// unreviewed one could rewrite a seam first). A func init is refused outright.
// Constant calls and type conversions run no code and are not listed.
// TestCensus fails on an entry production no longer calls.
var initCalls = set("regexp.MustCompile", "errors.New")

// argvForms are the only cryptsetup argv shapes (identifiers in angle brackets).
var argvForms = []string{
	"open --test-passphrase --key-file=- <dev>",
	"luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4",
	"open --key-file=- <dev> <name>",
}

// target is a build context for goos/goarch with that target's own tool tags
// (GOAMD64=v1 and GOARM64=v8.0, the levels buildShExport holds build.sh to),
// not the host's: a file tagged arm64.v8.0 must be in the arm64 set even when
// the census runs on amd64. build.test.sh reads the level back from the
// host-arch binary only (#13942); the other arch's level rests on this text pin
// and keyward-host.yml's two-runner byte comparison.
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
// whitespace-normalised source text (for a //go:embed variable, its directive):
// a seam that starts elsewhere ("/tmp/cs", a no-op harden or fsync) passes every
// use check. TestCensus requires the same keys as seamVars and every entry
// declared exactly once.
var seamInit = map[string]map[string]string{
	modulePath: {"recipientSlot": "embeddedRecipient", "embeddedRecipient": "//go:embed recipient.txt",
		"harden": "hardenProcess", "newClient": "wire.NewClient",
		"cryptsetupPath": "luks.DefaultPath", "swapsPath": `"/proc/swaps"`, "stateDir": "state.DefaultDir",
		"runDir": "enroll.DefaultRunDir", "mapperDir": "unlock.MapperDir", "bootID": "unlock.ReadBootID"},
	modulePath + "/internal/state": {"syncFile": "func(f *os.File) error { return f.Sync() }",
		"syncDir": "func(d *os.File) error { return d.Sync() }"},
	modulePath + "/internal/wire": {"curves": "[]tls.CurveID{tls.X25519MLKEM768}", "rootsPEM": "//go:embed roots.pem",
		"roots": "embeddedRoots()", "dialAddr": `""`, "dialTimeout": "10 * time.Second", "attemptTimeout": "30 * time.Second"},
}

// seamConst is the value (go/constant ExactString) of every seam whose
// initializer is a constant: the initializer text alone does not pin a constant
// declared in another file (const DefaultPath = "/tmp/cs"). A seam with a
// constant initializer that is not listed here is refused.
var seamConst = map[string]map[string]string{
	modulePath: {"cryptsetupPath": `"/usr/sbin/cryptsetup"`, "swapsPath": `"/proc/swaps"`, "stateDir": `"/var/lib/keyward"`,
		"runDir": `"/run/keyward"`, "mapperDir": `"/dev/mapper"`},
	modulePath + "/internal/wire": {"dialAddr": `""`, "dialTimeout": "10000000000", "attemptTimeout": "30000000000"},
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
	readers    map[string]bool // "pkg.seam reader" of seamReaders in use
	initCalls  map[string]bool // initCalls entries in use
	fsWrites   map[string]bool // "pkg name" of fsWriteAllowed in use
	consts     map[string]int  // "pkg.name" of pinnedConsts declared
	embeds     map[string]map[string]bool
	embedBound map[string]bool // "file:line" of each //go:embed on a var's doc comment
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
		auditEmbeds(t, ctx, dir, path, res, sites)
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
				if path == modulePath+"/internal/luks" && isRunner(info.TypeOf(x)) {
					if fd := enclosingFuncDecl(f, x); fd != nil && fd.Recv == nil && fd.Name.Name == "New" {
						if !isNewLiteral(fd, x, info) {
							bad(x, "Runner literal in New is not Runner{path: <New's own parameter>}")
						}
					} else if len(x.Elts) > 0 {
						bad(x, "Runner literal sets fields outside New")
					}
				}
			case *ast.CallExpr:
				c.auditExecPath(path, f, x, info, bad)
			}
			return true
		})
		if path == modulePath+"/internal/luks" {
			res.argv = append(res.argv, argvOf(f, func(n ast.Node, m string) { bad(n, m) })...)
			auditLuksParams(f, info, bad)
		}
		if _, ok := seamInit[path]; ok {
			c.auditSeamInit(path, f, info, res, bad)
		}
		auditPackageInit(path, file, c.fset, f, info, res, bad)
		auditPinnedConsts(path, f, info, res, bad)
	}
}

// auditPinnedConsts holds each pinnedConsts constant of path to its value.
func auditPinnedConsts(path string, f *ast.File, info *types.Info, res *result, bad func(ast.Node, string)) {
	for _, d := range f.Decls {
		g, ok := d.(*ast.GenDecl)
		if !ok || g.Tok != token.CONST {
			continue
		}
		for _, sp := range g.Specs {
			for _, n := range sp.(*ast.ValueSpec).Names {
				want, ok := pinnedConsts[path][n.Name]
				if !ok {
					continue
				}
				if res.consts == nil {
					res.consts = map[string]int{}
				}
				res.consts[path+"."+n.Name]++
				if c, ok := info.Defs[n].(*types.Const); !ok || c.Val().ExactString() != want {
					got := "(not a constant)"
					if ok {
						got = c.Val().ExactString()
					}
					bad(n, "constant "+n.Name+" is "+got+", want "+want)
				}
			}
		}
	}
}

// isTargetDial reports whether the network and address of a tls.DialWithDialer
// call are the two results of one `network, addr := target()` in the same
// function, each used nowhere else (so never rewritten in between).
func isTargetDial(f *ast.File, call *ast.CallExpr, info *types.Info) bool {
	fd := enclosingFuncDecl(f, call)
	if fd == nil || fd.Body == nil || len(call.Args) != 4 {
		return false
	}
	var objs [2]types.Object
	for k, a := range call.Args[1:3] {
		id, ok := a.(*ast.Ident)
		if !ok {
			return false
		}
		v, ok := info.Uses[id].(*types.Var)
		if !ok || v.Parent() == nil || v.Parent() == v.Pkg().Scope() {
			return false
		}
		objs[k] = v
	}
	found := false
	ast.Inspect(fd.Body, func(n ast.Node) bool {
		as, ok := n.(*ast.AssignStmt)
		if !ok || as.Tok != token.DEFINE || len(as.Lhs) != 2 || len(as.Rhs) != 1 {
			return true
		}
		l0, ok0 := as.Lhs[0].(*ast.Ident)
		l1, ok1 := as.Lhs[1].(*ast.Ident)
		rc, ok2 := ast.Unparen(as.Rhs[0]).(*ast.CallExpr)
		if !ok0 || !ok1 || !ok2 || info.Defs[l0] != objs[0] || info.Defs[l1] != objs[1] || len(rc.Args) != 0 {
			return true
		}
		if fn := typeutilCallee(info, rc); fn != nil && fn.FullName() == modulePath+"/internal/wire.target" {
			found = true
		}
		return true
	})
	for _, o := range objs {
		uses := 0
		for _, u := range info.Uses {
			if u == o {
				uses++
			}
		}
		if uses != 1 {
			return false
		}
	}
	return found
}

// isNewLiteral reports whether lit, inside luks.New, is exactly
// Runner{path: p} with p New's own (first) parameter.
func isNewLiteral(fd *ast.FuncDecl, lit *ast.CompositeLit, info *types.Info) bool {
	if len(lit.Elts) != 1 || len(fd.Type.Params.List) == 0 || len(fd.Type.Params.List[0].Names) == 0 {
		return false
	}
	kv, ok := lit.Elts[0].(*ast.KeyValueExpr)
	if !ok {
		return false
	}
	k, ok1 := kv.Key.(*ast.Ident)
	v, ok2 := kv.Value.(*ast.Ident)
	param := info.Defs[fd.Type.Params.List[0].Names[0]]
	return ok1 && ok2 && k.Name == "path" && param != nil && info.Uses[v] == param
}

// auditLuksParams holds the identifiers in a cryptsetup argv (<dev>, <name>) to
// parameters of the enclosing method, and those and New's path parameter to
// never being written: the argv forms and the path are what the caller passed.
func auditLuksParams(f *ast.File, info *types.Info, bad func(ast.Node, string)) {
	protected := map[types.Object]string{}
	for _, d := range f.Decls {
		fd, ok := d.(*ast.FuncDecl)
		if !ok || fd.Body == nil {
			continue
		}
		params := map[types.Object]bool{}
		for _, fl := range fd.Type.Params.List {
			for _, n := range fl.Names {
				params[info.Defs[n]] = true
			}
		}
		if fd.Recv == nil && fd.Name.Name == "New" && len(fd.Type.Params.List) > 0 && len(fd.Type.Params.List[0].Names) > 0 {
			if p := info.Defs[fd.Type.Params.List[0].Names[0]]; p != nil {
				protected[p] = "New's path parameter"
			}
		}
		ast.Inspect(fd.Body, func(n ast.Node) bool {
			call, ok := n.(*ast.CallExpr)
			if !ok || len(call.Args) == 0 {
				return true
			}
			if sel, ok := call.Fun.(*ast.SelectorExpr); !ok || sel.Sel.Name != "run" {
				return true
			}
			lit, ok := call.Args[0].(*ast.CompositeLit)
			if !ok {
				return true
			}
			for _, el := range lit.Elts {
				id, ok := el.(*ast.Ident)
				if !ok {
					continue
				}
				if obj := info.Uses[id]; obj == nil || !params[obj] {
					bad(id, "cryptsetup argv identifier "+id.Name+" is not a parameter of "+fd.Name.Name)
				} else {
					protected[obj] = "argv parameter " + id.Name
				}
			}
			return true
		})
	}
	var stack []ast.Node
	ast.Inspect(f, func(n ast.Node) bool {
		if n == nil {
			stack = stack[:len(stack)-1]
			return true
		}
		stack = append(stack, n)
		if id, ok := n.(*ast.Ident); ok && info.Uses[id] != nil {
			if what, ok := protected[info.Uses[id]]; ok {
				if w, how := writeOf(stack, info); w {
					bad(id, what+" written ("+how+")")
				}
			}
		}
		return true
	})
}

// embedComments returns the //go:embed lines documenting a package-level var
// spec (on the spec, or on its declaration when that holds one spec).
func embedComments(g *ast.GenDecl, vs *ast.ValueSpec) []*ast.Comment {
	var out []*ast.Comment
	for _, cg := range []*ast.CommentGroup{vs.Doc, g.Doc} {
		if cg == nil || (cg == g.Doc && len(g.Specs) != 1) {
			continue
		}
		for _, cm := range cg.List {
			if strings.HasPrefix(cm.Text, "//go:embed") {
				out = append(out, cm)
			}
		}
	}
	return out
}

// embedDirective returns the first //go:embed line documenting a var spec,
// whitespace-normalised, or "".
func embedDirective(g *ast.GenDecl, vs *ast.ValueSpec) string {
	if cms := embedComments(g, vs); len(cms) > 0 {
		return strings.Join(strings.Fields(cms[0].Text), " ")
	}
	return ""
}

// auditEmbeds reads ctx's //go:embed patterns with go/build, as the go command
// does, so a directive the parser leaves off the var's doc comment (a blank line
// between them) is still seen. Each must be on a var's doc comment, where
// auditPackageInit holds the var to a writer-less string seam.
func auditEmbeds(t *testing.T, ctx build.Context, dir, path string, res, sites *result) {
	t.Helper()
	bp, err := ctx.ImportDir(dir, 0)
	if err != nil {
		t.Fatalf("go/build %s (%s/%s): %v", path, ctx.GOOS, ctx.GOARCH, err)
	}
	for pat, ps := range bp.EmbedPatternPos {
		if res.embeds == nil {
			res.embeds = map[string]map[string]bool{}
		}
		if res.embeds[path] == nil {
			res.embeds[path] = map[string]bool{}
		}
		res.embeds[path][pat] = true
		for _, p := range ps {
			key := filepath.Base(p.Filename) + ":" + strconv.Itoa(p.Line)
			if !sites.embedBound[key] {
				sites.bad(path + " " + key + ": go:embed " + pat + " is not on a package-level var's doc comment")
			}
		}
	}
}

// auditPackageInit refuses func init, a //go:embed variable that is not a
// writer-less seam, and any call in a package-level variable initializer that
// is not a seamInit initializer or an initCalls entry. Calls inside a function
// literal's body are not run by the initializer and are not counted; calling
// the literal is.
func auditPackageInit(path, file string, fset *token.FileSet, f *ast.File, info *types.Info, res *result, bad func(ast.Node, string)) {
	for _, d := range f.Decls {
		if fd, ok := d.(*ast.FuncDecl); ok && fd.Recv == nil && fd.Name.Name == "init" {
			bad(fd, "func init in production code")
		}
		g, ok := d.(*ast.GenDecl)
		if !ok || g.Tok != token.VAR {
			continue
		}
		for _, sp := range g.Specs {
			vs := sp.(*ast.ValueSpec)
			if cms := embedComments(g, vs); len(cms) > 0 {
				for _, cm := range cms {
					if res.embedBound == nil {
						res.embedBound = map[string]bool{}
					}
					res.embedBound[file+":"+strconv.Itoa(fset.Position(cm.Pos()).Line)] = true
				}
				for _, n := range vs.Names {
					if w, ok := seamVars[path][n.Name]; !ok || w != "" {
						bad(n, "go:embed variable "+n.Name+" is not a seam with no writer")
					}
					// S2: a string cannot be written through any copy of it.
					if obj := info.Defs[n]; obj == nil || !types.Identical(obj.Type(), types.Typ[types.String]) {
						bad(n, "go:embed variable "+n.Name+" is not a string")
					}
				}
			}
			for i, v := range vs.Values {
				if len(vs.Values) == len(vs.Names) {
					if _, seam := seamInit[path][vs.Names[i].Name]; seam {
						continue // pinned by auditSeamInit
					}
				}
				ast.Inspect(v, func(n ast.Node) bool {
					if _, lit := n.(*ast.FuncLit); lit {
						return false
					}
					call, ok := n.(*ast.CallExpr)
					if !ok {
						return true
					}
					if tv, ok := info.Types[call]; ok && tv.Value != nil {
						return true // a constant call (len of a constant, unsafe.Sizeof) runs no code
					}
					if tv, ok := info.Types[call.Fun]; ok && tv.IsType() {
						return true // a conversion
					}
					key := ""
					switch x := ast.Unparen(call.Fun).(type) {
					case *ast.Ident:
						if b, ok := info.Uses[x].(*types.Builtin); ok {
							key = "builtin." + b.Name()
						}
					}
					if fn := typeutilCallee(info, call); fn != nil {
						key = fn.FullName()
					}
					switch {
					case key == "":
						bad(call, "package-level initializer calls a function value or literal")
					case !initCalls[key]:
						bad(call, "package-level initializer calls "+key+" (not in initCalls)")
					default:
						if res.initCalls == nil {
							res.initCalls = map[string]bool{}
						}
						res.initCalls[key] = true
					}
					return true
				})
			}
		}
	}
}

// auditSeamInit holds each seam of path to its reviewed starting value, and a
// constant one to its reviewed constant value.
func (c *checker) auditSeamInit(path string, f *ast.File, info *types.Info, res *result, bad func(ast.Node, string)) {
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
				} else if e := embedDirective(g, vs); e != "" && len(vs.Values) == 0 {
					got = e
				}
				if got != want {
					bad(n, "seam "+n.Name+" starts as "+got+", want "+want)
					continue
				}
				wantConst, pinned := seamConst[path][n.Name]
				var tv types.TypeAndValue
				if len(vs.Values) == len(vs.Names) {
					tv = info.Types[vs.Values[i]]
				}
				switch {
				case tv.Value != nil && !pinned:
					bad(n, "seam "+n.Name+" starts at constant "+tv.Value.ExactString()+", which seamConst does not pin")
				case tv.Value != nil && tv.Value.ExactString() != wantConst:
					bad(n, "seam "+n.Name+" starts at constant "+tv.Value.ExactString()+", want "+wantConst)
				case tv.Value == nil && pinned:
					bad(n, "seam "+n.Name+" does not start at a constant, want "+wantConst)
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
	case fn.Pkg().Path() == "crypto/tls" && fn.Name() == "DialWithDialer":
		if !isTargetDial(f, call, info) {
			bad(call, "tls.DialWithDialer network and address are not target()'s results, unmodified")
		}
	case fn.Pkg().Path() == modulePath && fn.Name() == "inspectRecipient":
		// X1: the reader reads the seam, never a value the caller made.
		ok := false
		if len(call.Args) == 1 {
			if id, isID := call.Args[0].(*ast.Ident); isID {
				obj := info.Uses[id]
				_, seam := seamVars[modulePath][id.Name]
				ok = id.Name == "recipientSlot" && seam && obj != nil && obj.Pkg() != nil && obj.Parent() == obj.Pkg().Scope()
			}
		}
		if !ok {
			bad(call, "inspectRecipient called with something other than the recipientSlot seam")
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
	// S4: a file system write only where fsWriteAllowed names it.
	if p == "os" && fsWriters[name] {
		if fsWriteAllowed[path][name] {
			if res.fsWrites == nil {
				res.fsWrites = map[string]bool{}
			}
			res.fsWrites[path+" "+name] = true
		} else {
			bad(x, "os."+name+" writes the file system outside fsWriteAllowed")
		}
	}
	if p == "net" && name == "Dialer" && !(path == modulePath+"/internal/wire" && enclosingFunc(f, x) == "dial") {
		bad(x, "net.Dialer outside internal/wire dial")
	}
	if p == "crypto/x509" && trustWriters[name] && !(path == modulePath+"/internal/wire" && file == "roots.go") {
		bad(x, "trust pool changed outside internal/wire/roots.go: "+name)
	}
	if (p == "crypto/tls" && name == "DialWithDialer") || (p == "os/exec" && (name == "CommandContext" || name == "Command")) ||
		(p == modulePath+"/internal/luks" && name == "New") || (p == modulePath && name == "inspectRecipient") {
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
			inWriter := writer != "" && writer == file+":"+enclosingFunc(f, x) && p == path
			if w, how := writeOf(stack, info); w && !inWriter {
				bad(x, "seam "+name+" written outside tests ("+how+")")
			} else if !w && !inWriter && isRef(v.Type()) {
				if reader, ok := seamRead(path, p, name, stack, info); !ok {
					bad(x, "seam "+name+" read outside its reviewed readers (a reference seam is never aliased)")
				} else if reader != "" {
					if res.readers == nil {
						res.readers = map[string]bool{}
					}
					res.readers[p+"."+name+" "+reader] = true
				}
			}
		}
	}
	// S5: the client's trust pool is the roots seam and nothing else.
	if v, ok := obj.(*types.Var); ok && v.IsField() && name == "RootCAs" && p == "crypto/tls" {
		ok := false
		if kv, isKV := stack[len(stack)-2].(*ast.KeyValueExpr); isKV && kv.Key == x {
			if id, isID := kv.Value.(*ast.Ident); isID && path == modulePath+"/internal/wire" {
				r := info.Uses[id]
				ok = r != nil && r.Name() == "roots" && r.Pkg() != nil && r.Pkg().Path() == path && r.Parent() == r.Pkg().Scope()
			}
		}
		if !ok {
			bad(x, "tls.Config RootCAs set to something other than internal/wire's roots seam")
		}
	}
	// S3: the name the dial verifies is wire's host constant and nothing else.
	if v, ok := obj.(*types.Var); ok && v.IsField() && name == "ServerName" && p == "crypto/tls" {
		ok := false
		if kv, isKV := stack[len(stack)-2].(*ast.KeyValueExpr); isKV && kv.Key == x {
			if id, isID := kv.Value.(*ast.Ident); isID && path == modulePath+"/internal/wire" {
				c, isConst := info.Uses[id].(*types.Const)
				ok = isConst && c.Name() == "host" && c.Pkg() != nil && c.Pkg().Path() == path && c.Parent() == c.Pkg().Scope()
			}
		}
		if !ok {
			bad(x, "tls.Config ServerName set to something other than internal/wire's host constant")
		}
	}
	// S8: cryptsetup's path is named only inside internal/luks and as the
	// cryptsetupPath seam's initializer (no other code can write or replace it).
	if _, ok := obj.(*types.Const); ok && name == "DefaultPath" && p == modulePath+"/internal/luks" && path != p &&
		!isSeamInitializer(path, "cryptsetupPath", stack) {
		bad(x, "luks.DefaultPath used outside internal/luks and the cryptsetupPath seam initializer")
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

// isRef reports whether a value of type t shares memory with its copies.
func isRef(t types.Type) bool {
	switch t.Underlying().(type) {
	case *types.Slice, *types.Map, *types.Pointer, *types.Chan:
		return true
	}
	return false
}

// isSeamInitializer reports whether the identifier at stack's top (bare, or the
// Sel of a qualified name) is the whole initializer of the package-level seam
// named seam in package path.
func isSeamInitializer(path, seam string, stack []ast.Node) bool {
	i := len(stack) - 1
	var cur ast.Node = stack[i]
	if sel, ok := stack[i-1].(*ast.SelectorExpr); ok && sel.Sel == cur {
		cur, i = sel, i-1
	}
	if i < 3 {
		return false
	}
	vs, ok := stack[i-1].(*ast.ValueSpec)
	if _, file := stack[i-3].(*ast.File); !ok || !file || len(vs.Values) != len(vs.Names) {
		return false
	}
	for k, v := range vs.Values {
		if v == cur && vs.Names[k].Name == seam {
			_, reviewed := seamInit[path][seam]
			return reviewed
		}
	}
	return false
}

// seamRead reports whether the read of reference seam p.name at stack's top is
// reviewed, and names the seamReaders entry it used ("" for another seam's
// initializer). Slicing the seam keeps the alias; indexing it to a non-reference
// element copies the value and ends the walk.
func seamRead(path, p, name string, stack []ast.Node, info *types.Info) (string, bool) {
	for s := range seamInit[path] {
		if isSeamInitializer(path, s, stack) {
			return "", true
		}
	}
	i := len(stack) - 1
	cur := stack[i]
	for ; i > 0; i-- {
		switch x := stack[i-1].(type) {
		case *ast.ParenExpr:
		case *ast.SliceExpr:
			if x.X != cur {
				return "", false
			}
		case *ast.IndexExpr:
			if x.X != cur {
				return "", false
			}
			if !isRef(info.TypeOf(x)) {
				return "", true
			}
		case *ast.CallExpr:
			k := -1
			for j, a := range x.Args {
				if a == cur {
					k = j
				}
			}
			if k < 0 {
				return "", false
			}
			reader := ""
			if id, ok := ast.Unparen(x.Fun).(*ast.Ident); ok {
				if b, ok := info.Uses[id].(*types.Builtin); ok && b.Name() == "append" && k > 0 && k == len(x.Args)-1 && x.Ellipsis.IsValid() {
					reader = "append"
				}
			}
			if fn := typeutilCallee(info, x); fn != nil {
				reader = fn.FullName()
			}
			return reader, reader != "" && seamReaders[p][name][reader]
		case *ast.KeyValueExpr:
			lit, ok := stack[i-2].(*ast.CompositeLit)
			key, isID := x.Key.(*ast.Ident)
			if x.Value != cur || !ok || !isID {
				return "", false
			}
			n, ok := derefType(info.TypeOf(lit)).(*types.Named)
			if !ok || n.Obj().Pkg() == nil {
				return "", false
			}
			reader := n.Obj().Pkg().Path() + "." + n.Obj().Name() + "." + key.Name
			return reader, seamReaders[p][name][reader]
		default:
			return "", false
		}
		cur = stack[i-1]
	}
	return "", false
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

// modulePackages maps every package directory under root (testdata and dot
// directories skipped) to its import path, and lists each symlink in the tree
// as a problem: a symlinked directory is built but WalkDir does not enter it.
func modulePackages(root string) (map[string]string, []string, error) {
	pkgs := map[string]string{}
	var problems []string
	err := filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(root, p)
		if err != nil {
			return err
		}
		if d.Type()&fs.ModeSymlink != 0 {
			problems = append(problems, "symlink in the module tree: "+rel)
			return nil
		}
		if d.IsDir() && (d.Name() == "testdata" || strings.HasPrefix(d.Name(), ".")) && rel != "." {
			return filepath.SkipDir
		}
		if d.IsDir() {
			ip := modulePath
			if rel != "." {
				ip += "/" + filepath.ToSlash(rel)
			}
			pkgs[p] = ip
		}
		return nil
	})
	return pkgs, problems, err
}

// censusGoVersion is go.mod's go line: build.sh builds with exactly this
// toolchain, so a change to it is a reviewed census change.
const censusGoVersion = "1.27.5"

// censusGoMod reads the go.mod at path and reports every directive that
// redirects a module or changes a runtime default, and a go line other than
// exactly one "go <censusGoVersion>".
func censusGoMod(path string) ([]string, error) {
	mod, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	out := goModDirectives(mod)
	var goLines []string
	for _, l := range strings.Split(string(mod), "\n") {
		if f := strings.Fields(l); len(f) > 0 && f[0] == "go" {
			goLines = append(goLines, strings.Join(f, " "))
		}
	}
	if len(goLines) != 1 || goLines[0] != "go "+censusGoVersion {
		out = append(out, fmt.Sprintf("go.mod: go lines %q, want exactly [\"go %s\"]", goLines, censusGoVersion))
	}
	return out, nil
}

func TestCensus(t *testing.T) {
	c := sharedChecker()
	res := &result{}
	n := 0
	pkgs, problems, err := modulePackages(".")
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range problems {
		t.Error(p)
	}
	for dir, ip := range pkgs {
		if ip == modulePath+"/internal/testkw" {
			continue
		}
		c.check(t, dir, ip, res)
		n++
	}
	if n < 6 {
		t.Fatalf("census checked %d packages, want >= 6", n)
	}
	// go.mod may not redirect a module, change a runtime default or move its go line.
	mod, err := censusGoMod("go.mod")
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range mod {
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
	for p, names := range seamConst {
		for name := range names {
			if _, ok := seamInit[p][name]; !ok {
				t.Errorf("seamConst %s.%s is not in seamInit", p, name)
			}
		}
	}
	for _, v := range res.violations {
		t.Error(v)
	}
	// The allowlists are exact: no entry outlives its last use.
	for p, names := range seamReaders {
		for name, readers := range names {
			for r := range readers {
				if !res.readers[p+"."+name+" "+r] {
					t.Errorf("seamReaders entry %s.%s %s is unused by production code: remove it", p, name, r)
				}
			}
		}
	}
	for p, names := range fsWriteAllowed {
		for name := range names {
			if !res.fsWrites[p+" "+name] {
				t.Errorf("fsWriteAllowed entry %s os.%s is unused by production code: remove it", p, name)
			}
		}
	}
	for p, names := range pinnedConsts {
		for name := range names {
			if n := res.consts[p+"."+name]; n != 1 {
				t.Errorf("pinned constant %s.%s declared %d times, want 1", p, name, n)
			}
		}
	}
	// A1: the module embeds exactly embedPatterns, package by package.
	for _, ip := range pkgs {
		var got []string
		for pat := range res.embeds[ip] {
			got = append(got, pat)
		}
		sort.Strings(got)
		if want := embedPatterns[ip]; strings.Join(got, "|") != strings.Join(want, "|") {
			t.Errorf("%s embeds %q, want %q", ip, got, want)
		}
	}
	for k := range initCalls {
		if !res.initCalls[k] {
			t.Errorf("initCalls entry %s is unused by production code: remove it", k)
		}
	}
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

// T7, S9: censusGoMod, which TestCensus runs on the real go.mod, reads the file
// it is given, refuses a block-form replace, and pins the go line.
func TestGoModCensus(t *testing.T) {
	dir := t.TempDir()
	for _, tc := range []struct {
		name, mod string
		want      []string
	}{
		{"reviewed", "module m\n\ngo 1.27.5\n\nrequire x v1\n", nil},
		{"replace block", "module m\n\ngo 1.27.5\nreplace(\n\ta => b v1\n)\n", []string{"go.mod:4: replace directive"}},
		{"go line moved", "module m\n\ngo 1.26.0\n", []string{`go.mod: go lines ["go 1.26.0"], want exactly ["go 1.27.5"]`}},
		{"two go lines", "module m\ngo 1.27.5\ngo 1.27.5\n", []string{`go.mod: go lines ["go 1.27.5" "go 1.27.5"], want exactly ["go 1.27.5"]`}},
		{"no go line", "module m\n", []string{`go.mod: go lines [], want exactly ["go 1.27.5"]`}},
	} {
		p := filepath.Join(dir, strings.ReplaceAll(tc.name, " ", "-")+".mod")
		if err := os.WriteFile(p, []byte(tc.mod), 0o600); err != nil {
			t.Fatal(err)
		}
		got, err := censusGoMod(p)
		if err != nil || !reflect.DeepEqual(got, tc.want) {
			t.Errorf("%s: got %q (%v), want %q", tc.name, got, err, tc.want)
		}
	}
	if _, err := censusGoMod(filepath.Join(dir, "missing.mod")); err == nil {
		t.Error("censusGoMod on a missing file: no error")
	}
}

// T6: a symlink anywhere in the module tree is a census problem.
func TestCensusModulePackagesRefusesSymlink(t *testing.T) {
	root := t.TempDir()
	for _, d := range []string{"internal/a", "testdata/x", ".hidden"} {
		if err := os.MkdirAll(filepath.Join(root, d), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(filepath.Join(root, "internal", "a"), filepath.Join(root, "internal", "link")); err != nil {
		t.Fatal(err)
	}
	pkgs, problems, err := modulePackages(root)
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{"symlink in the module tree: " + filepath.Join("internal", "link")}; !reflect.DeepEqual(problems, want) {
		t.Errorf("problems %q, want %q", problems, want)
	}
	var got []string
	for _, ip := range pkgs {
		got = append(got, ip)
	}
	sort.Strings(got)
	if want := []string{modulePath, modulePath + "/internal", modulePath + "/internal/a"}; !reflect.DeepEqual(got, want) {
		t.Errorf("packages %q, want %q", got, want)
	}
}

// depsImports is the exact import set of every third-party package in the
// linux/amd64 build, as go list reports it: the census reads only this module's
// source, so a dependency update that adds an import (a socket, a process, a
// syscall, unsafe) is a reviewed change here. The linux/arm64 build is the same
// minus golang.org/x/sys/cpu (depsArm64). This pins imports only: what a
// package does with the imports it already has is not audited.
var depsImports = map[string]string{
	"filippo.io/age":                        "bufio bytes crypto/hmac crypto/rand crypto/sha256 encoding/hex errors filippo.io/age/internal/bech32 filippo.io/age/internal/format filippo.io/age/internal/stream filippo.io/hpke fmt golang.org/x/crypto/chacha20poly1305 golang.org/x/crypto/curve25519 golang.org/x/crypto/hkdf golang.org/x/crypto/scrypt io regexp slices sort strconv strings unicode/utf8",
	"filippo.io/age/armor":                  "bufio bytes encoding/base64 errors filippo.io/age/internal/format fmt io",
	"filippo.io/age/internal/bech32":        "fmt strings",
	"filippo.io/age/internal/format":        "bufio bytes encoding/base64 errors fmt io strings",
	"filippo.io/age/internal/stream":        "bytes crypto/cipher encoding/binary errors fmt golang.org/x/crypto/chacha20poly1305 io math sync/atomic",
	"filippo.io/hpke":                       "bytes crypto/aes crypto/cipher crypto/hkdf crypto/mlkem crypto/rand crypto/sha256 crypto/sha3 crypto/sha512 errors filippo.io/hpke/crypto filippo.io/hpke/crypto/ecdh filippo.io/hpke/internal/byteorder fmt golang.org/x/crypto/chacha20poly1305 hash",
	"filippo.io/hpke/crypto":                "crypto/ecdh crypto/mlkem",
	"filippo.io/hpke/crypto/ecdh":           "crypto/ecdh",
	"filippo.io/hpke/internal/byteorder":    "",
	"golang.org/x/crypto/chacha20":          "crypto/cipher encoding/binary errors golang.org/x/crypto/internal/alias math/bits runtime",
	"golang.org/x/crypto/chacha20poly1305":  "crypto/cipher crypto/fips140 encoding/binary errors golang.org/x/crypto/chacha20 golang.org/x/crypto/internal/alias golang.org/x/crypto/internal/poly1305 golang.org/x/sys/cpu",
	"golang.org/x/crypto/curve25519":        "crypto/ecdh",
	"golang.org/x/crypto/hkdf":              "crypto/hkdf crypto/hmac errors hash io",
	"golang.org/x/crypto/internal/alias":    "unsafe",
	"golang.org/x/crypto/internal/poly1305": "crypto/subtle encoding/binary math/bits",
	"golang.org/x/crypto/pbkdf2":            "crypto/pbkdf2 hash",
	"golang.org/x/crypto/scrypt":            "crypto/sha256 encoding/binary errors golang.org/x/crypto/pbkdf2 math/bits",
	"golang.org/x/sys/cpu":                  "os runtime strconv strings unsafe",
}

// depsArm64 is depsImports for linux/arm64, where chacha20poly1305 has no
// golang.org/x/sys/cpu import and so the build has no such package.
func depsArm64() map[string]string {
	m := map[string]string{}
	for k, v := range depsImports {
		m[k] = v
	}
	delete(m, "golang.org/x/sys/cpu")
	m["golang.org/x/crypto/chacha20poly1305"] = strings.TrimSuffix(m["golang.org/x/crypto/chacha20poly1305"], " golang.org/x/sys/cpu")
	return m
}

// depsViolations compares go list's third-party lines ("pkg imp imp ...") with want.
func depsViolations(arch, out string, want map[string]string) []string {
	var v []string
	seen := map[string]bool{}
	for _, l := range strings.Split(out, "\n") {
		f := strings.Fields(l)
		if len(f) == 0 || f[0] == modulePath || strings.HasPrefix(f[0], modulePath+"/") {
			continue
		}
		seen[f[0]] = true
		w, ok := want[f[0]]
		if !ok {
			v = append(v, fmt.Sprintf("linux/%s: third-party package %s is not in depsImports", arch, f[0]))
		} else if got := strings.Join(f[1:], " "); got != w {
			v = append(v, fmt.Sprintf("linux/%s: %s imports %q, want %q", arch, f[0], got, w))
		}
	}
	for p := range want {
		if !seen[p] {
			v = append(v, fmt.Sprintf("linux/%s: depsImports package %s is not in the build: remove it", arch, p))
		}
	}
	sort.Strings(v)
	return v
}

// S10, X5: the dependency closure of both shipped targets, as go list reports it.
func TestCensusDepsClosure(t *testing.T) {
	gobin, err := exec.LookPath("go")
	if err != nil {
		t.Fatalf("go not on PATH: %v", err)
	}
	for arch, want := range map[string]map[string]string{"amd64": depsImports, "arm64": depsArm64()} {
		cmd := exec.Command(gobin, "list", "-deps", "-f", `{{if not .Standard}}{{.ImportPath}}{{range .Imports}} {{.}}{{end}}{{end}}`, ".")
		cmd.Env = append(os.Environ(), "CGO_ENABLED=0", "GOOS=linux", "GOARCH="+arch, "GOFLAGS=-mod=readonly", "GOWORK=off")
		var stderr strings.Builder
		cmd.Stderr = &stderr
		out, err := cmd.Output()
		if err != nil {
			t.Fatalf("go list (%s): %v: %s", arch, err, stderr.String())
		}
		for _, v := range depsViolations(arch, string(out), want) {
			t.Error(v)
		}
	}
	// RED rows: a new import, a new package and a dropped package each red.
	base := "filippo.io/age/internal/bech32 fmt strings\nfilippo.io/hpke/internal/byteorder\n"
	want := map[string]string{"filippo.io/age/internal/bech32": "fmt strings", "filippo.io/hpke/internal/byteorder": ""}
	if v := depsViolations("amd64", base, want); len(v) != 0 {
		t.Errorf("reviewed closure refused: %q", v)
	}
	for name, out := range map[string]string{
		"new import":      "filippo.io/age/internal/bech32 fmt net strings\nfilippo.io/hpke/internal/byteorder\n",
		"unsafe import":   "filippo.io/age/internal/bech32 fmt strings\nfilippo.io/hpke/internal/byteorder unsafe\n",
		"new package":     base + "example.com/evil os/exec\n",
		"dropped package": "filippo.io/age/internal/bech32 fmt strings\n",
	} {
		if len(depsViolations("amd64", out, want)) == 0 {
			t.Errorf("%s: not refused", name)
		}
	}
}

// P4: the class line is formatted in one place: no production .go file but
// internal/wire/transport.go holds a string literal with "keyward-host: class=".
func TestCensusClassLineFormattedOnce(t *testing.T) {
	pkgs, _, err := modulePackages(".")
	if err != nil {
		t.Fatal(err)
	}
	fset := token.NewFileSet()
	var holders []string
	for dir, ip := range pkgs {
		if ip == modulePath+"/internal/testkw" {
			continue
		}
		ents, err := os.ReadDir(dir)
		if err != nil {
			t.Fatal(err)
		}
		for _, e := range ents {
			n := e.Name()
			if e.IsDir() || !strings.HasSuffix(n, ".go") || strings.HasSuffix(n, "_test.go") {
				continue
			}
			f, err := parser.ParseFile(fset, filepath.Join(dir, n), nil, parser.SkipObjectResolution)
			if err != nil {
				t.Fatal(err)
			}
			ast.Inspect(f, func(nd ast.Node) bool {
				if l, ok := nd.(*ast.BasicLit); ok && l.Kind == token.STRING {
					if v, err := strconv.Unquote(l.Value); err == nil && strings.Contains(v, "keyward-host: class=") {
						holders = append(holders, filepath.ToSlash(filepath.Join(dir, n)))
					}
				}
				return true
			})
		}
	}
	sort.Strings(holders)
	if want := []string{"internal/wire/transport.go"}; !reflect.DeepEqual(holders, want) {
		t.Errorf("files with a \"keyward-host: class=\" literal: %q, want %q", holders, want)
	}
}

// buildShGoBuild is build.sh's one go build command, whitespace-normalised. Its
// link flags are exactly -s -w -buildid=: an -X would set any string variable
// (a seam's starting value) at link time, after the census read the source.
const buildShGoBuild = `GOARCH=$arch GOFLAGS="-mod=readonly -trimpath -buildvcs=false -pgo=off" go build -ldflags "-s -w -buildid=" -o "$work/bin/keyward-host-linux-$arch" .`

// buildShExport is build.sh's one line setting the build environment: cgo off,
// linux, and the baseline GOAMD64/GOARM64 levels the census's target() audits
// (a higher level would select differently-tagged files than the census read).
const buildShExport = "export CGO_ENABLED=0 GOOS=linux GOAMD64=v1 GOARM64=v8.0"

// buildEnvRE names the build environment variables buildShExport sets; no other
// line of build.sh but the go build command may mention one.
var buildEnvRE = regexp.MustCompile(`\b(CGO_ENABLED|GOOS|GOARCH|GOAMD64|GOARM64)\b`)

// buildFlagWords change what the compiler or linker emits; none may appear in
// build.sh outside buildShGoBuild.
var buildFlagWords = []string{"-ldflags", "-gcflags", "-asmflags", "-toolexec", "-overlay", "-X"}

// buildShViolations checks build.sh's source (comment lines skipped, backslash
// continuations joined): exactly one go build command, equal to buildShGoBuild;
// exactly one line naming a buildEnvRE variable outside it, equal to
// buildShExport; and no buildFlagWords anywhere else.
func buildShViolations(src string) []string {
	var builds, envs, out []string
	for _, l := range strings.Split(strings.ReplaceAll(src, "\\\n", " "), "\n") {
		t := strings.Join(strings.Fields(l), " ")
		if t == "" || strings.HasPrefix(t, "#") {
			continue
		}
		if strings.Contains(" "+t+" ", " go build ") {
			builds = append(builds, t)
			continue
		}
		if buildEnvRE.MatchString(t) {
			envs = append(envs, t)
		}
		for _, w := range buildFlagWords {
			if strings.Contains(t, w) {
				out = append(out, "build.sh: "+w+" outside the go build command: "+t)
			}
		}
	}
	if len(builds) != 1 || builds[0] != buildShGoBuild {
		out = append(out, fmt.Sprintf("build.sh: go build commands %q, want exactly [%q]", builds, buildShGoBuild))
	}
	if len(envs) != 1 || envs[0] != buildShExport {
		out = append(out, fmt.Sprintf("build.sh: build environment lines %q, want exactly [%q]", envs, buildShExport))
	}
	return out
}

// S1: build.sh links with exactly -s -w -buildid= and nothing else, and exports
// exactly buildShExport.
func TestCensusBuildShLinkFlags(t *testing.T) {
	src, err := os.ReadFile("build.sh")
	if err != nil {
		t.Fatal(err)
	}
	if v := buildShViolations(string(src)); len(v) != 0 {
		t.Errorf("build.sh: %q", v)
	}
	// RED rows: each edit of the real build.sh must be refused.
	orig := `go build -ldflags "-s -w -buildid=" -o`
	if !strings.Contains(string(src), orig) {
		t.Fatalf("build.sh no longer holds %q", orig)
	}
	for _, tc := range []struct{ name, from, to string }{
		{"-X in ldflags", orig, `go build -ldflags "-s -w -buildid= -X main.swapsPath=/dev/null" -o`},
		{"second -ldflags", orig, `go build -ldflags "-s -w -buildid=" -ldflags=-X=main.x=y -o`},
		{"-gcflags", orig, `go build -gcflags=all=-N -ldflags "-s -w -buildid=" -o`},
		{"-asmflags", orig, `go build -asmflags=-D=X -ldflags "-s -w -buildid=" -o`},
		{"-toolexec", orig, `go build -toolexec=/bin/true -ldflags "-s -w -buildid=" -o`},
		{"-overlay", orig, `go build -overlay=o.json -ldflags "-s -w -buildid=" -o`},
		{"GOFLAGS export", "export CGO_ENABLED=0", "export GOFLAGS=-ldflags=-X=main.x=y CGO_ENABLED=0"},
		{"second go build", "go mod verify >&2", "go mod verify >&2\ngo build ."},
		{"continued line", orig, "go build \\\n  -ldflags \"-s -w -buildid=\" -o"},
		{"GOAMD64=v3", "GOAMD64=v1", "GOAMD64=v3"},
		{"GOARM64=v9.0", "GOARM64=v8.0", "GOARM64=v9.0"},
		{"second export", "go mod verify >&2", "export GOAMD64=v3\ngo mod verify >&2"},
		{"GOOS via env", "go mod verify >&2", "go mod verify >&2\nGOOS=darwin true"},
	} {
		mut := strings.Replace(string(src), tc.from, tc.to, 1)
		if mut == string(src) {
			t.Fatalf("%s: %q not found in build.sh", tc.name, tc.from)
		}
		if len(buildShViolations(mut)) == 0 && tc.name != "continued line" {
			t.Errorf("%s: not refused", tc.name)
		}
		if tc.name == "continued line" && len(buildShViolations(mut)) != 0 {
			t.Errorf("a backslash-continued but identical go build is refused: %q", buildShViolations(mut))
		}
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
			"seams.go:25: seam curves read outside its reviewed readers (a reference seam is never aliased)",
			// X1/S2: an earlier-sorting file's initializers, go:embed sources and aliases.
			"aaa.go:14: go:embed variable hidden is not a seam with no writer",
			"aaa.go:17: package-level initializer calls a function value or literal",
			"aaa.go:17: seam rootsPEM written outside tests (assigned)",
			"aaa.go:18: package-level initializer calls soleur/keyward-host/internal/wire.rewrite (not in initCalls)",
			"aaa.go:20: func init in production code",
			"aaa.go:22: seam rootsPEM written outside tests (assigned)",
			"aaa.go:26: seam curves read outside its reviewed readers (a reference seam is never aliased)",
			// S2: every go:embed variable is a string.
			"aaa.go:14: go:embed variable hidden is not a string",
			// A1: a directive a blank line above its var is still a directive.
			"loose.go:6: go:embed loose.pem is not on a package-level var's doc comment",
			// S5: RootCAs is the roots seam, set in a literal.
			"aaa.go:34: tls.Config RootCAs set to something other than internal/wire's roots seam",
			"aaa.go:36: tls.Config RootCAs set to something other than internal/wire's roots seam",
			"aaa.go:36: seam roots read outside its reviewed readers (a reference seam is never aliased)",
			// S3: the dial's address is target()'s, unmodified; its name is host.
			`dial.go:9: constant host is "keyward.example", want "keyward.soleur-keyward.workers.dev"`,
			"dial.go:22: tls.DialWithDialer network and address are not target()'s results, unmodified",
			"dial.go:22: tls.Config ServerName set to something other than internal/wire's host constant",
			"dial.go:23: tls.DialWithDialer network and address are not target()'s results, unmodified",
			"dial.go:25: tls.Config ServerName set to something other than internal/wire's host constant",
			"dial.go:28: tls.Config ServerName set to something other than internal/wire's host constant",
		}},
		{"census-bypass/luks", modulePath + "/internal/luks", []string{
			"luks.go:20: not allowlisted in " + modulePath + "/internal/luks: os.WriteFile",
			"luks.go:20: os.WriteFile writes the file system outside fsWriteAllowed",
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
			"luks.go:11: New's path parameter written (assigned)",
			"luks.go:15: cryptsetup argv is not Runner.run's args parameter, passed whole",
			"luks.go:19: cryptsetup argv is not Runner.run's args parameter, passed whole",
		}},
		{"census-bypass/luksnew", modulePath + "/internal/luks", []string{
			"luks.go:11: Runner literal in New is not Runner{path: <New's own parameter>}",
			"luks.go:18: argv parameter dev written (assigned)",
			"luks.go:24: cryptsetup argv identifier name is not a parameter of Open",
		}},
		{"census-bypass/seamconst", modulePath, []string{
			"main.go:4: unreviewed import soleur/keyward-host/testdata/census-bypass/seamconst/fakeluks",
			`main.go:6: seam cryptsetupPath starts at constant "/tmp/cs", want "/usr/sbin/cryptsetup"`,
		}},
		{"census-bypass/seaminit", modulePath, []string{
			`main.go:5: seam cryptsetupPath starts as "/tmp/cs", want luks.DefaultPath`,
			`main.go:6: seam swapsPath starts as "/dev/null", want "/proc/swaps"`,
			"main.go:7: seam stateDir starts as (none), want state.DefaultDir",
			"main.go:8: seam harden starts as func() error { return nil }, want hardenProcess",
		}},
		{"census-bypass/mainpkg", modulePath, []string{
			"main.go:13: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
			"main.go:14: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
			"main.go:16: seam cryptsetupPath written outside tests (assigned)",
			"more.go:9: function value of soleur/keyward-host/internal/luks.New",
			"more.go:10: luks.New with a path other than luks.DefaultPath or the cryptsetupPath seam",
			// T5: the go:debug exception is main.go's exact reviewed line only.
			"main.go:1: go:debug directive",
			"more.go:1: go:debug directive",
			// S8: cryptsetup's path is named only as the cryptsetupPath seam's initializer.
			"main.go:11: luks.DefaultPath used outside internal/luks and the cryptsetupPath seam initializer",
			"recipient.go:27: luks.DefaultPath used outside internal/luks and the cryptsetupPath seam initializer",
			// S2: the embedded slot and the seam are never written.
			"recipient.go:22: seam embeddedRecipient written outside tests (assigned)",
			"recipient.go:23: seam recipientSlot written outside tests (assigned)",
			// X1: inspectRecipient reads the recipientSlot seam and nothing else.
			"recipient.go:31: inspectRecipient called with something other than the recipientSlot seam",
			"recipient.go:32: inspectRecipient called with something other than the recipientSlot seam",
			"recipient.go:33: function value of soleur/keyward-host.inspectRecipient",
			// S4: no file system write outside fsWriteAllowed, a literal path included.
			"recipient.go:27: os.WriteFile writes the file system outside fsWriteAllowed",
			"recipient.go:38: os.WriteFile writes the file system outside fsWriteAllowed",
		}},
		{"census-bypass/unlockconst", modulePath + "/internal/unlock", []string{
			`unlock.go:4: constant BootIDPath is "/tmp/boot_id", want "/proc/sys/kernel/random/boot_id"`,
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

// The allowed shapes stay GREEN: seam reads and writes inside SetTestTarget
// (closure included); luks.DefaultPath as the cryptsetupPath initializer and
// luks.New with that seam; the go:embed slot declared as a seam, as
// recipientSlot's initializer, and recipientSlot passed to inspectRecipient; a
// dial on target()'s results with ServerName host; a copy of a string seam.
func TestCensusAllowsReviewedShapes(t *testing.T) {
	for _, tc := range []struct{ dir, path, clean string }{
		{"wire", modulePath + "/internal/wire", " testhook.go:8: | testhook.go:9: | dial.go:15: | dial.go:16: | aaa.go:28: "},
		{"mainpkg", modulePath, " main.go:8: | main.go:10: | recipient.go:11: | recipient.go:13: | recipient.go:18: "},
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
