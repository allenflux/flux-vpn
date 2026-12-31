import Foundation
import Observation

@Observable
final class VPNManager {
    var selectedTab: SidebarTab = .dashboard
    var profile: VPNProfile
    var savedProfileSnapshot: VPNProfile
    var status: TunnelStatus = .disconnected
    var daemonInstalled: Bool = false
    var daemonOutdated: Bool = false
    var isInstallingHelper: Bool = false
    var isBusy: Bool = false
    var alertMessage: String?
    var toastMessage: String?
    var toastIsError: Bool = false
    var logs: [String] = []
    var speedHistory: [SpeedSample] = []
    var exitIP: ExitIPInfo?
    var isCheckingExitIP: Bool = false
    var clockTick: Date = Date()

    private let client = DaemonClient()
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var tickCount: Int = 0
    private var lastKnownState: ConnectionState = .disconnected

    var hasUnsavedProfileChanges: Bool {
        profile != savedProfileSnapshot
    }

    init() {
        let loaded = ProfileStore.load()
        self.profile = loaded
        self.savedProfileSnapshot = loaded
        startPolling()
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.clockTick = Date()
                await self.refreshStatus()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func refreshStatus() async {
        do {
            let st = try await client.status()
            self.daemonInstalled = true
            self.daemonOutdated = !st.daemonVersion.isEmpty && st.daemonVersion != DaemonClient.expectedVersion
            self.status = st

            let newState = st.connectionState
            if newState == .connected && lastKnownState != .connected {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    await self?.checkExitIP()
                }
            } else if newState == .disconnected && lastKnownState != .disconnected {
                self.exitIP = nil
            }
            lastKnownState = newState

            if newState == .connected || newState == .reconnecting {
                let sample = SpeedSample(
                    timestamp: Date(),
                    rxBps: Double(st.rxBps),
                    txBps: Double(st.txBps)
                )
                speedHistory.append(sample)
                if speedHistory.count > 60 {
                    speedHistory.removeFirst(speedHistory.count - 60)
                }
            } else if !speedHistory.isEmpty && newState == .disconnected {
                speedHistory.removeAll()
            }

            tickCount += 1
            if tickCount % 2 == 0 || logs.isEmpty {
                if let fetched = try? await client.logs() {
                    self.logs = fetched
                }
            }
        } catch {
            self.daemonInstalled = false
            self.daemonOutdated = false
            self.status = .disconnected
            self.lastKnownState = .disconnected
        }
    }

    func checkExitIP() async {
        guard !isCheckingExitIP else { return }
        isCheckingExitIP = true
        defer { isCheckingExitIP = false }

        let info: ExitIPInfo? = await Task.detached(priority: .utility) {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 5
            cfg.timeoutIntervalForResource = 6
            let session = URLSession(configuration: cfg)
            defer { session.invalidateAndCancel() }

            struct IPAPIResp: Decodable {
                let status: String?
                let query: String?
                let country: String?
                let city: String?
                let isp: String?
            }

            if let url = URL(string: "http://ip-api.com/json/?lang=zh-CN&fields=status,query,country,city,isp"),
               let (data, _) = try? await session.data(from: url),
               let parsed = try? JSONDecoder().decode(IPAPIResp.self, from: data),
               let ip = parsed.query, !ip.isEmpty {
                let loc = [parsed.country, parsed.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                return ExitIPInfo(ip: ip, location: loc, isp: parsed.isp ?? "", checkedAt: Date())
            }

            struct IpifyResp: Decodable { let ip: String }
            if let url = URL(string: "https://api.ipify.org?format=json"),
               let (data, _) = try? await session.data(from: url),
               let parsed = try? JSONDecoder().decode(IpifyResp.self, from: data) {
                return ExitIPInfo(ip: parsed.ip, location: "", isp: "", checkedAt: Date())
            }
            return nil
        }.value

        if let info {
            self.exitIP = info
        }
    }

    func saveProfile(silent: Bool = false) {
        do {
            try ProfileStore.save(profile)
            savedProfileSnapshot = profile
            if !silent {
                showToast("节点配置已保存")
            }
        } catch {
            alertMessage = "保存配置失败：\(error.localizedDescription)"
        }
    }

    func importProfileJSON(_ text: String) {
        do {
            let imported = try ProfileStore.parseJSON(text)
            self.profile = imported
            try ProfileStore.save(imported)
            self.savedProfileSnapshot = imported
            alertMessage = nil
            showToast("已导入节点：\(imported.serverHost)")
        } catch {
            alertMessage = "JSON 配置格式无效：\(error.localizedDescription)"
        }
    }

    func importProfileFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            alertMessage = "无法读取配置文件：\(url.lastPathComponent)"
            return
        }
        importProfileJSON(text)
    }

    func installService() async {
        isInstallingHelper = true
        alertMessage = nil
        defer { isInstallingHelper = false }

        do {
            try await HelperInstaller.installDaemon()
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(200))
                if (try? await client.ping()) != nil {
                    daemonInstalled = true
                    daemonOutdated = false
                    await refreshStatus()
                    showToast("本地隧道引擎安装成功")
                    return
                }
            }
            alertMessage = "服务已安装，正在等待后台引擎启动..."
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func uninstallService() async {
        isBusy = true
        alertMessage = nil
        defer { isBusy = false }

        if status.connectionState.isActive {
            _ = try? await client.disconnect()
        }
        do {
            try await HelperInstaller.uninstallDaemon()
            daemonInstalled = false
            status = .disconnected
            logs = []
            exitIP = nil
            showToast("已卸载本地隧道引擎")
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func toggleConnection() async {
        if status.connectionState.isActive {
            await disconnect()
        } else {
            await connect()
        }
    }

    func connect() async {
        guard profile.isConfigured else {
            selectedTab = .settings
            alertMessage = "请先导入或填写你的 VPS 配置文件（client-profile.json）。"
            return
        }

        if !daemonInstalled || daemonOutdated {
            await installService()
            guard daemonInstalled else { return }
        }

        isBusy = true
        alertMessage = nil
        exitIP = nil
        defer { isBusy = false }

        saveProfile(silent: true)
        do {
            let st = try await client.connect(profile: profile)
            self.status = st
            self.speedHistory.removeAll()
        } catch {
            self.alertMessage = error.localizedDescription
        }
    }

    func disconnect() async {
        isBusy = true
        alertMessage = nil
        defer { isBusy = false }

        do {
            let st = try await client.disconnect()
            self.status = st
            self.speedHistory.removeAll()
            self.exitIP = nil
            showToast("已断开 VPN，本地路由与 DNS 已恢复")
        } catch {
            self.alertMessage = error.localizedDescription
        }
    }

    func updateTransportMode(_ mode: TransportMode) {
        guard profile.transportMode != mode.rawValue else { return }
        profile.transportMode = mode.rawValue
        saveProfile(silent: true)

        if status.connectionState.isActive {
            showToast("正在切换至「\(mode.shortLabel)」通道并重连...")
            Task {
                await disconnect()
                await connect()
            }
        } else {
            showToast("已切换传输模式：\(mode.shortLabel)")
        }
    }
}
