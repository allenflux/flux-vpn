import Foundation

nonisolated enum ConnectionState: String, Codable, Sendable {
    case disconnected
    case connecting
    case connected
    case reconnecting
    case error

    var displayTitle: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "正在建立加密隧道..."
        case .connected: return "已加密保护"
        case .reconnecting: return "正在自动重连..."
        case .error: return "连接异常"
        }
    }

    var subtitle: String {
        switch self {
        case .disconnected: return "点击精灵球启动全局加密隧道"
        case .connecting: return "正在执行 X25519 双向认证握手"
        case .connected: return "全部外网流量已通过 VPS 加密转发"
        case .reconnecting: return "隧道保活中，防止本地流量泄露"
        case .error: return "请检查 VPS 状态或切换至 TLS 1.3 模式"
        }
    }

    var isActive: Bool {
        self == .connected || self == .connecting || self == .reconnecting
    }
}

nonisolated struct ExitIPInfo: Equatable, Sendable {
    let ip: String
    let location: String
    let isp: String
    let checkedAt: Date
}

nonisolated struct TunnelStatus: Codable, Equatable, Sendable {
    var state: String
    var daemonVersion: String
    var transport: String
    var cipher: String
    var serverIP: String
    var clientIP: String
    var tunName: String
    var mtu: Int
    var rttMs: Double
    var rxBytes: UInt64
    var txBytes: UInt64
    var rxBps: UInt64
    var txBps: UInt64
    var rxPackets: UInt64
    var txPackets: UInt64
    var connectedSince: Int64
    var rekeyCount: UInt64
    var reconnectCount: UInt64
    var lastError: String

    enum CodingKeys: String, CodingKey {
        case state
        case daemonVersion = "daemon_version"
        case transport
        case cipher
        case serverIP = "server_ip"
        case clientIP = "client_ip"
        case tunName = "tun_name"
        case mtu
        case rttMs = "rtt_ms"
        case rxBytes = "rx_bytes"
        case txBytes = "tx_bytes"
        case rxBps = "rx_bps"
        case txBps = "tx_bps"
        case rxPackets = "rx_packets"
        case txPackets = "tx_packets"
        case connectedSince = "connected_since"
        case rekeyCount = "rekey_count"
        case reconnectCount = "reconnect_count"
        case lastError = "last_error"
    }

    static var disconnected: TunnelStatus {
        TunnelStatus(
            state: ConnectionState.disconnected.rawValue,
            daemonVersion: "",
            transport: "",
            cipher: "",
            serverIP: "",
            clientIP: "",
            tunName: "",
            mtu: 0,
            rttMs: 0,
            rxBytes: 0,
            txBytes: 0,
            rxBps: 0,
            txBps: 0,
            rxPackets: 0,
            txPackets: 0,
            connectedSince: 0,
            rekeyCount: 0,
            reconnectCount: 0,
            lastError: ""
        )
    }

    var connectionState: ConnectionState {
        ConnectionState(rawValue: state) ?? .disconnected
    }
}

nonisolated struct SpeedSample: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let rxBps: Double
    let txBps: Double
}

nonisolated enum ByteFormatter {
    static func rate(_ bytesPerSec: UInt64) -> String {
        let v = Double(bytesPerSec)
        if v < 1024 {
            return String(format: "%.0f B/s", v)
        } else if v < 1024 * 1024 {
            return String(format: "%.1f KB/s", v / 1024)
        } else if v < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB/s", v / (1024 * 1024))
        } else {
            return String(format: "%.2f GB/s", v / (1024 * 1024 * 1024))
        }
    }

    static func total(_ bytes: UInt64) -> String {
        let v = Double(bytes)
        if v < 1024 {
            return "\(bytes) B"
        } else if v < 1024 * 1024 {
            return String(format: "%.1f KB", v / 1024)
        } else if v < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB", v / (1024 * 1024))
        } else {
            return String(format: "%.2f GB", v / (1024 * 1024 * 1024))
        }
    }

    static func duration(since unixSec: Int64) -> String {
        guard unixSec > 0 else { return "00:00:00" }
        let elapsed = max(0, Int(Date().timeIntervalSince1970) - Int(unixSec))
        let h = elapsed / 3600
        let m = (elapsed % 3600) / 60
        let s = elapsed % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
