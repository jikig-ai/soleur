//go:build linux && luks_integration

package main

import "testing"

// U18 root variant, run by the keyward-host.yml luks job under sudo: as root,
// hardening must fully succeed and lock the process's pages.
func TestHardenProcessRoot(t *testing.T) {
	r := runHardenChild(t)
	if r.Euid != 0 {
		t.Fatalf("run as root (euid %d)", r.Euid)
	}
	if r.Err != "" || r.Dumpable != 0 || r.CoreCur != 0 || r.CoreMax != 0 || r.VmLckKB <= 0 {
		t.Fatalf("hardening as root: %+v", r)
	}
}
