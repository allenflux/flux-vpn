import SwiftUI

private struct PokeballPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// High-craft 3D Ceramic & Glass Pokéball Electric Orb centerpiece.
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
            return [Color(red: 0.08, green: 0.88, blue: 0.74), Color(red: 0.02, green: 0.54, blue: 0.68)]
        case .connecting, .reconnecting:
            return [Color(red: 1.00, green: 0.80, blue: 0.20), Color(red: 0.90, green: 0.48, blue: 0.06)]
        case .error:
            return [Color(red: 0.96, green: 0.30, blue: 0.36), Color(red: 0.66, green: 0.08, blue: 0.16)]
        case .disconnected:
            return [Color(red: 0.96, green: 0.34, blue: 0.34), Color(red: 0.74, green: 0.12, blue: 0.18)]
        }
    }

    private var auraPrimary: Color {
        switch state {
        case .connected: return FluxTheme.emerald
        case .connecting, .reconnecting: return FluxTheme.gold
        case .error: return FluxTheme.coral
        case .disconnected: return FluxTheme.coral
        }
    }

    private var auraSecondary: Color {
        switch state {
        case .connected: return FluxTheme.gold
        case .connecting, .reconnecting: return FluxTheme.cyan
        case .error: return .orange
        case .disconnected: return FluxTheme.cyan
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            Button(action: action) {
                ZStack {
                    // Ambient spotlight halo
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    auraPrimary.opacity(state == .connected ? 0.34 : (isHovering ? 0.22 : 0.12)),
                                    auraPrimary.opacity(0.05),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 24,
                                endRadius: 84
                            )
                        )
                        .frame(width: 170, height: 170)
                        .scaleEffect(breathe ? 1.06 : 0.95)

                    // Grounded stage shadow beneath floating sphere
                    Ellipse()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 82, height: 16)
                        .blur(radius: 9)
                        .offset(y: 62)

                    // Delicate cyan & gold orbital flux rings (echoing App Icon)
                    ZStack {
                        Ellipse()
                            .stroke(
                                LinearGradient(
                                    colors: [auraPrimary.opacity(0.02), auraPrimary.opacity(state == .connected ? 0.85 : 0.34), auraPrimary.opacity(0.02)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                lineWidth: state == .connected ? 2.0 : 1.3
                            )
                            .frame(width: 150, height: 48)
                            .rotationEffect(.degrees(-18))

                        Ellipse()
                            .stroke(
                                LinearGradient(
                                    colors: [auraSecondary.opacity(0.0), auraSecondary.opacity(state == .connected ? 0.65 : 0.22), auraSecondary.opacity(0.0)],
                                    startPoint: .trailing,
                                    endPoint: .leading
                                ),
                                lineWidth: 1.2
                            )
                            .frame(width: 142, height: 42)
                            .rotationEffect(.degrees(-12))
                    }
                    .opacity(state == .disconnected && !isHovering ? 0.40 : 1.0)

                    // Animated energy ring for Connecting / Connected
                    if state == .connecting || state == .reconnecting || isBusy {
                        Circle()
                            .trim(from: 0.04, to: 0.32)
                            .stroke(
                                AngularGradient(colors: [auraPrimary.opacity(0), auraPrimary], center: .center),
                                style: StrokeStyle(lineWidth: 3.2, lineCap: .round)
                            )
                            .frame(width: 128, height: 128)
                            .rotationEffect(.degrees(orbitAngle))

                        Circle()
                            .trim(from: 0.54, to: 0.82)
                            .stroke(
                                AngularGradient(colors: [FluxTheme.cyan.opacity(0), FluxTheme.cyan], center: .center),
                                style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
                            )
                            .frame(width: 128, height: 128)
                            .rotationEffect(.degrees(-orbitAngle * 1.2))
                    } else if state == .connected {
                        Circle()
                            .stroke(
                                AngularGradient(
                                    colors: [FluxTheme.emerald.opacity(0.10), FluxTheme.cyan.opacity(0.75), FluxTheme.gold.opacity(0.55), FluxTheme.emerald.opacity(0.10)],
                                    center: .center
                                ),
                                lineWidth: 1.8
                            )
                            .frame(width: 126, height: 126)
                            .rotationEffect(.degrees(orbitAngle * 0.22))
                    }

                    // 3D Ceramic Pokéball Sphere
                    ZStack {
                        // Pearl lower hemisphere
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color(white: 0.99), Color(white: 0.88), Color(white: 0.68)],
                                    center: UnitPoint(x: 0.36, y: 0.32),
                                    startRadius: 8,
                                    endRadius: 74
                                )
                            )

                        // Glossy upper ceramic dome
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
                                    colors: [Color.white.opacity(0.52), Color.white.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 68, height: 26)
                            .offset(x: -5, y: -32)

                        // Subtle ambient rim bounce at bottom
                        Ellipse()
                            .fill(auraPrimary.opacity(state == .connected ? 0.30 : 0.10))
                            .frame(width: 60, height: 14)
                            .blur(radius: 4)
                            .offset(y: 42)

                        // Brushed metallic obsidian equatorial band
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.18, green: 0.21, blue: 0.29),
                                        Color(red: 0.07, green: 0.09, blue: 0.14),
                                        Color(red: 0.14, green: 0.17, blue: 0.25)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: 12)
                            .overlay(
                                VStack {
                                    Color.white.opacity(0.16).frame(height: 0.7)
                                    Spacer()
                                    Color.black.opacity(0.55).frame(height: 0.7)
                                }
                            )

                        // Center recessed metallic bezel
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.26, green: 0.30, blue: 0.40), Color(red: 0.08, green: 0.10, blue: 0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 44, height: 44)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.50), radius: 5, y: 2)

                        // Center energy core button
                        Circle()
                            .fill(
                                state == .connected
                                ? RadialGradient(
                                    colors: [Color(red: 0.62, green: 0.97, blue: 1.0), Color(red: 0.06, green: 0.66, blue: 0.95)],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 17
                                )
                                : RadialGradient(
                                    colors: [Color.white, Color(white: 0.85)],
                                    center: UnitPoint(x: 0.35, y: 0.3),
                                    startRadius: 2,
                                    endRadius: 18
                                )
                            )
                            .frame(width: 31, height: 31)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        state == .connected ? FluxTheme.cyan.opacity(0.90) : Color.black.opacity(0.14),
                                        lineWidth: 1.4
                                    )
                            )
                            .shadow(color: state == .connected ? FluxTheme.cyan.opacity(0.90) : .clear, radius: 9)

                        if state == .connected {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 15, weight: .black))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [Color(red: 1.0, green: 0.97, blue: 0.68), FluxTheme.gold],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .shadow(color: FluxTheme.gold.opacity(0.85), radius: 3)
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color(red: 0.14, green: 0.17, blue: 0.24))
                        }
                    }
                    .frame(width: 110, height: 110)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.36), Color.white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.4
                            )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                }
                .scaleEffect(isHovering ? 1.035 : 1.0)
                .animation(.spring(response: 0.28, dampingFraction: 0.68), value: isHovering)
                .animation(.easeInOut(duration: 0.35), value: state)
            }
            .buttonStyle(PokeballPressButtonStyle())
            .disabled(isBusy)
            .onHover { isHovering = $0 }
            .help(state.isActive ? "断开 FluxVPN (⌘K)" : "连接 FluxVPN (⌘K)")

            Text(state.isActive ? "点击断开 · ⌘K" : "点击连接 · ⌘K")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(FluxTheme.textTertiary)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.3).repeatForever(autoreverses: true)) {
                breathe = true
            }
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                orbitAngle = 360
            }
        }
    }
}
