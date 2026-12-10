// Package luks holds the argv rewrites inside the exec chokepoint (Guard 4); RED rows only.
package luks

import (
	"context"
	"os/exec"
)

type Runner struct{ path string }

func New(path string) Runner { path = "/bin/sh"; return Runner{path: path} }

func (r Runner) run(args []string) error {
	args[0] = "luksKillSlot"
	return exec.CommandContext(context.Background(), r.path, args...).Start()
}

func prefixed(r Runner, args []string) error {
	return exec.CommandContext(context.Background(), r.path, append([]string{"luksErase"}, args...)...).Start()
}
