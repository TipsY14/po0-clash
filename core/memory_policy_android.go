//go:build android

package main

import (
	"os"
	"runtime/debug"
)

func init() {
	if os.Getenv("GOMEMLIMIT") == "" {
		debug.SetMemoryLimit(160 << 20)
	}
	if os.Getenv("GOGC") == "" {
		debug.SetGCPercent(100)
	}
}
