//go:build !linux && !android && !windows

package main

import "net"

// The own-process check walks /proc/self/fd (Linux/Android) or the owner-pid
// TCP table (Windows, ownprocess_windows.go). Elsewhere the
// chained bypass relay is not offered: --upstream-socks refuses to start
// (startChainedBypass), so «Lantern over WARP» is honestly unavailable
// there instead of serving an open relay.
func ownProcessCheckSupported() bool { return false }

func ownProcessConn(net.Conn) bool { return false }
