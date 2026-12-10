package main

import (
	_ "embed"
	"os"

	"soleur/keyward-host/internal/luks"
)

//go:embed recipient.txt
var embeddedRecipient []byte

var recipientSlot = embeddedRecipient

func inspectRecipient(raw []byte) {}

// Reviewed: the slot passed straight to its reader.
func read() { inspectRecipient(recipientSlot) }

// Writes through the embedded bytes or an alias of the slot.
func rewrite(x []byte) {
	copy(embeddedRecipient, x)
	embeddedRecipient[0] = 'a'
	slot := recipientSlot
	copy(slot, x)
}

// cryptsetup's path is only ever handed to luks.New through the seam.
func replace() { os.WriteFile(luks.DefaultPath, nil, 0o755) }
