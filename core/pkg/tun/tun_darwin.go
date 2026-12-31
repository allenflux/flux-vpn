//go:build darwin

package tun

import (
	"encoding/binary"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/unix"
)

const (
	utunControlName = "com.apple.net.utun_control"
	utunOptIfname   = 2
	sysprotoControl = 2
	afSystem        = 32
	afSysControl    = 2
)

type ctlInfo struct {
	ctlID   uint32
	ctlName [96]byte
}

type sockaddrCtl struct {
	scLen      uint8
	scFamily   uint8
	ssSysaddr  uint16
	scID       uint32
	scUnit     uint32
	scReserved [5]uint32
}

type darwinTun struct {
	file *os.File
	fd   int
	name string
	mtu  int
}

// OpenUTun opens a macOS utun interface, tunes socket buffers, and assigns client/peer IP and MTU.
func OpenUTun(clientIP, peerIP, subnetCIDR string, mtu int) (Device, error) {
	fd, err := unix.Socket(afSystem, unix.SOCK_DGRAM, sysprotoControl)
	if err != nil {
		return nil, fmt.Errorf("create PF_SYSTEM socket: %w", err)
	}

	var info ctlInfo
	copy(info.ctlName[:], utunControlName)
	_, _, errno := unix.Syscall(unix.SYS_IOCTL, uintptr(fd), uintptr(unix.CTLIOCGINFO), uintptr(unsafe.Pointer(&info)))
	if errno != 0 {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ioctl CTLIOCGINFO: %w", errno)
	}

	sa := sockaddrCtl{
		scLen:     uint8(unsafe.Sizeof(sockaddrCtl{})),
		scFamily:  afSystem,
		ssSysaddr: afSysControl,
		scID:      info.ctlID,
		scUnit:    0, // Let kernel choose next available utunN
	}
	_, _, errno = unix.Syscall(unix.SYS_CONNECT, uintptr(fd), uintptr(unsafe.Pointer(&sa)), uintptr(sa.scLen))
	if errno != 0 {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("connect utun control: %w", errno)
	}

	// Query assigned interface name (e.g. utun5)
	var nameBuf [32]byte
	nameLen := uint32(len(nameBuf))
	_, _, errno = unix.Syscall6(
		unix.SYS_GETSOCKOPT,
		uintptr(fd),
		uintptr(sysprotoControl),
		uintptr(utunOptIfname),
		uintptr(unsafe.Pointer(&nameBuf[0])),
		uintptr(unsafe.Pointer(&nameLen)),
		0,
	)
	if errno != 0 {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("getsockopt UTUN_OPT_IFNAME: %w", errno)
	}
	ifName := strings.TrimRight(string(nameBuf[:nameLen]), "\x00")

	// Best-effort large socket buffers for high throughput on macOS.
	for _, sz := range []int{4 << 20, 2 << 20, 1 << 20, 512 << 10} {
		if err := unix.SetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_RCVBUF, sz); err == nil {
			break
		}
	}
	for _, sz := range []int{4 << 20, 2 << 20, 1 << 20, 512 << 10} {
		if err := unix.SetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_SNDBUF, sz); err == nil {
			break
		}
	}

	if err := unix.SetNonblock(fd, true); err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("set nonblock utun: %w", err)
	}

	if err := configureDarwinInterface(ifName, clientIP, peerIP, subnetCIDR, mtu); err != nil {
		_ = unix.Close(fd)
		return nil, err
	}

	f := os.NewFile(uintptr(fd), ifName)
	return &darwinTun{
		file: f,
		fd:   fd,
		name: ifName,
		mtu:  mtu,
	}, nil
}

func configureDarwinInterface(ifName, clientIP, peerIP, subnetCIDR string, mtu int) error {
	cmds := [][]string{
		{"/sbin/ifconfig", ifName, "inet", clientIP, peerIP, "mtu", strconv.Itoa(mtu), "up"},
		{"/sbin/route", "-n", "delete", "-net", subnetCIDR},
		{"/sbin/route", "-n", "add", "-net", subnetCIDR, "-interface", ifName},
	}
	for i, args := range cmds {
		cmd := exec.Command(args[0], args[1:]...)
		if out, err := cmd.CombinedOutput(); err != nil {
			if i == 1 {
				continue // route delete may fail if not yet present
			}
			return fmt.Errorf("%s failed: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
		}
	}
	return nil
}

// ReconfigureUTun updates an open utun interface's local IP address seamlessly after reconnect
// when the server leases a different dynamic IP from its multi-device IP pool.
func ReconfigureUTun(ifName, oldClientIP, newClientIP, peerIP, subnetCIDR string, mtu int) error {
	if oldClientIP != "" && oldClientIP != newClientIP {
		_ = exec.Command("/sbin/ifconfig", ifName, "inet", oldClientIP, "delete").Run()
	}
	return configureDarwinInterface(ifName, newClientIP, peerIP, subnetCIDR, mtu)
}

func (t *darwinTun) Name() string { return t.name }
func (t *darwinTun) MTU() int     { return t.mtu }

// ReadPacket reads directly into buf[offset-4:] so the 4-byte AF_INET header precedes buf[offset:].
func (t *darwinTun) ReadPacket(buf []byte, offset int) (int, error) {
	if offset < 4 {
		return 0, fmt.Errorf("darwinTun requires offset >= 4")
	}
	n, err := t.file.Read(buf[offset-4:])
	if err != nil {
		return 0, err
	}
	if n <= 4 {
		return 0, nil
	}
	// Check address family (AF_INET = 2). Ignore non-IPv4 packets (e.g., IPv6 RS/ND).
	af := binary.BigEndian.Uint32(buf[offset-4 : offset])
	if af != unix.AF_INET {
		return 0, nil
	}
	return n - 4, nil
}

// WritePacket writes buf[offset : offset+n] by prepending the 4-byte AF_INET header in-place.
func (t *darwinTun) WritePacket(buf []byte, offset int, n int) error {
	if offset < 4 {
		return fmt.Errorf("darwinTun requires offset >= 4")
	}
	if n == 0 {
		return nil
	}
	binary.BigEndian.PutUint32(buf[offset-4:offset], unix.AF_INET)
	_, err := t.file.Write(buf[offset-4 : offset+n])
	if err != nil {
		if errno, ok := err.(syscall.Errno); ok && (errno == syscall.EAGAIN || errno == syscall.ENOBUFS) {
			return nil
		}
	}
	return err
}

func (t *darwinTun) Close() error {
	return t.file.Close()
}
