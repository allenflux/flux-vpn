import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case settings = "Settings"
    case logs = "Logs"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "shield.lefthalf.filled"
        case .settings: return "slider.horizontal.3"
        case .logs: return "terminal"
        }
    }
}

struct ContentView: View {
    @Bindable var vpn: VPNManager
    @State private var selectedTab: SidebarTab = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SidebarTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 155, ideal: 175, max: 200)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Divider()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vpn.daemonInstalled ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(vpn.daemonInstalled ? "Engine Ready" : "Service Needed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
        } detail: {
            switch selectedTab {
            case .dashboard:
                dashboardView
            case .settings:
                SettingsView(vpn: vpn)
            case .logs:
                LogsView(vpn: vpn)
            }
        }
        .frame(minWidth: 740, minHeight: 540)
    }

    private var dashboardView: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Service install prompt banner if daemon isn't installed yet
                if !vpn.daemonInstalled || vpn.daemonOutdated {
                    HStack(spacing: 12) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .foregroundStyle(.orange)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vpn.daemonOutdated ? "Tunnel Service Update Available" : "One-Time Tunnel Service Setup")
                                .font(.subheadline.weight(.semibold))
                            Text("Install the local utun daemon once (requires macOS admin password) for instant password-free VPN connections.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vpn.isInstallingHelper ? "Installing..." : "Install Now") {
                            Task { await vpn.installService() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(vpn.isInstallingHelper)
                    }
                    .padding(14)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if let alert = vpn.alertMessage, !alert.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(alert)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                        Button("Dismiss") { vpn.alertMessage = nil }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }

                // Hero connection card
                HStack(spacing: 28) {
                    connectRingButton

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(vpn.status.connectionState.displayTitle)
                                .font(.title.bold())
                            if !vpn.status.transport.isEmpty {
                                Text(vpn.status.transport)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.cyan.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.cyan)
                            }
                        }

                        Text(vpn.profile.isConfigured
                             ? "\(vpn.profile.name) · \(vpn.profile.serverHost)"
                             : "No VPS profile configured")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        // Quick Transport Mode picker
                        HStack(spacing: 8) {
                            Text("Mode")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: Binding(
                                get: { vpn.profile.resolvedTransportMode },
                                set: { vpn.updateTransportMode($0) }
                            )) {
                                ForEach(TransportMode.allCases) { m in
                                    Text(m.shortLabel).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 220)
                            .disabled(vpn.status.connectionState.isActive)
                        }

                        if !vpn.status.lastError.isEmpty && vpn.status.connectionState != .connected {
                            Text(vpn.status.lastError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                        }
                    }

                    Spacer()
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))

                // Metrics strip
                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible())
                ], spacing: 12) {
                    metricCard(
                        title: "Latency",
                        value: vpn.status.rttMs > 0 ? String(format: "%.1f ms", vpn.status.rttMs) : "—",
                        icon: "bolt.horizontal.fill",
                        tint: .green
                    )
                    metricCard(
                        title: "Cipher",
                        value: vpn.status.cipher.isEmpty ? vpn.profile.resolvedCipher.rawValue.uppercased() : vpn.status.cipher.uppercased(),
                        icon: "lock.shield.fill",
                        tint: .cyan
                    )
                    metricCard(
                        title: "Tunnel IP",
                        value: vpn.status.clientIP.isEmpty ? "—" : "\(vpn.status.clientIP) (\(vpn.status.tunName))",
                        icon: "network",
                        tint: .indigo
                    )
                    metricCard(
                        title: "Session Uptime",
                        value: vpn.status.connectionState == .connected ? ByteFormatter.duration(since: vpn.status.connectedSince) : "00:00:00",
                        icon: "clock.fill",
                        tint: .purple
                    )
                }

                // Live Throughput Graph
                SpeedGraphView(
                    samples: vpn.speedHistory,
                    rxBps: vpn.status.rxBps,
                    txBps: vpn.status.txBps
                )

                // Transfer & Stability footer bar
                HStack(spacing: 20) {
                    footerStat("Downloaded", ByteFormatter.total(vpn.status.rxBytes))
                    Divider().frame(height: 22)
                    footerStat("Uploaded", ByteFormatter.total(vpn.status.txBytes))
                    Divider().frame(height: 22)
                    footerStat("Rekeys", "\(vpn.status.rekeyCount)")
                    Divider().frame(height: 22)
                    footerStat("Auto-Reconnects", "\(vpn.status.reconnectCount)")
                    Divider().frame(height: 22)
                    footerStat("MTU", vpn.status.mtu > 0 ? "\(vpn.status.mtu)" : "\(vpn.profile.mtu)")
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(22)
        }
    }

    private var connectRingButton: some View {
        let state = vpn.status.connectionState
        let ringColor: Color = {
            switch state {
            case .connected: return .green
            case .connecting, .reconnecting: return .orange
            case .error: return .red
            case .disconnected: return .accentColor
            }
        }()

        return Button {
            Task { await vpn.toggleConnection() }
        } label: {
            ZStack {
                Circle()
                    .fill(ringColor.opacity(state == .connected ? 0.16 : 0.08))
                    .frame(width: 112, height: 112)
                Circle()
                    .strokeBorder(ringColor, lineWidth: 4)
                    .frame(width: 96, height: 96)
                if vpn.isBusy || state == .connecting || state == .reconnecting {
                    ProgressView()
                        .controlSize(.regular)
                } else {
                    Image(systemName: state == .connected ? "power" : "power")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(ringColor)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(vpn.isBusy || vpn.isInstallingHelper)
        .help(state.isActive ? "Disconnect FluxVPN" : "Connect FluxVPN")
    }

    private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func footerStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
        }
    }
}
