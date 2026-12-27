//go:build linux

package main

import "syscall"

// hardenProcess runs before any secret exists (D4): no core file (RLIMIT_CORE 0),
// not dumpable (no core, no non-root ptrace or /proc/<pid>/mem), and every page
// locked so no secret can reach swap. Any failure refuses the command (exit 2).
func hardenProcess() error {
	if err := syscall.Setrlimit(syscall.RLIMIT_CORE, &syscall.Rlimit{Cur: 0, Max: 0}); err != nil {
		return err
	}
	if _, _, e := syscall.RawSyscall(syscall.SYS_PRCTL, syscall.PR_SET_DUMPABLE, 0, 0); e != 0 {
		return e
	}
	return syscall.Mlockall(syscall.MCL_CURRENT | syscall.MCL_FUTURE)
}
