package main

import (
	_ "embed"
	"os"

	"soleur/keyward-host/internal/luks"
)

//go:embed recipient.txt
var embeddedRecipient string

var recipientSlot = embeddedRecipient

func inspectRecipient(raw string) {}

// Reviewed: the slot passed straight to its reader.
func read() { inspectRecipient(recipientSlot) }

// Writes to the embedded slot or the seam.
func rewrite(x string) {
	embeddedRecipient = x
	recipientSlot += x
}

// cryptsetup's path is only ever handed to luks.New through the seam.
func replace() { os.WriteFile(luks.DefaultPath, nil, 0o755) }

// X1: the reader reads only the recipientSlot seam, in a direct call.
func forged() {
	inspectRecipient("age1pq1forged")
	inspectRecipient(embeddedRecipient)
	f := inspectRecipient
	f(recipientSlot)
}

// S4: no file system write outside fsWriteAllowed, whatever the path.
func plant() { os.WriteFile("/usr/sbin/"+"cryptsetup", nil, 0o755) }
