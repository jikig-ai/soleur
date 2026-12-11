//go:build linux

package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"testing"
)

// hardenReport is what a re-executed child observes about itself after
// hardenProcess: the kernel's view, not the function's claims.
type hardenReport struct {
	Err      string `json:"err"`
	Dumpable int    `json:"dumpable"`
	CoreCur  uint64 `json:"core_cur"`
	CoreMax  uint64 `json:"core_max"`
	VmLckKB  int    `json:"vmlck_kb"`
	Euid     int    `json:"euid"`
	// A mapping created after hardening: found in /proc/self/smaps, and whether
	// the kernel marked it locked (VmFlags "lo"), which only MCL_FUTURE does.
	NewMapFound  bool `json:"new_map_found"`
	NewMapLocked bool `json:"new_map_locked"`
}

const hardenMarker = "KW_HARDEN_REPORT "

// runHardenChild re-execs the test binary so hardening (irreversible for the
// process) never touches the test runner itself.
func runHardenChild(t *testing.T) hardenReport {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^TestHardenProcessChild$")
	cmd.Env = append(os.Environ(), "KW_HARDEN_CHILD=1")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("child: %v\n%s", err, out)
	}
	for _, l := range strings.Split(string(out), "\n") {
		if rest, ok := strings.CutPrefix(l, hardenMarker); ok {
			var r hardenReport
			if err := json.Unmarshal([]byte(rest), &r); err != nil {
				t.Fatalf("report %q: %v", rest, err)
			}
			return r
		}
	}
	t.Fatalf("child printed no report:\n%s", out)
	return hardenReport{}
}

// TestHardenProcessChild is the child half; it does nothing in a normal run.
func TestHardenProcessChild(t *testing.T) {
	if os.Getenv("KW_HARDEN_CHILD") != "1" {
		t.Skip("child helper only")
	}
	r := hardenReport{Euid: os.Geteuid()}
	if err := hardenProcess(); err != nil {
		r.Err = err.Error()
	}
	d, _, e := syscall.RawSyscall(syscall.SYS_PRCTL, syscall.PR_GET_DUMPABLE, 0, 0)
	if e != 0 {
		r.Dumpable = -1
	} else {
		r.Dumpable = int(d)
	}
	var lim syscall.Rlimit
	if syscall.Getrlimit(syscall.RLIMIT_CORE, &lim) == nil {
		r.CoreCur, r.CoreMax = lim.Cur, lim.Max
	} else {
		r.CoreCur, r.CoreMax = 1, 1
	}
	if f, err := os.Open("/proc/self/status"); err == nil {
		s := bufio.NewScanner(f)
		for s.Scan() {
			if rest, ok := strings.CutPrefix(s.Text(), "VmLck:"); ok {
				r.VmLckKB, _ = strconv.Atoi(strings.TrimSpace(strings.TrimSuffix(strings.TrimSpace(rest), "kB")))
			}
		}
		f.Close()
	}
	r.NewMapFound, r.NewMapLocked = newMappingLocked()
	raw, _ := json.Marshal(r)
	fmt.Println(hardenMarker + string(raw))
	os.Exit(0)
}

// newMappingLocked maps a fresh anonymous page and reports whether smaps lists
// it and with VM_LOCKED: a secret allocated after hardening (P, R) lands in such
// a mapping, so MCL_CURRENT alone would leave it swappable.
func newMappingLocked() (found, locked bool) {
	m, err := syscall.Mmap(-1, 0, 1<<20, syscall.PROT_READ|syscall.PROT_WRITE, syscall.MAP_ANON|syscall.MAP_PRIVATE)
	if err != nil {
		return false, false
	}
	defer syscall.Munmap(m)
	m[0] = 1
	addr, err := strconv.ParseUint(strings.TrimPrefix(fmt.Sprintf("%p", &m[0]), "0x"), 16, 64)
	if err != nil {
		return false, false
	}
	raw, err := os.ReadFile("/proc/self/smaps")
	if err != nil {
		return false, false
	}
	in := false
	for _, l := range strings.Split(string(raw), "\n") {
		if f := strings.Fields(l); len(f) > 0 && strings.Contains(f[0], "-") && !strings.HasSuffix(f[0], ":") {
			lo, hi, _ := strings.Cut(f[0], "-")
			a, e1 := strconv.ParseUint(lo, 16, 64)
			b, e2 := strconv.ParseUint(hi, 16, 64)
			in = e1 == nil && e2 == nil && a <= addr && addr < b
			found = found || in
			continue
		}
		if in {
			if flags, ok := strings.CutPrefix(l, "VmFlags:"); ok {
				locked = strings.Contains(" "+flags+" ", " lo ")
			}
		}
	}
	return found, locked
}

// U18 (D4): hardenProcess really leaves the process non-dumpable with a zero
// core limit, and either locks its memory or reports the failure (exit 2 in
// cmdEnroll/cmdUnlock); it never silently half-hardens.
func TestHardenProcess(t *testing.T) {
	r := runHardenChild(t)
	if r.Dumpable != 0 {
		t.Fatalf("PR_GET_DUMPABLE = %d after hardening, want 0 (%+v)", r.Dumpable, r)
	}
	if r.CoreCur != 0 || r.CoreMax != 0 {
		t.Fatalf("RLIMIT_CORE = {%d, %d}, want {0, 0}", r.CoreCur, r.CoreMax)
	}
	if r.VmLckKB == 0 && r.Err == "" {
		t.Fatalf("mlockall reported success but VmLck is 0 kB (%+v)", r)
	}
	if !r.NewMapFound {
		t.Fatalf("the child could not find its post-hardening mapping in smaps (%+v)", r)
	}
	if r.Err == "" && !r.NewMapLocked {
		t.Fatalf("mlockall succeeded but a later mapping is not locked: MCL_FUTURE missing (%+v)", r)
	}
	t.Logf("euid %d, VmLck %d kB, err %q", r.Euid, r.VmLckKB, r.Err)
}
