# Image credits

- `home-background.jpg`: "Mirror Lake (NY) from the South End" by Fergo22, from Wikimedia Commons
  (https://commons.wikimedia.org/wiki/File:Mirror_Lake_(NY)_from_the_South_End.jpg),
  licensed CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/). Unmodified apart from
  resizing; the app draws a tint over it.

# Map data credits

- Lime Rock Park track outline (`Sources/TrainerCore/LimeRockData.swift`): © OpenStreetMap contributors,
  available under the Open Database License (https://www.openstreetmap.org/copyright). Scaled to the
  official 2414 m lap. The app shows this credit on the map card.
- Lime Rock Park elevation: U.S. Geological Survey 3D Elevation Program (Elevation Point Query Service),
  public domain. Smoothed and sampled every ~20 m.
- Lime Rock Park surroundings (`Sources/TrainerCore/LimeRockScenery.swift`): building footprints, paddocks,
  roads and the pit lane, ponds, streams and barriers, © OpenStreetMap contributors (ODbL). The buildings are
  simple shapes drawn by the app on those footprints.
- Lime Rock Park terrain (`Sources/TrainerCore/LimeRockTerrain.swift`): USGS 3DEP elevation (ImageServer export,
  public domain), resampled to a 15 m grid about 5 km across.
- Lime Rock Park ground, trees and trackside (`assets/limerock/`, `WorldLimeRock.swift`): ground photo from USDA
  National Agriculture Imagery Program (NAIP) aerial imagery; ground and tree heights from Connecticut's 2023
  statewide lidar. Both were downloaded through CT ECO (University of Connecticut and CT DEEP, https://cteco.uconn.edu).
  CT ECO's 2023 3-inch aerial photos were only used for measuring (road edges, kerbs, walls, roof colours); they are not in the app.
- The lap reference video (IMSA's "A Lap Around Lime Rock Park" on YouTube) was only watched for the look of the
  place; nothing from it is in the app.
- No Assetto Corsa or mod files (meshes, textures, AI lines, map images) are used. Only public facts about
  the track (length, direction, location) were read from the mod's description.
- Nürburgring Nordschleife track outline (`Sources/TrainerCore/NordschleifeData.swift`) and surroundings
  (`NordschleifeScenery.swift`: buildings, car parks, roads incl. the GP circuit and pit lanes, ponds, streams) and
  woodland (the `forest` grid in `NordschleifeTerrain.swift`): © OpenStreetMap contributors, ODbL
  (https://www.openstreetmap.org/copyright). Lap scaled to the official 20 832 m, timed from the T13 straight.
- Nürburgring elevation and terrain (`NordschleifeData.swift` profile, `NordschleifeTerrain.swift` heights):
  © GeoBasis-DE / LVermGeoRP (2025), DGM1 digital terrain model, Datenlizenz Deutschland – Namensnennung 2.0
  (https://www.govdata.de/dl-de/by-2-0), from https://geobasis-rlp.de. Averaged to 5 m, sampled every ~20 m along the
  track (bridge decks interpolated) and smoothed; terrain resampled to a 25 m grid about 9.5 km across.
- No game, sim or mod assets of the Nürburgring are used; the buildings, trees and barriers are drawn by the app.

# Music credits

- `menu-music/`: original tunes made in code for Bryathlon by `scripts/menu-music.swift`. No samples, recordings or existing music.
