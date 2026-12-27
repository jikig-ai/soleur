// A1: a //go:embed directive a blank line above its var; RED row only.
package wire

import _ "embed"

//go:embed loose.pem

var loose string
