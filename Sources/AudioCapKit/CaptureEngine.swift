import AVFoundation
import CoreAudio
import Foundation

public enum TapTarget {
    case systemWide
    case processes([AudioObjectID], label: String)

    public var label: String {
        switch self {
        case .systemWide: return "all system output"
        case .processes(_, let label): return label
        }
    }
}

/// Owns the whole Core Audio object graph: process tap → private aggregate
/// device → IOProc → file writer. Create it, `start()`, then `stop()` exactly
/// once (stop is idempotent so the SIGINT path and duration path can both call).
public final class CaptureEngine {
    private let target: TapTarget
    private let outURL: URL
    private let format: OutputFormat
    private let mp3Bitrate: Int

    // MARK: Reporting hooks (used by the GUI; the CLI reads logsToStderr).

    /// If true, the engine writes its meter/status lines to stderr (CLI mode).
    /// The GUI sets this false and consumes `onMeter` / `onError` instead.
    public var logsToStderr = true
    /// Called ~4×/sec with (elapsed seconds, peak amplitude 0…1). Fires on an
    /// internal queue — hop to the main thread before touching UI.
    public var onMeter: ((TimeInterval, Float) -> Void)?
    /// Called with a human-readable message if a runtime write/convert error
    /// occurs mid-recording. Also fires off the main thread.
    public var onError: ((String) -> Void)?

    // Core Audio object ids (0 == not created).
    private var tapID: AudioObjectID = 0
    private var aggregateID: AudioObjectID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private var tapDescription: CATapDescription?

    private var writer: AudioFileWriter?
    private var sourceFormat: AVAudioFormat?

    private let ioQueue = DispatchQueue(label: "com.local.audiocap.io")
    private var started = false
    private var stopped = false

    // Metering / progress state (touched only on ioQueue).
    private var startDate: Date?
    private var lastMeterPrint: Date = .distantPast
    private var totalFrames: Int64 = 0

    public init(target: TapTarget, outURL: URL, format: OutputFormat, mp3Bitrate: Int) {
        self.target = target
        self.outURL = outURL
        self.format = format
        self.mp3Bitrate = mp3Bitrate
    }

    // MARK: - Setup

    public func start() throws {
        try createTap()
        try readTapFormat()
        try createAggregateDevice()
        try createWriter()
        try startIO()
    }

    private func createTap() throws {
        let description: CATapDescription
        switch target {
        case .systemWide:
            // Whole-system capture, stereo, excluding no one.
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        case .processes(let ids, _):
            // Specific processes, mixed down to stereo. NB: these are HAL process
            // *object ids* (AudioObjectID), not Unix pids.
            description = CATapDescription(stereoMixdownOfProcesses: ids)
        }
        description.name = "audiocap-tap"
        description.isPrivate = true
        // Default mute behavior leaves playback audible while we capture.
        self.tapDescription = description

        var id: AudioObjectID = 0
        let status = AudioHardwareCreateProcessTap(description, &id)
        guard status == noErr, id != 0 else {
            throw permissionOrSetupError(forTapStatus: status)
        }
        self.tapID = id
    }

    private func readTapFormat() throws {
        var asbd = AudioStreamBasicDescription()
        guard let got: AudioStreamBasicDescription = CA.value(tapID, kAudioTapPropertyFormat, default: asbd),
              got.mSampleRate > 0, got.mChannelsPerFrame > 0 else {
            throw AudioCapError.setup("Could not read tap stream format (kAudioTapPropertyFormat).")
        }
        asbd = got
        guard let fmt = AVAudioFormat(streamDescription: &asbd) else {
            throw AudioCapError.setup("Tap reported an unsupported stream format.")
        }
        self.sourceFormat = fmt
        if logsToStderr {
            eprint("Tap format: \(Int(fmt.sampleRate)) Hz, \(fmt.channelCount) ch, \(fmt.commonFormat == .pcmFormatFloat32 ? "float32" : "pcm")")
        }
    }

    private func defaultOutputDeviceUID() -> String? {
        guard let deviceID: AudioObjectID = CA.value(systemObject, kAudioHardwarePropertyDefaultOutputDevice, default: 0),
              deviceID != 0 else { return nil }
        return CA.string(deviceID, kAudioDevicePropertyDeviceUID)
    }

    private func createAggregateDevice() throws {
        guard let tapUUID = tapDescription?.uuid.uuidString else {
            throw AudioCapError.setup("Missing tap UUID.")
        }
        guard let outputUID = defaultOutputDeviceUID() else {
            throw AudioCapError.setup("Could not determine the default output device UID.")
        }

        let aggUID = "com.local.audiocap.aggregate.\(tapUUID)"
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "audiocap-aggregate",
            kAudioAggregateDeviceUIDKey as String: aggUID,
            kAudioAggregateDeviceMainSubDeviceKey as String: outputUID,
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceIsStackedKey as String: false,
            kAudioAggregateDeviceTapListKey as String: [
                [
                    kAudioSubTapUIDKey as String: tapUUID,
                    kAudioSubTapDriftCompensationKey as String: true
                ]
            ]
        ]

        var id: AudioObjectID = 0
        let status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &id)
        guard status == noErr, id != 0 else {
            throw AudioCapError.setup("AudioHardwareCreateAggregateDevice failed: \(CA.describe(status))")
        }
        self.aggregateID = id
    }

    private func createWriter() throws {
        guard let sourceFormat else { throw AudioCapError.setup("No source format.") }
        self.writer = try AudioFileWriter(url: outURL,
                                          format: format,
                                          sourceFormat: sourceFormat,
                                          mp3BitrateKbps: mp3Bitrate)
    }

    private func startIO() throws {
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) {
            [weak self] _, inInputData, _, _, _ in
            self?.handle(inputData: inInputData)
        }
        guard status == noErr, let procID else {
            throw AudioCapError.setup("AudioDeviceCreateIOProcIDWithBlock failed: \(CA.describe(status))")
        }
        self.ioProcID = procID

        let startStatus = AudioDeviceStart(aggregateID, procID)
        guard startStatus == noErr else {
            throw AudioCapError.setup("AudioDeviceStart failed: \(CA.describe(startStatus))")
        }
        self.started = true
        self.startDate = Date()
        if logsToStderr {
            eprint("Recording \(target.label) → \(outURL.lastPathComponent)  (Ctrl-C to stop)")
        }
    }

    // MARK: - IO callback

    private func handle(inputData: UnsafePointer<AudioBufferList>) {
        guard let sourceFormat, let writer, !stopped else { return }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat,
                                            bufferListNoCopy: inputData,
                                            deallocator: nil) else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        totalFrames += Int64(frames)

        let peak = peakLevel(buffer)

        do {
            try writer.write(buffer)
        } catch {
            if logsToStderr { eprint("\nWrite error: \(error)") }
            onError?("Write error: \(error)")
        }

        reportMeterIfNeeded(peak: peak)
    }

    private func peakLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        var peak: Float = 0
        for c in 0..<channelCount {
            let samples = channels[c]
            for i in 0..<frames {
                let v = abs(samples[i])
                if v > peak { peak = v }
            }
        }
        return peak
    }

    private func reportMeterIfNeeded(peak: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastMeterPrint) >= 0.25 else { return }
        lastMeterPrint = now

        let elapsed = now.timeIntervalSince(startDate ?? now)

        // GUI hook (fires on ioQueue; consumer hops to main).
        onMeter?(elapsed, peak)

        guard logsToStderr else { return }
        let mm = Int(elapsed) / 60
        let ss = Int(elapsed) % 60

        let db = peak > 0 ? 20 * log10(peak) : -120
        let clampedDb = max(-60, min(0, db))
        let filled = Int((clampedDb + 60) / 60 * 20) // 0...20
        let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: 20 - filled)
        let dbText = db <= -120 ? "  -inf" : String(format: "%+5.1f", db)

        eprint(String(format: "\r[%02d:%02d] %@ %@ dB   ", mm, ss, bar as NSString, dbText as NSString),
               terminator: "")
    }

    // MARK: - Teardown (reverse order)

    /// Stop capture and finalize the file. Idempotent and safe from a signal
    /// handler path. Tears down IOProc → aggregate device → tap so nothing is
    /// left behind in Audio MIDI Setup.
    public func stop() {
        ioQueue.sync {
            guard !stopped else { return }
            stopped = true
        }

        if started, let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
        }
        if let ioProcID {
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }

        // Finalize the file (writes WAV header / flushes MP3) before we drop it.
        writer?.close()
        writer = nil

        if aggregateID != 0 {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = 0
        }
        if tapID != 0 {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = 0
        }

        if started {
            if logsToStderr {
                let secs = Double(totalFrames) / (sourceFormat?.sampleRate ?? 48_000)
                eprint(String(format: "\nSaved %@  (%.1f s captured)", outURL.path as NSString, secs))
            }
            started = false
        }
    }

    /// Seconds of audio captured so far (for the GUI's saved-confirmation).
    public var capturedSeconds: Double {
        Double(totalFrames) / (sourceFormat?.sampleRate ?? 48_000)
    }

    // MARK: - Permission diagnosis

    private func permissionOrSetupError(forTapStatus status: OSStatus) -> AudioCapError {
        // On denial/missing grant the tap can't be created. We can't always map
        // the exact OSStatus to "permission", so surface actionable guidance.
        let guidance = """
        Could not create the audio process tap (status \(CA.describe(status))).

        This is almost always the system-audio-recording permission.
          1. Open  System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording
             (open directly: open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
          2. Enable "audiocap" (or your terminal app) in the list.
          3. Quit and relaunch this tool so the new grant takes effect.

        Note: a bare `swift run` often does NOT get a durable grant. Build and
        code-sign the binary first (see README / build.sh) and run the signed
        binary from .build/, e.g.  .build/release/audiocap --output out.wav
        """
        return .permission(guidance)
    }
}
