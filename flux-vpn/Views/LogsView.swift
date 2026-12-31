import AppKit
import SwiftUI

struct LogsView: View {
    let vpn: VPNManager
    @State private var onlyWarnings = false
    @State private var searchText = ""
    @State private var autoScroll = true

    private var filteredLogs: [String] {
        vpn.logs.filter { line in
            if onlyWarnings {
                let lower = line.lowercased()
                let isWarn = lower.contains("failed") || lower.contains("error") || lower.contains("interrupted") || lower.contains("reconnect") || lower.contains("failover")
                if !isWarn { return false }
            }
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                return line.localizedCaseInsensitiveContains(searchText)
            }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("运行诊断日志")
                        .font(.title2.bold())
                    Text("实时展示握手认证、UDP/TLS 切换、无感密钥轮换与断线恢复事件。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    let text = filteredLogs.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    vpn.showToast("已复制 \(filteredLogs.count) 条日志")
                } label: {
                    Label("复制日志", systemImage: "doc.on.doc")
                }
                .disabled(filteredLogs.isEmpty)
            }

            HStack(spacing: 12) {
                Picker("", selection: $onlyWarnings) {
                    Text("全部 (\(vpn.logs.count))").tag(false)
                    Text("告警与重连").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                TextField("搜索关键字（如 rekey / TLS / UDP）", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Toggle("自动滚动", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            if filteredLogs.isEmpty {
                ContentUnavailableView(
                    vpn.logs.isEmpty ? "暂无引擎日志" : "没有匹配的日志记录",
                    systemImage: "terminal",
                    description: Text(vpn.daemonInstalled ? "连接 VPN 后将在此实时展示握手与隧道诊断信息。" : "请先安装本地隧道引擎。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(filteredLogs.enumerated()), id: \.offset) { idx, line in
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
                    .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    .onChange(of: filteredLogs.count) { _, newCount in
                        if autoScroll && newCount > 0 {
                            proxy.scrollTo(newCount - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(22)
    }

    private func lineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("failed") || lower.contains("error") || lower.contains("interrupted") {
            return .orange
        }
        if lower.contains("tunnel up") || lower.contains("reconnected") || lower.contains("rekey completed") {
            return .green
        }
        return .primary
    }
}
