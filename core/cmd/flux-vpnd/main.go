//go:build darwin

package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"os/signal"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/allenflux/flux-vpn/core/pkg/netcfg"
	"github.com/allenflux/flux-vpn/core/pkg/proto"
	"github.com/allenflux/flux-vpn/core/pkg/transport"
	"github.com/allenflux/flux-vpn/core/pkg/tun"
)

const (
	DaemonVersion = "1.0.0"
	DefaultSocket = "/var/run/flux-vpnd.sock"
)

// ClientProfile is passed by the macOS SwiftUI app on connect.
type ClientProfile struct {
	Name          string   `json:"name"`
	ServerHost    string   `json:"server_host"`
	UDPPort       int      `json:"udp_port"`
	TLSPort       int      `json:"tls_port"`
	ServerPubKey  string   `json:"server_public_key"`
	ClientPrivKey string   `json:"client_private_key"`
	PSK           string   `json:"psk"`
	TLSSPKIPin    string   `json:"tls_spki_pin"`
	TLSServerName string   `json:"tls_server_name"`
	TransportMode string   `json:"transport_mode"` // "auto", "udp", "tls"
	Cipher        string   `json:"cipher"`         // "aes256gcm", "chacha20"
	MTU           int      `json:"mtu"`
	DNSServers    []string `json:"dns_servers"`
}

// TunnelStatus is returned to the macOS UI over Unix domain socket IPC.
type TunnelStatus struct {
	State          string  `json:"state"` // disconnected, connecting, connected, reconnecting, error
	DaemonVersion  string  `json:"daemon_version"`
	Transport      string  `json:"transport"` // "", "UDP", "TLS 1.3"
	Cipher         string  `json:"cipher"`
	ServerIP       string  `json:"server_ip"`
	ClientIP       string  `json:"client_ip"`
	TunName        string  `json:"tun_name"`
	MTU            int     `json:"mtu"`
	RTTMs          float64 `json:"rtt_ms"`
	RxBytes        uint64  `json:"rx_bytes"`
	TxBytes        uint64  `json:"tx_bytes"`
	RxBps          uint64  `json:"rx_bps"`
	TxBps          uint64  `json:"tx_bps"`
	RxPackets      uint64  `json:"rx_packets"`
	TxPackets      uint64  `json:"tx_packets"`
	ConnectedSince int64   `json:"connected_since"` // Unix seconds
	RekeyCount     uint64  `json:"rekey_count"`
	ReconnectCount uint64  `json:"reconnect_count"`
	LastError      string  `json:"last_error"`
}

type IPCRequest struct {
	Action  string         `json:"action"` // ping, status, connect, disconnect, logs
	Profile *ClientProfile `json:"profile,omitempty"`
}

type IPCResponse struct {
	OK     bool          `json:"ok"`
	Error  string        `json:"error,omitempty"`
	Status *TunnelStatus `json:"status,omitempty"`
	Logs   []string      `json:"logs,omitempty"`
}

type ringLogger struct {
	mu    sync.Mutex
	lines []string
	max   int
}

func newRingLogger(max int) *ringLogger {
	return &ringLogger{max: max, lines: make([]string, 0, max)}
}

func (l *ringLogger) Logf(format string, args ...any) {
	msg := fmt.Sprintf("[%s] %s", time.Now().Format("15:04:05"), fmt.Sprintf(format, args...))
	log.Println(msg)
	l.mu.Lock()
	if len(l.lines) >= l.max {
		copy(l.lines, l.lines[1:])
		l.lines[len(l.lines)-1] = msg
	} else {
		l.lines = append(l.lines, msg)
	}
	l.mu.Unlock()
}

func (l *ringLogger) Snapshot() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	out := make([]string, len(l.lines))
	copy(out, l.lines)
	return out
}

type activeLink struct {
	mode     string // "UDP" or "TLS 1.3"
	udpConn  *net.UDPConn
	tlsConn  *tls.Conn
	tlsWrite sync.Mutex
	closed   atomic.Bool
}

func (l *activeLink) Close() {
	if l.closed.Swap(true) {
		return
	}
	if l.udpConn != nil {
		_ = l.udpConn.Close()
	}
	if l.tlsConn != nil {
		_ = l.tlsConn.Close()
	}
}

type Daemon struct {
	sockPath string
	logger   *ringLogger

	mu             sync.Mutex
	state          string
	lastError      string
	profile        *ClientProfile
	cancelTunnel   context.CancelFunc
	tunnelDone     chan struct{}
	tunDev         tun.Device
	netState       *netcfg.DarwinRecoveryState
	serverIP       string
	clientIP       string
	mtu            int
	cipherName     string
	connectedSince int64

	session atomic.Pointer[proto.Session]
	link    atomic.Pointer[activeLink]

	// Pending rekey state protected by rekeyMu
	rekeyMu    sync.Mutex
	rekeyState *proto.ClientHandshakeState

	rttMicros      atomic.Int64
	rxBps          atomic.Uint64
	txBps          atomic.Uint64
	rekeyCount     atomic.Uint64
	reconnectCount atomic.Uint64
	totalRxBase    atomic.Uint64
	totalTxBase    atomic.Uint64
	totalRxPktBase atomic.Uint64
	totalTxPktBase atomic.Uint64
}

func main() {
	sockPath := flag.String("socket", DefaultSocket, "Unix socket path for UI IPC")
	connectProfile := flag.String("connect", "", "Optional path to client-profile.json to connect immediately (CLI/test mode)")
	flag.Parse()

	log.SetFlags(log.LstdFlags)
	d := &Daemon{
		sockPath: *sockPath,
		logger:   newRingLogger(300),
		state:    "disconnected",
	}

	// Crash recovery on startup!
	if err := netcfg.RecoverIfDirty(); err != nil {
		d.logger.Logf("warning: recovery check failed: %v", err)
	} else {
		d.logger.Logf("flux-vpnd %s started (pid=%d)", DaemonVersion, os.Getpid())
	}

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	// Start bandwidth rate sampler
	go d.rateSamplerLoop(ctx)

	// Optional headless auto-connect for E2E CLI testing
	if *connectProfile != "" {
		raw, err := os.ReadFile(*connectProfile)
		if err != nil {
			log.Fatalf("read profile: %v", err)
		}
		var prof ClientProfile
		if err := json.Unmarshal(raw, &prof); err != nil {
			log.Fatalf("parse profile: %v", err)
		}
		if err := d.StartTunnel(prof); err != nil {
			log.Fatalf("start tunnel: %v", err)
		}
	}

	if err := d.serveIPC(ctx); err != nil && !errors.Is(err, net.ErrClosed) {
		d.logger.Logf("IPC server error: %v", err)
	}

	d.StopTunnel()
	d.logger.Logf("flux-vpnd stopped cleanly")
}

func (d *Daemon) serveIPC(ctx context.Context) error {
	_ = os.Remove(d.sockPath)
	ln, err := net.Listen("unix", d.sockPath)
	if err != nil {
		return err
	}
	// Allow local non-root macOS SwiftUI app to connect to the root daemon IPC socket
	_ = os.Chmod(d.sockPath, 0666)
	defer func() {
		_ = ln.Close()
		_ = os.Remove(d.sockPath)
	}()

	go func() {
		<-ctx.Done()
		_ = ln.Close()
	}()

	for {
		conn, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		go d.handleIPCConn(conn)
	}
}

func (d *Daemon) handleIPCConn(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(15 * time.Second))
	scanner := bufio.NewScanner(conn)
	scanner.Buffer(make([]byte, 64*1024), 256*1024)
	if !scanner.Scan() {
		return
	}
	var req IPCRequest
	if err := json.Unmarshal(scanner.Bytes(), &req); err != nil {
		writeIPC(conn, IPCResponse{OK: false, Error: "invalid request json"})
		return
	}

	switch req.Action {
	case "ping":
		st := d.GetStatus()
		writeIPC(conn, IPCResponse{OK: true, Status: &st})
	case "status":
		st := d.GetStatus()
		writeIPC(conn, IPCResponse{OK: true, Status: &st})
	case "logs":
		writeIPC(conn, IPCResponse{OK: true, Logs: d.logger.Snapshot()})
	case "connect":
		if req.Profile == nil {
			writeIPC(conn, IPCResponse{OK: false, Error: "missing profile"})
			return
		}
		if err := d.StartTunnel(*req.Profile); err != nil {
			writeIPC(conn, IPCResponse{OK: false, Error: err.Error()})
			return
		}
		st := d.GetStatus()
		writeIPC(conn, IPCResponse{OK: true, Status: &st})
	case "disconnect":
		d.StopTunnel()
		st := d.GetStatus()
		writeIPC(conn, IPCResponse{OK: true, Status: &st})
	default:
		writeIPC(conn, IPCResponse{OK: false, Error: "unknown action: " + req.Action})
	}
}

func writeIPC(conn net.Conn, resp IPCResponse) {
	b, _ := json.Marshal(resp)
	b = append(b, '\n')
	_, _ = conn.Write(b)
}

func (d *Daemon) GetStatus() TunnelStatus {
	d.mu.Lock()
	st := TunnelStatus{
		State:          d.state,
		DaemonVersion:  DaemonVersion,
		Cipher:         d.cipherName,
		ServerIP:       d.serverIP,
		ClientIP:       d.clientIP,
		MTU:            d.mtu,
		ConnectedSince: d.connectedSince,
		LastError:      d.lastError,
		RTTMs:          float64(d.rttMicros.Load()) / 1000.0,
		RxBps:          d.rxBps.Load(),
		TxBps:          d.txBps.Load(),
		RekeyCount:     d.rekeyCount.Load(),
		ReconnectCount: d.reconnectCount.Load(),
	}
	if d.tunDev != nil {
		st.TunName = d.tunDev.Name()
	}
	d.mu.Unlock()

	if l := d.link.Load(); l != nil {
		st.Transport = l.mode
	}
	rx := d.totalRxBase.Load()
	tx := d.totalTxBase.Load()
	rxPkt := d.totalRxPktBase.Load()
	txPkt := d.totalTxPktBase.Load()
	if s := d.session.Load(); s != nil {
		rx += s.RxBytes.Load()
		tx += s.TxBytes.Load()
		rxPkt += s.RxPackets.Load()
		txPkt += s.TxPackets.Load()
	}
	st.RxBytes = rx
	st.TxBytes = tx
	st.RxPackets = rxPkt
	st.TxPackets = txPkt
	return st
}

func (d *Daemon) rateSamplerLoop(ctx context.Context) {
	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()
	var prevRx, prevTx uint64
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			st := d.GetStatus()
			if st.State == "connected" || st.State == "reconnecting" {
				if st.RxBytes >= prevRx {
					d.rxBps.Store(st.RxBytes - prevRx)
				}
				if st.TxBytes >= prevTx {
					d.txBps.Store(st.TxBytes - prevTx)
				}
				prevRx = st.RxBytes
				prevTx = st.TxBytes
			} else {
				d.rxBps.Store(0)
				d.txBps.Store(0)
				prevRx, prevTx = 0, 0
			}
		}
	}
}

func (d *Daemon) StartTunnel(prof ClientProfile) error {
	d.StopTunnel()

	// Validate keys upfront before altering system state
	cliPriv, err := proto.DecodeKey(prof.ClientPrivKey)
	if err != nil {
		return fmt.Errorf("invalid client_private_key: %w", err)
	}
	srvPub, err := proto.DecodeKey(prof.ServerPubKey)
	if err != nil {
		return fmt.Errorf("invalid server_public_key: %w", err)
	}
	psk, err := proto.DecodeKey(prof.PSK)
	if err != nil {
		return fmt.Errorf("invalid psk: %w", err)
	}

	// Resolve server IPv4 BEFORE changing any routes!
	ips, err := net.LookupIP(prof.ServerHost)
	if err != nil {
		return fmt.Errorf("resolve %s: %w", prof.ServerHost, err)
	}
	var serverIP string
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			serverIP = v4.String()
			break
		}
	}
	if serverIP == "" {
		return fmt.Errorf("no IPv4 address found for %s", prof.ServerHost)
	}
	if prof.UDPPort <= 0 {
		prof.UDPPort = 4433
	}
	if prof.TLSPort <= 0 {
		prof.TLSPort = 4433
	}
	if prof.MTU <= 0 {
		prof.MTU = proto.DefaultMTU
	}
	if prof.TransportMode == "" {
		prof.TransportMode = "auto"
	}

	tctx, tcancel := context.WithCancel(context.Background())
	doneCh := make(chan struct{})

	d.mu.Lock()
	d.state = "connecting"
	d.lastError = ""
	d.profile = &prof
	d.serverIP = serverIP
	d.cancelTunnel = tcancel
	d.tunnelDone = doneCh
	d.connectedSince = 0
	d.mu.Unlock()

	d.totalRxBase.Store(0)
	d.totalTxBase.Store(0)
	d.totalRxPktBase.Store(0)
	d.totalTxPktBase.Store(0)
	d.rttMicros.Store(0)
	d.rekeyCount.Store(0)
	d.reconnectCount.Store(0)

	go d.runTunnelSupervisor(tctx, doneCh, prof, serverIP, cliPriv, srvPub, psk)
	return nil
}

func (d *Daemon) StopTunnel() {
	d.mu.Lock()
	cancel := d.cancelTunnel
	done := d.tunnelDone
	d.cancelTunnel = nil
	d.tunnelDone = nil
	d.mu.Unlock()

	if cancel != nil {
		d.sendGracefulDisconnect()
		cancel()
		if done != nil {
			<-done
		}
	}

	d.mu.Lock()
	if d.netState != nil {
		netcfg.RestoreSystemNetwork(d.netState)
		d.netState = nil
	}
	if d.tunDev != nil {
		_ = d.tunDev.Close()
		d.tunDev = nil
	}
	d.state = "disconnected"
	d.clientIP = ""
	d.connectedSince = 0
	d.mu.Unlock()

	if l := d.link.Swap(nil); l != nil {
		l.Close()
	}
	d.session.Store(nil)
	d.rttMicros.Store(0)
	d.rxBps.Store(0)
	d.txBps.Store(0)
}

func (d *Daemon) sendGracefulDisconnect() {
	sess := d.session.Load()
	lnk := d.link.Load()
	if sess == nil || lnk == nil {
		return
	}
	if lnk.mode == "UDP" && lnk.udpConn != nil {
		wire, err := sess.EncryptPacket(make([]byte, 0, 64), proto.PacketDisconnect, 0, nil)
		if err == nil {
			_, _ = lnk.udpConn.Write(wire)
		}
	} else if lnk.mode == "TLS 1.3" && lnk.tlsConn != nil {
		var frame [proto.TLSDataHeaderSize]byte
		frame[0] = proto.PacketDisconnect
		binary.BigEndian.PutUint32(frame[2:6], sess.SessionID)
		lnk.tlsWrite.Lock()
		_ = transport.WriteFrame(lnk.tlsConn, frame[:])
		lnk.tlsWrite.Unlock()
	}
}

func (d *Daemon) runTunnelSupervisor(
	ctx context.Context,
	done chan struct{},
	prof ClientProfile,
	serverIP string,
	cliPriv, srvPub, psk [proto.KeySize]byte,
) {
	defer close(done)

	cipherID := proto.ParseCipherName(prof.Cipher)
	d.logger.Logf("connecting to %s (%s) mode=%s cipher=%s", prof.ServerHost, serverIP, prof.TransportMode, proto.CipherName(cipherID))

	// Initial handshake BEFORE opening utun or touching macOS routing!
	lnk, sess, respCfg, err := d.dialAndHandshake(ctx, prof, serverIP, cliPriv, srvPub, psk, cipherID)
	if err != nil {
		d.logger.Logf("initial connect failed: %v", err)
		d.mu.Lock()
		d.state = "error"
		d.lastError = err.Error()
		d.mu.Unlock()
		return
	}

	clientIPStr := fmt.Sprintf("%d.%d.%d.%d", respCfg.ClientIP[0], respCfg.ClientIP[1], respCfg.ClientIP[2], respCfg.ClientIP[3])
	serverTunIPStr := fmt.Sprintf("%d.%d.%d.%d", respCfg.ServerIP[0], respCfg.ServerIP[1], respCfg.ServerIP[2], respCfg.ServerIP[3])
	subnetCIDR := fmt.Sprintf("%d.%d.%d.0/%d", respCfg.ServerIP[0], respCfg.ServerIP[1], respCfg.ServerIP[2], respCfg.SubnetPrefixLen)
	mtu := int(respCfg.MTU)
	if mtu <= 0 {
		mtu = prof.MTU
	}

	dev, err := tun.OpenUTun(clientIPStr, serverTunIPStr, subnetCIDR, mtu)
	if err != nil {
		lnk.Close()
		d.logger.Logf("open utun failed: %v", err)
		d.mu.Lock()
		d.state = "error"
		d.lastError = err.Error()
		d.mu.Unlock()
		return
	}

	netSt, err := netcfg.ApplyGlobalVPN(serverIP, dev.Name(), prof.DNSServers)
	if err != nil {
		_ = dev.Close()
		lnk.Close()
		d.logger.Logf("apply routes/DNS failed: %v", err)
		d.mu.Lock()
		d.state = "error"
		d.lastError = err.Error()
		d.mu.Unlock()
		return
	}

	d.mu.Lock()
	d.tunDev = dev
	d.netState = netSt
	d.clientIP = clientIPStr
	d.mtu = mtu
	d.cipherName = proto.CipherName(respCfg.NegotiatedCipher)
	d.connectedSince = time.Now().Unix()
	d.state = "connected"
	d.lastError = ""
	d.mu.Unlock()

	d.session.Store(sess)
	d.link.Store(lnk)
	d.logger.Logf("tunnel UP: %s ip=%s via %s (%s, mtu=%d)", dev.Name(), clientIPStr, lnk.mode, proto.CipherName(respCfg.NegotiatedCipher), mtu)

	// Start single persistent utun reader goroutine that always forwards to current active link+session
	go d.tunToTransportLoop(ctx, dev, mtu)

	backoff := 1 * time.Second
	for {
		// Run transport reader + keepalive/rekey monitor until link dies or ctx cancelled
		linkErr := d.runActiveLink(ctx, dev, mtu, prof, cliPriv, srvPub, psk, cipherID)
		if ctx.Err() != nil {
			return
		}

		// Accumulate counters before swapping session
		if oldSess := d.session.Load(); oldSess != nil {
			d.totalRxBase.Add(oldSess.RxBytes.Load())
			d.totalTxBase.Add(oldSess.TxBytes.Load())
			d.totalRxPktBase.Add(oldSess.RxPackets.Load())
			d.totalTxPktBase.Add(oldSess.TxPackets.Load())
		}
		if oldLink := d.link.Swap(nil); oldLink != nil {
			oldLink.Close()
		}

		d.reconnectCount.Add(1)
		d.logger.Logf("link interrupted (%v); reconnecting...", linkErr)
		d.mu.Lock()
		d.state = "reconnecting"
		d.lastError = linkErr.Error()
		d.mu.Unlock()

		// Reconnect loop keeping utun & routes intact (prevents traffic leak while reconnecting!)
		for {
			if ctx.Err() != nil {
				return
			}
			// Check if physical Wi-Fi/gateway changed
			d.mu.Lock()
			ns := d.netState
			d.mu.Unlock()
			if netcfg.RefreshBypassRoute(ns) {
				d.logger.Logf("detected network gateway change; refreshed bypass routes")
			}

			newLnk, newSess, newCfg, err := d.dialAndHandshake(ctx, prof, serverIP, cliPriv, srvPub, psk, cipherID)
			if err == nil {
				newClientIP := fmt.Sprintf("%d.%d.%d.%d", newCfg.ClientIP[0], newCfg.ClientIP[1], newCfg.ClientIP[2], newCfg.ClientIP[3])
				newServerTunIP := fmt.Sprintf("%d.%d.%d.%d", newCfg.ServerIP[0], newCfg.ServerIP[1], newCfg.ServerIP[2], newCfg.ServerIP[3])
				newSubnet := fmt.Sprintf("%d.%d.%d.0/%d", newCfg.ServerIP[0], newCfg.ServerIP[1], newCfg.ServerIP[2], newCfg.SubnetPrefixLen)
				if newClientIP != clientIPStr {
					if rerr := tun.ReconfigureUTun(dev.Name(), clientIPStr, newClientIP, newServerTunIP, newSubnet, mtu); rerr != nil {
						d.logger.Logf("utun IP reconfigure (%s -> %s) warning: %v", clientIPStr, newClientIP, rerr)
					} else {
						d.logger.Logf("utun %s dynamically re-leased IP %s -> %s", dev.Name(), clientIPStr, newClientIP)
						clientIPStr = newClientIP
					}
				}
				d.session.Store(newSess)
				d.link.Store(newLnk)
				d.mu.Lock()
				d.state = "connected"
				d.lastError = ""
				d.clientIP = clientIPStr
				d.cipherName = proto.CipherName(newCfg.NegotiatedCipher)
				d.mu.Unlock()
				d.logger.Logf("reconnected cleanly via %s (session=%08x ip=%s)", newLnk.mode, newSess.SessionID, clientIPStr)
				backoff = 1 * time.Second
				break
			}
			d.logger.Logf("reconnect attempt failed: %v (retrying in %v)", err, backoff)
			select {
			case <-ctx.Done():
				return
			case <-time.After(backoff):
			}
			backoff *= 2
			if backoff > 10*time.Second {
				backoff = 10 * time.Second
			}
		}
	}
}

func (d *Daemon) dialAndHandshake(
	ctx context.Context,
	prof ClientProfile,
	serverIP string,
	cliPriv, srvPub, psk [proto.KeySize]byte,
	cipherID uint8,
) (*activeLink, *proto.Session, proto.HandshakeRespConfig, error) {
	switch prof.TransportMode {
	case "udp":
		return d.dialUDP(ctx, serverIP, prof.UDPPort, cliPriv, srvPub, psk, cipherID)
	case "tls":
		return d.dialTLS(ctx, serverIP, prof.TLSPort, prof.TLSServerName, prof.TLSSPKIPin, cliPriv, srvPub, psk, cipherID)
	default: // "auto": UDP first, fast failover to TLS 1.3 TCP
		lnk, sess, cfg, udpErr := d.dialUDP(ctx, serverIP, prof.UDPPort, cliPriv, srvPub, psk, cipherID)
		if udpErr == nil {
			return lnk, sess, cfg, nil
		}
		d.logger.Logf("UDP handshake failed (%v); failing over to TLS 1.3 TCP", udpErr)
		lnk, sess, cfg, tlsErr := d.dialTLS(ctx, serverIP, prof.TLSPort, prof.TLSServerName, prof.TLSSPKIPin, cliPriv, srvPub, psk, cipherID)
		if tlsErr != nil {
			return nil, nil, proto.HandshakeRespConfig{}, fmt.Errorf("UDP (%v) and TLS 1.3 (%v) both failed", udpErr, tlsErr)
		}
		return lnk, sess, cfg, nil
	}
}

func (d *Daemon) dialUDP(
	ctx context.Context,
	serverIP string,
	port int,
	cliPriv, srvPub, psk [proto.KeySize]byte,
	cipherID uint8,
) (*activeLink, *proto.Session, proto.HandshakeRespConfig, error) {
	raddr := &net.UDPAddr{IP: net.ParseIP(serverIP), Port: port}
	conn, err := net.DialUDP("udp4", nil, raddr)
	if err != nil {
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	transport.TuneUDPSocket(conn, 4<<20)

	buf := make([]byte, 2048)
	var lastErr error
	for attempt := 1; attempt <= 3; attempt++ {
		if ctx.Err() != nil {
			_ = conn.Close()
			return nil, nil, proto.HandshakeRespConfig{}, ctx.Err()
		}
		initPkt, st, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, cipherID, 0)
		if err != nil {
			_ = conn.Close()
			return nil, nil, proto.HandshakeRespConfig{}, err
		}
		t0 := time.Now()
		if _, err := conn.Write(initPkt); err != nil {
			lastErr = err
			continue
		}
		_ = conn.SetReadDeadline(time.Now().Add(900 * time.Millisecond))
		n, err := conn.Read(buf)
		if err != nil {
			lastErr = err
			continue
		}
		respCfg, keys, err := proto.ParseHandshakeResp(buf[:n], st)
		if err != nil {
			lastErr = err
			continue
		}
		d.rttMicros.Store(time.Since(t0).Microseconds())
		_ = conn.SetReadDeadline(time.Time{})

		slot, err := proto.NewCipherSlot(respCfg.KeyID, respCfg.NegotiatedCipher, keys.ClientToServer, keys.ServerToClient)
		if err != nil {
			_ = conn.Close()
			return nil, nil, proto.HandshakeRespConfig{}, err
		}
		sess := proto.NewSession(respCfg.SessionID, "server", srvPub, respCfg.ClientIP, respCfg.MTU, slot)
		return &activeLink{mode: "UDP", udpConn: conn}, sess, respCfg, nil
	}
	_ = conn.Close()
	return nil, nil, proto.HandshakeRespConfig{}, fmt.Errorf("udp handshake timeout: %w", lastErr)
}

func (d *Daemon) dialTLS(
	ctx context.Context,
	serverIP string,
	port int,
	serverName, spkiPin string,
	cliPriv, srvPub, psk [proto.KeySize]byte,
	cipherID uint8,
) (*activeLink, *proto.Session, proto.HandshakeRespConfig, error) {
	tlsCfg, err := transport.ClientTLSConfig(serverName, spkiPin)
	if err != nil {
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	dialer := &net.Dialer{Timeout: 6 * time.Second, KeepAlive: 15 * time.Second}
	rawConn, err := dialer.DialContext(ctx, "tcp4", fmt.Sprintf("%s:%d", serverIP, port))
	if err != nil {
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	transport.TuneTCPConn(rawConn, 4<<20)

	tconn := tls.Client(rawConn, tlsCfg)
	_ = tconn.SetDeadline(time.Now().Add(8 * time.Second))
	if err := tconn.HandshakeContext(ctx); err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, fmt.Errorf("tls handshake: %w", err)
	}

	initPkt, st, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, cipherID, proto.FlagTLSTransport)
	if err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	t0 := time.Now()
	if err := transport.WriteFrame(tconn, initPkt); err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	buf := make([]byte, 2048)
	n, err := transport.ReadFrame(tconn, buf, 0)
	if err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, fmt.Errorf("tls read handshake resp: %w", err)
	}
	respCfg, keys, err := proto.ParseHandshakeResp(buf[:n], st)
	if err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	d.rttMicros.Store(time.Since(t0).Microseconds())
	_ = tconn.SetDeadline(time.Time{})

	slot, err := proto.NewCipherSlot(respCfg.KeyID, respCfg.NegotiatedCipher, keys.ClientToServer, keys.ServerToClient)
	if err != nil {
		_ = tconn.Close()
		return nil, nil, proto.HandshakeRespConfig{}, err
	}
	sess := proto.NewSession(respCfg.SessionID, "server", srvPub, respCfg.ClientIP, respCfg.MTU, slot)
	return &activeLink{mode: "TLS 1.3", tlsConn: tconn}, sess, respCfg, nil
}

func (d *Daemon) tunToTransportLoop(ctx context.Context, dev tun.Device, mtu int) {
	maxMSS := uint16(mtu - 40)
	readBufPtr := proto.GetBuf()
	defer proto.PutBuf(readBufPtr)
	readBuf := *readBufPtr

	wireBufPtr := proto.GetBuf()
	defer proto.PutBuf(wireBufPtr)
	wireBuf := *wireBufPtr

	for {
		n, err := dev.ReadPacket(readBuf, proto.BufHeadroom)
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			continue
		}
		if n < 20 {
			continue
		}
		sess := d.session.Load()
		lnk := d.link.Load()
		if sess == nil || lnk == nil || lnk.closed.Load() {
			continue
		}

		ipPkt := readBuf[proto.BufHeadroom : proto.BufHeadroom+n]
		proto.ClampTCPMSS(ipPkt, maxMSS)

		if lnk.mode == "UDP" {
			wire, err := sess.EncryptPacket(wireBuf[:0], proto.PacketData, 0, ipPkt)
			if err != nil {
				continue
			}
			_, _ = lnk.udpConn.Write(wire)
		} else {
			// Zero-copy TLS 1.3 frame directly in readBuf using headroom bytes!
			frameStart := proto.BufHeadroom - proto.TLSDataHeaderSize
			readBuf[frameStart] = proto.PacketTLSData
			readBuf[frameStart+1] = 0
			binary.BigEndian.PutUint32(readBuf[frameStart+2:frameStart+6], sess.SessionID)
			lnk.tlsWrite.Lock()
			err := transport.WriteFrameInPlace(lnk.tlsConn, readBuf, frameStart, proto.TLSDataHeaderSize+n)
			lnk.tlsWrite.Unlock()
			if err == nil {
				sess.TxBytes.Add(uint64(n))
				sess.TxPackets.Add(1)
				sess.LastTxNano.Store(time.Now().UnixNano())
			} else {
				lnk.Close()
			}
		}
	}
}

func (d *Daemon) runActiveLink(
	ctx context.Context,
	dev tun.Device,
	mtu int,
	prof ClientProfile,
	cliPriv, srvPub, psk [proto.KeySize]byte,
	cipherID uint8,
) error {
	lnk := d.link.Load()
	sess := d.session.Load()
	if lnk == nil || sess == nil {
		return errors.New("no active link")
	}

	linkCtx, linkCancel := context.WithCancel(ctx)
	defer linkCancel()

	errCh := make(chan error, 2)

	// Keepalive + Dead Peer Detection + Hitless Rekey goroutine
	go func() {
		kaTicker := time.NewTicker(5 * time.Second)
		defer kaTicker.Stop()
		var tsBuf [8]byte
		kaWire := make([]byte, 0, 64)

		for {
			select {
			case <-linkCtx.Done():
				return
			case <-kaTicker.C:
				// Detect physical Wi-Fi / default gateway change proactively
				d.mu.Lock()
				ns := d.netState
				d.mu.Unlock()
				if netcfg.RefreshBypassRoute(ns) {
					d.logger.Logf("gateway changed while connected; refreshing tunnel link")
					errCh <- errors.New("physical network changed")
					lnk.Close()
					return
				}

				// Dead Peer Detection: 18s without any authenticated server traffic -> reconnect
				lastRx := time.Unix(0, sess.LastRxNano.Load())
				if time.Since(lastRx) > 18*time.Second {
					errCh <- errors.New("dead peer timeout (no response for 18s)")
					lnk.Close()
					return
				}

				// Send keepalive with monotonic timestamp for live RTT measurement
				binary.BigEndian.PutUint64(tsBuf[:], uint64(time.Now().UnixNano()))
				if lnk.mode == "UDP" {
					wire, err := sess.EncryptPacket(kaWire[:0], proto.PacketKeepalive, 0, tsBuf[:])
					if err == nil {
						_, _ = lnk.udpConn.Write(wire)
					}
				} else {
					var frame [proto.TLSDataHeaderSize + 8]byte
					frame[0] = proto.PacketKeepalive
					binary.BigEndian.PutUint32(frame[2:6], sess.SessionID)
					copy(frame[6:], tsBuf[:])
					lnk.tlsWrite.Lock()
					_ = lnk.tlsConn.SetWriteDeadline(time.Now().Add(10 * time.Second))
					err := transport.WriteFrame(lnk.tlsConn, frame[:])
					lnk.tlsWrite.Unlock()
					if err != nil {
						errCh <- fmt.Errorf("tls keepalive write: %w", err)
						lnk.Close()
						return
					}
				}

				// Hitless periodic rekey every 10 minutes or 2^28 packets
				if lnk.mode == "UDP" && sess.NeedsRekey(10*time.Minute) {
					nextKeyID := sess.ActiveSlot().KeyID + 1
					if nextKeyID == 0 {
						nextKeyID = 1
					}
					initPkt, st, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, sess.SessionID, nextKeyID, cipherID, 0)
					if err == nil {
						d.rekeyMu.Lock()
						d.rekeyState = st
						d.rekeyMu.Unlock()
						_, _ = lnk.udpConn.Write(initPkt)
					}
				}
			}
		}
	}()

	// Reader loop (UDP or TLS 1.3)
	go func() {
		if lnk.mode == "UDP" {
			errCh <- d.udpReceiveLoop(linkCtx, lnk.udpConn, sess, dev, mtu)
		} else {
			errCh <- d.tlsReceiveLoop(linkCtx, lnk.tlsConn, sess, dev, mtu)
		}
	}()

	select {
	case <-ctx.Done():
		lnk.Close()
		return ctx.Err()
	case err := <-errCh:
		linkCancel()
		lnk.Close()
		return err
	}
}

func (d *Daemon) udpReceiveLoop(ctx context.Context, conn *net.UDPConn, sess *proto.Session, dev tun.Device, mtu int) error {
	maxMSS := uint16(mtu - 40)
	rawBufPtr := proto.GetBuf()
	defer proto.PutBuf(rawBufPtr)
	rawBuf := *rawBufPtr

	plainBufPtr := proto.GetBuf()
	defer proto.PutBuf(plainBufPtr)
	plainBuf := *plainBufPtr

	for {
		_ = conn.SetReadDeadline(time.Now().Add(6 * time.Second))
		n, err := conn.Read(rawBuf)
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				continue
			}
			return err
		}
		if n < proto.HeaderSize {
			continue
		}
		pkt := rawBuf[:n]
		if pkt[0] == proto.PacketHandshakeResp {
			d.rekeyMu.Lock()
			st := d.rekeyState
			d.rekeyMu.Unlock()
			if st != nil {
				if cfg, keys, err := proto.ParseHandshakeResp(pkt, st); err == nil && cfg.SessionID == sess.SessionID {
					if slot, err := proto.NewCipherSlot(cfg.KeyID, cfg.NegotiatedCipher, keys.ClientToServer, keys.ServerToClient); err == nil {
						sess.RotateSlot(slot)
						d.rekeyCount.Add(1)
						d.rekeyMu.Lock()
						d.rekeyState = nil
						d.rekeyMu.Unlock()
						d.logger.Logf("hitless rekey completed (keyID=%d)", cfg.KeyID)
					}
				}
			}
			continue
		}

		plain, pktType, _, err := sess.DecryptPacket(plainBuf[proto.BufHeadroom:proto.BufHeadroom], pkt)
		if err != nil {
			continue
		}
		switch pktType {
		case proto.PacketData:
			proto.ClampTCPMSS(plain, maxMSS)
			_ = dev.WritePacket(plainBuf, proto.BufHeadroom, len(plain))
		case proto.PacketKeepalive:
			if len(plain) == 8 {
				sentNano := int64(binary.BigEndian.Uint64(plain))
				rtt := time.Now().UnixNano() - sentNano
				if rtt > 0 && rtt < int64(10*time.Second) {
					d.rttMicros.Store(rtt / 1000)
				}
			}
		}
	}
}

func (d *Daemon) tlsReceiveLoop(ctx context.Context, conn *tls.Conn, sess *proto.Session, dev tun.Device, mtu int) error {
	maxMSS := uint16(mtu - 40)
	br := bufio.NewReaderSize(conn, 64*1024)
	bufPtr := proto.GetBuf()
	defer proto.PutBuf(bufPtr)
	buf := *bufPtr

	for {
		_ = conn.SetReadDeadline(time.Now().Add(20 * time.Second))
		n, err := transport.ReadFrame(br, buf, proto.BufHeadroom)
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			return err
		}
		if n < 1 {
			continue
		}
		frame := buf[proto.BufHeadroom : proto.BufHeadroom+n]
		switch frame[0] {
		case proto.PacketTLSData:
			if n < proto.TLSDataHeaderSize+20 {
				continue
			}
			ipPkt := frame[proto.TLSDataHeaderSize:]
			sess.RxBytes.Add(uint64(len(ipPkt)))
			sess.RxPackets.Add(1)
			sess.LastRxNano.Store(time.Now().UnixNano())
			proto.ClampTCPMSS(ipPkt, maxMSS)
			_ = dev.WritePacket(buf, proto.BufHeadroom+proto.TLSDataHeaderSize, len(ipPkt))
		case proto.PacketKeepalive:
			sess.LastRxNano.Store(time.Now().UnixNano())
			if n >= proto.TLSDataHeaderSize+8 {
				sentNano := int64(binary.BigEndian.Uint64(frame[proto.TLSDataHeaderSize : proto.TLSDataHeaderSize+8]))
				rtt := time.Now().UnixNano() - sentNano
				if rtt > 0 && rtt < int64(10*time.Second) {
					d.rttMicros.Store(rtt / 1000)
				}
			}
		}
	}
}
