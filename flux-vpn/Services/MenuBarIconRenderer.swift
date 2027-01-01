import AppKit

/// Precision CoreGraphics renderer for the macOS Menu Bar Pokéball icon.
/// - Disconnected / Connecting: Crisp Retina monochrome template (`isTemplate = true`), adapts seamlessly to any macOS wallpaper.
/// - Connected: Vibrant miniature Pokéball jewel with luminous cyan-gold core so active protection is unmistakable at a glance.
enum MenuBarIconRenderer {
    static func image(for state: ConnectionState) -> NSImage {
        switch state {
        case .connected:
            return renderConnectedPokeball()
        case .connecting, .reconnecting:
            return renderTemplatePokeball(charging: true)
        case .disconnected, .error:
            return renderTemplatePokeball(charging: false)
        }
    }

    /// Crisp Apple-native monochrome template Pokéball (18×18pt Retina) for idle & connecting states.
    private static func renderTemplatePokeball(charging: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let cx: CGFloat = 9.0
            let cy: CGFloat = 9.0
            let outerR: CGFloat = 7.2
            let coreOuterR: CGFloat = 2.65
            let coreInnerR: CGFloat = 1.15
            let lineW: CGFloat = 1.45

            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setLineWidth(lineW)
            ctx.setLineCap(.round)

            // Outer circle ring
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: outerR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            // When connecting, subtly fill upper dome arc with 35% opacity to signify charging
            if charging {
                ctx.saveGState()
                ctx.beginPath()
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: outerR - 0.5, startAngle: 0, endAngle: .pi, clockwise: false)
                ctx.closePath()
                ctx.clip()

                // Cut out center ring from upper dome fill
                let fillPath = CGMutablePath()
                fillPath.addRect(CGRect(x: 0, y: cy, width: 18, height: 9))
                fillPath.addEllipse(in: CGRect(x: cx - coreOuterR - 0.6, y: cy - coreOuterR - 0.6, width: (coreOuterR + 0.6) * 2, height: (coreOuterR + 0.6) * 2))
                ctx.addPath(fillPath)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.38).cgColor)
                ctx.fillPath(using: .evenOdd)
                ctx.restoreGState()
            }

            // Left & right equatorial bars stopping cleanly at center ring
            ctx.move(to: CGPoint(x: cx - outerR + 0.3, y: cy))
            ctx.addLine(to: CGPoint(x: cx - coreOuterR, y: cy))
            ctx.move(to: CGPoint(x: cx + coreOuterR, y: cy))
            ctx.addLine(to: CGPoint(x: cx + outerR - 0.3, y: cy))
            ctx.strokePath()

            // Center button ring
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: coreOuterR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            // Center dot (solid when charging, subtle hollow when idle)
            if charging {
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: coreInnerR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.fillPath()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Miniature 3D-feel full-color Pokémon Pokéball jewel for Connected state (crisp on both dark & light menu bars).
    private static func renderConnectedPokeball() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let cx: CGFloat = 9.0
            let cy: CGFloat = 9.0
            let r: CGFloat = 7.5
            let sphereRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)

            // Clip to sphere
            ctx.saveGState()
            ctx.addEllipse(in: sphereRect)
            ctx.clip()

            // Bottom pearl-white hemisphere
            ctx.setFillColor(NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: cx - r, y: cy - r, width: r * 2, height: r))

            // Top vibrant coral-crimson Pokéball hemisphere (gradient)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let topGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    NSColor(calibratedRed: 1.00, green: 0.38, blue: 0.36, alpha: 1.0).cgColor,
                    NSColor(calibratedRed: 0.84, green: 0.14, blue: 0.20, alpha: 1.0).cgColor
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    topGrad,
                    start: CGPoint(x: cx - 3, y: cy + r),
                    end: CGPoint(x: cx + 3, y: cy),
                    options: []
                )
            }

            // Tiny glossy specular highlight on top dome
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.38).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - 4.2, y: cy + 2.5, width: 6.4, height: 2.8))

            // Equatorial obsidian band
            ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: cx - r, y: cy - 1.15, width: r * 2, height: 2.3))

            ctx.restoreGState()

            // Crisp outer hairline stroke for clean separation against any menu bar wallpaper
            ctx.setStrokeColor(NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.16, alpha: 0.85).cgColor)
            ctx.setLineWidth(0.9)
            ctx.addEllipse(in: sphereRect)
            ctx.strokePath()

            // Center dark metallic bezel
            let bezelR: CGFloat = 3.1
            ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - bezelR, y: cy - bezelR, width: bezelR * 2, height: bezelR * 2))

            // Glowing electric cyan core (signifies encrypted tunnel active!)
            let coreR: CGFloat = 1.95
            ctx.setFillColor(NSColor(calibratedRed: 0.14, green: 0.90, blue: 0.86, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))

            // Electric gold spark pinpoint inside core
            let sparkR: CGFloat = 0.78
            ctx.setFillColor(NSColor(calibratedRed: 1.00, green: 0.90, blue: 0.35, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - sparkR, y: cy - sparkR, width: sparkR * 2, height: sparkR * 2))

            return true
        }
        img.isTemplate = false
        return img
    }
}
