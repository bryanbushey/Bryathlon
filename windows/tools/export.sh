#!/bin/zsh
# Rebuilds the Windows version's 3D content from the Mac app's sources (read only). Needs macOS.
set -e
cd "$(dirname "$0")/../.."
W=windows/.work/export; R=windows/.work/reference
rm -rf $W && mkdir -p $W/src $R
cp Sources/TrainerCore/*.swift $W/src/
for f in World WorldParkland WorldSite WorldTextures WorldSurfaces WorldMesh WorldFlora WorldDesert WorldLimeRock RiderModel RiderHead RiderGear HumanMesh HumanMeshData Theme GroupRideWorld; do
  sed '/^import TrainerCore$/d' Sources/Bryathlon/$f.swift > $W/src/$f.swift
done
# A way in to the bunch's riders, in the copy only.
sed -i '' 's|^    static let count = 21 .*|    func exportModels() -> [RiderModel] { build(); return models }\n&|' $W/src/GroupRideWorld.swift
# Flattened clones hide their data: leave the groups whole, and the exporter merges them.
sed -i '' 's|parent.addChildNode(group.flattenedClone())|group.name = "merged"; parent.addChildNode(group)|' $W/src/RiderModel.swift
sed -i '' 's|return flat.flattenedClone()|flat.name = "merged"; return flat|' $W/src/WorldSite.swift
cp windows/tools/export/main.swift $W/main.swift
swiftc -O -j6 -swift-version 5 -module-name PortExport $W/main.swift $W/src/*.swift -o $W/port-export
D=windows/app/data/world
list=($@); (( $#list )) || list=(riders sandline limerock nordschleife)
# Compiled once above; the exports don't depend on each other, so run them side by side.
pids=()
for c in $list; do $W/port-export $c $D/$c $R & pids+=($!); done
for p in $pids; do wait $p; done
for c in $list; do gzip -9 -n -f $D/$c.bin; done
du -sh $D
