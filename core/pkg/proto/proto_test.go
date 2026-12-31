package proto

import (
	"bytes"
	"encoding/binary"
	"testing"
	"time"
)

func TestHandshakeAndDataRoundTrip(t *testing.T) {
	srvPriv, srvPub, err := GenerateX25519Keypair()
	if err != nil {
		t.Fatal(err)
	}
	cliPriv, cliPub, err := GenerateX25519Keypair()
	if err != nil {
		t.Fatal(err)
	}
	psk, err := GeneratePSK()
	if err != nil {
		t.Fatal(err)
	}

	for _, cipherID := range []uint8{CipherChaCha20Poly1305, CipherAES256GCM} {
		initPkt, cliState, err := BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, cipherID, 0)
		if err != nil {
			t.Fatalf("BuildHandshakeInit: %v", err)
		}

		parsed, err := ParseHandshakeInit(initPkt, srvPriv, srvPub, psk)
		if err != nil {
			t.Fatalf("ParseHandshakeInit: %v", err)
		}
		if parsed.ClientStaticPub != cliPub {
			t.Fatalf("client pub mismatch")
		}

		respCfg := HandshakeRespConfig{
			SessionID:        0x11223344,
			KeyID:            parsed.KeyID,
			ClientIP:         [4]byte{10, 99, 0, 2},
			ServerIP:         [4]byte{10, 99, 0, 1},
			SubnetPrefixLen:  24,
			MTU:              DefaultMTU,
			NegotiatedCipher: cipherID,
			KeepaliveSec:     10,
		}
		respPkt, srvKeys, err := BuildHandshakeResp(parsed, srvPriv, srvPub, psk, respCfg)
		if err != nil {
			t.Fatalf("BuildHandshakeResp: %v", err)
		}

		gotCfg, cliKeys, err := ParseHandshakeResp(respPkt, cliState)
		if err != nil {
			t.Fatalf("ParseHandshakeResp: %v", err)
		}
		if gotCfg != respCfg {
			t.Fatalf("config mismatch: got %+v want %+v", gotCfg, respCfg)
		}
		if cliKeys != srvKeys {
			t.Fatalf("derived keys mismatch")
		}

		cliSlot, err := NewCipherSlot(1, cipherID, cliKeys.ClientToServer, cliKeys.ServerToClient)
		if err != nil {
			t.Fatal(err)
		}
		srvSlot, err := NewCipherSlot(1, cipherID, srvKeys.ServerToClient, srvKeys.ClientToServer)
		if err != nil {
			t.Fatal(err)
		}

		cliSess := NewSession(respCfg.SessionID, "cli", srvPub, respCfg.ClientIP, DefaultMTU, cliSlot)
		srvSess := NewSession(respCfg.SessionID, "cli", cliPub, respCfg.ClientIP, DefaultMTU, srvSlot)

		// Encrypt C->S and decrypt on server
		payload := bytes.Repeat([]byte("fluxvpn-packet-data-"), 60)
		wireBuf := make([]byte, 0, 2048)
		decBuf := make([]byte, 0, 2048)

		wire, err := cliSess.EncryptPacket(wireBuf, PacketData, 0, payload)
		if err != nil {
			t.Fatal(err)
		}
		plain, typ, _, err := srvSess.DecryptPacket(decBuf, wire)
		if err != nil {
			t.Fatal(err)
		}
		if typ != PacketData || !bytes.Equal(plain, payload) {
			t.Fatalf("payload mismatch")
		}

		// Replay of exact same packet must fail
		if _, _, _, err := srvSess.DecryptPacket(decBuf, wire); err != ErrReplayDetected {
			t.Fatalf("expected replay detection, got %v", err)
		}

		// Header tamper must fail AEAD
		wire2, _ := cliSess.EncryptPacket(wireBuf, PacketData, 0, payload)
		wire2[2] ^= 0xFF
		if _, _, _, err := srvSess.DecryptPacket(decBuf, wire2); err != ErrDecryptFailed {
			t.Fatalf("expected decrypt fail on tampered header, got %v", err)
		}
	}
}

func TestWrongPSKRejected(t *testing.T) {
	srvPriv, srvPub, _ := GenerateX25519Keypair()
	cliPriv, _, _ := GenerateX25519Keypair()
	psk1, _ := GeneratePSK()
	psk2, _ := GeneratePSK()

	initPkt, _, err := BuildHandshakeInit(cliPriv, srvPub, psk1, 0, 1, CipherChaCha20Poly1305, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ParseHandshakeInit(initPkt, srvPriv, srvPub, psk2); err == nil {
		t.Fatal("expected wrong PSK to be rejected")
	}
}

func TestReplayWindow(t *testing.T) {
	var w ReplayWindow
	if w.CheckAndAccept(0) {
		t.Fatal("seq 0 must be rejected")
	}
	if !w.CheckAndAccept(1) {
		t.Fatal("seq 1 should pass")
	}
	if w.CheckAndAccept(1) {
		t.Fatal("duplicate seq 1 should fail")
	}
	if !w.CheckAndAccept(100) {
		t.Fatal("seq 100 should pass")
	}
	// Out-of-order within window
	if !w.CheckAndAccept(50) {
		t.Fatal("seq 50 out-of-order should pass")
	}
	if w.CheckAndAccept(50) {
		t.Fatal("duplicate seq 50 should fail")
	}
	// Jump past window
	if !w.CheckAndAccept(5000) {
		t.Fatal("seq 5000 should pass")
	}
	if w.CheckAndAccept(2952) {
		t.Fatal("seq older than 2048 window should fail")
	}
	if !w.CheckAndAccept(2953) {
		t.Fatal("seq at edge of 2048 window should pass")
	}
}

func TestHitlessRekey(t *testing.T) {
	srvPriv, srvPub, _ := GenerateX25519Keypair()
	cliPriv, cliPub, _ := GenerateX25519Keypair()
	psk, _ := GeneratePSK()

	// Key 1
	init1, st1, _ := BuildHandshakeInit(cliPriv, srvPub, psk, 0, 1, CipherChaCha20Poly1305, 0)
	p1, _ := ParseHandshakeInit(init1, srvPriv, srvPub, psk)
	cfg1 := HandshakeRespConfig{SessionID: 99, KeyID: 1, ClientIP: [4]byte{10, 99, 0, 2}, ServerIP: [4]byte{10, 99, 0, 1}, SubnetPrefixLen: 24, MTU: 1380, NegotiatedCipher: CipherChaCha20Poly1305, KeepaliveSec: 10}
	resp1, srvK1, _ := BuildHandshakeResp(p1, srvPriv, srvPub, psk, cfg1)
	_, cliK1, _ := ParseHandshakeResp(resp1, st1)

	cliS1, _ := NewCipherSlot(1, CipherChaCha20Poly1305, cliK1.ClientToServer, cliK1.ServerToClient)
	srvS1, _ := NewCipherSlot(1, CipherChaCha20Poly1305, srvK1.ServerToClient, srvK1.ClientToServer)
	cliSess := NewSession(99, "c", srvPub, cfg1.ClientIP, 1380, cliS1)
	srvSess := NewSession(99, "c", cliPub, cfg1.ClientIP, 1380, srvS1)

	// Encrypt packet under key 1 before rekey
	inFlightOld, _ := cliSess.EncryptPacket(make([]byte, 0, 256), PacketData, 0, []byte("in-flight-old-key"))

	// Rekey to key 2
	init2, st2, _ := BuildHandshakeInit(cliPriv, srvPub, psk, 99, 2, CipherChaCha20Poly1305, 0)
	p2, _ := ParseHandshakeInit(init2, srvPriv, srvPub, psk)
	cfg2 := cfg1
	cfg2.KeyID = 2
	resp2, srvK2, _ := BuildHandshakeResp(p2, srvPriv, srvPub, psk, cfg2)
	_, cliK2, _ := ParseHandshakeResp(resp2, st2)

	cliS2, _ := NewCipherSlot(2, CipherChaCha20Poly1305, cliK2.ClientToServer, cliK2.ServerToClient)
	srvS2, _ := NewCipherSlot(2, CipherChaCha20Poly1305, srvK2.ServerToClient, srvK2.ClientToServer)
	cliSess.RotateSlot(cliS2)
	srvSess.RotateSlot(srvS2)

	newPkt, _ := cliSess.EncryptPacket(make([]byte, 0, 256), PacketData, 0, []byte("new-key-pkt"))

	// Both new-key AND delayed old-key packets must decrypt cleanly!
	dec := make([]byte, 0, 256)
	pNew, _, _, err := srvSess.DecryptPacket(dec, newPkt)
	if err != nil || string(pNew) != "new-key-pkt" {
		t.Fatalf("new key failed: %v", err)
	}
	pOld, _, _, err := srvSess.DecryptPacket(dec, inFlightOld)
	if err != nil || string(pOld) != "in-flight-old-key" {
		t.Fatalf("old in-flight key failed: %v", err)
	}
	_ = time.Now()
}

func tcpChecksum(ipPkt []byte) uint16 {
	ihl := int(ipPkt[0]&0x0F) * 4
	tcp := ipPkt[ihl:]
	var sum uint32
	// Pseudo-header
	sum += uint32(binary.BigEndian.Uint16(ipPkt[12:14]))
	sum += uint32(binary.BigEndian.Uint16(ipPkt[14:16]))
	sum += uint32(binary.BigEndian.Uint16(ipPkt[16:18]))
	sum += uint32(binary.BigEndian.Uint16(ipPkt[18:20]))
	sum += uint32(6) // TCP
	sum += uint32(len(tcp))
	for i := 0; i+1 < len(tcp); i += 2 {
		if i == 16 {
			continue
		}
		sum += uint32(binary.BigEndian.Uint16(tcp[i : i+2]))
	}
	if len(tcp)%2 == 1 {
		sum += uint32(tcp[len(tcp)-1]) << 8
	}
	for (sum >> 16) != 0 {
		sum = (sum & 0xFFFF) + (sum >> 16)
	}
	return ^uint16(sum)
}

func TestClampTCPMSS(t *testing.T) {
	// Build a minimal 44-byte IPv4 + TCP SYN packet with MSS=1460
	pkt := make([]byte, 44)
	pkt[0] = 0x45 // IPv4, IHL=20
	binary.BigEndian.PutUint16(pkt[2:4], 44)
	pkt[9] = 6 // TCP
	copy(pkt[12:16], []byte{10, 99, 0, 2})
	copy(pkt[16:20], []byte{1, 1, 1, 1})
	// TCP header at offset 20 (len 24 -> dataOffset = 6)
	binary.BigEndian.PutUint16(pkt[20:22], 54321)
	binary.BigEndian.PutUint16(pkt[22:24], 443)
	pkt[32] = 0x60 // Data offset = 24 bytes
	pkt[33] = 0x02 // SYN
	// MSS option at offset 40..44
	pkt[40] = 2
	pkt[41] = 4
	binary.BigEndian.PutUint16(pkt[42:44], 1460)
	binary.BigEndian.PutUint16(pkt[36:38], tcpChecksum(pkt))

	ClampTCPMSS(pkt, 1340)

	gotMSS := binary.BigEndian.Uint16(pkt[42:44])
	if gotMSS != 1340 {
		t.Fatalf("expected MSS 1340, got %d", gotMSS)
	}
	gotSum := binary.BigEndian.Uint16(pkt[36:38])
	wantSum := tcpChecksum(pkt)
	if gotSum != wantSum {
		t.Fatalf("TCP checksum mismatch after incremental update: got 0x%04x want 0x%04x", gotSum, wantSum)
	}
}

func TestIPPoolMultiDevice(t *testing.T) {
	pool, err := NewIPPool("10.99.0.1/29") // 6 host IPs: .1(srv), .2..6 (5 usable)
	if err != nil {
		t.Fatal(err)
	}
	used, capTotal := pool.Stats()
	if used != 0 || capTotal != 5 {
		t.Fatalf("unexpected stats: used=%d cap=%d", used, capTotal)
	}

	seen := make(map[[4]byte]bool)
	pref := [4]byte{10, 99, 0, 2}
	var leases [][4]byte
	for sid := uint32(1); sid <= 5; sid++ {
		// All 5 devices request the same preferred IP (shared profile), each must get a unique IP!
		ip, err := pool.Allocate(sid, pref)
		if err != nil {
			t.Fatalf("alloc %d failed: %v", sid, err)
		}
		if ip == [4]byte{10, 99, 0, 1} {
			t.Fatalf("must not allocate server IP")
		}
		if seen[ip] {
			t.Fatalf("duplicate IP allocated: %v", ip)
		}
		seen[ip] = true
		leases = append(leases, ip)
	}
	if _, err := pool.Allocate(99, pref); err != ErrIPPoolExhausted {
		t.Fatalf("expected pool exhaustion, got %v", err)
	}
	// Release session 2 and allocate again
	pool.Release(leases[1], 2)
	reIP, err := pool.Allocate(100, pref)
	if err != nil || reIP != leases[1] {
		t.Fatalf("expected released IP %v, got %v (%v)", leases[1], reIP, err)
	}
}

func BenchmarkEncryptDecryptChaCha20(b *testing.B) {
	benchmarkCipher(b, CipherChaCha20Poly1305)
}

func BenchmarkEncryptDecryptAES256GCM(b *testing.B) {
	benchmarkCipher(b, CipherAES256GCM)
}

func benchmarkCipher(b *testing.B, cipherID uint8) {
	var k1, k2 [KeySize]byte
	k1[0], k2[0] = 1, 2
	s1, _ := NewCipherSlot(1, cipherID, k1, k2)
	s2, _ := NewCipherSlot(1, cipherID, k2, k1)
	var pub [KeySize]byte
	cli := NewSession(1, "b", pub, [4]byte{10, 99, 0, 2}, 1380, s1)
	srv := NewSession(1, "b", pub, [4]byte{10, 99, 0, 2}, 1380, s2)

	payload := make([]byte, 1380)
	wireBuf := make([]byte, 0, 2048)
	decBuf := make([]byte, 0, 2048)
	b.SetBytes(int64(len(payload)))
	b.ResetTimer()
	b.ReportAllocs()

	for i := 0; i < b.N; i++ {
		wire, err := cli.EncryptPacket(wireBuf, PacketData, 0, payload)
		if err != nil {
			b.Fatal(err)
		}
		if _, _, _, err := srv.DecryptPacket(decBuf, wire); err != nil {
			b.Fatal(err)
		}
	}
}
