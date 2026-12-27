//go:debug tlsmlkem=0

// Package main holds the luks.New and main-seam bypasses (C4, C5); RED rows only.
package main

import "soleur/keyward-host/internal/luks"

var cryptsetupPath = luks.DefaultPath

func good() luks.Runner   { return luks.New(cryptsetupPath) }
func direct() luks.Runner { return luks.New(luks.DefaultPath) }

func bad(p string) luks.Runner { return luks.New(p) }
func bad2() luks.Runner        { return luks.New("/bin/sh") }

func redirect() { cryptsetupPath = "/bin/sh" }

func main() {}
