import AppKit
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "连接总览"
    case settings = "节点与安全"
    case logs = "运行日志"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "bolt.shield.fill"
        case .settings: return "slider.horizontal.3"
        case .logs: return "terminal.fill"
        }
    }
}

struct ContentView: View {
    @Bindable var vpn: VPNManager
    @State private var selectedTab: SidebarTab = .dashboard

    private var accentGlowColor: Color {
        switch vpn.status.connectionState {
        case .connected: return Color(red: 0.08, green: 0.84, blue: 0.72)
        case .connecting, .reconnecting: return Color(red: 1.0, green: 0.76, blue: 0.16)
        case .error: return .red
        case .disconnected: return Color(red: 0.32, green: 0.44, blue: 0.96)
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // Branded Header
                HStack(spacing: 10) {
                    brandIconView(size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("FluxVPN")
                            .font(.system(.headline, design: .rounded).weight(.bold))
                        HStack(spacing: 4) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 6, height: 6)
                            Text(vpn.status.connectionState.displayTitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

                List(SidebarTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.icon)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.vertical, 3)
                        .tag(tab)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 176, ideal: 192, max: 215)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Divider()
                    Button {
                        if !vpn.daemonInstalled || vpn.daemonOutdated {
                            Task { await vpn.installService() }
                        } else {
                            selectedTab = .settings
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(vpn.daemonInstalled ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vpn.daemonInstalled ? "引擎已就绪" : "需安装后台引擎")
                                    .font(.caption.weight(.semibold))
                                Text(vpn.daemonInstalled ? "flux-vpnd v\(vpn.status.daemonVersion)" : "点击一键安装")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
        } detail: {
            ZStack(alignment: .bottom) {
                // Subtle ambient glow background
                RadialGradient(
                    colors: [accentGlowColor.opacity(0.11), Color.clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 520
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: vpn.status.connectionState)

                Group {
                    switch selectedTab {
                    case .dashboard:
                        dashboardView
                    case .settings:
                        SettingsView(vpn: vpn)
                    case .logs:
                        LogsView(vpn: vpn)
                    }
                }

                // Floating non-intrusive toast
                if let toast = vpn.toastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: vpn.toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(vpn.toastIsError ? .orange : .green)
                        Text(toast)
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: vpn.toastMessage)
        }
        .frame(minWidth: 800, minHeight: 590)
    }

    private var statusDotColor: Color {
        switch vpn.status.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .error: return .red
        case .disconnected: return .secondary
        }
    }

    @ViewBuilder
    private func brandIconView(size: CGFloat) -> some View {
        Image("BrandIcon")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
    }

    private var dashboardView: some View {
        ScrollView {
            VStack(spacing: 16) {
                // One-time daemon setup banner
                if !vpn.daemonInstalled || vpn.daemonOutdated {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.badge.checkmark")
                            .foregroundStyle(.orange)
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vpn.daemonOutdated ? "后台隧道引擎有新版本" : "首次使用：安装本地加密隧道引擎")
                                .font(.subheadline.weight(.semibold))
                            Text("仅需授权一次管理员密码，后续连接与断开 VPN 均可一键免密秒连。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vpn.isInstallingHelper ? "安装中..." : "立即安装") {
                            Task { await vpn.installService() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(vpn.isInstallingHelper)
                    }
                    .padding(14)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.orange.opacity(0.25), lineWidth: 1))
                }

                if let alert = vpn.alertMessage, !alert.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(alert)
                            .font(.caption)
                        Spacer()
                        Button("关闭") { vpn.alertMessage = nil }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.red.opacity(0.25), lineWidth: 1))
                }

                // Hero Connection Panel
                HStack(spacing: 24) {
                    PokeballConnectButton(
                        state: vpn.status.connectionState,
                        isBusy: vpn.isBusy || vpn.isInstallingHelper
                    ) {
                        Task { await vpn.toggleConnection() }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(vpn.status.connectionState.displayTitle)
                                .font(.system(.title, design: .rounded).weight(.bold))

                            if !vpn.status.transport.isEmpty {
                                Text(vpn.status.transport)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(Color.cyan.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.cyan)
                            }
                        }

                        Text(vpn.status.connectionState.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        // Node & Live Exit IP row
                        HStack(spacing: 10) {
                            Label(
                                vpn.profile.isConfigured ? "\(vpn.profile.name) · \(vpn.profile.serverHost)" : "尚未配置 VPS 节点",
                                systemImage: "server.rack"
                            )
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)

                            if vpn.status.connectionState == .connected {
                                Divider().frame(height: 12)
                                if vpn.isCheckingExitIP {
                                    ProgressView().controlSize(.mini)
                                    Text("检测出口...").font(.caption).foregroundStyle(.secondary)
                                } else if let exit = vpn.exitIP {
                                    HStack(spacing: 5) {
                                        Image(systemName: "globe.asia.australia.fill")
                                            .foregroundStyle(.green)
                                            .font(.caption)
                                        Text(exit.location.isEmpty ? exit.ip : "\(exit.ip) (\(exit.location))")
                                            .font(.system(.caption, design: .monospaced).weight(.medium))
                                    }
                                    Button {
                                        Task { await vpn.checkExitIP() }
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("重新检测出口 IP (⌘R)")
                                } else {
                                    Button("检测出口 IP") {
                                        Task { await vpn.checkExitIP() }
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                }
                            }
                        }

                        // Interactive transport mode selector (works even while connected!)
                        HStack(spacing: 10) {
                            Text("传输通道")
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
                            .frame(width: 240)
                            .disabled(vpn.isBusy)

                            if !vpn.profile.isConfigured {
                                Button("去配置") { selectedTab = .settings }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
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
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(accentGlowColor.opacity(vpn.status.connectionState == .connected ? 0.35 : 0.10), lineWidth: 1)
                )

                // Telemetry Grid
                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible())
                ], spacing: 12) {
                    metricCard(
                        title: "实时延迟 (RTT)",
                        value: vpn.status.rttMs > 0 ? String(format: "%.1f ms", vpn.status.rttMs) : "—",
                        icon: "bolt.horizontal.fill",
                        tint: .green
                    )
                    metricCard(
                        title: "加密套件",
                        value: vpn.status.cipher.isEmpty ? vpn.profile.resolvedCipher.shortLabel : vpn.status.cipher.uppercased(),
                        icon: "lock.shield.fill",
                        tint: .cyan
                    )
                    metricCard(
                        title: "虚拟网卡",
                        value: vpn.status.clientIP.isEmpty ? "—" : "\(vpn.status.clientIP) (\(vpn.status.tunName))",
                        icon: "network",
                        tint: .indigo
                    )
                    metricCard(
                        title: "本次在线时长",
                        value: vpn.status.connectionState == .connected ? ByteFormatter.duration(since: vpn.status.connectedSince) : "00:00:00",
                        icon: "clock.fill",
                        tint: Color(red: 1.0, green: 0.78, blue: 0.18)
                    )
                }

                // Live Throughput Graph
                SpeedGraphView(
                    samples: vpn.speedHistory,
                    rxBps: vpn.status.rxBps,
                    txBps: vpn.status.txBps,
                    rxTotal: vpn.status.rxBytes,
                    txTotal: vpn.status.txBytes
                )

                // Stability Telemetry Strip
                HStack(spacing: 22) {
                    footerStat("收发包数", "\(vpn.status.rxPackets) / \(vpn.status.txPackets)")
                    Divider().frame(height: 22)
                    footerStat("无感密钥轮换", "\(vpn.status.rekeyCount) 次")
                    Divider().frame(height: 22)
                    footerStat("断线自动重连", "\(vpn.status.reconnectCount) 次")
                    Divider().frame(height: 22)
                    footerStat("隧道 MTU", "\(vpn.status.mtu > 0 ? vpn.status.mtu : vpn.profile.mtu)")
                    Spacer()
                    Text("快捷键 ⌘K 开关连接")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
            }
            .padding(22)
        }
    }

    private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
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
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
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
