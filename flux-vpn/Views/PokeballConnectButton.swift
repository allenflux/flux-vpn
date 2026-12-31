import SwiftUI

/// Pokémon-inspired Electric Energy Orb connect button with smooth hover, glow, and state animations.
struct PokeballConnectButton: View {
    let state: ConnectionState
    let isBusy: Bool
    let action: () -> Void

    @State private var isHovering = false
    @State private var pulse = false
    @State private var spinAngle: Double = 0

    private var topDomeColors: [Color] {
        switch state {
        case .connected:
            return [Color(red: 0.08, green: 0.84, blue: 0.68), Color(red: 0.02, green: 0.62, blue: 0.72)]
        case .connecting, .reconnecting:
            return [Color(red: 1.0, green: 0.76, blue: 0.14), Color(red: 0.94, green: 0.52, blue: 0.08)]
        case .error:
            return [Color(red: 0.96, green: 0.28, blue: 0.34), Color(red: 0.72, green: 0.10, blue: 0.18)]
        case .disconnected:
            return [Color(red: 0.95, green: 0.26, blue: 0.28), Color(red: 0.78, green: 0.11, blue: 0.17)]
        }
    }

    private var auraColor: Color {
        switch state {
        case .connected: return Color(red: 0.10, green: 0.86, blue: 0.74)
        case .connecting, .reconnecting: return Color(red: 1.0, green: 0.78, blue: 0.18)
        case .error: return .red
        case .disconnected: return Color(red: 0.95, green: 0.28, blue: 0.30)
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                // Soft ambient electric aura
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                auraColor.opacity(state == .connected ? 0.38 : (isHovering ? 0.24 : 0.14)),
                                auraColor.opacity(0.0)
                            ],
                            center: .center,
                            startRadius: 24,
                            endRadius: 74
                        )
                    )
                    .frame(width: 148, height: 148)
                    .scaleEffect(pulse ? 1.07 : 0.95)

                // Outer rotating electric arc while connecting/reconnecting
                if state == .connecting || state == .reconnecting || isBusy {
                    Circle()
                        .trim(from: 0.06, to: 0.34)
                        .stroke(
                            AngularGradient(colors: [auraColor.opacity(0), auraColor], center: .center),
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                        )
                        .frame(width: 122, height: 122)
                        .rotationEffect(.degrees(spinAngle))

                    Circle()
                        .trim(from: 0.56, to: 0.84)
                        .stroke(
                            AngularGradient(colors: [Color.cyan.opacity(0), Color.cyan], center: .center),
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                        )
                        .frame(width: 122, height: 122)
                        .rotationEffect(.degrees(-spinAngle * 1.15))
                } else if state == .connected {
                    Circle()
                        .stroke(auraColor.opacity(0.55), lineWidth: 2)
                        .frame(width: 120, height: 120)
                }

                // Main Pokéball-inspired Sphere
                ZStack {
                    // Bottom pearl hemisphere
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.white, Color(white: 0.86)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Top colored dome
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: topDomeColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Color.clear
                    }

                    // Glossy specular highlight on top dome
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.42), Color.white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 64, height: 30)
                        .offset(y: -27)

                    // Equatorial metallic obsidian band
                    Rectangle()
                        .fill(Color(red: 0.11, green: 0.13, blue: 0.18))
                        .frame(height: 11)

                    // Outer dark ring of center button
                    Circle()
                        .fill(Color(red: 0.11, green: 0.13, blue: 0.18))
                        .frame(width: 40, height: 40)

                    // Glowing core button
                    Circle()
                        .fill(
                            state == .connected
                            ? LinearGradient(colors: [Color.cyan, Color(red: 0.08, green: 0.82, blue: 0.66)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : LinearGradient(colors: [Color.white, Color(white: 0.90)], startPoint: .top, endPoint: .bottom)
                        )
                        .frame(width: 28, height: 28)
                        .shadow(color: state == .connected ? Color.cyan.opacity(0.85) : .clear, radius: 6)

                    // Core glyph
                    Image(systemName: state == .connected ? "bolt.fill" : "power")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(state == .connected ? Color(red: 0.05, green: 0.10, blue: 0.16) : Color(red: 0.15, green: 0.17, blue: 0.22))
                }
                .frame(width: 102, height: 102)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
            }
            .scaleEffect(isHovering ? 1.04 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.68), value: isHovering)
            .animation(.easeInOut(duration: 0.35), value: state)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .onHover { hovering in
            isHovering = hovering
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                pulse = true
            }
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                spinAngle = 360
            }
        }
        .help(state.isActive ? "断开 FluxVPN (⌘K)" : "连接 FluxVPN (⌘K)")
    }
}
