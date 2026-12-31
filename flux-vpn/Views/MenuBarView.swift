import AppKit
import SwiftUI

struct MenuBarView: View {
    let vpn: VPNManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("FluxVPN")
                        .font(.headline)
                    Text(vpn.status.connectionState.displayTitle)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }
                Spacer()
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
            }

            if vpn.status.connectionState == .connected {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Server").foregroundStyle(.secondary)
                        Spacer()
                        Text(vpn.status.serverIP).font(.system(.caption, design: .monospaced))
                    }
                    HStack {
                        Text("Transport").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(vpn.status.transport) · \(vpn.status.cipher)")
                            .font(.caption.weight(.medium))
                    }
                    HStack {
                        Text("Latency").foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1f ms", vpn.status.rttMs))
                            .font(.system(.caption, design: .monospaced))
                    }
                    HStack {
                        Text("Speed").foregroundStyle(.secondary)
                        Spacer()
                        Text("↓ \(ByteFormatter.rate(vpn.status.rxBps))  ↑ \(ByteFormatter.rate(vpn.status.txBps))")
                            .font(.system(.caption, design: .monospaced))
                    }
                }
                .font(.caption)
            }

            Divider()

            Button {
                Task { await vpn.toggleConnection() }
            } label: {
                HStack {
                    Image(systemName: vpn.status.connectionState.isActive ? "stop.fill" : "power")
                    Text(vpn.status.connectionState.isActive ? "Disconnect VPN" : "Connect to VPS")
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(vpn.status.connectionState.isActive ? .red : .accentColor)
            .disabled(vpn.isBusy || vpn.isInstallingHelper)

            HStack {
                Button("Open Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(14)
        .frame(width: 265)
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
