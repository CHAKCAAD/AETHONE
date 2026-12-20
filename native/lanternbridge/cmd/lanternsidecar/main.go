// Adapted from MSN-GUARD (github.com/mbm110/MSN-GUARD, AGPL-3.0),
// branch feature/lantern-prototype, core/lanternbridge/cmd/lanternsidecar.

package main

import (
	"bufio"
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/chakcaad/aethone/lanternbridge"
)

type controlRequest struct {
	Method string          `json:"method"`
	Path   string          `json:"path"`
	Token  string          `json:"token"`
	Body   json.RawMessage `json:"body,omitempty"`
}

type controlResponse struct {
	OK     bool   `json:"ok"`
	Status string `json:"status,omitempty"`
	Error  string `json:"error,omitempty"`
	Tx     int64  `json:"tx,omitempty"`
	Rx     int64  `json:"rx,omitempty"`
	// Data carries endpoint-specific payloads (e.g. the server list) as JSON.
	Data json.RawMessage `json:"data,omitempty"`
}

func main() {
	if err := run(); err != nil {
		log.Printf("lantern sidecar stopped: %v", err)
		os.Exit(1)
	}
}

func run() error {
	dataDir := flag.String("data-dir", "", "private Radiance data directory")
	logDir := flag.String("log-dir", "", "private Radiance log directory")
	socksAddress := flag.String("socks-address", "127.0.0.1:1822", "loopback mixed SOCKS/HTTP listener (AETHONE lantern port)")
	controlSocket := flag.String("control-socket", "127.0.0.1:0", "app-private loopback control endpoint (ephemeral port by default)")
	controlToken := flag.String("control-token", "", "random per-process bearer token")
	// The device locale, forwarded by the service. Empty falls back to
	// Radiance's own detection exactly like the reference app.
	locale := flag.String("locale", "", "device locale, e.g. fa-IR; drives Radiance's DNS choice")
	// AETHONE: connect right after initialization so the SOCKS listener on
	// --socks-address comes up on its own. The Dart walk then waits for that
	// listener and runs its end-to-end probe exactly like every other core.
	autoConnect := flag.Bool("autoconnect", false, "connect to Lantern's public servers immediately after init")
	connectTimeout := flag.Int64("connect-timeout", 180, "autoconnect budget in seconds (30-300)")
	// v1.0.2 — the app's Lantern location pick (ISO alpha-2, empty = auto):
	// the autoconnect goes straight to a server in that country.
	location := flag.String("location", "", "Lantern exit country (ISO alpha-2); empty = automatic")
	// AETHONE Family Shield (phase 2.1): the session secret file (64 hex
	// digits, app-private). When given, the mixed SOCKS/HTTP inbound demands
	// it from every client (scripts/radiance-socks-auth.patch). Never passed
	// on the command line itself (argv is readable by the shell uid).
	socksAuthFile := flag.String("socks-auth-file", "", "session secret file; the SOCKS/HTTP inbound then requires RFC 1929 / Proxy-Authorization")
	// AETHONE round 28: the app's routing area (+ the user's own block/direct
	// lists) in the aether core's rules-file language. When it holds any
	// rule, Radiance's inbound moves to a private loopback port and the
	// routed front (routefront.go) serves --socks-address.
	routesFile := flag.String("routes-file", "", "routing rules ([block]/[direct] sections, aether syntax); empty = route everything through Lantern")
	// AETHONE round 32 — Windows: the sidecar's own dials skip AETHONE's TUN
	// (bypassproxy.go / physical_windows.go). Windows has no per-process
	// route; Android/Linux exclude the uid instead and refuse the flag.
	bypassPhysical := flag.Bool("bypass-physical", false, "Windows: serve radiance/bypass on 127.0.0.1:14985 and pin the sidecar's own sockets to the physical interface")
	// AETHONE «Lantern over WARP» (upstream.go): every Radiance dial is
	// chained through this loopback SOCKS5 listener (the Aether core's WARP
	// listener). The credentials are the --socks-auth-file session secret
	// (the gate's own secret) — nothing secret reaches argv.
	upstreamSocks := flag.String("upstream-socks", "", "Lantern over WARP: chain every Radiance dial through this loopback SOCKS5 listener (fail closed)")
	flag.Parse()
	// Family Shield 2.1 x round 28: the routed front (routefront.go) serves
	// --socks-address when a routes file holds rules, so it must demand the
	// same session secret as Radiance's inbound, and authenticate itself to
	// that inbound when it replays a proxied request.
	var frontUser, frontPass string
	if *socksAuthFile != "" {
		user, pass, err := readSocksAuth(*socksAuthFile)
		if err != nil {
			// fail closed: never serve an unauthenticated listener when auth was asked for
			return fmt.Errorf("socks auth file: %w", err)
		}
		frontUser, frontPass = user, pass
		_ = os.Setenv("AETHONE_SOCKS_USERNAME", user)
		_ = os.Setenv("AETHONE_SOCKS_PASSWORD", pass)
		log.Printf("Lantern SOCKS/HTTP inbound: session authentication required (loopback gate)")
	} else {
		_ = os.Unsetenv("AETHONE_SOCKS_USERNAME")
		_ = os.Unsetenv("AETHONE_SOCKS_PASSWORD")
	}

	// «Lantern over WARP»: validate the chain before anything listens.
	var upstream *upstreamSOCKS
	clearUpstreamEnv()
	if *upstreamSocks != "" {
		if *bypassPhysical {
			return errors.New("--upstream-socks and --bypass-physical exclude each other")
		}
		up, err := newUpstream(*upstreamSocks, frontUser, frontPass)
		if err != nil {
			return fmt.Errorf("upstream socks: %w", err)
		}
		upstream = up
	}

	if *dataDir == "" || *logDir == "" || *controlSocket == "" || *controlToken == "" {
		return errors.New("data-dir, log-dir, control-socket and control-token are required")
	}
	if !isLoopbackAddress(*socksAddress) {
		return errors.New("Lantern SOCKS listener must bind to loopback only")
	}
	controlNetwork := "unix"
	controlAddress := *controlSocket
	abstract := strings.HasPrefix(controlAddress, "@")
	if abstract {
		controlAddress = "\x00" + strings.TrimPrefix(controlAddress, "@")
	} else if strings.Contains(controlAddress, ":") {
		if !isLoopbackAddress(controlAddress) {
			return errors.New("Lantern control listener must bind to loopback only")
		}
		controlNetwork = "tcp"
	}
	if controlNetwork == "unix" && !abstract && len(controlAddress) > 100 {
		return errors.New("control socket path is too long for Android Unix sockets")
	}
	if controlNetwork == "tcp" {
		abstract = false
	}
	signalCtx, stopSignals := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stopSignals()

	// Publish the private control socket before Radiance initialization. NewLocalBackend
	// may load settings and start its first network prewarm; Android must still be
	// able to query /health and receive the real initialization error.
	if controlNetwork == "unix" && !abstract {
		if err := os.MkdirAll(filepath.Dir(*controlSocket), 0700); err != nil {
			return fmt.Errorf("create control socket directory: %w", err)
		}
		_ = os.Remove(*controlSocket)
	}
	listener, err := net.Listen(controlNetwork, controlAddress)
	if err != nil {
		return fmt.Errorf("listen on control socket: %w", err)
	}
	if controlNetwork == "unix" && !abstract {
		if err := os.Chmod(*controlSocket, 0600); err != nil {
			_ = listener.Close()
			_ = os.Remove(*controlSocket)
			return fmt.Errorf("secure control socket: %w", err)
		}
	}
	if controlNetwork == "tcp" {
		// The loopback listener is private to the app UID on Android. The
		// bearer token remains mandatory, and the actual selected port is
		// reported so Java can follow an ephemeral port without collisions.
		if addr, ok := listener.Addr().(*net.TCPAddr); ok {
			// Machine-readable marker consumed by LanternEngine before the
			// first health request. The port is otherwise unknowable when :0
			// is used and the old client repeatedly connected to port 0.
			log.Printf("LANTERN_CONTROL_PORT=%d", addr.Port)
		}
	}

	// Round 32 — the bypass proxy comes up BEFORE Radiance's first config
	// fetch (kindling starts inside lanternbridge.Init).
	if *bypassPhysical {
		if bp := enableBypass(signalCtx); bp != nil {
			defer bp.close()
		}
	}

	// «Lantern over WARP»: the upstream must answer (with the session
	// credentials) and radiance/bypass's port must be ours BEFORE Radiance's
	// first config fetch; either failing ends the sidecar (fail closed).
	if upstream != nil {
		checkCtx, cancelCheck := context.WithTimeout(signalCtx, upstreamHandshakeTimeout)
		err := upstream.check(checkCtx)
		cancelCheck()
		if err != nil {
			_ = listener.Close()
			_ = os.Remove(*controlSocket)
			return fmt.Errorf("LANTERN_CHAIN upstream not ready: %w", err)
		}
		bp, err := startChainedBypass(signalCtx, radianceBypassAddress, upstream)
		if err != nil {
			_ = listener.Close()
			_ = os.Remove(*controlSocket)
			return err
		}
		defer bp.close()
		upstream.env()
		log.Printf("LANTERN_CHAIN on: every Radiance dial goes through %s (auth %s)", upstream.addr, map[bool]string{true: "session secret", false: "none"}[upstream.user != ""])
	}

	serverErr := make(chan error, 1)
	go func() {
		serverErr <- serveControl(listener, *controlToken)
	}()
	log.Printf("Lantern sidecar control socket ready; SOCKS=%s control-socket=%s", *socksAddress, listener.Addr().String())

	// Round 28 — the routed front. Best-effort by design: an unreadable or
	// empty rules file leaves Radiance on the user-facing address exactly as
	// before, so routing can never stop Lantern from connecting.
	radianceAddress := *socksAddress
	var front *routeFront
	if *routesFile != "" {
		rules, err := loadRoutesFile(*routesFile)
		switch {
		case err != nil:
			log.Printf("LANTERN_ROUTES ignored: %v", err)
		case rules.empty():
			log.Printf("LANTERN_ROUTES ignored: %s holds no rule", *routesFile)
		default:
			internal, err := freeLoopbackAddress()
			if err != nil {
				log.Printf("LANTERN_ROUTES ignored: no private port for Radiance: %v", err)
				break
			}
			radianceAddress = internal
			front = newRouteFront(rules, internal)
			front.user, front.pass = frontUser, frontPass
			log.Printf("LANTERN_ROUTES %s; Radiance inbound moved to %s", rules.summary(), internal)
		}
	}

	if err := lanternbridge.Init(*dataDir, *logDir, radianceAddress, *locale); err != nil {
		_ = listener.Close()
		_ = os.Remove(*controlSocket)
		return fmt.Errorf("initialize Radiance: %w", err)
	}
	if front != nil {
		go front.run(signalCtx, *socksAddress)
	}
	connectErr := make(chan error, 1)
	if *autoConnect {
		go func() {
			// Radiance's backend starts asynchronously (go b.Start()).
			for i := 0; i < 300 && !lanternbridge.Ready(); i++ {
				time.Sleep(100 * time.Millisecond)
			}
			log.Printf("LANTERN_STATE=connecting")
			if err := lanternbridge.Connect(*connectTimeout, *location); err != nil {
				log.Printf("LANTERN_STATE=failed error=%q", err.Error())
				connectErr <- err
				return
			}
			log.Printf("LANTERN_STATE=connected socks=%s", *socksAddress)
		}()
	}

	if signalCtx.Err() != nil {
		lanternbridge.Shutdown()
		_ = listener.Close()
		_ = os.Remove(*controlSocket)
		return nil
	}

	select {
	case <-signalCtx.Done():
		log.Printf("shutdown signal received")
	case <-shutdownRequested:
		// Round 32 — Windows has no SIGTERM for a console-less child: the
		// app asks for the clean shutdown on the control socket instead.
		log.Printf("shutdown requested on the control socket")
	case err := <-connectErr:
		// Autoconnect failed: exit non-zero so the app follows the core and
		// fails the walk with this error instead of waiting for a listener
		// that will never come up.
		lanternbridge.CancelConnect()
		_ = listener.Close()
		_ = os.Remove(*controlSocket)
		lanternbridge.Shutdown()
		return fmt.Errorf("autoconnect: %w", err)
	case err := <-serverErr:
		if err != nil && !errors.Is(err, net.ErrClosed) {
			lanternbridge.CancelConnect()
			_ = listener.Close()
			_ = os.Remove(*controlSocket)
			lanternbridge.Shutdown()
			return fmt.Errorf("control socket: %w", err)
		}
	}

	lanternbridge.CancelConnect()
	_ = listener.Close()
	_ = os.Remove(*controlSocket)
	lanternbridge.Shutdown()
	return nil
}

// shutdownRequested closes once POST /shutdown arrives (round 32).
var (
	shutdownRequested = make(chan struct{})
	shutdownOnce      sync.Once
)

func requestShutdown() { shutdownOnce.Do(func() { close(shutdownRequested) }) }

func serveControl(listener net.Listener, token string) error {
	for {
		conn, err := listener.Accept()
		if err != nil {
			return err
		}
		go handleControl(conn, token)
	}
}

func handleControl(conn net.Conn, token string) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(310 * time.Second))

	line, err := bufio.NewReader(conn).ReadBytes('\n')
	if err != nil {
		_ = writeControl(conn, controlResponse{OK: false, Error: "invalid request"})
		return
	}
	var request controlRequest
	if err := json.Unmarshal(line, &request); err != nil {
		_ = writeControl(conn, controlResponse{OK: false, Error: "invalid JSON"})
		return
	}
	if request.Token == "" || subtle.ConstantTimeCompare([]byte(request.Token), []byte(token)) != 1 {
		_ = writeControl(conn, controlResponse{OK: false, Error: "unauthorized"})
		return
	}

	switch {
	case request.Method == "GET" && request.Path == "/health":
		// Control readiness is deliberately independent from Lantern's network
		// prewarm/config fetch. MLM's proven wrapper starts the core, publishes
		// its local listeners, then tests the data path separately. Returning
		// false here while Radiance is fetching config made Android abort at the
		// 10-second control deadline and never reach /connect.
		_ = writeControl(conn, controlResponse{OK: true, Status: "ready"})

	case request.Method == "POST" && request.Path == "/connect":
		timeoutSeconds := int64(180)
		var body struct {
			TimeoutSeconds int64  `json:"timeout_seconds"`
			Country        string `json:"country"`
		}
		if len(request.Body) > 0 {
			_ = json.Unmarshal(request.Body, &body)
		}
		if body.TimeoutSeconds > 0 {
			timeoutSeconds = body.TimeoutSeconds
		}
		if err := lanternbridge.Connect(timeoutSeconds, body.Country); err != nil {
			_ = writeControl(conn, controlResponse{
				OK: false, Status: lanternbridge.Status(), Error: err.Error(),
			})
			return
		}
		_ = writeControl(conn, controlResponse{OK: true, Status: lanternbridge.Status()})

	case request.Method == "POST" && request.Path == "/shutdown":
		_ = writeControl(conn, controlResponse{OK: true, Status: "stopping"})
		requestShutdown()

	case request.Method == "POST" && request.Path == "/cancel":
		lanternbridge.CancelConnect()
		_ = writeControl(conn, controlResponse{OK: true, Status: lanternbridge.Status()})

	case request.Method == "POST" && request.Path == "/disconnect":
		if err := lanternbridge.Disconnect(); err != nil {
			_ = writeControl(conn, controlResponse{
				OK: false, Status: lanternbridge.Status(), Error: err.Error(),
			})
			return
		}
		_ = writeControl(conn, controlResponse{OK: true, Status: lanternbridge.Status()})

	case request.Method == "GET" && request.Path == "/status":
		status := lanternbridge.Status()
		_ = writeControl(conn, controlResponse{
			OK: status == "connected", Status: status, Error: lanternbridge.LastError(),
		})

	case request.Method == "GET" && request.Path == "/traffic":
		var totals struct {
			Tx int64 `json:"tx"`
			Rx int64 `json:"rx"`
		}
		_ = json.Unmarshal([]byte(lanternbridge.TrafficJSON()), &totals)
		_ = writeControl(conn, controlResponse{OK: true, Tx: totals.Tx, Rx: totals.Rx})

	case request.Method == "GET" && request.Path == "/servers":
		_ = writeControl(conn, controlResponse{
			OK:     true,
			Status: lanternbridge.Status(),
			Data:   json.RawMessage(lanternbridge.ServersJSON()),
		})

	case request.Method == "POST" && request.Path == "/select":
		var body struct {
			Tag string `json:"tag"`
		}
		if len(request.Body) > 0 {
			_ = json.Unmarshal(request.Body, &body)
		}
		if err := lanternbridge.SelectServer(body.Tag); err != nil {
			_ = writeControl(conn, controlResponse{
				OK: false, Status: lanternbridge.Status(), Error: err.Error(),
			})
			return
		}
		_ = writeControl(conn, controlResponse{
			OK:     true,
			Status: lanternbridge.Status(),
			Data:   json.RawMessage(lanternbridge.ServersJSON()),
		})

	case request.Method == "POST" && request.Path == "/select-country":
		// v1.0.2 — country-level pick: sets Lantern's preferred location,
		// re-fetches the config when no assigned server sits there, then
		// switches (up to ~30 s; the connection deadline above covers it).
		var body struct {
			Country string `json:"country"`
		}
		if len(request.Body) > 0 {
			_ = json.Unmarshal(request.Body, &body)
		}
		if err := lanternbridge.SelectCountry(body.Country); err != nil {
			_ = writeControl(conn, controlResponse{
				OK: false, Status: lanternbridge.Status(), Error: err.Error(),
				Data: json.RawMessage(lanternbridge.ServersJSON()),
			})
			return
		}
		_ = writeControl(conn, controlResponse{
			OK:     true,
			Status: lanternbridge.Status(),
			Data:   json.RawMessage(lanternbridge.ServersJSON()),
		})

	case request.Method == "POST" && request.Path == "/ping":
		// Blocking probe of every server (up to ~60s); the connection deadline
		// above already covers it.
		if err := lanternbridge.PingServers(); err != nil {
			_ = writeControl(conn, controlResponse{
				OK: false, Status: lanternbridge.Status(), Error: err.Error(),
			})
			return
		}
		_ = writeControl(conn, controlResponse{
			OK:     true,
			Status: lanternbridge.Status(),
			Data:   json.RawMessage(lanternbridge.ServersJSON()),
		})

	default:
		_ = writeControl(conn, controlResponse{OK: false, Error: "unknown control request"})
	}
}

func writeControl(conn net.Conn, response controlResponse) error {
	encoder := json.NewEncoder(conn)
	return encoder.Encode(response)
}

func isLoopbackAddress(address string) bool {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return false
	}
	ip := net.ParseIP(strings.Trim(host, "[]"))
	return ip != nil && ip.IsLoopback()
}

// socksAuthUser is the RFC 1929 user name of the session secret (the same
// as the Aether core's loopback gate).
const socksAuthUser = "aethone"

// readSocksAuth reads the session secret: exactly 64 hex digits.
func readSocksAuth(path string) (string, string, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", "", err
	}
	secret := strings.ToLower(strings.TrimSpace(string(raw)))
	if len(secret) != 64 {
		return "", "", errors.New("the secret must be 64 hex digits")
	}
	for _, c := range secret {
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return "", "", errors.New("the secret must be 64 hex digits")
		}
	}
	return socksAuthUser, secret, nil
}
