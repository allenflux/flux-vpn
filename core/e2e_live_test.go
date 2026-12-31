package core_test

import (
	"bufio"
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"testing"
	"time"

	"github.com/allenflux/flux-vpn/core/pkg/proto"
	"github.com/allenflux/flux-vpn/core/pkg/transport"
)

type liveProfile struct {
	ServerHost    string `json:"server_host"`
	UDPPort       int    `json:"udp_port"`
	TLSPort       int    `json:"tls_port"`
	ServerPubKey  string `json:"server_public_key"`
	ClientPrivKey string `json:"client_private_key"`
	PSK           string `json:"psk"`
	TLSSPKIPin    string `json:"tls_spki_pin"`
	TLSServerName string `json:"tls_server_name"`
}

func ipChecksum(b []byte) uint16 {
	var sum uint32
	for i := 0; i+1 < len(b); i += 2 {
		sum += uint32(binary.BigEndian.Uint16(b[i : i+2]))
	}
	if len(b)%2 == 1 {
		sum += uint32(b[len(b)-1]) << 8
	}
	for (sum >> 16) != 0 {
		sum = (sum & 0xFFFF) + (sum >> 16)
	}
	return ^uint16(sum)
}

func buildICMPEchoRequest(srcIP, dstIP [4]byte, id, seq uint16) []byte {
	payload := []byte("fluxvpn-e2e-ping-probe-2026")
	icmpLen := 8 + len(payload)
	totalLen := 20 + icmpLen
	pkt := make([]byte, totalLen)

	// IPv4 header
	pkt[0] = 0x45
	binary.BigEndian.PutUint16(pkt[2:4], uint16(totalLen))
	binary.BigEndian.PutUint16(pkt[4:6], id)
	pkt[8] = 64 // TTL
	pkt[9] = 1  // ICMP
	copy(pkt[12:16], srcIP[:])
	copy(pkt[16:20], dstIP[:])
	binary.BigEndian.PutUint16(pkt[10:12], ipChecksum(pkt[:20]))

	// ICMP Echo Request (type=8, code=0)
	icmp := pkt[20:]
	icmp[0] = 8
	icmp[1] = 0
	binary.BigEndian.PutUint16(icmp[4:6], id)
	binary.BigEndian.PutUint16(icmp[6:8], seq)
	copy(icmp[8:], payload)
	binary.BigEndian.PutUint16(icmp[2:4], ipChecksum(icmp))
	return pkt
}

func TestLiveVPSEndToEnd(t *testing.T) {
	profPath := os.Getenv("FLUX_LIVE_PROFILE")
	if profPath == "" {
		t.Skip("set FLUX_LIVE_PROFILE=/path/to/profile.json to run live VPS E2E test")
	}
	raw, err := os.ReadFile(profPath)
	if err != nil {
		t.Fatalf("read profile: %v", err)
	}
	var prof liveProfile
	if err := json.Unmarshal(raw, &prof); err != nil {
		t.Fatalf("parse profile: %v", err)
	}

	cliPriv, err := proto.DecodeKey(prof.ClientPrivKey)
	if err != nil {
		t.Fatal(err)
	}
	srvPub, err := proto.DecodeKey(prof.ServerPubKey)
	if err != nil {
		t.Fatal(err)
	}
	psk, err := proto.DecodeKey(prof.PSK)
	if err != nil {
		t.Fatal(err)
	}

	t.Run("ActiveProbeSilence", func(t *testing.T) {
		conn, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.ParseIP(prof.ServerHost), Port: prof.UDPPort})
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()

		// Send random garbage
		_, _ = conn.Write([]byte("GET / HTTP/1.1\r\nHost: probe\r\n\r\n"))
		_ = conn.SetReadDeadline(time.Now().Add(700 * time.Millisecond))
		buf := make([]byte, 256)
		if n, err := conn.Read(buf); err == nil {
			t.Fatalf("expected silent drop on garbage probe, got %d bytes", n)
		}

		// Send wrong PSK handshake
		badPSK := psk
		badPSK[0] ^= 0xFF
		badInit, _, _ := proto.BuildHandshakeInit(cliPriv, srvPub, badPSK, 0, 1, proto.CipherAES256GCM, 0)
		_, _ = conn.Write(badInit)
		_ = conn.SetReadDeadline(time.Now().Add(700 * time.Millisecond))
		if n, err := conn.Read(buf); err == nil {
			t.Fatalf("expected silent drop on wrong PSK, got %d bytes", n)
		}
		t.Log("Active-probe resistance verified: 0 bytes leaked")
	})

	t.Run("UDPTunnelAndNATAndRekey", func(t *testing.T) {
		for _, cipherID := range []uint8{proto.CipherAES256GCM, proto.CipherChaCha20Poly1305} {
			t.Run(proto.CipherName(cipherID), func(t *testing.T) {
				conn, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.ParseIP(prof.ServerHost), Port: prof.UDPPort})
				if err != nil {
					t.Fatal(err)
				}
				defer conn.Close()

				// 1. Handshake
				initPkt, st, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, cipherID, 0)
				if err != nil {
					t.Fatal(err)
				}
				t0 := time.Now()
				if _, err := conn.Write(initPkt); err != nil {
					t.Fatal(err)
				}
				buf := make([]byte, 2048)
				_ = conn.SetReadDeadline(time.Now().Add(4 * time.Second))
				n, err := conn.Read(buf)
				if err != nil {
					t.Fatalf("UDP handshake read failed: %v", err)
				}
				rtt := time.Since(t0)
				cfg, keys, err := proto.ParseHandshakeResp(buf[:n], st)
				if err != nil {
					t.Fatalf("ParseHandshakeResp: %v", err)
				}
				t.Logf("UDP %s handshake OK in %v (session=%08x clientIP=%d.%d.%d.%d mtu=%d)",
					proto.CipherName(cfg.NegotiatedCipher), rtt, cfg.SessionID,
					cfg.ClientIP[0], cfg.ClientIP[1], cfg.ClientIP[2], cfg.ClientIP[3], cfg.MTU)

				slot, err := proto.NewCipherSlot(cfg.KeyID, cfg.NegotiatedCipher, keys.ClientToServer, keys.ServerToClient)
				if err != nil {
					t.Fatal(err)
				}
				sess := proto.NewSession(cfg.SessionID, "vps", srvPub, cfg.ClientIP, cfg.MTU, slot)

				// 2. Real internet ICMP Echo Request -> 1.1.1.1 through VPS TUN + NAT!
				icmpReq := buildICMPEchoRequest(cfg.ClientIP, [4]byte{1, 1, 1, 1}, 0x4242, 1)
				wire, err := sess.EncryptPacket(make([]byte, 0, 2048), proto.PacketData, 0, icmpReq)
				if err != nil {
					t.Fatal(err)
				}
				tPing := time.Now()
				if _, err := conn.Write(wire); err != nil {
					t.Fatal(err)
				}

				decBuf := make([]byte, 0, 2048)
				gotReply := false
				deadline := time.Now().Add(5 * time.Second)
				for time.Now().Before(deadline) {
					_ = conn.SetReadDeadline(deadline)
					rn, err := conn.Read(buf)
					if err != nil {
						break
					}
					plain, typ, _, err := sess.DecryptPacket(decBuf, buf[:rn])
					if err != nil || typ != proto.PacketData || len(plain) < 28 {
						continue
					}
					if plain[9] == 1 && plain[20] == 0 && binary.BigEndian.Uint16(plain[24:26]) == 0x4242 {
						t.Logf("UDP %s real internet ICMP reply from 1.1.1.1 via VPS NAT in %v!", proto.CipherName(cipherID), time.Since(tPing))
						gotReply = true
						break
					}
				}
				if !gotReply {
					t.Fatalf("did not receive ICMP Echo Reply from 1.1.1.1 through VPS NAT")
				}

				// 3. Hitless live rekey (KeyID 1 -> 2)
				rekeyInit, rekeySt, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, sess.SessionID, 2, cipherID, 0)
				if err != nil {
					t.Fatal(err)
				}
				if _, err := conn.Write(rekeyInit); err != nil {
					t.Fatal(err)
				}
				_ = conn.SetReadDeadline(time.Now().Add(4 * time.Second))
				rn, err := conn.Read(buf)
				if err != nil {
					t.Fatalf("rekey resp read failed: %v", err)
				}
				rCfg, rKeys, err := proto.ParseHandshakeResp(buf[:rn], rekeySt)
				if err != nil {
					t.Fatalf("rekey parse failed: %v", err)
				}
				if rCfg.SessionID != sess.SessionID || rCfg.KeyID != 2 {
					t.Fatalf("unexpected rekey config: %+v", rCfg)
				}
				newSlot, _ := proto.NewCipherSlot(rCfg.KeyID, rCfg.NegotiatedCipher, rKeys.ClientToServer, rKeys.ServerToClient)
				sess.RotateSlot(newSlot)

				// Send another ping under keyID=2
				icmpReq2 := buildICMPEchoRequest(cfg.ClientIP, [4]byte{1, 1, 1, 1}, 0x4243, 2)
				wire2, _ := sess.EncryptPacket(make([]byte, 0, 2048), proto.PacketData, 0, icmpReq2)
				_, _ = conn.Write(wire2)
				gotReply2 := false
				deadline2 := time.Now().Add(5 * time.Second)
				for time.Now().Before(deadline2) {
					_ = conn.SetReadDeadline(deadline2)
					rn, err := conn.Read(buf)
					if err != nil {
						break
					}
					plain, typ, _, err := sess.DecryptPacket(decBuf, buf[:rn])
					if err != nil || typ != proto.PacketData || len(plain) < 28 {
						continue
					}
					if plain[9] == 1 && plain[20] == 0 && binary.BigEndian.Uint16(plain[24:26]) == 0x4243 {
						t.Logf("Post-rekey (KeyID=2) ICMP reply from 1.1.1.1 verified!")
						gotReply2 = true
						break
					}
				}
				if !gotReply2 {
					t.Fatalf("post-rekey ping failed")
				}

				// Clean disconnect
				disc, _ := sess.EncryptPacket(make([]byte, 0, 64), proto.PacketDisconnect, 0, nil)
				_, _ = conn.Write(disc)
				time.Sleep(50 * time.Millisecond)
			})
		}
	})

	t.Run("TLS13FallbackAndSPKIPin", func(t *testing.T) {
		// 1. Verify wrong SPKI pin is strictly rejected!
		badPin := "0000000000000000000000000000000000000000000000000000000000000000"
		badTLSCfg, err := transport.ClientTLSConfig(prof.TLSServerName, badPin)
		if err != nil {
			t.Fatal(err)
		}
		if c, err := tls.DialWithDialer(&net.Dialer{Timeout: 5 * time.Second}, "tcp4", fmt.Sprintf("%s:%d", prof.ServerHost, prof.TLSPort), badTLSCfg); err == nil {
			_ = c.Close()
			t.Fatalf("expected TLS connection with wrong SPKI pin to fail!")
		}
		t.Log("TLS 1.3 wrong SPKI pin rejected cleanly")

		// 2. Connect with real SPKI pin
		tlsCfg, err := transport.ClientTLSConfig(prof.TLSServerName, prof.TLSSPKIPin)
		if err != nil {
			t.Fatal(err)
		}
		tconn, err := tls.DialWithDialer(&net.Dialer{Timeout: 5 * time.Second}, "tcp4", fmt.Sprintf("%s:%d", prof.ServerHost, prof.TLSPort), tlsCfg)
		if err != nil {
			t.Fatalf("TLS 1.3 dial failed: %v", err)
		}
		defer tconn.Close()

		state := tconn.ConnectionState()
		if state.Version != tls.VersionTLS13 {
			t.Fatalf("expected TLS 1.3, got 0x%x", state.Version)
		}

		initPkt, st, _ := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, proto.CipherAES256GCM, proto.FlagTLSTransport)
		if err := transport.WriteFrame(tconn, initPkt); err != nil {
			t.Fatal(err)
		}
		br := bufio.NewReader(tconn)
		buf := make([]byte, 2048)
		_ = tconn.SetReadDeadline(time.Now().Add(5 * time.Second))
		n, err := transport.ReadFrame(br, buf, 0)
		if err != nil {
			t.Fatalf("TLS handshake resp read failed: %v", err)
		}
		cfg, _, err := proto.ParseHandshakeResp(buf[:n], st)
		if err != nil {
			t.Fatalf("TLS handshake parse failed: %v", err)
		}
		t.Logf("TLS 1.3 handshake OK (cipher=0x%x session=%08x clientIP=%d.%d.%d.%d)",
			state.CipherSuite, cfg.SessionID, cfg.ClientIP[0], cfg.ClientIP[1], cfg.ClientIP[2], cfg.ClientIP[3])

		// 3. Send real internet ICMP Echo Request -> 1.1.1.1 over TLS 1.3 tunnel!
		icmpReq := buildICMPEchoRequest(cfg.ClientIP, [4]byte{1, 1, 1, 1}, 0x5555, 1)
		frame := make([]byte, proto.TLSDataHeaderSize+len(icmpReq))
		frame[0] = proto.PacketTLSData
		binary.BigEndian.PutUint32(frame[2:6], cfg.SessionID)
		copy(frame[6:], icmpReq)
		tPing := time.Now()
		if err := transport.WriteFrame(tconn, frame); err != nil {
			t.Fatal(err)
		}

		gotReply := false
		deadline := time.Now().Add(5 * time.Second)
		for time.Now().Before(deadline) {
			_ = tconn.SetReadDeadline(deadline)
			rn, err := transport.ReadFrame(br, buf, 0)
			if err != nil {
				break
			}
			if rn < proto.TLSDataHeaderSize+28 || buf[0] != proto.PacketTLSData {
				continue
			}
			ipPkt := buf[proto.TLSDataHeaderSize:rn]
			if ipPkt[9] == 1 && ipPkt[20] == 0 && binary.BigEndian.Uint16(ipPkt[24:26]) == 0x5555 {
				t.Logf("TLS 1.3 real internet ICMP reply from 1.1.1.1 via VPS NAT in %v!", time.Since(tPing))
				gotReply = true
				break
			}
		}
		if !gotReply {
			t.Fatalf("did not receive ICMP Echo Reply over TLS 1.3 tunnel")
		}

		// Disconnect cleanly
		var disc [proto.TLSDataHeaderSize]byte
		disc[0] = proto.PacketDisconnect
		binary.BigEndian.PutUint32(disc[2:6], cfg.SessionID)
		_ = transport.WriteFrame(tconn, disc[:])
	})

	t.Run("MultiDeviceSameProfileConcurrent", func(t *testing.T) {
		// Simulate 3 concurrent devices using the EXACT SAME client-profile.json:
		// Device 1 (UDP), Device 2 (UDP), Device 3 (TLS 1.3) — all active at the same time!
		type udpDev struct {
			conn *net.UDPConn
			sess *proto.Session
			ip   [4]byte
		}
		var udpDevs []*udpDev
		assignedIPs := make(map[[4]byte]bool)

		for idx := 1; idx <= 2; idx++ {
			conn, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.ParseIP(prof.ServerHost), Port: prof.UDPPort})
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()

			initPkt, st, err := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, proto.CipherAES256GCM, 0)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := conn.Write(initPkt); err != nil {
				t.Fatal(err)
			}
			buf := make([]byte, 2048)
			_ = conn.SetReadDeadline(time.Now().Add(4 * time.Second))
			n, err := conn.Read(buf)
			if err != nil {
				t.Fatalf("device %d UDP handshake failed: %v", idx, err)
			}
			cfg, keys, err := proto.ParseHandshakeResp(buf[:n], st)
			if err != nil {
				t.Fatalf("device %d parse resp failed: %v", idx, err)
			}
			if assignedIPs[cfg.ClientIP] {
				t.Fatalf("IP collision between concurrent devices: %v", cfg.ClientIP)
			}
			assignedIPs[cfg.ClientIP] = true
			slot, _ := proto.NewCipherSlot(cfg.KeyID, cfg.NegotiatedCipher, keys.ClientToServer, keys.ServerToClient)
			sess := proto.NewSession(cfg.SessionID, fmt.Sprintf("dev%d", idx), srvPub, cfg.ClientIP, cfg.MTU, slot)
			udpDevs = append(udpDevs, &udpDev{conn: conn, sess: sess, ip: cfg.ClientIP})
			t.Logf("Device %d (UDP) connected concurrently with unique IP %d.%d.%d.%d (session=%08x)",
				idx, cfg.ClientIP[0], cfg.ClientIP[1], cfg.ClientIP[2], cfg.ClientIP[3], cfg.SessionID)
		}

		// Device 3 on TLS 1.3 concurrently with the exact same credentials!
		tlsCfg, err := transport.ClientTLSConfig(prof.TLSServerName, prof.TLSSPKIPin)
		if err != nil {
			t.Fatal(err)
		}
		tconn, err := tls.DialWithDialer(&net.Dialer{Timeout: 5 * time.Second}, "tcp4", fmt.Sprintf("%s:%d", prof.ServerHost, prof.TLSPort), tlsCfg)
		if err != nil {
			t.Fatalf("device 3 TLS dial failed: %v", err)
		}
		defer tconn.Close()

		init3, st3, _ := proto.BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, proto.CipherAES256GCM, proto.FlagTLSTransport)
		if err := transport.WriteFrame(tconn, init3); err != nil {
			t.Fatal(err)
		}
		br3 := bufio.NewReader(tconn)
		buf3 := make([]byte, 2048)
		_ = tconn.SetReadDeadline(time.Now().Add(5 * time.Second))
		n3, err := transport.ReadFrame(br3, buf3, 0)
		if err != nil {
			t.Fatalf("device 3 TLS handshake resp failed: %v", err)
		}
		cfg3, _, err := proto.ParseHandshakeResp(buf3[:n3], st3)
		if err != nil {
			t.Fatalf("device 3 parse resp failed: %v", err)
		}
		if assignedIPs[cfg3.ClientIP] {
			t.Fatalf("IP collision for device 3: %v", cfg3.ClientIP)
		}
		assignedIPs[cfg3.ClientIP] = true
		t.Logf("Device 3 (TLS 1.3) connected concurrently with unique IP %d.%d.%d.%d (session=%08x)",
			cfg3.ClientIP[0], cfg3.ClientIP[1], cfg3.ClientIP[2], cfg3.ClientIP[3], cfg3.SessionID)

		// Now verify ALL 3 devices simultaneously pass real traffic to 1.1.1.1 without kicking each other off!
		for idx, d := range udpDevs {
			id := uint16(0x6100 + idx)
			icmpReq := buildICMPEchoRequest(d.ip, [4]byte{1, 1, 1, 1}, id, 1)
			wire, _ := d.sess.EncryptPacket(make([]byte, 0, 2048), proto.PacketData, 0, icmpReq)
			if _, err := d.conn.Write(wire); err != nil {
				t.Fatal(err)
			}
			buf := make([]byte, 2048)
			decBuf := make([]byte, 0, 2048)
			got := false
			deadline := time.Now().Add(5 * time.Second)
			for time.Now().Before(deadline) {
				_ = d.conn.SetReadDeadline(deadline)
				rn, err := d.conn.Read(buf)
				if err != nil {
					break
				}
				plain, typ, _, err := d.sess.DecryptPacket(decBuf, buf[:rn])
				if err == nil && typ == proto.PacketData && len(plain) >= 28 && plain[9] == 1 && plain[20] == 0 && binary.BigEndian.Uint16(plain[24:26]) == id {
					got = true
					break
				}
			}
			if !got {
				t.Fatalf("device %d (UDP) failed concurrent ping after 3 devices connected!", idx+1)
			}
			t.Logf("Device %d (UDP, %d.%d.%d.%d) concurrent ping to 1.1.1.1 OK!", idx+1, d.ip[0], d.ip[1], d.ip[2], d.ip[3])
		}

		// Device 3 (TLS 1.3) concurrent ping
		icmp3 := buildICMPEchoRequest(cfg3.ClientIP, [4]byte{1, 1, 1, 1}, 0x6199, 1)
		frame3 := make([]byte, proto.TLSDataHeaderSize+len(icmp3))
		frame3[0] = proto.PacketTLSData
		binary.BigEndian.PutUint32(frame3[2:6], cfg3.SessionID)
		copy(frame3[6:], icmp3)
		if err := transport.WriteFrame(tconn, frame3); err != nil {
			t.Fatal(err)
		}
		got3 := false
		deadline3 := time.Now().Add(5 * time.Second)
		for time.Now().Before(deadline3) {
			_ = tconn.SetReadDeadline(deadline3)
			rn, err := transport.ReadFrame(br3, buf3, 0)
			if err != nil {
				break
			}
			if rn >= proto.TLSDataHeaderSize+28 && buf3[0] == proto.PacketTLSData {
				ipPkt := buf3[proto.TLSDataHeaderSize:rn]
				if ipPkt[9] == 1 && ipPkt[20] == 0 && binary.BigEndian.Uint16(ipPkt[24:26]) == 0x6199 {
					got3 = true
					break
				}
			}
		}
		if !got3 {
			t.Fatalf("device 3 (TLS 1.3) failed concurrent ping!")
		}
		t.Logf("Device 3 (TLS 1.3, %d.%d.%d.%d) concurrent ping to 1.1.1.1 OK!", cfg3.ClientIP[0], cfg3.ClientIP[1], cfg3.ClientIP[2], cfg3.ClientIP[3])

		// Cleanly disconnect all 3 devices so IP leases return to pool
		for _, d := range udpDevs {
			disc, _ := d.sess.EncryptPacket(make([]byte, 0, 64), proto.PacketDisconnect, 0, nil)
			_, _ = d.conn.Write(disc)
		}
		var disc3 [proto.TLSDataHeaderSize]byte
		disc3[0] = proto.PacketDisconnect
		binary.BigEndian.PutUint32(disc3[2:6], cfg3.SessionID)
		_ = transport.WriteFrame(tconn, disc3[:])
	})
}
