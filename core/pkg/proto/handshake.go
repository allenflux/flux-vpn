package proto

import (
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"time"
)

const (
	// HandshakeInit outer header:
	// [0]     Type = PacketHandshakeInit (1B)
	// [1]     KeyID (1B)
	// [2:4]   Version = 0x0001 (2B)
	// [4:8]   ClientSessionHint / SessionID (4B, 0 for new session, existing ID for rekey)
	// [8:40]  ClientEphemeralPub (32B)
	// [40:]   AEAD(InitKey, nonce=0, InnerPayload, aad=Header[0:40])
	//
	// InnerPayload:
	// [0:32]  ClientStaticPub (32B)
	// [32:40] UnixNanoTimestamp (8B)
	// [40]    RequestedCipher (1B)
	// [41]    Flags (1B) (bit 0 = TLS transport mode)
	// [42]    PadLen (1B)
	// [43:43+PadLen] RandomPadding
	HandshakeInitHeaderSize = 40
	HandshakeInitInnerMin   = 43
	ProtoVersion            = uint16(1)

	FlagTLSTransport uint8 = 1 << 0

	// HandshakeResp outer header:
	// [0]     Type = PacketHandshakeResp (1B)
	// [1]     KeyID (1B)
	// [2:4]   Version = 0x0001 (2B)
	// [4:8]   AssignedSessionID (4B)
	// [8:40]  ServerEphemeralPub (32B)
	// [40:]   AEAD(RespKey, nonce=1, RespPayload, aad=Header[0:40])
	//
	// RespPayload:
	// [0:4]   AssignedClientIPv4 (4B)
	// [4:8]   ServerTunnelIPv4 (4B)
	// [8]     SubnetPrefixLen (1B)
	// [9:11]  MTU (2B)
	// [11]    NegotiatedCipher (1B)
	// [12]    KeepaliveIntervalSec (1B)
	// [13]    PadLen (1B)
	// [14:14+PadLen] RandomPadding
	HandshakeRespHeaderSize = 40
	HandshakeRespInnerMin   = 14

	MaxHandshakeSkew = 120 * time.Second
)

var (
	ErrMalformedHandshake = errors.New("malformed handshake packet")
	ErrHandshakeAuthFail  = errors.New("handshake authentication failed")
	ErrHandshakeReplay    = errors.New("handshake timestamp out of range or replayed")
	ErrUnknownPeer        = errors.New("unauthorized client public key")
)

// ClientHandshakeState stores ephemeral client state until HandshakeResp arrives.
type ClientHandshakeState struct {
	ClientPriv      [KeySize]byte
	ClientPub       [KeySize]byte
	ServerPub       [KeySize]byte
	PSK             [KeySize]byte
	EphPriv         [KeySize]byte
	EphPub          [KeySize]byte
	KeyID           uint8
	RequestedCipher uint8
	Flags           uint8
}

// HandshakeInitParsed holds server-verified data extracted from HandshakeInit.
type HandshakeInitParsed struct {
	KeyID           uint8
	SessionHint     uint32
	ClientEphPub    [KeySize]byte
	ClientStaticPub [KeySize]byte
	TimestampNano   int64
	RequestedCipher uint8
	Flags           uint8
	DHSE            []byte
}

// HandshakeRespConfig holds server-assigned tunnel parameters returned in HandshakeResp.
type HandshakeRespConfig struct {
	SessionID        uint32
	KeyID            uint8
	ClientIP         [4]byte
	ServerIP         [4]byte
	SubnetPrefixLen  uint8
	MTU              uint16
	NegotiatedCipher uint8
	KeepaliveSec     uint8
}

// BuildHandshakeInit creates an encrypted HandshakeInit message and client handshake state.
func BuildHandshakeInit(
	clientPriv, serverPub, psk [KeySize]byte,
	sessionHint uint32,
	keyID uint8,
	requestedCipher uint8,
	flags uint8,
) ([]byte, *ClientHandshakeState, error) {
	clientPub, err := PublicFromPrivate(clientPriv)
	if err != nil {
		return nil, nil, err
	}
	ephPriv, ephPub, err := GenerateX25519Keypair()
	if err != nil {
		return nil, nil, err
	}

	dhSE, err := X25519DH(ephPriv, serverPub)
	if err != nil {
		return nil, nil, err
	}
	initKey, err := DeriveInitKey(psk, dhSE, ephPub, serverPub)
	if err != nil {
		return nil, nil, err
	}
	aead, err := NewAEAD(CipherChaCha20Poly1305, initKey)
	if err != nil {
		return nil, nil, err
	}

	var padLenByte [1]byte
	_, _ = rand.Read(padLenByte[:])
	padLen := int(padLenByte[0] % 48)

	pkt := make([]byte, HandshakeInitHeaderSize, HandshakeInitHeaderSize+HandshakeInitInnerMin+padLen+TagSize)
	pkt[0] = PacketHandshakeInit
	pkt[1] = keyID
	binary.BigEndian.PutUint16(pkt[2:4], ProtoVersion)
	binary.BigEndian.PutUint32(pkt[4:8], sessionHint)
	copy(pkt[8:40], ephPub[:])

	inner := make([]byte, HandshakeInitInnerMin+padLen)
	copy(inner[0:32], clientPub[:])
	binary.BigEndian.PutUint64(inner[32:40], uint64(time.Now().UnixNano()))
	inner[40] = requestedCipher
	inner[41] = flags
	inner[42] = uint8(padLen)
	if padLen > 0 {
		_, _ = io.ReadFull(rand.Reader, inner[43:])
	}

	var nonce [NonceSize]byte // 0 nonce, unique per ephemeral key
	pkt = aead.Seal(pkt, nonce[:], inner, pkt[:HandshakeInitHeaderSize])

	st := &ClientHandshakeState{
		ClientPriv:      clientPriv,
		ClientPub:       clientPub,
		ServerPub:       serverPub,
		PSK:             psk,
		EphPriv:         ephPriv,
		EphPub:          ephPub,
		KeyID:           keyID,
		RequestedCipher: requestedCipher,
		Flags:           flags,
	}
	return pkt, st, nil
}

// ParseHandshakeInit verifies and decrypts a HandshakeInit message on the server.
func ParseHandshakeInit(
	pkt []byte,
	serverPriv, serverPub, psk [KeySize]byte,
) (*HandshakeInitParsed, error) {
	if len(pkt) < HandshakeInitHeaderSize+HandshakeInitInnerMin+TagSize {
		return nil, ErrMalformedHandshake
	}
	if pkt[0] != PacketHandshakeInit {
		return nil, ErrMalformedHandshake
	}
	if binary.BigEndian.Uint16(pkt[2:4]) != ProtoVersion {
		return nil, ErrMalformedHandshake
	}

	var clientEphPub [KeySize]byte
	copy(clientEphPub[:], pkt[8:40])

	dhSE, err := X25519DH(serverPriv, clientEphPub)
	if err != nil {
		return nil, ErrHandshakeAuthFail
	}
	initKey, err := DeriveInitKey(psk, dhSE, clientEphPub, serverPub)
	if err != nil {
		return nil, ErrHandshakeAuthFail
	}
	aead, err := NewAEAD(CipherChaCha20Poly1305, initKey)
	if err != nil {
		return nil, ErrHandshakeAuthFail
	}

	var nonce [NonceSize]byte
	inner, err := aead.Open(nil, nonce[:], pkt[HandshakeInitHeaderSize:], pkt[:HandshakeInitHeaderSize])
	if err != nil {
		return nil, ErrHandshakeAuthFail
	}
	if len(inner) < HandshakeInitInnerMin {
		return nil, ErrMalformedHandshake
	}
	padLen := int(inner[42])
	if len(inner) != HandshakeInitInnerMin+padLen {
		return nil, ErrMalformedHandshake
	}

	ts := int64(binary.BigEndian.Uint64(inner[32:40]))
	now := time.Now().UnixNano()
	skew := time.Duration(now - ts)
	if skew < 0 {
		skew = -skew
	}
	if skew > MaxHandshakeSkew {
		return nil, fmt.Errorf("%w: clock skew %v", ErrHandshakeReplay, skew)
	}

	var clientStaticPub [KeySize]byte
	copy(clientStaticPub[:], inner[0:32])

	return &HandshakeInitParsed{
		KeyID:           pkt[1],
		SessionHint:     binary.BigEndian.Uint32(pkt[4:8]),
		ClientEphPub:    clientEphPub,
		ClientStaticPub: clientStaticPub,
		TimestampNano:   ts,
		RequestedCipher: inner[40],
		Flags:           inner[41],
		DHSE:            dhSE,
	}, nil
}

// BuildHandshakeResp creates a server HandshakeResp and derives the session's directional keys.
func BuildHandshakeResp(
	init *HandshakeInitParsed,
	serverPriv, serverPub, psk [KeySize]byte,
	cfg HandshakeRespConfig,
) ([]byte, SessionKeys, error) {
	var zero SessionKeys
	srvEphPriv, srvEphPub, err := GenerateX25519Keypair()
	if err != nil {
		return nil, zero, err
	}

	ee, err := X25519DH(srvEphPriv, init.ClientEphPub)
	if err != nil {
		return nil, zero, err
	}
	es, err := X25519DH(srvEphPriv, init.ClientStaticPub)
	if err != nil {
		return nil, zero, err
	}
	ss, err := X25519DH(serverPriv, init.ClientStaticPub)
	if err != nil {
		return nil, zero, err
	}

	keys, err := DeriveSessionKeys(
		psk, ee, es, init.DHSE, ss,
		init.ClientEphPub, srvEphPub, init.ClientStaticPub, serverPub,
		cfg.SessionID, cfg.KeyID,
	)
	if err != nil {
		return nil, zero, err
	}

	aead, err := NewAEAD(CipherChaCha20Poly1305, keys.RespKey[:])
	if err != nil {
		return nil, zero, err
	}

	var padLenByte [1]byte
	_, _ = rand.Read(padLenByte[:])
	padLen := int(padLenByte[0] % 32)

	pkt := make([]byte, HandshakeRespHeaderSize, HandshakeRespHeaderSize+HandshakeRespInnerMin+padLen+TagSize)
	pkt[0] = PacketHandshakeResp
	pkt[1] = cfg.KeyID
	binary.BigEndian.PutUint16(pkt[2:4], ProtoVersion)
	binary.BigEndian.PutUint32(pkt[4:8], cfg.SessionID)
	copy(pkt[8:40], srvEphPub[:])

	inner := make([]byte, HandshakeRespInnerMin+padLen)
	copy(inner[0:4], cfg.ClientIP[:])
	copy(inner[4:8], cfg.ServerIP[:])
	inner[8] = cfg.SubnetPrefixLen
	binary.BigEndian.PutUint16(inner[9:11], cfg.MTU)
	inner[11] = cfg.NegotiatedCipher
	inner[12] = cfg.KeepaliveSec
	inner[13] = uint8(padLen)
	if padLen > 0 {
		_, _ = io.ReadFull(rand.Reader, inner[14:])
	}

	var nonce [NonceSize]byte
	nonce[11] = 1
	pkt = aead.Seal(pkt, nonce[:], inner, pkt[:HandshakeRespHeaderSize])
	return pkt, keys, nil
}

// ParseHandshakeResp verifies a server HandshakeResp on the client and derives identical session keys.
func ParseHandshakeResp(pkt []byte, st *ClientHandshakeState) (HandshakeRespConfig, SessionKeys, error) {
	var cfg HandshakeRespConfig
	var zero SessionKeys
	if len(pkt) < HandshakeRespHeaderSize+HandshakeRespInnerMin+TagSize {
		return cfg, zero, ErrMalformedHandshake
	}
	if pkt[0] != PacketHandshakeResp {
		return cfg, zero, ErrMalformedHandshake
	}
	if binary.BigEndian.Uint16(pkt[2:4]) != ProtoVersion {
		return cfg, zero, ErrMalformedHandshake
	}
	keyID := pkt[1]
	if keyID != st.KeyID {
		return cfg, zero, ErrHandshakeAuthFail
	}
	sessionID := binary.BigEndian.Uint32(pkt[4:8])

	var srvEphPub [KeySize]byte
	copy(srvEphPub[:], pkt[8:40])

	ee, err := X25519DH(st.EphPriv, srvEphPub)
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}
	es, err := X25519DH(st.ClientPriv, srvEphPub)
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}
	se, err := X25519DH(st.EphPriv, st.ServerPub)
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}
	ss, err := X25519DH(st.ClientPriv, st.ServerPub)
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}

	keys, err := DeriveSessionKeys(
		st.PSK, ee, es, se, ss,
		st.EphPub, srvEphPub, st.ClientPub, st.ServerPub,
		sessionID, keyID,
	)
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}

	aead, err := NewAEAD(CipherChaCha20Poly1305, keys.RespKey[:])
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}

	var nonce [NonceSize]byte
	nonce[11] = 1
	inner, err := aead.Open(nil, nonce[:], pkt[HandshakeRespHeaderSize:], pkt[:HandshakeRespHeaderSize])
	if err != nil {
		return cfg, zero, ErrHandshakeAuthFail
	}
	if len(inner) < HandshakeRespInnerMin {
		return cfg, zero, ErrMalformedHandshake
	}
	padLen := int(inner[13])
	if len(inner) != HandshakeRespInnerMin+padLen {
		return cfg, zero, ErrMalformedHandshake
	}

	cfg.SessionID = sessionID
	cfg.KeyID = keyID
	copy(cfg.ClientIP[:], inner[0:4])
	copy(cfg.ServerIP[:], inner[4:8])
	cfg.SubnetPrefixLen = inner[8]
	cfg.MTU = binary.BigEndian.Uint16(inner[9:11])
	cfg.NegotiatedCipher = inner[11]
	cfg.KeepaliveSec = inner[12]
	return cfg, keys, nil
}
