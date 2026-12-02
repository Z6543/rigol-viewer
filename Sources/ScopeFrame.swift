import Foundation

/// One channel's on-screen samples, converted to volts.
struct Trace: Sendable {
    let channel: Int
    let preamble: Preamble
    let volts: [Double]
    /// Some samples sit at the ADC limits, so the waveform runs off screen.
    let clipped: Bool

    init(channel: Int, preamble: Preamble, raw: Data) {
        self.channel = channel
        self.preamble = preamble
        let base = preamble.yOrigin + preamble.yReference
        volts = raw.map { (Double($0) - base) * preamble.yIncrement }
        clipped = raw.contains(0) || raw.contains(255)
    }

    /// Seconds relative to the trigger for a (fractional) sample index.
    func time(at index: Double) -> Double {
        (index - preamble.xReference) * preamble.xIncrement + preamble.xOrigin
    }

    /// Sample index of the trigger instant (t = 0).
    var triggerIndex: Double {
        preamble.xReference - preamble.xOrigin / preamble.xIncrement
    }
}

struct Measurements: Sendable {
    let maximum: Double
    let minimum: Double
    let mean: Double
    let rms: Double
    let frequency: Double?
    let clipped: Bool

    var peakToPeak: Double { maximum - minimum }

    init(trace: Trace, scale: Double) {
        let volts = trace.volts
        let count = Double(max(volts.count, 1))
        maximum = volts.max() ?? 0
        minimum = volts.min() ?? 0
        mean = volts.reduce(0, +) / count
        rms = (volts.reduce(0) { $0 + $1 * $1 } / count).squareRoot()
        clipped = trace.clipped
        // Below ~quarter of a division it's mostly noise; a frequency would be fiction.
        let swing = maximum - minimum
        frequency = swing > scale / 4
            ? Self.frequency(volts, midpoint: (maximum + minimum) / 2, hysteresis: swing / 10, dt: trace.preamble.xIncrement)
            : nil
    }

    /// Rising crossings of the midpoint (with hysteresis), interpolated between samples.
    private static func frequency(_ volts: [Double], midpoint: Double, hysteresis: Double, dt: Double) -> Double? {
        var armed = false
        var first: Double?
        var last = 0.0
        var cycles = -1
        for i in volts.indices.dropFirst() {
            if volts[i] < midpoint - hysteresis {
                armed = true
            } else if armed, volts[i] >= midpoint {
                let fraction = (midpoint - volts[i - 1]) / (volts[i] - volts[i - 1])
                last = Double(i - 1) + fraction
                if first == nil { first = last }
                cycles += 1
                armed = false
            }
        }
        guard let first, cycles > 0, last > first else { return nil }
        return Double(cycles) / ((last - first) * dt)
    }
}

/// Everything needed to draw one update of the scope display.
struct ScopeFrame: Sendable {
    var channels: [ChannelSettings]
    var timebase: Timebase
    var trigger: TriggerInfo
    var traces: [Trace] = []
    var measurements: [Int: Measurements] = [:]

    func settings(for channel: Int) -> ChannelSettings {
        channels.indices.contains(channel - 1) ? channels[channel - 1] : ChannelSettings()
    }

    /// Grid columns, inferred from the data so it fits any Rigol (DS1000Z has 12, MSO5000/DHO have 10).
    var horizontalDivisions: Int {
        guard let preamble = traces.first?.preamble, timebase.scale > 0 else { return 12 }
        let divisions = Int((Double(preamble.points) * preamble.xIncrement / timebase.scale).rounded())
        return (8...16).contains(divisions) ? divisions : 12
    }
}

enum SI {
    private static let prefixes: [(Double, String)] = [
        (1e9, "G"), (1e6, "M"), (1e3, "k"), (1, ""), (1e-3, "m"), (1e-6, "µ"), (1e-9, "n"), (1e-12, "p"),
    ]

    /// Formats with an SI prefix and three significant digits: 0.0005 V → "500 mV".
    static func format(_ value: Double, _ unit: String) -> String {
        guard value.isFinite else { return "—" }
        guard value != 0 else { return "0 \(unit)" }
        let magnitude = abs(value)
        let (factor, prefix) = prefixes.first { magnitude >= $0.0 * 0.9995 } ?? prefixes[prefixes.count - 1]
        let scaled = value / factor
        let decimals = max(0, 2 - Int(log10(abs(scaled) + 1e-12).rounded(.down)))
        return String(format: "%.\(decimals)f", scaled) + " \(prefix)\(unit)"
    }
}
