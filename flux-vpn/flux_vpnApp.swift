import SwiftUI

@main
struct flux_vpnApp: App {
    @State private var vpn = VPNManager()

    var body: some Scene {
        Window("FluxVPN", id: "main") {
            ContentView(vpn: vpn)
        }
        .defaultSize(width: 860, height: 630)
        .commands {
            CommandMenu("隧道控制") {
                Button(vpn.status.connectionState.isActive ? "断开 VPN" : "连接 VPN") {
                    Task { await vpn.toggleConnection() }
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("检测当前出口 IP") {
                    Task { await vpn.checkExitIP() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(vpn.status.connectionState != .connected)
            }
        }

        MenuBarExtra {
            MenuBarView(vpn: vpn)
        } label: {
            Image(systemName: menuBarIcon)
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIcon: String {
        switch vpn.status.connectionState {
        case .connected:
            return "bolt.shield.fill"
        case .connecting, .reconnecting:
            return "shield.lefthalf.filled"
        case .disconnected, .error:
            return "shield"
        }
    }
}
