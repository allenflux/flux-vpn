import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var vpn: VPNManager
    @State private var showSecrets = false
    @State private var showFileImporter = false
    @State private var savedBanner = false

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
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Server & Encryption Settings")
                            .font(.title2.bold())
                        Text("Configure VPS endpoint, dual-mode transport, and X25519 / TLS 1.3 credentials.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import JSON", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        if let str = NSPasteboard.general.string(forType: .string) {
                            vpn.importProfileJSON(str)
                        }
                    } label: {
                        Label("Paste JSON", systemImage: "doc.on.clipboard")
                    }
                }

                GroupBox("VPS Endpoint") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        GridRow {
                            Text("Profile Name").foregroundStyle(.secondary)
                            TextField("My VPS", text: $vpn.profile.name)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Server Host / IP").foregroundStyle(.secondary)
                            TextField("203.0.113.10", text: $vpn.profile.serverHost)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Ports (UDP / TLS)").foregroundStyle(.secondary)
                            HStack {
                                TextField("UDP Port", value: $vpn.profile.udpPort, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 100)
                                Text("UDP").font(.caption).foregroundStyle(.secondary)
                                Spacer().frame(width: 16)
                                TextField("TLS Port", value: $vpn.profile.tlsPort, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 100)
                                Text("TLS 1.3 TCP").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("Transport & Performance") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        GridRow {
                            Text("Transport Mode").foregroundStyle(.secondary)
                            Picker("", selection: $vpn.profile.transportMode) {
                                ForEach(TransportMode.allCases) { m in
                                    Text(m.displayName).tag(m.rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        GridRow {
                            Text("AEAD Cipher").foregroundStyle(.secondary)
                            Picker("", selection: $vpn.profile.cipher) {
                                ForEach(CipherSuite.allCases) { c in
                                    Text(c.displayName).tag(c.rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        GridRow {
                            Text("Tunnel MTU").foregroundStyle(.secondary)
                            HStack {
                                TextField("1380", value: $vpn.profile.mtu, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 100)
                                Text("Recommended: 1380 (TCP MSS auto-clamped)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        GridRow {
                            Text("Tunnel DNS").foregroundStyle(.secondary)
                            TextField("1.1.1.1, 8.8.8.8", text: dnsBinding)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Cryptographic Keys & Pinning")
                                .font(.headline)
                            Spacer()
                            Toggle("Reveal Keys", isOn: $showSecrets)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                            GridRow {
                                Text("Server Public Key").foregroundStyle(.secondary)
                                keyField($vpn.profile.serverPubKey, placeholder: "Base64 X25519 Server Public Key")
                            }
                            GridRow {
                                Text("Client Private Key").foregroundStyle(.secondary)
                                keyField($vpn.profile.clientPrivKey, placeholder: "Base64 X25519 Client Private Key")
                            }
                            GridRow {
                                Text("Pre-Shared Key (PSK)").foregroundStyle(.secondary)
                                keyField($vpn.profile.psk, placeholder: "Base64 256-bit PSK")
                            }
                            GridRow {
                                Text("TLS 1.3 SPKI Pin").foregroundStyle(.secondary)
                                keyField($vpn.profile.tlsSPKIPin, placeholder: "Hex SHA-256 SPKI Pin")
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("Local Tunnel Service (flux-vpnd)") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(vpn.daemonInstalled ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                Text(vpn.daemonInstalled ? "Installed & Running (v\(vpn.status.daemonVersion))" : "Not Installed")
                                    .font(.subheadline.weight(.medium))
                            }
                            Text("Runs as a local root LaunchDaemon to manage utun routes and DNS with zero repeated password prompts.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vpn.daemonInstalled ? "Reinstall" : "Install Service") {
                            Task { await vpn.installService() }
                        }
                        .disabled(vpn.isInstallingHelper)
                        if vpn.daemonInstalled {
                            Button("Uninstall", role: .destructive) {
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
                        }
                    } label: {
                        Label("Copy Profile JSON", systemImage: "doc.on.doc")
                    }

                    Spacer()

                    if savedBanner {
                        Text("Saved")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }

                    Button("Save Configuration") {
                        vpn.saveProfile()
                        savedBanner = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            savedBanner = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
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
