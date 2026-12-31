import Foundation
import Observation

@Observable
final class VPNManager {
    var profile: VPNProfile
    var status: TunnelStatus = .disconnected
    var daemonInstalled: Bool = false
    var daemonOutdated: Bool = false
    var isInstallingHelper: Bool = false
    var isBusy: Bool = false
    var alertMessage: String?
    var logs: [String] = []
    var speedHistory: [SpeedSample] = []

    private let client = DaemonClient()
    private var pollTask: Task<Void, Never>?
    private var tickCount: Int = 0

    init() {
        self.profile = ProfileStore.load()
        startPolling()
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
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

            if st.connectionState == .connected || st.connectionState == .reconnecting {
                let sample = SpeedSample(
                    timestamp: Date(),
                    rxBps: Double(st.rxBps),
                    txBps: Double(st.txBps)
                )
                speedHistory.append(sample)
                if speedHistory.count > 60 {
                    speedHistory.removeFirst(speedHistory.count - 60)
                }
            } else if !speedHistory.isEmpty && st.connectionState == .disconnected {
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
        }
    }

    func saveProfile() {
        do {
            try ProfileStore.save(profile)
        } catch {
            alertMessage = "Failed to save profile: \(error.localizedDescription)"
        }
    }

    func importProfileJSON(_ text: String) {
        do {
            let imported = try ProfileStore.parseJSON(text)
            self.profile = imported
            try ProfileStore.save(imported)
            alertMessage = nil
        } catch {
            alertMessage = "Invalid profile JSON: \(error.localizedDescription)"
        }
    }

    func installService() async {
        isInstallingHelper = true
        alertMessage = nil
        defer { isInstallingHelper = false }

        do {
            try await HelperInstaller.installDaemon()
            // Wait briefly for LaunchDaemon to bind Unix socket
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(200))
                if (try? await client.ping()) != nil {
                    daemonInstalled = true
                    daemonOutdated = false
                    await refreshStatus()
                    return
                }
            }
            alertMessage = "Service installed, waiting for daemon startup..."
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
            alertMessage = "Please configure or import your VPS profile in Settings first."
            return
        }

        if !daemonInstalled || daemonOutdated {
            await installService()
            guard daemonInstalled else { return }
        }

        isBusy = true
        alertMessage = nil
        defer { isBusy = false }

        saveProfile()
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
        } catch {
            self.alertMessage = error.localizedDescription
        }
    }

    func updateTransportMode(_ mode: TransportMode) {
        profile.transportMode = mode.rawValue
        saveProfile()
    }
}
