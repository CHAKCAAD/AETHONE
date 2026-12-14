package main

// AETHONE round 28 — the routing area (Iran → direct, …) for Lantern.
//
// Radiance serves a mixed SOCKS5/HTTP inbound and has no notion of the app's
// routing area, so every flow it took left through Lantern. With
// --routes-file the sidecar now moves Radiance's inbound to a private
// loopback port and serves the user-facing address (127.0.0.1:1822, the port
// zeptun's TUN and proxy-mode clients dial) itself with a small routed front:
//
//   - each SOCKS5 CONNECT / HTTP CONNECT target is decided with the SAME rule
//     language and order as the aether core (native/aether routing.rs:
//     [block] first, then [direct], everything else proxied);
//   - block → refused; direct → dialled from this process (the sidecar runs
//     under the app's own uid, which the VpnService excludes from the TUN, so
//     a direct dial cannot loop back into the tunnel);
//   - proxy → handed to Radiance by replaying the greeting and the request
//     strictly in turn, then relayed byte for byte (Radiance's own reply
//     included), exactly what the client would have seen before.
//
// Anything else (UDP ASSOCIATE, plain-HTTP proxy requests) is passed through
// to Radiance untouched. Names are decided as names (zeptun's fake-IP DNS
// hands every TUN flow over by name); an IP literal is decided by the CIDR
// rules only (no SNI sniffing here).
//
// Family Shield 2.1 (loopback gate): when the sidecar runs with
// --socks-auth-file, Radiance's inbound demands the session secret
// (scripts/radiance-socks-auth.patch). The front then holds the SAME secret:
// it demands RFC 1929 (SOCKS5) / Proxy-Authorization: Basic (HTTP) from every
// client before deciding anything (fail closed: no credentials, no route),
// and authenticates its own replay to Radiance. Without it the front would
// be an unauthenticated loopback proxy any other app could use to slip past
// the shield.

import (
	"bufio"
	"bytes"
	"context"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

type routeAction int

const (
	routeProxy routeAction = iota
	routeDirect
	routeBlock
)

func (a routeAction) String() string {
	switch a {
	case routeDirect:
		return "direct"
	case routeBlock:
		return "block"
	default:
		return "proxy"
	}
}

type matcherKind int

const (
	matchSuffix matcherKind = iota
	matchFull
	matchKeyword
	matchRegex
	matchNet
	matchPorts
	matchPrivate
)

type routeMatcher struct {
	kind   matcherKind
	text   string
	re     *regexp.Regexp
	net    *net.IPNet
	lo, hi uint16
}

// routeSet is the Go twin of aether's routing.rs RuleSet.
type routeSet struct {
	block  []routeMatcher
	direct []routeMatcher
	// Round 33: the same lists indexed (scripts/aether-routing-index.patch
	// is the core's twin), so a country profile of ~60k domain rules costs
	// a few map lookups per connection. Built by parseRoutesText; a zero
	// index falls back to the plain scan.
	blockIx, directIx routeIndex
}

// routeIndex holds a list's suffix / exact rules in sets, its CIDR rules
// as sorted merged ranges per family, and every other rule (keyword, regex,
// port, private) for the plain scan, so the decision is unchanged.
type routeIndex struct {
	built    bool
	suffixes map[string]struct{}
	fulls    map[string]struct{}
	v4       []ipRange
	v6       []ipRange
	rest     []routeMatcher
}

// ipRange is an inclusive [lo, hi] range of 16-byte addresses.
type ipRange struct{ lo, hi [16]byte }

func ip16(ip net.IP) (out [16]byte) {
	copy(out[:], ip.To16())
	return out
}

func netRange(n *net.IPNet) (ipRange, bool) {
	ip := n.IP.Mask(n.Mask)
	if ip == nil {
		return ipRange{}, false
	}
	hi := make(net.IP, len(ip))
	for i := range ip {
		hi[i] = ip[i] | ^n.Mask[i]
	}
	return ipRange{lo: ip16(ip), hi: ip16(hi)}, true
}

func cmp16(a, b [16]byte) int { return bytes.Compare(a[:], b[:]) }

func next16(a [16]byte) ([16]byte, bool) {
	for i := 15; i >= 0; i-- {
		a[i]++
		if a[i] != 0 {
			return a, true
		}
	}
	return a, false
}

func mergeRanges(in []ipRange) []ipRange {
	sort.Slice(in, func(i, j int) bool {
		if c := cmp16(in[i].lo, in[j].lo); c != 0 {
			return c < 0
		}
		return cmp16(in[i].hi, in[j].hi) < 0
	})
	var out []ipRange
	for _, r := range in {
		if n := len(out); n > 0 {
			last := &out[n-1]
			nx, ok := next16(last.hi)
			if cmp16(r.lo, last.hi) <= 0 || (ok && nx == r.lo) {
				if cmp16(r.hi, last.hi) > 0 {
					last.hi = r.hi
				}
				continue
			}
		}
		out = append(out, r)
	}
	return out
}

func inRanges(rs []ipRange, v [16]byte) bool {
	i := sort.Search(len(rs), func(i int) bool { return cmp16(rs[i].lo, v) > 0 })
	return i > 0 && cmp16(v, rs[i-1].hi) <= 0
}

func buildRouteIndex(list []routeMatcher) routeIndex {
	ix := routeIndex{built: true, suffixes: map[string]struct{}{}, fulls: map[string]struct{}{}}
	var v4, v6 []ipRange
	for _, m := range list {
		switch m.kind {
		case matchSuffix:
			ix.suffixes[m.text] = struct{}{}
			continue
		case matchFull:
			ix.fulls[m.text] = struct{}{}
			continue
		case matchNet:
			if r, ok := netRange(m.net); ok {
				if m.net.IP.To4() != nil && len(m.net.Mask) == net.IPv4len {
					v4 = append(v4, r)
				} else {
					v6 = append(v6, r)
				}
				continue
			}
		}
		ix.rest = append(ix.rest, m)
	}
	ix.v4 = mergeRanges(v4)
	ix.v6 = mergeRanges(v6)
	return ix
}

func (ix *routeIndex) matches(host string, ip net.IP, port uint16) bool {
	if ip != nil {
		if ip.To4() != nil {
			if inRanges(ix.v4, ip16(ip)) {
				return true
			}
		} else if inRanges(ix.v6, ip16(ip)) {
			return true
		}
	} else if len(ix.suffixes) > 0 || len(ix.fulls) > 0 {
		name := strings.ToLower(host)
		if _, ok := ix.fulls[name]; ok {
			return true
		}
		for rest := name; ; {
			if _, ok := ix.suffixes[rest]; ok {
				return true
			}
			dot := strings.IndexByte(rest, '.')
			if dot < 0 {
				break
			}
			rest = rest[dot+1:]
		}
	}
	for i := range ix.rest {
		if ix.rest[i].matches(host, ip, port) {
			return true
		}
	}
	return false
}

func matchList(list []routeMatcher, ix *routeIndex, host string, ip net.IP, port uint16) bool {
	if ix.built {
		return ix.matches(host, ip, port)
	}
	for i := range list {
		if list[i].matches(host, ip, port) {
			return true
		}
	}
	return false
}

func (s *routeSet) empty() bool { return s == nil || (len(s.block) == 0 && len(s.direct) == 0) }

// decide answers for host (a domain name or an IP literal) and port.
func (s *routeSet) decide(host string, port uint16) routeAction {
	if s == nil {
		return routeProxy
	}
	host = strings.TrimSuffix(strings.Trim(host, "[]"), ".")
	ip := net.ParseIP(host)
	if matchList(s.block, &s.blockIx, host, ip, port) {
		return routeBlock
	}
	if matchList(s.direct, &s.directIx, host, ip, port) {
		return routeDirect
	}
	return routeProxy
}

func (m *routeMatcher) matches(host string, ip net.IP, port uint16) bool {
	switch m.kind {
	case matchPorts:
		return port >= m.lo && port <= m.hi
	case matchPrivate:
		if ip != nil {
			return isPrivateIP(ip)
		}
		return strings.EqualFold(host, "localhost")
	case matchNet:
		return ip != nil && m.net.Contains(ip)
	}
	if ip != nil {
		return false
	}
	name := strings.ToLower(host)
	switch m.kind {
	case matchSuffix:
		return name == m.text || strings.HasSuffix(name, "."+m.text)
	case matchFull:
		return name == m.text
	case matchKeyword:
		return strings.Contains(name, m.text)
	case matchRegex:
		return m.re.MatchString(host)
	}
	return false
}

var (
	cgnat = mustCIDR("100.64.0.0/10")
	doc4  = []*net.IPNet{mustCIDR("192.0.2.0/24"), mustCIDR("198.51.100.0/24"), mustCIDR("203.0.113.0/24")}
	ula6  = mustCIDR("fc00::/7")
)

func mustCIDR(s string) *net.IPNet {
	_, n, err := net.ParseCIDR(s)
	if err != nil {
		panic(err)
	}
	return n
}

// isPrivateIP mirrors routing.rs is_private: LAN, loopback, link-local,
// broadcast, documentation, unspecified and CGNAT (v4); loopback,
// unspecified, ULA and link-local (v6).
func isPrivateIP(ip net.IP) bool {
	if v4 := ip.To4(); v4 != nil {
		if v4.IsPrivate() || v4.IsLoopback() || v4.IsLinkLocalUnicast() || v4.IsUnspecified() ||
			v4.Equal(net.IPv4bcast) || cgnat.Contains(v4) {
			return true
		}
		for _, d := range doc4 {
			if d.Contains(v4) {
				return true
			}
		}
		return false
	}
	return ip.IsLoopback() || ip.IsUnspecified() || ula6.Contains(ip) || ip.IsLinkLocalUnicast()
}

func normalizeDomain(v string) string {
	v = strings.TrimSpace(v)
	v = strings.TrimLeft(v, "*")
	v = strings.TrimLeft(v, ".")
	v = strings.TrimRight(v, ".")
	return strings.ToLower(v)
}

func parseNet(v string) *net.IPNet {
	v = strings.TrimSpace(v)
	if _, n, err := net.ParseCIDR(v); err == nil {
		return n
	}
	if ip := net.ParseIP(v); ip != nil {
		bits := 128
		if ip.To4() != nil {
			ip = ip.To4()
			bits = 32
		}
		return &net.IPNet{IP: ip, Mask: net.CIDRMask(bits, bits)}
	}
	return nil
}

func parsePorts(v string) (uint16, uint16, bool) {
	v = strings.TrimSpace(v)
	if lo, hi, ok := strings.Cut(v, "-"); ok {
		a, err1 := strconv.ParseUint(strings.TrimSpace(lo), 10, 16)
		b, err2 := strconv.ParseUint(strings.TrimSpace(hi), 10, 16)
		if err1 != nil || err2 != nil {
			return 0, 0, false
		}
		if b < a {
			a, b = b, a
		}
		return uint16(a), uint16(b), true
	}
	p, err := strconv.ParseUint(v, 10, 16)
	if err != nil {
		return 0, 0, false
	}
	return uint16(p), uint16(p), true
}

var knownKinds = map[string]bool{
	"domain": true, "suffix": true, "full": true, "exact": true, "keyword": true,
	"regexp": true, "regex": true, "ip": true, "cidr": true, "port": true,
	"geoip": true, "geosite": true,
}

// parseMatcher mirrors routing.rs Matcher::parse. One deliberate widening:
// an entry whose "kind:" prefix is not a known kind is read as a bare entry,
// so a bare IPv6 CIDR (2001:db8::/32) is understood rather than dropped.
func parseMatcher(entry string) (routeMatcher, bool) {
	entry = strings.TrimSpace(entry)
	if entry == "" || strings.HasPrefix(entry, "#") {
		return routeMatcher{}, false
	}
	kind, value := "", entry
	if k, v, ok := strings.Cut(entry, ":"); ok && !strings.ContainsAny(k, "./") &&
		knownKinds[strings.ToLower(strings.TrimSpace(k))] {
		kind, value = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
	}
	switch kind {
	case "domain", "suffix", "full", "exact":
		d := normalizeDomain(value)
		if d == "" {
			return routeMatcher{}, false
		}
		if kind == "full" || kind == "exact" {
			return routeMatcher{kind: matchFull, text: d}, true
		}
		return routeMatcher{kind: matchSuffix, text: d}, true
	case "keyword":
		n := strings.ToLower(strings.TrimSpace(value))
		if n == "" {
			return routeMatcher{}, false
		}
		return routeMatcher{kind: matchKeyword, text: n}, true
	case "regexp", "regex":
		re, err := regexp.Compile(value)
		if err != nil {
			return routeMatcher{}, false
		}
		return routeMatcher{kind: matchRegex, re: re}, true
	case "ip", "cidr":
		if n := parseNet(value); n != nil {
			return routeMatcher{kind: matchNet, net: n}, true
		}
		return routeMatcher{}, false
	case "port":
		if lo, hi, ok := parsePorts(value); ok {
			return routeMatcher{kind: matchPorts, lo: lo, hi: hi}, true
		}
		return routeMatcher{}, false
	case "geoip", "geosite":
		if strings.EqualFold(value, "private") {
			return routeMatcher{kind: matchPrivate}, true
		}
		return routeMatcher{}, false
	}
	if strings.EqualFold(value, "private") {
		return routeMatcher{kind: matchPrivate}, true
	}
	if n := parseNet(value); n != nil {
		return routeMatcher{kind: matchNet, net: n}, true
	}
	if d := normalizeDomain(value); d != "" {
		return routeMatcher{kind: matchSuffix, text: d}, true
	}
	return routeMatcher{}, false
}

func parseRouteList(raw string) []routeMatcher {
	var out []routeMatcher
	for _, entry := range strings.FieldsFunc(raw, func(r rune) bool { return r == '\n' || r == ',' || r == ';' }) {
		if m, ok := parseMatcher(entry); ok {
			out = append(out, m)
		}
	}
	return out
}

// parseRoutesText mirrors routing.rs split_sections + parse_list: entries
// under [block] and [direct]; any other section is ignored, as are entries
// before the first section.
func parseRoutesText(text string) *routeSet {
	var block, direct strings.Builder
	var current *strings.Builder
	for _, line := range strings.Split(text, "\n") {
		t := strings.TrimSpace(line)
		if t == "" || strings.HasPrefix(t, "#") {
			continue
		}
		switch l := strings.ToLower(t); {
		case l == "[block]":
			current = &block
			continue
		case l == "[direct]":
			current = &direct
			continue
		case strings.HasPrefix(l, "["):
			current = nil
			continue
		}
		if current != nil {
			current.WriteString(t)
			current.WriteByte('\n')
		}
	}
	set := &routeSet{block: parseRouteList(block.String()), direct: parseRouteList(direct.String())}
	set.blockIx = buildRouteIndex(set.block)
	set.directIx = buildRouteIndex(set.direct)
	return set
}

func loadRoutesFile(path string) (*routeSet, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return parseRoutesText(string(data)), nil
}

// ---- the routed front ------------------------------------------------------

const (
	frontHandshakeTimeout = 10 * time.Second
	frontDialTimeout      = 10 * time.Second
	frontHalfCloseLinger  = 30 * time.Second
	frontHTTPHeadLimit    = 16 * 1024
)

type routeFront struct {
	rules    *routeSet
	upstream string // Radiance's private inbound, 127.0.0.1:<port>
	dial     func(ctx context.Context, network, address string) (net.Conn, error)
	// user/pass: the loopback-gate session credentials; empty = no auth.
	user, pass string
}

func (f *routeFront) authRequired() bool { return f.user != "" || f.pass != "" }

// checkCredentials compares in constant time (both fields always compared).
func (f *routeFront) checkCredentials(user, pass []byte) bool {
	u := subtle.ConstantTimeCompare(user, []byte(f.user))
	p := subtle.ConstantTimeCompare(pass, []byte(f.pass))
	return u&p == 1
}

func newRouteFront(rules *routeSet, upstream string) *routeFront {
	// Round 32 — directDial: plain everywhere, pinned to the physical
	// interface on Windows with --bypass-physical (loopback stays plain).
	return &routeFront{rules: rules, upstream: upstream, dial: func(ctx context.Context, network, address string) (net.Conn, error) {
		return directDial(ctx, network, address)
	}}
}

// freeLoopbackAddress asks the system for a free loopback port for
// Radiance's private inbound.
func freeLoopbackAddress() (string, error) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return "", err
	}
	defer l.Close()
	return l.Addr().String(), nil
}

// run waits until Radiance's private inbound answers (it appears once
// Lantern is connected), then serves the user-facing address until ctx ends.
// Binding late keeps the contract the app relies on: the user-facing
// listener comes up only once Lantern is connected.
func (f *routeFront) run(ctx context.Context, address string) {
	for ctx.Err() == nil {
		c, err := net.DialTimeout("tcp", f.upstream, time.Second)
		if err == nil {
			_ = c.Close()
			break
		}
		select {
		case <-ctx.Done():
		case <-time.After(250 * time.Millisecond):
		}
	}
	for ctx.Err() == nil {
		ln, err := net.Listen("tcp", address)
		if err != nil {
			log.Printf("LANTERN_ROUTES front cannot listen on %s yet: %v", address, err)
			select {
			case <-ctx.Done():
			case <-time.After(time.Second):
			}
			continue
		}
		log.Printf("LANTERN_ROUTES front on %s (lantern inbound %s)", address, f.upstream)
		go func() {
			<-ctx.Done()
			_ = ln.Close()
		}()
		if err := f.serve(ln); err != nil && !errors.Is(err, net.ErrClosed) && ctx.Err() == nil {
			log.Printf("LANTERN_ROUTES front stopped: %v", err)
		}
		return
	}
}

func (f *routeFront) serve(ln net.Listener) error {
	for {
		c, err := ln.Accept()
		if err != nil {
			var ne net.Error
			if errors.As(err, &ne) && ne.Timeout() {
				continue
			}
			return err
		}
		go f.handle(c)
	}
}

func (f *routeFront) handle(c net.Conn) {
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(frontHandshakeTimeout))
	br := bufio.NewReader(c)
	first, err := br.Peek(1)
	if err != nil {
		return
	}
	if first[0] == 0x05 {
		f.handleSOCKS(c, br)
	} else {
		f.handleHTTP(c, br)
	}
}

// socksRequest is one parsed SOCKS5 request.
type socksRequest struct {
	cmd  byte
	host string
	port uint16
	raw  []byte // the request exactly as sent, for the replay
}

func readSOCKSRequest(br *bufio.Reader, w io.Writer) (*socksRequest, error) {
	return readSOCKSRequestAuth(br, w, nil)
}

// readSOCKSRequestAuth reads the greeting and the request; with a non-nil
// check the client must offer and pass RFC 1929 username/password auth.
func readSOCKSRequestAuth(br *bufio.Reader, w io.Writer, check func(user, pass []byte) bool) (*socksRequest, error) {
	var head [2]byte
	if _, err := io.ReadFull(br, head[:]); err != nil {
		return nil, err
	}
	if head[0] != 0x05 {
		return nil, errors.New("bad socks greeting")
	}
	methods := make([]byte, head[1])
	if _, err := io.ReadFull(br, methods); err != nil {
		return nil, err
	}
	if check != nil {
		if bytes.IndexByte(methods, 0x02) < 0 {
			_, _ = w.Write([]byte{0x05, 0xff})
			return nil, errors.New("socks client offered no credentials (session auth required)")
		}
		if _, err := w.Write([]byte{0x05, 0x02}); err != nil {
			return nil, err
		}
		var ah [2]byte
		if _, err := io.ReadFull(br, ah[:]); err != nil {
			return nil, err
		}
		if ah[0] != 0x01 {
			return nil, errors.New("bad socks auth version")
		}
		user := make([]byte, ah[1])
		if _, err := io.ReadFull(br, user); err != nil {
			return nil, err
		}
		plen, err := br.ReadByte()
		if err != nil {
			return nil, err
		}
		pass := make([]byte, plen)
		if _, err := io.ReadFull(br, pass); err != nil {
			return nil, err
		}
		if !check(user, pass) {
			_, _ = w.Write([]byte{0x01, 0x01})
			return nil, errors.New("socks client: wrong session credentials")
		}
		if _, err := w.Write([]byte{0x01, 0x00}); err != nil {
			return nil, err
		}
	} else if _, err := w.Write([]byte{0x05, 0x00}); err != nil {
		return nil, err
	}
	var req [4]byte
	if _, err := io.ReadFull(br, req[:]); err != nil {
		return nil, err
	}
	if req[0] != 0x05 {
		return nil, errors.New("bad socks request")
	}
	raw := append([]byte(nil), req[:]...)
	var host string
	switch req[3] {
	case 0x01:
		b := make([]byte, 4)
		if _, err := io.ReadFull(br, b); err != nil {
			return nil, err
		}
		raw = append(raw, b...)
		host = net.IP(b).String()
	case 0x04:
		b := make([]byte, 16)
		if _, err := io.ReadFull(br, b); err != nil {
			return nil, err
		}
		raw = append(raw, b...)
		host = net.IP(b).String()
	case 0x03:
		l, err := br.ReadByte()
		if err != nil {
			return nil, err
		}
		b := make([]byte, l)
		if _, err := io.ReadFull(br, b); err != nil {
			return nil, err
		}
		raw = append(raw, l)
		raw = append(raw, b...)
		host = string(b)
	default:
		return nil, errors.New("bad socks address type")
	}
	var p [2]byte
	if _, err := io.ReadFull(br, p[:]); err != nil {
		return nil, err
	}
	raw = append(raw, p[:]...)
	return &socksRequest{cmd: req[1], host: host, port: binary.BigEndian.Uint16(p[:]), raw: raw}, nil
}

func socksReply(w io.Writer, code byte) {
	_, _ = w.Write([]byte{0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
}

func (f *routeFront) handleSOCKS(c net.Conn, br *bufio.Reader) {
	var check func(user, pass []byte) bool
	if f.authRequired() {
		check = f.checkCredentials
	}
	req, err := readSOCKSRequestAuth(br, c, check)
	if err != nil {
		return
	}
	if req.cmd == 0x01 && !f.rules.empty() {
		switch f.rules.decide(req.host, req.port) {
		case routeBlock:
			socksReply(c, 0x02)
			return
		case routeDirect:
			ctx, cancel := context.WithTimeout(context.Background(), frontDialTimeout)
			up, err := f.dial(ctx, "tcp", net.JoinHostPort(req.host, strconv.Itoa(int(req.port))))
			cancel()
			if err != nil {
				socksReply(c, 0x01)
				return
			}
			socksReply(c, 0x00)
			_ = c.SetDeadline(time.Time{})
			relayPair(c, br, up)
			return
		}
	}
	// Proxied (and every non-CONNECT command): replay strictly to Radiance.
	up, err := f.dialUpstream()
	if err != nil {
		socksReply(c, 0x01)
		return
	}
	_ = up.SetDeadline(time.Now().Add(frontHandshakeTimeout))
	if err := f.upstreamGreeting(up); err != nil {
		up.Close()
		socksReply(c, 0x01)
		return
	}
	if _, err := up.Write(req.raw); err != nil {
		up.Close()
		socksReply(c, 0x01)
		return
	}
	_ = up.SetDeadline(time.Time{})
	_ = c.SetDeadline(time.Time{})
	relayPair(c, br, up)
}

// upstreamGreeting performs the SOCKS5 greeting with Radiance's inbound:
// no-auth, or RFC 1929 with the session credentials when the gate is armed.
func (f *routeFront) upstreamGreeting(up net.Conn) error {
	if !f.authRequired() {
		if _, err := up.Write([]byte{0x05, 0x01, 0x00}); err != nil {
			return err
		}
		var choice [2]byte
		if _, err := io.ReadFull(up, choice[:]); err != nil {
			return err
		}
		if choice != [2]byte{0x05, 0x00} {
			return errors.New("upstream refused the no-auth greeting")
		}
		return nil
	}
	if len(f.user) > 255 || len(f.pass) > 255 {
		return errors.New("session credentials too long for RFC 1929")
	}
	if _, err := up.Write([]byte{0x05, 0x01, 0x02}); err != nil {
		return err
	}
	var choice [2]byte
	if _, err := io.ReadFull(up, choice[:]); err != nil {
		return err
	}
	if choice != [2]byte{0x05, 0x02} {
		return errors.New("upstream refused the username/password greeting")
	}
	msg := make([]byte, 0, 3+len(f.user)+len(f.pass))
	msg = append(msg, 0x01, byte(len(f.user)))
	msg = append(msg, f.user...)
	msg = append(msg, byte(len(f.pass)))
	msg = append(msg, f.pass...)
	if _, err := up.Write(msg); err != nil {
		return err
	}
	var status [2]byte
	if _, err := io.ReadFull(up, status[:]); err != nil {
		return err
	}
	if status != [2]byte{0x01, 0x00} {
		return errors.New("upstream refused the session credentials")
	}
	return nil
}

// httpProxyAuthorized reports whether an HTTP request head carries
// Proxy-Authorization: Basic base64(user:pass) with the session credentials.
func (f *routeFront) httpProxyAuthorized(head []byte) bool {
	for _, line := range strings.Split(string(head), "\n") {
		name, value, ok := strings.Cut(strings.TrimRight(line, "\r"), ":")
		if !ok || !strings.EqualFold(strings.TrimSpace(name), "Proxy-Authorization") {
			continue
		}
		scheme, cred, ok := strings.Cut(strings.TrimSpace(value), " ")
		if !ok || !strings.EqualFold(scheme, "Basic") {
			continue
		}
		raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(cred))
		if err != nil {
			continue
		}
		user, pass, ok := strings.Cut(string(raw), ":")
		if ok && f.checkCredentials([]byte(user), []byte(pass)) {
			return true
		}
	}
	return false
}

func (f *routeFront) dialUpstream() (net.Conn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), frontDialTimeout)
	defer cancel()
	return f.dial(ctx, "tcp", f.upstream)
}

// handleHTTP routes an HTTP CONNECT by its authority; any other request goes
// to Radiance's HTTP proxy untouched.
func (f *routeFront) handleHTTP(c net.Conn, br *bufio.Reader) {
	var head bytes.Buffer
	for {
		line, err := br.ReadSlice('\n')
		head.Write(line)
		if head.Len() > frontHTTPHeadLimit {
			_, _ = c.Write([]byte("HTTP/1.1 431 Request Header Fields Too Large\r\n\r\n"))
			return
		}
		if err == bufio.ErrBufferFull {
			continue
		}
		if err != nil {
			return
		}
		if len(bytes.TrimRight(line, "\r\n")) == 0 {
			break
		}
	}
	if f.authRequired() && !f.httpProxyAuthorized(head.Bytes()) {
		// Fail closed before any route decision; the head (with the same
		// Proxy-Authorization) is forwarded unchanged to Radiance otherwise.
		_, _ = c.Write([]byte("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"aethone\"\r\nContent-Length: 0\r\n\r\n"))
		return
	}
	reqLine, _, _ := strings.Cut(head.String(), "\n")
	fields := strings.Fields(reqLine)
	if len(fields) >= 2 && strings.EqualFold(fields[0], "CONNECT") && !f.rules.empty() {
		host, portText, err := net.SplitHostPort(fields[1])
		port, perr := strconv.ParseUint(portText, 10, 16)
		if err == nil && perr == nil {
			switch f.rules.decide(host, uint16(port)) {
			case routeBlock:
				_, _ = c.Write([]byte("HTTP/1.1 403 Forbidden\r\n\r\n"))
				return
			case routeDirect:
				ctx, cancel := context.WithTimeout(context.Background(), frontDialTimeout)
				up, err := f.dial(ctx, "tcp", net.JoinHostPort(host, portText))
				cancel()
				if err != nil {
					_, _ = c.Write([]byte("HTTP/1.1 502 Bad Gateway\r\n\r\n"))
					return
				}
				_, _ = c.Write([]byte("HTTP/1.1 200 Connection established\r\n\r\n"))
				_ = c.SetDeadline(time.Time{})
				relayPair(c, br, up)
				return
			}
		}
	}
	up, err := f.dialUpstream()
	if err != nil {
		_, _ = c.Write([]byte("HTTP/1.1 502 Bad Gateway\r\n\r\n"))
		return
	}
	if _, err := up.Write(head.Bytes()); err != nil {
		up.Close()
		return
	}
	_ = c.SetDeadline(time.Time{})
	relayPair(c, br, up)
}

type closeWriter interface{ CloseWrite() error }

// relayPair copies both ways (the client side read through br, so bytes the
// client pipelined after its request are not lost), half-closing each way as
// it ends; once one way is done the other gets frontHalfCloseLinger.
func relayPair(c net.Conn, br io.Reader, up net.Conn) {
	defer up.Close()
	done := make(chan struct{}, 2)
	go func() {
		_, _ = io.Copy(up, br)
		if cw, ok := up.(closeWriter); ok {
			_ = cw.CloseWrite()
		}
		done <- struct{}{}
	}()
	go func() {
		_, _ = io.Copy(c, up)
		if cw, ok := c.(closeWriter); ok {
			_ = cw.CloseWrite()
		}
		done <- struct{}{}
	}()
	<-done
	select {
	case <-done:
	case <-time.After(frontHalfCloseLinger):
	}
	_ = c.Close()
}

func (r *routeSet) summary() string {
	if r == nil {
		return "no rules"
	}
	return fmt.Sprintf("%d block, %d direct", len(r.block), len(r.direct))
}
