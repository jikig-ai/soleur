package main

import (
	"testing"
	"time"

	"soleur/keyward-host/internal/wire"
)

// seams sets main's seams for one test and restores them. Only tests reach it;
// the census refuses any assignment to these variables in non-test code.
type seams struct {
	recipient []byte
	harden    func() error
	client    func(time.Duration) *wire.Client
	stateDir  string
	runDir    string
	mapperDir string
	cs        string
	bootID    func() (string, error)
	swaps     string
}

func withSeams(t *testing.T, s seams) {
	t.Helper()
	o := seams{recipientSlot(), harden, newClient, stateDir, runDir, mapperDir, cryptsetupPath, bootID, swapsPath}
	rec := s.recipient
	recipientSlot = func() []byte { return rec }
	harden, newClient, stateDir, runDir, mapperDir, cryptsetupPath, bootID, swapsPath =
		s.harden, s.client, s.stateDir, s.runDir, s.mapperDir, s.cs, s.bootID, s.swaps
	t.Cleanup(func() {
		orec := o.recipient
		recipientSlot = func() []byte { return orec }
		harden, newClient, stateDir, runDir, mapperDir, cryptsetupPath, bootID, swapsPath =
			o.harden, o.client, o.stateDir, o.runDir, o.mapperDir, o.cs, o.bootID, o.swaps
	})
}
