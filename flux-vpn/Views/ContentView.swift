import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var vpn: VPNManager

    private var accentGlowColor: Color {
        switch vpn.status.connectionState {
        case .connected: return Color(red: 0.08, green: 0.84, blue: 0.74)
        case .connecting, .reconnecting: return Color(red: 1.00, green: 0.76, blue: 0.16)
        case .error: return Color(red: 0.96, green: 0.28, blue: 0.34)
        case .disconnected: return Color(red: 0.34, green: 0.46, blue: 0.96)
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 192, ideal: 206, max: 224)
        } detail: {
            ZStack(alignment: .bottom) {
                // Multi-point subtle atmospheric background
                ZStack {
                    RadialGradient(
                        colors: [accentGlowColor.opacity(0.13), Color.clear],
                        center: .topTrailing,
                        startRadius: 10,
                        endRadius: 560
                    )
                    RadialGradient(
                        colors: [Color.indigo.opacity(0.06), Color.clear],
                        center: .bottomLeading,
                        startRadius: 10,
                        endRadius: 420
                    )
                }
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.55), value: vpn.status.connectionState)

                Group {
                    switch vpn.selectedTab {
                    case .dashboard:
                        dashboardView
                    case .settings:
                        SettingsView(vpn: vpn)
                    case .logs:
                        LogsView(vpn: vpn)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Floating non-intrusive toast capsule
                if let toast = vpn.toastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: vpn.toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(vpn.toastIsError ? .orange : Color(red: 0.10, green: 0.84, blue: 0.64))
                        Text(toast)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.82), value: vpn.toastMessage)
        }
        .frame(minWidth: 860, minHeight: 620)
    }

    // MARK: - Refined Sidebar
    private var sidebarView: some View {
        VStack(spacing: 0) {
            // Brand header
            HStack(spacing: 11) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.25), radius: 5, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text("FluxVPN")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6.5, height: 6.5)
                            .shadow(color: statusDotColor.opacity(0.7), radius: 3)
                        Text(vpn.status.connectionState.displayTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 16)

            // Custom sleek navigation pills
            VStack(spacing: 5) {
                ForEach(SidebarTab.allCases) { tab in
                    let active = vpn.selectedTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            vpn.selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13.5, weight: .semibold))
                                .frame(width: 20)
                                .foregroundStyle(active ? accentGlowColor : .secondary)

                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .primary : .secondary)

                            Spacer()

                            if tab == .settings && vpn.hasUnsavedProfileChanges {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 6, height: 6)
                            } else {
                                Text(tab.shortcutHint)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(active ? accentGlowColor.opacity(0.14) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(active ? accentGlowColor.opacity(0.28) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Bottom engine status card
            VStack(spacing: 10) {
                Divider().opacity(0.5)

                Button {
                    if !vpn.daemonInstalled || vpn.daemonOutdated {
                        Task { await vpn.installService() }
                    } else {
                        vpn.selectedTab = .settings
                    }
                } label: {
                    HStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill((vpn.daemonInstalled ? Color.green : Color.orange).opacity(0.18))
                                .frame(width: 26, height: 26)
                            Image(systemName: vpn.daemonInstalled ? "checkmark.shield.fill" : "wrench.and.screwdriver.fill")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(vpn.daemonInstalled ? .green : .orange)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(vpn.daemonInstalled ? "隧道引擎运行中" : "需安装后台引擎")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(vpn.daemonInstalled ? "flux-vpnd v\(vpn.status.daemonVersion)" : "点击授权一次即可")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
    }

    private var statusDotColor: Color {
        switch vpn.status.connectionState {
        case .connected: return Color(red: 0.10, green: 0.86, blue: 0.68)
        case .connecting, .reconnecting: return Color(red: 1.0, green: 0.76, blue: 0.16)
        case .error: return .red
        case .disconnected: return .secondary
        }
    }

    // MARK: - Main Dashboard
    private var dashboardView: some View {
        ScrollView {
            VStack(spacing: 16) {
                // One-time daemon setup banner
                if !vpn.daemonInstalled || vpn.daemonOutdated {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.orange.opacity(0.18))
                                .frame(width: 38, height: 38)
                            Image(systemName: "bolt.badge.checkmark")
                                .foregroundStyle(.orange)
                                .font(.system(size: 18, weight: .semibold))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vpn.daemonOutdated ? "检测到新版后台隧道引擎" : "首次使用：安装本地加密隧道引擎")
                                .font(.subheadline.weight(.semibold))
                            Text("仅需授权一次 macOS 管理员密码，后续一键秒连与断开均无需再次输入密码。")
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
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.orange.opacity(0.28), lineWidth: 1))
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
                            .font(.caption.weight(.semibold))
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.red.opacity(0.26), lineWidth: 1))
                }

                // Hero Connection Stage
                HStack(alignment: .center, spacing: 28) {
                    PokeballConnectButton(
                        state: vpn.status.connectionState,
                        isBusy: vpn.isBusy || vpn.isInstallingHelper
                    ) {
                        Task { await vpn.toggleConnection() }
                    }
                    .padding(.leading, 4)

                    VStack(alignment: .leading, spacing: 14) {
                        // Status header + live protocol badge
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Text(vpn.status.connectionState.displayTitle)
                                    .font(.system(size: 26, weight: .bold, design: .rounded))

                                if !vpn.status.transport.isEmpty {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(Color.cyan)
                                            .frame(width: 6, height: 6)
                                        Text("\(vpn.status.transport) · \(vpn.status.cipher.uppercased())")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.cyan.opacity(0.15), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.32), lineWidth: 0.8))
                                    .foregroundStyle(.cyan)
                                }
                            }

                            Text(vpn.status.connectionState.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        // Visual Encrypted Tunnel Route Pipeline
                        routePipelineCard

                        // Sleek Transport Mode Pill Switcher
                        HStack(spacing: 10) {
                            Text("传输通道")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 4) {
                                ForEach(TransportMode.allCases) { mode in
                                    let isSelected = vpn.profile.resolvedTransportMode == mode
                                    Button {
                                        vpn.updateTransportMode(mode)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: modeIcon(mode))
                                                .font(.system(size: 10.5, weight: .semibold))
                                            Text(mode.shortLabel)
                                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isSelected ? accentGlowColor.opacity(0.20) : Color.clear)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(isSelected ? accentGlowColor.opacity(0.45) : Color.clear, lineWidth: 1)
                                        )
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(vpn.isBusy)
                                }
                            }
                            .padding(3)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            if !vpn.profile.isConfigured {
                                Button {
                                    vpn.selectedTab = .settings
                                } label: {
                                    Label("去配置节点", systemImage: "arrow.right")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }

                        if !vpn.status.lastError.isEmpty && vpn.status.connectionState != .connected {
                            Label(vpn.status.lastError, systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    accentGlowColor.opacity(vpn.status.connectionState == .connected ? 0.42 : 0.14),
                                    Color.primary.opacity(0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.08), radius: 14, y: 6)

                // 4-Column Refined Telemetry Cards
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 12) {
                    telemetryCard(
                        title: "实时延迟",
                        value: vpn.status.rttMs > 0 ? String(format: "%.1f ms", vpn.status.rttMs) : "—",
                        subtitle: rttQualityLabel,
                        icon: "bolt.horizontal.fill",
                        tint: rttTintColor
                    )
                    telemetryCard(
                        title: "加密套件",
                        value: vpn.status.cipher.isEmpty ? vpn.profile.resolvedCipher.shortLabel : vpn.status.cipher.uppercased(),
                        subtitle: vpn.profile.resolvedCipher == .aes256gcm ? "硬件指令加速 · 0 分配" : "RFC 8439 · 恒定时间",
                        icon: "lock.shield.fill",
                        tint: .cyan
                    )
                    telemetryCard(
                        title: "虚拟通道",
                        value: vpn.status.clientIP.isEmpty ? "待分配" : vpn.status.clientIP,
                        subtitle: vpn.status.tunName.isEmpty ? "MTU \(vpn.profile.mtu) · 多设备并发" : "\(vpn.status.tunName) · MTU \(vpn.status.mtu)",
                        icon: "network",
                        tint: Color(red: 0.45, green: 0.52, blue: 1.0)
                    )
                    telemetryCard(
                        title: "本次在线",
                        value: liveUptimeString,
                        subtitle: "轮换 \(vpn.status.rekeyCount) 次 · 重连 \(vpn.status.reconnectCount) 次",
                        icon: "clock.fill",
                        tint: Color(red: 1.00, green: 0.78, blue: 0.18)
                    )
                }

                // Live Throughput Wave Chart
                SpeedGraphView(
                    samples: vpn.speedHistory,
                    rxBps: vpn.status.rxBps,
                    txBps: vpn.status.txBps,
                    rxTotal: vpn.status.rxBytes,
                    txTotal: vpn.status.txBytes,
                    isConnected: vpn.status.connectionState == .connected
                )

                // Slim Diagnostic Strip
                HStack(spacing: 16) {
                    Label("收发数据包：\(vpn.status.rxPackets) / \(vpn.status.txPackets)", systemImage: "arrow.up.arrow.down")
                    Divider().frame(height: 12)
                    Label("防泄漏：全局路由 + DNS + IPv6 保护", systemImage: "checkmark.shield")
                    Spacer()
                    Text("⌘K 开关 · ⌘R 测出口")
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(22)
        }
    }

    private var routePipelineCard: some View {
        HStack(spacing: 10) {
            // Node endpoint
            HStack(spacing: 7) {
                Image(systemName: "server.rack")
                    .font(.caption)
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vpn.profile.isConfigured ? vpn.profile.name : "未配置节点")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(vpn.profile.isConfigured ? "\(vpn.profile.serverHost):\(vpn.profile.udpPort)" : "请导入 JSON 配置")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.tertiary)

            // Live Exit IP block
            if vpn.status.connectionState == .connected {
                if vpn.isCheckingExitIP {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在检测公网出口...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let exit = vpn.exitIP {
                    HStack(spacing: 7) {
                        Image(systemName: "globe.asia.australia.fill")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.10, green: 0.86, blue: 0.68))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(exit.ip)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .lineLimit(1)
                            Text(exit.location.isEmpty ? "已通过 VPS 出口" : exit.location)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(exit.ip, forType: .string)
                            vpn.showToast("已复制出口 IP：\(exit.ip)")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("复制出口 IP")

                        Button {
                            Task { await vpn.checkExitIP() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("重新检测出口 IP (⌘R)")
                    }
                } else {
                    Button {
                        Task { await vpn.checkExitIP() }
                    } label: {
                        Label("点击检测公网出口 IP", systemImage: "globe")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                Text("连接后自动检测并验证公网出口 IP")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func telemetryCard(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 24, height: 24)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var liveUptimeString: String {
        _ = vpn.clockTick
        guard vpn.status.connectionState == .connected else { return "00:00:00" }
        return ByteFormatter.duration(since: vpn.status.connectedSince)
    }

    private var rttQualityLabel: String {
        guard vpn.status.rttMs > 0 else { return "心跳实时测速" }
        if vpn.status.rttMs < 80 { return "线路极佳" }
        if vpn.status.rttMs < 150 { return "线路流畅" }
        if vpn.status.rttMs < 260 { return "线路正常" }
        return "延迟偏高"
    }

    private var rttTintColor: Color {
        guard vpn.status.rttMs > 0 else { return .green }
        if vpn.status.rttMs < 150 { return Color(red: 0.10, green: 0.86, blue: 0.68) }
        if vpn.status.rttMs < 260 { return .orange }
        return .red
    }

    private func modeIcon(_ mode: TransportMode) -> String {
        switch mode {
        case .auto: return "sparkles"
        case .udp: return "bolt.fill"
        case .tls: return "lock.shield.fill"
        }
    }
}
