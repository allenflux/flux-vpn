import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var vpn: VPNManager

    private var stateAccent: Color {
        FluxTheme.stateAccent(vpn.status.connectionState)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
                .frame(width: 214)

            // Crisp hairline vertical separator
            Rectangle()
                .fill(Color.white.opacity(0.065))
                .frame(width: 1)
                .ignoresSafeArea()

            // Main Obsidian Detail Canvas
            ZStack(alignment: .bottom) {
                // Layered Deep Midnight Indigo-Obsidian Canvas
                LinearGradient(
                    colors: [FluxTheme.canvasTop, FluxTheme.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // Atmospheric state spotlight (subtle, restrained, high-craft)
                RadialGradient(
                    colors: [stateAccent.opacity(0.14), stateAccent.opacity(0.03), Color.clear],
                    center: UnitPoint(x: 0.82, y: 0.06),
                    startRadius: 12,
                    endRadius: 520
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: vpn.status.connectionState)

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

                // Floating dark-glass toast notification
                if let toast = vpn.toastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: vpn.toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(vpn.toastIsError ? FluxTheme.gold : FluxTheme.emerald)
                        Text(toast)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(FluxTheme.textPrimary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(FluxTheme.cardFillElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.82), value: vpn.toastMessage)
        }
        .background(FluxTheme.canvasBottom)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 880, minHeight: 620)
    }

    // MARK: - Seamless Obsidian Sidebar
    private var sidebarView: some View {
        ZStack {
            FluxTheme.sidebarBg.ignoresSafeArea()

            VStack(spacing: 0) {
                // Space for macOS traffic lights (hiddenTitleBar)
                Spacer().frame(height: 40)

                // Brand Identity
                HStack(spacing: 11) {
                    Image("BrandIcon")
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                        )
                        .shadow(color: .black.opacity(0.40), radius: 8, y: 3)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("FluxVPN")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(FluxTheme.textPrimary)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 6.5, height: 6.5)
                                .shadow(color: statusDotColor.opacity(0.8), radius: 3)
                            Text(vpn.status.connectionState.displayTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(FluxTheme.textSecondary)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 22)

                // Section label
                HStack {
                    Text("WORKSPACE")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(FluxTheme.textTertiary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 8)

                // Navigation Pills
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
                                    .foregroundStyle(active ? stateAccent : FluxTheme.textTertiary)

                                Text(tab.rawValue)
                                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? FluxTheme.textPrimary : FluxTheme.textSecondary)

                                Spacer()

                                if tab == .settings && vpn.hasUnsavedProfileChanges {
                                    Circle()
                                        .fill(FluxTheme.gold)
                                        .frame(width: 6, height: 6)
                                } else {
                                    Text(tab.shortcutHint)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(FluxTheme.textTertiary.opacity(0.75))
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9.5)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(active ? FluxTheme.cardFillElevated : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(active ? Color.white.opacity(0.11) : Color.clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)

                Spacer()

                // Bottom Daemon Health Module
                Button {
                    if !vpn.daemonInstalled || vpn.daemonOutdated {
                        Task { await vpn.installService() }
                    } else {
                        vpn.selectedTab = .settings
                    }
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill((vpn.daemonInstalled ? FluxTheme.emerald : FluxTheme.gold).opacity(0.16))
                                .frame(width: 28, height: 28)
                            Image(systemName: vpn.daemonInstalled ? "checkmark.shield.fill" : "wrench.and.screwdriver.fill")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(vpn.daemonInstalled ? FluxTheme.emerald : FluxTheme.gold)
                        }
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(vpn.daemonInstalled ? "内核引擎已就绪" : "安装隧道引擎")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(FluxTheme.textPrimary)
                            Text(vpn.daemonInstalled ? "flux-vpnd v\(vpn.status.daemonVersion)" : "点击授权一次免密")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(FluxTheme.textTertiary)
                        }
                        Spacer()
                    }
                    .padding(11)
                    .fluxWell(cornerRadius: 12)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
        }
    }

    private var statusDotColor: Color {
        switch vpn.status.connectionState {
        case .connected: return FluxTheme.emerald
        case .connecting, .reconnecting: return FluxTheme.gold
        case .error: return FluxTheme.coral
        case .disconnected: return FluxTheme.textTertiary
        }
    }

    // MARK: - Editorial Dashboard
    private var dashboardView: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Top spacer to clear hidden titlebar gracefully
                Spacer().frame(height: 12)

                // One-time daemon setup banner
                if !vpn.daemonInstalled || vpn.daemonOutdated {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(FluxTheme.gold.opacity(0.16))
                                .frame(width: 38, height: 38)
                            Image(systemName: "bolt.badge.checkmark")
                                .foregroundStyle(FluxTheme.gold)
                                .font(.system(size: 18, weight: .semibold))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vpn.daemonOutdated ? "检测到新版后台隧道引擎" : "首次使用：安装本地加密隧道引擎")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(FluxTheme.textPrimary)
                            Text("仅需授权一次 macOS 管理员密码，后续一键秒连与断开均无需再次输入密码。")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textSecondary)
                        }
                        Spacer()
                        Button(vpn.isInstallingHelper ? "安装中..." : "立即安装") {
                            Task { await vpn.installService() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FluxTheme.gold)
                        .foregroundStyle(.black)
                        .disabled(vpn.isInstallingHelper)
                    }
                    .padding(14)
                    .fluxCard(cornerRadius: 16, accent: FluxTheme.gold, accentStrength: 0.35)
                }

                if let alert = vpn.alertMessage, !alert.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(FluxTheme.coral)
                        Text(alert)
                            .font(.caption)
                            .foregroundStyle(FluxTheme.textPrimary)
                        Spacer()
                        Button("关闭") { vpn.alertMessage = nil }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(FluxTheme.textSecondary)
                    }
                    .padding(13)
                    .fluxCard(cornerRadius: 14, accent: FluxTheme.coral, accentStrength: 0.38)
                }

                // Hero Connection Stage
                HStack(alignment: .center, spacing: 30) {
                    PokeballConnectButton(
                        state: vpn.status.connectionState,
                        isBusy: vpn.isBusy || vpn.isInstallingHelper
                    ) {
                        Task { await vpn.toggleConnection() }
                    }
                    .padding(.leading, 4)

                    VStack(alignment: .leading, spacing: 15) {
                        // Clean Status Title + Protocol Pill
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 10) {
                                Text(vpn.status.connectionState.displayTitle)
                                    .font(.system(size: 27, weight: .bold, design: .rounded))
                                    .foregroundStyle(FluxTheme.textPrimary)

                                if !vpn.status.transport.isEmpty {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(FluxTheme.emerald)
                                            .frame(width: 6, height: 6)
                                            .shadow(color: FluxTheme.emerald, radius: 3)
                                        Text("\(vpn.status.transport) · \(vpn.status.cipher.uppercased())")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(FluxTheme.emerald.opacity(0.14), in: Capsule())
                                    .overlay(Capsule().strokeBorder(FluxTheme.emerald.opacity(0.32), lineWidth: 0.8))
                                    .foregroundStyle(FluxTheme.emerald)
                                }
                            }

                            Text(vpn.status.connectionState.subtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(FluxTheme.textSecondary)
                        }

                        // Sleek Recessed Route Pipeline Strip
                        routePipelineStrip

                        // Tactile Transport Mode Selector
                        HStack(spacing: 10) {
                            Text("传输通道")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(FluxTheme.textTertiary)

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
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isSelected ? FluxTheme.cardFillElevated : Color.clear)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(isSelected ? stateAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                                        )
                                        .foregroundStyle(isSelected ? FluxTheme.textPrimary : FluxTheme.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(vpn.isBusy)
                                }
                            }
                            .padding(3.5)
                            .fluxWell(cornerRadius: 11)

                            if !vpn.profile.isConfigured {
                                Button {
                                    vpn.selectedTab = .settings
                                } label: {
                                    Label("导入配置", systemImage: "arrow.right")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(FluxTheme.cyan)
                                .foregroundStyle(.black)
                                .controlSize(.small)
                            }
                        }

                        if !vpn.status.lastError.isEmpty && vpn.status.connectionState != .connected {
                            Label(vpn.status.lastError, systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.gold)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .fluxCard(
                    cornerRadius: 22,
                    accent: stateAccent,
                    accentStrength: vpn.status.connectionState == .connected ? 0.40 : 0.14
                )

                // 4-Column Precision Telemetry Tiles
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ], spacing: 14) {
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
                        tint: FluxTheme.cyan
                    )
                    telemetryCard(
                        title: "虚拟通道",
                        value: vpn.status.clientIP.isEmpty ? "待分配" : vpn.status.clientIP,
                        subtitle: vpn.status.tunName.isEmpty ? "MTU \(vpn.profile.mtu) · 多设备并发" : "\(vpn.status.tunName) · MTU \(vpn.status.mtu)",
                        icon: "network",
                        tint: FluxTheme.indigo
                    )
                    telemetryCard(
                        title: "本次在线",
                        value: liveUptimeString,
                        subtitle: "轮换 \(vpn.status.rekeyCount) · 重连 \(vpn.status.reconnectCount)",
                        icon: "clock.fill",
                        tint: FluxTheme.gold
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

                // Restrained Footer Spec Strip
                HStack(spacing: 16) {
                    Label("收发包：\(vpn.status.rxPackets) / \(vpn.status.txPackets)", systemImage: "arrow.up.arrow.down")
                    Text("·").foregroundStyle(FluxTheme.textTertiary)
                    Label("防泄漏保护：全局路由 + DNS + IPv6", systemImage: "checkmark.shield")
                    Spacer()
                    Text("⌘K 开关  ·  ⌘R 测出口")
                        .foregroundStyle(FluxTheme.textTertiary)
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(FluxTheme.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .fluxWell(cornerRadius: 12)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private var routePipelineStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 12))
                    .foregroundStyle(FluxTheme.cyan)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vpn.profile.isConfigured ? vpn.profile.name : "尚未配置 VPS")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(FluxTheme.textPrimary)
                        .lineLimit(1)
                    Text(vpn.profile.isConfigured ? "\(vpn.profile.serverHost):\(vpn.profile.udpPort)" : "拖入或导入 JSON")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(FluxTheme.textTertiary)
                        .lineLimit(1)
                }
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(vpn.status.connectionState == .connected ? FluxTheme.emerald : FluxTheme.textTertiary)

            if vpn.status.connectionState == .connected {
                if vpn.isCheckingExitIP {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在检测公网出口...")
                            .font(.caption)
                            .foregroundStyle(FluxTheme.textSecondary)
                    }
                } else if let exit = vpn.exitIP {
                    HStack(spacing: 8) {
                        Image(systemName: "globe.asia.australia.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(FluxTheme.emerald)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(exit.ip)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(FluxTheme.textPrimary)
                                .lineLimit(1)
                            Text(exit.location.isEmpty ? "已通过 VPS 出口" : exit.location)
                                .font(.system(size: 10.5))
                                .foregroundStyle(FluxTheme.textSecondary)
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
                                .foregroundStyle(FluxTheme.textSecondary)
                        }
                        .buttonStyle(.borderless)
                        .help("复制出口 IP")

                        Button {
                            Task { await vpn.checkExitIP() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                                .foregroundStyle(FluxTheme.textSecondary)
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
                            .foregroundStyle(FluxTheme.cyan)
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                Text("连接后自动检测并验证公网出口 IP")
                    .font(.system(size: 11.5))
                    .foregroundStyle(FluxTheme.textTertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .fluxWell(cornerRadius: 12)
    }

    private func telemetryCard(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.15))
                        .frame(width: 26, height: 26)
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(FluxTheme.textSecondary)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(value)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FluxTheme.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(FluxTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .fluxCard(cornerRadius: 16, accent: tint, accentStrength: 0.14)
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
        guard vpn.status.rttMs > 0 else { return FluxTheme.emerald }
        if vpn.status.rttMs < 150 { return FluxTheme.emerald }
        if vpn.status.rttMs < 260 { return FluxTheme.gold }
        return FluxTheme.coral
    }

    private func modeIcon(_ mode: TransportMode) -> String {
        switch mode {
        case .auto: return "sparkles"
        case .udp: return "bolt.fill"
        case .tls: return "lock.shield.fill"
        }
    }
}
