//go:build linux

package tun

import (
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
	iffTun        = 0x0001
	iffNoPI       = 0x1000
	iffMultiQueue = 0x0100
)

type ifReq struct {
	Name  [unix.IFNAMSIZ]byte
	Flags uint16
	pad   [22]byte
}

type linuxTun struct {
	file *os.File
	fd   int
	name string
	mtu  int
}

func openSingleQueue(name string, flags uint16) (*linuxTun, error) {
	fd, err := unix.Open("/dev/net/tun", unix.O_RDWR|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil, fmt.Errorf("open /dev/net/tun: %w", err)
	}

	var req ifReq
	copy(req.Name[:], name)
	req.Flags = flags

	_, _, errno := unix.Syscall(unix.SYS_IOCTL, uintptr(fd), uintptr(unix.TUNSETIFF), uintptr(unsafe.Pointer(&req)))
	if errno != 0 {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ioctl TUNSETIFF: %w", errno)
	}

	actualName := strings.TrimRight(string(req.Name[:]), "\x00")
	// Set non-blocking so Go's netpoller (epoll) handles concurrent reads/writes efficiently.
	if err := unix.SetNonblock(fd, true); err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("set nonblock tun: %w", err)
	}
	f := os.NewFile(uintptr(fd), "/dev/net/tun")
	return &linuxTun{
		file: f,
		fd:   fd,
		name: actualName,
	}, nil
}

// OpenMultiQueue opens a Linux TUN device with up to `queues` parallel file descriptors
// using IFF_MULTI_QUEUE, falling back to single queue if unsupported.
func OpenMultiQueue(name, cidr string, mtu, queues int) ([]Device, error) {
	if queues < 1 {
		queues = 1
	}

	var devs []*linuxTun
	useMQ := queues > 1
	flags := uint16(iffTun | iffNoPI)
	if useMQ {
		flags |= iffMultiQueue
	}

	first, err := openSingleQueue(name, flags)
	if err != nil && useMQ {
		// Fallback to single queue
		useMQ = false
		queues = 1
		first, err = openSingleQueue(name, iffTun|iffNoPI)
	}
	if err != nil {
		return nil, err
	}
	first.mtu = mtu
	devs = append(devs, first)

	if useMQ {
		for i := 1; i < queues; i++ {
			d, err := openSingleQueue(first.name, iffTun|iffNoPI|iffMultiQueue)
			if err != nil {
				break
			}
			d.mtu = mtu
			devs = append(devs, d)
		}
	}

	if err := configureLinuxInterface(first.name, cidr, mtu); err != nil {
		for _, d := range devs {
			_ = d.Close()
		}
		return nil, err
	}

	out := make([]Device, len(devs))
	for i, d := range devs {
		out[i] = d
	}
	return out, nil
}

func configureLinuxInterface(name, cidr string, mtu int) error {
	cmds := [][]string{
		{"ip", "addr", "replace", cidr, "dev", name},
		{"ip", "link", "set", "dev", name, "mtu", strconv.Itoa(mtu), "txqueuelen", "10000", "up"},
	}
	for _, args := range cmds {
		cmd := exec.Command(args[0], args[1:]...)
		if out, err := cmd.CombinedOutput(); err != nil {
			return fmt.Errorf("%s failed: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
		}
	}
	return nil
}

func (t *linuxTun) Name() string { return t.name }
func (t *linuxTun) MTU() int     { return t.mtu }

func (t *linuxTun) ReadPacket(buf []byte, offset int) (int, error) {
	return t.file.Read(buf[offset:])
}

func (t *linuxTun) WritePacket(buf []byte, offset int, n int) error {
	_, err := t.file.Write(buf[offset : offset+n])
	if err != nil {
		if errno, ok := err.(syscall.Errno); ok && (errno == syscall.EAGAIN || errno == syscall.ENOBUFS) {
			return nil
		}
	}
	return err
}

func (t *linuxTun) Close() error {
	return t.file.Close()
}
