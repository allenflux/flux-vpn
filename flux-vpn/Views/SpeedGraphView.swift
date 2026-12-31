import SwiftUI

struct SpeedGraphView: View {
    let samples: [SpeedSample]
    let rxBps: UInt64
    let txBps: UInt64
    let rxTotal: UInt64
    let txTotal: UInt64

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Label("实时流量监控", systemImage: "waveform.path.ecg")
                    .font(.headline)

                Spacer()

                HStack(spacing: 18) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.cyan)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("↓ \(ByteFormatter.rate(rxBps))")
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .contentTransition(.numericText())
                            Text("总计 \(ByteFormatter.total(rxTotal))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.78, blue: 0.18))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("↑ \(ByteFormatter.rate(txBps))")
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .contentTransition(.numericText())
                            Text("总计 \(ByteFormatter.total(txTotal))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            let peakVal = max(samples.map { max($0.rxBps, $0.txBps) }.max() ?? 0, 64 * 1024)

            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    for i in 1...3 {
                        let y = size.height * CGFloat(i) / 4.0
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(
                            grid,
                            with: .color(.secondary.opacity(0.12)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                    }

                    guard samples.count >= 2 else { return }
                    let count = samples.count
                    let stepX = size.width / CGFloat(max(count - 1, 1))

                    func drawSmoothSeries(_ values: [Double], stroke: Color, fill: Color) {
                        var points: [CGPoint] = []
                        points.reserveCapacity(count)
                        for (idx, val) in values.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let norm = min(1.0, max(0.0, val / peakVal))
                            let y = size.height - (CGFloat(norm) * (size.height - 14)) - 5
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
                    }

                    drawSmoothSeries(
                        samples.map(\.txBps),
                        stroke: Color(red: 1.0, green: 0.78, blue: 0.18),
                        fill: Color(red: 1.0, green: 0.78, blue: 0.18)
                    )
                    drawSmoothSeries(samples.map(\.rxBps), stroke: .cyan, fill: .cyan)
                }
                .frame(height: 108)

                Text("峰值 \(ByteFormatter.rate(UInt64(peakVal)))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(6)
            }
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}
