package proto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"

	"golang.org/x/crypto/chacha20poly1305"
	"golang.org/x/crypto/hkdf"
)

const (
	KeySize   = 32
	NonceSize = 12
	TagSize   = 16

	CipherChaCha20Poly1305 uint8 = 1
	CipherAES256GCM        uint8 = 2
)

var (
	ErrInvalidKeySize   = errors.New("invalid key size (expected 32 bytes)")
	ErrUnsupportedCipher = errors.New("unsupported cipher suite")
)

// GenerateX25519Keypair generates a fresh X25519 private and public key.
func GenerateX25519Keypair() (priv [KeySize]byte, pub [KeySize]byte, err error) {
	k, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return priv, pub, err
	}
	copy(priv[:], k.Bytes())
	copy(pub[:], k.PublicKey().Bytes())
	return priv, pub, nil
}

// PublicFromPrivate derives the X25519 public key from a 32-byte private key.
func PublicFromPrivate(priv [KeySize]byte) ([KeySize]byte, error) {
	var pub [KeySize]byte
	k, err := ecdh.X25519().NewPrivateKey(priv[:])
	if err != nil {
		return pub, err
	}
	copy(pub[:], k.PublicKey().Bytes())
	return pub, nil
}

// GeneratePSK generates a cryptographically secure 32-byte pre-shared key.
func GeneratePSK() ([KeySize]byte, error) {
	var psk [KeySize]byte
	if _, err := io.ReadFull(rand.Reader, psk[:]); err != nil {
		return psk, err
	}
	return psk, nil
}

// EncodeKey encodes a 32-byte key as standard base64.
func EncodeKey(k [KeySize]byte) string {
	return base64.StdEncoding.EncodeToString(k[:])
}

// DecodeKey decodes a standard base64 32-byte key.
func DecodeKey(s string) ([KeySize]byte, error) {
	var k [KeySize]byte
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return k, err
	}
	if len(b) != KeySize {
		return k, ErrInvalidKeySize
	}
	copy(k[:], b)
	return k, nil
}

// X25519DH performs scalar multiplication between a 32-byte private key and 32-byte public key.
func X25519DH(priv, pub [KeySize]byte) ([]byte, error) {
	privKey, err := ecdh.X25519().NewPrivateKey(priv[:])
	if err != nil {
		return nil, fmt.Errorf("invalid private key: %w", err)
	}
	pubKey, err := ecdh.X25519().NewPublicKey(pub[:])
	if err != nil {
		return nil, fmt.Errorf("invalid public key: %w", err)
	}
	return privKey.ECDH(pubKey)
}

// NewAEAD constructs a cipher.AEAD instance for the selected cipher suite.
func NewAEAD(cipherID uint8, key []byte) (cipher.AEAD, error) {
	if len(key) != KeySize {
		return nil, ErrInvalidKeySize
	}
	switch cipherID {
	case CipherChaCha20Poly1305:
		return chacha20poly1305.New(key)
	case CipherAES256GCM:
		block, err := aes.NewCipher(key)
		if err != nil {
			return nil, err
		}
		return cipher.NewGCM(block)
	default:
		return nil, fmt.Errorf("%w: %d", ErrUnsupportedCipher, cipherID)
	}
}

// CipherName returns a human-readable name for a cipher ID.
func CipherName(cipherID uint8) string {
	switch cipherID {
	case CipherChaCha20Poly1305:
		return "chacha20-poly1305"
	case CipherAES256GCM:
		return "aes-256-gcm"
	default:
		return "unknown"
	}
}

// ParseCipherName parses a cipher name string into its wire ID.
func ParseCipherName(name string) uint8 {
	switch name {
	case "aes256gcm", "aes-256-gcm", "aes":
		return CipherAES256GCM
	default:
		return CipherChaCha20Poly1305
	}
}

// DeriveInitKey derives the AEAD key protecting the HandshakeInit encrypted payload.
func DeriveInitKey(psk [KeySize]byte, dhSE []byte, clientEphPub, serverStaticPub [KeySize]byte) ([]byte, error) {
	ikm := make([]byte, 0, len(dhSE)+2*KeySize)
	ikm = append(ikm, dhSE...)
	ikm = append(ikm, clientEphPub[:]...)
	ikm = append(ikm, serverStaticPub[:]...)

	r := hkdf.New(sha256.New, ikm, psk[:], []byte("fluxvpn-v1-handshake-init"))
	key := make([]byte, KeySize)
	if _, err := io.ReadFull(r, key); err != nil {
		return nil, err
	}
	return key, nil
}

// SessionKeys holds directional AEAD keys and handshake response key.
type SessionKeys struct {
	ClientToServer [KeySize]byte
	ServerToClient [KeySize]byte
	RespKey        [KeySize]byte
}

// DeriveSessionKeys derives directional transport keys and handshake response key
// using all four Noise-IK DH values (ee, es, se, ss), transcript public keys,
// and PSK as HKDF salt for forward secrecy, mutual auth, and KCI resistance.
func DeriveSessionKeys(
	psk [KeySize]byte,
	ee, es, se, ss []byte,
	clientEphPub, serverEphPub, clientStaticPub, serverStaticPub [KeySize]byte,
	sessionID uint32,
	keyID uint8,
) (SessionKeys, error) {
	var out SessionKeys
	ikm := make([]byte, 0, len(ee)+len(es)+len(se)+len(ss)+4*KeySize)
	ikm = append(ikm, ee...)
	ikm = append(ikm, es...)
	ikm = append(ikm, se...)
	ikm = append(ikm, ss...)
	ikm = append(ikm, clientEphPub[:]...)
	ikm = append(ikm, serverEphPub[:]...)
	ikm = append(ikm, clientStaticPub[:]...)
	ikm = append(ikm, serverStaticPub[:]...)

	var info [32]byte
	copy(info[:22], "fluxvpn-v1-sessionkey:")
	binary.BigEndian.PutUint32(info[22:26], sessionID)
	info[26] = keyID

	r := hkdf.New(sha256.New, ikm, psk[:], info[:27])
	if _, err := io.ReadFull(r, out.ClientToServer[:]); err != nil {
		return out, err
	}
	if _, err := io.ReadFull(r, out.ServerToClient[:]); err != nil {
		return out, err
	}
	if _, err := io.ReadFull(r, out.RespKey[:]); err != nil {
		return out, err
	}
	return out, nil
}

// PutNonce writes a 12-byte AEAD nonce from a 4-byte session prefix and 8-byte counter.
// Using sessionID in the first 4 bytes and strictly monotonic counter in the last 8 bytes
// guarantees uniqueness across sessions and packets.
func PutNonce(dst *[NonceSize]byte, sessionID uint32, counter uint64) {
	binary.BigEndian.PutUint32(dst[0:4], sessionID)
	binary.BigEndian.PutUint64(dst[4:12], counter)
}
