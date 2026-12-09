// Zero-dependency Go >= 1.25 stdlib TLS 1.3 X25519MLKEM768 probe for
// scripts/probe-pqc-compliance.sh (ADR-343 / #13768).
//
// Builds with GOWORK=off without go.mod. Requires Go >= 1.25 for
// tls.ConnectionState.CurveID (fails closed at compile time on older Go).
package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var safeHostRe = regexp.MustCompile(`^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$`)

type probeResult struct {
	Status        string `json:"status"`
	Backend       string `json:"backend"`
	Protocol      string `json:"protocol"`
	Host          string `json:"host"`
	Port          int    `json:"port"`
	TLSVersion    string `json:"tls_version"`
	ObservedGroup string `json:"observed_group"`
	RawGroup      string `json:"raw_group"`
	Cause         string `json:"cause"`
	Error         string `json:"error"`
}

func scrubText(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for _, r := range s {
		if r < 0x20 || r == 0x7f || r == 0x2028 || r == 0x2029 {
			b.WriteByte(' ')
		} else {
			b.WriteRune(r)
		}
	}
	out := strings.ReplaceAll(strings.TrimSpace(b.String()), "::", ": :")
	if len(out) > 200 {
		out = out[:200]
	}
	return out
}

func classifyCurve(cid tls.CurveID) (observed string, raw string, ok bool) {
	switch cid {
	case tls.X25519MLKEM768:
		return "X25519MLKEM768", "X25519MLKEM768", true
	case tls.X25519:
		return "classical", "X25519", true
	case tls.CurveP256:
		return "classical", "P-256", true
	case tls.CurveP384:
		return "classical", "P-384", true
	case tls.CurveP521:
		return "classical", "P-521", true
	default:
		return "", fmt.Sprintf("0x%04x", uint16(cid)), false
	}
}

func classifyError(err error) string {
	if err == nil {
		return ""
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return "timeout"
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		return "timeout"
	}
	var dnsErr *net.DNSError
	if errors.As(err, &dnsErr) {
		return "dns_error"
	}
	var certUnknown x509.UnknownAuthorityError
	var certHost x509.HostnameError
	var certInvalid x509.CertificateInvalidError
	if errors.As(err, &certUnknown) || errors.As(err, &certHost) || errors.As(err, &certInvalid) {
		return "cert_verify_error"
	}
	msg := strings.ToLower(err.Error())
	if strings.Contains(msg, "protocol version") || strings.Contains(msg, "unsupported version") {
		return "tls_version_downgrade"
	}
	return "tls_handshake_error"
}

// probeTLS dials addr (usually host:port), validates TLS 1.3 + certificate chain
// against serverName (or host when serverName is empty), and classifies CurveID.
// rootCAs is nil in production (system trust store) and injected only by unit tests.
func probeTLS(host string, port int, dialAddr string, timeout time.Duration, rootCAs *x509.CertPool) probeResult {
	res := probeResult{
		Status:   "error",
		Backend:  "go",
		Protocol: "tls",
		Host:     scrubText(host),
		Port:     port,
	}
	if !safeHostRe.MatchString(host) {
		res.Cause = "invalid_host"
		res.Error = "host failed strict hostname validation"
		return res
	}
	if port < 1 || port > 65535 {
		res.Cause = "invalid_port"
		res.Error = "port must be in 1..65535"
		return res
	}
	if dialAddr == "" {
		dialAddr = net.JoinHostPort(host, strconv.Itoa(port))
	}

	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	dialer := &tls.Dialer{
		NetDialer: &net.Dialer{Timeout: timeout},
		Config: &tls.Config{
			MinVersion:         tls.VersionTLS13,
			ServerName:         host,
			InsecureSkipVerify: false,
			RootCAs:            rootCAs,
			CurvePreferences: []tls.CurveID{
				tls.X25519MLKEM768,
				tls.X25519,
				tls.CurveP256,
			},
		},
	}

	conn, err := dialer.DialContext(ctx, "tcp", dialAddr)
	if err != nil {
		res.Cause = classifyError(err)
		res.Error = scrubText(err.Error())
		return res
	}
	defer conn.Close()

	tlsConn, ok := conn.(*tls.Conn)
	if !ok {
		res.Cause = "tls_handshake_error"
		res.Error = "dialer did not return *tls.Conn"
		return res
	}

	st := tlsConn.ConnectionState()
	if st.Version != tls.VersionTLS13 {
		res.TLSVersion = fmt.Sprintf("0x%04x", st.Version)
		res.Cause = "tls_version_downgrade"
		res.Error = "negotiated TLS version is not TLS 1.3"
		return res
	}
	res.TLSVersion = "TLSv1.3"

	if st.CurveID == 0 {
		res.Cause = "missing_curve_id"
		res.Error = "TLS 1.3 connection reported zero CurveID"
		return res
	}
	obs, raw, known := classifyCurve(st.CurveID)
	res.RawGroup = raw
	if !known {
		res.Cause = "unknown_curve_id"
		res.Error = fmt.Sprintf("unrecognized TLS 1.3 CurveID %s", raw)
		return res
	}
	res.Status = "ok"
	res.ObservedGroup = obs
	return res
}

func main() {
	host := flag.String("host", "", "target hostname")
	port := flag.Int("port", 443, "target TCP port")
	timeoutSec := flag.Int("timeout", 10, "handshake timeout in seconds")
	flag.Parse()

	if *host == "" || *timeoutSec < 1 || *timeoutSec > 120 {
		fmt.Fprintln(os.Stderr, "usage: tls_probe -host <hostname> [-port 443] [-timeout 10]")
		os.Exit(2)
	}

	res := probeTLS(*host, *port, "", time.Duration(*timeoutSec)*time.Second, nil)
	enc := json.NewEncoder(os.Stdout)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(res); err != nil {
		fmt.Fprintf(os.Stderr, "json encode error: %v\n", err)
		os.Exit(2)
	}
}
