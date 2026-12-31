import SwiftUI

struct SpeedGraphView: View {
    let samples: [SpeedSample]
    let rxBps: UInt64
    let txBps: UInt64

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Throughput", systemImage: "waveform.path.ecg")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 16) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.cyan).frame(width: 7, height: 7)
                        Text("↓ \(ByteFormatter.rate(rxBps))")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                    }
                    HStack(spacing: 5) {
                        Circle().fill(Color.indigo).frame(width: 7, height: 7)
                        Text("↑ \(ByteFormatter.rate(txBps))")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                    }
                }
            }

            Canvas { ctx, size in
                let maxVal = max(
                    samples.map { max($0.rxBps, $0.txBps) }.max() ?? 1024,
                    64 * 1024
                )

                // Subtle horizontal grid lines
                for i in 1...3 {
                    let y = size.height * CGFloat(i) / 4.0
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(grid, with: .color(.secondary.opacity(0.12)), lineWidth: 1)
                }

                guard samples.count >= 2 else { return }

                let count = samples.count
                let stepX = size.width / CGFloat(max(count - 1, 1))

                func drawSeries(_ values: [Double], stroke: Color, fill: Color) {
                    var line = Path()
                    var area = Path()
                    for (idx, val) in values.enumerated() {
                        let x = CGFloat(idx) * stepX
                        let norm = min(1.0, max(0.0, val / maxVal))
                        let y = size.height - (CGFloat(norm) * (size.height - 8)) - 4
                        let pt = CGPoint(x: x, y: y)
                        if idx == 0 {
                            line.move(to: pt)
                            area.move(to: CGPoint(x: x, y: size.height))
                            area.addLine(to: pt)
                        } else {
                            line.addLine(to: pt)
                            area.addLine(to: pt)
                        }
                    }
                    area.addLine(to: CGPoint(x: CGFloat(count - 1) * stepX, y: size.height))
                    area.closeSubpath()

                    ctx.fill(
                        area,
                        with: .linearGradient(
                            Gradient(colors: [fill.opacity(0.28), fill.opacity(0.02)]),
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    ctx.stroke(line, with: .color(stroke), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                drawSeries(samples.map(\.txBps), stroke: .indigo, fill: .indigo)
                drawSeries(samples.map(\.rxBps), stroke: .cyan, fill: .cyan)
            }
            .frame(height: 92)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
