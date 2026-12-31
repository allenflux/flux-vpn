import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "连接总览"
    case settings = "节点与安全"
    case logs = "运行日志"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "bolt.shield.fill"
        case .settings: return "slider.horizontal.3"
        case .logs: return "terminal.fill"
        }
    }

    var shortcutHint: String {
        switch self {
        case .dashboard: return "⌘1"
        case .settings: return "⌘2"
        case .logs: return "⌘3"
        }
    }
}
