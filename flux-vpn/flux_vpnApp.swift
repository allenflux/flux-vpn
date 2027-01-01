import AppKit
import SwiftUI

@main
struct flux_vpnApp: App {
    @State private var vpn = VPNManager()

    var body: some Scene {
        Window("FluxVPN", id: "main") {
            ContentView(vpn: vpn)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 650)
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

                Divider()

                Button("连接总览") { vpn.selectedTab = .dashboard }
                    .keyboardShortcut("1", modifiers: .command)
                Button("节点与安全") { vpn.selectedTab = .settings }
                    .keyboardShortcut("2", modifiers: .command)
                Button("运行日志") { vpn.selectedTab = .logs }
                    .keyboardShortcut("3", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView(vpn: vpn)
                .preferredColorScheme(.dark)
        } label: {
            Image(nsImage: MenuBarIconRenderer.image(for: vpn.status.connectionState))
                .accessibilityLabel("FluxVPN")
        }
        .menuBarExtraStyle(.window)
    }
}
