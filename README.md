# AudioCap

**Record the audio your Mac is playing — straight to a file.** Music, a video
call, a YouTube tab, a game — if your Mac is playing it, AudioCap can save it. No
BlackHole, no virtual audio driver, nothing running in the background. Your audio
keeps playing normally while it records.

### [⬇︎ Download for macOS](https://github.com/andukdahacker/audiocap/releases/latest/download/AudioCap.dmg) &nbsp;·&nbsp; [Website](https://andukdahacker.github.io/audiocap/)

Requires **macOS 14.2 or later** · Apple Silicon & Intel · Free

---

## Opening the app the first time

AudioCap is free and open-source, but it isn't signed through Apple's paid
notarization program — so the **first time** you open it, macOS shows a warning
like *"Apple could not verify AudioCap is free of malware."* That's expected.
Here's how to get past it (you only do this once):

### 1. Install it
Open the downloaded **AudioCap.dmg**, then drag **AudioCap** onto the
**Applications** folder.

### 2. Allow it to open

**On macOS 15 (Sequoia) and macOS 26:**
1. Double-click **AudioCap**. You'll see the "could not verify" warning — click **Done**.
2. Open  **System Settings → Privacy & Security**.
3. Scroll down to the **Security** section. You'll see *"AudioCap was blocked to
   protect your Mac."* Click **Open Anyway**.
4. Confirm with Touch ID or your password, then click **Open Anyway** once more.

**On macOS 14:**
- **Right-click** (or Control-click) **AudioCap** → **Open** → **Open** again.

**Any version — the one-line shortcut:** open the Terminal app and run this, then
open AudioCap normally:
```sh
xattr -dr com.apple.quarantine /Applications/AudioCap.app
```

After this one-time approval, AudioCap opens like any other app from then on.

---

## Using the app

<img src="docs/screenshot.png" width="420" alt="AudioCap window">

1. **Source** — choose **All system audio**, or pick a specific app from the list.
   Hit the ↻ refresh button to rescan which apps are currently making sound.
2. **Format** — **WAV** (default), **CAF**, **M4A** (AAC), or **MP3**. For MP3 you
   can pick the bitrate.
3. **Save to** — click **Choose…** to set where the recording goes.
4. **Record** — press it, and you'll see a live level meter and a timer so you know
   it's actually capturing. Press **Stop** to finish and save the file.

### The permission prompt

The very first time you hit **Record**, macOS asks for permission to record system
audio — click **Allow**. If you miss it or tap the wrong thing, the app shows an
**Open Privacy Settings** button that takes you straight to the right place
(*Privacy & Security → Screen & System Audio Recording*), where you can switch
AudioCap on.

---

## Command line (optional)

Prefer the terminal, or want to script recordings? There's a companion CLI,
`audiocap`, with the same engine. (Build it from source — see below — or grab it
from the repo.)

```sh
# Record all system audio to a WAV file (48 kHz, stereo)
audiocap --output recording.wav

# Stop automatically after 60 seconds
audiocap --output out.wav --duration 60

# Record only one app (by display name or bundle id)
audiocap --output out.wav --app "Google Chrome"

# List apps currently producing audio
audiocap --list-apps

# MP3 at a specific bitrate
audiocap --output out.mp3 --format mp3 --mp3-bitrate 256
```

- Without `--app`, it captures everything. With `--app`, only that app — if the
  name is ambiguous it lists the matches and stops rather than guessing.
- Without `--duration`, it records until you press **Ctrl-C** — which cleanly
  finalizes the file (interrupted recordings are still fully playable).
- Formats: `wav` (default), `caf`, `m4a` (AAC), `mp3`. All 48 kHz stereo.

---

## Build from source

For developers who want to build it themselves:

```sh
# One-time: install the MP3 encoder libraries (statically linked in; no runtime dep)
brew install lame mpg123

# The command-line tool → .build/release/audiocap
./build.sh

# The app + a shareable .dmg → dist/AudioCap.app and dist/AudioCap.dmg
./package_app.sh
```

Requires the Xcode command-line tools (`swift`, `codesign`). Both scripts ad-hoc
code-sign the output for local use. A new release of the app is published
automatically by GitHub Actions whenever a `v*` tag is pushed.

It uses the native **Core Audio process-tap** API (macOS 14.2+): a system/per-app
tap feeds a private aggregate device, whose audio is converted with
`AVAudioConverter` and written out as WAV/CAF/M4A (native) or MP3 (via a
statically-linked LAME).

### Developer documentation

- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** — the capture pipeline, format
  conversion, teardown, and Core Audio specifics.
- **[docs/BUILDING.md](docs/BUILDING.md)** — targets, dependencies, build/run,
  and permissions while developing.
- **[docs/DISTRIBUTION.md](docs/DISTRIBUTION.md)** — signing, Gatekeeper, the DMG,
  the CI release workflow, and the path to notarization.

---

## Privacy

AudioCap records only when you tell it to, writes only to the file you choose, and
sends nothing anywhere. It has no network code at all.
