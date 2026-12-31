package transport

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/hex"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"strings"
	"time"
)

const MaxTLSFrameSize = 4096

var (
	ErrSPKIPinMismatch = errors.New("TLS server SPKI pin verification failed")
	ErrFrameTooLarge   = errors.New("TLS frame exceeds maximum allowed size")
)

// GenerateSelfSignedTLSCert generates an Ed25519 self-signed certificate for TLS 1.3
// and returns its PEM-encoded cert, private key, and hex-encoded SHA-256 SPKI pin.
func GenerateSelfSignedTLSCert(commonName string, ips []net.IP) (certPEM, keyPEM []byte, spkiPin string, err error) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, nil, "", err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return nil, nil, "", err
	}

	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName:   commonName,
			Organization: []string{"FluxVPN Edge"},
		},
		NotBefore:             time.Now().Add(-1 * time.Hour),
		NotAfter:              time.Now().AddDate(10, 0, 0),
		KeyUsage:              x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		DNSNames:              []string{commonName},
		IPAddresses:           ips,
	}

	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, pub, priv)
	if err != nil {
		return nil, nil, "", err
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		return nil, nil, "", err
	}
	pinSum := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
	spkiPin = hex.EncodeToString(pinSum[:])

	pkcs8Key, err := x509.MarshalPKCS8PrivateKey(priv)
	if err != nil {
		return nil, nil, "", err
	}
	certPEM = pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyPEM = pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: pkcs8Key})
	return certPEM, keyPEM, spkiPin, nil
}

// ComputeSPKIPin computes the hex SHA-256 SPKI pin of an X.509 certificate PEM.
func ComputeSPKIPin(certPEM []byte) (string, error) {
	blk, _ := pem.Decode(certPEM)
	if blk == nil {
		return "", errors.New("invalid PEM certificate")
	}
	cert, err := x509.ParseCertificate(blk.Bytes)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
	return hex.EncodeToString(sum[:]), nil
}

// ServerTLSConfig returns a hardened TLS 1.3 server configuration.
func ServerTLSConfig(cert tls.Certificate) *tls.Config {
	return &tls.Config{
		Certificates: []tls.Certificate{cert},
		MinVersion:   tls.VersionTLS13,
		NextProtos:   []string{"h2", "http/1.1"},
	}
}

// ClientTLSConfig returns a TLS 1.3 client configuration enforcing exact SHA-256 SPKI pinning.
func ClientTLSConfig(serverName, expectedSPKIPin string) (*tls.Config, error) {
	pinBytes, err := hex.DecodeString(strings.TrimSpace(strings.ToLower(expectedSPKIPin)))
	if err != nil || len(pinBytes) != sha256.Size {
		return nil, fmt.Errorf("invalid SPKI SHA-256 pin")
	}
	if serverName == "" {
		serverName = "edge.fluxvpn.internal"
	}
	return &tls.Config{
		MinVersion:         tls.VersionTLS13,
		ServerName:         serverName,
		NextProtos:         []string{"h2", "http/1.1"},
		InsecureSkipVerify: true, // Strictly verified below via cryptographic SHA-256 SPKI pin
		VerifyPeerCertificate: func(rawCerts [][]byte, _ [][]*x509.Certificate) error {
			if len(rawCerts) == 0 {
				return ErrSPKIPinMismatch
			}
			cert, err := x509.ParseCertificate(rawCerts[0])
			if err != nil {
				return err
			}
			got := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
			if subtle.ConstantTimeCompare(got[:], pinBytes) != 1 {
				return ErrSPKIPinMismatch
			}
			return nil
		},
	}, nil
}

// TuneTCPConn configures TCP_NODELAY, keepalive, and large socket buffers for low-latency tunneling.
func TuneTCPConn(c net.Conn, bufBytes int) {
	tc, ok := c.(*net.TCPConn)
	if !ok {
		return
	}
	_ = tc.SetNoDelay(true)
	_ = tc.SetKeepAlive(true)
	_ = tc.SetKeepAlivePeriod(15 * time.Second)
	for _, sz := range []int{bufBytes, 2 << 20, 1 << 20, 512 << 10} {
		if sz <= 0 || sz > bufBytes {
			continue
		}
		if err := tc.SetReadBuffer(sz); err == nil {
			break
		}
	}
	for _, sz := range []int{bufBytes, 2 << 20, 1 << 20, 512 << 10} {
		if sz <= 0 || sz > bufBytes {
			continue
		}
		if err := tc.SetWriteBuffer(sz); err == nil {
			break
		}
	}
}

// WriteFrameInPlace writes a 2-byte big-endian length prefix at buf[offset-2:offset]
// and sends buf[offset-2 : offset+n] in a single Write call (zero copy, zero alloc).
func WriteFrameInPlace(w io.Writer, buf []byte, offset, n int) error {
	if offset < 2 {
		return errors.New("WriteFrameInPlace requires offset >= 2")
	}
	if n <= 0 || n > MaxTLSFrameSize {
		return ErrFrameTooLarge
	}
	binary.BigEndian.PutUint16(buf[offset-2:offset], uint16(n))
	_, err := w.Write(buf[offset-2 : offset+n])
	return err
}

// WriteFrame writes a length-prefixed frame from an arbitrary slice (used for control/handshake frames).
func WriteFrame(w io.Writer, payload []byte) error {
	if len(payload) == 0 || len(payload) > MaxTLSFrameSize {
		return ErrFrameTooLarge
	}
	frame := make([]byte, 2+len(payload))
	binary.BigEndian.PutUint16(frame[0:2], uint16(len(payload)))
	copy(frame[2:], payload)
	_, err := w.Write(frame)
	return err
}

// ReadFrame reads a length-prefixed frame into buf[offset:].
func ReadFrame(r io.Reader, buf []byte, offset int) (int, error) {
	var hdr [2]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return 0, err
	}
	n := int(binary.BigEndian.Uint16(hdr[:]))
	if n == 0 || n > MaxTLSFrameSize || offset+n > len(buf) {
		return 0, ErrFrameTooLarge
	}
	if _, err := io.ReadFull(r, buf[offset:offset+n]); err != nil {
		return 0, err
	}
	return n, nil
}
