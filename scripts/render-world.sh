#!/bin/zsh
# Renders the 3D world offscreen (see scripts/render-world/main.swift). Usage: scripts/render-world.sh [course-id] [dir]
set -e
cd "$(dirname "$0")/.."
W=.build/world-preview
rm -rf $W && mkdir -p $W/src
cp Sources/TrainerCore/*.swift $W/src/
for f in World WorldParkland WorldSite WorldTextures WorldSurfaces WorldMesh WorldFlora WorldDesert WorldLimeRock RiderModel RiderHead RiderGear HumanMesh HumanMeshData Theme; do
  sed '/^import TrainerCore$/d' Sources/Bryathlon/$f.swift > $W/src/$f.swift   # one module here
done
cp scripts/render-world/main.swift $W/main.swift
swiftc -O -swift-version 5 -module-name WorldPreview $W/main.swift $W/src/*.swift -o $W/render-world
$W/render-world "${1:-limerock}" "${2:-build/world-renders}"
