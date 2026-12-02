import Foundation

/// `:WAVeform:PREamble?` reply: how to turn raw sample bytes into seconds and volts.
struct Preamble: Equatable, Sendable {
    var points: Int
    var xIncrement: Double
    var xOrigin: Double
    var xReference: Double
    var yIncrement: Double
    var yOrigin: Double
    var yReference: Double

    /// Parses "format,type,points,count,xinc,xorigin,xref,yinc,yorigin,yref".
    init(parsing reply: String) throws {
        let fields = reply.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard fields.count >= 10, fields[4] > 0, fields[7] > 0 else {
            throw ScopeError.badReply(":WAV:PRE?", reply)
        }
        points = Int(fields[2])
        xIncrement = fields[4]
        xOrigin = fields[5]
        xReference = fields[6]
        yIncrement = fields[7]
        yOrigin = fields[8]
        yReference = fields[9]
    }
}

struct ChannelSettings: Equatable, Sendable {
    var enabled = false
    var scale = 1.0   // V/div
    var offset = 0.0  // V
}

struct Timebase: Equatable, Sendable {
    var scale = 1e-3  // s/div
    var offset = 0.0  // s, screen centre relative to the trigger
    var sampleRate = 0.0
}

struct TriggerInfo: Equatable, Sendable {
    var status = ""   // TD, WAIT, RUN, AUTO, STOP
    var mode = ""     // EDGE, PULS, …
    var source: Int?  // analog channel number; nil for AC line, EXT or digital sources
    var slope = ""    // POS, NEG, RFAL
    var level = 0.0
}

/// Everything the display needs besides the samples.
struct ScopeSettings: Equatable, Sendable {
    var channels: [ChannelSettings]
    var timebase: Timebase
    var trigger: TriggerInfo
}

/// Rigol DS1000Z-style SCPI commands on top of a raw connection.
///
/// Costs measured on a DS1054Z, which shape how this is used:
/// - a query takes ~13 ms, but up to ~20 of them joined with ";" take ~12 ms in total;
/// - `:WAV:SOUR` blocks the scope for ~45 ms every time, even if the source doesn't change;
/// - sending a query before reading the previous reply makes the scope discard that reply.
struct RigolScope: Sendable {
    let io: SCPIConnection

    func configure() async throws {
        try await io.send(":WAV:MODE NORM")  // the points currently on screen
        try await io.send(":WAV:FORM BYTE")
    }

    func select(channel: Int) async throws {
        try await io.send(":WAV:SOUR CHAN\(channel)")
    }

    func preamble() async throws -> Preamble {
        try await Preamble(parsing: io.query(":WAV:PRE?"))
    }

    func samples() async throws -> Data {
        try await io.send(":WAV:DATA?")
        return try await io.readBlock()
    }

    /// Reads all settings — plus, optionally, the selected source's preamble — in one compound query.
    func state(channelCount: Int, withPreamble: Bool) async throws -> (ScopeSettings, Preamble?) {
        var queries = [
            ":TIM:MAIN:SCAL?", ":TIM:MAIN:OFFS?", ":ACQ:SRAT?",
            ":TRIG:STAT?", ":TRIG:MODE?", ":TRIG:EDG:SOUR?", ":TRIG:EDG:SLOP?", ":TRIG:EDG:LEV?",
        ]
        for channel in 1...channelCount {
            queries += [":CHAN\(channel):DISP?", ":CHAN\(channel):SCAL?", ":CHAN\(channel):OFFS?"]
        }
        if withPreamble { queries.append(":WAV:PRE?") }

        let reply = try await io.query(queries.joined(separator: ";"))
        let fields = reply.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == queries.count else { throw ScopeError.badReply("the settings query", reply) }
        func number(_ index: Int) throws -> Double {
            guard let value = Double(fields[index]) else { throw ScopeError.badReply(queries[index], fields[index]) }
            return value
        }

        let timebase = try Timebase(scale: number(0), offset: number(1), sampleRate: number(2))
        var trigger = TriggerInfo(status: fields[3], mode: fields[4])
        if trigger.mode == "EDGE" {
            trigger.source = fields[5].hasPrefix("CHAN") ? Int(fields[5].dropFirst(4)) : nil
            trigger.slope = fields[6]
            trigger.level = try number(7)
        }
        var channels: [ChannelSettings] = []
        for index in 0..<channelCount {
            let base = 8 + index * 3
            try channels.append(ChannelSettings(enabled: number(base) != 0, scale: number(base + 1), offset: number(base + 2)))
        }
        let preamble = try withPreamble ? Preamble(parsing: fields[fields.count - 1]) : nil
        return (ScopeSettings(channels: channels, timebase: timebase, trigger: trigger), preamble)
    }

    /// Analog channel count from the model name: the last digit of its number
    /// ("DS1104Z" → 4, "DS1202Z-E" → 2). Querying a channel that doesn't exist would hang.
    static func channelCount(model: String) -> Int {
        let digits = model.drop { !$0.isNumber }.prefix { $0.isNumber }
        return digits.last == "2" ? 2 : 4
    }
}
