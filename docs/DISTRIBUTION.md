# Distribution, signing & releases

How AudioCap is signed and shipped. For build instructions see
[BUILDING.md](BUILDING.md).

## Code signing (current: ad-hoc, free)

Both `build.sh` and `package_app.sh` **ad-hoc code-sign** their output
(`codesign --sign -`) with a stable identifier, `com.local.audiocap`. This is
free and needs no Apple Developer account.

Two reasons signing matters:

1. **TCC** (the privacy system) keys the system-audio-recording grant to the
   binary's code signature. Ad-hoc signing gives a stable-enough identity that the
   grant persists for a given build.
2. macOS won't remember permissions for a totally unsigned binary reliably.

## Gatekeeper on the download side

Ad-hoc signing is **not** notarization. A `.dmg` downloaded from the web carries a
quarantine attribute, so on first launch macOS shows *"Apple could not verify
AudioCap is free of malware."* The user clears it once:

- **macOS 15 (Sequoia) / macOS 26:** double-click → **Done**, then
  **System Settings → Privacy & Security → Security → Open Anyway** → authenticate
  → **Open Anyway**. (Apple removed the old right-click → Open bypass in macOS 15.)
- **macOS 14:** right-click → **Open** → **Open**.
- **Any version:** `xattr -dr com.apple.quarantine /Applications/AudioCap.app`.

The end-user copy of these steps lives in the top-level `README.md` and on the
landing page (`docs/index.html`).

## DMG packaging

`package_app.sh` assembles the bundle by hand (SwiftPM has no app-bundle product):

- `Contents/MacOS/AudioCapApp` — the executable.
- `Contents/Info.plist` — written by the script, includes
  `NSAudioCaptureUsageDescription`, `CFBundleIdentifier` (`com.local.audiocap`),
  `LSMinimumSystemVersion` `14.2`, `NSHighResolutionCapable`, `NSPrincipalClass`.
- `Contents/Resources/AppIcon.icns` — from `scripts/make_icon.sh`.

Then it `codesign --deep`-signs the bundle and builds a UDZO `.dmg` containing the
app plus an `/Applications` symlink for drag-installation.

## Releases (GitHub Actions)

`.github/workflows/release.yml` builds and publishes automatically:

- **Trigger:** pushing a `v*` tag (or manual `workflow_dispatch`).
- **Runner:** `macos-15` (Apple Silicon, recent SDK).
- **Steps:** `brew install lame mpg123` → `./package_app.sh` → upload
  `dist/AudioCap.dmg` as a workflow artifact and attach it to a GitHub Release via
  `softprops/action-gh-release`.

Cut a new version:

```sh
git tag v1.0.1
git push origin v1.0.1
```

Stable "latest" download link (used by the landing page's button):

```
https://github.com/andukdahacker/audiocap/releases/latest/download/AudioCap.dmg
```

## Landing page (GitHub Pages)

`docs/index.html` is served by GitHub Pages (configured to publish from the `main`
branch, `/docs` folder) at <https://andukdahacker.github.io/audiocap/>. It's a
self-contained page (inline CSS, local images) with a download button pointing at
the "latest release" asset above.

## Zero-friction distribution (future: notarization)

To let anyone double-click with **no Gatekeeper warning**, you need an **Apple
Developer Program** membership ($99/yr) and to switch from ad-hoc signing to:

1. Sign with a **Developer ID Application** certificate:
   `codesign --sign "Developer ID Application: <name> (<TEAMID>)" --options runtime …`
   (hardened runtime is required for notarization).
2. **Notarize** the `.dmg` with `xcrun notarytool submit --wait` using an
   App-Store-Connect API key or app-specific password.
3. **Staple** the ticket: `xcrun stapler staple AudioCap.dmg`.

This slots into `package_app.sh` and the CI workflow with a few env-provided
secrets (the certificate and notary credentials). It was deliberately deferred —
the project currently ships the free ad-hoc path.
