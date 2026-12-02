import AppKit

/// What the main area shows.
enum ViewMode: String, CaseIterable {
    /// Traces drawn from raw sample data.
    case waveform
    /// The scope's own screen, as screenshots.
    case screen

    var title: String {
        switch self {
        case .waveform: "Waveform"
        case .screen: "Screen"
        }
    }
}

/// The fast-changing part of the stream, kept separate so only the display redraws per update.
@MainActor
final class LiveFeed: ObservableObject {
    @Published fileprivate(set) var frame: ScopeFrame?
    @Published fileprivate(set) var screen: NSImage?
    @Published fileprivate(set) var screenData: Data?
    @Published fileprivate(set) var fps: Double = 0
}

/// Keeps one connection open and polls either waveform data or screenshots, depending on `mode`.
@MainActor
final class ScopeStream: ObservableObject {
    static let defaultPort = 5555
    static let defaultCaptureCommand = ":DISP:DATA? ON,OFF,PNG"

    enum Status: Equatable {
        case idle
        case connecting
        case streaming
        case retrying(String)
    }

    /// Switching takes effect after the update in flight, on the same connection.
    @Published var mode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode") ?? "") ?? .waveform {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "viewMode")
            feed.fps = 0
        }
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var identity = ""
    @Published private(set) var hasFrame = false
    @Published private(set) var hasScreen = false
    let feed = LiveFeed()

    private var task: Task<Void, Never>?

    /// Model name from `*IDN?` ("RIGOL TECHNOLOGIES,DS1104Z,serial,fw" → "DS1104Z").
    var model: String {
        let fields = identity.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return fields.count > 1 ? fields[1] : identity
    }

    var canExportImage: Bool { mode == .waveform ? hasFrame : hasScreen }
    var canExportCSV: Bool { mode == .waveform && hasFrame }

    func start(host: String, port: Int, captureCommand: String) {
        stop()
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        status = .connecting
        let port = UInt16(clamping: port)
        task = Task { await run(host: host, port: port, captureCommand: captureCommand) }
    }

    func stop() {
        task?.cancel()
        task = nil
        status = .idle
        feed.fps = 0
    }

    // MARK: - Export

    func saveImage() {
        switch mode {
        case .waveform: Export.saveImage(of: feed.frame, name: exportName)
        case .screen: Export.saveScreenshot(feed.screenData, name: exportName)
        }
    }

    func copyImage() {
        switch mode {
        case .waveform: Export.copyImage(of: feed.frame)
        case .screen: Export.copy(feed.screen)
        }
    }

    func exportCSV() {
        Export.saveCSV(of: feed.frame, name: exportName)
    }

    /// File name stem for exports, e.g. "DS1054Z_2026-12-02T104512".
    private var exportName: String {
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        return "\(model.isEmpty ? "rigol" : model)_\(stamp)"
    }

    // MARK: - Streaming

    private func run(host: String, port: UInt16, captureCommand: String) async {
        while !Task.isCancelled {
            let connection = SCPIConnection(host: host, port: port)
            do {
                try await withTaskCancellationHandler {
                    try await stream(from: RigolScope(io: connection), captureCommand: captureCommand)
                } onCancel: {
                    connection.cancel()
                }
            } catch {
                guard !Task.isCancelled else { break }
                status = .retrying(ScopeError.describe(error))
                feed.fps = 0
            }
            connection.cancel()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func stream(from scope: RigolScope, captureCommand: String) async throws {
        try await scope.io.open()
        let idn = try await scope.io.query("*IDN?")
        try Task.checkCancellation()
        identity = idn
        // Each loop returns when the mode changes; the connection stays up.
        while true {
            try Task.checkCancellation()
            switch mode {
            case .waveform: try await streamWaveforms(from: scope)
            case .screen: try await streamScreenshots(from: scope, command: captureCommand)
            }
        }
    }

    private func streamScreenshots(from scope: RigolScope, command: String) async throws {
        status = .streaming
        var lastUpdate: ContinuousClock.Instant?
        while mode == .screen {
            try await scope.io.send(command)
            let data = try await scope.io.readBlock()
            guard let image = NSImage(data: data) else { throw ScopeError.undecodableImage }
            try Task.checkCancellation()
            feed.screen = image
            feed.screenData = data
            if !hasScreen { hasScreen = true }
            recordUpdate(since: &lastUpdate)
        }
    }

    private func streamWaveforms(from scope: RigolScope) async throws {
        let channelCount = RigolScope.channelCount(model: model)
        try await scope.configure()

        var selected: Int?  // channel `:WAV:SOUR` points at; switching costs ~45 ms
        var ascending = true
        var previous: (settings: ScopeSettings, samples: [Int: Data])?
        var lastUpdate: ContinuousClock.Instant?

        while mode == .waveform {
            let started = ContinuousClock.now
            // One round trip: every setting, plus the preamble of the channel still selected.
            let (settings, selectedPreamble) = try await scope.state(
                channelCount: channelCount, withPreamble: selected != nil)
            if status != .streaming { status = .streaming }

            // Alternate direction each update so it starts on the channel the last one ended on,
            // saving one source switch per update.
            var order = settings.channels.indices.filter { settings.channels[$0].enabled }.map { $0 + 1 }
            if !ascending { order.reverse() }
            ascending.toggle()
            if let selected, let index = order.firstIndex(of: selected), index > 0 {
                order.insert(order.remove(at: index), at: 0)
            }

            var samples: [Int: Data] = [:]
            var traces: [Trace] = []
            for (position, channel) in order.enumerated() {
                let preamble: Preamble
                if position == 0, channel == selected, let selectedPreamble {
                    preamble = selectedPreamble
                } else {
                    try await scope.select(channel: channel)
                    selected = channel
                    preamble = try await scope.preamble()
                }
                let raw = try await scope.samples()
                samples[channel] = raw
                traces.append(Trace(channel: channel, preamble: preamble, raw: raw))
            }
            try Task.checkCancellation()

            // The scope refreshes its screen buffer at its own pace; reading faster returns the same data.
            if let previous, previous.settings == settings, previous.samples == samples {
                if feed.fps != 0, let lastUpdate, ContinuousClock.now - lastUpdate > .seconds(1) { feed.fps = 0 }
            } else {
                previous = (settings, samples)
                traces.sort { $0.channel < $1.channel }
                var frame = ScopeFrame(
                    channels: settings.channels, timebase: settings.timebase, trigger: settings.trigger, traces: traces)
                frame.measurements = Dictionary(uniqueKeysWithValues: traces.map {
                    ($0.channel, Measurements(trace: $0, scale: frame.settings(for: $0.channel).scale))
                })
                feed.frame = frame
                if !hasFrame { hasFrame = true }
                recordUpdate(since: &lastUpdate)
            }

            // Cap at ~60 updates/s, and idle gently while every channel is off.
            let minimum: Duration = traces.isEmpty ? .milliseconds(250) : .milliseconds(16)
            let elapsed = ContinuousClock.now - started
            if elapsed < minimum { try await Task.sleep(for: minimum - elapsed) }
        }
    }

    private func recordUpdate(since lastUpdate: inout ContinuousClock.Instant?) {
        let now = ContinuousClock.now
        if let lastUpdate {
            let rate = 1 / ((now - lastUpdate) / .seconds(1))
            feed.fps = feed.fps == 0 ? rate : feed.fps * 0.8 + rate * 0.2
        }
        lastUpdate = now
    }
}
