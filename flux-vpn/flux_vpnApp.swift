import SwiftUI

@main
struct flux_vpnApp: App {
    @State private var vpn = VPNManager()

    var body: some Scene {
        Window("FluxVPN", id: "main") {
            ContentView(vpn: vpn)
        }
        .defaultSize(width: 820, height: 600)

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
            return "lock.shield.fill"
        case .connecting, .reconnecting:
            return "shield.lefthalf.filled"
        case .disconnected, .error:
            return "shield"
        }
    }
}
