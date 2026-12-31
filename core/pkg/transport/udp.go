package transport

import (
	"context"
	"net"
	"syscall"
)

// TuneUDPSocket sets large send/receive kernel buffers with graceful fallback.
func TuneUDPSocket(conn *net.UDPConn, targetBytes int) {
	sizes := []int{targetBytes, 4 << 20, 2 << 20, 1 << 20, 512 << 10}
	for _, sz := range sizes {
		if sz <= 0 || sz > targetBytes {
			continue
		}
		if err := conn.SetReadBuffer(sz); err == nil {
			break
		}
	}
	for _, sz := range sizes {
		if sz <= 0 || sz > targetBytes {
			continue
		}
		if err := conn.SetWriteBuffer(sz); err == nil {
			break
		}
	}
}

// ListenUDPReusePort binds `count` UDP sockets to addr using SO_REUSEPORT where supported,
// enabling multi-core kernel flow hashing on Linux.
func ListenUDPReusePort(addr string, count int, bufBytes int) ([]*net.UDPConn, error) {
	if count < 1 {
		count = 1
	}

	lc := net.ListenConfig{
		Control: func(network, address string, c syscall.RawConn) error {
			var sockErr error
			_ = c.Control(func(fd uintptr) {
				sockErr = setReusePort(fd)
			})
			return sockErr
		},
	}

	conns := make([]*net.UDPConn, 0, count)
	for i := 0; i < count; i++ {
		pc, err := lc.ListenPacket(context.Background(), "udp4", addr)
		if err != nil {
			if i == 0 {
				return nil, err
			}
			// Fallback: if SO_REUSEPORT unsupported, keep the first socket.
			break
		}
		uc := pc.(*net.UDPConn)
		TuneUDPSocket(uc, bufBytes)
		conns = append(conns, uc)
	}
	return conns, nil
}
