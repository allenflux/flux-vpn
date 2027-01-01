import SwiftUI

/// Unified Deep Midnight Obsidian + Pokémon Electric design tokens for FluxVPN.
enum FluxTheme {
    // Layered dark obsidian depth hierarchy (harmonized with the Pokémon App Icon backdrop)
    static let canvasTop = Color(red: 0.055, green: 0.075, blue: 0.135)      // #0E1322
    static let canvasBottom = Color(red: 0.038, green: 0.050, blue: 0.095)   // #0A0D18
    static let sidebarBg = Color(red: 0.047, green: 0.063, blue: 0.114)      // #0C101D
    static let cardFill = Color(red: 0.086, green: 0.114, blue: 0.192)       // #161D31
    static let cardFillElevated = Color(red: 0.106, green: 0.141, blue: 0.235)
    static let wellFill = Color(red: 0.043, green: 0.058, blue: 0.106)       // #0B0F1B
    static let inputFill = Color(red: 0.055, green: 0.074, blue: 0.132)

    // Signature Pokémon Electric accents
    static let cyan = Color(red: 0.13, green: 0.85, blue: 0.94)
    static let emerald = Color(red: 0.09, green: 0.86, blue: 0.68)
    static let gold = Color(red: 1.00, green: 0.79, blue: 0.20)
    static let coral = Color(red: 0.95, green: 0.30, blue: 0.33)
    static let indigo = Color(red: 0.44, green: 0.52, blue: 1.00)

    // Typography hierarchy
    static let textPrimary = Color(red: 0.96, green: 0.97, blue: 0.99)
    static let textSecondary = Color(red: 0.62, green: 0.68, blue: 0.79)
    static let textTertiary = Color(red: 0.42, green: 0.48, blue: 0.60)

    // Top-edge specular hairline border (gives cards tactile glass-metal elevation)
    static func cardBorder(accent: Color? = nil, accentStrength: Double = 0.0) -> LinearGradient {
        if let accent, accentStrength > 0 {
            return LinearGradient(
                colors: [
                    accent.opacity(accentStrength),
                    Color.white.opacity(0.11),
                    Color.white.opacity(0.03)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.14),
                Color.white.opacity(0.05),
                Color.white.opacity(0.02)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var wellBorder: Color {
        Color.white.opacity(0.065)
    }

    static func stateAccent(_ state: ConnectionState) -> Color {
        switch state {
        case .connected: return emerald
        case .connecting, .reconnecting: return gold
        case .error: return coral
        case .disconnected: return indigo
        }
    }
}

/// Reusable tactile elevated obsidian card modifier with top-edge specular highlight and soft depth shadow.
struct FluxCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    var accent: Color? = nil
    var accentStrength: Double = 0

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [FluxTheme.cardFillElevated.opacity(0.92), FluxTheme.cardFill.opacity(0.96)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    if let accent, accentStrength > 0 {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [accent.opacity(accentStrength * 0.22), Color.clear],
                                    center: .topLeading,
                                    startRadius: 8,
                                    endRadius: 240
                                )
                            )
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(FluxTheme.cardBorder(accent: accent, accentStrength: accentStrength), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.32), radius: 14, y: 7)
    }
}

/// Reusable recessed dark well modifier for inputs, charts, pipelines, and log consoles.
struct FluxWellModifier: ViewModifier {
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(FluxTheme.wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(FluxTheme.wellBorder, lineWidth: 1)
            )
    }
}

extension View {
    func fluxCard(cornerRadius: CGFloat = 18, accent: Color? = nil, accentStrength: Double = 0) -> some View {
        modifier(FluxCardModifier(cornerRadius: cornerRadius, accent: accent, accentStrength: accentStrength))
    }

    func fluxWell(cornerRadius: CGFloat = 12) -> some View {
        modifier(FluxWellModifier(cornerRadius: cornerRadius))
    }
}
