//go:build !linux

package main

import "errors"

// hardenProcess has no equivalent off Linux: enroll and unlock refuse (exit 2,
// reason=harden). The build ships linux binaries only; this file keeps go vet
// and the census working on a developer's non-Linux machine.
func hardenProcess() error {
	return errors.New("hardening is implemented for linux only")
}
