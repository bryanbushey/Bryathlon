# Lime Rock map data

Working scripts behind `assets/limerock/` and the tables in `WorldLimeRock.swift`. Coordinates: metres from the
start/finish line (41.9285995, -73.3810094), x east, z south. The app stretches them ~2 % so the lap is 2414 m.

1. `fetch.py`: downloads a raster for a rectangle from CT ECO's image services (DEM, surface model, NAIP, 2023 ortho).
2. `unroll.swift`, `edges.py`: unroll the ortho along the road and trace the edge lines (outline and widths).
3. `base.py`: compares the course profile with the lidar and gives the base height (533.49 ft = course elevation 0).
4. `build.swift`: makes the terrain grids, tree list and ground photos:
   `build <workdir> Sources/TrainerCore/LimeRockScenery.swift assets/limerock 533.49`

They expect the downloads in a `web/` folder beside them, and some traces were corrected by hand.
