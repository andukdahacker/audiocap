# Architecture

Internal notes on how AudioCap captures audio. For build/run instructions see
[BUILDING.md](BUILDING.md); for signing/release see [DISTRIBUTION.md](DISTRIBUTION.md).

## The capture pipeline

AudioCap uses the native **Core Audio process-tap** API introduced in macOS 14.2.
No virtual audio driver is involved.

```
CATapDescription
   → AudioHardwareCreateProcessTap                (the tap)
   → AudioHardwareCreateAggregateDevice           (private aggregate wrapping the tap)
   → AudioDeviceCreateIOProcIDWithBlock + Start   (pull audio on a serial queue)
   → AVAudioConverter → AVAudioFile / libmp3lame  (convert + write)
```

Step by step (`Sources/AudioCapKit/CaptureEngine.swift`):

1. **Build a tap description.**
   - Whole system: `CATapDescription(stereoGlobalTapButExcludeProcesses: [])`.
   - One or more apps: `CATapDescription(stereoMixdownOfProcesses: [AudioObjectID])`.
     The array holds **HAL process object ids**, not Unix pids (see below).
   - The tap is created unmuted, so playback stays audible while recording.
2. **Create the tap** with `AudioHardwareCreateProcessTap(desc, &tapID)`.
3. **Read the tap's real stream format** via the `kAudioTapPropertyFormat`
   property (typically 48 kHz float32) — we never assume 44.1/stereo.
4. **Find the default output device UID** (`kAudioHardwarePropertyDefaultOutputDevice`
   → `kAudioDevicePropertyDeviceUID`).
5. **Create a private aggregate device** with `AudioHardwareCreateAggregateDevice`,
   whose description dictionary contains:
   - `kAudioAggregateDeviceIsPrivateKey: true` — never shows in Audio MIDI Setup.
   - `kAudioAggregateDeviceMainSubDeviceKey: <output device UID>`.
   - `kAudioAggregateDeviceTapListKey: [{ kAudioSubTapUIDKey: <tap UUID>,
     kAudioSubTapDriftCompensationKey: true }]`.
6. **Install an IOProc** with `AudioDeviceCreateIOProcIDWithBlock`, dispatched on a
   dedicated serial queue (so file I/O in the callback isn't on a realtime thread),
   then `AudioDeviceStart`.

## In the IO callback

Each callback (`handle(inputData:)`):

- Wraps the incoming `AudioBufferList` in an `AVAudioPCMBuffer` using
  `bufferListNoCopy` (the tap's native format — no copy, valid only for the
  callback's duration, which is fine because we convert immediately).
- Computes a **peak level** for the meter, throttled to ~4×/sec and delivered via
  the engine's `onMeter` callback (GUI) or printed to stderr (CLI).
- Converts and writes the buffer (see below).

## Format conversion & writing

`Sources/AudioCapKit/AudioFileWriter.swift` reconciles the tap's native format
with the output using `AVAudioConverter`, then writes with one of two backends:

- **WAV / CAF / M4A → `AVAudioFile`.** The converter targets the file's
  `processingFormat` (float32, **de-interleaved**, at the output rate/channels);
  `AVAudioFile` then encodes to 16-bit PCM (WAV/CAF) or AAC (M4A) on disk.
- **MP3 → libmp3lame** through the `CMp3Lame` C shim. Core Audio has no MP3
  *encoder*, so the converter targets **interleaved** float32 and we feed those
  samples to LAME. LAME's `_ieee_float` API expects samples already in ±1.0 full
  scale — exactly what Core Audio provides — so no scaling is applied. On close we
  call `lame_encode_flush` and `lame_mp3_tags_fid` to write the Xing/LAME header
  so players can seek and show an accurate duration.

All outputs are 48 kHz stereo by default.

## Teardown

`stop()` is idempotent and runs the reverse order so nothing leaks:

```
AudioDeviceStop → AudioDeviceDestroyIOProcID → close file
              → AudioHardwareDestroyAggregateDevice → AudioHardwareDestroyProcessTap
```

Because the aggregate device is created private, it never appears in Audio MIDI
Setup even mid-recording; the explicit destroy is belt-and-suspenders.

## Ctrl-C handling (CLI)

`Sources/audiocap/main.swift` ignores the default `SIGINT`, installs a
`DispatchSource` signal handler on a control queue, and blocks the main thread on
a semaphore. Both the signal handler and the `--duration` timer signal the same
semaphore; whichever fires first triggers a single, clean `stop()` — so an
interrupted recording is finalized (WAV header written, MP3 flushed) and fully
playable.

## Enumerating audio processes

`Sources/AudioCapKit/AudioProcesses.swift` reads
`kAudioHardwarePropertyProcessObjectList` and, per process, reads
`kAudioProcessPropertyPID`, `kAudioProcessPropertyBundleID`, and
`kAudioProcessPropertyIsRunningOutput`. Display names come from
`NSRunningApplication`. `--app` / GUI source selection resolves a name/bundle-id
to the matching HAL object id(s); ambiguous matches (spanning more than one
distinct app) are reported rather than guessed.

## Deviations from the original design sketch

- **`IsRunningOutput`, not `IsRunningInput`.** "Running input" flags processes
  *recording* (mic); "what's currently playing" is running **output**.
- **`CATapDescription(stereoMixdownOfProcesses:)` takes `[AudioObjectID]`**, not
  Unix pids — so we resolve names/bundle-ids to HAL process objects.
- **Deployment target is `.macOS("14.2")`**, not `.v14` — the tap symbols are
  14.2+, and pinning the exact floor avoids per-call `@available` guards.
- **MP3 required LAME.** macOS ships only an MP3 *decoder*; there is no native
  encoder, so libmp3lame is statically linked in.

## Source layout

- `Sources/AudioCapKit/` — shared capture engine (used by both front-ends):
  - `CaptureEngine.swift` — the Core Audio object graph + metering hooks.
  - `AudioFileWriter.swift` — conversion + WAV/CAF/M4A/MP3 writing.
  - `AudioProcesses.swift` — process enumeration / source resolution.
  - `CoreAudioSupport.swift` — `AudioObject` property helpers.
  - `Errors.swift` — error types + stderr helper.
- `Sources/audiocap/main.swift` — CLI (swift-argument-parser), SIGINT handling.
- `Sources/AudioCapApp/` — SwiftUI GUI (`AudioCapApp`, `ContentView`, `RecorderModel`).
- `Sources/CMp3Lame/` — tiny C shim over libmp3lame.
- `Info.plist` — embedded into the **CLI** binary. The GUI's copy is written into
  `AudioCap.app/Contents/Info.plist` by `package_app.sh`.
- `build.sh`, `package_app.sh`, `scripts/` — see [BUILDING.md](BUILDING.md).
