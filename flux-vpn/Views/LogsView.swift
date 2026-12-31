import AppKit
import SwiftUI

struct LogsView: View {
    let vpn: VPNManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tunnel Diagnostics & Logs")
                        .font(.title2.bold())
                    Text("Real-time events from flux-vpnd including handshakes, failover, rekeying, and route recovery.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    let text = vpn.logs.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Label("Copy Logs", systemImage: "doc.on.doc")
                }
                .disabled(vpn.logs.isEmpty)
            }

            if vpn.logs.isEmpty {
                ContentUnavailableView(
                    "No Daemon Logs Yet",
                    systemImage: "terminal",
                    description: Text(vpn.daemonInstalled ? "Connect to your VPS to stream handshake and link logs." : "Install the local tunnel service first.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(vpn.logs.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .foregroundStyle(lineColor(line))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }
                        .padding(12)
                    }
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: vpn.logs.count) { _, newCount in
                        if newCount > 0 {
                            proxy.scrollTo(newCount - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(22)
    }

    private func lineColor(_ line: String) -> Color {
        if line.contains("failed") || line.contains("error") || line.contains("interrupted") {
            return .orange
        }
        if line.contains("tunnel UP") || line.contains("reconnected") || line.contains("rekey completed") {
            return .green
        }
        return .primary
    }
}
