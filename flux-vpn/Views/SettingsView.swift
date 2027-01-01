import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var vpn: VPNManager
    @State private var showSecrets = false
    @State private var showFileImporter = false
    @State private var isDropTargeted = false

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
                Spacer().frame(height: 12)

                // Header
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 10) {
                            Text("节点与安全设置")
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                                .foregroundStyle(FluxTheme.textPrimary)

                            Label(
                                vpn.profile.isConfigured ? "配置就绪" : "待导入密钥",
                                systemImage: vpn.profile.isConfigured ? "checkmark.seal.fill" : "exclamationmark.circle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background((vpn.profile.isConfigured ? FluxTheme.emerald : FluxTheme.gold).opacity(0.15), in: Capsule())
                            .foregroundStyle(vpn.profile.isConfigured ? FluxTheme.emerald : FluxTheme.gold)

                            if vpn.hasUnsavedProfileChanges {
                                Text("未保存修改")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(FluxTheme.gold.opacity(0.16), in: Capsule())
                                    .foregroundStyle(FluxTheme.gold)
                            }
                        }
                        Text("支持直接拖入 client-profile.json；多台设备可导入同一份配置文件并发在线。")
                            .font(.caption)
                            .foregroundStyle(FluxTheme.textSecondary)
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("导入 JSON", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            if let str = NSPasteboard.general.string(forType: .string) {
                                vpn.importProfileJSON(str)
                            } else {
                                vpn.showToast("剪贴板为空", isError: true)
                            }
                        } label: {
                            Label("粘贴配置", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // Drag & drop onboarding box when empty
                if !vpn.profile.isConfigured {
                    HStack(spacing: 14) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.title2)
                            .foregroundStyle(FluxTheme.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("拖入 client-profile.json 即可快速完成配置")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(FluxTheme.textPrimary)
                            Text("自动填入 VPS 节点地址、X25519 密钥、PSK 与 TLS 1.3 SPKI Pin。")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textSecondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(FluxTheme.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(FluxTheme.cyan.opacity(0.36), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
                    )
                }

                // Card 1: VPS Endpoint
                settingsCard(
                    title: "VPS 服务端节点",
                    subtitle: "公网连接地址与 UDP / TLS 1.3 双通道端口",
                    icon: "server.rack",
                    tint: FluxTheme.cyan
                ) {
                    formRow("节点备注") {
                        recessedTextField("我的 VPS 节点", text: $vpn.profile.name, monospaced: false)
                    }
                    formRow("VPS IP / 域名") {
                        recessedTextField("203.0.113.10", text: $vpn.profile.serverHost, monospaced: true)
                    }
                    formRow("双模监听端口") {
                        HStack(spacing: 10) {
                            recessedNumberField("4433", value: $vpn.profile.udpPort)
                                .frame(width: 96)
                            Text("UDP 主通道")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textSecondary)

                            Spacer().frame(width: 12)

                            recessedNumberField("4433", value: $vpn.profile.tlsPort)
                                .frame(width: 96)
                            Text("TLS 1.3 备用")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textSecondary)
                            Spacer()
                        }
                    }
                }

                // Card 2: Transport & Performance
                settingsCard(
                    title: "传输协议与性能调优",
                    subtitle: "硬件加速 AEAD 算法、防分片 MTU 与防泄漏隧道 DNS",
                    icon: "bolt.fill",
                    tint: FluxTheme.gold,
                    trailing: {
                        Button("恢复推荐参数") {
                            vpn.profile.mtu = 1380
                            vpn.profile.cipher = CipherSuite.aes256gcm.rawValue
                            vpn.profile.transportMode = TransportMode.auto.rawValue
                            vpn.profile.dnsServers = ["1.1.1.1", "8.8.8.8"]
                            vpn.showToast("已恢复高性能推荐参数")
                        }
                        .controlSize(.small)
                    }
                ) {
                    formRow("默认传输模式") {
                        Picker("", selection: $vpn.profile.transportMode) {
                            ForEach(TransportMode.allCases) { m in
                                Text(m.displayName).tag(m.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    formRow("AEAD 加密算法") {
                        Picker("", selection: $vpn.profile.cipher) {
                            ForEach(CipherSuite.allCases) { c in
                                Text(c.displayName).tag(c.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    formRow("隧道 MTU") {
                        HStack(spacing: 10) {
                            recessedNumberField("1380", value: $vpn.profile.mtu)
                                .frame(width: 96)
                            Text("推荐 1380（两端已启用 TCP MSS 钳制防分片）")
                                .font(.caption)
                                .foregroundStyle(FluxTheme.textSecondary)
                            Spacer()
                        }
                    }
                    formRow("隧道 DNS") {
                        recessedTextField("1.1.1.1, 8.8.8.8", text: dnsBinding, monospaced: true)
                    }
                }

                // Card 3: Cryptographic Keys
                settingsCard(
                    title: "加密密钥与证书固定",
                    subtitle: "X25519 双向认证、256-bit PSK 与 TLS 1.3 SPKI Pin",
                    icon: "key.fill",
                    tint: FluxTheme.indigo,
                    trailing: {
                        Toggle("显示明文", isOn: $showSecrets)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                ) {
                    formRow("服务端公钥") {
                        keyField($vpn.profile.serverPubKey, placeholder: "Base64 X25519 Server Public Key")
                    }
                    formRow("客户端私钥") {
                        keyField($vpn.profile.clientPrivKey, placeholder: "Base64 X25519 Client Private Key")
                    }
                    formRow("预共享密钥 PSK") {
                        keyField($vpn.profile.psk, placeholder: "Base64 256-bit PSK")
                    }
                    formRow("TLS SPKI Pin") {
                        keyField($vpn.profile.tlsSPKIPin, placeholder: "Hex SHA-256 SPKI Pin")
                    }
                }

                // Card 4: Local Privileged Daemon
                settingsCard(
                    title: "本地隧道守护引擎（flux-vpnd）",
                    subtitle: "系统级 utun 管理进程，授权安装一次后日常一键免密连接",
                    icon: "cpu.fill",
                    tint: vpn.daemonInstalled ? FluxTheme.emerald : FluxTheme.gold
                ) {
                    HStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(vpn.daemonInstalled ? FluxTheme.emerald : FluxTheme.gold)
                                .frame(width: 8, height: 8)
                            Text(vpn.daemonInstalled ? "运行正常 · 版本 v\(vpn.status.daemonVersion)" : "尚未安装")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(FluxTheme.textPrimary)
                        }
                        Spacer()
                        Button(vpn.daemonInstalled ? "重新安装 / 更新" : "立即安装引擎") {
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
                }

                // Footer action bar
                HStack(spacing: 10) {
                    Button {
                        if let exported = try? ProfileStore.exportJSON(vpn.profile) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(exported, forType: .string)
                            vpn.showToast("已复制完整 JSON 配置到剪贴板")
                        }
                    } label: {
                        Label("复制配置 JSON", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button("保存配置") {
                        vpn.saveProfile()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!vpn.hasUnsavedProfileChanges)

                    if vpn.status.connectionState.isActive {
                        Button("保存并重新连接") {
                            vpn.saveProfile(silent: true)
                            vpn.showToast("正在应用配置并重连...")
                            Task {
                                await vpn.disconnect()
                                await vpn.connect()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FluxTheme.emerald)
                        .foregroundStyle(.black)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(FluxTheme.cyan, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                .background(FluxTheme.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(14)
                .opacity(isDropTargeted ? 1 : 0)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    vpn.importProfileFile(url)
                }
            }
            return true
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                vpn.importProfileFile(url)
            }
        }
    }

    private func settingsCard<Content: View, Trailing: View>(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 30, height: 30)
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(FluxTheme.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(FluxTheme.textTertiary)
                }
                Spacer()
                trailing()
            }

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)

            VStack(spacing: 11) {
                content()
            }
        }
        .padding(18)
        .fluxCard(cornerRadius: 18)
    }

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(FluxTheme.textSecondary)
                .frame(width: 112, alignment: .trailing)
            content()
        }
    }

    private func recessedTextField(_ placeholder: String, text: Binding<String>, monospaced: Bool) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
            .foregroundStyle(FluxTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .fluxWell(cornerRadius: 9)
    }

    private func recessedNumberField(_ placeholder: String, value: Binding<Int>) -> some View {
        TextField(placeholder, value: value, format: .number)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(FluxTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .fluxWell(cornerRadius: 9)
    }

    @ViewBuilder
    private func keyField(_ text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 8) {
            Group {
                if showSecrets {
                    TextField(placeholder, text: text)
                } else {
                    SecureField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(FluxTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .fluxWell(cornerRadius: 9)

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text.wrappedValue, forType: .string)
                vpn.showToast("已复制到剪贴板")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(FluxTheme.textSecondary)
                    .frame(width: 28, height: 28)
                    .fluxWell(cornerRadius: 8)
            }
            .buttonStyle(.plain)
            .disabled(text.wrappedValue.isEmpty)
            .help("复制此字段")
        }
    }
}
