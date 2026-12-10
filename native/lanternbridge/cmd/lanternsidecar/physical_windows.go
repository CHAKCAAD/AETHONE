//go:build windows

// AETHONE round 32 — Windows: pin the sidecar's own sockets to the PHYSICAL
// uplink so they never enter AETHONE's TUN (see bypassproxy.go). The same
// technique the runner's bypass relay uses (desktop_shared/windows_net.cpp):
// IP_UNICAST_IF / IPV6_UNICAST_IF on the interface that owns the 0.0.0.0/0
// route (the TUN only installs 0.0.0.0/1 + 128.0.0.0/1), names resolved over
// that interface's own DNS servers (public fallbacks), never the TUN's
// fake-ip resolver.
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

const (
	ipUnicastIf   = 31 // IP_UNICAST_IF (ws2ipdef.h)
	ipv6UnicastIf = 31 // IPV6_UNICAST_IF
)

var (
	modIphlpapi           = windows.NewLazySystemDLL("iphlpapi.dll")
	procGetIpForwardTable = modIphlpapi.NewProc("GetIpForwardTable")
)

// mibIPForwardRow mirrors MIB_IPFORWARDROW (14 DWORDs).
type mibIPForwardRow struct {
	Dest, Mask, Policy, NextHop, IfIndex, Type, Proto, Age, NextHopAS uint32
	Metric1, Metric2, Metric3, Metric4, Metric5                       uint32
}

var physicalCache struct {
	sync.Mutex
	index uint32
	at    time.Time
}

// physicalIfIndex is the interface of the lowest-metric 0.0.0.0/0 route.
// Cached for a few seconds (a network change re-picks it).
func physicalIfIndex() (uint32, error) {
	physicalCache.Lock()
	defer physicalCache.Unlock()
	if physicalCache.index != 0 && time.Since(physicalCache.at) < 5*time.Second {
		return physicalCache.index, nil
	}
	var size uint32
	r, _, _ := procGetIpForwardTable.Call(0, uintptr(unsafe.Pointer(&size)), 0)
	if r != uintptr(windows.ERROR_INSUFFICIENT_BUFFER) || size == 0 {
		return 0, fmt.Errorf("GetIpForwardTable size: %d", r)
	}
	buf := make([]byte, size)
	r, _, _ = procGetIpForwardTable.Call(uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size)), 0)
	if r != 0 {
		return 0, fmt.Errorf("GetIpForwardTable: %d", r)
	}
	n := *(*uint32)(unsafe.Pointer(&buf[0]))
	rowSize := unsafe.Sizeof(mibIPForwardRow{})
	best, bestMetric := uint32(0), ^uint32(0)
	for i := uint32(0); i < n; i++ {
		off := 4 + uintptr(i)*rowSize
		if off+rowSize > uintptr(len(buf)) {
			break
		}
		row := (*mibIPForwardRow)(unsafe.Pointer(&buf[off]))
		if row.Dest == 0 && row.Mask == 0 && row.Metric1 < bestMetric {
			best, bestMetric = row.IfIndex, row.Metric1
		}
	}
	if best == 0 {
		return 0, errors.New("no 0.0.0.0/0 route (offline?)")
	}
	physicalCache.index, physicalCache.at = best, time.Now()
	return best, nil
}

func htonl(v uint32) uint32 {
	return v<<24 | (v<<8)&0x00ff0000 | (v>>8)&0x0000ff00 | v>>24
}

// pinControl binds a socket to the physical interface (loopback untouched).
func pinControl(network, address string, c syscall.RawConn) error {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		host = address
	}
	ip := net.ParseIP(host)
	if ip != nil && ip.IsLoopback() {
		return nil
	}
	idx, err := physicalIfIndex()
	if err != nil {
		return err
	}
	v6 := ip != nil && ip.To4() == nil
	if network == "tcp6" || network == "udp6" {
		v6 = true
	}
	var serr error
	if err := c.Control(func(fd uintptr) {
		if v6 {
			serr = syscall.SetsockoptInt(syscall.Handle(fd), syscall.IPPROTO_IPV6, ipv6UnicastIf, int(idx))
		} else {
			// IP_UNICAST_IF takes the index in network byte order.
			serr = syscall.SetsockoptInt(syscall.Handle(fd), syscall.IPPROTO_IP, ipUnicastIf, int(int32(htonl(idx))))
		}
	}); err != nil {
		return err
	}
	if serr != nil {
		return fmt.Errorf("IP_UNICAST_IF(%d): %w", idx, serr)
	}
	return nil
}

// physicalDNSServers: the physical interface's own IPv4 DNS servers, then
// public fallbacks.
func physicalDNSServers() []string {
	var out []string
	seen := map[string]bool{}
	add := func(s string) {
		if !seen[s] {
			seen[s] = true
			out = append(out, s)
		}
	}
	if idx, err := physicalIfIndex(); err == nil {
		size := uint32(15000)
		for attempt := 0; attempt < 3; attempt++ {
			buf := make([]byte, size)
			aa := (*windows.IpAdapterAddresses)(unsafe.Pointer(&buf[0]))
			err := windows.GetAdaptersAddresses(syscall.AF_INET, windows.GAA_FLAG_SKIP_ANYCAST|windows.GAA_FLAG_SKIP_MULTICAST, 0, aa, &size)
			if err == windows.ERROR_BUFFER_OVERFLOW {
				continue
			}
			if err != nil {
				break
			}
			for a := aa; a != nil; a = a.Next {
				if a.IfIndex != idx {
					continue
				}
				for d := a.FirstDnsServerAddress; d != nil; d = d.Next {
					if ip := d.Address.IP(); ip != nil && ip.To4() != nil && !ip.IsLoopback() {
						add(net.JoinHostPort(ip.String(), "53"))
					}
				}
			}
			break
		}
	}
	add("1.1.1.1:53")
	add("8.8.8.8:53")
	return out
}

var pinnedDialer = &net.Dialer{Timeout: bypassDialTimeout, KeepAlive: 30 * time.Second, Control: pinControl}

// pinnedResolve asks each DNS server in turn over a pinned socket.
func pinnedResolve(ctx context.Context, host string) ([]net.IP, error) {
	var last error = errors.New("no DNS server")
	for _, server := range physicalDNSServers() {
		srv := server
		r := &net.Resolver{
			PreferGo: true,
			Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
				return pinnedDialer.DialContext(ctx, network, srv)
			},
		}
		qctx, cancel := context.WithTimeout(ctx, 4*time.Second)
		ips, err := r.LookupIP(qctx, "ip4", host)
		cancel()
		if err == nil && len(ips) > 0 {
			return ips, nil
		}
		if err != nil {
			last = err
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
	}
	return nil, last
}

// pinnedDial resolves over the physical interface, then dials pinned.
// Loopback targets (the routed front's Radiance inbound) dial plainly.
func pinnedDial(ctx context.Context, network, address string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	if ip := net.ParseIP(host); ip != nil {
		return pinnedDialer.DialContext(ctx, network, address)
	}
	if host == "localhost" {
		return pinnedDialer.DialContext(ctx, network, net.JoinHostPort("127.0.0.1", port))
	}
	ips, err := pinnedResolve(ctx, host)
	if err != nil {
		return nil, err
	}
	var last error
	for _, ip := range ips {
		c, err := pinnedDialer.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
		if err == nil {
			return c, nil
		}
		last = err
		if ctx.Err() != nil {
			break
		}
	}
	if last == nil {
		last = errors.New("no address for " + host)
	}
	return nil, last
}

func enablePhysicalBypass() error {
	idx, err := physicalIfIndex()
	if err != nil {
		return err
	}
	directDial = pinnedDial
	directResolve = pinnedResolve
	directListenPacket = func(ctx context.Context, network, address string) (net.PacketConn, error) {
		lc := net.ListenConfig{Control: pinControl}
		return lc.ListenPacket(ctx, network, address)
	}
	log.Printf("LANTERN_BYPASS physical interface index %d (the 0.0.0.0/0 route)", idx)
	return nil
}
