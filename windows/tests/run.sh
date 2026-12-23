#!/bin/zsh
# Rebuilds the Swift answers and the course data, then checks the JavaScript against them (uses macOS's own jsc).
set -e
cd "$(dirname "$0")/.."
mkdir -p .work/golden
cp ../Sources/TrainerCore/{Course,CourseLayout,Drafting,FITWriter,FTMS,GapText,GearSimulation,Gearing,LimeRockData,NordschleifeData,Peloton,StarRider,VirtualBike,Workout,WorkoutBuilder,ZwiftClick,ZwiftCrypto}.swift .work/golden/
cp ../Sources/Bryathlon/BikeSynth.swift .work/golden/
swiftc -O -swift-version 5 -module-name Golden tools/golden/main.swift .work/golden/*.swift -o .work/golden/run
.work/golden/run app/data tests
/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc -m tests/core-test.js
