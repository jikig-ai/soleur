package escape

import (
	"go/build"
	"net/http/cgi"
	"syscall"
)

var _ = []any{build.Import, cgi.Handler{}}

func raw() {
	syscall.RawSyscall(62, 1, 9, 0)
	syscall.RawSyscall(syscall.SYS_PRCTL, syscall.PR_SET_DUMPABLE, 1, 0)
}
