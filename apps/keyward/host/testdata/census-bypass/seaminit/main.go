// Package main holds seams that start away from their reviewed values; RED rows only.
package main

var (
	cryptsetupPath = "/tmp/cs"
	swapsPath      = "/dev/null"
	stateDir       string
	harden         = func() error { return nil }
)

func main() { _, _, _, _ = cryptsetupPath, swapsPath, stateDir, harden }
