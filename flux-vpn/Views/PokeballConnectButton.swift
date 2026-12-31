import SwiftUI

private struct PokeballPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// Bespoke 3D ceramic-and-glass Pokéball Electric Orb button mirroring the FluxVPN app icon.
struct PokeballConnectButton: View {
    let state: ConnectionState
    let isBusy: Bool
    let action: () -> Void

    @State private var isHovering = false
    @State private var breathe = false
    @State private var orbitAngle: Double = 0

    private var topDomeColors: [Color] {
        switch state {
        case .connected:
            return [Color(red: 0.09, green: 0.86, blue: 0.72), Color(red: 0.02, green: 0.56, blue: 0.68)]
        case .connecting, .reconnecting:
            return [Color(red: 1.00, green: 0.78, blue: 0.16), Color(red: 0.92, green: 0.48, blue: 0.06)]
        case .error:
            return [Color(red: 0.96, green: 0.28, blue: 0.34), Color(red: 0.68, green: 0.08, blue: 0.16)]
        case .disconnected:
            return [Color(red: 0.95, green: 0.32, blue: 0.32), Color(red: 0.76, green: 0.12, blue: 0.18)]
        }
    }

    private var auraPrimary: Color {
        switch state {
        case .connected: return Color(red: 0.12, green: 0.88, blue: 0.82)
        case .connecting, .reconnecting: return Color(red: 1.00, green: 0.80, blue: 0.20)
        case .error: return Color(red: 0.96, green: 0.28, blue: 0.34)
        case .disconnected: return Color(red: 0.95, green: 0.32, blue: 0.34)
        }
    }

    private var auraSecondary: Color {
        switch state {
        case .connected: return Color(red: 1.00, green: 0.82, blue: 0.25)
        case .connecting, .reconnecting: return .cyan
        case .error: return .orange
        case .disconnected: return .cyan
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: action) {
                ZStack {
                    // 1. Multi-layer atmospheric radial aura
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    auraPrimary.opacity(state == .connected ? 0.36 : (isHovering ? 0.24 : 0.14)),
                                    auraPrimary.opacity(0.06),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 26,
                                endRadius: 80
                            )
                        )
                        .frame(width: 162, height: 162)
                        .scaleEffect(breathe ? 1.06 : 0.95)

                    // 2. Signature tilted cyan & gold orbital flux rings (inspired by App Icon)
                    ZStack {
                        Ellipse()
                            .stroke(
                                LinearGradient(
                                    colors: [auraPrimary.opacity(0.05), auraPrimary.opacity(state == .connected ? 0.80 : 0.32), auraPrimary.opacity(0.05)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                lineWidth: state == .connected ? 2.2 : 1.5
                            )
                            .frame(width: 146, height: 48)
                            .rotationEffect(.degrees(-18))

                        Ellipse()
                            .stroke(
                                LinearGradient(
                                    colors: [auraSecondary.opacity(0.0), auraSecondary.opacity(state == .connected ? 0.65 : 0.22), auraSecondary.opacity(0.0)],
                                    startPoint: .trailing,
                                    endPoint: .leading
                                ),
                                lineWidth: 1.3
                            )
                            .frame(width: 140, height: 42)
                            .rotationEffect(.degrees(-12))
                    }
                    .opacity(state == .disconnected && !isHovering ? 0.35 : 1.0)

                    // 3. Active spinner arcs during handshake / reconnect
                    if state == .connecting || state == .reconnecting || isBusy {
                        Circle()
                            .trim(from: 0.04, to: 0.32)
                            .stroke(
                                AngularGradient(colors: [auraPrimary.opacity(0), auraPrimary], center: .center),
                                style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                            )
                            .frame(width: 126, height: 126)
                            .rotationEffect(.degrees(orbitAngle))

                        Circle()
                            .trim(from: 0.54, to: 0.82)
                            .stroke(
                                AngularGradient(colors: [Color.cyan.opacity(0), Color.cyan], center: .center),
                                style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
                            )
                            .frame(width: 126, height: 126)
                            .rotationEffect(.degrees(-orbitAngle * 1.2))
                    } else if state == .connected {
                        Circle()
                            .stroke(
                                AngularGradient(
                                    colors: [auraPrimary.opacity(0.15), auraPrimary.opacity(0.75), auraSecondary.opacity(0.65), auraPrimary.opacity(0.15)],
                                    center: .center
                                ),
                                lineWidth: 2.0
                            )
                            .frame(width: 124, height: 124)
                            .rotationEffect(.degrees(orbitAngle * 0.25))
                    }

                    // 4. Tactile 3D Ceramic Pokéball Sphere
                    ZStack {
                        // Pearl lower hemisphere with studio bounce shading
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color.white, Color(white: 0.90), Color(white: 0.74)],
                                    center: UnitPoint(x: 0.38, y: 0.35),
                                    startRadius: 8,
                                    endRadius: 72
                                )
                            )

                        // Glossy upper dome
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: topDomeColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Color.clear
                        }

                        // Curved ceramic specular highlight
                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.50), Color.white.opacity(0.04)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 68, height: 28)
                            .offset(x: -5, y: -30)

                        // Subtle rim bounce light at bottom
                        Ellipse()
                            .fill(auraPrimary.opacity(state == .connected ? 0.26 : 0.08))
                            .frame(width: 58, height: 14)
                            .blur(radius: 3)
                            .offset(y: 41)

                        // Brushed obsidian metallic equatorial band
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.16, green: 0.19, blue: 0.26),
                                        Color(red: 0.08, green: 0.10, blue: 0.14),
                                        Color(red: 0.14, green: 0.17, blue: 0.24)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: 12)
                            .overlay(
                                VStack {
                                    Color.white.opacity(0.14).frame(height: 0.7)
                                    Spacer()
                                    Color.black.opacity(0.45).frame(height: 0.7)
                                }
                            )

                        // Metallic outer bezel for center core
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.24, green: 0.28, blue: 0.36), Color(red: 0.08, green: 0.10, blue: 0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 44, height: 44)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)

                        // Glowing center energy core
                        Circle()
                            .fill(
                                state == .connected
                                ? RadialGradient(
                                    colors: [Color(red: 0.56, green: 0.96, blue: 1.0), Color(red: 0.06, green: 0.68, blue: 0.96)],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 17
                                )
                                : RadialGradient(
                                    colors: [Color.white, Color(white: 0.86)],
                                    center: UnitPoint(x: 0.35, y: 0.3),
                                    startRadius: 2,
                                    endRadius: 18
                                )
                            )
                            .frame(width: 31, height: 31)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        state == .connected ? Color.cyan.opacity(0.85) : Color.black.opacity(0.12),
                                        lineWidth: 1.5
                                    )
                            )
                            .shadow(color: state == .connected ? Color.cyan.opacity(0.90) : .clear, radius: 8)

                        // Electric-gold Pikachu thunderbolt when connected; crisp power glyph when idle
                        if state == .connected {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 15, weight: .black))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [Color(red: 1.0, green: 0.96, blue: 0.62), Color(red: 1.0, green: 0.76, blue: 0.10)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .shadow(color: Color.yellow.opacity(0.75), radius: 3)
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color(red: 0.16, green: 0.19, blue: 0.26))
                        }
                    }
                    .frame(width: 108, height: 108)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.32), Color.white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
                }
                .scaleEffect(isHovering ? 1.035 : 1.0)
                .animation(.spring(response: 0.28, dampingFraction: 0.68), value: isHovering)
                .animation(.easeInOut(duration: 0.35), value: state)
            }
            .buttonStyle(PokeballPressButtonStyle())
            .disabled(isBusy)
            .onHover { isHovering = $0 }
            .help(state.isActive ? "断开 FluxVPN (⌘K)" : "连接 FluxVPN (⌘K)")

            Text(state.isActive ? "点击断开 · ⌘K" : "点击启动 · ⌘K")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                breathe = true
            }
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                orbitAngle = 360
            }
        }
    }
}
