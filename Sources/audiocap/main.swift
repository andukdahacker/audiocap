import ArgumentParser
import AudioCapKit
import Foundation

struct AudioCap: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "audiocap",
        abstract: "Record the audio your Mac is playing using native Core Audio process taps."
    )

    @Option(name: .shortAndLong, help: "Output file path.")
    var output: String?

    @Option(name: .long, help: "Stop automatically after N seconds. Omit to record until Ctrl-C.")
    var duration: Double?

    @Option(name: .long, help: "Capture only this app (display name or bundle id). Omit to capture all system output.")
    var app: String?

    @Option(name: .long, help: "Output format: wav | caf | m4a | mp3.")
    var format: String?

    @Option(name: .long, help: "MP3 bitrate in kbps (mp3 only).")
    var mp3Bitrate: Int = 192

    @Flag(name: .long, help: "List processes currently producing audio, with PIDs, then exit.")
    var listApps: Bool = false

    func run() throws {
        if listApps {
            AudioProcesses.printList()
            return
        }

        guard let output else {
            throw ValidationError("Missing --output. Example: audiocap --output recording.wav")
        }

        let outURL = URL(fileURLWithPath: output)
        let outputFormat = try resolveFormat(explicit: format, url: outURL)

        let target = try resolveTarget(app: app)

        let engine = CaptureEngine(target: target,
                                   outURL: outURL,
                                   format: outputFormat,
                                   mp3Bitrate: mp3Bitrate)
        do {
            try engine.start()
        } catch let e as AudioCapError {
            eprint("\n" + e.description)
            throw ExitCode.failure
        }

        // Stop on SIGINT (Ctrl-C) or after --duration. Both signal the same
        // semaphore; teardown then finalizes the file exactly once.
        let done = DispatchSemaphore(value: 0)
        let controlQueue = DispatchQueue(label: "com.local.audiocap.control")

        signal(SIGINT, SIG_IGN)
        let sigSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: controlQueue)
        sigSource.setEventHandler { done.signal() }
        sigSource.resume()

        if let duration, duration > 0 {
            controlQueue.asyncAfter(deadline: .now() + duration) { done.signal() }
        }

        done.wait()
        engine.stop()
    }

    private func resolveFormat(explicit: String?, url: URL) throws -> OutputFormat {
        if let explicit {
            guard let f = OutputFormat(rawValue: explicit.lowercased()) else {
                throw ValidationError("Unknown --format '\(explicit)'. Use wav, caf, m4a, or mp3.")
            }
            return f
        }
        // Infer from extension, defaulting to WAV.
        if let f = OutputFormat(rawValue: url.pathExtension.lowercased()) {
            return f
        }
        return .wav
    }

    private func resolveTarget(app: String?) throws -> TapTarget {
        guard let app else { return .systemWide }

        switch AudioProcesses.resolve(query: app) {
        case .matched(let ids, let label):
            return .processes(ids, label: label)
        case .none:
            throw ValidationError("""
            No audio process matched "\(app)".
            Run `audiocap --list-apps` to see what's currently tappable. The app
            must be running and producing audio to be tapped by name.
            """)
        case .ambiguous(let candidates):
            var msg = "\"\(app)\" is ambiguous — it matches multiple apps:\n"
            for c in candidates {
                msg += "  - \(c.name)  [\(c.bundleID ?? "no bundle id")]  pid \(c.pid)\n"
            }
            msg += "Refine --app to an exact display name or bundle id."
            throw ValidationError(msg)
        }
    }
}

AudioCap.main()
