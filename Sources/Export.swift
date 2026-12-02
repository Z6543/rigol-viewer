import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Image and CSV export of a frame.
@MainActor
enum Export {
    static func copyImage(of frame: ScopeFrame?) {
        guard let frame else { return }
        copy(renderer(for: frame).nsImage)
    }

    static func saveImage(of frame: ScopeFrame?, name: String) {
        guard let frame, let data = png(of: frame) else { return }
        save(data, as: .png, name: name)
    }

    static func copy(_ image: NSImage?) {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    /// Saves a screenshot exactly as the scope sent it.
    static func saveScreenshot(_ data: Data?, name: String) {
        guard let data else { return }
        save(data, as: imageType(of: data), name: name)
    }

    static func saveCSV(of frame: ScopeFrame?, name: String) {
        guard let frame, !frame.traces.isEmpty else { return }
        save(Data(csv(of: frame).utf8), as: .commaSeparatedText, name: name)
    }

    static func png(of frame: ScopeFrame) -> Data? {
        guard let image = renderer(for: frame).cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// One row per sample: time relative to the trigger, then volts per displayed channel.
    static func csv(of frame: ScopeFrame) -> String {
        guard let reference = frame.traces.first else { return "" }
        var lines = ["time_s," + frame.traces.map { "CH\($0.channel)_V" }.joined(separator: ",")]
        lines.reserveCapacity(reference.volts.count + 1)
        for index in reference.volts.indices {
            var fields = [String(format: "%.9e", reference.time(at: Double(index)))]
            for trace in frame.traces {
                fields.append(trace.volts.indices.contains(index) ? String(format: "%.6g", trace.volts[index]) : "")
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderer(for frame: ScopeFrame) -> ImageRenderer<some View> {
        let renderer = ImageRenderer(content: ScopeDisplay(frame: frame).frame(width: 1200, height: 900))
        renderer.scale = 2
        return renderer
    }

    private static func imageType(of data: Data) -> UTType {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
        if data.starts(with: [0xFF, 0xD8]) { return .jpeg }
        if data.starts(with: [0x42, 0x4D]) { return .bmp }
        if data.starts(with: [0x49, 0x49]) || data.starts(with: [0x4D, 0x4D]) { return .tiff }
        return .png
    }

    private static func save(_ data: Data, as type: UTType, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
