package proto

import (
	"encoding/binary"
	"errors"
	"net"
	"sync"
)

var ErrIPPoolExhausted = errors.New("tunnel IP pool exhausted")

// IPPool manages dynamic IPv4 address leases for concurrent VPN sessions.
// Multiple devices sharing the exact same client credentials each receive
// a distinct tunnel IPv4 address without colliding or evicting each other.
type IPPool struct {
	mu       sync.Mutex
	serverIP uint32
	startIP  uint32
	endIP    uint32
	nextIP   uint32
	inUse    map[uint32]uint32 // ipU32 -> sessionID
}

// NewIPPool initializes an IPv4 lease pool from a server CIDR (e.g. "10.99.0.1/24" or "10.99.0.1/16").
func NewIPPool(serverCIDR string) (*IPPool, error) {
	ip, ipNet, err := net.ParseCIDR(serverCIDR)
	if err != nil {
		return nil, err
	}
	ip4 := ip.To4()
	if ip4 == nil {
		return nil, errors.New("server CIDR must be IPv4")
	}
	ones, bits := ipNet.Mask.Size()
	if bits != 32 || ones >= 30 {
		return nil, errors.New("server CIDR must be /29 or larger")
	}

	netU32 := binary.BigEndian.Uint32(ipNet.IP.To4())
	maskU32 := binary.BigEndian.Uint32(ipNet.Mask)
	bcastU32 := netU32 | ^maskU32
	srvU32 := binary.BigEndian.Uint32(ip4)

	start := netU32 + 1
	end := bcastU32 - 1

	return &IPPool{
		serverIP: srvU32,
		startIP:  start,
		endIP:    end,
		nextIP:   start,
		inUse:    make(map[uint32]uint32),
	}, nil
}

// Allocate leases an available IPv4 address for sessionID.
// If preferred is non-zero, within pool range, and currently free, it is preferred.
func (p *IPPool) Allocate(sessionID uint32, preferred [4]byte) ([4]byte, error) {
	p.mu.Lock()
	defer p.mu.Unlock()

	if preferred != ([4]byte{}) {
		prefU32 := binary.BigEndian.Uint32(preferred[:])
		if prefU32 >= p.startIP && prefU32 <= p.endIP && prefU32 != p.serverIP {
			if owner, taken := p.inUse[prefU32]; !taken || owner == sessionID {
				p.inUse[prefU32] = sessionID
				return preferred, nil
			}
		}
	}

	total := p.endIP - p.startIP + 1
	cur := p.nextIP
	for i := uint32(0); i < total; i++ {
		if cur > p.endIP {
			cur = p.startIP
		}
		if cur != p.serverIP {
			if _, taken := p.inUse[cur]; !taken {
				p.inUse[cur] = sessionID
				p.nextIP = cur + 1
				if p.nextIP > p.endIP {
					p.nextIP = p.startIP
				}
				var out [4]byte
				binary.BigEndian.PutUint32(out[:], cur)
				return out, nil
			}
		}
		cur++
	}
	return [4]byte{}, ErrIPPoolExhausted
}

// Release frees an IP lease if it is still owned by sessionID.
func (p *IPPool) Release(ip [4]byte, sessionID uint32) {
	p.mu.Lock()
	defer p.mu.Unlock()

	u := binary.BigEndian.Uint32(ip[:])
	if owner, ok := p.inUse[u]; ok && owner == sessionID {
		delete(p.inUse, u)
	}
}

// Stats returns currently leased count and total usable capacity.
func (p *IPPool) Stats() (used int, capacity int) {
	p.mu.Lock()
	defer p.mu.Unlock()
	total := int(p.endIP - p.startIP + 1)
	if p.serverIP >= p.startIP && p.serverIP <= p.endIP {
		total--
	}
	return len(p.inUse), total
}
