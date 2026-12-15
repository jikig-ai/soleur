package main

import (
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"regexp"

	"filippo.io/age"
)

// The operator's post-quantum recovery recipient (requirement 5: it reaches the
// host inside this binary, fetched from GitHub and checked against the sha256 in
// user_data, never through Cloudflare or keyward). Committed empty in B-1a; B-2
// (#13890) fills it from the operator's own act-1 record. A string, so no copy of
// it can be written through (the census requires every //go:embed seam be one).
//
//go:embed recipient.txt
var embeddedRecipient string

// The plan's shape is ^age1pq1[02-9ac-hj-np-z]{1952}$; Go's regexp caps a
// repeat count at 1000, so the length is checked separately.
var recipientRE = regexp.MustCompile(`^age1pq1[02-9ac-hj-np-z]+$`)

const recipientLen = len("age1pq1") + 1952

// testRecipientSHA256 is sha256 of testdata/recipient-test.txt's recipient (its
// identity was discarded at generation). A binary carrying it refuses at run time.
const testRecipientSHA256 = "62a05e73540233503c0f56167e87cef3a0b10b6a3f498743a498c8a0527b68f8"

type recipientInfo struct {
	recipient *age.HybridRecipient // parsed once; nil unless present
	sha256    string
	present   bool
	checkOnly bool   // the synthetic test recipient
	problem   string // "" when usable; else absent, malformed or test_recipient
}

// inspectRecipient reads the slot: exactly the recipient string plus at most one
// trailing "\n"; anything else is malformed. Production code calls it only with
// the recipientSlot seam (census_test.go).
func inspectRecipient(s string) recipientInfo {
	if n := len(s); n > 0 && s[n-1] == '\n' {
		s = s[:n-1]
	}
	if s == "" {
		return recipientInfo{problem: "absent"}
	}
	sum := sha256.Sum256([]byte(s))
	ri := recipientInfo{sha256: hex.EncodeToString(sum[:])}
	if len(s) != recipientLen || !recipientRE.MatchString(s) {
		ri.problem = "malformed"
		return ri
	}
	r, err := age.ParseHybridRecipient(s)
	if err != nil {
		ri.problem = "malformed"
		return ri
	}
	ri.recipient, ri.present = r, true
	if ri.sha256 == testRecipientSHA256 {
		ri.checkOnly = true
		ri.problem = "test_recipient"
	}
	return ri
}
