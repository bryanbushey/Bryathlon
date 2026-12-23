# Nordschleife data generator

Rebuilds `Sources/TrainerCore/Nordschleife{Data,Terrain,Scenery}.swift`. Work in a scratch folder (`W`).

1. OSM raceways: Overpass `way["highway"="raceway"](50.31,6.90,50.39,7.04)` with nodes → `W/dl/raceway.osm`.
   `python3 -I chain.py W/dl/raceway.osm W/loop_raw.json` chains the Nordschleife ways into one clockwise loop.
2. OSM surroundings: Overpass in bbox `50.300,6.890,50.400,7.045` for buildings, parking, water, highways, raceways,
   streams, fences and woodland ways → `W/dl/area.osm`; woodland/water relations → `W/dl/rel.osm`.
3. Elevation: RLP DGM1 1 km GeoTIFF tiles `dgm1_32_{E}_{N}_1_rp_YYYY.tif` for E 350–359, N 5576–5585 (UTM32), listed
   in `https://geobasis-rlp.de/data/dgm1/current/meta4/dgm1_tif_07131.meta4` (+ 07233, 07137) → `W/dl/tif/`.
   `swiftc -O mosaic.swift -o mosaic && ./mosaic W/dl/tif W/dem5.f32` averages them to one 5 m float grid.
4. `python3 -I build.py W Sources/TrainerCore` writes the three Swift files.
