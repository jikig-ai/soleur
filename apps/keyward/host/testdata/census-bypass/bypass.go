// Package bypass is the census control fixture: every shape here must be RED.
// It lives under testdata, so it is never built or shipped.
package bypass

import (
	"crypto/tls"
	"crypto/x509"
	"net"
	nethttp "net/http"
	"os"
	"os/exec"
)

func shapes() {
	nethttp.Get("https://keyward.soleur-keyward.workers.dev")
	_ = &nethttp.Client{Transport: &nethttp.Transport{}}
	tls.Dial("tcp", "x:443", &tls.Config{InsecureSkipVerify: true, VerifyPeerCertificate: nil})
	x509.SystemCertPool()
	os.Setenv("R", "secret")
	exec.Command("cryptsetup", "luksKillSlot")
	net.DialTCP("tcp", nil, nil)
}
