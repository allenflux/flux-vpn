import Foundation

nonisolated enum HelperInstallerError: LocalizedError, Sendable {
    case bundledBinaryMissing
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .bundledBinaryMissing:
            return "Embedded flux-vpnd engine was not found inside the application bundle."
        case .installFailed(let msg):
            return "Tunnel service installation failed: \(msg)"
        }
    }
}

nonisolated enum HelperInstaller {
    static let daemonLabel = "com.fluxa.flux-vpnd"
    static let installDir = "/Library/Application Support/FluxVPN"
    static let daemonBinaryDst = "/Library/Application Support/FluxVPN/flux-vpnd"
    static let plistDst = "/Library/LaunchDaemons/com.fluxa.flux-vpnd.plist"

    static func installDaemon() async throws {
        guard let srcURL = Bundle.main.url(forResource: "flux-vpnd", withExtension: nil) else {
            throw HelperInstallerError.bundledBinaryMissing
        }

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(daemonLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(daemonBinaryDst)</string>
                <string>-socket</string>
                <string>\(DaemonClient.socketPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardOutPath</key>
            <string>/var/log/flux-vpnd.log</string>
            <key>StandardErrorPath</key>
            <string>/var/log/flux-vpnd.log</string>
        </dict>
        </plist>
        """

        let tmpPlist = FileManager.default.temporaryDirectory.appendingPathComponent("com.fluxa.flux-vpnd.plist")
        try plistContent.write(to: tmpPlist, atomically: true, encoding: .utf8)

        let srcEsc = shellEscape(srcURL.path)
        let tmpEsc = shellEscape(tmpPlist.path)
        let script = """
        mkdir -p '/Library/Application Support/FluxVPN' && \
        launchctl bootout system/\(daemonLabel) 2>/dev/null || true; \
        cp -f \(srcEsc) '\(daemonBinaryDst)' && \
        chown root:wheel '\(daemonBinaryDst)' && \
        chmod 755 '\(daemonBinaryDst)' && \
        cp -f \(tmpEsc) '\(plistDst)' && \
        chown root:wheel '\(plistDst)' && \
        chmod 644 '\(plistDst)' && \
        launchctl bootstrap system '\(plistDst)' && \
        launchctl kickstart -k system/\(daemonLabel)
        """

        try await runPrivileged(script)
        try? FileManager.default.removeItem(at: tmpPlist)
    }

    static func uninstallDaemon() async throws {
        let script = """
        launchctl bootout system/\(daemonLabel) 2>/dev/null || true; \
        rm -f '\(plistDst)' '\(daemonBinaryDst)' '\(DaemonClient.socketPath)'
        """
        try await runPrivileged(script)
    }

    private static func runPrivileged(_ shellCommand: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            let escaped = shellCommand
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"\(escaped)\" with administrator privileges"

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", appleScript]

            let errPipe = Pipe()
            proc.standardError = errPipe
            try proc.run()
            proc.waitUntilExit()

            if proc.terminationStatus != 0 {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Authorization cancelled"
                throw HelperInstallerError.installFailed(errText)
            }
        }.value
    }

    private static func shellEscape(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
