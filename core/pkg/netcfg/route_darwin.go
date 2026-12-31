//go:build darwin

package netcfg

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"strings"
)

const RecoveryStatePath = "/var/run/flux-vpnd-recovery.json"

type ServiceNetState struct {
	Service    string   `json:"service"`
	DNSServers []string `json:"dns_servers"` // empty means "Empty" (DHCP default)
	IPv6Mode   string   `json:"ipv6_mode"`   // "Automatic", "LinkLocal", "Off", "Manual", etc.
}

type DarwinRecoveryState struct {
	ServerIP    string            `json:"server_ip"`
	OrigGateway string            `json:"orig_gateway"`
	OrigIface   string            `json:"orig_iface"`
	TunName     string            `json:"tun_name"`
	LANRoutes   []string          `json:"lan_routes"`
	Services    []ServiceNetState `json:"services"`
}

// GetDefaultGateway returns the current physical default gateway IP and interface on macOS.
func GetDefaultGateway() (gateway, iface string, err error) {
	out, err := exec.Command("/sbin/route", "-n", "get", "default").CombinedOutput()
	if err != nil {
		return "", "", fmt.Errorf("route get default: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "gateway:") {
			gateway = strings.TrimSpace(strings.TrimPrefix(line, "gateway:"))
		} else if strings.HasPrefix(line, "interface:") {
			iface = strings.TrimSpace(strings.TrimPrefix(line, "interface:"))
		}
	}
	if gateway == "" || iface == "" {
		return "", "", fmt.Errorf("no default gateway found")
	}
	return gateway, iface, nil
}

// listActiveNetworkServices returns enabled macOS networksetup services bound to active physical devices.
func listActiveNetworkServices(activeIface string) []string {
	out, err := exec.Command("/usr/sbin/networksetup", "-listnetworkserviceorder").CombinedOutput()
	if err != nil {
		return nil
	}
	var services []string
	var matchedPrimary string
	var currentService string
	for _, rawLine := range strings.Split(string(out), "\n") {
		line := strings.TrimSpace(rawLine)
		if strings.HasPrefix(line, "(") && strings.Contains(line, ")") {
			// e.g. "(2) Wi-Fi" or "(*) Disabled Service"
			idx := strings.Index(line, ")")
			prefix := line[1:idx]
			if prefix == "*" {
				currentService = ""
				continue
			}
			currentService = strings.TrimSpace(line[idx+1:])
		} else if currentService != "" && strings.Contains(line, "Device:") {
			// e.g. "(Hardware Port: Wi-Fi, Device: en0)"
			devIdx := strings.Index(line, "Device:")
			dev := strings.TrimSuffix(strings.TrimSpace(line[devIdx+len("Device:"):]), ")")
			if dev == activeIface {
				matchedPrimary = currentService
			}
			if strings.HasPrefix(dev, "en") {
				services = append(services, currentService)
			}
			currentService = ""
		}
	}
	if matchedPrimary != "" {
		return []string{matchedPrimary}
	}
	return services
}

func captureServiceState(service string) ServiceNetState {
	st := ServiceNetState{Service: service}
	if out, err := exec.Command("/usr/sbin/networksetup", "-getdnsservers", service).CombinedOutput(); err == nil {
		txt := strings.TrimSpace(string(out))
		if !strings.Contains(txt, "There aren't any DNS Servers") {
			for _, line := range strings.Split(txt, "\n") {
				s := strings.TrimSpace(line)
				if s != "" {
					st.DNSServers = append(st.DNSServers, s)
				}
			}
		}
	}
	if out, err := exec.Command("/usr/sbin/networksetup", "-getinfo", service).CombinedOutput(); err == nil {
		for _, line := range strings.Split(string(out), "\n") {
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "IPv6:") {
				st.IPv6Mode = strings.TrimSpace(strings.TrimPrefix(line, "IPv6:"))
			}
		}
	}
	return st
}

// RecoverIfDirty restores routes/DNS/IPv6 if a previous daemon exited uncleanly.
func RecoverIfDirty() error {
	data, err := os.ReadFile(RecoveryStatePath)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	var st DarwinRecoveryState
	if err := json.Unmarshal(data, &st); err != nil {
		_ = os.Remove(RecoveryStatePath)
		return nil
	}
	RestoreSystemNetwork(&st)
	return nil
}

// ApplyGlobalVPN configures full-tunnel routing (0/1 + 128/1), VPS & LAN bypass routes,
// clean tunnel DNS, and IPv6 leak guard. Returns saved state for clean teardown.
func ApplyGlobalVPN(serverIP, tunName string, dnsServers []string) (*DarwinRecoveryState, error) {
	gw, iface, err := GetDefaultGateway()
	if err != nil {
		return nil, err
	}
	if strings.HasPrefix(iface, "utun") {
		return nil, fmt.Errorf("default route already points to %s; cannot determine physical gateway", iface)
	}

	services := listActiveNetworkServices(iface)
	st := &DarwinRecoveryState{
		ServerIP:    serverIP,
		OrigGateway: gw,
		OrigIface:   iface,
		TunName:     tunName,
		LANRoutes:   []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"},
	}
	for _, svc := range services {
		st.Services = append(st.Services, captureServiceState(svc))
	}

	// Persist recovery state BEFORE altering routes/DNS!
	if b, err := json.MarshalIndent(st, "", "  "); err == nil {
		_ = os.WriteFile(RecoveryStatePath, b, 0600)
	}

	// 1. Add explicit bypass route for VPN server IP via original physical gateway
	_ = exec.Command("/sbin/route", "-n", "delete", "-host", serverIP).Run()
	if out, err := exec.Command("/sbin/route", "-n", "add", "-host", serverIP, gw).CombinedOutput(); err != nil {
		RestoreSystemNetwork(st)
		return nil, fmt.Errorf("add VPS bypass route: %w (%s)", err, strings.TrimSpace(string(out)))
	}

	// 2. Add LAN bypass routes via original physical gateway (note: utun /24 route beats 10.0.0.0/8)
	for _, cidr := range st.LANRoutes {
		_ = exec.Command("/sbin/route", "-n", "delete", "-net", cidr).Run()
		_ = exec.Command("/sbin/route", "-n", "add", "-net", cidr, gw).Run()
	}

	// 3. Route all internet traffic through utun using 0.0.0.0/1 + 128.0.0.0/1
	//    (preserves physical default route underneath!)
	_ = exec.Command("/sbin/route", "-n", "delete", "-net", "0.0.0.0/1").Run()
	_ = exec.Command("/sbin/route", "-n", "delete", "-net", "128.0.0.0/1").Run()
	if out, err := exec.Command("/sbin/route", "-n", "add", "-net", "0.0.0.0/1", "-interface", tunName).CombinedOutput(); err != nil {
		RestoreSystemNetwork(st)
		return nil, fmt.Errorf("add 0/1 route: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	if out, err := exec.Command("/sbin/route", "-n", "add", "-net", "128.0.0.0/1", "-interface", tunName).CombinedOutput(); err != nil {
		RestoreSystemNetwork(st)
		return nil, fmt.Errorf("add 128/1 route: %w (%s)", err, strings.TrimSpace(string(out)))
	}

	// 4. Configure tunnel DNS and IPv6 leak guard on active physical service(s)
	if len(dnsServers) == 0 {
		dnsServers = []string{"1.1.1.1", "8.8.8.8"}
	}
	for _, svc := range st.Services {
		args := append([]string{"-setdnsservers", svc.Service}, dnsServers...)
		_ = exec.Command("/usr/sbin/networksetup", args...).Run()
		if svc.IPv6Mode == "Automatic" {
			_ = exec.Command("/usr/sbin/networksetup", "-setv6linklocal", svc.Service).Run()
		}
	}
	flushDarwinDNS()

	return st, nil
}

// RefreshBypassRoute updates the VPS host route if the user's physical default gateway changed (Wi-Fi roaming).
func RefreshBypassRoute(st *DarwinRecoveryState) bool {
	if st == nil {
		return false
	}
	gw, iface, err := GetDefaultGateway()
	if err != nil || strings.HasPrefix(iface, "utun") {
		return false
	}
	if gw == st.OrigGateway && iface == st.OrigIface {
		return false
	}
	st.OrigGateway = gw
	st.OrigIface = iface
	_ = exec.Command("/sbin/route", "-n", "delete", "-host", st.ServerIP).Run()
	_ = exec.Command("/sbin/route", "-n", "add", "-host", st.ServerIP, gw).Run()
	for _, cidr := range st.LANRoutes {
		_ = exec.Command("/sbin/route", "-n", "delete", "-net", cidr).Run()
		_ = exec.Command("/sbin/route", "-n", "add", "-net", cidr, gw).Run()
	}
	if b, err := json.MarshalIndent(st, "", "  "); err == nil {
		_ = os.WriteFile(RecoveryStatePath, b, 0600)
	}
	return true
}

// RestoreSystemNetwork cleanly undoes all VPN routes, DNS, and IPv6 overrides.
func RestoreSystemNetwork(st *DarwinRecoveryState) {
	if st == nil {
		return
	}
	_ = exec.Command("/sbin/route", "-n", "delete", "-net", "0.0.0.0/1").Run()
	_ = exec.Command("/sbin/route", "-n", "delete", "-net", "128.0.0.0/1").Run()
	if st.ServerIP != "" {
		_ = exec.Command("/sbin/route", "-n", "delete", "-host", st.ServerIP).Run()
	}
	for _, cidr := range st.LANRoutes {
		_ = exec.Command("/sbin/route", "-n", "delete", "-net", cidr).Run()
	}
	for _, svc := range st.Services {
		if len(svc.DNSServers) == 0 {
			_ = exec.Command("/usr/sbin/networksetup", "-setdnsservers", svc.Service, "Empty").Run()
		} else {
			args := append([]string{"-setdnsservers", svc.Service}, svc.DNSServers...)
			_ = exec.Command("/usr/sbin/networksetup", args...).Run()
		}
		if svc.IPv6Mode == "Automatic" {
			_ = exec.Command("/usr/sbin/networksetup", "-setv6automatic", svc.Service).Run()
		}
	}
	flushDarwinDNS()
	_ = os.Remove(RecoveryStatePath)
}

func flushDarwinDNS() {
	_ = exec.Command("/usr/bin/dscacheutil", "-flushcache").Run()
	_ = exec.Command("/usr/bin/killall", "-HUP", "mDNSResponder").Run()
}
