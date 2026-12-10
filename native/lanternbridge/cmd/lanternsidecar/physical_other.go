//go:build !windows

package main

import "errors"

// enablePhysicalBypass: only Windows needs (and has) the pinning — Android
// excludes the app uid from the VpnService, Linux the uid from the TUN.
func enablePhysicalBypass() error {
	return errors.New("--bypass-physical is Windows-only (the uid exclusion covers this platform)")
}
