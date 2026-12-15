package testkw

import (
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
)

// Seen is one request the fake Worker received.
type Seen struct {
	Path    string
	Counter uint64
	Sha     string
	Body    string
	SigOK   bool
	Status  int
}

// Worker models the keyward Worker's release and enroll decisions closely enough
// for client tests: signature over the canonical bytes of the bytes received,
// counter class with replay, enroll window and isEnrollRetry. The Guard 3 oracle
// is still policy.js itself (see unlock tests); this model only answers.
type Worker struct {
	mu          sync.Mutex
	HostPub     string
	LastCounter uint64
	LastSha     string
	Window      bool
	RSha        string
	AgeR        string
	KekVersion  int
	Passphrase  string
	Seen        []Seen
	SeqLog      string
	// hook may answer a request itself (status -1 drops the connection). It is
	// read under mu by ServeHTTP, so it is set only through SetHook.
	hook Hook
}

// Hook answers request n to path itself when handled is true.
type Hook func(w *Worker, path string, n int) (status int, body string, handled bool)

// SetHook installs h under the Worker's lock (a plain field write would race
// with ServeHTTP's read on the server goroutine).
func (w *Worker) SetHook(h Hook) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.hook = h
}

// NewWorker returns a model with kek_version 1 and a fixed passphrase.
func NewWorker() *Worker {
	return &Worker{KekVersion: 1, Passphrase: "d8d531adbb6ccc43b0d6a39487b9e64d97f22f5be333835f0b204cae9aeb17e0"}
}

// Requests returns a copy of what was seen.
func (w *Worker) Requests() []Seen {
	w.mu.Lock()
	defer w.mu.Unlock()
	return append([]Seen(nil), w.Seen...)
}

// Count returns how many requests hit path.
func (w *Worker) Count(path string) int {
	n := 0
	for _, s := range w.Requests() {
		if s.Path == path {
			n++
		}
	}
	return n
}

func canonical(path, label string, counter uint64, sha string) string {
	return strings.Join([]string{"keyward/v2", "https://" + Host, "ed25519", "POST", path, label, strconv.FormatUint(counter, 10), sha}, "\n")
}

func verify(pubB64, sigB64, msg string) bool {
	der, err := base64.StdEncoding.DecodeString(pubB64)
	if err != nil {
		return false
	}
	k, err := x509.ParsePKIXPublicKey(der)
	if err != nil {
		return false
	}
	pk, ok := k.(ed25519.PublicKey)
	sig, err := base64.StdEncoding.DecodeString(sigB64)
	return ok && err == nil && ed25519.Verify(pk, []byte(msg), sig)
}

func (w *Worker) seq(line string) {
	if w.SeqLog == "" {
		return
	}
	f, err := os.OpenFile(w.SeqLog, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err == nil {
		fmt.Fprintln(f, line)
		f.Close()
	}
}

// ServeHTTP answers /v1/release and /v1/enroll.
func (w *Worker) ServeHTTP(rw http.ResponseWriter, req *http.Request) {
	raw, _ := io.ReadAll(req.Body)
	sumb := sha256.Sum256(raw)
	sha := hex.EncodeToString(sumb[:])
	var b struct {
		Label   string `json:"label"`
		Counter uint64 `json:"counter"`
		HostPub string `json:"host_pub"`
		AgeR    string `json:"age_r"`
		RSha    string `json:"r_sha256"`
	}
	json.Unmarshal(raw, &b)
	w.mu.Lock()
	n := len(w.Seen)
	seen := Seen{Path: req.URL.Path, Counter: b.Counter, Sha: sha, Body: string(raw)}
	status, body := 0, ""
	if h := w.hook; h != nil {
		w.mu.Unlock()
		s, bd, handled := h(w, req.URL.Path, n)
		w.mu.Lock()
		if handled {
			status, body = s, bd
		}
	}
	if status == 0 {
		status, body, seen.SigOK = w.decide(req.URL.Path, b.Label, b.Counter, b.HostPub, b.AgeR, b.RSha, sha, req.Header.Get("sig"))
	}
	seen.Status = status
	w.Seen = append(w.Seen, seen)
	w.mu.Unlock()
	if status == -1 {
		hj, _ := rw.(http.Hijacker)
		c, _, _ := hj.Hijack()
		c.Close()
		return
	}
	w.seq(fmt.Sprintf("POST %s %d", req.URL.Path, status))
	rw.WriteHeader(status)
	io.WriteString(rw, body)
}

func refused(status int, reason string) (int, string) {
	return status, `{"error":"refused","reason":"` + reason + `"}`
}

func (w *Worker) decide(path, label string, counter uint64, hostPub, ageR, rSha, sha, sig string) (int, string, bool) {
	switch path {
	case "/v1/release":
		if w.HostPub == "" {
			s, b := refused(401, "not_enrolled")
			return s, b, false
		}
		if !verify(w.HostPub, sig, canonical(path, label, counter, sha)) {
			s, b := refused(401, "signature")
			return s, b, false
		}
		replay := counter == w.LastCounter && sha == w.LastSha
		if !replay && counter <= w.LastCounter {
			s, b := refused(409, "counter")
			return s, b, true
		}
		w.LastCounter, w.LastSha = counter, sha
		return 200, fmt.Sprintf(`{"passphrase":%q,"kek_version":%d}`, w.Passphrase, w.KekVersion), true
	case "/v1/enroll":
		ok := verify(hostPub, sig, canonical(path, label, counter, sha))
		if ok && counter == 0 && w.HostPub == hostPub && w.LastCounter == 0 && w.RSha == rSha {
			return 200, fmt.Sprintf(`{"enrolled":true,"kek_version":%d}`, w.KekVersion), true
		}
		if !w.Window {
			s, b := refused(409, "no_window")
			return s, b, ok
		}
		if !ok {
			s, b := refused(401, "signature")
			return s, b, false
		}
		if counter != 0 {
			s, b := refused(400, "counter")
			return s, b, true
		}
		w.HostPub, w.LastCounter, w.LastSha, w.Window, w.RSha, w.AgeR = hostPub, 0, "", false, rSha, ageR
		return 200, fmt.Sprintf(`{"enrolled":true,"kek_version":%d}`, w.KekVersion), true
	}
	return 404, `{"error":"not_found"}`, false
}
