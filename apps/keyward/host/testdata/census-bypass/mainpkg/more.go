//go:debug tlsmlkem=1

package main

import "soleur/keyward-host/internal/luks"

var swapsPath = "/proc/swaps"

func viaValue() luks.Runner     { f := luks.New; return f(cryptsetupPath) }
func viaOtherSeam() luks.Runner { return luks.New(swapsPath) }
