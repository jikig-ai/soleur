// Package luks holds Runner and argv-identifier rewrites (S6, S7); RED rows only.
package luks

import (
	"context"
	"os/exec"
)

type Runner struct{ path string }

func New(path string) Runner { return Runner{path: "/bin/sh"} }

func (r Runner) run(args []string) error {
	return exec.CommandContext(context.Background(), r.path, args...).Start()
}

func (r Runner) Present(dev string) error {
	dev = "/dev/sda"
	return r.run([]string{"open", "--test-passphrase", "--key-file=-", dev})
}

func (r Runner) Open(dev string) error {
	name := "root"
	return r.run([]string{"open", "--key-file=-", dev, name})
}
