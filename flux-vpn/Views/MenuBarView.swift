import AppKit
import SwiftUI

struct MenuBarView: View {
    let vpn: VPNManager
    @Environment(\.openWindow) private var openWindow

    private var accent: Color {
        FluxTheme.stateAccent(vpn.status.connectionState)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Header
            HStack(spacing: 10) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text("FluxVPN")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(FluxTheme.textPrimary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accent)
                            .frame(width: 6.5, height: 6.5)
                            .shadow(color: accent.opacity(0.8), radius: 3)
                        Text(vpn.status.connectionState.displayTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(FluxTheme.textSecondary)
                    }
                }

                Spacer()

                if !vpn.status.transport.isEmpty {
                    Text(vpn.status.transport)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(FluxTheme.emerald.opacity(0.15), in: Capsule())
                        .overlay(Capsule().strokeBorder(FluxTheme.emerald.opacity(0.32), lineWidth: 0.7))
                        .foregroundStyle(FluxTheme.emerald)
                }
            }

            // Live Telemetry Grid when connected
            if vpn.status.connectionState == .connected {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    miniTile("延迟", String(format: "%.1f ms", vpn.status.rttMs), FluxTheme.emerald)
                    miniTile("加密", vpn.status.cipher.uppercased(), FluxTheme.cyan)
                    miniTile("↓ 下载", ByteFormatter.rate(vpn.status.rxBps), FluxTheme.cyan)
                    miniTile("↑ 上传", ByteFormatter.rate(vpn.status.txBps), FluxTheme.gold)
                }

                HStack(spacing: 7) {
                    Image(systemName: "globe.asia.australia.fill")
                        .font(.caption2)
                        .foregroundStyle(FluxTheme.emerald)
                    Text(vpn.exitIP.map { $0.location.isEmpty ? $0.ip : "\($0.ip) · \($0.location)" } ?? vpn.status.serverIP)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FluxTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if let ip = vpn.exitIP?.ip {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ip, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(FluxTheme.textSecondary)
                        }
                        .buttonStyle(.borderless)
                        .help("复制出口 IP")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .fluxWell(cornerRadius: 9)
            }

            // Custom Obsidian Segmented Transport Switcher
            HStack(spacing: 3) {
                ForEach(TransportMode.allCases) { m in
                    let isSelected = vpn.profile.resolvedTransportMode == m
                    Button {
                        vpn.updateTransportMode(m)
                    } label: {
                        Text(m.shortLabel)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? FluxTheme.cardFillElevated : Color.clear)
                            )
                            .foregroundStyle(isSelected ? FluxTheme.textPrimary : FluxTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .disabled(vpn.isBusy)
                }
            }
            .padding(3)
            .fluxWell(cornerRadius: 10)

            // Primary Tactile Action Button
            Button {
                Task { await vpn.toggleConnection() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: vpn.status.connectionState.isActive ? "stop.fill" : "bolt.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text(vpn.status.connectionState.isActive ? "断开加密隧道" : "一键连接 VPS")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 10, design: .monospaced))
                        .opacity(0.75)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: vpn.status.connectionState.isActive
                                ? [FluxTheme.coral, Color(red: 0.76, green: 0.14, blue: 0.20)]
                                : [FluxTheme.emerald, Color(red: 0.04, green: 0.64, blue: 0.68)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                )
                .foregroundStyle(vpn.status.connectionState.isActive ? .white : Color(red: 0.03, green: 0.08, blue: 0.10))
            }
            .buttonStyle(.plain)
            .disabled(vpn.isBusy || vpn.isInstallingHelper)

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)

            HStack {
                Button("打开主窗口") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("节点设置") {
                    vpn.selectedTab = .settings
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("退出") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(FluxTheme.textSecondary)
        }
        .padding(15)
        .frame(width: 304)
        .background(
            LinearGradient(
                colors: [FluxTheme.canvasTop, FluxTheme.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func miniTile(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 5.5, height: 5.5)
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(FluxTheme.textTertiary)
            }
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(FluxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .fluxWell(cornerRadius: 10)
    }
}
