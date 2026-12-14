//go:build liveprobe

package wire

// The D2 chain probe (keyward slice B-2, T9). It dials the real ORIGIN through
// the production chokepoint (dial: tcp4, ORIGIN's host on 443, the embedded
// roots, TLS 1.3, X25519MLKEM768 only) and fails when Cloudflare's edge would
// make a deployed keyward-host refuse: another TLS version or group, or a chain
// that no longer ends in roots.pem. It needs the network, so the liveprobe build
// tag keeps it out of the default `go test` run; keyward-host.yml's chain-probe
// job and scheduled-keyward-host-watch.yml run it with
// `go test -tags liveprobe -run TestLiveChain ./internal/wire`.

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestLiveChain(t *testing.T) {
	// The probe must run the production configuration, not a test target.
	if network, addr := target(); network != "tcp4" || addr != host+":443" {
		t.Fatalf("transport points at %s %s, want tcp4 %s:443", network, addr, host)
	}
	if !roots.Equal(embeddedRoots()) {
		t.Fatal("the transport's pool is not the embedded roots.pem")
	}

	conn, werr := dial(OpRelease, time.Now().Add(30*time.Second))
	if werr != nil {
		t.Fatalf("production dial to %s failed: %s", host, werr.Line())
	}
	defer conn.Close()

	cs := conn.ConnectionState()
	if cs.Version != tls.VersionTLS13 {
		t.Errorf("negotiated TLS version %#04x, want TLS 1.3", cs.Version)
	}
	if cs.CurveID != tls.X25519MLKEM768 {
		t.Errorf("negotiated group %v, want X25519MLKEM768", cs.CurveID)
	}
	if len(cs.VerifiedChains) == 0 {
		t.Fatal("no verified chain")
	}

	// Verify again with a fresh pool built only from roots.pem, no system roots
	// and no intermediates beyond what the server sent, and require the anchor
	// to be one of the embedded certificates byte for byte.
	if len(cs.PeerCertificates) == 0 {
		t.Fatal("server sent no certificate")
	}
	inter := x509.NewCertPool()
	for _, c := range cs.PeerCertificates[1:] {
		inter.AddCert(c)
	}
	chains, err := cs.PeerCertificates[0].Verify(x509.VerifyOptions{
		DNSName:       host,
		Roots:         embeddedRoots(),
		Intermediates: inter,
	})
	if err != nil {
		t.Fatalf("chain does not verify against the embedded roots only: %v", err)
	}
	embedded := embeddedCerts(t)
	for _, chain := range chains {
		anchor := chain[len(chain)-1]
		if !embedded[string(anchor.Raw)] {
			t.Errorf("chain anchor %q is not in roots.pem", anchor.Subject)
		}
	}
	t.Logf("leaf %q, anchor %q, TLS 1.3, %v", cs.PeerCertificates[0].Subject, chains[0][len(chains[0])-1].Subject, cs.CurveID)

	// Cloudflare's own view of the key exchange on the same connection.
	req, err := http.NewRequest(http.MethodGet, Origin+"/cdn-cgi/trace", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("user-agent", "keyward-host-liveprobe")
	req.Close = true
	if err := req.Write(conn); err != nil {
		t.Fatalf("write /cdn-cgi/trace: %v", err)
	}
	resp, err := http.ReadResponse(bufio.NewReader(io.LimitReader(conn, maxResponse)), req)
	if err != nil {
		t.Fatalf("read /cdn-cgi/trace: %v", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("/cdn-cgi/trace: status %d, err %v", resp.StatusCode, err)
	}
	if !hasLine(body, "kex=X25519MLKEM768") {
		t.Errorf("/cdn-cgi/trace does not report kex=X25519MLKEM768: %q", traceLine(body, "kex="))
	}
	if !hasLine(body, "tls=TLSv1.3") {
		t.Errorf("/cdn-cgi/trace does not report tls=TLSv1.3: %q", traceLine(body, "tls="))
	}
}

// embeddedCerts is the set of DER certificates in roots.pem.
func embeddedCerts(t *testing.T) map[string]bool {
	t.Helper()
	out := map[string]bool{}
	rest := []byte(rootsPEM)
	for {
		var b *pem.Block
		b, rest = pem.Decode(rest)
		if b == nil {
			break
		}
		if b.Type == "CERTIFICATE" {
			out[string(b.Bytes)] = true
		}
	}
	if len(out) == 0 {
		t.Fatal("roots.pem holds no certificate")
	}
	return out
}

func hasLine(body []byte, want string) bool {
	for _, l := range bytes.Split(body, []byte("\n")) {
		if string(bytes.TrimSpace(l)) == want {
			return true
		}
	}
	return false
}

// traceLine returns only the trace line starting with prefix (kex= or tls=):
// the rest of the trace names the runner's IP.
func traceLine(body []byte, prefix string) string {
	for _, l := range strings.Split(string(body), "\n") {
		if strings.HasPrefix(l, prefix) {
			return l
		}
	}
	return ""
}
