//go:build !linux

package main

import "errors"

// hardenProcess has no equivalent off Linux: enroll and unlock refuse (exit 2,
// reason=harden). The build ships linux binaries only; this file keeps go vet
// and go build working on a non-Linux machine. The census audits this file in
// its darwin/arm64 pass, which type-checks against the host's standard library,
// so the census itself runs on Linux (CI) only.
func hardenProcess() error {
	return errors.New("hardening is implemented for linux only")
}
