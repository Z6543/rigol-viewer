import SwiftUI

enum ScopePalette {
    static let background = Color(white: 0.07)
    static let screen = Color.black
    static let grid = Color(white: 0.38)
    static let text = Color(white: 0.88)
    static let dimText = Color(white: 0.55)
    static let trigger = Color(red: 1, green: 0.55, blue: 0.1)

    /// Rigol's channel colours.
    static func color(channel: Int) -> Color {
        switch channel {
        case 1: Color(red: 0.98, green: 0.88, blue: 0.10)
        case 2: Color(red: 0.10, green: 0.90, blue: 0.95)
        case 3: Color(red: 0.95, green: 0.35, blue: 0.85)
        default: Color(red: 0.30, green: 0.55, blue: 1.0)
        }
    }
}

/// Screen, settings strip and measurements — the part that is also rendered for image export.
struct ScopeDisplay: View {
    let frame: ScopeFrame
    var dimmed = false

    var body: some View {
        VStack(spacing: 0) {
            WaveformCanvas(frame: frame)
                .aspectRatio(CGFloat(frame.horizontalDivisions) / 8, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(10)
                .opacity(dimmed ? 0.45 : 1)
            InfoStrip(frame: frame)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            if !frame.traces.isEmpty {
                Divider().overlay(ScopePalette.grid)
                MeasurementTable(frame: frame)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .foregroundStyle(ScopePalette.text)
        .background(ScopePalette.background)
        .environment(\.colorScheme, .dark)
    }
}

struct WaveformCanvas: View {
    let frame: ScopeFrame

    private enum Edge { case left, right, top }

    var body: some View {
        Canvas { context, size in
            let screen = CGRect(origin: .zero, size: size)
            context.fill(Path(screen), with: .color(ScopePalette.screen))
            drawGrid(in: context, screen)
            var clipped = context
            clipped.clip(to: Path(screen))
            for trace in frame.traces {
                drawTrace(trace, in: clipped, screen)
            }
            drawMarkers(in: clipped, screen)
            if frame.traces.isEmpty {
                context.draw(
                    Text("All channels are off").foregroundColor(ScopePalette.dimText),
                    at: CGPoint(x: screen.midX, y: screen.midY)
                )
            }
        }
    }

    private func drawGrid(in context: GraphicsContext, _ rect: CGRect) {
        let columns = frame.horizontalDivisions
        let rows = 8
        let divWidth = rect.width / CGFloat(columns)
        let divHeight = rect.height / CGFloat(rows)

        var lines = Path()
        for column in 1..<columns {
            let x = rect.minX + CGFloat(column) * divWidth
            lines.move(to: CGPoint(x: x, y: rect.minY))
            lines.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for row in 1..<rows {
            let y = rect.minY + CGFloat(row) * divHeight
            lines.move(to: CGPoint(x: rect.minX, y: y))
            lines.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        context.stroke(lines, with: .color(ScopePalette.grid), style: StrokeStyle(lineWidth: 1, dash: [1, 4]))

        var ticks = Path()
        for step in 0...(columns * 5) {
            let x = rect.minX + CGFloat(step) * divWidth / 5
            ticks.move(to: CGPoint(x: x, y: rect.midY - 3))
            ticks.addLine(to: CGPoint(x: x, y: rect.midY + 3))
        }
        for step in 0...(rows * 5) {
            let y = rect.minY + CGFloat(step) * divHeight / 5
            ticks.move(to: CGPoint(x: rect.midX - 3, y: y))
            ticks.addLine(to: CGPoint(x: rect.midX + 3, y: y))
        }
        context.stroke(ticks, with: .color(ScopePalette.grid), lineWidth: 1)
        context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(ScopePalette.grid), lineWidth: 1)
    }

    private func drawTrace(_ trace: Trace, in context: GraphicsContext, _ rect: CGRect) {
        let settings = frame.settings(for: trace.channel)
        guard settings.scale > 0, trace.volts.count > 1 else { return }
        let pixelsPerVolt = rect.height / 8 / settings.scale
        let lastIndex = CGFloat(trace.volts.count - 1)
        var path = Path()
        for (index, volts) in trace.volts.enumerated() {
            let point = CGPoint(
                x: rect.minX + CGFloat(index) / lastIndex * rect.width,
                y: rect.midY - CGFloat(volts + settings.offset) * pixelsPerVolt
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(
            path,
            with: .color(ScopePalette.color(channel: trace.channel)),
            style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)
        )
    }

    private func drawMarkers(in context: GraphicsContext, _ rect: CGRect) {
        let divHeight = rect.height / 8
        func y(volts: Double, channel: Int) -> CGFloat {
            let settings = frame.settings(for: channel)
            return rect.midY - CGFloat((volts + settings.offset) / settings.scale) * divHeight
        }

        // Each channel's 0 V reference on the left edge.
        for trace in frame.traces {
            marker(in: context, edge: .left, at: y(volts: 0, channel: trace.channel), rect,
                   label: "\(trace.channel)", color: ScopePalette.color(channel: trace.channel))
        }

        // Trigger level on the right edge.
        if frame.trigger.mode == "EDGE", let source = frame.trigger.source,
           frame.settings(for: source).enabled {
            marker(in: context, edge: .right, at: y(volts: frame.trigger.level, channel: source), rect,
                   label: "T", color: ScopePalette.color(channel: source))
        }

        // Trigger instant on the top edge.
        if let trace = frame.traces.first, trace.volts.count > 1 {
            let x = rect.minX + CGFloat(trace.triggerIndex / Double(trace.volts.count - 1)) * rect.width
            marker(in: context, edge: .top, at: x, rect, label: "T", color: ScopePalette.trigger)
        }
    }

    /// A small arrow tag sitting on `edge`, pointing into the screen.
    private func marker(
        in context: GraphicsContext, edge: Edge, at position: CGFloat, _ rect: CGRect, label: String, color: Color
    ) {
        let depth: CGFloat = 18
        let body: CGFloat = 12
        let half: CGFloat = 7
        var path = Path()
        let labelCenter: CGPoint
        switch edge {
        case .left:
            let y = min(max(position, rect.minY + half), rect.maxY - half)
            path.addLines([
                CGPoint(x: rect.minX, y: y - half), CGPoint(x: rect.minX + body, y: y - half),
                CGPoint(x: rect.minX + depth, y: y), CGPoint(x: rect.minX + body, y: y + half),
                CGPoint(x: rect.minX, y: y + half),
            ])
            labelCenter = CGPoint(x: rect.minX + body / 2 + 1, y: y)
        case .right:
            let y = min(max(position, rect.minY + half), rect.maxY - half)
            path.addLines([
                CGPoint(x: rect.maxX, y: y - half), CGPoint(x: rect.maxX - body, y: y - half),
                CGPoint(x: rect.maxX - depth, y: y), CGPoint(x: rect.maxX - body, y: y + half),
                CGPoint(x: rect.maxX, y: y + half),
            ])
            labelCenter = CGPoint(x: rect.maxX - body / 2 - 1, y: y)
        case .top:
            let x = min(max(position, rect.minX + half), rect.maxX - half)
            path.addLines([
                CGPoint(x: x - half, y: rect.minY), CGPoint(x: x + half, y: rect.minY),
                CGPoint(x: x + half, y: rect.minY + body), CGPoint(x: x, y: rect.minY + depth),
                CGPoint(x: x - half, y: rect.minY + body),
            ])
            labelCenter = CGPoint(x: x, y: rect.minY + body / 2 + 1)
        }
        path.closeSubpath()
        context.fill(path, with: .color(color))
        context.draw(
            Text(label).font(.system(size: 10, weight: .bold)).foregroundColor(.black),
            at: labelCenter
        )
    }
}

struct ChannelChip: View {
    let channel: Int

    var body: some View {
        Text("CH\(channel)")
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.black)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(ScopePalette.color(channel: channel), in: RoundedRectangle(cornerRadius: 3))
    }
}

struct InfoStrip: View {
    let frame: ScopeFrame

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Array(frame.channels.enumerated()), id: \.offset) { index, settings in
                if settings.enabled {
                    HStack(spacing: 5) {
                        ChannelChip(channel: index + 1)
                        Text("\(SI.format(settings.scale, "V"))/div")
                    }
                }
            }
            Spacer(minLength: 8)
            Text("H \(SI.format(frame.timebase.scale, "s"))/div")
            if frame.timebase.offset != 0 {
                Text("Pos \(SI.format(frame.timebase.offset, "s"))")
            }
            if frame.timebase.sampleRate > 0 {
                Text(SI.format(frame.timebase.sampleRate, "Sa/s"))
                    .foregroundStyle(ScopePalette.dimText)
            }
            if frame.trigger.mode == "EDGE", let source = frame.trigger.source {
                Text("T CH\(source) \(slopeSymbol) \(SI.format(frame.trigger.level, "V"))")
            }
            statusBadge
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
    }

    private var slopeSymbol: String {
        switch frame.trigger.slope {
        case "POS": "↑"
        case "NEG": "↓"
        default: "↕"
        }
    }

    private var statusBadge: some View {
        let status = frame.trigger.status
        let color: Color = switch status {
        case "STOP": .red
        case "WAIT": .orange
        default: .green
        }
        return Text(status == "TD" ? "T'D" : status)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.black)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color, in: RoundedRectangle(cornerRadius: 3))
            .opacity(status.isEmpty ? 0 : 1)
    }
}

struct MeasurementTable: View {
    let frame: ScopeFrame

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 22, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                ForEach(["Vpp", "Max", "Min", "Mean", "RMS", "Freq"], id: \.self) { title in
                    Text(title).foregroundStyle(ScopePalette.dimText)
                }
                Color.clear.frame(width: 1, height: 1)
            }
            ForEach(frame.traces, id: \.channel) { trace in
                if let values = frame.measurements[trace.channel] {
                    GridRow {
                        ChannelChip(channel: trace.channel)
                        Text(SI.format(values.peakToPeak, "V"))
                        Text(SI.format(values.maximum, "V"))
                        Text(SI.format(values.minimum, "V"))
                        Text(SI.format(values.mean, "V"))
                        Text(SI.format(values.rms, "V"))
                        Text(values.frequency.map { SI.format($0, "Hz") } ?? "—")
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .opacity(values.clipped ? 1 : 0)
                            .help("The waveform runs off screen, so these values are approximate.")
                    }
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
