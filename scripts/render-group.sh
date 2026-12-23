#!/bin/zsh
# Renders a group ride offscreen (see scripts/render-group/main.swift). Usage: scripts/render-group.sh [course-id] [dir] [star m ahead of you] [pacer m ahead of you] [star W/kg]
set -e
cd "$(dirname "$0")/.."
W=.build/group-preview
rm -rf $W && mkdir -p $W/src
cp Sources/TrainerCore/*.swift $W/src/
for f in World WorldParkland WorldSite WorldTextures WorldSurfaces WorldMesh WorldFlora WorldDesert WorldLimeRock RiderModel RiderHead RiderGear HumanMesh HumanMeshData Theme GroupRideWorld; do
  sed '/^import TrainerCore$/d' Sources/Bryathlon/$f.swift > $W/src/$f.swift   # one module here
done
cp scripts/render-group/main.swift $W/main.swift
swiftc -O -j6 -swift-version 5 -module-name GroupPreview $W/main.swift $W/src/*.swift -o $W/render-group
$W/render-group "${1:-limerock}" "${2:-build/world-renders}" "${3:-5}" "${4:-9}" "${5:-5}"
