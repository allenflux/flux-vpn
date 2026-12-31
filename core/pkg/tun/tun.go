package tun

// Device represents a cross-platform L3 TUN network interface with zero-copy headroom support.
type Device interface {
	Name() string
	MTU() int
	// ReadPacket reads a single raw IP packet into buf[offset:].
	// On macOS, callers must provide offset >= 4 so the 4-byte utun PI header fits in buf[offset-4:offset].
	ReadPacket(buf []byte, offset int) (int, error)
	// WritePacket writes the raw IP packet stored at buf[offset : offset+n].
	// On macOS, callers must provide offset >= 4 (buf[offset-4:offset] will be overwritten with the PI header).
	WritePacket(buf []byte, offset int, n int) error
	Close() error
}
