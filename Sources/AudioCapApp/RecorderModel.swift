import AppKit
import AudioCapKit
import Foundation

/// One selectable capture source in the picker: "All system audio" or a
/// specific app. `query` is nil for system-wide; otherwise it's the bundle id
/// (or name) we re-resolve to fresh HAL object ids at record time.
struct SourceItem: Identifiable, Hashable {
    let id: String
    let label: String
    let query: String?
    var isSystem: Bool { query == nil }
}

/// Bridges the SwiftUI view to the shared CaptureEngine. All UI state lives here;
/// engine callbacks (which fire on a background queue) hop back to main.
@MainActor
final class RecorderModel: ObservableObject {
    @Published var sources: [SourceItem]
    @Published var selectedSourceID: String
    @Published var format: OutputFormat = .wav { didSet { syncOutputExtension() } }
    @Published var mp3Bitrate: Int = 192
    @Published var outputURL: URL

    @Published private(set) var isRecording = false
    @Published private(set) var levelFraction: Double = 0
    @Published private(set) var levelDbText = "—"
    @Published private(set) var elapsedText = "00:00"

    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var needsPermissionHelp = false

    let bitrateChoices = [128, 192, 256, 320]

    private var engine: CaptureEngine?

    init() {
        let system = SourceItem(id: "system", label: "All system audio", query: nil)
        sources = [system]
        selectedSourceID = system.id
        let dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        outputURL = dir.appendingPathComponent("AudioCap Recording.wav")
        refreshSources()
    }

    // MARK: Sources

    func refreshSources() {
        let system = SourceItem(id: "system", label: "All system audio", query: nil)
        var items = [system]
        var seen = Set<String>()
        for p in AudioProcesses.all(onlyProducingAudio: true) {
            let query = p.bundleID ?? p.name
            guard !seen.contains(query) else { continue }
            seen.insert(query)
            let label = p.bundleID != nil ? p.name : "\(p.name) (pid \(p.pid))"
            items.append(SourceItem(id: query, label: label, query: query))
        }
        sources = items
        if !items.contains(where: { $0.id == selectedSourceID }) {
            selectedSourceID = system.id
        }
    }

    // MARK: Output file

    private func syncOutputExtension() {
        outputURL = outputURL.deletingPathExtension().appendingPathExtension(format.rawValue)
    }

    func chooseOutput() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = outputURL.lastPathComponent
        panel.directoryURL = outputURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            outputURL = url
            if let f = OutputFormat(rawValue: url.pathExtension.lowercased()) {
                format = f
            }
        }
    }

    // MARK: Record / stop

    func toggle() { isRecording ? stop() : start() }

    private func start() {
        errorMessage = nil
        statusMessage = nil
        needsPermissionHelp = false

        let target: TapTarget
        if let item = sources.first(where: { $0.id == selectedSourceID }), let query = item.query {
            switch AudioProcesses.resolve(query: query) {
            case .matched(let ids, let label):
                target = .processes(ids, label: label)
            case .none:
                errorMessage = "“\(item.label)” isn’t producing audio right now. Start playback, then hit Refresh."
                return
            case .ambiguous(let candidates):
                errorMessage = "“\(item.label)” is ambiguous (\(candidates.count) matches). Choose a more specific app."
                return
            }
        } else {
            target = .systemWide
        }

        try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)

        let engine = CaptureEngine(target: target, outURL: outputURL, format: format, mp3Bitrate: mp3Bitrate)
        engine.logsToStderr = false
        engine.onMeter = { [weak self] elapsed, peak in
            DispatchQueue.main.async { self?.updateMeter(elapsed: elapsed, peak: peak) }
        }
        engine.onError = { [weak self] msg in
            DispatchQueue.main.async { self?.errorMessage = msg }
        }

        do {
            try engine.start()
        } catch let e as AudioCapError {
            if case .permission = e { needsPermissionHelp = true }
            errorMessage = e.description
            return
        } catch {
            errorMessage = "\(error)"
            return
        }

        self.engine = engine
        isRecording = true
        elapsedText = "00:00"
    }

    private func stop() {
        let secs = engine?.capturedSeconds ?? 0
        engine?.stop()
        engine = nil
        isRecording = false
        levelFraction = 0
        levelDbText = "—"
        statusMessage = String(format: "Saved “%@”  (%.1fs)", outputURL.lastPathComponent, secs)
    }

    private func updateMeter(elapsed: TimeInterval, peak: Float) {
        let db = peak > 0 ? 20 * log10(Double(peak)) : -120
        levelFraction = max(0, min(1, (db + 60) / 60))
        levelDbText = db <= -120 ? "-inf dB" : String(format: "%+.1f dB", db)
        elapsedText = String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60)
    }

    // MARK: Permission

    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
