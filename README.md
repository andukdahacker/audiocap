# audiocap

Record the audio your Mac is currently playing, straight to a file — no
BlackHole, no Multi-Output Device, no virtual audio driver. It uses the native
**Core Audio process-tap** API (macOS 14.2+), which captures system output
without disturbing playback and can capture a single app.

Comes in two forms, sharing one capture engine (`AudioCapKit`):

- **`audiocap`** — the command-line tool.
- **AudioCap.app** — a single-window SwiftUI app you can hand to someone who
  doesn't live in a terminal. See **[GUI app](#gui-app)** and
  **[Sending it to a friend](#sending-it-to-a-friend)**.

## Requirements

- **macOS 14.2 or later** (process taps land in 14.2). This machine was built
  and tested on macOS 26.
- Xcode command-line toolchain (`swift`, `codesign`).
- **Build-time only:** `libmp3lame` + `libmpg123`, for the optional MP3 encoder.
  They are **statically linked** into the binary, so the shipped `audiocap` has
  no runtime dylib dependency.

  ```sh
  brew install lame mpg123
  ```

  If you never need `--format mp3` you can drop these — but the current
  `Package.swift` links them unconditionally, so install them (they're small).

## Build & sign

```sh
./build.sh
```

This builds a release binary and **ad-hoc code-signs it** with a stable
identifier (`com.local.audiocap`). Signing matters: macOS's privacy system (TCC)
keys the system-audio-recording permission to the binary's code signature.

The signed binary lands at:

```
.build/release/audiocap
```

> **Why not just `swift run`?** A bare `swift run` rebuilds and re-signs on the
> fly, so the TCC grant doesn't stick reliably, and the permission prompt may not
> even appear. **Build once with `./build.sh`, then run the signed binary from
> `.build/release/audiocap`.** That's the invocation that gets — and keeps — the
> permission grant.

If Homebrew lives somewhere non-standard (e.g. Intel `/usr/local`), override:

```sh
LAME_PREFIX="$(brew --prefix lame)" MPG123_PREFIX="$(brew --prefix mpg123)" ./build.sh
```

## Permissions

On first capture, macOS prompts for **system audio recording** permission (the
`NSAudioCaptureUsageDescription` string is embedded in the binary). If it's
denied or missing, `audiocap` prints exactly what to do instead of a raw error:

> System Settings ▸ Privacy & Security ▸ **Screen & System Audio Recording** →
> enable `audiocap` (or your terminal), then relaunch.

Open that pane directly:

```sh
open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
```

After granting, quit and relaunch `audiocap` so the new grant takes effect.

## Usage

```sh
# Whole-system output → WAV (48 kHz, stereo, 16-bit)
audiocap --output recording.wav

# Stop after 60 seconds
audiocap --output out.wav --duration 60

# Capture only one app (display name or bundle id)
audiocap --output out.wav --app "Google Chrome"
audiocap --output out.wav --app org.mozilla.firefox

# What's currently producing audio (with PIDs)?
audiocap --list-apps
```

- **No `--app`** → captures all system output (the default output device's
  aggregate stream).
- **`--app <name>`** → captures only that process. Matches on display name or
  bundle id. If the match is ambiguous (spans more than one distinct app), it
  lists the candidates and exits rather than guessing.
- **`--duration <seconds>`** → stops automatically. Omit to record until Ctrl-C.
- **Ctrl-C** finalizes the file properly (stops the IOProc, flushes/closes the
  file, tears down the tap and aggregate device). Interrupted recordings are
  fully playable.
- A live **elapsed time + input level meter** prints to stderr while recording,
  so you can see it's capturing real audio and not silence.

### Output formats

Default is WAV. Override with `--format` (or just use the file extension):

| `--format` | Container | Codec            | Notes                       |
|------------|-----------|------------------|-----------------------------|
| `wav`      | WAV       | 16-bit PCM       | default                     |
| `caf`      | CAF       | 16-bit PCM       |                             |
| `m4a`      | MPEG-4    | AAC 128 kbps     |                             |
| `mp3`      | MP3       | LAME, 192 kbps   | `--mp3-bitrate` to change   |

All formats are 48 kHz stereo. The tap's native stream format is read from
`kAudioTapPropertyFormat` and converted with `AVAudioConverter` — nothing is
written raw-and-hoped. No `ffmpeg`, no external runtime dependencies.

```sh
audiocap --output out.mp3 --format mp3 --mp3-bitrate 256
```

> **Note on MP3:** macOS has no built-in MP3 *encoder* (only a decoder), so MP3
> support is provided by statically linking **LAME**. That's the one dependency
> beyond `swift-argument-parser`; everything else (WAV/CAF/AAC) is pure native
> AVFoundation / Core Audio.

## GUI app

A single-window macOS app wrapping the same engine: pick a **source** (all
system audio, or a specific app — hit the refresh button to rescan what's
producing audio), choose **format** (and MP3 bitrate), pick where to **save**,
and hit **Record**. A live level meter + timer show it's capturing. If system
audio permission is missing, it shows a button that opens the right Settings
pane instead of failing silently.

Build and package it into `AudioCap.app` + a `.dmg`:

```sh
./package_app.sh
```

That produces:

```
dist/AudioCap.app     # the app
dist/AudioCap.dmg     # drag-to-install disk image (send this)
```

It ad-hoc code-signs the app with a stable identifier so the permission grant
sticks. The app icon is generated by `scripts/make_icon.sh` (regenerated
automatically if missing).

> To just run the GUI during development: `swift run AudioCapApp` — but like the
> CLI, the permission grant is more reliable from the packaged, signed app.

## Sending it to a friend

`package_app.sh` gives you `dist/AudioCap.dmg`. Send that (AirDrop, upload, etc.).

Because the app is **ad-hoc signed, not notarized by Apple**, your friend has to
get past Gatekeeper once on first launch. **The steps differ by macOS version** —
Apple removed the old right-click → Open bypass in macOS 15:

1. Open the `.dmg`, drag **AudioCap** to **Applications**.
2. Clear Gatekeeper (pick one):
   - **macOS 15 (Sequoia) / macOS 26:** double-click AudioCap, click **Done** on
     the "could not verify" dialog, then open **System Settings → Privacy &
     Security**, scroll to the **Security** section, and click **Open Anyway**
     next to AudioCap → authenticate → **Open Anyway**. (Right-click → Open does
     **not** work on these versions.)
   - **macOS 14:** **right-click** AudioCap → **Open** → **Open** again.
   - **Either version, surefire one-liner:** run once in Terminal, then open the
     app normally: `xattr -dr com.apple.quarantine /Applications/AudioCap.app`
3. On the first **Record**, macOS asks for **system audio recording** permission
   — approve it. If they miss the prompt, the app's "Open Privacy Settings"
   button takes them straight there.

That's the free path. If you later want your friend (or anyone) to just
double-click with **zero warnings**, you need an **Apple Developer account
($99/yr)** to sign with a Developer ID and **notarize** the app. The build is
otherwise the same — ping me and I'll wire up the notarization step.

## How it works

```
CATapDescription
   → AudioHardwareCreateProcessTap                (the tap)
   → AudioHardwareCreateAggregateDevice           (private aggregate wrapping it)
   → AudioDeviceCreateIOProcIDWithBlock + Start   (pull audio)
   → AVAudioConverter → AVAudioFile / libmp3lame  (convert + write)
```

Teardown runs in reverse (`AudioDeviceStop` → `DestroyIOProcID` → close file →
`DestroyAggregateDevice` → `DestroyProcessTap`), including on Ctrl-C, so nothing
is left behind in Audio MIDI Setup. The aggregate device is created private
(`kAudioAggregateDeviceIsPrivateKey`), so it never appears there anyway.

## Files

- `Sources/AudioCapKit/` — the shared capture engine (used by both CLI and GUI):
  - `CaptureEngine.swift` — the Core Audio object graph + metering hooks.
  - `AudioFileWriter.swift` — conversion + WAV/CAF/M4A/MP3 writing.
  - `AudioProcesses.swift` — `--list-apps` / source resolution.
  - `CoreAudioSupport.swift` — AudioObject property helpers.
  - `Errors.swift` — error types.
- `Sources/audiocap/main.swift` — CLI (swift-argument-parser), SIGINT handling.
- `Sources/AudioCapApp/` — the SwiftUI GUI (`AudioCapApp`, `ContentView`, `RecorderModel`).
- `Sources/CMp3Lame/` — tiny C shim over libmp3lame.
- `Info.plist` — embedded into the **CLI** binary (`NSAudioCaptureUsageDescription`).
  The GUI's copy lives in `AudioCap.app/Contents/Info.plist` (written by `package_app.sh`).
- `build.sh` — build + ad-hoc sign the **CLI**.
- `package_app.sh` — build, bundle, sign, and DMG the **GUI app**.
- `scripts/` — app-icon generator.

## Notes / deviations from the original spec

- **`--list-apps` filters on `kAudioProcessPropertyIsRunningOutput`**, not
  `...IsRunningInput`. "Running input" flags processes *recording* (mic); we want
  what's *playing*, which is running **output**.
- **`CATapDescription(stereoMixdownOfProcesses:)` takes `[AudioObjectID]`**
  (HAL process object ids), not Unix PIDs — so `--app` resolves a name/bundle-id
  to the HAL process object, not to a raw PID.
- **MP3 needed LAME.** Core Audio can't encode MP3; see the note above.
