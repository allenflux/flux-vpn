import SwiftUI

struct SpeedGraphView: View {
    let samples: [SpeedSample]
    let rxBps: UInt64
    let txBps: UInt64
    let rxTotal: UInt64
    let txTotal: UInt64
    let isConnected: Bool

    private let downloadColor = Color(red: 0.13, green: 0.83, blue: 0.93) // Electric Cyan
    private let uploadColor = Color(red: 1.00, green: 0.78, blue: 0.18)   // Pikachu Gold

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(downloadColor.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(downloadColor)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("实时吞吐监控")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        Text("最近 60 秒加密隧道带宽曲线")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 14) {
                    legendPill(
                        color: downloadColor,
                        arrow: "↓",
                        rate: ByteFormatter.rate(rxBps),
                        total: ByteFormatter.total(rxTotal)
                    )
                    legendPill(
                        color: uploadColor,
                        arrow: "↑",
                        rate: ByteFormatter.rate(txBps),
                        total: ByteFormatter.total(txTotal)
                    )
                }
            }

            let peakVal = max(samples.map { max($0.rxBps, $0.txBps) }.max() ?? 0, 64 * 1024)

            ZStack {
                Canvas { ctx, size in
                    // Horizontal dashed reference lines
                    for i in 1...3 {
                        let y = size.height * CGFloat(i) / 4.0
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(
                            grid,
                            with: .color(.secondary.opacity(0.11)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 5])
                        )
                    }

                    // Subtle vertical time guide lines
                    for i in 1...5 {
                        let x = size.width * CGFloat(i) / 6.0
                        var vline = Path()
                        vline.move(to: CGPoint(x: x, y: 0))
                        vline.addLine(to: CGPoint(x: x, y: size.height))
                        ctx.stroke(vline, with: .color(.secondary.opacity(0.05)), lineWidth: 1)
                    }

                    guard samples.count >= 2 else { return }
                    let count = samples.count
                    let stepX = (size.width - 8) / CGFloat(max(count - 1, 1))

                    func drawSmoothSeries(_ values: [Double], stroke: Color, fill: Color) {
                        var points: [CGPoint] = []
                        points.reserveCapacity(count)
                        for (idx, val) in values.enumerated() {
                            let x = CGFloat(idx) * stepX + 2
                            let norm = min(1.0, max(0.0, val / peakVal))
                            let y = size.height - (CGFloat(norm) * (size.height - 20)) - 7
                            points.append(CGPoint(x: x, y: y))
                        }

                        var line = Path()
                        line.move(to: points[0])
                        for i in 1..<points.count {
                            let prev = points[i - 1]
                            let cur = points[i]
                            let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                            line.addQuadCurve(to: mid, control: prev)
                            if i == points.count - 1 {
                                line.addLine(to: cur)
                            }
                        }

                        var area = line
                        area.addLine(to: CGPoint(x: points.last!.x, y: size.height))
                        area.addLine(to: CGPoint(x: points.first!.x, y: size.height))
                        area.closeSubpath()

                        ctx.fill(
                            area,
                            with: .linearGradient(
                                Gradient(colors: [fill.opacity(0.30), fill.opacity(0.01)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: size.height)
                            )
                        )
                        ctx.stroke(
                            line,
                            with: .color(stroke),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                        )

                        // Glowing live tip indicator at the rightmost point
                        if let last = points.last {
                            let glowRect = CGRect(x: last.x - 6, y: last.y - 6, width: 12, height: 12)
                            ctx.fill(Path(ellipseIn: glowRect), with: .color(stroke.opacity(0.28)))
                            let dotRect = CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)
                            ctx.fill(Path(ellipseIn: dotRect), with: .color(stroke))
                        }
                    }

                    drawSmoothSeries(samples.map(\.txBps), stroke: uploadColor, fill: uploadColor)
                    drawSmoothSeries(samples.map(\.rxBps), stroke: downloadColor, fill: downloadColor)
                }
                .frame(height: 118)

                if !isConnected && samples.count < 2 {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text("启动加密隧道后将实时绘制收发吞吐波形")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    VStack {
                        HStack {
                            Spacer()
                            Text("峰值 \(ByteFormatter.rate(UInt64(peakVal)))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
                        }
                        Spacer()
                    }
                    .padding(8)
                }
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func legendPill(color: Color, arrow: String, rate: String, total: String) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.6), radius: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(arrow) \(rate)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("累计 \(total)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
