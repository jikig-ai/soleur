// Zero-dependency Go >= 1.25 stdlib TLS 1.3 X25519MLKEM768 probe for
// scripts/probe-pqc-compliance.sh (ADR-343 / #13768).
//
// Builds with CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local GO111MODULE=off
// without go.mod. Requires Go >= 1.25 for tls.ConnectionState.CurveID
// (fails closed at compile time on older Go).
//
// Under GO111MODULE=off, Go's toolchain defaults GODEBUG to Go 1.20 compat
// mode (tlsmlkem=0), which silently strips X25519MLKEM768 even from explicit
// tls.Config.CurvePreferences in Go 1.25. Pin tlsmlkem=1 in DefaultGODEBUG so
// both the compiled binary and `go test` always negotiate X25519MLKEM768.

//go:debug tlsmlkem=1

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
	"syscall"
	"time"
)

var safeHostRe = regexp.MustCompile(`^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z][A-Za-z0-9-]{1,62}$`)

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
	out := strings.TrimSpace(b.String())
	for strings.Contains(out, "::") {
		out = strings.ReplaceAll(out, "::", ": :")
	}
	runes := []rune(out)
	if len(runes) > 200 {
		out = string(runes[:200])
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
	var certVerify *tls.CertificateVerificationError
	var certUnknown x509.UnknownAuthorityError
	var certHost x509.HostnameError
	var certInvalid x509.CertificateInvalidError
	if errors.As(err, &certVerify) || errors.As(err, &certUnknown) || errors.As(err, &certHost) || errors.As(err, &certInvalid) {
		return "cert_verify_error"
	}
	msg := strings.ToLower(err.Error())
	if strings.Contains(msg, "non-public ip") {
		return "non_public_ip"
	}
	if strings.Contains(msg, "protocol version") || strings.Contains(msg, "unsupported version") {
		return "tls_version_downgrade"
	}
	return "tls_handshake_error"
}

func isPublicIP(ip net.IP) bool {
	if ip == nil {
		return false
	}
	if v4 := ip.To4(); v4 != nil && v4[0] == 100 && (v4[1]&0xc0) == 64 {
		// RFC 6598 CGNAT (100.64.0.0/10)
		return false
	}
	return ip.IsGlobalUnicast() && !ip.IsPrivate() && !ip.IsLoopback() &&
		!ip.IsLinkLocalUnicast() && !ip.IsLinkLocalMulticast() && !ip.IsUnspecified()
}

// probeTLS dials dialAddr (or host:port when dialAddr is empty), enforces TLS 1.3 +
// certificate verification against host (SNI + hostname), and classifies CurveID.
// When dialAddr is empty (production path), non-public resolved IPs are refused before connect.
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
		res.Error = "host failed strict FQDN validation"
		return res
	}
	if port < 1 || port > 65535 {
		res.Cause = "invalid_port"
		res.Error = "port must be in 1..65535"
		return res
	}
	enforcePublicIP := dialAddr == ""
	if dialAddr == "" {
		dialAddr = net.JoinHostPort(host, strconv.Itoa(port))
	}

	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	nd := &net.Dialer{Timeout: timeout}
	if enforcePublicIP {
		nd.Control = func(network, address string, _ syscall.RawConn) error {
			ipStr, _, err := net.SplitHostPort(address)
			if err != nil {
				return fmt.Errorf("non-public ip check failed: %w", err)
			}
			ip := net.ParseIP(ipStr)
			if !isPublicIP(ip) {
				return fmt.Errorf("refusing to dial non-public ip %s", ipStr)
			}
			return nil
		}
	}

	dialer := &tls.Dialer{
		NetDialer: nd,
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
