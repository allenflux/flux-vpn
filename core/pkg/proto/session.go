package proto

import (
	"crypto/cipher"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

var (
	ErrUnknownKeyID    = errors.New("unknown key id")
	ErrReplayDetected  = errors.New("replay packet detected")
	ErrDecryptFailed   = errors.New("aead authentication failed")
	ErrPacketTooShort  = errors.New("packet too short")
)

// CipherSlot represents one key generation for a session.
type CipherSlot struct {
	KeyID       uint8
	CipherID    uint8
	SendAEAD    cipher.AEAD
	RecvAEAD    cipher.AEAD
	SendCounter atomic.Uint64
	Replay      ReplayWindow
	CreatedAt   time.Time
}

// NewCipherSlot creates a CipherSlot with directional AEADs.
func NewCipherSlot(keyID, cipherID uint8, sendKey, recvKey [KeySize]byte) (*CipherSlot, error) {
	sendAEAD, err := NewAEAD(cipherID, sendKey[:])
	if err != nil {
		return nil, err
	}
	recvAEAD, err := NewAEAD(cipherID, recvKey[:])
	if err != nil {
		return nil, err
	}
	return &CipherSlot{
		KeyID:     keyID,
		CipherID:  cipherID,
		SendAEAD:  sendAEAD,
		RecvAEAD:  recvAEAD,
		CreatedAt: time.Now(),
	}, nil
}

// TLSSender is an optional callback to send raw framed packets over an active TLS 1.3 stream.
type TLSSender func(pktType uint8, payload []byte) error

// Session represents an authenticated VPN tunnel session with hitless dual-slot rekeying.
type Session struct {
	SessionID  uint32
	PeerName   string
	PeerPub    [KeySize]byte
	AssignedIP [4]byte
	IPU32      uint32
	MTU        uint16

	activeSlot atomic.Pointer[CipherSlot]
	prevSlot   atomic.Pointer[CipherSlot]

	udpAddr atomic.Pointer[net.UDPAddr]

	tlsMu     sync.RWMutex
	tlsSender TLSSender
	useTLS    atomic.Bool

	LastRxNano atomic.Int64
	LastTxNano atomic.Int64
	TxBytes    atomic.Uint64
	RxBytes    atomic.Uint64
	TxPackets  atomic.Uint64
	RxPackets  atomic.Uint64
}

// NewSession creates a Session initialized with its first CipherSlot.
func NewSession(sessionID uint32, peerName string, peerPub [KeySize]byte, ip [4]byte, mtu uint16, slot *CipherSlot) *Session {
	s := &Session{
		SessionID:  sessionID,
		PeerName:   peerName,
		PeerPub:    peerPub,
		AssignedIP: ip,
		IPU32:      IPv4ToUint32(ip),
		MTU:        mtu,
	}
	s.activeSlot.Store(slot)
	now := time.Now().UnixNano()
	s.LastRxNano.Store(now)
	s.LastTxNano.Store(now)
	return s
}

// RotateSlot installs a newly negotiated CipherSlot while preserving the previous slot
// so in-flight packets encrypted under the prior key continue decrypting smoothly.
func (s *Session) RotateSlot(newSlot *CipherSlot) {
	old := s.activeSlot.Swap(newSlot)
	if old != nil {
		s.prevSlot.Store(old)
	}
}

// ActiveSlot returns the current primary cipher slot.
func (s *Session) ActiveSlot() *CipherSlot {
	return s.activeSlot.Load()
}

// SetUDPAddr atomically updates the peer's current UDP endpoint (enables seamless roaming).
func (s *Session) SetUDPAddr(addr *net.UDPAddr) {
	if addr == nil {
		return
	}
	cp := *addr
	s.udpAddr.Store(&cp)
}

// UDPAddr returns the peer's current UDP endpoint.
func (s *Session) UDPAddr() *net.UDPAddr {
	return s.udpAddr.Load()
}

// SetTLSSender attaches or clears a TLS 1.3 stream writer for this session.
func (s *Session) SetTLSSender(fn TLSSender) {
	s.tlsMu.Lock()
	s.tlsSender = fn
	s.useTLS.Store(fn != nil)
	s.tlsMu.Unlock()
}

// SendTLS attempts to transmit via the active TLS 1.3 stream if attached.
func (s *Session) SendTLS(pktType uint8, payload []byte) (bool, error) {
	if !s.useTLS.Load() {
		return false, nil
	}
	s.tlsMu.RLock()
	fn := s.tlsSender
	s.tlsMu.RUnlock()
	if fn == nil {
		return false, nil
	}
	return true, fn(pktType, payload)
}

// NeedsRekey reports whether the active key slot should be rotated by age or packet count.
func (s *Session) NeedsRekey(maxAge time.Duration) bool {
	slot := s.activeSlot.Load()
	if slot == nil {
		return true
	}
	if slot.SendCounter.Load() >= MaxCounterBeforeRekey {
		return true
	}
	return time.Since(slot.CreatedAt) >= maxAge
}

// EncryptPacket encrypts plaintext into dst (which must have capacity >= HeaderSize+len(plaintext)+TagSize).
// Zero allocations on hot path.
func (s *Session) EncryptPacket(dst []byte, pktType uint8, flags uint16, plaintext []byte) ([]byte, error) {
	slot := s.activeSlot.Load()
	if slot == nil {
		return nil, ErrUnknownKeyID
	}
	counter := slot.SendCounter.Add(1)
	if cap(dst) < HeaderSize+len(plaintext)+TagSize {
		dst = make([]byte, HeaderSize, HeaderSize+len(plaintext)+TagSize)
	} else {
		dst = dst[:HeaderSize]
	}

	WriteHeader(dst, pktType, slot.KeyID, flags, s.SessionID, counter)

	// dst[4:16] already holds SessionID(4B) || Counter(8B) == 12-byte unique AEAD nonce.
	// Slicing dst[4:16] avoids heap allocation from passing a local array to cipher.AEAD.
	out := slot.SendAEAD.Seal(dst, dst[4:16], plaintext, dst[:HeaderSize])

	s.TxBytes.Add(uint64(len(plaintext)))
	s.TxPackets.Add(1)
	s.LastTxNano.Store(time.Now().UnixNano())
	return out, nil
}

// DecryptPacket authenticates, checks anti-replay, and decrypts an incoming wire packet into dst.
// Returns decrypted plaintext slice, packet type, flags, and error.
func (s *Session) DecryptPacket(dst []byte, pkt []byte) (plaintext []byte, pktType uint8, flags uint16, err error) {
	if len(pkt) < HeaderSize+TagSize {
		return nil, 0, 0, ErrPacketTooShort
	}
	pktType, keyID, flags, sessID, counter := ParseHeader(pkt[:HeaderSize])
	if sessID != s.SessionID {
		return nil, 0, 0, ErrDecryptFailed
	}

	slot := s.findSlot(keyID)
	if slot == nil {
		return nil, 0, 0, ErrUnknownKeyID
	}
	if !slot.Replay.CheckPreAuth(counter) {
		return nil, 0, 0, ErrReplayDetected
	}

	// pkt[4:16] is SessionID(4B) || Counter(8B) == 12-byte unique AEAD nonce.
	out, err := slot.RecvAEAD.Open(dst[:0], pkt[4:16], pkt[HeaderSize:], pkt[:HeaderSize])
	if err != nil {
		return nil, 0, 0, ErrDecryptFailed
	}
	if !slot.Replay.CheckAndAccept(counter) {
		return nil, 0, 0, ErrReplayDetected
	}

	s.RxBytes.Add(uint64(len(out)))
	s.RxPackets.Add(1)
	s.LastRxNano.Store(time.Now().UnixNano())
	return out, pktType, flags, nil
}

func (s *Session) findSlot(keyID uint8) *CipherSlot {
	if cur := s.activeSlot.Load(); cur != nil && cur.KeyID == keyID {
		return cur
	}
	if prev := s.prevSlot.Load(); prev != nil && prev.KeyID == keyID {
		if time.Since(prev.CreatedAt) < 15*time.Minute {
			return prev
		}
	}
	return nil
}

// sessionSnapshot is an immutable map snapshot for lock-free RCU lookups on the data plane.
type sessionSnapshot struct {
	byID   map[uint32]*Session
	byIP   map[uint32]*Session
	byPeer map[[KeySize]byte]*Session
}

// SessionTable provides zero-lock hot-path lookups by SessionID and Client IPv4.
type SessionTable struct {
	writeMu sync.Mutex
	snap    atomic.Pointer[sessionSnapshot]
}

// NewSessionTable creates an empty SessionTable.
func NewSessionTable() *SessionTable {
	t := &SessionTable{}
	t.snap.Store(&sessionSnapshot{
		byID:   make(map[uint32]*Session),
		byIP:   make(map[uint32]*Session),
		byPeer: make(map[[KeySize]byte]*Session),
	})
	return t
}

func (t *SessionTable) LookupByID(id uint32) *Session {
	return t.snap.Load().byID[id]
}

func (t *SessionTable) LookupByIP(ip uint32) *Session {
	return t.snap.Load().byIP[ip]
}

func (t *SessionTable) LookupByPeer(pub [KeySize]byte) *Session {
	return t.snap.Load().byPeer[pub]
}

// Upsert inserts or replaces a session atomically via copy-on-write snapshot.
func (t *SessionTable) Upsert(s *Session) {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()

	old := t.snap.Load()
	next := &sessionSnapshot{
		byID:   make(map[uint32]*Session, len(old.byID)+1),
		byIP:   make(map[uint32]*Session, len(old.byIP)+1),
		byPeer: make(map[[KeySize]byte]*Session, len(old.byPeer)+1),
	}
	for k, v := range old.byID {
		if v.PeerPub == s.PeerPub && k != s.SessionID {
			continue // evict stale session for same peer
		}
		next.byID[k] = v
	}
	for k, v := range old.byIP {
		if v.PeerPub == s.PeerPub && k != s.IPU32 {
			continue
		}
		next.byIP[k] = v
	}
	for k, v := range old.byPeer {
		next.byPeer[k] = v
	}
	next.byID[s.SessionID] = s
	next.byIP[s.IPU32] = s
	next.byPeer[s.PeerPub] = s
	t.snap.Store(next)
}

// Delete removes a session by ID.
func (t *SessionTable) Delete(sessionID uint32) {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()

	old := t.snap.Load()
	target, ok := old.byID[sessionID]
	if !ok {
		return
	}
	next := &sessionSnapshot{
		byID:   make(map[uint32]*Session, len(old.byID)),
		byIP:   make(map[uint32]*Session, len(old.byIP)),
		byPeer: make(map[[KeySize]byte]*Session, len(old.byPeer)),
	}
	for k, v := range old.byID {
		if k != sessionID {
			next.byID[k] = v
		}
	}
	for k, v := range old.byIP {
		if v != target {
			next.byIP[k] = v
		}
	}
	for k, v := range old.byPeer {
		if v != target {
			next.byPeer[k] = v
		}
	}
	t.snap.Store(next)
}

// All returns a snapshot slice of all active sessions.
func (t *SessionTable) All() []*Session {
	snap := t.snap.Load()
	out := make([]*Session, 0, len(snap.byID))
	for _, s := range snap.byID {
		out = append(out, s)
	}
	return out
}
