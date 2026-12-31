import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var vpn: VPNManager
    @State private var showSecrets = false
    @State private var showFileImporter = false

    private var dnsBinding: Binding<String> {
        Binding(
            get: { vpn.profile.dnsServers.joined(separator: ", ") },
            set: { raw in
                vpn.profile.dnsServers = raw
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("节点与加密设置")
                                .font(.title2.bold())
                            Label(
                                vpn.profile.isConfigured ? "配置完整" : "缺少密钥",
                                systemImage: vpn.profile.isConfigured ? "checkmark.seal.fill" : "exclamationmark.circle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((vpn.profile.isConfigured ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                            .foregroundStyle(vpn.profile.isConfigured ? .green : .orange)
                        }
                        Text("管理 VPS 连接地址、双模传输策略、X25519 / PSK 密钥与 TLS 1.3 SPKI 证书固定。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("导入 JSON", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        if let str = NSPasteboard.general.string(forType: .string) {
                            vpn.importProfileJSON(str)
                        }
                    } label: {
                        Label("粘贴配置", systemImage: "doc.on.clipboard")
                    }
                }

                GroupBox("VPS 服务端地址") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        GridRow {
                            Text("节点备注").foregroundStyle(.secondary)
                            TextField("我的 VPS 节点", text: $vpn.profile.name)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("VPS IP / 域名").foregroundStyle(.secondary)
                            TextField("203.0.113.10", text: $vpn.profile.serverHost)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("监听端口").foregroundStyle(.secondary)
                            HStack {
                                TextField("UDP 端口", value: $vpn.profile.udpPort, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 96)
                                Text("UDP").font(.caption).foregroundStyle(.secondary)
                                Spacer().frame(width: 16)
                                TextField("TLS 端口", value: $vpn.profile.tlsPort, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 96)
                                Text("TLS 1.3 TCP").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("传输与性能优化") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        GridRow {
                            Text("传输模式").foregroundStyle(.secondary)
                            Picker("", selection: $vpn.profile.transportMode) {
                                ForEach(TransportMode.allCases) { m in
                                    Text(m.displayName).tag(m.rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        GridRow {
                            Text("AEAD 加密算法").foregroundStyle(.secondary)
                            Picker("", selection: $vpn.profile.cipher) {
                                ForEach(CipherSuite.allCases) { c in
                                    Text(c.displayName).tag(c.rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        GridRow {
                            Text("隧道 MTU").foregroundStyle(.secondary)
                            HStack {
                                TextField("1380", value: $vpn.profile.mtu, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 96)
                                Text("推荐 1380（已自动开启双向 TCP MSS 钳制防分片）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("恢复推荐值") {
                                    vpn.profile.mtu = 1380
                                    vpn.profile.cipher = CipherSuite.aes256gcm.rawValue
                                    vpn.profile.transportMode = TransportMode.auto.rawValue
                                    vpn.profile.dnsServers = ["1.1.1.1", "8.8.8.8"]
                                    vpn.showToast("已恢复高性能推荐参数")
                                }
                                .controlSize(.small)
                            }
                        }
                        GridRow {
                            Text("隧道 DNS").foregroundStyle(.secondary)
                            TextField("1.1.1.1, 8.8.8.8", text: dnsBinding)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("加密密钥与证书固定")
                                .font(.headline)
                            Spacer()
                            Toggle("显示明文密钥", isOn: $showSecrets)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                            GridRow {
                                Text("服务端公钥").foregroundStyle(.secondary)
                                keyField($vpn.profile.serverPubKey, placeholder: "Base64 X25519 Server Public Key")
                            }
                            GridRow {
                                Text("客户端私钥").foregroundStyle(.secondary)
                                keyField($vpn.profile.clientPrivKey, placeholder: "Base64 X25519 Client Private Key")
                            }
                            GridRow {
                                Text("预共享密钥 PSK").foregroundStyle(.secondary)
                                keyField($vpn.profile.psk, placeholder: "Base64 256-bit PSK")
                            }
                            GridRow {
                                Text("TLS SPKI Pin").foregroundStyle(.secondary)
                                keyField($vpn.profile.tlsSPKIPin, placeholder: "Hex SHA-256 SPKI Pin")
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("本地隧道引擎（flux-vpnd）") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(vpn.daemonInstalled ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                Text(vpn.daemonInstalled ? "运行正常（v\(vpn.status.daemonVersion)）" : "未安装")
                                    .font(.subheadline.weight(.medium))
                            }
                            Text("作为系统 LaunchDaemon 管理 utun 虚拟网卡与防泄漏路由，安装一次后日常使用免密码。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vpn.daemonInstalled ? "重新安装" : "安装引擎") {
                            Task { await vpn.installService() }
                        }
                        .disabled(vpn.isInstallingHelper)
                        if vpn.daemonInstalled {
                            Button("卸载引擎", role: .destructive) {
                                Task { await vpn.uninstallService() }
                            }
                            .disabled(vpn.isBusy)
                        }
                    }
                    .padding(6)
                }

                HStack {
                    Button {
                        if let exported = try? ProfileStore.exportJSON(vpn.profile) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(exported, forType: .string)
                            vpn.showToast("已复制节点配置 JSON 到剪贴板")
                        }
                    } label: {
                        Label("复制配置 JSON", systemImage: "doc.on.doc")
                    }

                    Spacer()

                    Button("保存配置") {
                        vpn.saveProfile()
                    }
                    .buttonStyle(.bordered)

                    if vpn.status.connectionState.isActive {
                        Button("保存并重连") {
                            vpn.saveProfile(silent: true)
                            vpn.showToast("正在应用新配置并重连...")
                            Task {
                                await vpn.disconnect()
                                await vpn.connect()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(22)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    vpn.importProfileJSON(text)
                }
            }
        }
    }

    @ViewBuilder
    private func keyField(_ text: Binding<String>, placeholder: String) -> some View {
        if showSecrets {
            TextField(placeholder, text: text)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
        } else {
            SecureField(placeholder, text: text)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
        }
    }
}
