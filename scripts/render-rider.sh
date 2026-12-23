#!/bin/zsh
# Renders the rider model to PNGs (see scripts/render-rider/main.swift).
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -O -swift-version 5 scripts/render-rider/main.swift Sources/Bryathlon/RiderModel.swift Sources/Bryathlon/RiderHead.swift Sources/Bryathlon/RiderGear.swift Sources/Bryathlon/HumanMesh.swift Sources/Bryathlon/HumanMeshData.swift -o .build/render-rider
.build/render-rider "${1:-build/rider-renders}" "${2:-road}" "${3:-stealth}" "${@:4}"
