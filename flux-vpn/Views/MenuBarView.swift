import AppKit
import SwiftUI

struct MenuBarView: View {
    let vpn: VPNManager
    @Environment(\.openWindow) private var openWindow

    private var statusColor: Color {
        switch vpn.status.connectionState {
        case .connected: return Color(red: 0.10, green: 0.86, blue: 0.68)
        case .connecting, .reconnecting: return Color(red: 1.00, green: 0.76, blue: 0.16)
        case .error: return .red
        case .disconnected: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with BrandIcon + status pill
            HStack(spacing: 10) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text("FluxVPN")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(vpn.status.connectionState.displayTitle)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                    }
                }

                Spacer()

                if !vpn.status.transport.isEmpty {
                    Text(vpn.status.transport)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.cyan.opacity(0.16), in: Capsule())
                        .foregroundStyle(.cyan)
                }
            }

            // Live 2x2 Mini Telemetry Grid when connected
            if vpn.status.connectionState == .connected {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    miniTile("延迟", String(format: "%.1f ms", vpn.status.rttMs), .green)
                    miniTile("加密", vpn.status.cipher.uppercased(), .cyan)
                    miniTile("↓ 下载", ByteFormatter.rate(vpn.status.rxBps), .cyan)
                    miniTile("↑ 上传", ByteFormatter.rate(vpn.status.txBps), Color(red: 1.0, green: 0.78, blue: 0.18))
                }

                // Exit IP quick bar
                HStack(spacing: 6) {
                    Image(systemName: "globe.asia.australia.fill")
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                    Text(vpn.exitIP.map { $0.location.isEmpty ? $0.ip : "\($0.ip) · \($0.location)" } ?? vpn.status.serverIP)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    if let ip = vpn.exitIP?.ip {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ip, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .help("复制出口 IP")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // Quick Mode Selector
            Picker("", selection: Binding(
                get: { vpn.profile.resolvedTransportMode },
                set: { vpn.updateTransportMode($0) }
            )) {
                ForEach(TransportMode.allCases) { m in
                    Text(m.shortLabel).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .disabled(vpn.isBusy)

            // Primary Connect / Disconnect button
            Button {
                Task { await vpn.toggleConnection() }
            } label: {
                HStack {
                    Image(systemName: vpn.status.connectionState.isActive ? "stop.fill" : "bolt.fill")
                    Text(vpn.status.connectionState.isActive ? "断开加密隧道" : "一键连接 VPS")
                        .fontWeight(.semibold)
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 10, design: .monospaced))
                        .opacity(0.75)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(vpn.status.connectionState.isActive ? Color(red: 0.90, green: 0.24, blue: 0.28) : Color(red: 0.06, green: 0.72, blue: 0.65))
            .disabled(vpn.isBusy || vpn.isInstallingHelper)

            Divider().opacity(0.5)

            HStack {
                Button("打开主界面") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("设置") {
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
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 296)
    }

    private func miniTile(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.16), lineWidth: 0.7))
    }
}
