//go:build linux

package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"runtime"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/allenflux/flux-vpn/core/pkg/netcfg"
	"github.com/allenflux/flux-vpn/core/pkg/proto"
	"github.com/allenflux/flux-vpn/core/pkg/transport"
	"github.com/allenflux/flux-vpn/core/pkg/tun"
)

type PeerConfig struct {
	Name      string `json:"name"`
	PublicKey string `json:"public_key"`
	IP        string `json:"ip"`
}

type ServerConfig struct {
	UDPListen    string       `json:"udp_listen"`
	TLSListen    string       `json:"tls_listen"`
	HealthListen string       `json:"health_listen"`
	TunName      string       `json:"tun_name"`
	ServerCIDR   string       `json:"server_cidr"`
	OutInterface string       `json:"out_interface"`
	MTU          int          `json:"mtu"`
	PrivateKey   string       `json:"private_key"`
	PublicKey    string       `json:"public_key"`
	PSK          string       `json:"psk"`
	TLSCertPath  string       `json:"tls_cert_path"`
	TLSKeyPath   string       `json:"tls_key_path"`
	Peers        []PeerConfig `json:"peers"`
}

type peerRecord struct {
	Name        string
	PubKey      [proto.KeySize]byte
	PreferredIP [4]byte // Optional preferred IP; multi-device sessions dynamically lease from IPPool
}

type Server struct {
	cfg        ServerConfig
	privKey    [proto.KeySize]byte
	pubKey     [proto.KeySize]byte
	psk        [proto.KeySize]byte
	serverIP   [4]byte
	prefixLen  uint8
	subnetCIDR string

	peers    map[[proto.KeySize]byte]*peerRecord
	sessions *proto.SessionTable
	ipPool   *proto.IPPool

	// Seen ephemeral public keys cache blocks handshake replay within MaxHandshakeSkew
	// while allowing multiple devices sharing the same client-profile.json to connect concurrently.
	seenMu         sync.Mutex
	seenEphemerals map[[proto.KeySize]byte]time.Time

	tunDevs  []tun.Device
	udpConns []*net.UDPConn
	fw       *netcfg.LinuxFirewall

	startTime time.Time
	tunWriteI atomic.Uint64
	udpWriteI atomic.Uint64
}

func main() {
	cfgPath := flag.String("config", "/etc/fluxvpn/server-config.json", "Path to server-config.json")
	flag.Parse()

	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	raw, err := os.ReadFile(*cfgPath)
	if err != nil {
		log.Fatalf("read config %s: %v", *cfgPath, err)
	}
	var cfg ServerConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		log.Fatalf("parse config: %v", err)
	}
	applyEnvOverrides(&cfg)
	if cfg.MTU <= 0 {
		cfg.MTU = proto.DefaultMTU
	}
	if cfg.TunName == "" {
		cfg.TunName = "flux0"
	}
	if cfg.ServerCIDR == "" {
		cfg.ServerCIDR = "10.99.0.1/24"
	}

	srv, err := NewServer(cfg)
	if err != nil {
		log.Fatalf("init server: %v", err)
	}

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	if err := srv.Run(ctx); err != nil {
		log.Fatalf("server error: %v", err)
	}
	log.Println("flux-server shut down cleanly")
}

func applyEnvOverrides(cfg *ServerConfig) {
	if v := os.Getenv("FLUX_UDP_LISTEN"); v != "" {
		cfg.UDPListen = v
	}
	if v := os.Getenv("FLUX_TLS_LISTEN"); v != "" {
		cfg.TLSListen = v
	}
	if v := os.Getenv("FLUX_OUT_IF"); v != "" {
		cfg.OutInterface = v
	}
	if v := os.Getenv("FLUX_HEALTH_LISTEN"); v != "" {
		cfg.HealthListen = v
	}
}

func NewServer(cfg ServerConfig) (*Server, error) {
	priv, err := proto.DecodeKey(cfg.PrivateKey)
	if err != nil {
		return nil, fmt.Errorf("decode server private key: %w", err)
	}
	pub, err := proto.PublicFromPrivate(priv)
	if err != nil {
		return nil, fmt.Errorf("derive server public key: %w", err)
	}
	psk, err := proto.DecodeKey(cfg.PSK)
	if err != nil {
		return nil, fmt.Errorf("decode PSK: %w", err)
	}

	ip, ipNet, err := net.ParseCIDR(cfg.ServerCIDR)
	if err != nil {
		return nil, fmt.Errorf("parse server_cidr %q: %w", cfg.ServerCIDR, err)
	}
	ip4 := ip.To4()
	if ip4 == nil {
		return nil, fmt.Errorf("server_cidr must be IPv4")
	}
	ones, _ := ipNet.Mask.Size()

	ipPool, err := proto.NewIPPool(cfg.ServerCIDR)
	if err != nil {
		return nil, fmt.Errorf("init ip pool: %w", err)
	}

	peers := make(map[[proto.KeySize]byte]*peerRecord, len(cfg.Peers))
	for _, p := range cfg.Peers {
		pk, err := proto.DecodeKey(p.PublicKey)
		if err != nil {
			return nil, fmt.Errorf("peer %s invalid public key: %w", p.Name, err)
		}
		var ipArr [4]byte
		if p.IP != "" {
			if pip := net.ParseIP(p.IP).To4(); pip != nil {
				copy(ipArr[:], pip)
			}
		}
		peers[pk] = &peerRecord{
			Name:        p.Name,
			PubKey:      pk,
			PreferredIP: ipArr,
		}
	}

	s := &Server{
		cfg:            cfg,
		privKey:        priv,
		pubKey:         pub,
		psk:            psk,
		prefixLen:      uint8(ones),
		subnetCIDR:     ipNet.String(),
		peers:          peers,
		sessions:       proto.NewSessionTable(),
		ipPool:         ipPool,
		seenEphemerals: make(map[[proto.KeySize]byte]time.Time),
		startTime:      time.Now(),
	}
	copy(s.serverIP[:], ip4)
	return s, nil
}

func (s *Server) Run(ctx context.Context) error {
	workers := runtime.NumCPU()
	if workers < 2 {
		workers = 2
	}
	if workers > 8 {
		workers = 8
	}

	// 1. Open multi-queue Linux TUN interface
	devs, err := tun.OpenMultiQueue(s.cfg.TunName, s.cfg.ServerCIDR, s.cfg.MTU, workers)
	if err != nil {
		return fmt.Errorf("open tun: %w", err)
	}
	s.tunDevs = devs
	defer func() {
		for _, d := range s.tunDevs {
			_ = d.Close()
		}
	}()
	log.Printf("TUN %s ready (%s, mtu=%d, queues=%d)", devs[0].Name(), s.cfg.ServerCIDR, s.cfg.MTU, len(devs))

	// 2. Setup iptables FORWARD + NAT + TCPMSS rules cleanly
	outIf := s.cfg.OutInterface
	if outIf == "" {
		outIf, err = netcfg.DetectDefaultInterface()
		if err != nil {
			return fmt.Errorf("detect outbound interface: %w", err)
		}
	}
	s.fw = &netcfg.LinuxFirewall{
		TunName:    devs[0].Name(),
		OutIf:      outIf,
		SubnetCIDR: s.subnetCIDR,
	}
	if err := s.fw.Setup(); err != nil {
		return fmt.Errorf("setup firewall: %w", err)
	}
	defer s.fw.Cleanup()
	log.Printf("Firewall NAT/FORWARD/TCPMSS active (%s <-> %s, subnet=%s)", devs[0].Name(), outIf, s.subnetCIDR)

	// 3. Start multi-core SO_REUSEPORT UDP listeners
	if s.cfg.UDPListen != "" {
		udpConns, err := transport.ListenUDPReusePort(s.cfg.UDPListen, workers, 8<<20)
		if err != nil {
			return fmt.Errorf("listen UDP %s: %w", s.cfg.UDPListen, err)
		}
		s.udpConns = udpConns
		defer func() {
			for _, c := range s.udpConns {
				_ = c.Close()
			}
		}()
		log.Printf("UDP listener active on %s (%d SO_REUSEPORT sockets, 8MB buffers)", s.cfg.UDPListen, len(udpConns))
		for _, c := range udpConns {
			go s.udpReadLoop(ctx, c)
		}
	}

	// 4. Start TLS 1.3 TCP fallback listener
	var tlsLn net.Listener
	if s.cfg.TLSListen != "" && s.cfg.TLSCertPath != "" && s.cfg.TLSKeyPath != "" {
		cert, err := tls.LoadX509KeyPair(s.cfg.TLSCertPath, s.cfg.TLSKeyPath)
		if err != nil {
			return fmt.Errorf("load TLS cert/key: %w", err)
		}
		rawLn, err := net.Listen("tcp4", s.cfg.TLSListen)
		if err != nil {
			return fmt.Errorf("listen TLS %s: %w", s.cfg.TLSListen, err)
		}
		tlsLn = rawLn
		defer tlsLn.Close()
		tlsCfg := transport.ServerTLSConfig(cert)
		log.Printf("TLS 1.3 TCP listener active on %s", s.cfg.TLSListen)
		go s.tlsAcceptLoop(ctx, rawLn, tlsCfg)
	}

	// 5. Start multi-queue TUN -> Client forwarding workers
	for i, dev := range s.tunDevs {
		go s.tunReadLoop(ctx, i, dev)
	}

	// 6. Start localhost health & metrics HTTP server
	if s.cfg.HealthListen != "" {
		go s.serveHealth(ctx)
	}

	// 7. Start idle session reaper
	go s.reaperLoop(ctx)

	<-ctx.Done()
	return nil
}

func (s *Server) tunWrite(buf []byte, offset, n int) {
	idx := s.tunWriteI.Add(1) % uint64(len(s.tunDevs))
	_ = s.tunDevs[idx].WritePacket(buf, offset, n)
}

func (s *Server) udpWrite(pkt []byte, addr *net.UDPAddr) {
	if len(s.udpConns) == 0 || addr == nil {
		return
	}
	idx := s.udpWriteI.Add(1) % uint64(len(s.udpConns))
	_, _ = s.udpConns[idx].WriteToUDP(pkt, addr)
}

func (s *Server) tunReadLoop(ctx context.Context, queueIdx int, dev tun.Device) {
	maxMSS := uint16(s.cfg.MTU - 40)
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
		ipPkt := readBuf[proto.BufHeadroom : proto.BufHeadroom+n]
		_, dstIP, ok := proto.ParseIPv4Addrs(ipPkt)
		if !ok {
			continue
		}

		sess := s.sessions.LookupByIP(dstIP)
		if sess == nil {
			continue
		}

		proto.ClampTCPMSS(ipPkt, maxMSS)

		// Prefer active TLS stream if session is currently attached to TLS 1.3
		if sent, err := sess.SendTLS(proto.PacketTLSData, ipPkt); sent {
			if err == nil {
				sess.TxBytes.Add(uint64(n))
				sess.TxPackets.Add(1)
				sess.LastTxNano.Store(time.Now().UnixNano())
			}
			continue
		}

		addr := sess.UDPAddr()
		if addr == nil {
			continue
		}
		wire, err := sess.EncryptPacket(wireBuf[:0], proto.PacketData, 0, ipPkt)
		if err != nil {
			continue
		}
		s.udpWrite(wire, addr)
	}
}

func (s *Server) udpReadLoop(ctx context.Context, conn *net.UDPConn) {
	maxMSS := uint16(s.cfg.MTU - 40)
	rawBufPtr := proto.GetBuf()
	defer proto.PutBuf(rawBufPtr)
	rawBuf := *rawBufPtr

	plainBufPtr := proto.GetBuf()
	defer proto.PutBuf(plainBufPtr)
	plainBuf := *plainBufPtr

	replyBufPtr := proto.GetBuf()
	defer proto.PutBuf(replyBufPtr)
	replyBuf := *replyBufPtr

	for {
		n, addr, err := conn.ReadFromUDP(rawBuf)
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			continue
		}
		if n < proto.HeaderSize {
			// Silent drop for active-probe resistance
			continue
		}

		pkt := rawBuf[:n]
		switch pkt[0] {
		case proto.PacketHandshakeInit:
			resp, _, err := s.handleHandshake(pkt, addr, false)
			if err != nil {
				// Silent drop on failed auth / unknown peer / replay
				continue
			}
			_, _ = conn.WriteToUDP(resp, addr)

		case proto.PacketData, proto.PacketKeepalive, proto.PacketDisconnect:
			sessID := binary.BigEndian.Uint32(pkt[4:8])
			sess := s.sessions.LookupByID(sessID)
			if sess == nil {
				continue
			}

			plain, pktType, _, err := sess.DecryptPacket(plainBuf[proto.BufHeadroom:proto.BufHeadroom], pkt)
			if err != nil {
				continue
			}

			// Seamless UDP roaming: only update endpoint AFTER AEAD verification succeeds!
			curAddr := sess.UDPAddr()
			if curAddr == nil || curAddr.Port != addr.Port || !curAddr.IP.Equal(addr.IP) {
				sess.SetUDPAddr(addr)
			}
			// Clear TLS mode if peer migrated back to UDP
			sess.SetTLSSender(nil)

			switch pktType {
			case proto.PacketData:
				srcIP, _, ok := proto.ParseIPv4Addrs(plain)
				if !ok || srcIP != sess.IPU32 {
					// Drop packets with spoofed source IP
					continue
				}
				proto.ClampTCPMSS(plain, maxMSS)
				s.tunWrite(plainBuf, proto.BufHeadroom, len(plain))

			case proto.PacketKeepalive:
				// Echo keepalive payload (client timestamp) immediately for RTT measurement
				reply, err := sess.EncryptPacket(replyBuf[:0], proto.PacketKeepalive, 0, plain)
				if err == nil {
					_, _ = conn.WriteToUDP(reply, addr)
				}

			case proto.PacketDisconnect:
				log.Printf("peer %s (session %08x ip=%d.%d.%d.%d) disconnected cleanly via UDP",
					sess.PeerName, sess.SessionID, sess.AssignedIP[0], sess.AssignedIP[1], sess.AssignedIP[2], sess.AssignedIP[3])
				s.evictSession(sess.SessionID)
			}
		}
	}
}

func (s *Server) tlsAcceptLoop(ctx context.Context, rawLn net.Listener, tlsCfg *tls.Config) {
	for {
		rawConn, err := rawLn.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			continue
		}
		go s.handleTLSConn(ctx, rawConn, tlsCfg)
	}
}

func (s *Server) handleTLSConn(ctx context.Context, rawConn net.Conn, tlsCfg *tls.Config) {
	defer rawConn.Close()
	transport.TuneTCPConn(rawConn, 4<<20)

	tconn := tls.Server(rawConn, tlsCfg)
	_ = tconn.SetDeadline(time.Now().Add(10 * time.Second))
	if err := tconn.HandshakeContext(ctx); err != nil {
		return
	}

	br := bufio.NewReaderSize(tconn, 64*1024)
	bufPtr := proto.GetBuf()
	defer proto.PutBuf(bufPtr)
	buf := *bufPtr

	// First frame MUST be an authenticated FluxVPN HandshakeInit
	n, err := transport.ReadFrame(br, buf, 0)
	if err != nil || n < proto.HandshakeInitHeaderSize {
		return
	}
	resp, sess, err := s.handleHandshake(buf[:n], nil, true)
	if err != nil {
		return
	}
	if err := transport.WriteFrame(tconn, resp); err != nil {
		return
	}
	_ = tconn.SetDeadline(time.Time{})

	// Serialized non-blocking-friendly write channel so TUN workers never stall on slow TCP peer
	type tlsMsg struct {
		pktType uint8
		bufPtr  *[]byte
		length  int
	}
	writeCh := make(chan tlsMsg, 512)
	doneCh := make(chan struct{})

	// Register TLS writer on session
	sess.SetTLSSender(func(pktType uint8, payload []byte) error {
		bPtr := proto.GetBuf()
		b := *bPtr
		off := proto.BufHeadroom
		b[off] = pktType
		b[off+1] = 0
		binary.BigEndian.PutUint32(b[off+2:off+6], sess.SessionID)
		copy(b[off+6:], payload)
		select {
		case writeCh <- tlsMsg{pktType: pktType, bufPtr: bPtr, length: 6 + len(payload)}:
			return nil
		default:
			// Drop on backpressure rather than stalling TUN reader for all clients
			proto.PutBuf(bPtr)
			return nil
		}
	})

	defer func() {
		close(doneCh)
		sess.SetTLSSender(nil)
	}()

	// Dedicated TLS writer goroutine (1 write syscall per frame using headroom)
	go func() {
		for {
			select {
			case <-doneCh:
				return
			case msg := <-writeCh:
				_ = tconn.SetWriteDeadline(time.Now().Add(15 * time.Second))
				err := transport.WriteFrameInPlace(tconn, *msg.bufPtr, proto.BufHeadroom, msg.length)
				proto.PutBuf(msg.bufPtr)
				if err != nil {
					_ = tconn.Close()
					return
				}
			}
		}
	}()

	maxMSS := uint16(s.cfg.MTU - 40)
	for {
		_ = tconn.SetReadDeadline(time.Now().Add(45 * time.Second))
		fn, err := transport.ReadFrame(br, buf, proto.BufHeadroom)
		if err != nil {
			return
		}
		if fn < 1 {
			continue
		}
		frame := buf[proto.BufHeadroom : proto.BufHeadroom+fn]
		switch frame[0] {
		case proto.PacketTLSData:
			if fn < proto.TLSDataHeaderSize+20 {
				continue
			}
			ipPkt := frame[proto.TLSDataHeaderSize:]
			srcIP, _, ok := proto.ParseIPv4Addrs(ipPkt)
			if !ok || srcIP != sess.IPU32 {
				continue
			}
			sess.RxBytes.Add(uint64(len(ipPkt)))
			sess.RxPackets.Add(1)
			sess.LastRxNano.Store(time.Now().UnixNano())
			proto.ClampTCPMSS(ipPkt, maxMSS)
			s.tunWrite(buf, proto.BufHeadroom+proto.TLSDataHeaderSize, len(ipPkt))

		case proto.PacketKeepalive:
			sess.LastRxNano.Store(time.Now().UnixNano())
			// Echo keepalive payload straight back over TLS
			payload := frame[proto.TLSDataHeaderSize:]
			_, _ = sess.SendTLS(proto.PacketKeepalive, payload)

		case proto.PacketHandshakeInit:
			// Hitless rekey inside TLS
			rResp, _, err := s.handleHandshake(frame, nil, true)
			if err == nil {
				// Send HandshakeResp framed via writer
				bPtr := proto.GetBuf()
				copy((*bPtr)[proto.BufHeadroom:], rResp)
				select {
				case writeCh <- tlsMsg{pktType: proto.PacketHandshakeResp, bufPtr: bPtr, length: len(rResp)}:
				default:
					proto.PutBuf(bPtr)
				}
			}

		case proto.PacketDisconnect:
			log.Printf("peer %s (session %08x ip=%d.%d.%d.%d) disconnected cleanly via TLS 1.3",
				sess.PeerName, sess.SessionID, sess.AssignedIP[0], sess.AssignedIP[1], sess.AssignedIP[2], sess.AssignedIP[3])
			s.evictSession(sess.SessionID)
			return
		}
	}
}

func (s *Server) evictSession(sessionID uint32) {
	if removed := s.sessions.Delete(sessionID); removed != nil {
		s.ipPool.Release(removed.AssignedIP, removed.SessionID)
	}
}

func (s *Server) recordEphemeral(ephPub [proto.KeySize]byte) bool {
	now := time.Now()
	s.seenMu.Lock()
	defer s.seenMu.Unlock()
	if _, exists := s.seenEphemerals[ephPub]; exists {
		return false
	}
	s.seenEphemerals[ephPub] = now
	return true
}

func (s *Server) handleHandshake(pkt []byte, udpAddr *net.UDPAddr, isTLS bool) ([]byte, *proto.Session, error) {
	parsed, err := proto.ParseHandshakeInit(pkt, s.privKey, s.pubKey, s.psk)
	if err != nil {
		return nil, nil, err
	}

	peer, ok := s.peers[parsed.ClientStaticPub]
	if !ok {
		return nil, nil, proto.ErrUnknownPeer
	}

	// Block handshake replay using seen-ephemeral cache + ±120s timestamp window.
	// Unlike per-peer monotonic timestamps, this allows multiple devices with slight clock
	// skew sharing the exact same client-profile.json to authenticate concurrently.
	if !s.recordEphemeral(parsed.ClientEphPub) {
		return nil, nil, proto.ErrHandshakeReplay
	}

	negotiatedCipher := parsed.RequestedCipher
	if negotiatedCipher != proto.CipherChaCha20Poly1305 && negotiatedCipher != proto.CipherAES256GCM {
		negotiatedCipher = proto.CipherAES256GCM
	}

	// Check if this is an in-place hitless rekey for an existing session
	var sess *proto.Session
	var sessID uint32
	var assignedIP [4]byte
	if parsed.SessionHint != 0 {
		if existing := s.sessions.LookupByID(parsed.SessionHint); existing != nil && existing.PeerPub == peer.PubKey {
			sess = existing
			sessID = existing.SessionID
			assignedIP = existing.AssignedIP
		}
	}
	if sess == nil {
		sessID = randomSessionID()
		var allocErr error
		assignedIP, allocErr = s.ipPool.Allocate(sessID, peer.PreferredIP)
		if allocErr != nil {
			log.Printf("IP pool exhausted for peer=%s: %v", peer.Name, allocErr)
			return nil, nil, allocErr
		}
	}

	respCfg := proto.HandshakeRespConfig{
		SessionID:        sessID,
		KeyID:            parsed.KeyID,
		ClientIP:         assignedIP,
		ServerIP:         s.serverIP,
		SubnetPrefixLen:  s.prefixLen,
		MTU:              uint16(s.cfg.MTU),
		NegotiatedCipher: negotiatedCipher,
		KeepaliveSec:     5,
	}

	respPkt, keys, err := proto.BuildHandshakeResp(parsed, s.privKey, s.pubKey, s.psk, respCfg)
	if err != nil {
		if sess == nil {
			s.ipPool.Release(assignedIP, sessID)
		}
		return nil, nil, err
	}

	slot, err := proto.NewCipherSlot(parsed.KeyID, negotiatedCipher, keys.ServerToClient, keys.ClientToServer)
	if err != nil {
		if sess == nil {
			s.ipPool.Release(assignedIP, sessID)
		}
		return nil, nil, err
	}

	if sess != nil {
		sess.RotateSlot(slot)
		if udpAddr != nil {
			sess.SetUDPAddr(udpAddr)
		}
		log.Printf("rekeyed peer=%s session=%08x keyID=%d cipher=%s tls=%v",
			peer.Name, sess.SessionID, parsed.KeyID, proto.CipherName(negotiatedCipher), isTLS)
		return respPkt, sess, nil
	}

	sess = proto.NewSession(sessID, peer.Name, peer.PubKey, assignedIP, uint16(s.cfg.MTU), slot)
	if udpAddr != nil {
		sess.SetUDPAddr(udpAddr)
	}
	s.sessions.Upsert(sess)

	mode := "UDP"
	if isTLS {
		mode = "TLS-1.3"
	}
	log.Printf("authenticated peer=%s ip=%d.%d.%d.%d session=%08x mode=%s cipher=%s",
		peer.Name, assignedIP[0], assignedIP[1], assignedIP[2], assignedIP[3],
		sessID, mode, proto.CipherName(negotiatedCipher))
	return respPkt, sess, nil
}

func (s *Server) reaperLoop(ctx context.Context) {
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			cutoff := time.Now().Add(-5 * time.Minute).UnixNano()
			for _, sess := range s.sessions.All() {
				if sess.LastRxNano.Load() < cutoff {
					log.Printf("evicting idle session %08x (peer=%s ip=%d.%d.%d.%d)",
						sess.SessionID, sess.PeerName, sess.AssignedIP[0], sess.AssignedIP[1], sess.AssignedIP[2], sess.AssignedIP[3])
					s.evictSession(sess.SessionID)
				}
			}

			// Prune seen-ephemeral cache beyond 2 * MaxHandshakeSkew
			ephCutoff := time.Now().Add(-2 * proto.MaxHandshakeSkew)
			s.seenMu.Lock()
			for k, ts := range s.seenEphemerals {
				if ts.Before(ephCutoff) {
					delete(s.seenEphemerals, k)
				}
			}
			s.seenMu.Unlock()
		}
	}
}

func (s *Server) serveHealth(ctx context.Context) {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		all := s.sessions.All()
		var totalTx, totalRx uint64
		for _, sess := range all {
			totalTx += sess.TxBytes.Load()
			totalRx += sess.RxBytes.Load()
		}
		usedIPs, capIPs := s.ipPool.Stats()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"status":           "ok",
			"uptime_sec":       int64(time.Since(s.startTime).Seconds()),
			"active_sessions":  len(all),
			"ip_pool_used":     usedIPs,
			"ip_pool_capacity": capIPs,
			"total_tx_bytes":   totalTx,
			"total_rx_bytes":   totalRx,
			"tun_queues":       len(s.tunDevs),
			"udp_workers":      len(s.udpConns),
		})
	})

	hs := &http.Server{Addr: s.cfg.HealthListen, Handler: mux}
	go func() {
		<-ctx.Done()
		_ = hs.Close()
	}()
	log.Printf("Health endpoint listening on http://%s/healthz", s.cfg.HealthListen)
	if err := hs.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Printf("health server error: %v", err)
	}
}

func randomSessionID() uint32 {
	var b [4]byte
	for {
		_, _ = rand.Read(b[:])
		v := binary.BigEndian.Uint32(b[:])
		if v != 0 {
			return v
		}
	}
}
