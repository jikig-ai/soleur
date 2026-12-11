// Package main: a seam whose initializer text is reviewed but whose constant is not (S3); RED rows only.
package main

import luks "soleur/keyward-host/testdata/census-bypass/seamconst/fakeluks"

var cryptsetupPath = luks.DefaultPath

func main() { _ = cryptsetupPath }
