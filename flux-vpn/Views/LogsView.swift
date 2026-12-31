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
            case .success: return Color(red: 0.10, green: 0.86, blue: 0.68)
            case .warning: return Color(red: 1.00, green: 0.76, blue: 0.16)
            case .error: return Color(red: 0.96, green: 0.30, blue: 0.36)
            case .info: return Color.cyan.opacity(0.75)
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
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("运行诊断日志")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("\(entries.count) 条")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    Text("实时流式记录握手认证、UDP / TLS 1.3 容灾切换、无感密钥轮换与动态 IP 重连。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                .disabled(entries.isEmpty)
            }

            // Filter & Search toolbar
            HStack(spacing: 12) {
                Picker("", selection: $filterMode) {
                    ForEach(LogFilterMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("过滤关键字（rekey / TLS / UDP / ip）", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

                Toggle("自动滚底", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            if entries.isEmpty {
                ContentUnavailableView(
                    vpn.logs.isEmpty ? "暂无运行日志" : "没有匹配的日志记录",
                    systemImage: "terminal",
                    description: Text(vpn.daemonInstalled ? "启动 VPN 连接后将在此实时显示底层引擎日志。" : "请先在「连接总览」安装本地隧道引擎。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                                        .foregroundStyle(.secondary)
                                        .frame(width: 60, alignment: .leading)

                                    Text(entry.message)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(entry.level == .error ? Color(red: 1.0, green: 0.45, blue: 0.48) : (entry.level == .warning ? .orange : .primary))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(entry.id.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))
                                .id(entry.id)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    )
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
        .padding(22)
    }
}
