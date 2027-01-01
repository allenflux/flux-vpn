import AppKit
import SwiftUI

private enum LogFilterMode: String, CaseIterable, Identifiable {
    case all = "全部日志"
    case keyEvents = "关键状态"
    case warnings = "告警与重连"

    var id: String { rawValue }
}

private struct ParsedLogEntry: Identifiable {
    let id: Int
    let timestamp: String
    let message: String
    let level: Level

    enum Level {
        case success, warning, error, info

        var dotColor: Color {
            switch self {
            case .success: return FluxTheme.emerald
            case .warning: return FluxTheme.gold
            case .error: return FluxTheme.coral
            case .info: return FluxTheme.cyan.opacity(0.75)
            }
        }
    }

    init(id: Int, raw: String) {
        self.id = id
        if raw.hasPrefix("["), let close = raw.firstIndex(of: "]") {
            let start = raw.index(after: raw.startIndex)
            self.timestamp = String(raw[start..<close])
            let msgStart = raw.index(after: close)
            self.message = String(raw[msgStart...]).trimmingCharacters(in: .whitespaces)
        } else {
            self.timestamp = "--:--:--"
            self.message = raw
        }

        let lower = raw.lowercased()
        if lower.contains("failed") || lower.contains("error") {
            self.level = .error
        } else if lower.contains("interrupted") || lower.contains("failover") || lower.contains("warning") || lower.contains("reconnecting") {
            self.level = .warning
        } else if lower.contains("tunnel up") || lower.contains("reconnected") || lower.contains("rekey completed") || lower.contains("started") {
            self.level = .success
        } else {
            self.level = .info
        }
    }
}

struct LogsView: View {
    let vpn: VPNManager
    @State private var filterMode: LogFilterMode = .all
    @State private var searchText = ""
    @State private var autoScroll = true

    private var entries: [ParsedLogEntry] {
        vpn.logs.enumerated().compactMap { idx, raw in
            let entry = ParsedLogEntry(id: idx, raw: raw)
            switch filterMode {
            case .all:
                break
            case .keyEvents:
                if entry.level == .info { return nil }
            case .warnings:
                if entry.level != .warning && entry.level != .error { return nil }
            }
            let q = searchText.trimmingCharacters(in: .whitespaces)
            if !q.isEmpty && !raw.localizedCaseInsensitiveContains(q) {
                return nil
            }
            return entry
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer().frame(height: 12)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        Text("运行诊断日志")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(FluxTheme.textPrimary)
                        Text("\(entries.count) 条")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .fluxWell(cornerRadius: 99)
                            .foregroundStyle(FluxTheme.textSecondary)
                    }
                    Text("实时流式记录握手认证、UDP / TLS 1.3 容灾切换、无感密钥轮换与动态 IP 重连。")
                        .font(.caption)
                        .foregroundStyle(FluxTheme.textSecondary)
                }

                Spacer()

                Button {
                    let text = entries.map { "[\($0.timestamp)] \($0.message)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    vpn.showToast("已复制 \(entries.count) 条诊断日志")
                } label: {
                    Label("复制日志", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(entries.isEmpty)
            }

            // Filter & Search Toolbar
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    ForEach(LogFilterMode.allCases) { m in
                        let selected = filterMode == m
                        Button {
                            filterMode = m
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? FluxTheme.cardFillElevated : Color.clear)
                                )
                                .foregroundStyle(selected ? FluxTheme.textPrimary : FluxTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .fluxWell(cornerRadius: 10)

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(FluxTheme.textTertiary)
                    TextField("搜索关键字（rekey / TLS / UDP / ip）", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(FluxTheme.textPrimary)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .fluxWell(cornerRadius: 10)

                Toggle("自动滚底", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .foregroundStyle(FluxTheme.textSecondary)
            }

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "terminal")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(FluxTheme.textTertiary)
                    Text(vpn.logs.isEmpty ? "暂无运行日志" : "没有匹配的日志记录")
                        .font(.headline)
                        .foregroundStyle(FluxTheme.textPrimary)
                    Text(vpn.daemonInstalled ? "启动 VPN 连接后将在此实时展示底层隧道事件。" : "请先在「连接总览」安装本地隧道引擎。")
                        .font(.caption)
                        .foregroundStyle(FluxTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fluxWell(cornerRadius: 16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(entries) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Circle()
                                        .fill(entry.level.dotColor)
                                        .frame(width: 6, height: 6)
                                        .offset(y: -1)

                                    Text(entry.timestamp)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(FluxTheme.textTertiary)
                                        .frame(width: 62, alignment: .leading)

                                    Text(entry.message)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(entry.level == .error ? FluxTheme.coral : (entry.level == .warning ? FluxTheme.gold : FluxTheme.textPrimary))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5.5)
                                .background(entry.id.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.02))
                                .id(entry.id)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .fluxWell(cornerRadius: 16)
                    .onChange(of: entries.last?.id) { _, lastId in
                        if autoScroll, let lastId {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }
}
