# Bryathlon for Windows

The Windows version of Bryathlon: ERG workouts, 3D maps, a group ride with virtual gears, and .FIT ride files.
It is an [Electron](https://www.electronjs.org) app that draws with [three.js](https://threejs.org).

## Run it

You need Windows 10 or 11 (64-bit) and [Node.js](https://nodejs.org) 22 or newer.

```powershell
cd windows
npm install
npm start
```

Electron downloads itself the first time.

## Package it

```powershell
npm run dist
```

This makes `dist\Bryathlon-Windows.zip`, which runs on any 64-bit Windows 10 or 11 PC without installing anything.
With Python 3 installed, the program also gets Bryathlon's icon and name. The app isn't signed, so Windows shows
"Windows protected your PC" the first time: click **More info**, then **Run anyway**.

On a Mac, download Electron's `win32-x64` zip and run `tools/build.sh path/to/that.zip`.

There is no `package-lock.json` yet: `npm install` writes one. Electron is pinned to 45.8.2 and is the only dependency.

## What is where

| Folder | What it holds |
| --- | --- |
| `app/main.js`, `preload.js`, `strava.js` | Window, files, Bluetooth chooser, Strava uploads |
| `app/js/core.js` | Workouts, .FIT files, physics, gears, group ride: a line-by-line match of `Sources/TrainerCore` |
| `app/js/devices.js`, `clickcrypto.js` | Trainer (FTMS), heart rate, power meter, Zwift Click |
| `app/js/bikesynth.js`, `sounds.js` | Chain, pedal, tyre and freewheel sounds, made from noise (no recordings) |
| `app/js/music.js`, `app/audio` | The menu tune |
| `app/js/world.js`, `loader.js` | The 3D world |
| `app/js/screens.js`, `ridescreens.js`, `rideend.js`, `ui.js`, `app.js` | Everything on screen |
| `app/data` | Maps, riders and scenery, exported from the Mac app's sources by `tools/export.sh` (needs a Mac) |
| `tests/run.sh` | Checks `core.js` against the Swift code (needs a Mac) |

Set `BRYATHLON_SIM=1` to ride with a pretend rider and no Bluetooth.

## Not tested yet

It has been run in Electron on a Mac with pretend Bluetooth devices and a pretend Strava. It has not been run on a
Windows PC or with a real trainer.

Strava needs your own API application; no keys are in this code. Credits are in `CREDITS.txt`.
