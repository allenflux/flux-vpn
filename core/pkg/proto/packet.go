package proto

import (
	"encoding/binary"
	"sync"
)

const (
	// Wire packet types
	PacketHandshakeInit uint8 = 0x01
	PacketHandshakeResp uint8 = 0x02
	PacketData          uint8 = 0x03
	PacketKeepalive     uint8 = 0x04
	PacketDisconnect    uint8 = 0x05
	PacketTLSData       uint8 = 0x06 // Direct framed IP packet inside TLS 1.3 (zero double encryption)

	// Wire header layout for Data / Keepalive / Disconnect:
	// [0]    Type (1B)
	// [1]    KeyID (1B)
	// [2:4]  Flags (2B)
	// [4:8]  SessionID (4B)
	// [8:16] Counter (8B)
	HeaderSize = 16

	// TLS data frame layout (inside TLS 1.3 stream):
	// [0]   Type = PacketTLSData (1B)
	// [1]   Flags (1B)
	// [2:6] SessionID (4B)
	TLSDataHeaderSize = 6

	// Buffer sizing: headroom allows in-place framing for both macOS 4-byte utun PI
	// and 16-byte FluxProto header without memory copies.
	BufHeadroom   = 32
	MaxPacketBody = 2048
	PoolBufSize   = BufHeadroom + MaxPacketBody + TagSize + 32

	DefaultMTU = 1380
	// MaxCounterBeforeRekey triggers rekey far below 2^64 and AEAD limits.
	MaxCounterBeforeRekey = uint64(1 << 28)
)

var bufPool = sync.Pool{
	New: func() any {
		b := make([]byte, PoolBufSize)
		return &b
	},
}

// GetBuf retrieves a pooled packet buffer. Always return via PutBuf.
func GetBuf() *[]byte {
	return bufPool.Get().(*[]byte)
}

// PutBuf returns a packet buffer to the pool.
func PutBuf(b *[]byte) {
	if b == nil || cap(*b) < PoolBufSize {
		return
	}
	*b = (*b)[:PoolBufSize]
	bufPool.Put(b)
}

// WriteHeader encodes the 16-byte data/control wire header into dst[0:16].
func WriteHeader(dst []byte, pktType, keyID uint8, flags uint16, sessionID uint32, counter uint64) {
	dst[0] = pktType
	dst[1] = keyID
	binary.BigEndian.PutUint16(dst[2:4], flags)
	binary.BigEndian.PutUint32(dst[4:8], sessionID)
	binary.BigEndian.PutUint64(dst[8:16], counter)
}

// ParseHeader decodes the 16-byte wire header from src[0:16].
func ParseHeader(src []byte) (pktType, keyID uint8, flags uint16, sessionID uint32, counter uint64) {
	pktType = src[0]
	keyID = src[1]
	flags = binary.BigEndian.Uint16(src[2:4])
	sessionID = binary.BigEndian.Uint32(src[4:8])
	counter = binary.BigEndian.Uint64(src[8:16])
	return
}

// ParseIPv4Addrs extracts source and destination IPv4 addresses as big-endian uint32.
func ParseIPv4Addrs(pkt []byte) (src, dst uint32, ok bool) {
	if len(pkt) < 20 || (pkt[0]>>4) != 4 {
		return 0, 0, false
	}
	src = binary.BigEndian.Uint32(pkt[12:16])
	dst = binary.BigEndian.Uint32(pkt[16:20])
	return src, dst, true
}

// IPv4ToUint32 converts a 4-byte IPv4 address to uint32.
func IPv4ToUint32(ip [4]byte) uint32 {
	return binary.BigEndian.Uint32(ip[:])
}

// ClampTCPMSS clamps the TCP MSS option on IPv4 TCP SYN packets in-place
// and incrementally updates the TCP checksum (RFC 1624) with zero allocations.
func ClampTCPMSS(pkt []byte, maxMSS uint16) {
	if len(pkt) < 40 || (pkt[0]>>4) != 4 {
		return
	}
	// Protocol must be TCP (6)
	if pkt[9] != 6 {
		return
	}
	// Skip fragmented packets (offset != 0)
	fragOff := binary.BigEndian.Uint16(pkt[6:8]) & 0x1FFF
	if fragOff != 0 {
		return
	}

	ihl := int(pkt[0]&0x0F) * 4
	if ihl < 20 || len(pkt) < ihl+20 {
		return
	}

	tcp := pkt[ihl:]
	// Check SYN flag (bit 1 of byte 13)
	if tcp[13]&0x02 == 0 {
		return
	}

	dataOffset := int(tcp[12]>>4) * 4
	if dataOffset <= 20 || len(tcp) < dataOffset {
		return
	}

	opts := tcp[20:dataOffset]
	for i := 0; i < len(opts); {
		kind := opts[i]
		if kind == 0 { // End of option list
			break
		}
		if kind == 1 { // NOP
			i++
			continue
		}
		if i+1 >= len(opts) {
			break
		}
		optLen := int(opts[i+1])
		if optLen < 2 || i+optLen > len(opts) {
			break
		}
		if kind == 2 && optLen == 4 { // MSS option
			oldMSS := binary.BigEndian.Uint16(opts[i+2 : i+4])
			if oldMSS > maxMSS {
				binary.BigEndian.PutUint16(opts[i+2:i+4], maxMSS)
				// RFC 1624 incremental checksum update for 16-bit aligned field:
				// HC' = ~(~HC + ~m + m')
				oldSum := binary.BigEndian.Uint16(tcp[16:18])
				sum := uint32(^oldSum) + uint32(^oldMSS) + uint32(maxMSS)
				for (sum >> 16) != 0 {
					sum = (sum & 0xFFFF) + (sum >> 16)
				}
				binary.BigEndian.PutUint16(tcp[16:18], ^uint16(sum))
			}
			return
		}
		i += optLen
	}
}
