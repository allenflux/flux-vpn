package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"net"
	"os"
	"path/filepath"

	"github.com/allenflux/flux-vpn/core/pkg/proto"
	"github.com/allenflux/flux-vpn/core/pkg/transport"
)

type PeerConfig struct {
	Name      string `json:"name"`
	PublicKey string `json:"public_key"`
	IP        string `json:"ip"`
}

type ServerConfig struct {
	UDPListen    string       `json:"udp_listen"`
	TLSListen    string       `json:"tls_listen"`
	HealthListen string       `json:"health_listen"`
	TunName      string       `json:"tun_name"`
	ServerCIDR   string       `json:"server_cidr"`
	MTU          int          `json:"mtu"`
	PrivateKey   string       `json:"private_key"`
	PublicKey    string       `json:"public_key"`
	PSK          string       `json:"psk"`
	TLSCertPath  string       `json:"tls_cert_path"`
	TLSKeyPath   string       `json:"tls_key_path"`
	TLSSPKIPin   string       `json:"tls_spki_pin"`
	Peers        []PeerConfig `json:"peers"`
}

type ClientProfile struct {
	Name          string   `json:"name"`
	ServerHost    string   `json:"server_host"`
	UDPPort       int      `json:"udp_port"`
	TLSPort       int      `json:"tls_port"`
	ServerPubKey  string   `json:"server_public_key"`
	ClientPrivKey string   `json:"client_private_key"`
	ClientPubKey  string   `json:"client_public_key"`
	PSK           string   `json:"psk"`
	TLSSPKIPin    string   `json:"tls_spki_pin"`
	TLSServerName string   `json:"tls_server_name"`
	TransportMode string   `json:"transport_mode"` // "auto", "udp", "tls"
	Cipher        string   `json:"cipher"`         // "aes256gcm" or "chacha20"
	MTU           int      `json:"mtu"`
	DNSServers    []string `json:"dns_servers"`
}

func main() {
	outDir := flag.String("out", "./generated", "Output directory for server config, TLS certs, and client profile")
	serverHost := flag.String("host", "", "Public VPS IP or domain")
	udpPort := flag.Int("udp-port", 4433, "UDP listen port")
	tlsPort := flag.Int("tls-port", 4433, "TLS 1.3 TCP listen port")
	clientName := flag.String("client-name", "macbook-primary", "Default client peer name")
	cipher := flag.String("cipher", "aes256gcm", "Default cipher: aes256gcm or chacha20")
	flag.Parse()

	if *serverHost == "" {
		fmt.Fprintln(os.Stderr, "error: -host is required (e.g. -host 203.0.113.10)")
		os.Exit(1)
	}

	if err := os.MkdirAll(*outDir, 0700); err != nil {
		fatal(err)
	}

	srvPriv, srvPub, err := proto.GenerateX25519Keypair()
	if err != nil {
		fatal(err)
	}
	cliPriv, cliPub, err := proto.GenerateX25519Keypair()
	if err != nil {
		fatal(err)
	}
	psk, err := proto.GeneratePSK()
	if err != nil {
		fatal(err)
	}

	var ips []net.IP
	if parsed := net.ParseIP(*serverHost); parsed != nil {
		ips = append(ips, parsed)
	}
	tlsCN := "edge.fluxvpn.internal"
	certPEM, keyPEM, spkiPin, err := transport.GenerateSelfSignedTLSCert(tlsCN, ips)
	if err != nil {
		fatal(err)
	}

	certPath := filepath.Join(*outDir, "tls.crt")
	keyPath := filepath.Join(*outDir, "tls.key")
	if err := os.WriteFile(certPath, certPEM, 0644); err != nil {
		fatal(err)
	}
	if err := os.WriteFile(keyPath, keyPEM, 0600); err != nil {
		fatal(err)
	}

	srvCfg := ServerConfig{
		UDPListen:    fmt.Sprintf("0.0.0.0:%d", *udpPort),
		TLSListen:    fmt.Sprintf("0.0.0.0:%d", *tlsPort),
		HealthListen: "127.0.0.1:9900",
		TunName:      "flux0",
		ServerCIDR:   "10.99.0.1/24",
		MTU:          proto.DefaultMTU,
		PrivateKey:   proto.EncodeKey(srvPriv),
		PublicKey:    proto.EncodeKey(srvPub),
		PSK:          proto.EncodeKey(psk),
		TLSCertPath:  "/etc/fluxvpn/tls.crt",
		TLSKeyPath:   "/etc/fluxvpn/tls.key",
		TLSSPKIPin:   spkiPin,
		Peers: []PeerConfig{
			{
				Name:      *clientName,
				PublicKey: proto.EncodeKey(cliPub),
				IP:        "10.99.0.2",
			},
		},
	}

	cliProfile := ClientProfile{
		Name:          "My VPS (" + *serverHost + ")",
		ServerHost:    *serverHost,
		UDPPort:       *udpPort,
		TLSPort:       *tlsPort,
		ServerPubKey:  proto.EncodeKey(srvPub),
		ClientPrivKey: proto.EncodeKey(cliPriv),
		ClientPubKey:  proto.EncodeKey(cliPub),
		PSK:           proto.EncodeKey(psk),
		TLSSPKIPin:    spkiPin,
		TLSServerName: tlsCN,
		TransportMode: "auto",
		Cipher:        *cipher,
		MTU:           proto.DefaultMTU,
		DNSServers:    []string{"1.1.1.1", "8.8.8.8"},
	}

	srvJSON, _ := json.MarshalIndent(srvCfg, "", "  ")
	cliJSON, _ := json.MarshalIndent(cliProfile, "", "  ")

	if err := os.WriteFile(filepath.Join(*outDir, "server-config.json"), srvJSON, 0600); err != nil {
		fatal(err)
	}
	if err := os.WriteFile(filepath.Join(*outDir, "client-profile.json"), cliJSON, 0600); err != nil {
		fatal(err)
	}

	fmt.Printf("Generated FluxVPN credentials in %s\n", *outDir)
	fmt.Printf("  Server Public Key : %s\n", srvCfg.PublicKey)
	fmt.Printf("  Client Public Key : %s (IP: 10.99.0.2)\n", cliProfile.ClientPubKey)
	fmt.Printf("  TLS SPKI Pin      : %s\n", spkiPin)
}

func fatal(err error) {
	fmt.Fprintf(os.Stderr, "flux-keygen error: %v\n", err)
	os.Exit(1)
}
