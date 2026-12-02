import SwiftUI

struct ContentView: View {
    @ObservedObject var stream: ScopeStream

    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = ScopeStream.defaultPort
    @AppStorage("command") private var captureCommand = ScopeStream.defaultCaptureCommand
    @AppStorage("connectOnLaunch") private var connectOnLaunch = false

    private var isIdle: Bool { stream.status == .idle }
    private var hostIsEmpty: Bool { host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            LiveDisplay(feed: stream.feed, mode: stream.mode, status: stream.status)
        }
        .navigationTitle(stream.model.isEmpty ? "Rigol Viewer" : "Rigol Viewer — \(stream.model)")
        .onAppear {
            if connectOnLaunch, !hostIsEmpty { connect() }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            TextField("IP address", text: $host, prompt: Text("Oscilloscope IP, e.g. 192.168.1.50"))
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .disabled(!isIdle)
                .onSubmit(connect)

            Button(isIdle ? "Connect" : "Disconnect") {
                if isIdle { connect() } else { stream.stop() }
            }
            .disabled(isIdle && hostIsEmpty)

            Picker("View", selection: $stream.mode) {
                ForEach(ViewMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Waveform draws traces from sample data (fast); Screen mirrors the scope's display (⌘1 / ⌘2)")

            StatusLabel(status: stream.status, model: stream.model, feed: stream.feed)
                .padding(.leading, 4)

            Spacer(minLength: 8)

            Button { stream.copyImage() } label: { Image(systemName: "doc.on.doc") }
                .help("Copy image (⇧⌘C)")
                .disabled(!stream.canExportImage)
            Button { stream.saveImage() } label: { Image(systemName: "photo") }
                .help("Save image (⌘S)")
                .disabled(!stream.canExportImage)
            Button { stream.exportCSV() } label: { Image(systemName: "tablecells") }
                .help("Export waveform data as CSV (⇧⌘E)")
                .disabled(!stream.canExportCSV)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func connect() {
        guard !hostIsEmpty else { return }
        stream.start(host: host, port: port, captureCommand: captureCommand)
    }
}

private struct StatusLabel: View {
    let status: ScopeStream.Status
    let model: String
    @ObservedObject var feed: LiveFeed

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .help(help)
    }

    private var color: Color {
        switch status {
        case .idle: .gray
        case .connecting: .yellow
        case .streaming: .green
        case .retrying: .orange
        }
    }

    private var text: String {
        switch status {
        case .idle: "Disconnected"
        case .connecting: "Connecting…"
        case .streaming: "\(model) · \(feed.fps.formatted(.number.precision(.fractionLength(1)))) fps"
        case .retrying(let reason): "Retrying — \(reason)"
        }
    }

    private var help: String {
        if case .retrying(let reason) = status { return reason }
        return ""
    }
}

private struct LiveDisplay: View {
    @ObservedObject var feed: LiveFeed
    let mode: ViewMode
    let status: ScopeStream.Status

    private var dimmed: Bool { status != .streaming }

    var body: some View {
        Group {
            switch mode {
            case .waveform:
                if let frame = feed.frame {
                    ScopeDisplay(frame: frame, dimmed: dimmed)
                } else {
                    placeholder("Waiting for the first waveform…")
                }
            case .screen:
                if let image = feed.screen {
                    ZStack {
                        Color.black
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .opacity(dimmed ? 0.45 : 1)
                    }
                } else {
                    placeholder("Waiting for the first screenshot…")
                }
            }
        }
        .frame(minWidth: 640, minHeight: 420)
    }

    private func placeholder(_ waiting: String) -> some View {
        ZStack {
            ScopePalette.background
            VStack(spacing: 10) {
                Image(systemName: mode == .waveform ? "waveform.path.ecg" : "display")
                    .font(.system(size: 44, weight: .light))
                Text(status == .idle ? "Enter the oscilloscope's IP address and press Connect." : waiting)
            }
            .foregroundStyle(ScopePalette.dimText)
        }
    }
}

struct SettingsView: View {
    @AppStorage("port") private var port = ScopeStream.defaultPort
    @AppStorage("command") private var captureCommand = ScopeStream.defaultCaptureCommand
    @AppStorage("connectOnLaunch") private var connectOnLaunch = false

    var body: some View {
        Form {
            TextField("SCPI port:", value: $port, format: .number.grouping(.never))
            TextField("Screenshot command:", text: $captureCommand)
            Text("Used in Screen view. Must reply with an IEEE 488.2 binary block holding a PNG, BMP or JPEG. Applies on next connect.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Connect automatically on launch", isOn: $connectOnLaunch)
            Button("Restore Defaults") {
                port = ScopeStream.defaultPort
                captureCommand = ScopeStream.defaultCaptureCommand
                connectOnLaunch = false
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
