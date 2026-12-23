# Bryathlon

Local ERG trainer app for the Zwift Hub (project folder: BikeTrain). Plan: `GAME_PLAN_AND_NOTES.md`. Confirmed device
services: `PHASE0_DEVICES.md`.

## Build and run (no Xcode needed)

```bash
./scripts/make-app.sh && open build/Bryathlon.app
```

- Builds are signed with the self-signed **"Bryathlon Local Signing"** certificate in the login keychain
  (created 2026-12-17), so macOS keeps Bluetooth/Documents permissions across rebuilds. To remove it:
  Keychain Access → login → My Certificates → delete "Bryathlon Local Signing". Without it the script
  falls back to ad-hoc signing and the prompts return after every build.
- First launch asks for Bluetooth permission: allow it. The app is ad-hoc signed, so after a
  rebuild macOS may ask again (or, if it silently fails, toggle BikeTrain off and on in
  System Settings → Privacy & Security → Bluetooth).
- Quit Zwift and Zwift Companion first: only one app can hold the trainer.
- The app remembers the trainer after the first connect and reconnects on its own.

## Parser checks

```bash
swift run CoreChecks
```

## Building with only Command Line Tools: limits found
- `@State` and Swift Testing (`@Test`) are macros whose plugins ship only with full Xcode.
  Use `@StateObject`/`@ObservedObject` and plain checks in `CoreChecks` instead, or install Xcode.

## Layout
- `Sources/TrainerCore/`: FTMS / heart rate parsing and control-point bytes (no Bluetooth)
- `Sources/Bryathlon/`: SwiftUI app. Devices: `TrainerConnection`, `HeartRateMonitor`, `ClickConnection`,
  `PowerMeterConnection`. Ride: `RideRecorder` (speed, distance, .FIT). Screens: `ContentView`, `PairingView`,
  `SettingsView`, `WorkoutBuilderView`.
- Rides are saved to `~/Documents/BikeTrain/rides/*.fit`; built workouts to `workouts/`.
- Strava (arrow icon, top right): create your own API app at strava.com/settings/api (callback domain
  `localhost`), paste Client ID + Secret, Connect. Sign-in redirects to a one-shot listener on 127.0.0.1;
  tokens + secret live in ~/Library/Application Support/Bryathlon/strava-secrets.json (mode 0600; the Keychain prompted for the Mac password after every rebuild). Saved rides then upload automatically.
- Strava route map: every recorded second carries a real-world position (`Course.origin` + `CourseLayout.coordinate`). Lime Rock and
  the Nordschleife sit on the real tracks; Copper Springs is drawn on empty playa in Nevada's Black Rock Desert (41.060, -118.804).
  Uploads use `sport_type=VirtualRide` and no `trainer` flag, because Strava hides the map of rides tagged indoor. New maps need an `origin`.
- Screenshots without screen-recording permission: run the debug binary with `BRYATHLON_SNAPSHOTS=<dir>`.
- `workouts/`: your `.zwo` files, copied from `~/Documents/Zwift/Workouts/`

## World
- 3D view (mountain/gauge icon toggles it): SceneKit, all primitives, no game assets. `World.swift` builds the
  road, desert and rider; `WorldHUD.swift` draws numbers and the elevation strip.
- `GPSMap.swift` is the ride screen's top-right map: zoomed in on the rider with the riding direction up (compass shows
  north), following the spot where the 3D world draws the rider.
- Courses live in `Sources/TrainerCore/Course.swift` (elevation vs distance) and `CourseLayout.swift` (loop shape).
  Copper Springs (id "sandline"): Bryathlon's own 17.2 km flat loop, ~20 m climbing. Speed uses the grade; rides record altitude.
- App icon: `swift scripts/make-icon.swift assets/AppIcon-1024.png`; make-app.sh turns it into AppIcon.icns.
- Ride flow: START → `MapSelectView` → `RideScreen` (full screen). `RideRecorder` waits in `.waiting` until power or
  cadence appears, then starts the clock and calls `onSetOff` (which starts the workout).

## Lime Rock Park

The second map is the real circuit, built from survey data (`WorldLimeRock.swift` + `assets/limerock/`): the ground is
Connecticut's 2023 lidar under a summer aerial photo (USDA NAIP), and each of the ~8,400 trees near the track stands
where the lidar found it, at its real height. Road width, edge lines, concrete kerbs, white walls, tyre walls, guard
rails, both bridges and the paint at the line were measured from aerial photos. Building footprints come from
OpenStreetMap (ODbL). The track profile (`LimeRockData.elevation`, USGS 3DEP) is what sets the resistance; the scenery
never changes it. `make-app.sh` copies `assets/limerock` into the app; without those files the map falls back to
the older generated look (`WorldParkland.swift`). How the data was made: `scripts/maps/limerock/README.md`. To preview the world without starting the app: `scripts/render-world.sh limerock` (PNGs in
`build/world-renders`).

## Nürburgring Nordschleife

The third map is the full 20.8 km Nordschleife, clockwise from the line on the T13 straight (Sabine-Schmitz-Kurve,
Hatzenbach, Flugplatz, Fuchsröhre, Adenauer Forst, Wehrseifen, Breidscheid, Bergwerk, Kesselchen, Karussell, Hohe
Acht, Brünnchen, Pflanzgarten, Schwalbenschwanz, Döttinger Höhe). About 505 m of climbing a lap, 336–627 m above sea
level, with the long drag from Breidscheid up to Hohe Acht. Outline, buildings, roads (including the GP circuit) and
the woods come from OpenStreetMap; elevation from the Rheinland-Pfalz DGM1 lidar ground model (GeoBasis-DE /
LVermGeoRP, dl-de/by-2.0). Baked into `Sources/TrainerCore/Nordschleife*.swift`; the generator scripts are in
`scripts/maps/nordschleife/` (credits in `assets/CREDITS.md`). Laps longer than 5 km get a 6 m terrain mesh only in a
band along the road, trees sampled along the road and grouped for culling, and the terrain is filled on all cores, so
the world builds in about 2.5 s. Preview: `scripts/render-world.sh nordschleife`.

## Launcher and loading screen

The app opens on a small window (`Launcher.swift`): the name, a yellow splash line that changes every launch (add your own
to `Splash.lines`) and **Start Riding** (or Return). That builds the rider, the map and the graphics behind a progress bar, then swaps
to the main window. Each step's share of the bar is how long it took last time (`launchTimes` in the app's defaults).
The trainer, strap and Click start connecting when you press Start Riding, not before.

STOP pauses the ride and opens a pop-up (`RideEnd.swift`): the ride's name, a big SAVE, and small Keep riding and Discard buttons.
Return saves and Escape keeps riding. The name is also the one sent to Strava; it is kept in `rides/ride-names.json`, and file names stay
date-based. The ride is written to disk as soon as the pop-up opens, so if the app closes it is on the home screen next time. Discard
asks once more and moves the file to the Trash. Rides under 10 seconds end without the pop-up. Snapshot runs (`BRYATHLON_SNAPSHOTS`)
use their own rides folder and never read the Strava sign-in or upload.

⌘Q quits. During a ride it asks first (keep riding, save and quit, or quit without saving), because a ride is only in
memory until it is saved. Don't use `.commandsRemoved()` on the windows: it removes the whole menu bar, Quit included.

## Home screen and pausing

Home is three big buttons: **Workout** (Solo or Group pacer ride with the pacer W/kg; for solo, a searchable list with a ⋮ menu per workout to edit, show in Finder or delete to the Trash), **Map** (pick the course) and
**Equipment** (what's connected; opens pairing, with the manual ERG panel for testing), then START, which rides the
chosen map straight away. While riding, PAUSE/RESUME (lower left, or Space) stops the clock, recording and the
workout; if you stop pedalling and the bike rolls to a stop, the ride auto-pauses until you pedal again.

## Data-only workouts

Pick-one controls use `PillPicker` (dark bar, chosen option in a bright `Theme.selected` pill), not the system segmented control.

In the workout picker, **Screen: 3D world / Data only** chooses what a workout looks like. Data only
(`DataRideScreen.swift`) shows the goal power next to yours, an on-target gauge, time left in the block, cadence,
heart rate, the block list and the whole workout as a chart. Free and group rides always use the 3D world.

## Hills (simulation mode)

On a free ride (no workout, a free-ride block, or ERG turned off) the trainer is put in FTMS simulation mode and
sent the map's grade as you ride, so the Uphill at Lime Rock gets heavier and the Diving Turn lighter. "Hill feel"
in Settings scales the grade (default 50%, like Zwift's trainer difficulty); during a free ride the +/- buttons and
the Click step it by 25%. Workouts stay in ERG: the target power wins, as in Zwift.

## Menu music

"Breakaway" loops on the launcher and home screen. It fades out when a ride starts, when you switch to another app or when no window
is open, and comes back afterwards. Settings has Off, Quiet, Medium (the default) and Loud, and music from other apps keeps playing.

It is original and made in code, with no recordings: `scripts/menu-music.swift` composes it, `MenuMusic.swift` plays it. The app uses
`assets/menu-music/breakaway-tight.m4a`; `breakaway.m4a` is the first version, with echo and claps, kept but not in the app.

## Bike sounds

During a ride you hear your own bike: the chain's whirr and pedal strokes follow your cadence, the tires follow your speed, and
the freewheel purrs quietly when you roll without pedalling. In a group ride the riders within 30 m are heard too, from their own side
and quieter with distance. Pogi makes no sound until he is level with you, so he can still sneak up. Settings has Off, Quiet,
Medium (the default) and Loud, and **M** turns the sound off and on while riding. Music from other apps keeps playing.

It is all made in code, with no recordings: `BikeSynth.swift` makes the sound, `BikeSounds.swift` decides who is heard and plays it.
`scripts/render-sounds.sh [file.m4a]` renders a 40-second demo to `build/bike-sounds.m4a` without starting the app.

## Home background

`assets/home-background.jpg` (Mirror Lake, Lake Placid; CC BY-SA 4.0, credit in `assets/CREDITS.md` and on screen) is copied into the app by `make-app.sh`. Replace that file to change the photo; delete it to go back to the plain blue gradient.

## Rider model

The riders are stylised and game-like, all original work. `scripts/render-rider.sh [dir] [kit] [bike] [views]` renders one from many angles to PNGs without launching the app (default `build/rider-renders`).

- `RiderModel.swift`: the bike (a slim aero race bike on real race geometry; the frame and the carbon cockpit are each one fused shape) and putting the rider together on it. Parts that never move on their own are merged into one mesh to keep group rides fast.
- `HumanMesh.swift`: the body. A public-domain base mesh gets muscle shape (`muscle`), a racer's V-shaped torso (`broaden`), a pose with an arched back (`HumanBody`, `Seat`), and a painted kit: which cloth goes where (`region`), seams and folds (`relief`), and painted shading.
- `RiderHead.swift`: the sculpting kit (`Sculpt`), the face, hair and ears, and `RiderLook` (skin, hair, build, glasses; `bunch` varies them for group rides).
- `RiderGear.swift`: helmet, glasses, jersey collar and shoes.

## Group ride

In the workout picker choose **Group pacer ride** and set the pacer's W/kg (0.5–5.0). Twenty riders start with you. The bright
blue one with the PACER tag holds that W/kg on the course's real grades. The other 19 form a
bunch around it and trade places as they go.

- **Pogi** (Tadej Pogačar) hunts you: he lurks about 35 m behind for a random 45 to 150 seconds, comes past at his Zone 2 pace, and once he's
  200 m up the road drifts back behind you to do it again. Go harder to catch him and he attacks: 17 seconds from 880 W
  fading to threshold, then at least 90 seconds to recover, three times at most per hunt. (Shape from Cyclingnews' analysis
  of his attack on the Peyresourde.) His live W/kg is in small text under his name. The screen never says where he is. He wears the world
  champion's white UAE jersey, name overhead. Zone 2 is 330 W (5 W/kg at 66 kg): he told
  Peter Attia's podcast 320 to 340 W on hilly rides. His threshold is 415 W, BikeRadar's estimate. Numbers and logic are in `StarRider.swift`.
- **Steering:** nobody steers, so the game places everyone across the road, you included (`Peloton.swift`). Two riders make a
  single file: come up behind Pogi and you tuck in on his wheel. The bunch is a teardrop about 18 m long: one rider leads, it widens to
  four abreast and narrows to the last wheel. Ride into it and you get a place. To pass, a rider swings out and moves back in
  once clear. Your place along the road still comes only from your watts. Riders close behind stay solid, even half in frame.
- **Group pace:** the blue Slower and Faster buttons at the top left of the ride screen change the pacer's W/kg by 0.1 while you ride. The
  whole bunch speeds up or slows down over several seconds and your gear stays put. They are on screen only: the Click
  and the +/− keys always shift gears.
- **Drafting:** sitting on a wheel cuts your air drag by about a third, and a full bunch by up to half. Your speed
  comes from the same physics as solo, so 2.0 W/kg in the bunch is about 22 mph on the flat (vs about 19 mph solo). A draft bar sits under the watts (full = the 50% cut,
  green once you're in a draft).
  The map shows the pacer as a blue dot with the distance (feet to 300 ft, then miles). Off the map, an arrow marks which way
  along the road they are. Within 300 ft the ride view marks them too, with an arrow at the edge when they're out of sight.
- **Gears, not ERG:** 24 gears, copied from the Canyon Endurace CFR Di2: 52/36 chainrings with an 11-30 cassette, from 36 × 30
  (1.2 wheel turns per pedal turn) to 52 × 11 (4.7). The chainrings overlap, so six of the shifts are tiny, as on the real bike.
  Click +/−, the +/− keys and the on-screen
  buttons shift. The trainer runs in slope simulation (FTMS 0x11), so the gear sets how heavy the pedals are and your
  effort sets the watts. `GearSimulation.swift` works out the slope that makes the trainer feel like the chosen gear:
  what the road needs (with the draft and the hill, scaled by Hill feel) at the speed your gear and cadence drive the
  bike, plus a little extra while the bike gets up to that speed. It learns the trainer's physical gear and how strong
  its slopes are from its speed and power readings in the first half minute or so. You start in the gear that holds
  the pacer's speed at 85 rpm. The Zwift Hub takes seconds to follow a new slope, so changes are sent a little too strong at
  first to arrive sooner. Descents keep half of the flat road's resistance, so the pedals never go slack.
- **Logs:** `~/Library/Logs/Bryathlon/click.log` has every message to and from the Click, and `gears.log` the gear, cadence,
  watts, slope and trainer reply time every 2 seconds of a group ride (more often after a shift). Look there first if shifting or resistance feels wrong.
- Pausing (button or auto-pause) holds the whole group until you go again. Group rides are free rides, so any
  workout you selected is cleared.
- `scripts/render-group.sh` renders the bunch offscreen.
