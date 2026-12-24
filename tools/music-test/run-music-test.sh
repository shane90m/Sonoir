#!/bin/bash
# Builds and runs the Apple Music test with Apple's Command Line Tools. Does not touch SoundMax.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
echo "==> Building..."
xcrun swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
      -target "$(uname -m)-apple-macos13.0" MusicTest.swift -o build/music-test
build/music-test | tee music-test-report.txt
