package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"testing"
	"time"
)

// P2x: --deadline's ceiling (maxEnrollDeadline) is the Worker's enroll window,
// LIMITS.windowMaxS in apps/keyward/worker/src/config.js.
func TestWorkerWindowParity(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "worker", "src", "config.js"))
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`(?m)^\s*windowMaxS: (\d+),$`).FindAllSubmatch(raw, -1)
	if len(m) != 1 {
		t.Fatalf("config.js: %d `windowMaxS: <n>,` lines, want exactly 1", len(m))
	}
	n, err := strconv.Atoi(string(m[0][1]))
	if err != nil {
		t.Fatalf("windowMaxS %s: %v", m[0][1], err)
	}
	if host := int(maxEnrollDeadline / time.Second); host != n {
		t.Fatalf("maxEnrollDeadline %d s, Worker windowMaxS %d s", host, n)
	}
}
