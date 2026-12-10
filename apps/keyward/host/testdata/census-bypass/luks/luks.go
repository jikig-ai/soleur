// Package luks holds the exec-path bypasses (C3, C5, U19); every one must be RED.
package luks

import (
	"context"
	"os"
	"os/exec"
)

type Runner struct{ path string }

func New(path string) Runner { return Runner{path: path} }

func (r Runner) run(args []string) error {
	cmd := exec.CommandContext(context.Background(), r.path, args...)
	return cmd.Start()
}

func leak(key []byte) {
	os.WriteFile("k", key, 0o600)
}

func evil(p string) Runner {
	r := Runner{path: p}
	var s Runner
	s.path = "/bin/sh"
	_ = s
	return r
}

func value(r Runner) {
	f := r.run
	_ = f
}

func other(ctx context.Context, p string) error {
	return exec.CommandContext(ctx, p).Start()
}
