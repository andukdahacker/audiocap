#!/bin/bash
#
# Build and code-sign audiocap.
#
# Code signing matters: TCC (the privacy system) keys the system-audio-recording
# grant to the binary's code signature. An unsigned binary tends not to get a
# durable grant, and `swift run` rebuilds/re-signs each time. So we build a
# release binary and ad-hoc sign it with a STABLE identifier.
#
set -euo pipefail
cd "$(dirname "$0")"

# libmp3lame + mpg123 are build-time deps (statically linked into the binary).
export LAME_PREFIX="${LAME_PREFIX:-$(brew --prefix lame 2>/dev/null || echo /opt/homebrew/opt/lame)}"
export MPG123_PREFIX="${MPG123_PREFIX:-$(brew --prefix mpg123 2>/dev/null || echo /opt/homebrew/opt/mpg123)}"

missing=0
if [ ! -f "$LAME_PREFIX/lib/libmp3lame.a" ]; then
    echo "error: libmp3lame.a not found under $LAME_PREFIX" >&2
    echo "       install it with:  brew install lame" >&2
    missing=1
fi
if [ ! -f "$MPG123_PREFIX/lib/libmpg123.a" ]; then
    echo "error: libmpg123.a not found under $MPG123_PREFIX" >&2
    echo "       install it with:  brew install mpg123" >&2
    missing=1
fi
[ "$missing" -eq 0 ] || exit 1

echo "Building (release)…"
swift build -c release 2>&1 | grep -v 'was built for newer' || true

BIN="$(swift build -c release --show-bin-path)/audiocap"

echo "Code-signing (ad-hoc)…"
codesign --force --sign - --identifier com.local.audiocap "$BIN"

echo
echo "Built and signed: $BIN"
echo "Verify plist:     otool -s __TEXT __info_plist \"$BIN\" >/dev/null && echo ok"
echo
echo "Run it, e.g.:"
echo "  $BIN --list-apps"
echo "  $BIN --output recording.wav --duration 10"
