import Darwin
import Foundation

nonisolated struct IPCRequest: Codable, Sendable {
    let action: String
    let profile: VPNProfile?
}

nonisolated struct IPCResponse: Codable, Sendable {
    let ok: Bool
    let error: String?
    let status: TunnelStatus?
    let logs: [String]?
}

nonisolated enum DaemonClientError: LocalizedError, Sendable {
    case daemonUnavailable
    case socketFailed(String)
    case daemonReturnedError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .daemonUnavailable:
            return "FluxVPN tunnel service is not running. Install or start the local tunnel service first."
        case .socketFailed(let msg):
            return "IPC communication failed: \(msg)"
        case .daemonReturnedError(let msg):
            return msg
        case .invalidResponse:
            return "Received malformed response from tunnel daemon."
        }
    }
}

nonisolated struct DaemonClient: Sendable {
    static let socketPath = "/var/run/flux-vpnd.sock"
    static let expectedVersion = "1.0.0"

    func ping() async throws -> TunnelStatus {
        let resp = try await send(IPCRequest(action: "ping", profile: nil))
        guard let st = resp.status else { throw DaemonClientError.invalidResponse }
        return st
    }

    func status() async throws -> TunnelStatus {
        let resp = try await send(IPCRequest(action: "status", profile: nil))
        guard let st = resp.status else { throw DaemonClientError.invalidResponse }
        return st
    }

    func connect(profile: VPNProfile) async throws -> TunnelStatus {
        let resp = try await send(IPCRequest(action: "connect", profile: profile))
        guard let st = resp.status else { throw DaemonClientError.invalidResponse }
        return st
    }

    func disconnect() async throws -> TunnelStatus {
        let resp = try await send(IPCRequest(action: "disconnect", profile: nil))
        guard let st = resp.status else { throw DaemonClientError.invalidResponse }
        return st
    }

    func logs() async throws -> [String] {
        let resp = try await send(IPCRequest(action: "logs", profile: nil))
        return resp.logs ?? []
    }

    private func send(_ request: IPCRequest) async throws -> IPCResponse {
        try await Task.detached(priority: .userInitiated) {
            try Self.sendSync(request)
        }.value
    }

    private static func sendSync(_ request: IPCRequest) throws -> IPCResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonClientError.socketFailed("socket() failed (errno=\(errno))")
        }
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 5, tv_usec: 0)
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let pathBytes = Array(socketPath.utf8)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathBytes.count <= maxPathLen else {
            throw DaemonClientError.socketFailed("socket path too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in pathBytes.enumerated() {
                buf[i] = b
            }
        }

        let connRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connRes == 0 else {
            throw DaemonClientError.daemonUnavailable
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A) // newline delimiter

        try payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var totalSent = 0
            while totalSent < payload.count {
                let n = Darwin.write(fd, base.advanced(by: totalSent), payload.count - totalSent)
                if n <= 0 {
                    throw DaemonClientError.socketFailed("write() failed (errno=\(errno))")
                }
                totalSent += n
            }
        }

        var responseData = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                responseData.append(chunk, count: n)
                if chunk[0..<n].contains(0x0A) {
                    break
                }
            } else if n == 0 {
                break
            } else {
                if errno == EINTR { continue }
                throw DaemonClientError.socketFailed("read() failed (errno=\(errno))")
            }
        }

        guard !responseData.isEmpty else {
            throw DaemonClientError.invalidResponse
        }
        let resp = try JSONDecoder().decode(IPCResponse.self, from: responseData)
        if !resp.ok {
            throw DaemonClientError.daemonReturnedError(resp.error ?? "Unknown daemon error")
        }
        return resp
    }
}
