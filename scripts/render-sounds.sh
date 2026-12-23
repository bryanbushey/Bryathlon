#!/bin/zsh
# Renders the bike sounds to a file without starting the app. Usage: scripts/render-sounds.sh [file.m4a]
set -e
cd "$(dirname "$0")/.."
OUT="${1:-build/bike-sounds.m4a}"
W=.build/sound-preview
rm -rf $W && mkdir -p $W "$(dirname "$OUT")"
swiftc -O -swift-version 5 scripts/render-sounds/main.swift Sources/Bryathlon/BikeSynth.swift -o $W/render-sounds
$W/render-sounds $W/out.wav
afconvert -f m4af -d aac -b 192000 $W/out.wav "$OUT"
echo "Wrote $OUT"
