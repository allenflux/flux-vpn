import SwiftUI

struct SpeedGraphView: View {
    let samples: [SpeedSample]
    let rxBps: UInt64
    let txBps: UInt64
    let rxTotal: UInt64
    let txTotal: UInt64
    let isConnected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(FluxTheme.cyan.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(FluxTheme.cyan)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("实时吞吐监控")
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(FluxTheme.textPrimary)
                        Text("最近 60 秒加密隧道实时速率")
                            .font(.system(size: 11))
                            .foregroundStyle(FluxTheme.textTertiary)
                    }
                }

                Spacer()

                HStack(spacing: 10) {
                    legendWell(
                        color: FluxTheme.cyan,
                        arrow: "↓",
                        rate: ByteFormatter.rate(rxBps),
                        total: ByteFormatter.total(rxTotal)
                    )
                    legendWell(
                        color: FluxTheme.gold,
                        arrow: "↑",
                        rate: ByteFormatter.rate(txBps),
                        total: ByteFormatter.total(txTotal)
                    )
                }
            }

            let peakVal = max(samples.map { max($0.rxBps, $0.txBps) }.max() ?? 0, 64 * 1024)

            ZStack {
                Canvas { ctx, size in
                    // Hairline horizontal reference lines
                    for i in 1...3 {
                        let y = size.height * CGFloat(i) / 4.0
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(
                            grid,
                            with: .color(Color.white.opacity(0.055)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 5])
                        )
                    }

                    // Ultra-subtle vertical time grid
                    for i in 1...5 {
                        let x = size.width * CGFloat(i) / 6.0
                        var vline = Path()
                        vline.move(to: CGPoint(x: x, y: 0))
                        vline.addLine(to: CGPoint(x: x, y: size.height))
                        ctx.stroke(vline, with: .color(Color.white.opacity(0.025)), lineWidth: 1)
                    }

                    guard samples.count >= 2 else { return }
                    let count = samples.count
                    let stepX = (size.width - 10) / CGFloat(max(count - 1, 1))

                    func drawSmoothSeries(_ values: [Double], stroke: Color, fill: Color) {
                        var points: [CGPoint] = []
                        points.reserveCapacity(count)
                        for (idx, val) in values.enumerated() {
                            let x = CGFloat(idx) * stepX + 3
                            let norm = min(1.0, max(0.0, val / peakVal))
                            let y = size.height - (CGFloat(norm) * (size.height - 22)) - 7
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
                                Gradient(colors: [fill.opacity(0.28), fill.opacity(0.01)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: size.height)
                            )
                        )
                        ctx.stroke(
                            line,
                            with: .color(stroke),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                        )

                        if let last = points.last {
                            let halo = CGRect(x: last.x - 6, y: last.y - 6, width: 12, height: 12)
                            ctx.fill(Path(ellipseIn: halo), with: .color(stroke.opacity(0.26)))
                            let dot = CGRect(x: last.x - 2.8, y: last.y - 2.8, width: 5.6, height: 5.6)
                            ctx.fill(Path(ellipseIn: dot), with: .color(stroke))
                        }
                    }

                    drawSmoothSeries(samples.map(\.txBps), stroke: FluxTheme.gold, fill: FluxTheme.gold)
                    drawSmoothSeries(samples.map(\.rxBps), stroke: FluxTheme.cyan, fill: FluxTheme.cyan)
                }
                .frame(height: 118)

                if !isConnected && samples.count < 2 {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(FluxTheme.textTertiary)
                        Text("启动加密隧道后将实时绘制收发吞吐曲线")
                            .font(.system(size: 12))
                            .foregroundStyle(FluxTheme.textTertiary)
                    }
                } else {
                    VStack {
                        HStack {
                            Spacer()
                            Text("峰值 \(ByteFormatter.rate(UInt64(peakVal)))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(FluxTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(FluxTheme.cardFill.opacity(0.9), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
                        }
                        Spacer()
                    }
                    .padding(8)
                }
            }
            .fluxWell(cornerRadius: 12)
        }
        .padding(18)
        .fluxCard(cornerRadius: 18)
    }

    private func legendWell(color: Color, arrow: String, rate: String, total: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: color.opacity(0.75), radius: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(arrow) \(rate)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FluxTheme.textPrimary)
                    .contentTransition(.numericText())
                Text("累计 \(total)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(FluxTheme.textTertiary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .fluxWell(cornerRadius: 10)
    }
}
