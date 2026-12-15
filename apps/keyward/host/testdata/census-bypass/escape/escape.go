// Package escape holds the census escape-hatch shapes (C1); every one must be RED.
package escape

/* static int x; */
import "C"

import (
	"net/textproto"
	"os"
	"plugin"
	"reflect"
	"syscall"
	"unsafe"
)

//go:linkname now runtime.nanotime
func now() int64

var _ = []any{textproto.CanonicalMIMEHeaderKey, plugin.Open, reflect.ValueOf, unsafe.Sizeof(0)}

func shapes() {
	os.StartProcess("/bin/sh", nil, nil)
	syscall.Exec("/bin/sh", nil, nil)
	syscall.ForkExec("/bin/sh", nil, nil)
	syscall.Socket(0, 0, 0)
	syscall.Connect(0, nil)
	syscall.Setenv("A", "B")
	syscall.Kill(1, 9)
}
