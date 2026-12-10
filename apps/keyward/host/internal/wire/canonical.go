// Package wire is keyward-host's only network path: the signed-bytes definition
// (a mirror of apps/keyward/worker/src/crypto.js canonical()) and the PQ-only,
// fail-closed TLS transport (ADR-341, Guard 1 and Guard 2 of the slice B plan).
package wire

import (
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"strconv"
	"strings"
)

// Origin is the one origin keyward answers at. It is bound into every signature,
// so it must equal ORIGIN in apps/keyward/worker/src/config.js (a test reads that literal).
const Origin = "https://keyward.soleur-keyward.workers.dev"

// Suite is the fixed signing suite bound into the canonical bytes.
const Suite = "ed25519"

const signPrefix = "keyward/v2"

// Canonical returns the exact bytes the Worker verifies:
// keyward/v2\n<ORIGIN>\ned25519\n<METHOD>\n<PATH>\n<label>\n<counter>\n<sha256_hex(body)>.
// Any field holding \n or \r is refused, the same check as crypto.js.
func Canonical(method, path, label, counterOrNonce, bodySHA256 string) (string, error) {
	fields := []string{method, path, label, counterOrNonce, bodySHA256}
	for _, f := range fields {
		if strings.ContainsAny(f, "\n\r") {
			return "", errors.New("canonical: field must be a single-line string")
		}
	}
	return strings.Join(append([]string{signPrefix, Origin, Suite}, fields...), "\n"), nil
}

// SHA256Hex is lowercase hex sha256.
func SHA256Hex(b []byte) string {
	s := sha256.Sum256(b)
	return hex.EncodeToString(s[:])
}

// Sign signs the canonical bytes of a POST to path with the host key and returns
// the base64 signature. body is the exact byte string that will be sent.
func Sign(key ed25519.PrivateKey, path, label string, counter uint64, body []byte) (string, error) {
	msg, err := Canonical("POST", path, label, strconv.FormatUint(counter, 10), SHA256Hex(body))
	if err != nil {
		return "", err
	}
	return base64.StdEncoding.EncodeToString(ed25519.Sign(key, []byte(msg))), nil
}

func spki(pub ed25519.PublicKey) []byte {
	der, err := x509.MarshalPKIXPublicKey(pub)
	if err != nil {
		panic("wire: ed25519 SPKI encoding failed: " + err.Error())
	}
	return der
}

// HostPub is the base64 SPKI DER of the host key (60 characters), as the Worker stores it.
func HostPub(pub ed25519.PublicKey) string {
	return base64.StdEncoding.EncodeToString(spki(pub))
}

// Fingerprint is the first 16 hex of sha256(SPKI DER), the Worker's crypto.js fingerprint().
func Fingerprint(pub ed25519.PublicKey) string {
	return SHA256Hex(spki(pub))[:16]
}
