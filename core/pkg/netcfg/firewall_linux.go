//go:build linux

package netcfg

import (
	"fmt"
	"os/exec"
	"strings"
)

// LinuxFirewall manages dedicated iptables chains for FluxVPN without disturbing Docker's chains.
type LinuxFirewall struct {
	TunName    string
	OutIf      string
	SubnetCIDR string
}

// DetectDefaultInterface discovers the primary outbound interface (e.g. eth0).
func DetectDefaultInterface() (string, error) {
	out, err := exec.Command("ip", "-4", "route", "show", "default").CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("ip route show default: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	fields := strings.Fields(string(out))
	for i := 0; i < len(fields)-1; i++ {
		if fields[i] == "dev" {
			return fields[i+1], nil
		}
	}
	return "", fmt.Errorf("could not parse default interface from: %s", strings.TrimSpace(string(out)))
}

// Setup installs idempotent FORWARD, NAT MASQUERADE, and TCP MSS clamping rules.
func (f *LinuxFirewall) Setup() error {
	// Remove any stale rules first so restarts never duplicate rules.
	f.Cleanup()

	rules := [][]string{
		// Enable IPv4 forwarding (best effort; host usually has it enabled)
		{"sysctl", "-w", "net.ipv4.ip_forward=1"},

		// Create dedicated chains
		{"iptables", "-N", "FLUXVPN_FWD"},
		{"iptables", "-A", "FLUXVPN_FWD", "-i", f.TunName, "-o", f.OutIf, "-j", "ACCEPT"},
		{"iptables", "-A", "FLUXVPN_FWD", "-i", f.OutIf, "-o", f.TunName, "-m", "conntrack", "--ctstate", "RELATED,ESTABLISHED", "-j", "ACCEPT"},
		// Insert at top of FORWARD so Docker's -P FORWARD DROP never blocks VPN forwarding
		{"iptables", "-I", "FORWARD", "1", "-j", "FLUXVPN_FWD"},

		// NAT MASQUERADE for VPN subnet going out physical interface
		{"iptables", "-t", "nat", "-N", "FLUXVPN_NAT"},
		{"iptables", "-t", "nat", "-A", "FLUXVPN_NAT", "-s", f.SubnetCIDR, "-o", f.OutIf, "-j", "MASQUERADE"},
		{"iptables", "-t", "nat", "-I", "POSTROUTING", "1", "-j", "FLUXVPN_NAT"},

		// TCP MSS clamping on both directions of TUN to prevent PMTU blackholes
		{"iptables", "-t", "mangle", "-N", "FLUXVPN_MANGLE"},
		{"iptables", "-t", "mangle", "-A", "FLUXVPN_MANGLE", "-o", f.TunName, "-p", "tcp", "--tcp-flags", "SYN,RST", "SYN", "-j", "TCPMSS", "--clamp-mss-to-pmtu"},
		{"iptables", "-t", "mangle", "-A", "FLUXVPN_MANGLE", "-i", f.TunName, "-p", "tcp", "--tcp-flags", "SYN,RST", "SYN", "-j", "TCPMSS", "--clamp-mss-to-pmtu"},
		{"iptables", "-t", "mangle", "-I", "FORWARD", "1", "-j", "FLUXVPN_MANGLE"},
	}

	for _, args := range rules {
		cmd := exec.Command(args[0], args[1:]...)
		if out, err := cmd.CombinedOutput(); err != nil {
			// sysctl might fail in read-only /proc/sys containers if host already set ip_forward=1
			if args[0] == "sysctl" {
				continue
			}
			f.Cleanup()
			return fmt.Errorf("%s failed: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
		}
	}
	return nil
}

// Cleanup cleanly removes all FluxVPN iptables hooks and chains.
func (f *LinuxFirewall) Cleanup() {
	cleanups := [][]string{
		{"iptables", "-D", "FORWARD", "-j", "FLUXVPN_FWD"},
		{"iptables", "-F", "FLUXVPN_FWD"},
		{"iptables", "-X", "FLUXVPN_FWD"},

		{"iptables", "-t", "nat", "-D", "POSTROUTING", "-j", "FLUXVPN_NAT"},
		{"iptables", "-t", "nat", "-F", "FLUXVPN_NAT"},
		{"iptables", "-t", "nat", "-X", "FLUXVPN_NAT"},

		{"iptables", "-t", "mangle", "-D", "FORWARD", "-j", "FLUXVPN_MANGLE"},
		{"iptables", "-t", "mangle", "-F", "FLUXVPN_MANGLE"},
		{"iptables", "-t", "mangle", "-X", "FLUXVPN_MANGLE"},
	}
	for _, args := range cleanups {
		_ = exec.Command(args[0], args[1:]...).Run()
	}
}
