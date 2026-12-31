import AppKit
import SwiftUI

struct MenuBarView: View {
    let vpn: VPNManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("FluxVPN")
                        .font(.headline)
                    Text(vpn.status.connectionState.displayTitle)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }
                Spacer()
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
            }

            if vpn.status.connectionState == .connected {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    row("出口节点", vpn.exitIP.map { $0.location.isEmpty ? $0.ip : "\($0.ip) · \($0.location)" } ?? vpn.status.serverIP)
                    row("加密通道", "\(vpn.status.transport) · \(vpn.status.cipher.uppercased())")
                    row("实时延迟", String(format: "%.1f ms", vpn.status.rttMs))
                    row("实时速率", "↓ \(ByteFormatter.rate(vpn.status.rxBps))  ↑ \(ByteFormatter.rate(vpn.status.txBps))")
                }
                .font(.caption)
            }

            Divider()

            Button {
                Task { await vpn.toggleConnection() }
            } label: {
                HStack {
                    Image(systemName: vpn.status.connectionState.isActive ? "stop.fill" : "bolt.fill")
                    Text(vpn.status.connectionState.isActive ? "断开 VPN 连接" : "一键连接 VPS")
                    Spacer()
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(vpn.status.connectionState.isActive ? .red : Color(red: 0.06, green: 0.72, blue: 0.65))
            .disabled(vpn.isBusy || vpn.isInstallingHelper)

            HStack {
                Button("打开主窗口") {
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
        }
        .padding(14)
        .frame(width: 280)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
        }
    }

    private var statusColor: Color {
        switch vpn.status.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .error: return .red
        case .disconnected: return .secondary
        }
    }
}
