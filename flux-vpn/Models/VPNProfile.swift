import Foundation

nonisolated enum TransportMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case udp = "udp"
    case tls = "tls"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "智能自动（UDP 优先 + TLS 1.3 回退）"
        case .udp: return "仅 UDP 通道（极致低延迟）"
        case .tls: return "仅 TLS 1.3 TCP（强穿透防封锁）"
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return "智能自动"
        case .udp: return "UDP"
        case .tls: return "TLS 1.3"
        }
    }
}

nonisolated enum CipherSuite: String, Codable, CaseIterable, Identifiable, Sendable {
    case aes256gcm = "aes256gcm"
    case chacha20 = "chacha20"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .aes256gcm: return "AES-256-GCM（硬件加速，推荐）"
        case .chacha20: return "ChaCha20-Poly1305（RFC 8439）"
        }
    }

    var shortLabel: String {
        switch self {
        case .aes256gcm: return "AES-256-GCM"
        case .chacha20: return "ChaCha20"
        }
    }
}

nonisolated struct VPNProfile: Codable, Equatable, Sendable {
    var name: String
    var serverHost: String
    var udpPort: Int
    var tlsPort: Int
    var serverPubKey: String
    var clientPrivKey: String
    var clientPubKey: String?
    var psk: String
    var tlsSPKIPin: String
    var tlsServerName: String
    var transportMode: String
    var cipher: String
    var mtu: Int
    var dnsServers: [String]

    enum CodingKeys: String, CodingKey {
        case name
        case serverHost = "server_host"
        case udpPort = "udp_port"
        case tlsPort = "tls_port"
        case serverPubKey = "server_public_key"
        case clientPrivKey = "client_private_key"
        case clientPubKey = "client_public_key"
        case psk
        case tlsSPKIPin = "tls_spki_pin"
        case tlsServerName = "tls_server_name"
        case transportMode = "transport_mode"
        case cipher
        case mtu
        case dnsServers = "dns_servers"
    }

    static var empty: VPNProfile {
        VPNProfile(
            name: "我的 VPS 节点",
            serverHost: "",
            udpPort: 4433,
            tlsPort: 4433,
            serverPubKey: "",
            clientPrivKey: "",
            clientPubKey: nil,
            psk: "",
            tlsSPKIPin: "",
            tlsServerName: "edge.fluxvpn.internal",
            transportMode: TransportMode.auto.rawValue,
            cipher: CipherSuite.aes256gcm.rawValue,
            mtu: 1380,
            dnsServers: ["1.1.1.1", "8.8.8.8"]
        )
    }

    var isConfigured: Bool {
        !serverHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !serverPubKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !clientPrivKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !psk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var resolvedTransportMode: TransportMode {
        TransportMode(rawValue: transportMode) ?? .auto
    }

    var resolvedCipher: CipherSuite {
        CipherSuite(rawValue: cipher) ?? .aes256gcm
    }
}
