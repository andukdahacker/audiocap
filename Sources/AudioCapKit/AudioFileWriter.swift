import AVFoundation
import CMp3Lame
import Foundation

public enum OutputFormat: String, CaseIterable {
    case wav
    case caf
    case m4a
    case mp3

    /// Human label for pickers.
    public var displayName: String {
        switch self {
        case .wav: return "WAV (16-bit PCM)"
        case .caf: return "CAF (16-bit PCM)"
        case .m4a: return "M4A (AAC)"
        case .mp3: return "MP3 (LAME)"
        }
    }
}

/// Converts incoming tap buffers to the chosen output and writes them.
///
/// Two backends:
///  - wav / caf / m4a → AVAudioFile (Core Audio does the PCM/AAC encoding).
///  - mp3            → libmp3lame via the CMp3Lame C shim (Core Audio can't
///                     encode MP3), fed interleaved float PCM.
///
/// In both cases an AVAudioConverter reconciles the tap's native stream format
/// (sample rate / channel count / interleaving) with what the backend wants.
final class AudioFileWriter {
    private let converter: AVAudioConverter
    private let sourceFormat: AVAudioFormat
    private let targetFormat: AVAudioFormat

    // AVAudioFile backend (wav/caf/m4a)
    private var file: AVAudioFile?

    // LAME backend (mp3)
    private var mp3: OpaquePointer?

    let outURL: URL

    init(url: URL,
         format: OutputFormat,
         sourceFormat: AVAudioFormat,
         sampleRate: Double = 48_000,
         channels: AVAudioChannelCount = 2,
         mp3BitrateKbps: Int = 192) throws {
        self.outURL = url
        self.sourceFormat = sourceFormat

        switch format {
        case .wav, .caf, .m4a:
            let settings: [String: Any]
            if format == .m4a {
                settings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: 128_000
                ]
            } else {
                settings = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            }
            let file = try AVAudioFile(forWriting: url, settings: settings)
            self.file = file
            // Buffers handed to AVAudioFile.write must be in its processingFormat
            // (float32, deinterleaved, at the file's rate/channels).
            self.targetFormat = file.processingFormat

        case .mp3:
            // LAME wants interleaved float PCM at the output rate/channels.
            guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: sampleRate,
                                          channels: channels,
                                          interleaved: true) else {
                throw AudioCapError.setup("Could not build interleaved float format for MP3")
            }
            self.targetFormat = fmt
            guard let enc = url.path.withCString({ path in
                mp3enc_open(path, Int32(sampleRate), Int32(channels), Int32(mp3BitrateKbps))
            }) else {
                throw AudioCapError.setup("libmp3lame failed to open \(url.path) for writing")
            }
            self.mp3 = enc
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw AudioCapError.setup("Could not create AVAudioConverter from tap format \(sourceFormat) to \(targetFormat)")
        }
        self.converter = converter
    }

    /// Convert one tap buffer and append it. Runs on the IOProc queue.
    func write(_ input: AVAudioPCMBuffer) throws {
        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 32
        guard capacity > 0,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return
        }

        var supplied = false
        var convError: NSError?
        let status = converter.convert(to: output, error: &convError) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return input
        }

        if status == .error, let convError {
            throw AudioCapError.runtime("Audio conversion failed: \(convError.localizedDescription)")
        }
        guard output.frameLength > 0 else { return }

        if let file {
            try file.write(from: output)
        } else if let mp3 {
            // Interleaved buffer: one AudioBuffer holding channel-interleaved floats.
            guard let raw = output.audioBufferList.pointee.mBuffers.mData else { return }
            let ptr = raw.assumingMemoryBound(to: Float.self)
            if mp3enc_encode(mp3, ptr, Int32(output.frameLength)) != 0 {
                throw AudioCapError.runtime("libmp3lame encode failed")
            }
        }
    }

    /// Flush and close. Releasing AVAudioFile finalizes its header (critical for
    /// WAV); the LAME path writes its flush frames and Xing tag here.
    func close() {
        file = nil
        if let mp3 {
            _ = mp3enc_close(mp3)
            self.mp3 = nil
        }
    }
}
